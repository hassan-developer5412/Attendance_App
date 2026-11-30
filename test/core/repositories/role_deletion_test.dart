import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/database/migrations/fresh_database_creator.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v9.dart';
import 'package:attendance_app/core/models/sync_queue_item.dart';
import 'package:attendance_app/core/repositories/permission_repository.dart';
import 'package:attendance_app/core/repositories/role_repository.dart';
import 'package:attendance_app/core/repositories/sync_queue_repository.dart';
import 'package:attendance_app/core/repositories/user_role_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';

void main() {
  late Database db;
  late DatabaseHelper dbHelper;
  late RoleRepository roleRepo;
  late UserRoleRepository userRoleRepo;
  late PermissionRepository permissionRepo;
  late SyncQueueRepository syncQueueRepo;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    await FreshDatabaseCreator.createAndSeed(db);
    await SchemaMigrationV9.execute(db);
    dbHelper = DatabaseHelper.forTesting(db);

    userRoleRepo = UserRoleRepository(dbHelper: dbHelper);
    permissionRepo = PermissionRepository(dbHelper: dbHelper);
    syncQueueRepo = SyncQueueRepository(dbHelper: dbHelper);
    roleRepo = RoleRepository(
      dbHelper: dbHelper,
      userRoleRepository: userRoleRepo,
      permissionRepository: permissionRepo,
      syncQueueRepository: syncQueueRepo,
    );

    PermissionService.instance.reset();
    final adminRole = await roleRepo.getByCode('admin');
    PermissionService.instance.loadRoles(await roleRepo.getAll());
    PermissionService.instance.assignRoleToUser('u_admin', adminRole!.id);
    PermissionService.instance.currentUserId = 'u_admin';
  });

  tearDown(() async {
    PermissionService.instance.reset();
    await db.close();
  });

  group('Safe role deletion', () {
    test('blocks deletion of built-in system roles', () async {
      for (final code in ['admin', 'teacher', 'student', 'parent']) {
        final systemRole = await roleRepo.getByCode(code);
        expect(systemRole, isNotNull);
        final role = systemRole!;

        await expectLater(
          () => roleRepo.deleteRole(role.id),
          throwsA(
            isA<ProtectedRoleException>().having(
              (e) => e.message,
              'message',
              allOf(
                contains('built-in system role'),
                contains(role.name),
              ),
            ),
          ),
        );

        expect(await roleRepo.getById(role.id), isNotNull);
      }
      expect(await syncQueueRepo.getPendingCount(), equals(0));
    });

    test('blocks deletion when users are assigned and reports exact count',
        () async {
      final roleId = await roleRepo.insert(
        name: 'Lab Coordinator',
        code: 'lab_coord',
        description: 'Coordinates labs',
        isCustom: true,
      );
      await roleRepo.grantPermission(roleId, 'lab.manage');
      await userRoleRepo.assignRoleToUser(userId: 'u_1', roleId: roleId);
      await userRoleRepo.assignRoleToUser(userId: 'u_2', roleId: roleId);

      await expectLater(
        () => roleRepo.deleteRole(roleId),
        throwsA(
          isA<RoleInUseException>()
              .having((e) => e.assignedUserCount, 'assignedUserCount', 2)
              .having(
                (e) => e.message,
                'message',
                allOf(contains('2 users'), contains('reassign')),
              ),
        ),
      );

      expect(await roleRepo.getById(roleId), isNotNull);
      expect(
        await roleRepo.getPermissionCodesForRole(roleId),
        contains('lab.manage'),
      );
      expect(await syncQueueRepo.getPendingCount(), equals(0));
    });

    test('deletes custom role with 0 users, removes grants, and enqueues sync',
        () async {
      final roleId = await roleRepo.insert(
        name: 'Exam Proctor',
        code: 'exam_proctor',
        description: 'Supervises exams',
        isCustom: true,
      );
      await roleRepo.grantPermission(roleId, 'attendance.view');
      await roleRepo.grantPermission(roleId, 'notice.view');

      // Assign then revoke a user so countUsersForRole returns 0.
      await userRoleRepo.assignRoleToUser(userId: 'u_temp', roleId: roleId);
      await userRoleRepo.revokeRoleFromUser('u_temp', roleId);

      await roleRepo.deleteRole(roleId);

      // Role record removed from SQLite and PermissionService cache.
      expect(await roleRepo.getById(roleId), isNull);
      expect(
        PermissionService.instance.roles.any((r) => r.id == roleId),
        isFalse,
      );

      // Permission grants removed from SQLite and PermissionService cache.
      expect(await roleRepo.getPermissionCodesForRole(roleId), isEmpty);
      final grantRows = await db.query(
        'role_permissions',
        where: 'role_id = ?',
        whereArgs: [roleId],
      );
      expect(grantRows, isEmpty);

      // Sync queue contains DELETE operations for grants and the role.
      final pending = await syncQueueRepo.getPendingItems();
      final rolePermDeletes = pending
          .where((item) => item.entityType == 'role_permissions')
          .toList();
      final roleDeletes =
          pending.where((item) => item.entityType == 'roles').toList();

      expect(rolePermDeletes, hasLength(2));
      for (final item in rolePermDeletes) {
        expect(item.operation, equals(SyncOperation.delete));
        expect(item.payload['role_id'], equals(roleId));
        expect(item.payload['is_deleted'], isTrue);
      }

      expect(roleDeletes, hasLength(1));
      expect(roleDeletes.first.entityId, equals(roleId));
      expect(roleDeletes.first.operation, equals(SyncOperation.delete));
      expect(roleDeletes.first.payload['id'], equals(roleId));
      expect(roleDeletes.first.payload['is_deleted'], isTrue);
    });

    test('fails closed when caller lacks user.manage_roles permission',
        () async {
      final roleId = await roleRepo.insert(
        name: 'Guest Viewer',
        code: 'guest_viewer',
        isCustom: true,
      );

      PermissionService.instance.currentUserId = null;

      await expectLater(
        () => roleRepo.deleteRole(roleId),
        throwsA(isA<PermissionDeniedException>()),
      );
      expect(await roleRepo.getById(roleId), isNotNull);
    });

    test('throws StateError when role does not exist', () async {
      await expectLater(
        () => roleRepo.deleteRole('non_existent_role_id'),
        throwsA(isA<StateError>()),
      );
    });
  });
}
