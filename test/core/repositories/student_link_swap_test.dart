import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/models/permission.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/repositories/student_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';

void main() {
  late Database db;
  late StudentRepository repo;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    DatabaseHelper.setTestDatabase(db);
    repo = StudentRepository();

    await db.execute('''
      CREATE TABLE students (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        roll_number TEXT NOT NULL,
        class_id TEXT NOT NULL,
        department_id TEXT,
        user_id TEXT,
        is_active INTEGER NOT NULL DEFAULT 1,
        is_deleted INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        sync_status TEXT NOT NULL DEFAULT 'SYNCED',
        is_synced INTEGER NOT NULL DEFAULT 1
      )
    ''');

    PermissionService.instance.reset();
    PermissionService.instance.loadRoles([
      Role(
        id: 'r_admin',
        code: 'admin',
        name: 'Admin',
        isInstituteWide: true,
      ),
    ]);
    PermissionService.instance.grantPermissionToRole(
      'r_admin',
      PermissionCodes.studentEdit,
    );
    PermissionService.instance.setUserDepartments('u_admin', {'d1'});
    PermissionService.instance.assignRoleToUser('u_admin', 'r_admin');
    PermissionService.instance.currentUserId = 'u_admin';

    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('students', {
      'id': 'stu_1',
      'name': 'Student One',
      'roll_number': 'R-01',
      'class_id': 'c1',
      'department_id': 'd1',
      'user_id': 'u_student',
      'is_active': 1,
      'is_deleted': 0,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_synced': 1,
    });
    await db.insert('students', {
      'id': 'stu_2',
      'name': 'Student Two',
      'roll_number': 'R-02',
      'class_id': 'c1',
      'department_id': 'd1',
      'user_id': null,
      'is_active': 1,
      'is_deleted': 0,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_synced': 1,
    });
    await db.insert('students', {
      'id': 'stu_3',
      'name': 'Student Three',
      'roll_number': 'R-03',
      'class_id': 'c1',
      'department_id': 'd1',
      'user_id': 'u_other',
      'is_active': 1,
      'is_deleted': 0,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_synced': 1,
    });
  });

  tearDown(() async {
    PermissionService.instance.reset();
    DatabaseHelper.setTestDatabase(null);
    await db.close();
  });

  test(
    'swapUserLink atomically swaps user_id and marks both rows PENDING',
    () async {
      await repo.swapUserLink(
        oldStudentId: 'stu_1',
        newStudentId: 'stu_2',
        userId: 'u_student',
      );

      final stu1 = (await db.query(
        'students',
        where: 'id = ?',
        whereArgs: ['stu_1'],
      )).single;
      final stu2 = (await db.query(
        'students',
        where: 'id = ?',
        whereArgs: ['stu_2'],
      )).single;

      expect(stu1['user_id'], isNull);
      expect(stu1['sync_status'], 'PENDING');
      expect(stu1['is_synced'], 0);

      expect(stu2['user_id'], 'u_student');
      expect(stu2['sync_status'], 'PENDING');
      expect(stu2['is_synced'], 0);
    },
  );

  test(
    'swapUserLink rolls back unlink when linking the new student fails',
    () async {
      await expectLater(
        () => repo.swapUserLink(
          oldStudentId: 'stu_1',
          newStudentId: 'missing_student',
          userId: 'u_student',
        ),
        throwsArgumentError,
      );

      final stu1 = (await db.query(
        'students',
        where: 'id = ?',
        whereArgs: ['stu_1'],
      )).single;

      expect(stu1['user_id'], 'u_student');
      expect(stu1['sync_status'], 'SYNCED');
      expect(stu1['is_synced'], 1);
    },
  );
}
