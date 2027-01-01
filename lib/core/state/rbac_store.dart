import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide User;

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/config/supabase_config.dart';
import 'package:attendance_app/core/models/permission.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/models/user.dart';
import 'package:attendance_app/core/models/user_permission_override.dart';
import 'package:attendance_app/core/repositories/permission_repository.dart';
import 'package:attendance_app/core/repositories/role_repository.dart';
import 'package:attendance_app/core/repositories/user_repository.dart';
import 'package:attendance_app/core/repositories/user_role_repository.dart';
import 'package:attendance_app/core/repositories/user_permission_override_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';

/// Cached RBAC grants for the signed-in user.
///
/// Loaded from the local database by [loadForUser] after a successful login
/// and kept in sync by the RBAC repositories. Exposed to the widget layer
/// (e.g. [PermissionGuard]) via `provider`.
///
/// Enforces strict fail-closed checks: if `currentUserId == null`, the user is
/// suspended, or the store is unauthenticated/unloaded, all permission checks
/// ([hasPermission], [hasAnyPermission], [hasAllPermissions]) immediately
/// return `false`.
class RBACStore extends ChangeNotifier {
  RBACStore({
    RoleRepository? roleRepository,
    UserRoleRepository? userRoleRepository,
    PermissionRepository? permissionRepository,
    UserRepository? userRepository,
    UserPermissionOverrideRepository? overrideRepository,
  }) : _roleRepository = roleRepository ?? RoleRepository(),
       _userRoleRepository = userRoleRepository ?? UserRoleRepository(),
       _permissionRepository = permissionRepository ?? PermissionRepository(),
       _userRepository = userRepository ?? UserRepository(),
       _overrideRepository =
           overrideRepository ?? UserPermissionOverrideRepository();

  final RoleRepository _roleRepository;
  final UserRoleRepository _userRoleRepository;
  final PermissionRepository _permissionRepository;
  final UserRepository _userRepository;
  final UserPermissionOverrideRepository _overrideRepository;

  String? _currentUserId;
  bool _isLoaded = false;
  bool? _overrideIsLoaded;
  bool _isSuspended = false;
  List<Role> _currentUserRoles = const [];
  List<String> _currentUserDepartmentIds = const [];
  String? _activeRoleCode;

  /// Id of the signed-in user whose grants are cached, or `null`.
  String? get currentUserId =>
      _currentUserId ?? PermissionService.instance.currentUserId;

  /// Union of permission codes held by the current user's roles. Coarse-grained
  /// — suitable for UI show/hide. Use [hasPermission] for department-accurate
  /// enforcement.
  Set<String> get currentUserPermissions {
    if (currentUserId == null || !isAuthenticated || !isLoaded || isSuspended) {
      return const <String>{};
    }
    return PermissionService.instance.permissionsForUser(currentUserId);
  }

  /// Roles currently assigned to the signed-in user.
  List<Role> get currentUserRoles => List.unmodifiable(_currentUserRoles);

  /// Departments the signed-in user is scoped to (department-scoped roles such
  /// as HOD).
  List<String> get currentUserDepartmentIds =>
      List.unmodifiable(_currentUserDepartmentIds);

  String? get activeRoleCode => _activeRoleCode;

  /// Switches the active staff role. Owner/student remains Owner unless the
  /// user explicitly uses the Student Portal.
  void setActiveRoleCode(String? roleCode) {
    if (roleCode != null &&
        !_currentUserRoles.any((role) => role.code == roleCode) &&
        roleCode != 'super_admin') {
      return;
    }
    _activeRoleCode = roleCode;
    PermissionService.instance.setActiveRoleCode(roleCode);
    notifyListeners();
  }

  /// All non-deleted roles in the catalogue.
  List<Role> get roles => PermissionService.instance.roles.toList();

  /// All non-deleted permissions in the catalogue.
  List<Permission> get permissions =>
      PermissionService.instance.permissions.toList();

