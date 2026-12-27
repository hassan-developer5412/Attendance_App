// ignore_for_file: depend_on_referenced_packages
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/database/migrations/fresh_database_creator.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v9.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v15.dart';
import 'package:attendance_app/core/models/permission.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/models/scheduled_test.dart';
import 'package:attendance_app/core/models/test_result_models.dart';
import 'package:attendance_app/core/models/user.dart';
import 'package:attendance_app/core/repositories/academic_session_repository.dart';
import 'package:attendance_app/core/repositories/attendance_repository.dart';
import 'package:attendance_app/core/repositories/class_repository.dart';
import 'package:attendance_app/core/repositories/department_repository.dart';
import 'package:attendance_app/core/repositories/faculty_repository.dart';
import 'package:attendance_app/core/repositories/leave_repository.dart';
import 'package:attendance_app/core/repositories/notice_repository.dart';
import 'package:attendance_app/core/repositories/scheduled_test_repository.dart';
import 'package:attendance_app/core/repositories/student_repository.dart';
import 'package:attendance_app/core/repositories/subject_repository.dart';
import 'package:attendance_app/core/repositories/syllabus_repository.dart';
import 'package:attendance_app/core/repositories/timetable_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/state/attendance_store.dart';
import 'package:attendance_app/core/state/auth_store.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/state/leave_store.dart';
import 'package:attendance_app/core/state/notice_store.dart';
import 'package:attendance_app/core/state/rbac_store.dart';
import 'package:attendance_app/core/state/scheduled_test_store.dart';
import 'package:attendance_app/core/state/syllabus_store.dart';
import 'package:attendance_app/core/state/timetable_store.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/test_results_entry_page.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/tests_management_page.dart';
import 'package:attendance_app/features/parent_view/presentation/parent_view_content.dart';
import 'package:attendance_app/features/student_view/presentation/student_self_view_content.dart';

class _FakeAuthStore extends AuthStore {
  _FakeAuthStore(this._user);
  final User? _user;

  @override
  User? get currentUser => _user;

  @override
  bool get isLoggedIn => _user != null;

  @override
  UserRole? get currentUserRole => _user?.role;
}

class _FakeAttendanceRepository extends AttendanceRepository {
  @override
  Future<List<Map<String, dynamic>>> getDetailedAttendanceForStudent(
    String studentId,
  ) async =>
      [];
}

