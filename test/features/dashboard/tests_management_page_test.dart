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
import 'package:attendance_app/core/models/notice.dart';
import 'package:attendance_app/core/models/permission.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/models/scheduled_test.dart';
import 'package:attendance_app/core/models/user.dart';
import 'package:attendance_app/core/repositories/academic_session_repository.dart';
import 'package:attendance_app/core/repositories/attendance_repository.dart';
import 'package:attendance_app/core/repositories/class_repository.dart';
import 'package:attendance_app/core/repositories/department_repository.dart';
import 'package:attendance_app/core/repositories/faculty_repository.dart';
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
import 'package:attendance_app/core/state/notice_store.dart';
import 'package:attendance_app/core/state/rbac_store.dart';
import 'package:attendance_app/core/state/scheduled_test_store.dart';
import 'package:attendance_app/core/state/syllabus_store.dart';
import 'package:attendance_app/core/state/timetable_store.dart';
import 'package:attendance_app/features/dashboard/presentation/dashboard_shell.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/dashboard_content.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/tests_management_page.dart';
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
    DatabaseHelper.setTestDatabase(db);
    dbHelper = DatabaseHelper.forTesting(db);

    final now = DateTime.now().toUtc().toIso8601String();

    // Seed department, session, classes, teachers, subjects, timetable, syllabus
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
    await db.insert('classes', {
      'id': 'class_2',
      'name': 'CIT',
      'section': 'B',
      'room': '102',
      'department_id': 'dept_cit',
      'academic_session_id': 'sess_1',
      'class_name': 'CIT',
      'current_year': '3rd Year',
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': instId,
      'is_synced': 1,
    });

    await db.insert('users', {
      'id': 'u_teacher_1',
      'username': 'ali',
      'password_hash': 'hash',
      'display_name': 'Mr. Ali',
      'email': 'ali@gilt.edu',
      'role': 'teacher',
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': instId,
      'is_synced': 1,
    });
    await db.insert('users', {
      'id': 'u_teacher_2',
      'username': 'sara',
      'password_hash': 'hash',
      'display_name': 'Ms. Sara',
      'email': 'sara@gilt.edu',
      'role': 'teacher',
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': instId,
      'is_synced': 1,
    });

    await db.insert('teachers', {
      'id': 'teacher_1',
      'name': 'Mr. Ali',
      'subject': 'Networking',
      'department_id': 'dept_cit',
      'user_id': 'u_teacher_1',
      'is_active': 1,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': instId,
      'is_synced': 1,
    });

    await db.insert('teachers', {
      'id': 'teacher_2',
      'name': 'Ms. Sara',
      'subject': 'Databases',
      'department_id': 'dept_cit',
      'user_id': 'u_teacher_2',
      'is_active': 1,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': instId,
      'is_synced': 1,
    });

    // sub_1 assigned directly to teacher_1
    await db.insert('subjects', {
      'id': 'sub_1',
      'name': 'Computer Networks',
      'code': 'CIT-201',
      'teacher_name': 'Mr. Ali',
      'class_id': 'class_1',
      'department_id': 'dept_cit',
      'academic_session_id': 'sess_1',
      'year': '2nd Year',
      'teacher_id': 'teacher_1',
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': instId,
      'is_synced': 1,
    });
    // sub_2 assigned to teacher_2 (and NOT teacher_1)
    await db.insert('subjects', {
      'id': 'sub_2',
      'name': 'Database Systems',
      'code': 'CIT-301',
      'teacher_name': 'Ms. Sara',
      'class_id': 'class_2',
      'department_id': 'dept_cit',
      'academic_session_id': 'sess_1',
      'year': '3rd Year',
      'teacher_id': 'teacher_2',
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': instId,
      'is_synced': 1,
    });

    // Timetable slot for teacher_1 & sub_1 in class_1
    await db.insert('timetable_slots', {
      'id': 'slot_1',
      'institute_id': instId,
      'academic_session_id': 'sess_1',
      'class_id': 'class_1',
      'subject_id': 'sub_1',
      'teacher_id': 'teacher_1',
      'room_name': 'Lab 1',
      'day_of_week': 1,
      'period_slot': 2,
      'start_time': '09:50',
      'end_time': '10:40',
      'is_lab': 0,
      'created_at': now,
      'updated_at': now,
      'is_deleted': 0,
      'sync_status': 'SYNCED',
      'is_synced': 1,
    });

    // Syllabus chapters and topics for sub_1
    await db.insert('subject_chapters', {
      'id': 'ch_1',
      'institute_id': instId,
      'subject_id': 'sub_1',
      'title': 'VLANs & Switching',
      'chapter_number': 2,
      'created_at': now,
      'updated_at': now,
      'is_deleted': 0,
      'sync_status': 'SYNCED',
      'is_synced': 1,
    });
    await db.insert('subject_topics', {
      'id': 'top_1',
      'institute_id': instId,
      'subject_id': 'sub_1',
      'chapter_id': 'ch_1',
      'title': 'VLAN Tagging (802.1Q)',
      'topic_order': 1,
      'is_covered': 1,
      'covered_at': now,
      'created_at': now,
      'updated_at': now,
      'is_deleted': 0,
      'sync_status': 'SYNCED',
      'is_synced': 1,
    });
    await db.insert('subject_topics', {
      'id': 'top_2',
      'institute_id': instId,
      'subject_id': 'sub_1',
      'chapter_id': 'ch_1',
      'title': 'Subnetting & CIDR',
      'topic_order': 2,
      'is_covered': 0,
      'created_at': now,
      'updated_at': now,
      'is_deleted': 0,
      'sync_status': 'SYNCED',
      'is_synced': 1,
    });

    PermissionService.instance.reset();
    final adminRole = Role(
      id: 'r_admin',
      name: 'Administrator',
      code: 'admin',
      isInstituteWide: true,
    );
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
    PermissionService.instance.loadRoles([adminRole, teacherRole, studentRole]);
    PermissionService.instance.loadPermissions([
      Permission(id: 'p1', module: 'dashboard', code: PermissionCodes.dashboardView, description: ''),
      Permission(id: 'p2', module: 'tests', code: PermissionCodes.testView, description: ''),
      Permission(id: 'p3', module: 'tests', code: PermissionCodes.testManage, description: ''),
      Permission(id: 'p4', module: 'syllabus', code: PermissionCodes.syllabusView, description: ''),
      Permission(id: 'p5', module: 'syllabus', code: PermissionCodes.syllabusManage, description: ''),
      Permission(id: 'p6', module: 'notices', code: PermissionCodes.noticeView, description: ''),
      Permission(id: 'p7', module: 'notices', code: PermissionCodes.noticeManage, description: ''),
    ]);
    PermissionService.instance.loadRolePermissions({
      'r_teacher': [
        PermissionCodes.dashboardView,
        PermissionCodes.testView,
        PermissionCodes.testManage,
        PermissionCodes.syllabusView,
        PermissionCodes.syllabusManage,
        PermissionCodes.noticeView,
      ],
      'r_student': [
        PermissionCodes.dashboardView,
        PermissionCodes.testView,
        PermissionCodes.noticeView,
      ],
    });
    PermissionService.instance.assignRoleToUser('u_admin', 'r_admin');
    PermissionService.instance.assignRoleToUser('u_teacher_1', 'r_teacher');
    PermissionService.instance.setUserDepartments('u_teacher_1', {'dept_cit'});
    PermissionService.instance.assignRoleToUser('u_student_1', 'r_student');
    PermissionService.instance.setUserDepartments('u_student_1', {'dept_cit'});

    // Start as teacher_1 by default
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
    ScheduledTestStore? testStoreOverride,
  }) {
    PermissionService.instance.currentUserId = user.id;
    final rbacStore = RBACStore();
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthStore>.value(value: _FakeAuthStore(user)),
        ChangeNotifierProvider<RBACStore>.value(value: rbacStore),
        ChangeNotifierProvider<InstituteStore>.value(value: instituteStore),
        ChangeNotifierProvider<TimetableStore>.value(value: timetableStore),
        ChangeNotifierProvider<SyllabusStore>.value(value: syllabusStore),
        ChangeNotifierProvider<ScheduledTestStore>.value(
          value: testStoreOverride ?? onlineTestStore,
        ),
        ChangeNotifierProvider<NoticeStore>.value(value: noticeStore),
        ChangeNotifierProvider<AttendanceStore>.value(value: attendanceStore),
      ],
      child: MaterialApp(home: child),
    );
  }

  group('NoticeRepository & NoticeStore test-notice permissions', () {
    test('Teacher with test.manage (without notice.manage) can publish auto-test notice visible to Student & Parent', () async {
      PermissionService.instance.currentUserId = 'u_teacher_1';

      // General notice insert still requires notice.manage
      await expectLater(
        () => NoticeRepository(dbHelper: dbHelper).insert(
          Notice(
            instituteId: instId,
            title: 'General',
            body: 'Body',
            publishedBy: 'u_teacher_1',
          ),
        ),
        throwsA(isA<PermissionDeniedException>()),
      );

      // Test notice insert succeeds for teacher holding test.manage
      await noticeStore.addTestNotice(
        instituteId: instId,
        title: 'New Class Test: Computer Networks (CIT-2nd Year)',
        body: 'Class Test on VLANs & Switching',
        publishedBy: 'u_teacher_1',
        publishedByName: 'Mr. Ali',
        targetRole: 'all',
        departmentId: 'dept_cit',
      );

      final studentVisible = noticeStore.noticesForUser(
        role: 'student',
        departmentId: 'dept_cit',
      );
      final parentVisible = noticeStore.noticesForUser(
        role: 'parent',
        departmentId: 'dept_cit',
      );
      expect(studentVisible, hasLength(1));
      expect(parentVisible, hasLength(1));
      expect(studentVisible.first.title, contains('Computer Networks'));
    });

    test('Student without test.manage or notice.manage cannot call insertTestNotice', () async {
      PermissionService.instance.currentUserId = 'u_student_1';

      await expectLater(
        () => NoticeRepository(dbHelper: dbHelper).insertTestNotice(
          Notice(
            instituteId: instId,
            title: 'Unauthorized',
            body: 'Body',
            publishedBy: 'u_student_1',
            departmentId: 'dept_cit',
          ),
        ),
        throwsA(isA<PermissionDeniedException>()),
      );
    });
  });

  Future<void> pumpRealAsync(
    WidgetTester tester,
    Widget widget, {
    int delayMs = 300,
  }) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(widget);
      await Future<void>.delayed(Duration(milliseconds: delayMs));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  Future<void> settleRealAsync(
    WidgetTester tester, {
    int delayMs = 250,
  }) async {
    final steps = (delayMs / 50).ceil().clamp(2, 20);
    for (var i = 0; i < steps; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pump(const Duration(milliseconds: 200));
  }

  group('DashboardShell & DashboardContent entry points', () {
    testWidgets('DashboardShell shows Tests & Exams for teacher and keeps Student routed to StudentSelfViewContent', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final teacherUser = User(
        id: 'u_teacher_1',
        username: 'ali',
        displayName: 'Mr. Ali',
        email: 'ali@gilt.edu',
        role: UserRole.teacher,
      );

      await pumpRealAsync(
        tester,
        buildApp(user: teacherUser, child: const DashboardShell()),
        delayMs: 500,
      );
      expect(find.text('Tests & Exams'), findsOneWidget);

      final studentUser = User(
        id: 'u_student_1',
        username: 'student1',
        displayName: 'Student One',
        email: 's1@gilt.edu',
        role: UserRole.student,
      );
      await pumpRealAsync(
        tester,
        buildApp(user: studentUser, child: const DashboardShell()),
        delayMs: 600,
      );
      expect(find.byType(StudentSelfViewContent), findsOneWidget);
    });

    testWidgets('DashboardContent shows Schedule Test button for teacher with testManage and hides for student', (tester) async {
      final teacherUser = User(
        id: 'u_teacher_1',
        username: 'ali',
        displayName: 'Mr. Ali',
        email: 'ali@gilt.edu',
        role: UserRole.teacher,
      );

      await pumpRealAsync(
        tester,
        buildApp(
          user: teacherUser,
          child: const Scaffold(body: DashboardContent()),
        ),
      );

      expect(
        find.byKey(const ValueKey('dashboard_schedule_test_button')),
        findsOneWidget,
      );

      final studentUser = User(
        id: 'u_student_1',
        username: 'student1',
        displayName: 'Student One',
        email: 's1@gilt.edu',
        role: UserRole.student,
      );
      await pumpRealAsync(
        tester,
        buildApp(
          user: studentUser,
          child: const Scaffold(body: DashboardContent()),
        ),
      );

      expect(
        find.byKey(const ValueKey('dashboard_schedule_test_button')),
        findsNothing,
      );
    });
  });

  group('TestsManagementPage workflow, filters, inline topics & auto-notices', () {
    testWidgets('Splits Upcoming vs Past tests and filters by type', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final teacherUser = User(
        id: 'u_teacher_1',
        username: 'ali',
        displayName: 'Mr. Ali',
        email: 'ali@gilt.edu',
        role: UserRole.teacher,
      );
      PermissionService.instance.currentUserId = teacherUser.id;

      await tester.runAsync(() async {
        await onlineTestStore.createTest(
          instituteId: instId,
          classId: 'class_1',
          subjectId: 'sub_1',
          teacherId: 'teacher_1',
          testType: TestType.classTest,
          title: 'Upcoming VLAN Quiz',
          testDate: isoOffset(3),
          topicIds: ['top_1'],
        );
        await onlineTestStore.createTest(
          instituteId: instId,
          classId: 'class_1',
          subjectId: 'sub_1',
          teacherId: 'teacher_1',
          testType: TestType.exam,
          title: 'Past Midterm Exam',
          testDate: isoOffset(-5),
          topicIds: ['top_2'],
        );
      });

      await pumpRealAsync(
        tester,
        buildApp(
          user: teacherUser,
          child: const Scaffold(body: TestsManagementPage()),
        ),
      );

      expect(find.text('Upcoming (1)'), findsOneWidget);
      expect(find.text('Past / Completed (1)'), findsOneWidget);
      expect(find.text('Upcoming VLAN Quiz'), findsOneWidget);
      expect(find.text('Past Midterm Exam'), findsNothing);

      // Filter by Exam on Upcoming tab -> hides Class Test
      await tester.tap(find.widgetWithText(ChoiceChip, 'Exam'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Upcoming VLAN Quiz'), findsNothing);

      // Switch to Past / Completed tab -> shows Past Midterm Exam
      await tester.tap(find.text('Past / Completed (1)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Past Midterm Exam'), findsOneWidget);
    });

    testWidgets('Create test dialog scopes teacher subjects, supports inline topic creation, validates marks, and auto-publishes notice', (tester) async {
      tester.view.physicalSize = const Size(1280, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final teacherUser = User(
        id: 'u_teacher_1',
        username: 'ali',
        displayName: 'Mr. Ali',
        email: 'ali@gilt.edu',
        role: UserRole.teacher,
      );

      await pumpRealAsync(
        tester,
        buildApp(
          user: teacherUser,
          child: const Scaffold(body: TestsManagementPage()),
        ),
      );

      await tester.tap(find.byKey(const ValueKey('tests_page_schedule_button')));
      await settleRealAsync(tester);

      // Syllabus topics selector starts disabled with helper hint
      expect(
        find.text('Select a subject first to load its course outline'),
        findsOneWidget,
      );
      // Room/Lab must NOT exist
      expect(find.textContaining('Room'), findsNothing);
      expect(find.textContaining('Lab Name'), findsNothing);

      // Open Subject dropdown -> teacher_1 only sees Computer Networks (sub_1), NOT Database Systems (sub_2)
      await tester.tap(find.text('Subject *'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.textContaining('Computer Networks'), findsWidgets);
      expect(find.textContaining('Database Systems'), findsNothing);

      await tester.tap(find.textContaining('Computer Networks').last);
      await settleRealAsync(tester);

      // Now course outline loads with chapter & topics + Taught/Untested badges
      expect(find.textContaining('Chapter 2: VLANs & Switching'), findsOneWidget);
      expect(find.text('VLAN Tagging (802.1Q)'), findsOneWidget);
      expect(find.text('Taught'), findsOneWidget);
      expect(find.text('Select All in Chapter'), findsOneWidget);

      // Timetable quick-fill chip appears
      expect(find.textContaining('Mon • P2'), findsOneWidget);
      await tester.ensureVisible(find.textContaining('Mon • P2'));
      await tester.pump();
      await tester.tap(find.textContaining('Mon • P2'));
      await tester.pump();

      // Inline Ad-Hoc Topic Creation
      await tester.tap(
        find.byKey(const ValueKey('toggle_inline_topic_creator')),
      );
      await tester.pump();
      await tester.enterText(
        find.widgetWithText(TextField, 'New Topic Title'),
        'Trunking & DTP',
      );
      await tester.tap(
        find.byKey(const ValueKey('save_inline_topic_button')),
      );
      await settleRealAsync(tester);

      // Newly created topic is auto-selected (1 selected)
      expect(find.text('Trunking & DTP'), findsOneWidget);
      expect(find.textContaining('(1 selected)'), findsOneWidget);

      // Enter Title & Passing Marks > Total Marks validation check
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Test Title *'),
        'Unit 2 Class Test — VLANs & Subnetting',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Total Marks (optional)'),
        '20',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Passing Marks (optional)'),
        '25',
      );

      await tester.tap(find.byKey(const ValueKey('save_scheduled_test_button')));
      await tester.pump();
      expect(find.text('Must be <= Total Marks'), findsOneWidget);

      // Fix Passing Marks and publish
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Passing Marks (optional)'),
        '10',
      );
      await tester.enterText(
        find.widgetWithText(
          TextFormField,
          'Teacher Notes / Instructions (optional)',
        ),
        'Bring scientific calculator',
      );
      await tester.tap(find.byKey(const ValueKey('save_scheduled_test_button')));
      await settleRealAsync(tester, delayMs: 350);

      // Test is saved & displayed on Upcoming tab
      expect(
        find.text('Unit 2 Class Test — VLANs & Subnetting'),
        findsOneWidget,
      );

      // Auto-generated Notice is in NoticeStore for Student & Parent portals
      final studentNotices = noticeStore.noticesForUser(
        role: 'student',
        departmentId: 'dept_cit',
      );
      final parentNotices = noticeStore.noticesForUser(
        role: 'parent',
        departmentId: 'dept_cit',
      );
      expect(studentNotices, hasLength(1));
      expect(parentNotices, hasLength(1));
      expect(studentNotices.first.body, contains('Computer Networks'));
      expect(studentNotices.first.body, contains('CIT-2nd Year'));
      expect(studentNotices.first.body, contains('Class Test'));
      expect(studentNotices.first.body, contains('Trunking & DTP'));
    });

    testWidgets('Admin sees all subjects across teachers', (tester) async {
      tester.view.physicalSize = const Size(1280, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final adminUser = User(
        id: 'u_admin',
        username: 'admin',
        displayName: 'Admin User',
        email: 'admin@gilt.edu',
        role: UserRole.admin,
      );

      await pumpRealAsync(
        tester,
        buildApp(
          user: adminUser,
          child: const Scaffold(body: TestsManagementPage()),
        ),
      );

      await tester.tap(find.byKey(const ValueKey('tests_page_schedule_button')));
      await settleRealAsync(tester);

      await tester.tap(find.text('Subject *'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.textContaining('Computer Networks'), findsWidgets);
      expect(find.textContaining('Database Systems'), findsWidgets);
    });

    testWidgets('Offline repository blocks publish and shows connection message without closing dialog', (tester) async {
      tester.view.physicalSize = const Size(1280, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final teacherUser = User(
        id: 'u_teacher_1',
        username: 'ali',
        displayName: 'Mr. Ali',
        email: 'ali@gilt.edu',
        role: UserRole.teacher,
      );

      await pumpRealAsync(
        tester,
        buildApp(
          user: teacherUser,
          testStoreOverride: offlineTestStore,
          child: const Scaffold(body: TestsManagementPage()),
        ),
      );

      await tester.tap(find.byKey(const ValueKey('tests_page_schedule_button')));
      await settleRealAsync(tester);

      await tester.tap(find.text('Subject *'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.textContaining('Computer Networks').last);
      await settleRealAsync(tester);

      await tester.tap(find.text('Select All in Chapter'));
      await tester.pump();

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Test Title *'),
        'Offline Blocked Test',
      );
      await tester.tap(find.byKey(const ValueKey('save_scheduled_test_button')));
      await settleRealAsync(tester);

      expect(find.text(kTestOfflineWarningMessage), findsWidgets);
      expect(offlineTestStore.tests, isEmpty);
      expect(noticeStore.notices, isEmpty);
    });

    testWidgets('Cancel test preserves record with Cancelled badge and publishes cancellation notice', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final teacherUser = User(
        id: 'u_teacher_1',
        username: 'ali',
        displayName: 'Mr. Ali',
        email: 'ali@gilt.edu',
        role: UserRole.teacher,
      );
      PermissionService.instance.currentUserId = teacherUser.id;

      await tester.runAsync(() async {
        await onlineTestStore.createTest(
          instituteId: instId,
          classId: 'class_1',
          subjectId: 'sub_1',
          teacherId: 'teacher_1',
          testType: TestType.exam,
          title: 'Midterm Networking Exam',
          testDate: isoOffset(4),
          topicIds: ['top_1'],
        );
      });

      await pumpRealAsync(
        tester,
        buildApp(
          user: teacherUser,
          child: const Scaffold(body: TestsManagementPage()),
        ),
      );

      await tester.tap(find.widgetWithText(OutlinedButton, 'Cancel'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(find.widgetWithText(FilledButton, 'Cancel Test'));
      await settleRealAsync(tester, delayMs: 800);
      await tester.pump(const Duration(milliseconds: 300));

      // Record still exists with Cancelled badge
      expect(find.textContaining('Failed'), findsNothing);
      expect(find.textContaining('Permission denied'), findsNothing);
      expect(find.text('Midterm Networking Exam'), findsOneWidget);
      expect(find.text('Cancelled'), findsOneWidget);
      expect(onlineTestStore.tests.first.status, equals(TestStatus.cancelled));

      // Notice generated for student & parent
      expect(
        noticeStore.noticesForUser(role: 'student', departmentId: 'dept_cit'),
        hasLength(1),
      );
      expect(
        noticeStore.notices.first.title,
        contains('Cancelled Exam'),
      );
    });
  });
}