  /// Whether a user's session is currently authenticated and active.
  bool get isAuthenticated => currentUserId != null && !isSuspended;

  /// Whether grants are currently loaded for the authenticated user.
  bool get isLoaded =>
      _overrideIsLoaded ??
      (_isLoaded ||
          (_currentUserId != null) ||
          (PermissionService.instance.currentUserId != null));

  set isLoaded(bool value) {
    _overrideIsLoaded = value;
    _isLoaded = value;
    notifyListeners();
  }

  /// Whether the current user is marked as suspended.
  bool get isSuspended =>
      _isSuspended ||
      (currentUserId != null &&
          PermissionService.instance.isUserSuspended(currentUserId!));

  set isSuspended(bool value) {
    _isSuspended = value;
    final uid = currentUserId;
    if (uid != null) {
      PermissionService.instance.setUserSuspended(uid, value);
    }
    notifyListeners();
  }

  String _grantSnapshotFor(String userId) {
    final roleSignature = _currentUserRoles
        .map(
          (r) =>
              '${r.id}|${r.code}|${r.name}|${r.isInstituteWide}|${r.isDeleted}',
        )
        .join(',');
    final deptSignature = _currentUserDepartmentIds.join(',');
    final permList =
        PermissionService.instance.permissionsForUser(userId).toList()..sort();
    final permSignature = permList.join(',');
    return '$userId|$_isSuspended|$_isLoaded|$_overrideIsLoaded|$_activeRoleCode|$roleSignature|$deptSignature|$permSignature';
  }

  /// Loads the roles, department scopes and permission grants for [userId]
  /// into the [PermissionService] cache and notifies listeners.
  ///
  /// When [silent] is `true`, keeps existing loaded state active while
  /// refreshing in the background and skips [notifyListeners] when the user's
  /// roles, department scopes, permissions, and suspension status are unchanged.
  ///
  /// [fallbackRole] is accepted for backward signature compatibility but is
  /// never elevated to grant permissions: when neither local SQLite nor
  /// Supabase can supply RBAC rows, [RBACStore] fails closed with empty roles
  /// and an empty permission set.
  Future<void> loadForUser(
    String userId, {
    User? user,
    bool isSuspended = false,
    UserRole? fallbackRole,
    bool silent = false,
  }) async {
    final previousSnapshot = silent ? _grantSnapshotFor(userId) : null;
    if (_currentUserId != null && _currentUserId != userId) {
      _activeRoleCode = null;
      PermissionService.instance.setActiveRoleCode(null);
    }
    _currentUserId = userId;
    PermissionService.instance.currentUserId = userId;
    if (!silent) {
      _overrideIsLoaded = false;
      _isLoaded = false;
    }

    // Check user suspension status
    bool userSuspended = isSuspended || (user?.isSuspended ?? false);
    if (!userSuspended) {
      try {
        final dbUser = await _userRepository.getById(userId);
        if (dbUser != null && dbUser.isSuspended) {
          userSuspended = true;
        }
        if (dbUser != null && dbUser.isDeleted) {
          PermissionService.instance.setUserDeleted(userId, true);
        } else {
          PermissionService.instance.setUserDeleted(userId, false);
        }
      } catch (_) {
        userSuspended = PermissionService.instance.isUserSuspended(userId);
      }
    }
    _isSuspended = userSuspended;
    PermissionService.instance.setUserSuspended(userId, userSuspended);

    if (userSuspended) {
      _currentUserRoles = const [];
      _currentUserDepartmentIds = const [];
      _isLoaded = true;
      _overrideIsLoaded = null;
      if (!silent || previousSnapshot != _grantSnapshotFor(userId)) {
        notifyListeners();
      }
      return;
    }

    // On Flutter Web `sqflite` is unavailable, so prefer the cloud path. On
    // native platforms load from SQLite first and fall back to the cloud when
    // the local database is unavailable or empty.
    bool loaded = false;
    if (!kIsWeb) {
      try {
        await _loadFromSqlite(userId);
        loaded =
            PermissionService.instance.roleIdsForUser(userId).isNotEmpty &&
            PermissionService.instance.permissions.isNotEmpty;
      } catch (e) {
        debugPrint('RBACStore SQLite load failed, falling back to cloud: $e');
      }
    }

    if (!loaded && SupabaseConfig.isReady) {
      try {
        await _loadFromSupabase(userId);
        loaded =
            PermissionService.instance.roleIdsForUser(userId).isNotEmpty &&
            PermissionService.instance.permissions.isNotEmpty;
      } catch (e) {
        debugPrint('RBACStore Supabase load failed: $e');
      }
    }

    if (!loaded) {
      // Fail closed: never grant elevated permissions when RBAC rows are absent.
      _applyFallbackRole(userId, fallbackRole ?? user?.role);
    }

    _isLoaded = true;
    _overrideIsLoaded = null;
    if (!silent || previousSnapshot != _grantSnapshotFor(userId)) {
      notifyListeners();
    }
  }