void main() {
  late Database db;
  late DatabaseHelper dbHelper;

  late InstituteStore instituteStore;
  late TimetableStore timetableStore;
  late SyllabusStore syllabusStore;
  late ScheduledTestStore onlineTestStore;
  late ScheduledTestStore offlineTestStore;
  late NoticeStore noticeStore;
  late AttendanceStore attendanceStore;
  late LeaveStore leaveStore;

  const instId = AppConstants.defaultInstituteId;

  String isoOffset(int days) {
    final dt = DateTime.now().add(Duration(days: days));
    return '${dt.year.toString().padLeft(4, '0')}-'
        '${dt.month.toString().padLeft(2, '0')}-'
        '${dt.day.toString().padLeft(2, '0')}';
  }

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
  });

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    await db.execute('PRAGMA foreign_keys = ON;');
    await FreshDatabaseCreator.createAndSeed(db);
    await SchemaMigrationV9.execute(db);
    await SchemaMigrationV15.execute(db);
    DatabaseHelper.setTestDatabase(db);
    dbHelper = DatabaseHelper.forTesting(db);

    final now = DateTime.now().toUtc().toIso8601String();

    await db.insert('departments', {
      'id': 'dept_cit',
      'code': 'CIT-TEST',
      'name': 'Computer Information Technology',
      'is_active': 1,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': instId,
      'is_synced': 1,
    });
    await db.insert('academic_sessions', {
      'id': 'sess_1',
      'name': '2025-2028',
      'start_date': '2025-09-01T00:00:00.000Z',
      'end_date': '2028-06-30T00:00:00.000Z',
      'is_current': 1,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': instId,
      'is_synced': 1,
    });
    await db.insert('classes', {
      'id': 'class_1',
      'name': 'CIT',
      'section': 'A',
      'room': '101',
      'department_id': 'dept_cit',
      'academic_session_id': 'sess_1',
      'class_name': 'CIT',
      'current_year': '2nd Year',
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': instId,
      'is_synced': 1,
    });

    for (final u in [
      {'id': 'u_teacher_1', 'username': 'teacher1', 'role': 'teacher', 'name': 'Prof. Zara'},
      {'id': 'u_student_1', 'username': 'student1', 'role': 'student', 'name': 'Ali Khan'},
      {'id': 'u_parent_1', 'username': 'parent1', 'role': 'parent', 'name': 'Parent Khan'},
    ]) {
      await db.insert('users', {
        'id': u['id'],
        'username': u['username'],
        'email': '${u['username']}@gilt.edu',
        'password_hash': 'hash',
        'role': u['role'],
        'display_name': u['name'],
        'created_at': now,
        'updated_at': now,
        'sync_status': 'SYNCED',
        'is_deleted': 0,
        'institute_id': instId,
        'is_synced': 1,
      });
    }

    await db.insert('teachers', {
      'id': 'teacher_1',
      'user_id': 'u_teacher_1',
      'name': 'Prof. Zara',
      'subject': 'Networking',
      'department_id': 'dept_cit',
      'is_active': 1,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': instId,
      'is_synced': 1,
    });

    await db.insert('students', {
      'id': 'stu_1',
      'user_id': 'u_student_1',
      'name': 'Ali Khan',
      'roll_number': 'CIT-001',
      'class_id': 'class_1',
      'department_id': 'dept_cit',
      'academic_session_id': 'sess_1',
      'current_year': '2nd Year',
      'is_active': 1,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': instId,
      'is_synced': 1,
    });
    await db.insert('parents', {
      'id': 'parent_link_1',
      'user_id': 'u_parent_1',
      'student_id': 'stu_1',
      'relationship': 'Father',
      'institute_id': instId,
      'created_at': now,
      'updated_at': now,
      'is_deleted': 0,
      'sync_status': 'SYNCED',
      'is_synced': 1,
    });
    await db.insert('students', {
      'id': 'stu_2',
      'name': 'Sara Ahmed',
      'roll_number': 'CIT-002',
      'class_id': 'class_1',
      'department_id': 'dept_cit',
      'academic_session_id': 'sess_1',
      'current_year': '2nd Year',
      'is_active': 1,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': instId,
      'is_synced': 1,
    });

    await db.insert('subjects', {
      'id': 'sub_1',
      'name': 'Computer Networks',
      'code': 'NET-201',
      'class_id': 'class_1',
      'teacher_id': 'teacher_1',
      'teacher_name': 'Prof. Zara',
      'department_id': 'dept_cit',
      'year': '2nd Year',
      'subject_type': 'THEORY',
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': instId,
      'is_synced': 1,
    });

    await db.insert('subject_chapters', {
      'id': 'ch_1',
      'institute_id': instId,
      'subject_id': 'sub_1',
      'title': 'OSI & TCP/IP',
      'chapter_number': 1,
      'created_at': now,
      'updated_at': now,
      'is_deleted': 0,
      'sync_status': 'SYNCED',
      'is_synced': 1,
    });
    for (final t in [
      {'id': 'top_1', 'title': 'OSI Layers', 'order': 1},
      {'id': 'top_2', 'title': 'Subnetting & CIDR', 'order': 2},
      {'id': 'top_3', 'title': 'ARP & ICMP', 'order': 3},
    ]) {
      await db.insert('subject_topics', {
        'id': t['id'],
        'institute_id': instId,
        'subject_id': 'sub_1',
        'chapter_id': 'ch_1',
        'title': t['title'],
        'topic_order': t['order'],
        'is_covered': 1,
        'covered_at': now,
        'created_at': now,
        'updated_at': now,
        'is_deleted': 0,
        'sync_status': 'SYNCED',
        'is_synced': 1,
      });
    }

    PermissionService.instance.reset();
    final teacherRole = Role(
      id: 'r_teacher',
      name: 'Teacher',
      code: 'teacher',
      isInstituteWide: false,
    );
    final studentRole = Role(
      id: 'r_student',
      name: 'Student',
      code: 'student',
      isInstituteWide: false,
    );
    PermissionService.instance.loadRoles([teacherRole, studentRole]);
    PermissionService.instance.loadPermissions([
      Permission(id: 'p1', module: 'dashboard', code: PermissionCodes.dashboardView, description: ''),
      Permission(id: 'p2', module: 'tests', code: PermissionCodes.testView, description: ''),
      Permission(id: 'p3', module: 'tests', code: PermissionCodes.testManage, description: ''),
      Permission(id: 'p4', module: 'syllabus', code: PermissionCodes.syllabusView, description: ''),
      Permission(id: 'p5', module: 'notices', code: PermissionCodes.noticeView, description: ''),
      Permission(id: 'p6', module: 'timetable', code: PermissionCodes.timetableView, description: ''),
      Permission(id: 'p7', module: 'attendance', code: PermissionCodes.attendanceView, description: ''),
      Permission(id: 'p8', module: 'leave', code: PermissionCodes.leaveView, description: ''),
    ]);
    PermissionService.instance.loadRolePermissions({
      'r_teacher': [
        PermissionCodes.dashboardView,
        PermissionCodes.testView,
        PermissionCodes.testManage,
        PermissionCodes.syllabusView,
        PermissionCodes.noticeView,
      ],
      'r_student': [
        PermissionCodes.dashboardView,
        PermissionCodes.testView,
        PermissionCodes.noticeView,
        PermissionCodes.timetableView,
        PermissionCodes.attendanceView,
        PermissionCodes.leaveView,
      ],
    });
    PermissionService.instance.assignRoleToUser('u_teacher_1', 'r_teacher');
    PermissionService.instance.setUserDepartments('u_teacher_1', {'dept_cit'});
    PermissionService.instance.assignRoleToUser('u_student_1', 'r_student');
    PermissionService.instance.setUserDepartments('u_student_1', {'dept_cit'});
    PermissionService.instance.assignRoleToUser('u_parent_1', 'r_student');
    PermissionService.instance.setUserDepartments('u_parent_1', {'dept_cit'});
    PermissionService.instance.currentUserId = 'u_teacher_1';

    instituteStore = InstituteStore(
      departmentRepository: DepartmentRepository(dbHelper: dbHelper),
      academicSessionRepository: AcademicSessionRepository(dbHelper: dbHelper),
      classRepository: ClassRepository(dbHelper: dbHelper),
      subjectRepository: SubjectRepository(dbHelper: dbHelper),
      facultyRepository: FacultyRepository(dbHelper: dbHelper),
      studentRepository: StudentRepository(dbHelper: dbHelper),
      databaseHelper: dbHelper,
    );
    timetableStore = TimetableStore(
      repository: TimetableRepository(dbHelper: dbHelper),
    );
    syllabusStore = SyllabusStore(
      repository: SyllabusRepository(dbHelper: dbHelper),
    );
    onlineTestStore = ScheduledTestStore(
      repository: ScheduledTestRepository(
        dbHelper: dbHelper,
        ensureOnline: () async {},
      ),
    );
    offlineTestStore = ScheduledTestStore(
      repository: ScheduledTestRepository(dbHelper: dbHelper),
    );
    noticeStore = NoticeStore(
      repository: NoticeRepository(dbHelper: dbHelper),
    );
    attendanceStore = AttendanceStore(
      repository: _FakeAttendanceRepository(),
    );
    leaveStore = LeaveStore(
      repository: LeaveRepository(dbHelper: dbHelper),
    );

    await instituteStore.init();
    await timetableStore.init();
    await syllabusStore.init();
    await onlineTestStore.init();
    await offlineTestStore.init();
    await noticeStore.init();
  });

  tearDown(() async {
    DatabaseHelper.setTestDatabase(null);
    PermissionService.instance.reset();
    await db.close();
  });

  Widget buildApp({
    required User user,
    required Widget child,
    ScheduledTestStore? testStore,
  }) {
    final rbacStore = RBACStore();
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthStore>.value(value: _FakeAuthStore(user)),
        ChangeNotifierProvider<RBACStore>.value(value: rbacStore),
        ChangeNotifierProvider<InstituteStore>.value(value: instituteStore),
        ChangeNotifierProvider<TimetableStore>.value(value: timetableStore),
        ChangeNotifierProvider<SyllabusStore>.value(value: syllabusStore),
        ChangeNotifierProvider<ScheduledTestStore>.value(
          value: testStore ?? onlineTestStore,
        ),
        ChangeNotifierProvider<NoticeStore>.value(value: noticeStore),
        ChangeNotifierProvider<AttendanceStore>.value(value: attendanceStore),
        ChangeNotifierProvider<LeaveStore>.value(value: leaveStore),
      ],
      child: MaterialApp(home: Scaffold(body: child)),
    );
  }

  Future<ScheduledTestWithTopics> seedTest({
    String id = 'test_past_1',
    String title = 'Past Networking Quiz',
    int daysOffset = -3,
    TestStatus status = TestStatus.scheduled,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('scheduled_tests', {
      'id': id,
      'institute_id': instId,
      'academic_session_id': 'sess_1',
      'class_id': 'class_1',
      'subject_id': 'sub_1',
      'teacher_id': 'teacher_1',
      'test_type': TestType.classTest.value,
      'title': title,
      'test_date': isoOffset(daysOffset),
      'start_time': '09:00',
      'total_marks': 20.0,
      'passing_marks': 8.0,
      'status': status.value,
      'created_at': now,
      'updated_at': now,
      'is_deleted': 0,
      'sync_status': 'SYNCED',
      'is_synced': 1,
    });
    for (final tid in ['top_1', 'top_2', 'top_3']) {
      await db.insert('scheduled_test_topics', {
        'id': 'stt_${id}_$tid',
        'scheduled_test_id': id,
        'topic_id': tid,
        'created_at': now,
      });
    }
    await onlineTestStore.init();
    await offlineTestStore.init();
    return onlineTestStore.testsWithTopics.firstWhere((e) => e.test.id == id);
  }

  Future<void> pumpRealAsync(
    WidgetTester tester,
    Widget widget, {
    int delayMs = 200,
  }) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(widget);
      await Future<void>.delayed(Duration(milliseconds: delayMs));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
  }

  Future<void> runAsyncDelay(WidgetTester tester, {int delayMs = 150}) async {
    await tester.runAsync(() async {
      await Future<void>.delayed(Duration(milliseconds: delayMs));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
  }

  group('TestResult & StudentTopicAssessment store persistence', () {
    test('saves and loads marks, absent flag, remarks, and all 3 topic readiness levels', () async {
      final testItem = await seedTest();
      final now = DateTime.now().toUtc();

      await onlineTestStore.publishTestResults(
        scheduledTestId: testItem.test.id,
        results: [
          TestResult(
            instituteId: instId,
            scheduledTestId: testItem.test.id,
            studentId: 'stu_1',
            marksObtained: 16.0,
            isAbsent: false,
            remarks: 'Great work',
            publishedAt: now,
          ),
          TestResult(
            instituteId: instId,
            scheduledTestId: testItem.test.id,
            studentId: 'stu_2',
            marksObtained: null,
            isAbsent: true,
            remarks: 'Absent',
            publishedAt: now,
          ),
        ],
        assessments: [
          StudentTopicAssessment(
            instituteId: instId,
            scheduledTestId: testItem.test.id,
            studentId: 'stu_1',
            topicId: 'top_1',
            readinessLevel: TopicReadinessLevel.wellPrepared,
          ),
          StudentTopicAssessment(
            instituteId: instId,
            scheduledTestId: testItem.test.id,
            studentId: 'stu_1',
            topicId: 'top_2',
            readinessLevel: TopicReadinessLevel.partlyPrepared,
          ),
          StudentTopicAssessment(
            instituteId: instId,
            scheduledTestId: testItem.test.id,
            studentId: 'stu_1',
            topicId: 'top_3',
            readinessLevel: TopicReadinessLevel.needsAttention,
          ),
        ],
      );

      final loaded = await onlineTestStore.getResultsWithAssessmentsForTest(testItem.test.id);
      expect(loaded, hasLength(2));

      final stu1Results = await onlineTestStore.getResultsForStudent('stu_1');
      expect(stu1Results, hasLength(1));
      expect(stu1Results.first.marksObtained, 16.0);
      expect(stu1Results.first.isAbsent, isFalse);
      expect(stu1Results.first.remarks, 'Great work');

      final stu2Results = await onlineTestStore.getResultsForStudent('stu_2');
      expect(stu2Results, hasLength(1));
      expect(stu2Results.first.isAbsent, isTrue);

      final stu1Assessments = await onlineTestStore.getAssessmentsForStudent('stu_1');
      expect(stu1Assessments, hasLength(3));
      expect(
        stu1Assessments.map((a) => a.readinessLevel).toSet(),
        containsAll(TopicReadinessLevel.values),
      );

      final aggregates = await onlineTestStore.getTopicAggregatesForStudentInSubject(
        'stu_1',
        'sub_1',
      );
      expect(aggregates, hasLength(3));
    });
  });

  group('TestsManagementPage result status & actions', () {
    testWidgets('shows Pending Results & Publish Results on non-cancelled past/upcoming cards, hides on cancelled', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.runAsync(() async {
        await seedTest(id: 't_up', title: 'Upcoming Quiz', daysOffset: 3);
        await seedTest(id: 't_past', title: 'Past Quiz', daysOffset: -3);
        await seedTest(
          id: 't_cancel',
          title: 'Cancelled Quiz',
          daysOffset: 4,
          status: TestStatus.cancelled,
        );
      });

      final teacherUser = User(
        id: 'u_teacher_1',
        username: 'teacher1',
        email: 'teacher1@gilt.edu',
        role: UserRole.teacher,
        displayName: 'Prof. Zara',
      );

      await pumpRealAsync(
        tester,
        buildApp(user: teacherUser, child: const TestsManagementPage()),
      );

      // Upcoming tab: t_up has Pending Results + Publish Results; t_cancel has neither
      expect(find.text('Pending Results'), findsWidgets);
      expect(find.byKey(const ValueKey('publish_results_btn_t_up')), findsOneWidget);
      expect(find.byKey(const ValueKey('publish_results_btn_t_cancel')), findsNothing);

      // Switch to Past / Completed tab: t_past also has Pending Results + Publish Results
      await tester.tap(find.text('Past / Completed (1)'));
      await runAsyncDelay(tester);
      expect(find.text('Pending Results'), findsWidgets);
      expect(find.byKey(const ValueKey('publish_results_btn_t_past')), findsOneWidget);
    });
  });

  group('TestResultsEntryPage workflow', () {
    testWidgets('supports bulk default, individual 3-state topic ratings, absent toggle, validation, and publish + auto-notice', (tester) async {
      tester.view.physicalSize = const Size(1280, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final testItem = await tester.runAsync(() => seedTest());
      if (testItem == null) fail('seedTest returned null');
      final teacherUser = User(
        id: 'u_teacher_1',
        username: 'teacher1',
        email: 'teacher1@gilt.edu',
        role: UserRole.teacher,
        displayName: 'Prof. Zara',
      );

      await pumpRealAsync(
        tester,
        buildApp(
          user: teacherUser,
          child: TestResultsEntryPage(test: testItem),
        ),
      );

      // Test header & bulk default bar
      expect(find.text('Past Networking Quiz'), findsOneWidget);
      expect(find.text('Set Class Default'), findsOneWidget);
      expect(find.text('Ali Khan'), findsOneWidget);
      expect(find.text('Sara Ahmed'), findsOneWidget);

      // Tap bulk default "Well Prepared"
      await tester.tap(find.widgetWithText(ChoiceChip, 'Well Prepared'));
      await tester.pump();

      // Enter invalid marks (> 20) first to verify validation
      final stu1Card = find.byKey(const ValueKey('student_stu_1'));
      final stu1MarksField = find.descendant(
        of: stu1Card,
        matching: find.byType(TextFormField).first,
      );
      await tester.enterText(stu1MarksField, '25');
      final publishBtn = find.byKey(const ValueKey('publish_results_button'));
      await tester.scrollUntilVisible(
        publishBtn,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      await tester.tap(publishBtn);
      await tester.pump();
      expect(find.text('Marks <= 20'), findsOneWidget);

      // Fix marks to valid value (17)
      await tester.scrollUntilVisible(
        stu1MarksField,
        -300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      await tester.enterText(stu1MarksField, '17');

      // Customize Ali Khan's 2nd topic to Partly Prepared and 3rd topic to Needs Attention
      final stu1Partly = find.descendant(
        of: stu1Card,
        matching: find.text('Partly Prepared'),
      );
      final stu1Needs = find.descendant(
        of: stu1Card,
        matching: find.text('Needs Attention'),
      );
      await tester.tap(stu1Partly.at(1));
      await tester.tap(stu1Needs.at(2));

      // Toggle Sara Ahmed Absent
      final stu2Card = find.byKey(const ValueKey('student_stu_2'));
      final stu2Switch = find.descendant(
        of: stu2Card,
        matching: find.byType(Switch),
      );
      await tester.scrollUntilVisible(
        stu2Switch,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      await tester.tap(stu2Switch);
      await tester.pump();

      // Publish results
      await tester.scrollUntilVisible(
        publishBtn,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      await tester.tap(publishBtn);
      await runAsyncDelay(tester, delayMs: 250);

      // Verify persisted results & assessments
      await tester.runAsync(() async {
        final stu1Result =
            await onlineTestStore.getResultForStudent(testItem.test.id, 'stu_1');
        expect(stu1Result?.marksObtained, 17.0);
        final stu2Result =
            await onlineTestStore.getResultForStudent(testItem.test.id, 'stu_2');
        expect(stu2Result?.isAbsent, isTrue);

        final stu1Assessments = await onlineTestStore.getAssessmentsForStudentInTest(
          testItem.test.id,
          'stu_1',
        );
        final byTopic = {for (final a in stu1Assessments) a.topicId: a.readinessLevel};
        expect(byTopic['top_1'], TopicReadinessLevel.wellPrepared);
        expect(byTopic['top_2'], TopicReadinessLevel.partlyPrepared);
        expect(byTopic['top_3'], TopicReadinessLevel.needsAttention);
      });

      // Verify auto-generated Notice
      expect(
        noticeStore.notices.any((n) => n.title.contains('Results Published')),
        isTrue,
      );
    });

    testWidgets('blocks publishing when offline', (tester) async {
      tester.view.physicalSize = const Size(1280, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final testItem = await tester.runAsync(() => seedTest());
      if (testItem == null) fail('seedTest returned null');
      final teacherUser = User(
        id: 'u_teacher_1',
        username: 'teacher1',
        email: 'teacher1@gilt.edu',
        role: UserRole.teacher,
        displayName: 'Prof. Zara',
      );

      await pumpRealAsync(
        tester,
        buildApp(
          user: teacherUser,
          testStore: offlineTestStore,
          child: TestResultsEntryPage(test: testItem),
        ),
      );

      final publishBtn = find.byKey(const ValueKey('publish_results_button'));
      await tester.scrollUntilVisible(
        publishBtn,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      await tester.tap(publishBtn);
      await runAsyncDelay(tester);

      expect(
        find.textContaining('offline'),
        findsOneWidget,
      );
    });
  });

  group('Student & Parent Portal test results and topic breakdowns', () {
    Future<void> seedPublishedResultsForStu1() async {
      final testItem = await seedTest();
      final now = DateTime.now().toUtc();
      await onlineTestStore.publishTestResults(
        scheduledTestId: testItem.test.id,
        results: [
          TestResult(
            instituteId: instId,
            scheduledTestId: testItem.test.id,
            studentId: 'stu_1',
            marksObtained: 15.0,
            isAbsent: false,
            remarks: 'Solid understanding of OSI',
            publishedAt: now,
          ),
        ],
        assessments: [
          StudentTopicAssessment(
            instituteId: instId,
            scheduledTestId: testItem.test.id,
            studentId: 'stu_1',
            topicId: 'top_1',
            readinessLevel: TopicReadinessLevel.wellPrepared,
          ),
          StudentTopicAssessment(
            instituteId: instId,
            scheduledTestId: testItem.test.id,
            studentId: 'stu_1',
            topicId: 'top_2',
            readinessLevel: TopicReadinessLevel.partlyPrepared,
          ),
          StudentTopicAssessment(
            instituteId: instId,
            scheduledTestId: testItem.test.id,
            studentId: 'stu_1',
            topicId: 'top_3',
            readinessLevel: TopicReadinessLevel.needsAttention,
          ),
        ],
      );
    }

    testWidgets('StudentSelfViewContent shows Topic Strengths & Weaknesses and past test marks + topic breakdown', (tester) async {
      tester.view.physicalSize = const Size(1024, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.runAsync(() => seedPublishedResultsForStu1());
      PermissionService.instance.currentUserId = 'u_student_1';

      final studentUser = User(
        id: 'u_student_1',
        username: 'student1',
        email: 'student1@gilt.edu',
        role: UserRole.student,
        displayName: 'Ali Khan',
        rollNo: 'CIT-001',
      );

      await pumpRealAsync(
        tester,
        buildApp(
          user: studentUser,
          child: const StudentSelfViewContent(initialTab: 4, studentId: 'stu_1'),
        ),
        delayMs: 300,
      );
      for (var i = 0; i < 10; i++) {
        if (find.text('Topic Strengths & Weaknesses').evaluate().isNotEmpty) {
          break;
        }
        await runAsyncDelay(tester, delayMs: 150);
      }

      // Topic Strengths & Weaknesses card at top
      expect(find.text('Topic Strengths & Weaknesses'), findsOneWidget);
      expect(find.text('Strongest'), findsOneWidget);
      expect(find.text('Partly Covered'), findsOneWidget);
      expect(find.text('Needs Attention'), findsOneWidget);

      // Switch to Past / Completed sub-tab
      await tester.tap(find.text('Past / Completed'));
      await runAsyncDelay(tester);

      expect(find.text('15 / 20'), findsOneWidget);
      expect(find.text('Passed'), findsOneWidget);
      expect(find.text('Topic-Wise Performance Breakdown'), findsOneWidget);
      expect(find.text('Well Prepared'), findsOneWidget);
      expect(find.text('Partly Prepared'), findsOneWidget);
      expect(find.text('Needs Attention'), findsWidgets);
    });

    testWidgets('ParentViewContent shows Topic Strengths & Weaknesses and past test marks + topic breakdown', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1024, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.runAsync(() => seedPublishedResultsForStu1());
      PermissionService.instance.currentUserId = 'u_parent_1';

      final parentUser = User(
        id: 'u_parent_1',
        username: 'parent1',
        email: 'parent1@gilt.edu',
        role: UserRole.student,
        displayName: 'Parent Khan',
        rollNo: 'CIT-001',
      );

      await pumpRealAsync(
        tester,
        buildApp(
          user: parentUser,
          child: const ParentViewContent(initialTab: 4, studentId: 'stu_1'),
        ),
        delayMs: 300,
      );
      for (var i = 0; i < 10; i++) {
        if (find.text('Topic Strengths & Weaknesses').evaluate().isNotEmpty) {
          break;
        }
        await runAsyncDelay(tester, delayMs: 150);
      }

      expect(find.text('Topic Strengths & Weaknesses'), findsOneWidget);

      await tester.tap(find.text('Past / Completed'));
      await runAsyncDelay(tester);

      expect(find.text('15 / 20'), findsOneWidget);
      expect(find.text('Passed'), findsOneWidget);
      expect(find.text('Topic-Wise Performance Breakdown'), findsOneWidget);
    });
  });
}
