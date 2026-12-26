import 'package:flutter_test/flutter_test.dart';

import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v9.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/repositories/user_role_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Tests for [UserRoleRepository].
void main() {
  late DatabaseHelper dbHelper;
  late UserRoleRepository repo;
  late Database db;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    await SchemaMigrationV9.execute(db);
    dbHelper = DatabaseHelper.forTesting(db);
    repo = UserRoleRepository(dbHelper: dbHelper);

    PermissionService.instance.reset();
    PermissionService.instance.loadRoles([
      Role(
        id: 'admin_role',
        name: 'Admin',
        code: 'admin',
        isInstituteWide: true,
      ),
    ]);
    PermissionService.instance.assignRoleToUser('u_admin', 'admin_role');
    PermissionService.instance.currentUserId = 'u_admin';
  });

  tearDown(() async {
    PermissionService.instance.reset();
    await db.close();
  });

  group('assign / revoke roles', () {
    test('assignRoleToUser mirrors in-memory cache and persists', () async {
      const roleId = 'r1';
      await repo.assignRoleToUser(userId: 'u1', roleId: roleId);

      final assignments = await repo.getAssignmentsForUser('u1');
      expect(assignments.length, equals(1));
      expect(assignments.first.roleId, equals(roleId));

      // Revoke.
      await repo.revokeRoleFromUser('u1', roleId);
      final after = await repo.getAssignmentsForUser('u1');
      expect(after, isEmpty);
    });

    test('revokeAllRolesForUser clears all', () async {
      // Assign two roles.
      await repo.assignRoleToUser(userId: 'u2', roleId: 'r1');
      await repo.assignRoleToUser(userId: 'u2', roleId: 'r2');

      await repo.revokeAllRolesForUser('u2');

      final assignments = await repo.getAssignmentsForUser('u2');
      expect(assignments, isEmpty);
    });

    test(
      'reassigning a soft-deleted role reactivates its composite key',
      () async {
        final assignmentId = await repo.assignRoleToUser(
          userId: 'u_reactivate',
          roleId: 'r_reactivate',
        );
        await db.update(
          'user_roles',
          {
            'is_deleted': 1,
            'assigned_at': '2000-01-01T00:00:00.000Z',
            'sync_status': 'SYNCED',
            'is_synced': 1,
          },
          where: 'user_id = ? AND role_id = ?',
          whereArgs: ['u_reactivate', 'r_reactivate'],
        );

        final reassignedId = await repo.assignRoleToUser(
          userId: 'u_reactivate',
          roleId: 'r_reactivate',
          assignedBy: 'u_admin',
        );

        final assignment = (await db.query(
          'user_roles',
          where: 'user_id = ? AND role_id = ?',
          whereArgs: ['u_reactivate', 'r_reactivate'],
        )).single;
        expect(reassignedId, assignmentId);
        expect(assignment['is_deleted'], 0);
        expect(assignment['assigned_by'], 'u_admin');
        expect(assignment['sync_status'], 'PENDING');
        expect(assignment['is_synced'], 0);
        expect(assignment['assigned_at'], isNot('2000-01-01T00:00:00.000Z'));
      },
    );

    test(
      'revoke soft-deletes the row and re-assignment reactivates it',
      () async {
        final assignmentId = await repo.assignRoleToUser(
          userId: 'u_tombstone',
          roleId: 'r_tombstone',
        );

        await repo.revokeRoleFromUser('u_tombstone', 'r_tombstone');

        final revoked = (await db.query(
          'user_roles',
          where: 'user_id = ? AND role_id = ?',
          whereArgs: ['u_tombstone', 'r_tombstone'],
        )).single;
        expect(revoked['is_deleted'], 1);
        expect(revoked['sync_status'], 'PENDING');
        expect(revoked['is_synced'], 0);
        expect(DateTime.parse(revoked['updated_at']! as String).isUtc, isTrue);

        final reassignedId = await repo.assignRoleToUser(
          userId: 'u_tombstone',
          roleId: 'r_tombstone',
        );
        final reactivated = (await db.query(
          'user_roles',
          where: 'user_id = ? AND role_id = ?',
          whereArgs: ['u_tombstone', 'r_tombstone'],
        )).single;
        expect(reassignedId, assignmentId);
        expect(reactivated['is_deleted'], 0);
        expect(reactivated['sync_status'], 'PENDING');
        expect(reactivated['is_synced'], 0);
      },
    );
  });

  group('department scopes', () {
    test('setUserDepartments persists and mirrors cache', () async {
      await repo.setUserDepartments(
        userId: 'u3',
        departmentIds: <String>{'d1', 'd2'},
      );

      final depts = await repo.getDepartmentsForUser('u3');
      expect(depts, containsAll(<String>['d1', 'd2']));

      await repo.setUserDepartments(
        userId: 'u3',
        departmentIds: <String>{'d2', 'd3'},
      );
      final allRows = await db.query(
        'user_departments',
        where: 'user_id = ?',
        whereArgs: ['u3'],
      );
      expect(
        allRows.singleWhere(
          (row) => row['department_id'] == 'd1',
        )['is_deleted'],
        1,
      );
      expect(await repo.getDepartmentsForUser('u3'), {'d2', 'd3'});

      await repo.setUserDepartments(
        userId: 'u3',
        departmentIds: <String>{'d1', 'd2', 'd3'},
      );
      expect(await repo.getDepartmentsForUser('u3'), {'d1', 'd2', 'd3'});
      final reactivatedRows = await db.query(
        'user_departments',
        where: 'user_id = ? AND department_id = ?',
        whereArgs: ['u3', 'd1'],
      );
      expect(reactivatedRows, hasLength(1));
    });
  });
}
