import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/database/migrations/fresh_database_creator.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v9.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v15.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/models/scheduled_test.dart';
import 'package:attendance_app/core/models/subject_outline_models.dart';
import 'package:attendance_app/core/models/test_result_models.dart';
import 'package:attendance_app/core/repositories/scheduled_test_repository.dart';
import 'package:attendance_app/core/repositories/syllabus_repository.dart';
import 'package:attendance_app/core/services/connectivity_service.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/services/sync_service.dart';

void main() {
  late Database db;
  late DatabaseHelper dbHelper;
  late ScheduledTestRepository testRepo;
  late SyllabusRepository syllabusRepo;

  const instId = AppConstants.defaultInstituteId;
  const deptA = 'dept_a';
  const deptB = 'dept_b';
  const classA = 'class_a';
  const classB = 'class_b';
  const subSharedA = 'sub_shared_a';
  const subOtherA = 'sub_other_a';
  const subB = 'sub_b';
  const teacherA = 'teacher_a';
  const teacherB = 'teacher_b';
  const teacherC = 'teacher_c';
  const userTeacherA = 'u_teacher_a';
  const userTeacherB = 'u_teacher_b';
  const userTeacherC = 'u_teacher_c';
  const userUnlinked = 'u_teacher_unlinked';
  const userHodA = 'u_hod_a';
  const userHodNone = 'u_hod_none';
  const userAdmin = 'u_admin';
  const userAdminNoPerm = 'u_admin_noperm';
  const stuA = 'stu_a';

  final now = DateTime.now().toUtc().toIso8601String();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    final onlineConnectivity = ConnectivityService.forTesting(
      checkConnectivity: () async => <ConnectivityResult>[
        ConnectivityResult.wifi,
      ],
      onConnectivityChanged: const Stream<List<ConnectivityResult>>.empty(),
      reachabilityProbe: () async => true,
      debounceDuration: Duration.zero,
    );
    await onlineConnectivity.start();
    SyncService.instance.setConnectivityServiceForTesting(
      onlineConnectivity,
      bypassEnabledCheck: true,
    );
    addTearDown(() {
      onlineConnectivity.dispose();
      SyncService.instance.setConnectivityServiceForTesting(
        ConnectivityService.instance,
        bypassEnabledCheck: false,
      );
    });

    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    await db.execute('PRAGMA foreign_keys = ON;');
    await FreshDatabaseCreator.createAndSeed(db);
    await SchemaMigrationV9.execute(db);
    await SchemaMigrationV15.execute(db);
    DatabaseHelper.setTestDatabase(db);
    dbHelper = DatabaseHelper.forTesting(db);

    testRepo = ScheduledTestRepository(
      dbHelper: dbHelper,
      ensureOnline: () async {},
    );
    syllabusRepo = SyllabusRepository(dbHelper: dbHelper);

    for (final d in [(deptA, 'CS', 'Computer Science'), (deptB, 'EE', 'Electrical')]) {
      await db.insert('departments', {
        'id': d.$1,
        'code': d.$2,
        'name': d.$3,
        'created_at': now,
        'updated_at': now,
        'sync_status': 'SYNCED',
        'is_deleted': 0,
        'institute_id': instId,
      });
    }

    for (final c in [(classA, 'CS-1', deptA), (classB, 'EE-1', deptB)]) {
      await db.insert('classes', {
        'id': c.$1,
        'name': c.$2,
        'section': 'A',
        'room': '101',
        'department_id': c.$3,
        'created_at': now,
        'updated_at': now,
        'sync_status': 'SYNCED',
        'is_deleted': 0,
        'institute_id': instId,
      });
    }

    await db.insert('students', {
      'id': stuA,
      'name': 'Ali',
      'roll_number': 'CS-01',
      'class_id': classA,
      'department_id': deptA,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': instId,
    });

    for (final u in [
      (userTeacherA, 'ta', 'teacher'),
      (userTeacherB, 'tb', 'teacher'),
      (userTeacherC, 'tc', 'teacher'),
      (userUnlinked, 'tu', 'teacher'),
    ]) {
      await db.insert('users', {
        'id': u.$1,
        'username': u.$2,
        'password_hash': 'hash',
        'display_name': u.$2,
        'email': '${u.$2}@gilt.edu',
        'role': u.$3,
        'created_at': now,
        'updated_at': now,
        'sync_status': 'SYNCED',
        'is_deleted': 0,
        'institute_id': instId,
      });
    }

    for (final t in [
      (teacherA, userTeacherA, 'Teacher A', deptA),
      (teacherB, userTeacherB, 'Teacher B', deptA),
      (teacherC, userTeacherC, 'Teacher C', deptB),
    ]) {
      await db.insert('teachers', {
        'id': t.$1,
        'user_id': t.$2,
        'name': t.$3,
        'subject': 'General',
        'department_id': t.$4,
        'is_active': 1,
        'created_at': now,
        'updated_at': now,
        'sync_status': 'SYNCED',
        'is_deleted': 0,
        'institute_id': instId,
      });
    }

    // subSharedA is owned by teacherA AND taught by teacherB via timetable_slots
    await db.insert('subjects', {
      'id': subSharedA,
      'name': 'Algorithms',
      'code': 'CS-101',
      'teacher_name': 'Teacher A',
      'teacher_id': teacherA,
      'class_id': classA,
      'department_id': deptA,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': instId,
    });
    await db.insert('subjects', {
      'id': subOtherA,
      'name': 'Operating Systems',
      'code': 'CS-202',
      'teacher_name': 'Teacher B',
      'teacher_id': teacherB,
      'class_id': classA,
      'department_id': deptA,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': instId,
    });
    await db.insert('subjects', {
      'id': subB,
      'name': 'Circuits',
      'code': 'EE-101',
      'teacher_name': 'Teacher C',
      'teacher_id': teacherC,
      'class_id': classB,
      'department_id': deptB,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': instId,
    });

    // Shared subject timetable slot: teacherB also teaches subSharedA
    await db.insert('timetable_slots', {
      'id': 'slot_shared',
      'institute_id': instId,
      'class_id': classA,
      'subject_id': subSharedA,
      'teacher_id': teacherB,
      'room_name': '101',
      'day_of_week': 1,
      'period_slot': 1,
      'start_time': '09:00',
      'end_time': '09:45',
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
    });

    // Seed tests
    await db.insert('scheduled_tests', {
      'id': 'test_a_shared',
      'institute_id': instId,
      'class_id': classA,
      'subject_id': subSharedA,
      'teacher_id': teacherA,
      'test_type': 'class_test',
      'title': 'Teacher A Shared Quiz',
      'test_date': '2026-12-31',
      'status': 'scheduled',
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
    });
    await db.insert('scheduled_tests', {
      'id': 'test_b_dept_b',
      'institute_id': instId,
      'class_id': classB,
      'subject_id': subB,
      'teacher_id': teacherC,
      'test_type': 'class_test',
      'title': 'Dept B Circuits Quiz',
      'test_date': '2026-12-31',
      'status': 'scheduled',
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
    });

    // Seed chapters & topics
    await db.insert('subject_chapters', {
      'id': 'ch_shared_a',
      'institute_id': instId,
      'subject_id': subSharedA,
      'title': 'Sorting',
      'chapter_number': 1,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
    });
    await db.insert('subject_topics', {
      'id': 'top_shared_a',
      'institute_id': instId,
      'subject_id': subSharedA,
      'chapter_id': 'ch_shared_a',
      'title': 'Merge Sort',
      'topic_order': 1,
      'is_covered': 0,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
    });
    await db.insert('subject_chapters', {
      'id': 'ch_other_a',
      'institute_id': instId,
      'subject_id': subOtherA,
      'title': 'Processes',
      'chapter_number': 1,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
    });
    await db.insert('subject_topics', {
      'id': 'top_other_a',
      'institute_id': instId,
      'subject_id': subOtherA,
      'chapter_id': 'ch_other_a',
      'title': 'Scheduling',
      'topic_order': 1,
      'is_covered': 0,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
    });
    await db.insert('subject_chapters', {
      'id': 'ch_b',
      'institute_id': instId,
      'subject_id': subB,
      'title': 'Ohm Law',
      'chapter_number': 1,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
    });
    await db.insert('subject_topics', {
      'id': 'top_b',
      'institute_id': instId,
      'subject_id': subB,
      'chapter_id': 'ch_b',
      'title': 'Resistors',
      'topic_order': 1,
      'is_covered': 0,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
    });

    PermissionService.instance.reset();
    PermissionService.instance.loadRoles([
      Role(id: 'r_admin', name: 'Admin', code: 'admin', isInstituteWide: true),
      Role(id: 'r_admin_noperm', name: 'AdminNoPerm', code: 'custom_admin', isInstituteWide: true),
      Role(id: 'r_hod', name: 'HOD', code: 'hod', isInstituteWide: false),
      Role(id: 'r_teacher', name: 'Teacher', code: 'teacher', isInstituteWide: false),
    ]);
    PermissionService.instance.loadRolePermissions({
      'r_admin': [
        PermissionCodes.testManage,
        PermissionCodes.testView,
        PermissionCodes.syllabusManage,
        PermissionCodes.syllabusView,
      ],
      'r_admin_noperm': [],
      'r_hod': [
        PermissionCodes.testManage,
        PermissionCodes.testView,
        PermissionCodes.syllabusManage,
        PermissionCodes.syllabusView,
      ],
      'r_teacher': [
        PermissionCodes.testManage,
        PermissionCodes.testView,
        PermissionCodes.syllabusManage,
        PermissionCodes.syllabusView,
      ],
    });
    PermissionService.instance.assignRoleToUser(userAdmin, 'r_admin');
    PermissionService.instance.assignRoleToUser(userAdminNoPerm, 'r_admin_noperm');
    PermissionService.instance.assignRoleToUser(userHodA, 'r_hod');
    PermissionService.instance.setUserDepartments(userHodA, {deptA});
    PermissionService.instance.assignRoleToUser(userHodNone, 'r_hod');
    PermissionService.instance.assignRoleToUser(userTeacherA, 'r_teacher');
    PermissionService.instance.assignRoleToUser(userTeacherB, 'r_teacher');
    PermissionService.instance.assignRoleToUser(userTeacherC, 'r_teacher');
    PermissionService.instance.assignRoleToUser(userUnlinked, 'r_teacher');
  });

  tearDown(() async {
    PermissionService.instance.reset();
    DatabaseHelper.setTestDatabase(null);
    await db.close();
  });

  group('Phase 3: ScheduledTestRepository ownership & department scoping', () {
    test('Teacher B cannot edit, reschedule, cancel, delete, or publish results on Teacher A test even on a shared subject', () async {
      PermissionService.instance.currentUserId = userTeacherB;
      final existing = (await testRepo.getById('test_a_shared'))!;

      await expectLater(
        () => testRepo.update(existing.copyWith(title: 'Hijacked'), const []),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        () => testRepo.updateStatus('test_a_shared', TestStatus.postponed),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        () => testRepo.reschedule('test_a_shared', '2027-01-05', '10:00'),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        () => testRepo.cancel('test_a_shared'),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        () => testRepo.softDelete('test_a_shared'),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        () => testRepo.publishTestResults(
          scheduledTestId: 'test_a_shared',
          results: [
            TestResult(
              instituteId: instId,
              scheduledTestId: 'test_a_shared',
              studentId: stuA,
              marksObtained: 10,
            ),
          ],
          assessments: const [],
        ),
        throwsA(isA<PermissionDeniedException>()),
      );

      // Cannot insert impersonating Teacher A
      await expectLater(
        () => testRepo.insert(
          ScheduledTest(
            id: 'test_impersonate',
            instituteId: instId,
            classId: classA,
            subjectId: subSharedA,
            teacherId: teacherA,
            testType: TestType.classTest,
            title: 'Spoofed',
            testDate: '2027-01-01',
          ),
          const [],
        ),
        throwsA(isA<PermissionDeniedException>()),
      );

      // Cannot insert on unassigned subject (subB)
      await expectLater(
        () => testRepo.insert(
          ScheduledTest(
            id: 'test_unassigned_sub',
            instituteId: instId,
            classId: classB,
            subjectId: subB,
            teacherId: teacherB,
            testType: TestType.classTest,
            title: 'Wrong Subject',
            testDate: '2027-01-01',
          ),
          const [],
        ),
        throwsA(isA<PermissionDeniedException>()),
      );

      // Owning Teacher A CAN manage and publish results on test_a_shared
      PermissionService.instance.currentUserId = userTeacherA;
      await testRepo.updateStatus('test_a_shared', TestStatus.postponed);
      await testRepo.publishTestResults(
        scheduledTestId: 'test_a_shared',
        results: [
          TestResult(
            instituteId: instId,
            scheduledTestId: 'test_a_shared',
            studentId: stuA,
            marksObtained: 18,
          ),
        ],
        assessments: const [],
      );
      expect(await testRepo.getResultForStudent('test_a_shared', stuA), isNotNull);
    });

    test('Unlinked teacher fails closed on all test mutations', () async {
      PermissionService.instance.currentUserId = userUnlinked;

      await expectLater(
        () => testRepo.insert(
          ScheduledTest(
            id: 'test_unlinked',
            instituteId: instId,
            classId: classA,
            subjectId: subSharedA,
            teacherId: teacherA,
            testType: TestType.classTest,
            title: 'Unlinked',
            testDate: '2027-01-01',
          ),
          const [],
        ),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        () => testRepo.cancel('test_a_shared'),
        throwsA(isA<PermissionDeniedException>()),
      );
    });

    test('HOD is restricted to assigned department and HOD with 0 departments fails closed', () async {
      // HOD of deptA CAN manage deptA test, CANNOT manage deptB test
      PermissionService.instance.currentUserId = userHodA;
      await testRepo.updateStatus('test_a_shared', TestStatus.postponed);
      await expectLater(
        () => testRepo.cancel('test_b_dept_b'),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        () => testRepo.insert(
          ScheduledTest(
            id: 'test_cross_dept_mix',
            instituteId: instId,
            classId: classA,
            subjectId: subB,
            teacherId: teacherC,
            testType: TestType.classTest,
            title: 'Cross Dept Mix',
            testDate: '2027-01-01',
          ),
          const [],
        ),
        throwsA(isA<PermissionDeniedException>()),
      );

      // HOD with 0 assigned departments fails closed on both
      PermissionService.instance.currentUserId = userHodNone;
      await expectLater(
        () => testRepo.cancel('test_a_shared'),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        () => testRepo.cancel('test_b_dept_b'),
        throwsA(isA<PermissionDeniedException>()),
      );
    });

    test('Institute-wide role requires explicit test.manage permission', () async {
      PermissionService.instance.currentUserId = userAdminNoPerm;
      await expectLater(
        () => testRepo.cancel('test_b_dept_b'),
        throwsA(isA<PermissionDeniedException>()),
      );

      PermissionService.instance.currentUserId = userAdmin;
      await testRepo.cancel('test_b_dept_b');
      expect((await testRepo.getById('test_b_dept_b'))!.status, TestStatus.cancelled);
    });
  });

  group('Phase 3: SyllabusRepository ownership & department scoping', () {
    test('Teacher A cannot edit Teacher B syllabus, and Teacher B can edit shared subject via timetable_slots', () async {
      // Teacher A owns subSharedA (subjects.teacher_id), NOT subOtherA
      PermissionService.instance.currentUserId = userTeacherA;
      await syllabusRepo.setTopicCovered('top_shared_a', true);
      await expectLater(
        () => syllabusRepo.setTopicCovered('top_other_a', true),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        () => syllabusRepo.insertChapter(SubjectChapter(
          id: 'ch_bad',
          instituteId: instId,
          subjectId: subOtherA,
          title: 'Unauthorized',
          chapterNumber: 2,
        )),
        throwsA(isA<PermissionDeniedException>()),
      );
      // Cannot move chapter from own subject into another teacher's subject
      await expectLater(
        () => syllabusRepo.updateChapter(SubjectChapter(
          id: 'ch_shared_a',
          instituteId: instId,
          subjectId: subOtherA,
          title: 'Moved',
          chapterNumber: 1,
        )),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        () => syllabusRepo.softDeleteTopic('top_other_a'),
        throwsA(isA<PermissionDeniedException>()),
      );

      // Teacher B teaches subSharedA via timetable_slots -> allowed!
      PermissionService.instance.currentUserId = userTeacherB;
      await syllabusRepo.insertTopic(SubjectTopic(
        id: 'top_shared_b',
        instituteId: instId,
        subjectId: subSharedA,
        chapterId: 'ch_shared_a',
        title: 'Quick Sort',
        topicOrder: 2,
      ));
      await syllabusRepo.setTopicCovered('top_shared_b', true);
      // Still blocked on deptB subject subB
      await expectLater(
        () => syllabusRepo.softDeleteChapter('ch_b'),
        throwsA(isA<PermissionDeniedException>()),
      );
    });

    test('Unlinked teacher and HOD with 0 departments fail closed on syllabus mutations', () async {
      PermissionService.instance.currentUserId = userUnlinked;
      await expectLater(
        () => syllabusRepo.setTopicCovered('top_shared_a', true),
        throwsA(isA<PermissionDeniedException>()),
      );

      PermissionService.instance.currentUserId = userHodNone;
      await expectLater(
        () => syllabusRepo.setTopicCovered('top_shared_a', true),
        throwsA(isA<PermissionDeniedException>()),
      );
      await expectLater(
        () => syllabusRepo.softDeleteChapter('ch_b'),
        throwsA(isA<PermissionDeniedException>()),
      );

      // HOD of deptA can edit deptA, blocked on deptB
      PermissionService.instance.currentUserId = userHodA;
      await syllabusRepo.setTopicCovered('top_shared_a', true);
      await expectLater(
        () => syllabusRepo.setTopicCovered('top_b', true),
        throwsA(isA<PermissionDeniedException>()),
      );
    });
  });
}