  /// Loads RBAC grants from local SQLite (desktop/mobile). This is the
  /// pre-existing behaviour and runs only when `!kIsWeb`.
  Future<void> _loadFromSqlite(String userId) async {
    // Load the full role + permission catalogues once.
    final roles = await _roleRepository.getAll();
    final permissions = await _permissionRepository.getAll();
    PermissionService.instance.loadRoles(roles);
    PermissionService.instance.loadPermissions(permissions);

    // Role → permission grants.
    final roleGrants = <String, Set<String>>{};
    for (final role in roles) {
      roleGrants[role.id] = await _roleRepository.getPermissionCodesForRole(
        role.id,
      );
    }
    PermissionService.instance.loadRolePermissions(roleGrants);

    // User → role assignments.
    final assignments = await _userRoleRepository.getAssignmentsForUser(userId);
    final roleIds = assignments
        .where((a) => !a.isDeleted)
        .map((a) => a.roleId)
        .toSet();
    PermissionService.instance.setUserRoles(userId, roleIds);
    _currentUserRoles = roles.where((r) => roleIds.contains(r.id)).toList()
      ..sort((a, b) => a.name.compareTo(b.name));

    // User → department scopes.
    final depts = await _userRoleRepository.getDepartmentsForUser(userId);
    PermissionService.instance.setUserDepartments(userId, depts);
    _currentUserDepartmentIds = depts.toList()..sort();

    final overrides = await _overrideRepository.getForUser(userId);
    PermissionService.instance.setUserPermissionOverrides(userId, overrides);
    _setDefaultActiveRole();
  }

