import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bcrypt/bcrypt.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:attendance_app/core/config/supabase_config.dart';
import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/repositories/permission_repository.dart';
import 'package:attendance_app/core/repositories/role_repository.dart';
import 'package:attendance_app/core/repositories/user_repository.dart';
import 'package:attendance_app/core/repositories/user_role_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/state/auth_store.dart';
import 'package:attendance_app/core/state/rbac_store.dart';
import 'package:attendance_app/core/utils/uuid_utils.dart';

Future<Database> openUsersDb() async {
  final db = await databaseFactory.openDatabase(inMemoryDatabasePath);
  await db.execute('''CREATE TABLE users (
    id TEXT PRIMARY KEY,
    username TEXT NOT NULL UNIQUE,
    roll_no TEXT,
    employee_id TEXT UNIQUE,
    password_hash TEXT NOT NULL,
    display_name TEXT NOT NULL,
    email TEXT NOT NULL,
    role TEXT NOT NULL DEFAULT 'admin',
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    sync_status TEXT NOT NULL,
    is_deleted INTEGER NOT NULL DEFAULT 0,
    institute_id TEXT NOT NULL DEFAULT '${AppConstants.defaultInstituteId}',
    is_synced INTEGER NOT NULL DEFAULT 0,
    auth_user_id TEXT,
    is_default_password INTEGER DEFAULT 0,
    is_suspended INTEGER DEFAULT 0,
    suspended_at TEXT,
    suspended_reason TEXT,
    failed_login_attempts INTEGER DEFAULT 0,
    locked_until TEXT,
    password_changed_at TEXT,
    last_login_at TEXT,
    session_expires_at TEXT,
    photo_path TEXT
  )''');
  await db.execute('''CREATE TABLE IF NOT EXISTS password_reset_codes (
    email TEXT PRIMARY KEY,
    code_hash TEXT NOT NULL,
    attempts INTEGER NOT NULL DEFAULT 0,
    used_at TEXT,
    expires_at TEXT NOT NULL,
    created_at TEXT NOT NULL
  )''');
  return db;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  group('AuthStore session and guard logic', () {
    late DatabaseHelper dbHelper;
    late UserRepository repo;
    late AuthStore store;

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;

      final db = await openUsersDb();
      dbHelper = DatabaseHelper.forTesting(db);
      repo = UserRepository(dbHelper: dbHelper);
      store = AuthStore(
        userRepository: repo,
        secureStorage: FakeSecureStorage(),
        databaseHelper: dbHelper,
      );
    });

    tearDown(() async {
      await store.logout(clearSecure: true);
      await dbHelper.close();
    });

    Future<String> insertActiveUser({
      required String username,
      required String password,
      String? rollNo,
      String? employeeId,
      String email = '',
      bool isSuspended = false,
      String? photoPath,
    }) async {
      final id = UuidUtils.generate();
      final hash = BCrypt.hashpw(password, BCrypt.gensalt());
      await dbHelper.insert('users', {
        'id': id,
        'username': username,
        'roll_no': rollNo,
        'employee_id': employeeId,
        'password_hash': hash,
        'display_name': username,
        'email': email,
        'role': 'teacher',
        'created_at': DateTime.now().toUtc().toIso8601String(),
        'updated_at': DateTime.now().toUtc().toIso8601String(),
        'sync_status': 'SYNCED',
        'is_deleted': 0,
        'is_suspended': isSuspended ? 1 : 0,
        'photo_path': photoPath,
      });
      return id;
    }

    test('login stores session tokens in secure storage', () async {
      await insertActiveUser(username: 'jsmith', password: 'Pass123!');

      final user = await store.login('jsmith', 'Pass123!');
      expect(user, isNotNull);
      expect(store.isLoggedIn, isTrue);

      final storedId = await store.sessionStorage.read(key: 'session_user_id');
      expect(storedId, equals(user!.id));
      final storedRole = await store.sessionStorage.read(
        key: 'session_user_role',
      );
      expect(storedRole, equals('teacher'));
      final storedExpires = await store.sessionStorage.read(
        key: 'session_expires_at',
      );
      expect(storedExpires, isNotNull);
      final storedRemember = await store.sessionStorage.read(
        key: 'session_remember_me',
      );
      expect(storedRemember, equals('true'));
    });

    test('login blocks suspended account', () async {
      await insertActiveUser(
        username: 'suspended',
        password: 'Pass123!',
        isSuspended: true,
      );

      final user = await store.login('suspended', 'Pass123!');
      expect(user, isNull);
      expect(store.isLoggedIn, isFalse);
      expect(store.lastAuthError, contains('suspended'));
    });

    test('login blocks locked account', () async {
      final id = UuidUtils.generate();
      final hash = BCrypt.hashpw('Pass123!', BCrypt.gensalt());
      final lockUntil = DateTime.now()
          .toUtc()
          .add(const Duration(hours: 1))
          .toIso8601String();
      await dbHelper.insert('users', {
        'id': id,
        'username': 'locked',
        'roll_no': null,
        'employee_id': null,
        'password_hash': hash,
        'display_name': 'Locked',
        'email': '',
        'role': 'teacher',
        'created_at': DateTime.now().toUtc().toIso8601String(),
        'updated_at': DateTime.now().toUtc().toIso8601String(),
        'sync_status': 'SYNCED',
        'is_deleted': 0,
        'failed_login_attempts': 5,
        'locked_until': lockUntil,
      });

      final user = await store.login('locked', 'Pass123!');
      expect(user, isNull);
      expect(store.lastAuthError, contains('locked'));
    });

    test('init restores session from secure storage', () async {
      final id = await insertActiveUser(
        username: 'jsmith',
        password: 'Pass123!',
        photoPath: 'inst/users/restored.jpg',
      );

      final user = await store.login('jsmith', 'Pass123!');
      expect(user, isNotNull);
      expect(user?.photoPath, 'inst/users/restored.jpg');
      final storage = store.sessionStorage;
      await dbHelper.update(
        'users',
        data: {'photo_path': 'inst/users/$id-updated.jpg'},
        where: 'id = ?',
        whereArgs: [id],
      );
      await store.refreshCurrentUserPhotoPath();
      expect(store.currentUser?.photoPath, 'inst/users/$id-updated.jpg');

      final store2 = AuthStore(
        userRepository: repo,
        secureStorage: storage,
        databaseHelper: dbHelper,
      );
      await store2.init();

      expect(store2.isLoggedIn, isTrue);
      expect(store2.currentUser?.username, equals('jsmith'));
      expect(store2.currentUser?.photoPath, 'inst/users/$id-updated.jpg');
    });

    test(
      'init rejects restored session when account is suspended in DB',
      () async {
        final id = await insertActiveUser(
          username: 'jsmith',
          password: 'Pass123!',
        );

        final user = await store.login('jsmith', 'Pass123!');
        expect(user, isNotNull);

        await dbHelper.update(
          'users',
          data: {
            'is_suspended': 1,
            'suspended_at': DateTime.now().toUtc().toIso8601String(),
            'suspended_reason': 'Policy violation',
          },
          where: 'id = ?',
          whereArgs: [id],
        );

        final storage = store.sessionStorage;
        final store2 = AuthStore(
          userRepository: repo,
          secureStorage: storage,
          databaseHelper: dbHelper,
        );
        await store2.init();

        expect(store2.isLoggedIn, isFalse);
        expect(store2.lastAuthError, contains('suspended'));
      },
    );

    test('validateSession blocks after DB marks account suspended', () async {
      await insertActiveUser(username: 'jsmith', password: 'Pass123!');

      final user = await store.login('jsmith', 'Pass123!');
      expect(user, isNotNull);
      expect(store.isLoggedIn, isTrue);

      await dbHelper.update(
        'users',
        data: {'is_suspended': 1},
        where: 'id = ?',
        whereArgs: [user!.id],
      );

      final stillValid = await store.validateSession();
      expect(stillValid, isFalse);
      expect(store.isLoggedIn, isFalse);
      expect(store.lastAuthError, contains('suspended'));
    });

    test('validateSession keeps active session valid', () async {
      await insertActiveUser(username: 'jsmith', password: 'Pass123!');

      final user = await store.login('jsmith', 'Pass123!');
      expect(user, isNotNull);

      final stillValid = await store.validateSession();
      expect(stillValid, isTrue);
      expect(store.isLoggedIn, isTrue);
    });

    test('requestPasswordReset issues OTP for existing email', () async {
      await insertActiveUser(
        username: 'jsmith',
        password: 'Pass123!',
        email: 'jsmith@institute.edu',
      );

      final sent = await store.requestPasswordReset('jsmith@institute.edu');
      expect(sent, isTrue);
      expect(store.lastSentOtp, isNotNull);
      expect(store.lastSentOtp!.length, equals(6));
    });

    test('requestPasswordReset returns false for unknown email', () async {
      final sent = await store.requestPasswordReset('nobody@institute.edu');
      expect(sent, isFalse);
    });

    test('resetPasswordWithOtp succeeds with valid code', () async {
      await insertActiveUser(
        username: 'jsmith',
        password: 'OldPass1!',
        email: 'jsmith@institute.edu',
      );

      final sent = await store.requestPasswordReset('jsmith@institute.edu');
      expect(sent, isTrue);

      final otp = store.lastSentOtp!;
      final reset = await store.resetPasswordWithOtp(
        'jsmith@institute.edu',
        otp,
        'NewPass123!',
      );
      expect(reset, isTrue);

      final login1 = await store.login('jsmith', 'OldPass1!');
      expect(login1, isNull);

      final login2 = await store.login('jsmith', 'NewPass123!');
      expect(login2, isNotNull);
    });

    test('resetPasswordWithOtp rejects wrong code', () async {
      await insertActiveUser(
        username: 'jsmith',
        password: 'Pass123!',
        email: 'jsmith@institute.edu',
      );

      await store.requestPasswordReset('jsmith@institute.edu');

      final reset = await store.resetPasswordWithOtp(
        'jsmith@institute.edu',
        '000000',
        'NewPass123!',
      );
      expect(reset, isFalse);
    });

    test('logout clears secure storage session', () async {
      await insertActiveUser(username: 'jsmith', password: 'Pass123!');

      await store.login('jsmith', 'Pass123!');
      expect(store.isLoggedIn, isTrue);

      await store.logout(clearSecure: true);
      expect(store.isLoggedIn, isFalse);

      final storedId = await store.sessionStorage.read(key: 'session_user_id');
      expect(storedId, isNull);
    });

    test('logout with no arguments clears secure storage and prevents session restore', () async {
      await insertActiveUser(username: 'jsmith', password: 'Pass123!');

      await store.login('jsmith', 'Pass123!');
      expect(store.isLoggedIn, isTrue);

      await store.logout();
      expect(store.isLoggedIn, isFalse);
      expect(store.currentUser, isNull);

      expect(await store.sessionStorage.read(key: 'session_user_id'), isNull);
      expect(await store.sessionStorage.read(key: 'session_user_role'), isNull);
      expect(
        await store.sessionStorage.read(key: 'session_expires_at'),
        isNull,
      );
      expect(
        await store.sessionStorage.read(key: 'session_last_activity'),
        isNull,
      );
      expect(
        await store.sessionStorage.read(key: 'session_remember_me'),
        isNull,
      );

      final restored = AuthStore(
        userRepository: repo,
        secureStorage: store.sessionStorage,
        databaseHelper: dbHelper,
      );
      await restored.init();

      expect(restored.isLoggedIn, isFalse);
      expect(restored.currentUser, isNull);
    });

    test('logout(clearSecure: false) retains secure storage keys', () async {
      await insertActiveUser(username: 'jsmith', password: 'Pass123!');

      final user = await store.login('jsmith', 'Pass123!');
      expect(user, isNotNull);
      expect(store.isLoggedIn, isTrue);

      await store.logout(clearSecure: false);
      expect(store.isLoggedIn, isFalse);
      expect(store.currentUser, isNull);

      expect(
        await store.sessionStorage.read(key: 'session_user_id'),
        equals(user!.id),
      );
      expect(
        await store.sessionStorage.read(key: 'session_user_role'),
        equals('teacher'),
      );
      expect(
        await store.sessionStorage.read(key: 'session_expires_at'),
        isNotNull,
      );
      expect(
        await store.sessionStorage.read(key: 'session_last_activity'),
        isNotNull,
      );
      expect(
        await store.sessionStorage.read(key: 'session_remember_me'),
        equals('true'),
      );
    });

    test(
      'login with rememberMe: true persists and restores session on restart',
      () async {
        await insertActiveUser(username: 'jsmith', password: 'Pass123!');

        final user = await store.login('jsmith', 'Pass123!', rememberMe: true);
        expect(user, isNotNull);
        expect(store.isLoggedIn, isTrue);
        expect(
          await store.sessionStorage.read(key: 'session_user_id'),
          equals(user!.id),
        );

        final restarted = AuthStore(
          userRepository: repo,
          secureStorage: store.sessionStorage,
          databaseHelper: dbHelper,
        );
        await restarted.init();

        expect(restarted.isLoggedIn, isTrue);
        expect(restarted.currentUser?.id, equals(user.id));
      },
    );

    test('login with rememberMe: false keeps session in memory and clears stored keys', () async {
      await insertActiveUser(username: 'jsmith', password: 'Pass123!');

      // First persist a remembered session to verify rememberMe: false clears it.
      final first = await store.login('jsmith', 'Pass123!', rememberMe: true);
      expect(first, isNotNull);
      expect(
        await store.sessionStorage.read(key: 'session_user_id'),
        isNotNull,
      );

      final second = await store.login('jsmith', 'Pass123!', rememberMe: false);
      expect(second, isNotNull);
      expect(store.isLoggedIn, isTrue);
      expect(await store.sessionStorage.read(key: 'session_user_id'), isNull);
      expect(await store.sessionStorage.read(key: 'session_user_role'), isNull);
      expect(
        await store.sessionStorage.read(key: 'session_expires_at'),
        isNull,
      );
      expect(
        await store.sessionStorage.read(key: 'session_last_activity'),
        isNull,
      );
      expect(
        await store.sessionStorage.read(key: 'session_remember_me'),
        isNull,
      );

      final restarted = AuthStore(
        userRepository: repo,
        secureStorage: store.sessionStorage,
        databaseHelper: dbHelper,
      );
      await restarted.init();

      expect(restarted.isLoggedIn, isFalse);
      expect(restarted.currentUser, isNull);
    });

    test('init keeps remembered session logged in after hours of inactivity and refreshes lastActivity', () async {
      final id = await insertActiveUser(
        username: 'jsmith',
        password: 'Pass123!',
      );
      final storage = store.sessionStorage;
      final twelveHoursAgo = DateTime.now().toUtc().subtract(
        const Duration(hours: 12),
      );

      await storage.write(key: 'session_user_id', value: id);
      await storage.write(key: 'session_user_role', value: 'teacher');
      await storage.write(key: 'session_remember_me', value: 'true');
      await storage.write(
        key: 'session_expires_at',
        value: DateTime.now()
            .toUtc()
            .add(const Duration(days: 20))
            .toIso8601String(),
      );
      await storage.write(
        key: 'session_last_activity',
        value: twelveHoursAgo.toIso8601String(),
      );

      final restarted = AuthStore(
        userRepository: repo,
        secureStorage: storage,
        databaseHelper: dbHelper,
      );
      await restarted.init();

      expect(restarted.isLoggedIn, isTrue);
      expect(restarted.currentUser?.id, equals(id));

      final refreshedActivityStr = await storage.read(
        key: 'session_last_activity',
      );
      expect(refreshedActivityStr, isNotNull);
      final refreshedActivity = DateTime.parse(refreshedActivityStr!).toUtc();
      expect(refreshedActivity.isAfter(twelveHoursAgo), isTrue);
    });

    test('init clears expired stored session (absolute, remembered idle, and non-remembered idle TTL)', () async {
      final id = await insertActiveUser(
        username: 'jsmith',
        password: 'Pass123!',
      );
      final storage = store.sessionStorage;

      // Absolute expiry in the past
      await storage.write(key: 'session_user_id', value: id);
      await storage.write(key: 'session_user_role', value: 'teacher');
      await storage.write(key: 'session_remember_me', value: 'true');
      await storage.write(
        key: 'session_expires_at',
        value: DateTime.now()
            .toUtc()
            .subtract(const Duration(minutes: 5))
            .toIso8601String(),
      );
      await storage.write(
        key: 'session_last_activity',
        value: DateTime.now().toUtc().toIso8601String(),
      );

      final expiredAbsStore = AuthStore(
        userRepository: repo,
        secureStorage: storage,
        databaseHelper: dbHelper,
      );
      await expiredAbsStore.init();
      expect(expiredAbsStore.isLoggedIn, isFalse);
      expect(await storage.read(key: 'session_user_id'), isNull);

      // Remembered session idle timeout exceeded (> 30 days)
      await storage.write(key: 'session_user_id', value: id);
      await storage.write(key: 'session_user_role', value: 'teacher');
      await storage.write(key: 'session_remember_me', value: 'true');
      await storage.write(
        key: 'session_expires_at',
        value: DateTime.now()
            .toUtc()
            .add(const Duration(days: 10))
            .toIso8601String(),
      );
      await storage.write(
        key: 'session_last_activity',
        value: DateTime.now()
            .toUtc()
            .subtract(const Duration(days: 31))
            .toIso8601String(),
      );

      final expiredRememberedIdleStore = AuthStore(
        userRepository: repo,
        secureStorage: storage,
        databaseHelper: dbHelper,
      );
      await expiredRememberedIdleStore.init();
      expect(expiredRememberedIdleStore.isLoggedIn, isFalse);
      expect(await storage.read(key: 'session_user_id'), isNull);

      // Non-remembered session idle timeout exceeded (> 8 hours)
      await storage.write(key: 'session_user_id', value: id);
      await storage.write(key: 'session_user_role', value: 'teacher');
      await storage.write(key: 'session_remember_me', value: 'false');
      await storage.write(
        key: 'session_expires_at',
        value: DateTime.now()
            .toUtc()
            .add(const Duration(days: 10))
            .toIso8601String(),
      );
      await storage.write(
        key: 'session_last_activity',
        value: DateTime.now()
            .toUtc()
            .subtract(const Duration(hours: 9))
            .toIso8601String(),
      );

      final expiredIdleStore = AuthStore(
        userRepository: repo,
        secureStorage: storage,
        databaseHelper: dbHelper,
      );
      await expiredIdleStore.init();
      expect(expiredIdleStore.isLoggedIn, isFalse);
      expect(await storage.read(key: 'session_user_id'), isNull);
    });

    test('init safely clears corrupted timestamp session', () async {
      final id = await insertActiveUser(
        username: 'jsmith',
        password: 'Pass123!',
      );
      final storage = store.sessionStorage;
      await storage.write(key: 'session_user_id', value: id);
      await storage.write(key: 'session_expires_at', value: 'not-a-timestamp');

      final restarted = AuthStore(
        userRepository: repo,
        secureStorage: storage,
        databaseHelper: dbHelper,
      );
      await restarted.init();

      expect(restarted.isLoggedIn, isFalse);
      expect(await storage.read(key: 'session_user_id'), isNull);
      expect(await storage.read(key: 'session_expires_at'), isNull);
    });

    test(
      'init handles PlatformException from secure storage and clears keys',
      () async {
        final throwingStorage = _ThrowingSecureStorage(
          throwOnRead: PlatformException(
            code: 'KEYSTORE_ERROR',
            message: 'BadPaddingException',
          ),
        );
        final brokenStore = AuthStore(
          userRepository: repo,
          secureStorage: throwingStorage,
          databaseHelper: dbHelper,
        );

        await brokenStore.init();

        expect(brokenStore.isLoggedIn, isFalse);
        expect(brokenStore.isLoading, isFalse);
        expect(throwingStorage.deletedKeys, contains('session_user_id'));
        expect(throwingStorage.deletedKeys, contains('session_user_role'));
        expect(throwingStorage.deletedKeys, contains('session_expires_at'));
        expect(throwingStorage.deletedKeys, contains('session_last_activity'));
        expect(throwingStorage.deletedKeys, contains('session_remember_me'));
      },
    );
  });

  group('AuthStore fresh-install Supabase email login', () {
    late DatabaseHelper dbHelper;
    late UserRepository repo;

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      SharedPreferences.setMockInitialValues({});
      SupabaseConfig.instituteId = AppConstants.defaultInstituteId;

      final db = await openUsersDb();
      dbHelper = DatabaseHelper.forTesting(db);
      repo = UserRepository(dbHelper: dbHelper);
    });

    tearDown(() async {
      SupabaseConfig.instituteId = AppConstants.defaultInstituteId;
      await dbHelper.close();
    });

    test('succeeds on empty local DB when Supabase returns session and active profile, then works offline', () async {
      final cloudGateway = _FakeAuthCloudGateway(
        isReady: true,
        response: CloudAuthProfile(
          authUserId: 'auth-uid-123',
          profile: {
            'id': 'auth-uid-123',
            'institute_id': 'inst-gilt-001',
            'role': 'admin',
            'display_name': 'Dr. Ayesha Khan',
            'email': 'ayesha@gilt.edu.pk',
            'is_suspended': false,
          },
          publicUser: {
            'id': 'auth-uid-123',
            'username': 'ayesha',
            'photo_path': 'inst-gilt-001/users/auth-uid-123.jpg',
          },
        ),
      );
      final cloudStore = AuthStore(
        userRepository: repo,
        secureStorage: FakeSecureStorage(),
        databaseHelper: dbHelper,
        cloudGateway: cloudGateway,
      );

      final user = await cloudStore.login(
        '  ayesha@gilt.edu.pk ',
        'CloudPass123!',
      );

      expect(user, isNotNull);
      expect(cloudStore.isLoggedIn, isTrue);
      expect(user!.displayName, equals('Dr. Ayesha Khan'));
      expect(user.email, equals('ayesha@gilt.edu.pk'));
      expect(user.role, equals(UserRole.admin));
      expect(user.photoPath, 'inst-gilt-001/users/auth-uid-123.jpg');
      expect(SupabaseConfig.instituteId, equals('inst-gilt-001'));
      // Cloud login now awaits only the lightweight bootstrap, not full pullAll.
      expect(cloudGateway.pullAuthBootstrapCount, equals(1));
      expect(cloudGateway.pullAllCount, equals(0));
      expect(cloudGateway.lastSignedInEmail, equals('ayesha@gilt.edu.pk'));

      // Verify session tokens persisted in secure storage.
      expect(
        await cloudStore.sessionStorage.read(key: 'session_user_id'),
        equals(user.id),
      );
      expect(
        await cloudStore.sessionStorage.read(key: 'session_user_role'),
        equals('admin'),
      );
      expect(
        await cloudStore.sessionStorage.read(key: 'session_expires_at'),
        isNotNull,
      );

      // Verify local SQLite users row was upserted with bcrypt hash and profile fields.
      final rows = await dbHelper.query(
        'users',
        where: 'id = ?',
        whereArgs: [user.id],
      );
      expect(rows, hasLength(1));
      final dbRow = rows.first;
      expect(dbRow['institute_id'], equals('inst-gilt-001'));
      expect(dbRow['role'], equals('admin'));
      expect(dbRow['display_name'], equals('Dr. Ayesha Khan'));
      expect(dbRow['email'], equals('ayesha@gilt.edu.pk'));
      expect(dbRow['photo_path'], 'inst-gilt-001/users/auth-uid-123.jpg');
      expect(
        BCrypt.checkpw('CloudPass123!', dbRow['password_hash'] as String),
        isTrue,
      );

      // Verify subsequent offline login works without Supabase.
      await cloudStore.logout(clearSecure: true);
      final offlineStore = AuthStore(
        userRepository: repo,
        secureStorage: FakeSecureStorage(),
        databaseHelper: dbHelper,
        cloudGateway: _FakeAuthCloudGateway(isReady: false),
      );
      final offlineUser = await offlineStore.login(
        user.username,
        'CloudPass123!',
      );
      expect(offlineUser, isNotNull);
      expect(offlineStore.isLoggedIn, isTrue);
      expect(offlineUser!.id, equals(user.id));

      await offlineStore.logout(clearSecure: true);
    });

    test(
      'rejects login when public.profiles row has is_suspended == true',
      () async {
        final cloudGateway = _FakeAuthCloudGateway(
          isReady: true,
          response: CloudAuthProfile(
            authUserId: 'auth-uid-susp',
            profile: {
              'id': 'auth-uid-susp',
              'institute_id': 'inst-gilt-001',
              'role': 'teacher',
              'display_name': 'Suspended Teacher',
              'email': 'susp@gilt.edu.pk',
              'is_suspended': true,
            },
          ),
        );
        final cloudStore = AuthStore(
          userRepository: repo,
          secureStorage: FakeSecureStorage(),
          databaseHelper: dbHelper,
          cloudGateway: cloudGateway,
        );

        final user = await cloudStore.login('susp@gilt.edu.pk', 'Pass123!');
        expect(user, isNull);
        expect(cloudStore.isLoggedIn, isFalse);
        expect(cloudStore.lastAuthError, contains('suspended'));
        expect(cloudGateway.signOutCount, equals(1));
        expect(await dbHelper.query('users'), isEmpty);
      },
    );

    test('rejects login when no public.profiles row exists', () async {
      final cloudGateway = _FakeAuthCloudGateway(
        isReady: true,
        response: const CloudAuthProfile(
          authUserId: 'auth-uid-noprofile',
          profile: null,
        ),
      );
      final cloudStore = AuthStore(
        userRepository: repo,
        secureStorage: FakeSecureStorage(),
        databaseHelper: dbHelper,
        cloudGateway: cloudGateway,
      );

      final user = await cloudStore.login('ghost@gilt.edu.pk', 'Pass123!');
      expect(user, isNull);
      expect(cloudStore.isLoggedIn, isFalse);
      expect(cloudStore.lastAuthError, isNotNull);
      expect(cloudGateway.signOutCount, equals(1));
      expect(await dbHelper.query('users'), isEmpty);
    });
  });

  group('RBACStore web / cloud fallback hydration', () {
    late DatabaseHelper dbHelper;
    late Database db;
    late RBACStore store;

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      SharedPreferences.setMockInitialValues({});
      // Keep the cloud path off so the SQLite-unavailable fallback is exercised.
      SupabaseConfig.isInitialized = false;

      db = await databaseFactory.openDatabase(inMemoryDatabasePath);
      // Only the `users` table exists — no RBAC catalogue tables — so SQLite
      // RBAC loading must fail and fall back to the fallback role.
      await db.execute('''CREATE TABLE users (
        id TEXT PRIMARY KEY,
        username TEXT NOT NULL UNIQUE,
        roll_no TEXT,
        employee_id TEXT UNIQUE,
        password_hash TEXT NOT NULL,
        display_name TEXT NOT NULL,
        email TEXT NOT NULL,
        role TEXT NOT NULL DEFAULT 'teacher',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        sync_status TEXT NOT NULL,
        is_deleted INTEGER NOT NULL DEFAULT 0,
        institute_id TEXT NOT NULL DEFAULT 'default_institute',
        is_synced INTEGER NOT NULL DEFAULT 0,
        auth_user_id TEXT,
        is_default_password INTEGER DEFAULT 0,
        is_suspended INTEGER DEFAULT 0,
        suspended_at TEXT,
        suspended_reason TEXT,
        failed_login_attempts INTEGER DEFAULT 0,
        locked_until TEXT,
        password_changed_at TEXT,
        last_login_at TEXT,
        session_expires_at TEXT
      )''');
      dbHelper = DatabaseHelper.forTesting(db);
      store = RBACStore(
        roleRepository: RoleRepository(dbHelper: dbHelper),
        userRoleRepository: UserRoleRepository(dbHelper: dbHelper),
        permissionRepository: PermissionRepository(dbHelper: dbHelper),
        userRepository: UserRepository(dbHelper: dbHelper),
      );
      PermissionService.instance.reset();
    });

    tearDown(() async {
      await db.close();
      PermissionService.instance.reset();
      SupabaseConfig.isInitialized = false;
    });

    test('loadForUser falls back to super_admin when SQLite RBAC tables are missing', () async {
      await store.loadForUser('u_super', fallbackRole: UserRole.superAdmin);

      expect(store.isLoaded, isTrue);
      expect(store.isAuthenticated, isTrue);
      expect(store.currentUserRoles, hasLength(1));
      expect(store.currentUserRoles.first.code, equals('super_admin'));
      expect(store.currentUserRoles.first.isInstituteWide, isTrue);

      // Super admin holds every module permission via the fallback.
      expect(store.hasPermission(PermissionCodes.studentCreate), isTrue);
      expect(store.hasPermission(PermissionCodes.studentDelete), isTrue);
      expect(store.hasPermission(PermissionCodes.settingManage), isTrue);
      expect(store.hasPermission(PermissionCodes.userManageRoles), isTrue);
      expect(store.hasPermission(PermissionCodes.dashboardView), isTrue);
      expect(store.hasPermission(PermissionCodes.attendanceMark), isTrue);
      expect(store.currentUserPermissions, isNotEmpty);
      expect(
        store.currentUserPermissions,
        contains(PermissionCodes.settingManage),
      );
    });

    test(
      'loadForUser falls back to admin when SQLite RBAC tables are missing',
      () async {
        await store.loadForUser('u_admin', fallbackRole: UserRole.admin);

        expect(store.isLoaded, isTrue);
        expect(store.currentUserRoles.first.code, equals('admin'));
        expect(store.hasPermission(PermissionCodes.userManageRoles), isTrue);
        expect(
          PermissionService.instance.canManageRoles(userId: 'u_admin'),
          isTrue,
        );
      },
    );

    test(
      'loadForUser falls back to admin when SQLite RBAC tables are missing',
      () async {
        await store.loadForUser('u_admin', fallbackRole: UserRole.admin);

        expect(store.isLoaded, isTrue);
        expect(store.currentUserRoles.first.code, equals('admin'));
        expect(store.currentUserRoles.first.isInstituteWide, isTrue);
        expect(store.hasPermission(PermissionCodes.userManageRoles), isTrue);
      },
    );

    test('loadForUser falls back to super_admin when SQLite RBAC tables are missing', () async {
      await store.loadForUser('u_super', fallbackRole: UserRole.superAdmin);

      expect(store.isLoaded, isTrue);
      expect(store.currentUserRoles.first.code, equals('super_admin'));
      expect(store.currentUserRoles.first.isInstituteWide, isTrue);
      expect(store.hasPermission(PermissionCodes.userManageRoles), isTrue);
    });

    test('loadForUser degrades to teacher fallback when no institute-wide role given', () async {
      await store.loadForUser('u_teacher', fallbackRole: UserRole.teacher);

      expect(store.isLoaded, isTrue);
      expect(store.currentUserRoles.first.code, equals('teacher'));
      // Teacher fallback is granted all permissions and is not department-scoped,
      // so module permissions still resolve.
      expect(store.hasPermission(PermissionCodes.studentView), isTrue);
      expect(store.hasPermission(PermissionCodes.attendanceMark), isTrue);
    });

    test('loadForUser falls back to super_admin when SQLite RBAC tables exist but are empty', () async {
      // Create the RBAC catalogue tables with 0 rows so SQLite load succeeds
      // but hydrates nothing — simulating native platforms before initial sync.
      await db.execute('''CREATE TABLE roles (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        code TEXT NOT NULL UNIQUE,
        description TEXT NOT NULL DEFAULT '',
        is_custom INTEGER NOT NULL DEFAULT 0,
        is_institute_wide INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        sync_status TEXT NOT NULL DEFAULT 'SYNCED',
        is_deleted INTEGER NOT NULL DEFAULT 0,
        is_synced INTEGER NOT NULL DEFAULT 0,
        institute_id TEXT NOT NULL DEFAULT 'default_institute'
      )''');
      await db.execute('''CREATE TABLE permissions (
        id TEXT PRIMARY KEY,
        code TEXT NOT NULL UNIQUE,
        module TEXT NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        sync_status TEXT NOT NULL DEFAULT 'SYNCED',
        is_deleted INTEGER NOT NULL DEFAULT 0,
        is_synced INTEGER NOT NULL DEFAULT 0,
        institute_id TEXT NOT NULL DEFAULT 'default_institute'
      )''');
      await db.execute('''CREATE TABLE role_permissions (
        role_id TEXT NOT NULL,
        permission_code TEXT NOT NULL,
        created_at TEXT NOT NULL,
        PRIMARY KEY (role_id, permission_code)
      )''');
      await db.execute('''CREATE TABLE user_roles (
        id TEXT,
        user_id TEXT NOT NULL,
        role_id TEXT NOT NULL,
        institute_id TEXT NOT NULL DEFAULT 'default_institute',
        assigned_at TEXT,
        assigned_by TEXT,
        updated_at TEXT,
        sync_status TEXT NOT NULL DEFAULT 'PENDING',
        is_deleted INTEGER NOT NULL DEFAULT 0,
        is_synced INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (user_id, role_id)
      )''');
      await db.execute('''CREATE TABLE user_departments (
        id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL,
        department_id TEXT NOT NULL,
        created_at TEXT NOT NULL,
        sync_status TEXT NOT NULL DEFAULT 'PENDING',
        is_deleted INTEGER NOT NULL DEFAULT 0,
        UNIQUE(user_id, department_id)
      )''');

      await store.loadForUser('u_super', fallbackRole: UserRole.superAdmin);

      expect(store.isLoaded, isTrue);
      expect(store.isAuthenticated, isTrue);
      expect(store.currentUserRoles, hasLength(1));
      expect(store.currentUserRoles.first.code, equals('super_admin'));
      expect(store.currentUserRoles.first.isInstituteWide, isTrue);

      // Super admin holds every module permission via the fallback.
      expect(store.hasPermission(PermissionCodes.studentCreate), isTrue);
      expect(store.hasPermission(PermissionCodes.studentDelete), isTrue);
      expect(store.hasPermission(PermissionCodes.settingManage), isTrue);
      expect(store.hasPermission(PermissionCodes.userManageRoles), isTrue);
      expect(store.hasPermission(PermissionCodes.dashboardView), isTrue);
      expect(store.hasPermission(PermissionCodes.attendanceMark), isTrue);
      expect(store.currentUserPermissions, isNotEmpty);
      expect(
        store.currentUserPermissions,
        contains(PermissionCodes.settingManage),
      );
    });
  });
}

