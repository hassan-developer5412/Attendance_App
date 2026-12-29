import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/database/migrations/fresh_database_creator.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v9.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v17.dart';
import 'package:attendance_app/core/repositories/academic_session_repository.dart';
import 'package:attendance_app/core/repositories/class_repository.dart';
import 'package:attendance_app/core/repositories/department_repository.dart';
import 'package:attendance_app/core/repositories/faculty_repository.dart';
import 'package:attendance_app/core/repositories/parent_link_repository.dart';
import 'package:attendance_app/core/repositories/permission_repository.dart';
import 'package:attendance_app/core/repositories/role_repository.dart';
import 'package:attendance_app/core/repositories/student_repository.dart';
import 'package:attendance_app/core/repositories/subject_repository.dart';
import 'package:attendance_app/core/repositories/user_repository.dart';
import 'package:attendance_app/core/repositories/user_role_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/services/sync_service.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/state/rbac_store.dart';
import 'package:attendance_app/core/state/user_store.dart';

void main() {
  late Database db;
  late DatabaseHelper dbHelper;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    await FreshDatabaseCreator.createAndSeed(db);
    await SchemaMigrationV9.execute(db);
    await SchemaMigrationV17.execute(db);
    DatabaseHelper.setTestDatabase(db);
    dbHelper = DatabaseHelper.forTesting(db);
    SyncService.instance.resetStatusForTesting();
    SyncService.instance.clearLocalColumnCacheForTesting();
    PermissionService.instance.reset();
  });

  tearDown(() async {
    SyncService.instance.onPullCompleted = null;
    SyncService.instance.resetStatusForTesting();
    SyncService.instance.clearLocalColumnCacheForTesting();
    PermissionService.instance.reset();
    DatabaseHelper.setTestDatabase(null);
    await db.close();
  });

  group('SyncService selective changed-table notifications', () {
    test('pullAll with 0 changed rows does NOT trigger onPullCompleted', () async {
      var callbackCalls = 0;
      SyncService.instance.onPullCompleted = (_) async {
        callbackCalls++;
      };

      final changed = await SyncService.instance.pullAllForTesting(
        tiers: const [
          ['notices', 'departments'],
        ],
        pageFetcher: ({
          required table,
          required hasUpdatedAt,
          required cursor,
          required offset,
          required pageSize,
          required orderColumns,
        }) async => const [],
      );

      expect(changed, isEmpty);
      expect(callbackCalls, 0);
    });

    test('pullAll returning identical existing row does NOT trigger onPullCompleted', () async {
      final now = '2026-12-01T10:00:00.000Z';
      await db.insert('notices', {
        'id': 'notice-same-1',
        'institute_id': AppConstants.defaultInstituteId,
        'title': 'Same Title',
        'body': 'Same Body',
        'published_by': 'u-1',
        'is_pinned': 0,
        'is_deleted': 0,
        'sync_status': 'SYNCED',
        'is_synced': 1,
        'created_at': now,
        'updated_at': now,
      });

      var callbackCalls = 0;
      SyncService.instance.onPullCompleted = (_) async {
        callbackCalls++;
      };

      final changed = await SyncService.instance.pullAllForTesting(
        tiers: const [
          ['notices'],
        ],
        pageFetcher: ({
          required table,
          required hasUpdatedAt,
          required cursor,
          required offset,
          required pageSize,
          required orderColumns,
        }) async => [
          {
            'id': 'notice-same-1',
            'institute_id': AppConstants.defaultInstituteId,
            'title': 'Same Title',
            'body': 'Same Body',
            'published_by': 'u-1',
            'is_pinned': false,
            'is_deleted': false,
            'created_at': now,
            'updated_at': now,
          },
        ],
      );

      expect(changed, isEmpty);
      expect(callbackCalls, 0);
    });

    test('pullAll with only notices changed triggers onPullCompleted with {"notices"} only', () async {
      final now = '2026-12-01T10:05:00.000Z';
      final received = <Set<String>>[];
      SyncService.instance.onPullCompleted = (changedTables) async {
        received.add(changedTables);
      };

      final changed = await SyncService.instance.pullAllForTesting(
        tiers: const [
          ['notices', 'departments', 'users'],
        ],
        pageFetcher: ({
          required table,
          required hasUpdatedAt,
          required cursor,
          required offset,
          required pageSize,
          required orderColumns,
        }) async {
          if (table == 'notices') {
            return [
              {
                'id': 'notice-new-1',
                'institute_id': AppConstants.defaultInstituteId,
                'title': 'New Notice',
                'body': 'Holiday tomorrow',
                'published_by': 'u-1',
                'is_pinned': false,
                'is_deleted': false,
                'created_at': now,
                'updated_at': now,
              },
            ];
          }
          return const [];
        },
      );

      expect(changed, {'notices'});
      expect(received, hasLength(1));
      expect(received.single, {'notices'});
    });
  });

  group('Silent store reloads', () {
    test('InstituteStore.init(silent: true) never flips isLoading and skips notify when unchanged', () async {
      final store = InstituteStore(
        classRepository: ClassRepository(dbHelper: dbHelper),
        facultyRepository: FacultyRepository(dbHelper: dbHelper),
        studentRepository: StudentRepository(dbHelper: dbHelper),
        parentLinkRepository: ParentLinkRepository(dbHelper: dbHelper),
        subjectRepository: SubjectRepository(dbHelper: dbHelper),
        departmentRepository: DepartmentRepository(dbHelper: dbHelper),
        academicSessionRepository: AcademicSessionRepository(dbHelper: dbHelper),
        databaseHelper: dbHelper,
      );

      await store.init();
      expect(store.isLoading, isFalse);

      var sawLoading = false;
      var notifyCount = 0;
      store.addListener(() {
        notifyCount++;
        if (store.isLoading) sawLoading = true;
      });

      await store.init(silent: true);

      expect(sawLoading, isFalse);
      expect(notifyCount, 0);
    });

    test('UserStore.loadUsers(silent: true) never flips isLoading and skips notify when unchanged', () async {
      final userRepo = UserRepository(dbHelper: dbHelper);
      final store = UserStore(userRepository: userRepo);

      await store.loadUsers();
      expect(store.isLoading, isFalse);

      var sawLoading = false;
      var notifyCount = 0;
      store.addListener(() {
        notifyCount++;
        if (store.isLoading) sawLoading = true;
      });

      await store.loadUsers(silent: true);

      expect(sawLoading, isFalse);
      expect(notifyCount, 0);
    });

    test('RBACStore.refresh() with unchanged grants does not notify listeners', () async {
      const adminId = 'admin_rbac_silent';
      final now = DateTime.now().toUtc().toIso8601String();
      await db.insert('users', {
        'id': adminId,
        'username': 'admin_rbac_silent',
        'email': 'admin_rbac_silent@gilt.edu.pk',
        'display_name': 'Silent Admin',
        'password_hash': 'hash',
        'role': 'admin',
        'is_suspended': 0,
        'is_deleted': 0,
        'sync_status': 'SYNCED',
        'created_at': now,
        'updated_at': now,
      });

      final adminRole = await db.query(
        'roles',
        where: 'code = ? AND is_deleted = 0',
        whereArgs: ['admin'],
        limit: 1,
      );
      await db.insert('user_roles', {
        'id': 'ur_admin_rbac_silent',
        'user_id': adminId,
        'role_id': adminRole.first['id'],
        'institute_id': AppConstants.defaultInstituteId,
        'assigned_at': now,
        'updated_at': now,
        'sync_status': 'SYNCED',
        'is_deleted': 0,
      });

      final rbacStore = RBACStore(
        roleRepository: RoleRepository(dbHelper: dbHelper),
        userRoleRepository: UserRoleRepository(dbHelper: dbHelper),
        permissionRepository: PermissionRepository(dbHelper: dbHelper),
        userRepository: UserRepository(dbHelper: dbHelper),
      );

      await rbacStore.loadForUser(adminId);
      expect(rbacStore.isLoaded, isTrue);

      var notifyCount = 0;
      rbacStore.addListener(() {
        notifyCount++;
      });

      await rbacStore.refresh();

      expect(notifyCount, 0);
      expect(rbacStore.isLoaded, isTrue);
    });
  });
}
