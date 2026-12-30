import 'dart:async';
import 'dart:math';

import 'package:bcrypt/bcrypt.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sqflite/sqflite.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide User;

import 'package:attendance_app/core/config/supabase_config.dart';
import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v9.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/models/user.dart';
import 'package:attendance_app/core/repositories/user_repository.dart';
import 'package:attendance_app/core/services/sync_service.dart';
import 'package:attendance_app/core/state/rbac_store.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/utils/uuid_utils.dart';

/// A key-value store for sensitive session data (user id, role, expiry,
/// last activity). Implementations must encrypt at rest â€”
/// [FlutterSecureStorageAdapter] backs this with platform encrypted storage
/// (Keychain / Keystore / Credential Manager).
abstract class SecureStorage {
  /// Reads [key], or `null` when absent.
  Future<String?> read({required String key});

  /// Writes [value] under [key].
  Future<void> write({required String key, required String value});

  /// Removes [key].
  Future<void> delete({required String key});
}

/// Backs [SecureStorage] with `flutter_secure_storage`.
class FlutterSecureStorageAdapter implements SecureStorage {
  const FlutterSecureStorageAdapter([
    this._storage = const FlutterSecureStorage(
      aOptions: AndroidOptions(
        resetOnError: true,
        migrateOnAlgorithmChange: true,
      ),
    ),
  ]);
  final FlutterSecureStorage _storage;

  @override
  Future<String?> read({required String key}) async {
    try {
      return await _storage.read(key: key);
    } on PlatformException catch (e) {
      debugPrint('SecureStorage read failed for key "$key": $e');
      rethrow;
    }
  }

  @override
  Future<void> write({required String key, required String value}) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete({required String key}) => _storage.delete(key: key);
}

/// In-memory [SecureStorage] used by unit tests (no platform plugins).
class FakeSecureStorage implements SecureStorage {
  final Map<String, String> _store = <String, String>{};

  @override
  Future<String?> read({required String key}) async => _store[key];

  @override
  Future<void> write({required String key, required String value}) async {
    _store[key] = value;
  }

  @override
  Future<void> delete({required String key}) async {
    _store.remove(key);
  }
}

/// Result of a cloud email/password sign-in against Supabase Auth and
/// `public.profiles` (plus optional `public.users`).
class CloudAuthProfile {
  const CloudAuthProfile({
    required this.authUserId,
    this.profile,
    this.publicUser,
  });

  final String authUserId;
  final Map<String, dynamic>? profile;
  final Map<String, dynamic>? publicUser;
}

/// Abstraction over Supabase Auth, profile lookup, and sync triggers so
/// [AuthStore] can be unit-tested without a live Supabase instance.
abstract class AuthCloudGateway {
  bool get isReady;

  Future<CloudAuthProfile?> signInWithPassword({
    required String email,
    required String password,
  });

  Future<void> signOut();

  Future<void> pullAll();

  /// Lightweight pull of only the auth-bootstrap tables needed to verify a
  /// user on login (institutes, roles, permissions, departments,
  /// role_permissions, users, profiles, user_roles, user_departments).
  Future<void> pullAuthBootstrap();

  Future<void> flushSyncQueue();
}

class _SupabaseAuthCloudGateway implements AuthCloudGateway {
  const _SupabaseAuthCloudGateway();

  @override
  bool get isReady => SupabaseConfig.isReady;

  @override
  Future<CloudAuthProfile?> signInWithPassword({
    required String email,
    required String password,
  }) async {
    final client = Supabase.instance.client;
    final res = await client.auth
        .signInWithPassword(email: email.trim(), password: password)
        .timeout(const Duration(seconds: 10));
    final authUser = res.user;
    if (authUser == null) return null;

    final profileRow = await client
        .from('profiles')
        .select()
        .eq('id', authUser.id)
        .maybeSingle()
        .timeout(const Duration(seconds: 10));

    Map<String, dynamic>? publicUserRow;
    if (profileRow != null) {
      try {
        publicUserRow = await client
            .from('users')
            .select()
            .eq('id', authUser.id)
            .maybeSingle()
            .timeout(const Duration(seconds: 10));
      } catch (e) {
        debugPrint('Optional public.users lookup failed: $e');
      }
    }

    return CloudAuthProfile(
      authUserId: authUser.id,
      profile: profileRow != null
          ? Map<String, dynamic>.from(profileRow)
          : null,
      publicUser: publicUserRow != null
          ? Map<String, dynamic>.from(publicUserRow)
          : null,
    );
  }

  @override
  Future<void> signOut() async {
    await Supabase.instance.client.auth.signOut().timeout(
      const Duration(seconds: 10),
    );
  }

  @override
  Future<void> pullAll() =>
      SyncService.instance.pullAll().timeout(const Duration(seconds: 10));

  @override
  Future<void> pullAuthBootstrap() => SyncService.instance
      .pullAuthBootstrap()
      .timeout(const Duration(seconds: 10));

  @override
  Future<void> flushSyncQueue() => SyncService.instance.flushSyncQueue();
}

/// Manages user authentication state backed by UserRepository.
///
/// SQLite remains the authority for app access (offline-first): a user must
/// authenticate against the local database before a session is created.
/// When Supabase is configured, a best-effort cloud sign-in runs alongside
/// so RLS-protected pushes are authenticated â€” but its failure never blocks
/// local login, and it is skipped entirely when Supabase is unavailable.
///
/// Session tokens (user id, role, expiry, last activity) are persisted in
/// `flutter_secure_storage` rather than plaintext `SharedPreferences`. On the
/// first launch after this upgrade, any legacy plaintext session held in
/// `SharedPreferences` is migrated into secure storage and the plaintext
/// keys are removed.
///
/// The tenant id (`institute_id`) is centralized here: restored from
/// SharedPreferences on [init], refreshed from the signed-in cloud user's
/// metadata after a successful Supabase sign-in, and pushed into
/// [SupabaseConfig.instituteId] where `SyncService` stamps it on payloads.
class AuthStore extends ChangeNotifier {
  AuthStore({
    UserRepository? userRepository,
    SecureStorage? secureStorage,
    DatabaseHelper? databaseHelper,
    AuthCloudGateway? cloudGateway,
  }) : _userRepository = userRepository ?? UserRepository(),
       _secureStorage = secureStorage ?? const FlutterSecureStorageAdapter(),
       _databaseHelper = databaseHelper ?? DatabaseHelper.instance,
       _cloudGateway = cloudGateway ?? const _SupabaseAuthCloudGateway();