  /// Hydrates RBAC grants from Supabase (`roles`, `permissions`,
  /// `role_permissions`, `user_roles`, `user_departments`). Used on Flutter Web
  /// and whenever SQLite is unavailable.
  Future<void> _loadFromSupabase(String userId) async {
    final client = Supabase.instance.client;

    // Roles catalogue (non-deleted).
    final roleRows = await client
        .from('roles')
        .select()
        .timeout(const Duration(seconds: 10));
    final roles = (roleRows as List)
        .map((r) => Role.fromMap(Map<String, dynamic>.from(r)))
        .where((r) => !r.isDeleted)
        .toList();

    // Permissions catalogue (non-deleted).
    final permRows = await client
        .from('permissions')
        .select()
        .timeout(const Duration(seconds: 10));
    final permissions = (permRows as List)
        .map((p) => Permission.fromMap(Map<String, dynamic>.from(p)))
        .where((p) => !p.isDeleted)
        .toList();

    PermissionService.instance.loadRoles(roles);
    PermissionService.instance.loadPermissions(permissions);

    // Build a permission id -> code lookup so `role_permissions` rows that
    // store `permission_id` (UUID) instead of `permission_code` (text) can
    // still be resolved to a grant code.
    final permCodeById = {for (final p in permissions) p.id: p.code};

    // Role → permission grants.
    final grantRows = await client
        .from('role_permissions')
        .select()
        .timeout(const Duration(seconds: 10));
    final roleGrants = <String, Set<String>>{};
    for (final role in roles) {
      roleGrants[role.id] = <String>{};
    }
    for (final row in (grantRows as List)) {
      // Ignore soft-deleted grants.
      final isDeleted = row['is_deleted'];
      if (isDeleted == true || isDeleted == 1) continue;
      final roleId = row['role_id'] as String?;
      final permId = row['permission_id'] as String?;
      final code =
          (row['permission_code'] as String?) ??
          (permId != null ? permCodeById[permId] : null);
      if (roleId == null || code == null) continue;
      roleGrants.putIfAbsent(roleId, () => <String>{}).add(code);
    }
    PermissionService.instance.loadRolePermissions(roleGrants);

    // User → role assignments (active only, ignore soft-deleted rows).
    final urRows = await client
        .from('user_roles')
        .select()
        .eq('user_id', userId)
        .timeout(const Duration(seconds: 10));
    final roleIds = (urRows as List)
        .where((r) {
          final isDeleted = r['is_deleted'];
          return isDeleted != true && isDeleted != 1;
        })
        .map((r) => r['role_id'] as String?)
        .whereType<String>()
        .toSet();
    PermissionService.instance.setUserRoles(userId, roleIds);
    _currentUserRoles = roles.where((r) => roleIds.contains(r.id)).toList()
      ..sort((a, b) => a.name.compareTo(b.name));

    // User → department scopes (ignore soft-deleted rows).
    final deptRows = await client
        .from('user_departments')
        .select()
        .eq('user_id', userId)
        .timeout(const Duration(seconds: 10));
    final depts = (deptRows as List)
        .where((r) {
          final isDeleted = r['is_deleted'];
          return isDeleted != true && isDeleted != 1;
        })
        .map((r) => r['department_id'] as String?)
        .whereType<String>()
        .toSet();
    PermissionService.instance.setUserDepartments(userId, depts);
    _currentUserDepartmentIds = depts.toList()..sort();

    try {
      final overrideRows = await client
          .from('user_permission_overrides')
          .select()
          .eq('user_id', userId)
          .timeout(const Duration(seconds: 10));
      final overrides = (overrideRows as List)
          .map(
            (row) =>
                UserPermissionOverride.fromMap(Map<String, dynamic>.from(row)),
          )
          .where((override) => !override.isDeleted)
          .toList();
      PermissionService.instance.setUserPermissionOverrides(userId, overrides);
    } catch (e) {
      debugPrint('RBACStore override hydration failed: $e');
      PermissionService.instance.setUserPermissionOverrides(
        userId,
        const <UserPermissionOverride>[],
      );
    }
    _setDefaultActiveRole();
  }

  void _setDefaultActiveRole() {
    const priority = <String>[
      'super_admin',
      'admin',
      'hod',
      'teacher',
      'student',
    ];
    final codes = _currentUserRoles.map((role) => role.code).toSet();
    if (_activeRoleCode != null && codes.contains(_activeRoleCode)) {
      PermissionService.instance.setActiveRoleCode(_activeRoleCode);
      return;
    }
    final selected = priority.firstWhere(
      (code) => codes.contains(code),
      orElse: () => '',
    );
    _activeRoleCode = selected.isEmpty ? null : selected;
    PermissionService.instance.setActiveRoleCode(_activeRoleCode);
  }