class _FakeAuthCloudGateway implements AuthCloudGateway {
  _FakeAuthCloudGateway({required this.isReady, this.response});

  @override
  final bool isReady;

  final CloudAuthProfile? response;
  String? lastSignedInEmail;
  int pullAllCount = 0;
  int pullAuthBootstrapCount = 0;
  int signOutCount = 0;

  @override
  Future<CloudAuthProfile?> signInWithPassword({
    required String email,
    required String password,
  }) async {
    lastSignedInEmail = email;
    return response;
  }

  @override
  Future<void> signOut() async {
    signOutCount++;
  }

  @override
  Future<void> pullAll() async {
    pullAllCount++;
  }

  @override
  Future<void> pullAuthBootstrap() async {
    pullAuthBootstrapCount++;
  }

  @override
  Future<void> flushSyncQueue() async {}
}

class _ThrowingSecureStorage implements SecureStorage {
  _ThrowingSecureStorage({this.throwOnRead});

  final Object? throwOnRead;
  final List<String> deletedKeys = <String>[];

  @override
  Future<String?> read({required String key}) async {
    if (throwOnRead != null) throw throwOnRead!;
    return null;
  }

  @override
  Future<void> write({required String key, required String value}) async {}

  @override
  Future<void> delete({required String key}) async {
    deletedKeys.add(key);
  }
}
