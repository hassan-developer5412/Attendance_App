import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/database/migrations/fresh_database_creator.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v9.dart';
import 'package:attendance_app/core/models/attendance_session.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/repositories/attendance_repository.dart';
import 'package:attendance_app/core/repositories/attendance_session_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';

void main() {
  late Database db;
  late DatabaseHelper dbHelper;
  late AttendanceRepository attendanceRepo;
  late AttendanceSessionRepository sessionRepo;

  const deptA = 'dept_a';
  const deptB = 'dept_b';
  const classA1 = 'class_a1';
  const classA2 = 'class_a2';
  const classB1 = 'class_b1';
  const subA1 = 'sub_a1';
  const subA2 = 'sub_a2';
  const subB1 = 'sub_b1';
  const studentA1 = 'stu_a1';
  const studentA2 = 'stu_a2';
  const studentB1 = 'stu_b1';
  const teacherLinkedId = 't_linked';
  const userTeacherLinked = 'u_teacher_linked';
  const userTeacherUnlinked = 'u_teacher_unlinked';
  const userHodA = 'u_hod_a';
  const userHodNone = 'u_hod_none';
  const userAdmin = 'u_admin';

  final nowStr = DateTime.now().toUtc().toIso8601String();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    await FreshDatabaseCreator.createAndSeed(db);
    await SchemaMigrationV9.execute(db);
    dbHelper = DatabaseHelper.forTesting(db);
    attendanceRepo = AttendanceRepository(dbHelper: dbHelper);
    sessionRepo = AttendanceSessionRepository(dbHelper: dbHelper);
    PermissionService.instance.reset();

    // Seed two departments
    for (final d in [
      (deptA, 'Computer Science', 'CS'),
      (deptB, 'Electrical Eng', 'EE'),
    ]) {
      await db.insert('departments', {
        'id': d.$1,
        'name': d.$2,
        'code': d.$3,
        'created_at': nowStr,
        'updated_at': nowStr,
        'sync_status': 'SYNCED',
        'is_deleted': 0,
        'institute_id': AppConstants.defaultInstituteId,
      });
    }

    // Seed classes
    for (final c in [
      (classA1, 'CS-1A', deptA),
      (classA2, 'CS-2A', deptA),
      (classB1, 'EE-1A', deptB),
    ]) {
      await db.insert('classes', {
        'id': c.$1,
        'name': c.$2,
        'section': 'A',
        'room': '101',
        'department_id': c.$3,
        'created_at': nowStr,
        'updated_at': nowStr,
        'sync_status': 'SYNCED',
        'is_deleted': 0,
        'institute_id': AppConstants.defaultInstituteId,
      });
    }

    // Seed a linked teacher
    await db.insert('teachers', {
      'id': teacherLinkedId,
      'user_id': userTeacherLinked,
      'name': 'Linked Teacher',
      'subject': 'Algorithms',
      'department_id': deptA,
      'created_at': nowStr,
      'updated_at': nowStr,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': AppConstants.defaultInstituteId,
    });

    // Seed subjects: subA1 assigned via subjects.teacher_id; subA2 & subB1 unassigned
    await db.insert('subjects', {
      'id': subA1,
      'name': 'Algorithms',
      'code': 'CS101',
      'teacher_name': 'Linked Teacher',
      'teacher_id': teacherLinkedId,
      'class_id': classA1,
      'department_id': deptA,
      'created_at': nowStr,
      'updated_at': nowStr,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': AppConstants.defaultInstituteId,
    });
    await db.insert('subjects', {
      'id': subA2,
      'name': 'Databases',
      'code': 'CS201',
      'teacher_name': 'Other Teacher',
      'class_id': classA2,
      'department_id': deptA,
      'created_at': nowStr,
      'updated_at': nowStr,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': AppConstants.defaultInstituteId,
    });
    await db.insert('subjects', {
      'id': subB1,
      'name': 'Circuits',
      'code': 'EE101',
      'teacher_name': 'EE Teacher',
      'class_id': classB1,
      'department_id': deptB,
      'created_at': nowStr,
      'updated_at': nowStr,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': AppConstants.defaultInstituteId,
    });

    // Seed students
    for (final s in [
      (studentA1, 'Alice', 'A-1', classA1, deptA),
      (studentA2, 'Bob', 'A-2', classA2, deptA),
      (studentB1, 'Charlie', 'B-1', classB1, deptB),
    ]) {
      await db.insert('students', {
        'id': s.$1,
        'name': s.$2,
        'roll_number': s.$3,
        'roll_no': s.$3,
        'class_id': s.$4,
        'department_id': s.$5,
        'created_at': nowStr,
        'updated_at': nowStr,
        'sync_status': 'SYNCED',
        'is_deleted': 0,
        'institute_id': AppConstants.defaultInstituteId,
      });
    }
  });

  tearDown(() async {
    PermissionService.instance.reset();
    await db.close();
  });

  void signIn({
    required String userId,
    required Role role,
    Iterable<String> permissions = const [],
    Iterable<String> departments = const [],
  }) {
    PermissionService.instance.reset();
    PermissionService.instance.loadRoles([role]);
    for (final code in permissions) {
      PermissionService.instance.grantPermissionToRole(role.id, code);
    }
    PermissionService.instance.assignRoleToUser(userId, role.id);
    if (departments.isNotEmpty) {
      PermissionService.instance.setUserDepartments(userId, departments);
    }
    PermissionService.instance.currentUserId = userId;
  }

  Role teacherRole() => Role(
        id: 'r_teacher',
        name: 'Teacher',
        code: 'teacher',
        isInstituteWide: false,
      );

  Role hodRole() => Role(
        id: 'r_hod',
        name: 'Head of Department',
        code: 'hod',
        isInstituteWide: false,
      );

  Role adminRole() => Role(
        id: 'r_admin',
        name: 'Administrator',
        code: 'admin',
        isInstituteWide: true,
      );

  group('Phase 2: Attendance Scoping & Unlinked Fail-Closed', () {
    test('seeded teacher is restricted to own subjects and timetable_slots', () async {
      // Also assign subA2 via timetable_slots only
      await db.insert('timetable_slots', {
        'id': 'slot_t1',
        'institute_id': AppConstants.defaultInstituteId,
        'class_id': classA2,
        'subject_id': subA2,
        'teacher_id': teacherLinkedId,
        'room_name': '202',
        'day_of_week': 1,
        'period_slot': 1,
        'start_time': '09:00',
        'end_time': '09:45',
        'created_at': nowStr,
        'updated_at': nowStr,
        'sync_status': 'SYNCED',
        'is_deleted': 0,
      });

      signIn(
        userId: userTeacherLinked,
        role: teacherRole(),
        departments: const [deptA],
        permissions: const [
          PermissionCodes.attendanceView,
          PermissionCodes.attendanceMark,
          PermissionCodes.attendanceEdit,
        ],
      );

      final allowed = await attendanceRepo.allowedClassAndSubjectIds();
      expect(allowed.classIds, equals({classA1, classA2}));
      expect(allowed.subjectIds, equals({subA1, subA2}));

      // Authorized on own classes/subjects
      await attendanceRepo.ensureClassAndSubjectAuthorized(classA1, subA1);
      await attendanceRepo.ensureClassAndSubjectAuthorized(classA2, subA2);

      // Blocked on other department/class/subject
      await expectLater(
        attendanceRepo.ensureClassAndSubjectAuthorized(classB1, subB1),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        attendanceRepo.ensureClassAndSubjectAuthorized(classA1, subB1),
        throwsA(isA<PermissionDeniedException>()),
      );
    });

    test('unlinked teacher fails closed and is rejected by ensureClassAndSubjectAuthorized', () async {
      signIn(
        userId: userTeacherUnlinked,
        role: teacherRole(),
        departments: const [deptA],
        permissions: const [
          PermissionCodes.attendanceView,
          PermissionCodes.attendanceMark,
          PermissionCodes.attendanceEdit,
        ],
      );

      final allowed = await attendanceRepo.allowedClassAndSubjectIds();
      expect(allowed.classIds, equals({AttendanceRepository.deniedScopeId}));
      expect(allowed.subjectIds, equals({AttendanceRepository.deniedScopeId}));

      await expectLater(
        attendanceRepo.ensureClassAndSubjectAuthorized(classA1, subA1),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        attendanceRepo.upsertAttendance(
          studentId: studentA1,
          date: DateTime.utc(2026, 12, 1),
          status: AttendanceStatus.present,
        ),
        throwsA(isA<PermissionDeniedException>()),
      );
    });

    test('hod with assigned department is scoped strictly to that department', () async {
      signIn(
        userId: userHodA,
        role: hodRole(),
        departments: const [deptA],
        permissions: const [
          PermissionCodes.attendanceView,
          PermissionCodes.attendanceMark,
          PermissionCodes.attendanceEdit,
        ],
      );

      final allowed = await attendanceRepo.allowedClassAndSubjectIds();
      expect(allowed.classIds, equals({classA1, classA2}));
      expect(allowed.subjectIds, equals({subA1, subA2}));
      expect(allowed.classIds, isNot(contains(classB1)));
      expect(allowed.subjectIds, isNot(contains(subB1)));

      // Allowed within deptA
      await attendanceRepo.ensureClassAndSubjectAuthorized(classA1, subA1);
      await attendanceRepo.ensureClassAndSubjectAuthorized(classA2, subA2);

      // Rejected for deptB
      await expectLater(
        attendanceRepo.ensureClassAndSubjectAuthorized(classB1, subB1),
        throwsA(isA<PermissionDeniedException>()),
      );
    });

    test('hod with 0 assigned departments fails closed', () async {
      signIn(
        userId: userHodNone,
        role: hodRole(),
        departments: const [],
        permissions: const [
          PermissionCodes.attendanceView,
          PermissionCodes.attendanceMark,
          PermissionCodes.attendanceEdit,
        ],
      );

      final allowed = await attendanceRepo.allowedClassAndSubjectIds();
      expect(allowed.classIds, equals({AttendanceRepository.deniedScopeId}));
      expect(allowed.subjectIds, equals({AttendanceRepository.deniedScopeId}));

      await expectLater(
        attendanceRepo.ensureClassAndSubjectAuthorized(classA1, subA1),
        throwsA(isA<PermissionDeniedException>()),
      );
    });

    test('upsertAttendance rejects unauthorized cross-class and cross-department writes', () async {
      // Linked teacher only teaches classA1/subA1 (NOT classA2 or classB1)
      signIn(
        userId: userTeacherLinked,
        role: teacherRole(),
        departments: const [deptA],
        permissions: const [
          PermissionCodes.attendanceView,
          PermissionCodes.attendanceMark,
          PermissionCodes.attendanceEdit,
        ],
      );

      // Own class succeeds
      await attendanceRepo.upsertAttendance(
        studentId: studentA1,
        date: DateTime.utc(2026, 12, 2),
        status: AttendanceStatus.present,
      );

      // Same department, different unassigned class -> rejected!
      await expectLater(
        attendanceRepo.upsertAttendance(
          studentId: studentA2,
          date: DateTime.utc(2026, 12, 2),
          status: AttendanceStatus.present,
        ),
        throwsA(isA<PermissionDeniedException>()),
      );

      // Different department & class -> rejected!
      await expectLater(
        attendanceRepo.upsertAttendance(
          studentId: studentB1,
          date: DateTime.utc(2026, 12, 2),
          status: AttendanceStatus.present,
        ),
        throwsA(isA<PermissionDeniedException>()),
      );
    });

    test('institute-wide role has unrestricted empty sets and can write anywhere', () async {
      signIn(
        userId: userAdmin,
        role: adminRole(),
        permissions: const [
          PermissionCodes.attendanceView,
          PermissionCodes.attendanceMark,
          PermissionCodes.attendanceEdit,
        ],
      );

      final allowed = await attendanceRepo.allowedClassAndSubjectIds();
      expect(allowed.classIds, isEmpty);
      expect(allowed.subjectIds, isEmpty);

      await attendanceRepo.ensureClassAndSubjectAuthorized(classA1, subA1);
      await attendanceRepo.ensureClassAndSubjectAuthorized(classB1, subB1);
      await attendanceRepo.upsertAttendance(
        studentId: studentB1,
        date: DateTime.utc(2026, 12, 3),
        status: AttendanceStatus.present,
      );
    });

    test('AttendanceSessionRepository forwards departmentId to PermissionService', () async {
      signIn(
        userId: userHodA,
        role: hodRole(),
        departments: const [deptA],
        permissions: const [
          PermissionCodes.attendanceView,
          PermissionCodes.attendanceMark,
          PermissionCodes.attendanceEdit,
          PermissionCodes.attendanceDelete,
        ],
      );

      final sessionDeptA = AttendanceSession(
        id: 'sess_dept_a',
        subjectCode: 'CS101',
        departmentId: deptA,
        facultyId: teacherLinkedId,
        sessionDate: '2026-12-04',
        classId: classA1,
        subjectId: subA1,
      );
      final sessionDeptB = AttendanceSession(
        id: 'sess_dept_b',
        subjectCode: 'EE101',
        departmentId: deptB,
        facultyId: 'other_t',
        sessionDate: '2026-12-04',
        classId: classB1,
        subjectId: subB1,
      );

      await sessionRepo.insert(sessionDeptA);
      await sessionRepo.update(sessionDeptA.copyWith(remarks: 'Updated'));
      await sessionRepo.softDelete(sessionDeptA.id);

      await expectLater(
        sessionRepo.insert(sessionDeptB),
        throwsA(isA<PermissionDeniedException>().having(
          (e) => e.departmentId,
          'departmentId',
          equals(deptB),
        )),
      );
      await expectLater(
        sessionRepo.update(sessionDeptB),
        throwsA(isA<PermissionDeniedException>().having(
          (e) => e.departmentId,
          'departmentId',
          equals(deptB),
        )),
      );
    });
  });
}