  final UserRepository _userRepository;
  final SecureStorage _secureStorage;
  final DatabaseHelper _databaseHelper;
  final AuthCloudGateway _cloudGateway;

  /// Optional RBAC store that caches the current user's grants. Wired up by
  /// the composition root (`main.dart`) after construction.
  RBACStore? _rbacStore;

  /// Attaches an [RBACStore] so login/logout can load/clear permission grants.
  void attachRbacStore(RBACStore store) {
    _rbacStore = store;
    if (_currentUser != null) {
      unawaited(
        store.loadForUser(_currentUser!.id, fallbackRole: _currentUser!.role),
      );
    }
  }

  User? _currentUser;
  bool _isLoading = false;
  bool _isHydrating = false;
  String? _errorMessage;

  /// Whether an authentication or session data loading operation is in progress.
  bool get isLoading => _isLoading;

  /// Whether post-login remote data hydration is running in the background.
  ///
  /// Flips to `true` only after authentication succeeds (when cloud sync is
  /// ready) and returns to `false` in a `finally` block once background pulls
  /// complete, driving the skeleton loader transition without holding the
  /// Sign In button spinner.
  bool get isHydrating => _isHydrating;

  /// General error message for store operations.
  String? get errorMessage => _errorMessage;

  /// Reason for the most recent login failure. Safe to surface to the user:
  /// it distinguishes suspended / locked accounts from invalid credentials
  /// without revealing whether an identifier exists.
  String? _lastAuthError;

  /// Reason for the most recent login failure, or `null` after a successful
  /// login.
  String? get lastAuthError => _lastAuthError;

  /// The currently authenticated user, or `null` if no session is active.
  User? get currentUser => _currentUser;

  /// Whether a session is currently active.
  bool get isLoggedIn => _currentUser != null;

  /// The legacy flat role on the `users` row (backward compatibility).
  UserRole? get currentUserRole => _currentUser?.role;

  /// Cached permission grants for the current user (via [RBACStore]).
  Set<String> get currentUserPermissions =>
      _rbacStore?.currentUserPermissions ?? const {};

  /// Whether the current user holds [permission].
  bool hasPermission(String permission, {String? departmentId}) =>
      _rbacStore?.hasPermission(permission, departmentId: departmentId) ??
      false;

  /// The secure-storage backend (exposed for testing and session inspection).
  SecureStorage get sessionStorage => _secureStorage;

  /// Session TTL rules.
  ///
  /// Absolute session lifetime (30 days). Remembered sessions (`rememberMe: true`)
  /// use the extended 30-day idle window so users stay signed in across hours
  /// or days of inactivity. Non-remembered sessions (`rememberMe: false`) are
  /// kept in memory only on login, and if a stored session explicitly marks
  /// `remember_me` as `false` the shorter 8-hour idle timeout is enforced.
  static const Duration _absoluteTtl = Duration(days: 30);
  static const Duration _idleTtl = Duration(hours: 8);
  static const Duration _rememberedIdleTtl = Duration(days: 30);

  /// Whether the current account is still on its default password and must
  /// change it before the dashboard becomes accessible.
  bool get requirePasswordChange =>
      _currentUser != null && _currentUser!.isDefaultPassword;

  /// The currently logged-in user, or `null` if unauthenticated.

  /// Whether a user is currently logged in.

  /// Restores the session from secure storage if a user was previously logged
  /// in and the session has not expired.
  ///
  /// On first run after this upgrade, migrates any legacy plaintext session
  /// from `SharedPreferences` into flutter_secure_storage and clears the
  /// plaintext keys.
  Future<void> init() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final prefs = await SharedPreferences.getInstance().timeout(
        const Duration(seconds: 10),
      );

      // Restore the centralized tenant id learned at a previous login.
      final savedInstituteId = prefs.getString(AppConstants.prefInstituteId);
      if (savedInstituteId != null && savedInstituteId.isNotEmpty) {
        SupabaseConfig.instituteId = savedInstituteId;
      }

      // One-time migration: move any legacy plaintext session out of
      // SharedPreferences and into flutter_secure_storage, then clear the
      // plaintext keys.
      await _migrateLegacySession(prefs).timeout(const Duration(seconds: 10));

      final userIdStr = await _secureStorage
          .read(key: _sessionKeyUserId)
          .timeout(const Duration(seconds: 10));
      if (userIdStr == null || userIdStr.isEmpty) return;

      // Session TTL validation: reject restored sessions that have exceeded
      // either the absolute expiry or the applicable idle timeout.
      // Only `rememberMe: true` (and legacy migrated sessions without the flag)
      // persist to secure storage; they use the extended 30-day idle window.
      // If a stored session explicitly sets `session_remember_me` to `'false'`,
      // enforce the shorter 8-hour idle timeout.
      final expiresAtStr = await _secureStorage
          .read(key: _sessionKeyExpiresAt)
          .timeout(const Duration(seconds: 10));
      final lastActivityStr = await _secureStorage
          .read(key: _sessionKeyLastActivity)
          .timeout(const Duration(seconds: 10));
      final rememberMeStr = await _secureStorage
          .read(key: _sessionKeyRememberMe)
          .timeout(const Duration(seconds: 10));
      final isRemembered = rememberMeStr != 'false';
      final effectiveIdleTtl = isRemembered ? _rememberedIdleTtl : _idleTtl;
      final now = DateTime.now().toUtc();

      final expiresAt = expiresAtStr != null
          ? DateTime.tryParse(expiresAtStr)?.toUtc()
          : null;
      final lastActivity = lastActivityStr != null
          ? DateTime.tryParse(lastActivityStr)?.toUtc()
          : null;

      final corruptedTimestamps =
          (expiresAtStr != null && expiresAt == null) ||
          (lastActivityStr != null && lastActivity == null);
      final absoluteExpired = expiresAt != null && now.isAfter(expiresAt);
      final idleExpired =
          lastActivity != null &&
          now.difference(lastActivity) > effectiveIdleTtl;

      if (corruptedTimestamps || absoluteExpired || idleExpired) {
        await logout(clearSecure: true);
        return;
      }

      final user = await _userRepository
          .getById(userIdStr)
          .timeout(const Duration(seconds: 10));
      if (user == null) {
        // Session referred to an account that no longer exists locally.
        await logout(clearSecure: true);
        return;
      }