  /// Fails closed when neither SQLite nor Supabase can supply RBAC rows:
  /// clears roles, permissions, role→permission grants, and department scopes
  /// so missing RBAC data never grants elevated access.
  void _applyFallbackRole(String userId, UserRole? role) {
    PermissionService.instance.loadRoles(const <Role>[]);
    PermissionService.instance.loadPermissions(const <Permission>[]);
    PermissionService.instance.loadRolePermissions(
      const <String, Iterable<String>>{},
    );
    PermissionService.instance.setUserRoles(userId, const <String>{});
    PermissionService.instance.setUserDepartments(userId, const <String>{});

    _currentUserRoles = const [];
    _currentUserDepartmentIds = const [];
    _activeRoleCode = null;
    PermissionService.instance.setActiveRoleCode(null);
    PermissionService.instance.setUserPermissionOverrides(
      userId,
      const <UserPermissionOverride>[],
    );
  }

  /// Re-loads grants for the current user silently, skipping
  /// [notifyListeners] when roles, department scopes, permissions, and
  /// suspension status are unchanged. No-op when no user is loaded.
  Future<void> refresh({bool silent = true}) async {
    if (_currentUserId != null) {
      await loadForUser(_currentUserId!, silent: silent);
    }
  }

  /// Clears cached grants. Call on logout.
  void clear() {
    _currentUserId = null;
    PermissionService.instance.currentUserId = null;
    _currentUserRoles = const [];
    _currentUserDepartmentIds = const [];
    _isLoaded = false;
    _overrideIsLoaded = null;
    _isSuspended = false;
    _activeRoleCode = null;
    PermissionService.instance.setActiveRoleCode(null);
    PermissionService.instance.reset();
    notifyListeners();
  }

  /// Returns `true` when the current user holds [permission].
  ///
  /// Enforces strict fail-closed checks: immediately returns `false` if
  /// `currentUserId == null`, the user is suspended, or the store is
  /// unauthenticated/unloaded.
  ///
  /// When [departmentId] is supplied, department-scoped roles (e.g. HOD, Lab
  /// In-Charge, Assistant and custom department roles) are only satisfied if
  /// the current user is assigned to that department, unless the caller is the
  /// record owner (`ownerUserId != null && ownerUserId == currentUserId`).
  ///
  /// [classId] is accepted for signature compatibility and reserved for future
  /// class-level scoping. When [userId] is supplied it overrides the effective
  /// user id passed through to [PermissionService.hasPermission].
  bool hasPermission(
    String permission, {
    String? userId,
    String? departmentId,
    String? classId,
    String? ownerUserId,
  }) {
    if (currentUserId == null || !isAuthenticated || !isLoaded || isSuspended) {
      return false;
    }
    return PermissionService.instance.hasPermission(
      permission,
      userId: userId ?? currentUserId,
      departmentId: departmentId,
      classId: classId,
      ownerUserId: ownerUserId,
    );
  }

  /// Returns `true` when the current user holds *all* of [permissions].
  ///
  /// Enforces strict fail-closed checks: immediately returns `false` if
  /// `currentUserId == null`, the user is suspended, the store is
  /// unauthenticated/unloaded, or [permissions] is empty.
  bool hasAllPermissions(Iterable<String> permissions, {String? departmentId}) {
    if (currentUserId == null ||
        !isAuthenticated ||
        !isLoaded ||
        isSuspended ||
        permissions.isEmpty) {
      return false;
    }
    return permissions.every(
      (p) => hasPermission(p, departmentId: departmentId),
    );
  }

  /// Returns `true` when the current user holds *any* of [permissions].
  ///
  /// Enforces strict fail-closed checks: immediately returns `false` if
  /// `currentUserId == null`, the user is suspended, the store is
  /// unauthenticated/unloaded, or [permissions] is empty.
  bool hasAnyPermission(Iterable<String> permissions, {String? departmentId}) {
    if (currentUserId == null ||
        !isAuthenticated ||
        !isLoaded ||
        isSuspended ||
        permissions.isEmpty) {
      return false;
    }
    return permissions.any((p) => hasPermission(p, departmentId: departmentId));
  }
}
