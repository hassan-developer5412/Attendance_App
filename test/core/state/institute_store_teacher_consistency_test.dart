import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/database/migrations/fresh_database_creator.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v15.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v9.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/repositories/class_repository.dart';
import 'package:attendance_app/core/repositories/faculty_repository.dart';
import 'package:attendance_app/core/repositories/student_repository.dart';
import 'package:attendance_app/core/repositories/subject_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/models/permission.dart';

void main() {
  late Database db;
  late InstituteStore store;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    await FreshDatabaseCreator.createAndSeed(db);
    await SchemaMigrationV9.execute(db);
    await SchemaMigrationV15.execute(db);
    final dbHelper = DatabaseHelper.forTesting(db);
    DatabaseHelper.setTestDatabase(db);

    final adminRole = Role(
      id: 'admin-role',
      name: 'Admin',
      code: 'admin',
      isInstituteWide: true,
    );
    PermissionService.instance
      ..reset()
      ..loadRoles([adminRole])
      ..assignRoleToUser('admin-user', adminRole.id)
      ..currentUserId = 'admin-user';
    for (final permission in [
      PermissionCodes.teacherEdit,
      PermissionCodes.teacherDelete,
      PermissionCodes.classManage,
    ]) {
      PermissionService.instance.grantPermissionToRole(
        adminRole.id,
        permission,
      );
    }

    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('classes', {
      'id': 'class-1',
      'name': 'Grade 10',
      'section': 'A',
      'room': 'R-10',
      'class_name': 'Grade 10',
      'current_year': '1st Year',
      'department_id': 'dept-1',
      'academic_session_id': 'session-1',
      'created_at': now,
      'updated_at': now,
      'sync_status': 'PENDING',
      'is_deleted': 0,
    });
    await db.insert('teachers', {
      'id': 'teacher-1',
      'name': 'Nadia Ali',
      'subject': 'Mathematics',
      'email': '',
      'username': '',
      'password': '',
      'class_id': 'class-1',
      'is_active': 1,
      'employee_code': 'FAC-1',
      'designation': 'Instructor',
      'department_id': 'dept-1',
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
    });
    await db.insert('subjects', {
      'id': 'subject-1',
      'name': 'Mathematics',
      'code': 'MATH-10',
      'teacher_name': 'Nadia Ali',
      'class_id': 'class-1',
      'department_id': 'dept-1',
      'academic_session_id': 'session-1',
      'year': '1st Year',
      'subject_type': 'THEORY',
      'contact_hours': 3,
      'teacher_id': 'teacher-1',
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
    });

    store = InstituteStore(
      classRepository: ClassRepository(dbHelper: dbHelper),
      facultyRepository: FacultyRepository(dbHelper: dbHelper),
      studentRepository: StudentRepository(dbHelper: dbHelper),
      subjectRepository: SubjectRepository(dbHelper: dbHelper),
      databaseHelper: dbHelper,
    );
    await store.init();
  });

  tearDown(() async {
    PermissionService.instance.reset();
    DatabaseHelper.setTestDatabase(null);
    await db.close();
  });

  test(
    'updateTeacher persists cleared assignment and updates the subject',
    () async {
      await store.updateTeacher(
        id: 'teacher-1',
        name: 'Nadia Ali',
        email: '',
        username: '',
        password: '',
        subjectIds: const [],
        departmentIds: const [],
      );

      final row = (await db.query(
        'subjects',
        where: 'id = ?',
        whereArgs: ['subject-1'],
      )).single;
      expect(row['teacher_id'], isNull);
      expect(row['teacher_name'], 'Unassigned');
      expect(store.subjects.single.teacherId, isNull);
    },
  );

  test(
    'deleteTeacher persists cleared assignment and updates the subject',
    () async {
      await store.deleteTeacher('teacher-1');

      final row = (await db.query(
        'subjects',
        where: 'id = ?',
        whereArgs: ['subject-1'],
      )).single;
      expect(row['teacher_id'], isNull);
      expect(row['teacher_name'], 'Unassigned');
      expect(store.subjects.single.teacherId, isNull);
    },
  );
}