      // Guard: the account must still be active in the local database. This
      // catches suspensions (deletions / lockouts) that were applied while the
      // app was offline — sync writes them to SQLite, so checking here blocks
      // access immediately even without a network connection.
      if (user.isDeleted || user.isSuspended || user.isLocked) {
        await logout(clearSecure: true);
        _lastAuthError = user.isDeleted
            ? 'This account is no longer active.'
            : user.isSuspended
            ? 'This account is suspended. Contact your institute administrator.'
            : 'This account is temporarily locked.';
        return;
      }

      _currentUser = user;
      try {
        await _rbacStore
            ?.loadForUser(user.id, fallbackRole: user.role)
            .timeout(const Duration(seconds: 10));
      } catch (_) {}
      // Refresh idle activity on restore.
      await _secureStorage
          .write(key: _sessionKeyLastActivity, value: now.toIso8601String())
          .timeout(const Duration(seconds: 10));
    } on PlatformException catch (e, stack) {
      _errorMessage = 'Session restoration error: $e';
      debugPrint(
        'AuthStore.init PlatformException (clearing corrupted keys): $e\n$stack',
      );
      await _clearSecureSessionKeys();
    } catch (e, stack) {
      _errorMessage = 'Session restoration error: $e';
      debugPrint('AuthStore.init error: $e\n$stack');
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Attempts to authenticate with [identifier] and [password].
  ///
  /// [identifier] may be a username, roll number, or employee ID.
  ///
  /// Local authentication is the source of truth: a suspended account is
  /// rejected immediately without checking the password, and a locked
  /// account is rejected until its lockout window elapses. A cloud sign-in
  /// On success, when [rememberMe] is true (default), the session is persisted
  /// to `flutter_secure_storage`; when [rememberMe] is false, the session is
  /// kept in memory only and any previously persisted session keys are cleared
  /// so the user must sign in again on the next cold start.
  /// SQLite session timestamps are refreshed in both cases. Returns the
  /// authenticated user, or `null` when the attempt failed — inspect
  /// [lastAuthError] for a user-safe reason.
  Future<User?> login(
    String identifier,
    String password, {
    bool rememberMe = true,
  }) async {
    final totalSw = Stopwatch()..start();
    _isLoading = true;
    _lastAuthError = null;
    notifyListeners();

    try {
      var signedInViaCloud = false;
      var result = await _userRepository
          .authenticate(identifier, password)
          .timeout(const Duration(seconds: 10));
      if (result == null) {
        if (identifier.contains('@') && _cloudGateway.isReady) {
          final cloudSw = Stopwatch()..start();
          result = await _loginViaSupabase(identifier.trim(), password);
          cloudSw.stop();
          if (kDebugMode) {
            debugPrint(
              '[AuthStore timing] cloud sign-in (_loginViaSupabase): '
              '${cloudSw.elapsedMilliseconds}ms',
            );
          }
          if (result == null) {
            return null;
          }
          signedInViaCloud = true;
        } else {
          // User not found locally — pull only the lightweight bootstrap
          // tables (institutes, roles, permissions, users, profiles, etc.) so
          // the user can be verified without awaiting the full pullAll cycle.
          if (_cloudGateway.isReady) {
            final bootstrapSw = Stopwatch()..start();
            try {
              await _cloudGateway.pullAuthBootstrap();
            } catch (e) {
              debugPrint(
                'SyncService.pullAuthBootstrap failed or timed out: $e',
              );
            } finally {
              bootstrapSw.stop();
              if (kDebugMode) {
                debugPrint(
                  '[AuthStore timing] pullAuthBootstrap (retry path): '
                  '${bootstrapSw.elapsedMilliseconds}ms',
                );
              }
            }
          }
          final retry = await _userRepository
              .authenticate(identifier, password)
              .timeout(const Duration(seconds: 10));
          if (retry == null) {
            _lastAuthError = 'Invalid identifier or password.';
            return null;
          }
          result = retry;
        }
      }

      final user = result.user;
      if (result.isSuspended || user.isSuspended) {
        _lastAuthError =
            'This account is suspended. Contact your institute administrator.';
        return null;
      }
      if (result.isLocked || user.isLocked) {
        final unlockedAt = user.lockedUntil != null
            ? DateTime.tryParse(user.lockedUntil!)?.toUtc()
            : null;
        _lastAuthError = unlockedAt != null
            ? 'Too many failed attempts. This account is locked until '
                  '${unlockedAt.hour.toString().padLeft(2, '0')}:'
                  '${unlockedAt.minute.toString().padLeft(2, '0')}. Try again later.'
            : 'Too many failed attempts. This account is temporarily locked.';
        return null;
      }

      // Best-effort cloud sign-in with 10-second timeout; never blocks or fails local session.
      if (!signedInViaCloud) {
        final cloudSw = Stopwatch()..start();
        try {
          await _signInToSupabase(
            user,
            password,
          ).timeout(const Duration(seconds: 10));
        } catch (e) {
          debugPrint('Supabase sign-in timed out or failed: $e');
        } finally {
          cloudSw.stop();
          if (kDebugMode) {
            debugPrint(
              '[AuthStore timing] cloud sign-in (_signInToSupabase): '
              '${cloudSw.elapsedMilliseconds}ms',
            );
          }
        }
      }

      final now = DateTime.now().toUtc();
      final expiresAt = now.add(_absoluteTtl);

      await _userRepository
          .updateSessionTimestamps(
            userId: user.id,
            lastLoginAt: now,
            sessionExpiresAt: expiresAt,
          )
          .timeout(const Duration(seconds: 10));

      _currentUser = user;

      // Load the signed-in user's local RBAC grants so the root shell can
      // choose between PortalSkeletonView and DashboardSkeletonView immediately.
      final rbacSw = Stopwatch()..start();
      try {
        await _rbacStore
            ?.loadForUser(user.id, fallbackRole: user.role)
            .timeout(const Duration(seconds: 10));
      } catch (e) {
        debugPrint('RBAC store loadForUser error: $e');
      } finally {
        rbacSw.stop();
        if (kDebugMode) {
          debugPrint(
            '[AuthStore timing] rbacStore.loadForUser: '
            '${rbacSw.elapsedMilliseconds}ms',
          );
        }
      }

      if (rememberMe) {
        await _secureStorage
            .write(key: _sessionKeyUserId, value: user.id)
            .timeout(const Duration(seconds: 10));
        await _secureStorage
            .write(key: _sessionKeyUserRole, value: user.role.value)
            .timeout(const Duration(seconds: 10));
        await _secureStorage
            .write(
              key: _sessionKeyExpiresAt,
              value: expiresAt.toIso8601String(),
            )
            .timeout(const Duration(seconds: 10));
        await _secureStorage
            .write(key: _sessionKeyLastActivity, value: now.toIso8601String())
            .timeout(const Duration(seconds: 10));
        await _secureStorage
            .write(key: _sessionKeyRememberMe, value: 'true')
            .timeout(const Duration(seconds: 10));
      } else {
        await _clearSecureSessionKeys();
      }

      // Decoupled post-auth hydration: mark isHydrating = true before returning
      // so the root app immediately swaps LoginScreen for the role-matched
      // skeleton while Supabase sync pulls run non-blocking in the background.
      if (_cloudGateway.isReady) {
        _isHydrating = true;
        unawaited(_hydratePostLogin(user, signedInViaCloud: signedInViaCloud));
      }

      return _currentUser;
    } catch (e, stack) {
      _lastAuthError = 'Login error: $e';
      debugPrint('AuthStore.login error: $e\n$stack');
      return null;
    } finally {
      totalSw.stop();
      if (kDebugMode) {
        debugPrint(
          '[AuthStore timing] login() total: '
          '${totalSw.elapsedMilliseconds}ms',
        );
      }
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Runs heavy post-login Supabase hydration non-blocking while [isHydrating]
  /// is `true`, so the UI shows a role-matched skeleton instead of holding the
  /// Sign In button spinner. Always resets [isHydrating] to `false` in `finally`.
  Future<void> _hydratePostLogin(
    User user, {
    required bool signedInViaCloud,
  }) async {
    try {
      if (signedInViaCloud) {
        final bootstrapSw = Stopwatch()..start();
        try {
          await _cloudGateway.pullAuthBootstrap();
        } catch (e) {
          debugPrint(
            'SyncService.pullAuthBootstrap after cloud login failed: $e',
          );
        } finally {
          bootstrapSw.stop();
          if (kDebugMode) {
            debugPrint(
              '[AuthStore timing] post-login pullAuthBootstrap: '
              '${bootstrapSw.elapsedMilliseconds}ms',
            );
          }
        }
        final rbacReloadSw = Stopwatch()..start();
        try {
          await _rbacStore
              ?.loadForUser(user.id, fallbackRole: user.role, silent: true)
              .timeout(const Duration(seconds: 10));
        } catch (e) {
          debugPrint('Post-bootstrap RBAC reload error: $e');
        } finally {
          rbacReloadSw.stop();
          if (kDebugMode) {
            debugPrint(
              '[AuthStore timing] post-login rbacStore.loadForUser: '
              '${rbacReloadSw.elapsedMilliseconds}ms',
            );
          }
        }
      } else {
        unawaited(_cloudGateway.flushSyncQueue());
      }

      await _cloudGateway.pullAll().catchError((Object e) {
        debugPrint('Post-login pullAll failed: $e');
      });
      await refreshCurrentUserPhotoPath();
    } finally {
      _isHydrating = false;
      notifyListeners();
    }
  }

  /// Development workaround: bypasses credentials to sign in immediately as
  /// an administrator, ensuring developers are never blocked during dev/testing.
  ///
  /// Delegates to [devBypassLoginForRole] with the `admin` role code so the
  /// admin and role-specific quick-login paths share one implementation.
  Future<User> devBypassLogin({
    String username = AppConstants.defaultAdminUsername,
    String displayName = AppConstants.defaultAdminDisplayName,
    String email = AppConstants.defaultAdminEmail,
  }) async => devBypassLoginForRole(
    'admin',
    username: username,
    displayName: displayName,
    email: email,
  );

  /// Development workaround: bypasses credentials to sign in immediately as a
  /// user with [roleCode] (any predefined [Role] code).
  ///
  /// This mirrors [login]'s state initialization exactly:
  ///   * the `users` row is created/updated in SQLite with the given role;
  ///   * role-scoped entities required by foreign keys are seeded — a
  ///     `teachers` row (linked via `user_id`) for teachers and a
  ///     `students` row (linked via a dev `classes` row) for students, so
  ///     `teacher_id` / `student_id` references resolve when testing
  ///     attendance or leave requests;
  ///   * the matching `user_roles` grant is inserted;
  ///   * [_rbacStore] is populated via [RBACStore.loadForUser] (the same path
  ///     production logins use);
  ///   * [PermissionService] is updated directly so permission grants resolve
  ///     even when the store is not attached.
  ///
  /// Throws [UnsupportedError] outside debug builds; UI callers are gated
  /// behind `if (kDebugMode)` so none of this logic is reachable in
  /// profile/release builds.
  Future<User> devBypassLoginForRole(
    String roleCode, {
    String? username,
    String? displayName,
    String? email,
  }) async {
    if (!kDebugMode) {
      throw UnsupportedError('Dev bypass is only available in debug builds.');
    }

    final normalized = roleCode.trim().toLowerCase();
    if (!Role.predefinedCodes.contains(normalized)) {
      throw ArgumentError.value(
        roleCode,
        'roleCode',
        'Unknown role code: $roleCode',
      );
    }

    _isLoading = true;
    _lastAuthError = null;
    notifyListeners();

    try {
      final db = await _databaseHelper.database.timeout(
        const Duration(seconds: 10),
      );
      try {
        await SchemaMigrationV9.execute(db)
            .timeout(const Duration(seconds: 10));
      } catch (_) {}

      final userRole = UserRole.fromString(normalized);
      final userId = UuidUtils.deterministic('users', 'dev_$normalized');
      final now = DateTime.now().toUtc();
      final expiresAt = now.add(_absoluteTtl);
      final login = username ?? 'dev_$normalized';

      final rows = await db.query(
        'users',
        where: 'username = ? AND is_deleted = 0',
        whereArgs: [login],
        limit: 1,
      );

      final userColumns = await _usersTableColumns(db);
      final hasRollNo = userColumns.contains('roll_no');
      final hasEmployeeId = userColumns.contains('employee_id');

      User user;
      if (rows.isEmpty) {
        user = User(
          id: userId,
          username: login,
          displayName: displayName ?? _devDisplayNameFor(normalized),
          email: email ?? 'dev_$normalized@institute.edu',
          role: userRole,
          isDefaultPassword: false,
          createdAt: now,
          updatedAt: now,
        );
        final insertData = <String, dynamic>{
          'id': user.id,
          'username': user.username,
          'password_hash': BCrypt.hashpw('Dev.Bypass@2026', BCrypt.gensalt()),
          'display_name': user.displayName,
          'email': user.email,
          'role': normalized,
          'is_deleted': 0,
          'is_default_password': 0,
          'is_suspended': 0,
          'failed_login_attempts': 0,
          'created_at': now.toIso8601String(),
          'updated_at': now.toIso8601String(),
          'sync_status': 'SYNCED',
          'is_synced': 1,
          'institute_id': AppConstants.defaultInstituteId,
        };
        if (hasRollNo) {
          insertData['roll_no'] = normalized == 'student'
              ? 'DEV-STU-001'
              : null;
        }
        if (hasEmployeeId) {
          insertData['employee_id'] = normalized == 'teacher'
              ? 'EMP-DEV-001'
              : null;
        }
        await db.insert('users', insertData);
      } else {
        user = User.fromMap(rows.first).copyWith(role: userRole);
        final updateData = <String, dynamic>{
          'role': normalized,
          'updated_at': now.toIso8601String(),
          'sync_status': 'PENDING',
        };
        if (hasRollNo) {
          updateData['roll_no'] = normalized == 'student'
              ? 'DEV-STU-001'
              : null;
        }
        if (hasEmployeeId) {
          updateData['employee_id'] = normalized == 'teacher'
              ? 'EMP-DEV-001'
              : null;
        }
        await db.update(
          'users',
          updateData,
          where: 'id = ?',
          whereArgs: [user.id],
        );
      }

      // ── Role-scoped entities required by foreign keys ────────────────────
      // teachers.user_id -> users.id (attendance sessions reference faculty)
      if (normalized == 'teacher') {
        await _upsertDevTeacher(db, user, now);
      }
      // students.id is referenced by attendance_records.student_id and
      // leave_requests.student_id; students.class_id -> classes.id
      if (normalized == 'student') {
        await _upsertDevStudent(db, user, now);
      }

      // ── RBAC assignment (same path as production login) ──────────────────
      String roleId = UuidUtils.deterministic('roles', normalized);
      try {
        final roleRows = await db.query(
          'roles',
          where: 'code = ? AND is_deleted = 0',
          whereArgs: [normalized],
          limit: 1,
        );
        roleId = roleRows.isNotEmpty
            ? (roleRows.first['id'] as String)
            : UuidUtils.deterministic('roles', normalized);

        final urRows = await db.query(
          'user_roles',
          where: 'user_id = ? AND role_id = ? AND is_deleted = 0',
          whereArgs: [user.id, roleId],
          limit: 1,
        );
        if (urRows.isEmpty) {
          await db.insert('user_roles', {
            'id': UuidUtils.generate(),
            'user_id': user.id,
            'role_id': roleId,
            'institute_id': AppConstants.defaultInstituteId,
            'assigned_at': now.toIso8601String(),
            'sync_status': 'SYNCED',
            'is_deleted': 0,
            'is_synced': 1,
          });
        }
      } catch (_) {}

      _currentUser = user;

      // Load grants through the RBAC store — identical to AuthStore.login.
      try {
        await _rbacStore?.loadForUser(user.id);
      } catch (e) {
        debugPrint('RBAC load failed in devBypassLoginForRole: $e');
      }

      // Direct in-memory guarantee so PermissionService resolves the role's
      // grants even when the store is not attached.
      PermissionService.instance.currentUserId = user.id;
      PermissionService.instance.setUserRoles(user.id, {roleId});

      try {
        await _secureStorage.write(key: _sessionKeyUserId, value: user.id);
        await _secureStorage.write(key: _sessionKeyUserRole, value: normalized);
        await _secureStorage.write(
          key: _sessionKeyExpiresAt,
          value: expiresAt.toIso8601String(),
        );
        await _secureStorage.write(
          key: _sessionKeyLastActivity,
          value: now.toIso8601String(),
        );
        await _secureStorage.write(key: _sessionKeyRememberMe, value: 'true');
      } catch (_) {}

      return _currentUser!;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Returns the set of column names currently on the `users` table, so the
  /// dev bypass can gracefully handle databases that predate the `roll_no` /
  /// `employee_id` columns (e.g. tests that create `users` manually without
  /// running [DatabaseHelper._initDB] / [_ensureUsersColumns]).
  Future<Set<String>> _usersTableColumns(Database db) async {
    final info = await db.rawQuery("PRAGMA table_info('users')");
    return info.map((row) => row['name'] as String).toSet();
  }

  String _devDisplayNameFor(String roleCode) {
    switch (roleCode) {
      case 'super_admin':
        return 'Dev Super Administrator';
      case 'admin':
        return 'Dev Administrator';
      case 'hod':
        return 'Dev Head of Department';
      case 'teacher':
        return 'Dev Teacher';
      case 'student':
        return 'Dev Student';
      default:
        return 'Dev User';
    }
  }

  Future<void> _upsertDevTeacher(Database db, User user, DateTime now) async {
    await db.insert('teachers', {
      'id': UuidUtils.deterministic('teachers', user.id),
      'name': user.displayName,
      'subject': 'Development',
      'email': user.email,
      'username': user.username,
      'password': '',
      'class_id': null,
      'is_active': 1,
      'employee_code': 'EMP-DEV-001',
      'designation': 'Instructor',
      'department_id': null,
      'created_at': now.toIso8601String(),
      'updated_at': now.toIso8601String(),
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': AppConstants.defaultInstituteId,
      'is_synced': 1,
      'user_id': user.id,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> _upsertDevStudent(Database db, User user, DateTime now) async {
    final classId = UuidUtils.deterministic('classes', 'dev_class');
    await db.insert('classes', {
      'id': classId,
      'name': 'Dev Class',
      'section': 'A',
      'room': 'DEV-001',
      'class_name': 'Dev Class',
      'current_year': '1st Year',
      'created_at': now.toIso8601String(),
      'updated_at': now.toIso8601String(),
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': AppConstants.defaultInstituteId,
      'is_synced': 1,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    await db.insert('students', {
      'id': UuidUtils.deterministic('students', user.id),
      'name': user.displayName,
      'roll_number': 'DEV-STU-001',
      'class_id': classId,
      'is_active': 1,
      'roll_no': 'DEV-STU-001',
      'full_name': user.displayName,
      'father_name': '',
      'status': 'ACTIVE',
      'created_at': now.toIso8601String(),
      'updated_at': now.toIso8601String(),
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': AppConstants.defaultInstituteId,
      'is_synced': 1,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// Re-validates the in-memory session against the local database: reloads
  /// the current user row and clears the session when the account has been
  /// suspended, soft-deleted, or locked since the session was created.
  ///
  /// Call this on app resume and after sync applies remote account updates
  /// so a suspended account loses access as soon as the local database
  /// reflects it, even while the device is offline.
  Future<bool> validateSession() async {
    final current = _currentUser;
    if (current == null) return false;

    try {
      final fresh = await _userRepository
          .getById(current.id)
          .timeout(const Duration(seconds: 10));
      if (fresh == null ||
          fresh.isDeleted ||
          fresh.isSuspended ||
          fresh.isLocked) {
        await logout(clearSecure: true);
        _lastAuthError = fresh == null || fresh.isDeleted
            ? 'This account is no longer active.'
            : fresh.isSuspended
            ? 'This account is suspended. Contact your institute administrator.'
            : 'This account is temporarily locked.';
        notifyListeners();
        return false;
      }

      _currentUser = fresh;
      await _refreshIdleActivity();
      return true;
    } catch (e) {
      debugPrint('validateSession error: $e');
      return false;
    }
  }

  Future<void> _refreshIdleActivity() async {
    final persistedUserId = await _secureStorage.read(key: _sessionKeyUserId);
    if (persistedUserId == null || persistedUserId.isEmpty) return;
    await _secureStorage.write(
      key: _sessionKeyLastActivity,
      value: DateTime.now().toUtc().toIso8601String(),
    );
  }

  /// Changes the current user's password to [newPassword], clears the
  /// default-password flag, records the change timestamp in SQLite, and
  /// refreshes the secure session.
  ///
  /// Returns `false` when there is no current user.
  Future<bool> changePassword(String newPassword) async {
    if (_currentUser == null) return false;

    await _userRepository.updatePassword(_currentUser!.id, newPassword);

    _currentUser = _currentUser!.copyWith(isDefaultPassword: false);
    notifyListeners();
    return true;
  }

  // -------------------------------------------------------------------------
  // Email-based OTP password recovery (offline-capable)
  // -------------------------------------------------------------------------

  /// Issues a 6-digit OTP to [email] when an account with that address
  /// exists. The code is valid for 10 minutes and single-use; it is stored
  /// (bcrypt-hashed) in the local `password_reset_codes` table, so the flow
  /// works fully offline without an email provider.
  ///
  /// To avoid account enumeration the caller should show the same message
  /// regardless of the return value. Returns `true` when a code was actually
  /// issued (email found). In debug builds the issued code is exposed through
  /// [lastSentOtp] for manual testing.
  Future<bool> requestPasswordReset(String email) async {
    final normalized = email.trim().toLowerCase();
    final user = await _userRepository.getByEmail(normalized);
    if (user == null) return false;

    final code = _generateOtp();
    final now = DateTime.now().toUtc();
    final expiresAt = now.add(const Duration(minutes: 10));

    final db = await _databaseHelper.database;
    await db.execute('''CREATE TABLE IF NOT EXISTS password_reset_codes (
      email TEXT PRIMARY KEY,
      code_hash TEXT NOT NULL,
      attempts INTEGER NOT NULL DEFAULT 0,
      used_at TEXT,
      expires_at TEXT NOT NULL,
      created_at TEXT NOT NULL
    )''');

    await db.insert('password_reset_codes', {
      'email': normalized,
      'code_hash': BCrypt.hashpw(code, BCrypt.gensalt()),
      'expires_at': expiresAt.toIso8601String(),
      'created_at': now.toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);

    if (kDebugMode) _lastSentOtp = code;
    return true;
  }

  /// The OTP most recently issued by [requestPasswordReset] â€” debug builds
  /// only. Use only when no email provider is configured.
  String? _lastSentOtp;
  String? get lastSentOtp {
    assert(kDebugMode, 'lastSentOtp is available in debug builds only');
    return _lastSentOtp;
  }

  String _generateOtp() {
    final random = Random.secure();
    return List.generate(6, (_) => random.nextInt(10)).join();
  }

  /// Verifies [otp] for [email] and, on success, replaces the account's
  /// password with [newPassword] (bcrypt). The code is single-use.
  ///
  /// Returns `false` when no unused, unexpired code matches or the code is
  /// wrong (wrong attempts are counted; three wrong attempts consume the
  /// code).
  Future<bool> resetPasswordWithOtp(
    String email,
    String otp,
    String newPassword,
  ) async {
    final normalized = email.trim().toLowerCase();
    final db = await _databaseHelper.database;

    final rows = await db.query(
      'password_reset_codes',
      where: 'email = ? AND used_at IS NULL AND expires_at > ?',
      whereArgs: [normalized, DateTime.now().toUtc().toIso8601String()],
      limit: 1,
    );
    if (rows.isEmpty) return false;

    final row = rows.first;
    if (!BCrypt.checkpw(otp, row['code_hash'] as String)) {
      final attempts = (row['attempts'] as int? ?? 0) + 1;
      await db.update(
        'password_reset_codes',
        {'attempts': attempts},
        where: 'email = ?',
        whereArgs: [normalized],
      );
      if (attempts >= 3) {
        await db.update(
          'password_reset_codes',
          {'used_at': DateTime.now().toUtc().toIso8601String()},
          where: 'email = ?',
          whereArgs: [normalized],
        );
      }
      return false;
    }

    final user = await _userRepository.getByEmail(normalized);
    if (user == null) return false;

    await _userRepository.updatePassword(user.id, newPassword);

    await db.update(
      'password_reset_codes',
      {'used_at': DateTime.now().toUtc().toIso8601String()},
      where: 'email = ?',
      whereArgs: [normalized],
    );
    return true;
  }

  /// Creates a Supabase Auth account (best-effort). Returns `true` only when
  /// Supabase is configured and account creation succeeds.
  Future<bool> signUp({
    required String email,
    required String password,
    Map<String, dynamic>? data,
  }) async {
    if (!SupabaseConfig.isReady) return false;
    try {
      final res = await Supabase.instance.client.auth
          .signUp(email: email, password: password, data: data)
          .timeout(const Duration(seconds: 10));
      return res.user != null;
    } catch (e) {
      debugPrint('Supabase signUp failed: $e');
      return false;
    }
  }

  /// Logs the current user out and clears the saved session.
  ///
  /// When [clearSecure] is true (default) the secure-storage session keys are
  /// removed; otherwise they are retained (used for TTL-driven expiry).
  Future<void> logout({bool clearSecure = true}) async {
    // Best-effort cloud sign-out; local logout always proceeds.
    if (_cloudGateway.isReady) {
      try {
        await _cloudGateway.signOut();
      } catch (e) {
        debugPrint('Supabase signOut failed (continuing local logout): $e');
      }
    }

    _currentUser = null;
    _isHydrating = false;
    _rbacStore?.clear();
    PermissionService.instance.reset();
    SyncService.instance.resetCursorCache();
    if (clearSecure) {
      await _clearSecureSessionKeys();
    } else {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(AppConstants.prefUserId);
      await prefs.remove(AppConstants.prefUserRole);
    }
    notifyListeners();
  }

  /// Authenticates an email identifier against Supabase Auth, verifies an
  /// active `public.profiles` row, and upserts the user into local SQLite so
  /// subsequent logins work offline.
  Future<AuthenticationResult?> _loginViaSupabase(
    String email,
    String password,
  ) async {
    CloudAuthProfile? cloudAuth;
    try {
      cloudAuth = await _cloudGateway.signInWithPassword(
        email: email,
        password: password,
      );
    } catch (e) {
      debugPrint('Supabase email sign-in failed: $e');
      _lastAuthError = 'Invalid identifier or password.';
      return null;
    }

    if (cloudAuth == null) {
      _lastAuthError = 'Invalid identifier or password.';
      return null;
    }

    final profile = cloudAuth.profile;
    final publicUser = cloudAuth.publicUser;
    if (profile == null || profile.isEmpty) {
      await _bestEffortCloudSignOut();
      _lastAuthError = 'No active profile found for this account.';
      return null;
    }

    if (_isTruthy(profile['is_deleted']) ||
        _isTruthy(publicUser?['is_deleted'])) {
      await _bestEffortCloudSignOut();
      _lastAuthError = 'This account is no longer active.';
      return null;
    }

    if (_isTruthy(profile['is_suspended']) ||
        _isTruthy(publicUser?['is_suspended'])) {
      await _bestEffortCloudSignOut();
      _lastAuthError =
          'This account is suspended. Contact your institute administrator.';
      return null;
    }

    final instituteIdRaw = profile['institute_id']?.toString().trim();
    if (instituteIdRaw != null && instituteIdRaw.isNotEmpty) {
      await _adoptInstituteId(instituteIdRaw)
          .timeout(const Duration(seconds: 10));
    }
    final instituteId = (instituteIdRaw != null && instituteIdRaw.isNotEmpty)
        ? instituteIdRaw
        : SupabaseConfig.instituteId;

    final roleStr =
        (profile['role'] ?? publicUser?['role'])?.toString().trim() ?? '';
    final role = UserRole.fromString(roleStr.isEmpty ? 'teacher' : roleStr);

    final resolvedEmailRaw = (profile['email'] ?? publicUser?['email'])
        ?.toString()
        .trim();
    final resolvedEmail =
        (resolvedEmailRaw != null && resolvedEmailRaw.isNotEmpty)
        ? resolvedEmailRaw
        : email;

    final displayNameRaw =
        (profile['display_name'] ??
                profile['full_name'] ??
                publicUser?['display_name'])
            ?.toString()
            .trim();
    final displayName = (displayNameRaw != null && displayNameRaw.isNotEmpty)
        ? displayNameRaw
        : resolvedEmail;

    final usernameRaw = (publicUser?['username'] ?? profile['username'])
        ?.toString()
        .trim();
    final username = (usernameRaw != null && usernameRaw.isNotEmpty)
        ? usernameRaw
        : resolvedEmail;

    final userIdRaw = (publicUser?['id'] ?? profile['id'])?.toString().trim();
    final candidateUserId = (userIdRaw != null && userIdRaw.isNotEmpty)
        ? userIdRaw
        : cloudAuth.authUserId;

    final user = await _upsertCloudUser(
      candidateId: candidateUserId,
      authUserId: cloudAuth.authUserId,
      username: username,
      password: password,
      displayName: displayName,
      email: resolvedEmail,
      role: role,
      instituteId: instituteId,
      rollNo: publicUser?['roll_no']?.toString(),
      employeeId: publicUser?['employee_id']?.toString(),
      photoPath: (publicUser?['photo_path'] ?? profile['photo_path'])
          ?.toString(),
      photoPathProvided:
          (publicUser?.containsKey('photo_path') ?? false) ||
          profile.containsKey('photo_path'),
    );

    return AuthenticationResult(user: user);
  }

  Future<void> _bestEffortCloudSignOut() async {
    try {
      await _cloudGateway.signOut();
    } catch (_) {}
  }

  static bool _isTruthy(dynamic value) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    if (value is String) {
      final lower = value.trim().toLowerCase();
      return lower == 'true' || lower == '1';
    }
    return false;
  }

  Future<User> _upsertCloudUser({
    required String candidateId,
    required String authUserId,
    required String username,
    required String password,
    required String displayName,
    required String email,
    required UserRole role,
    required String instituteId,
    String? rollNo,
    String? employeeId,
    String? photoPath,
    bool photoPathProvided = false,
  }) async {
    final db = await _databaseHelper.database.timeout(
      const Duration(seconds: 10),
    );
    final columns = await _usersTableColumns(db);
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final passwordHash = BCrypt.hashpw(password, BCrypt.gensalt());

    final existing = await db.query(
      'users',
      where: 'id = ? OR username = ?',
      whereArgs: [candidateId, username],
      limit: 1,
    );

    final userId = existing.isNotEmpty
        ? existing.first['id'].toString()
        : candidateId;

    final row = <String, dynamic>{
      'id': userId,
      'username': username,
      'password_hash': passwordHash,
      'display_name': displayName,
      'email': email,
      'role': role.value,
      'updated_at': nowIso,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      if (columns.contains('institute_id')) 'institute_id': instituteId,
      if (columns.contains('is_synced')) 'is_synced': 1,
      if (columns.contains('auth_user_id')) 'auth_user_id': authUserId,
      if (columns.contains('is_default_password')) 'is_default_password': 0,
      if (columns.contains('is_suspended')) 'is_suspended': 0,
      if (columns.contains('failed_login_attempts')) 'failed_login_attempts': 0,
      if (columns.contains('locked_until')) 'locked_until': null,
      if (columns.contains('roll_no') && rollNo != null) 'roll_no': rollNo,
      if (columns.contains('employee_id') && employeeId != null)
        'employee_id': employeeId,
      if (columns.contains('photo_path') &&
          (photoPathProvided || existing.isNotEmpty))
        'photo_path': photoPathProvided
            ? photoPath
            : existing.first['photo_path'],
    };

    if (existing.isNotEmpty) {
      await db.update('users', row, where: 'id = ?', whereArgs: [userId]);
      row['created_at'] = existing.first['created_at'] ?? nowIso;
    } else {
      row['created_at'] = nowIso;
      await db.insert(
        'users',
        row,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }

    return User.fromMap(row);
  }

  /// Attempts a Supabase password sign-in for [user]'s email.
  ///
  /// On success the tenant id from the user's `institute_id` metadata is
  /// adopted centrally (persisted + re-tagged locally). Any failure — not
  /// configured, offline, wrong cloud account — is swallowed: the caller
  /// keeps working with the local session only.
  Future<void> _signInToSupabase(User user, String password) async {
    if (!SupabaseConfig.isReady || user.email.isEmpty) return;
    try {
      final res = await Supabase.instance.client.auth
          .signInWithPassword(email: user.email, password: password)
          .timeout(const Duration(seconds: 10));
      final cloudUser = res.user;
      if (cloudUser == null) return;

      final metadata = cloudUser.userMetadata;
      final instituteId = metadata?['institute_id']?.toString();
      if (instituteId != null && instituteId.isNotEmpty) {
        await _adoptInstituteId(instituteId)
            .timeout(const Duration(seconds: 10));
      }
    } catch (e) {
      debugPrint('Supabase sign-in failed; continuing with local session: $e');
    }
  }

  /// Centralizes [instituteId]: persists it and updates [SupabaseConfig].
  ///
  /// Local rows are deliberately NOT re-tagged to the cloud tenant here:
  /// `institute_id` is a server-controlled field bound to the user's
  /// `public.profiles` row, and SyncService stamps payloads from that
  /// verified profile at drain time. Cross-tenant logins must never silently
  /// re-stamp local records (retagLocalRows removed).
  Future<void> _adoptInstituteId(String instituteId) async {
    if (instituteId == SupabaseConfig.instituteId) return;
    SupabaseConfig.instituteId = instituteId;
    SyncService.instance.resetCursorCache();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(AppConstants.prefInstituteId, instituteId);
  }

  /// Updates the current user's display name and email.
  Future<void> updateProfile({
    required String displayName,
    required String email,
  }) async {
    if (_currentUser == null) return;

    await _userRepository.updateProfile(
      id: _currentUser!.id,
      displayName: displayName.trim(),
      email: email.trim(),
    );

    _currentUser = _currentUser!.copyWith(
      displayName: displayName.trim(),
      email: email.trim(),
    );
    notifyListeners();
  }

  /// Updates the cached `photoPath` on the currently signed-in user and
  /// notifies listeners so avatars across the shell refresh immediately.
  void updateCurrentUserPhotoPath(String? photoPath) {
    if (_currentUser == null) return;
    _currentUser = _currentUser!.copyWith(photoPath: photoPath);
    notifyListeners();
  }

  /// Refreshes the signed-in user's photo reference after a remote users pull.
  Future<void> refreshCurrentUserPhotoPath() async {
    final currentUser = _currentUser;
    if (currentUser == null) return;

    final refreshed = await _userRepository.getById(currentUser.id);
    if (refreshed == null) return;
    final photoPath = refreshed.photoPath;
    if (_currentUser?.id == currentUser.id &&
        _currentUser?.photoPath != photoPath) {
      updateCurrentUserPhotoPath(photoPath);
    }
  }

  // -------------------------------------------------------------------------
  // Secure-storage session helpers
  // -------------------------------------------------------------------------

  static const String _sessionKeyUserId = 'session_user_id';
  static const String _sessionKeyUserRole = 'session_user_role';
  static const String _sessionKeyExpiresAt = 'session_expires_at';
  static const String _sessionKeyLastActivity = 'session_last_activity';
  static const String _sessionKeyRememberMe = 'session_remember_me';

  /// Deletes all persisted session keys, swallowing storage errors so recovery
  /// after Keystore corruption never throws.
  Future<void> _clearSecureSessionKeys() async {
    for (final key in const [
      _sessionKeyUserId,
      _sessionKeyUserRole,
      _sessionKeyExpiresAt,
      _sessionKeyLastActivity,
      _sessionKeyRememberMe,
    ]) {
      try {
        await _secureStorage
            .delete(key: key)
            .timeout(const Duration(seconds: 10));
      } catch (e) {
        debugPrint('Failed to clear secure storage key "$key": $e');
      }
    }
  }

  /// Migrates a legacy plaintext session from SharedPreferences into
  /// flutter_secure_storage (one-time), then removes the plaintext keys.
  /// No-op when there is no legacy session or secure storage is already
  /// populated.
  Future<void> _migrateLegacySession(SharedPreferences prefs) async {
    final legacyUserId = prefs.getString(AppConstants.prefUserId);
    final legacyRole = prefs.getString(AppConstants.prefUserRole);
    final secureUserId = await _secureStorage.read(key: _sessionKeyUserId);

    // Already migrated or secure session exists: just clean up plaintext.
    if (secureUserId != null && secureUserId.isNotEmpty) {
      await prefs.remove(AppConstants.prefUserId);
      await prefs.remove(AppConstants.prefUserRole);
      return;
    }

    if (legacyUserId != null && legacyUserId.isNotEmpty) {
      await _secureStorage.write(key: _sessionKeyUserId, value: legacyUserId);
      if (legacyRole != null && legacyRole.isNotEmpty) {
        await _secureStorage.write(key: _sessionKeyUserRole, value: legacyRole);
      }
      // Conservative expiry/activity values for migrated sessions: treat as
      // created now so the full TTL window applies going forward.
      final now = DateTime.now().toUtc();
      await _secureStorage.write(
        key: _sessionKeyExpiresAt,
        value: now.add(_absoluteTtl).toIso8601String(),
      );
      await _secureStorage.write(
        key: _sessionKeyLastActivity,
        value: now.toIso8601String(),
      );
      await _secureStorage.write(key: _sessionKeyRememberMe, value: 'true');
    }

    await prefs.remove(AppConstants.prefUserId);
    await prefs.remove(AppConstants.prefUserRole);
  }
}
