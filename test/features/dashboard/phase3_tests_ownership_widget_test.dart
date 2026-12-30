// ignore_for_file: depend_on_referenced_packages
import 'package:connectivity_plus/connectivity_plus.dart';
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
import 'package:attendance_app/core/models/attendance_read_scope.dart';
import 'package:attendance_app/core/models/role.dart';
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
import 'package:attendance_app/core/services/connectivity_service.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/services/sync_service.dart';
import 'package:attendance_app/core/state/attendance_store.dart';
import 'package:attendance_app/core/state/auth_store.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/state/leave_store.dart';
import 'package:attendance_app/core/state/notice_store.dart';
import 'package:attendance_app/core/state/rbac_store.dart';
import 'package:attendance_app/core/state/scheduled_test_store.dart';
import 'package:attendance_app/core/state/syllabus_store.dart';
import 'package:attendance_app/core/state/timetable_store.dart';
import 'package:attendance_app/features/dashboard/presentation/dashboard_shell.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/dashboard_content.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/subject_outline_page.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/test_results_entry_page.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/tests_management_page.dart';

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
  ) async => [];

  @override
  Future<Map<String, int>> getTodayOverview({
    AttendanceReadScope? requestedScope,
  }) async => const {
    'totalStudents': 1,
    'present': 0,
    'absent': 0,
    'late': 0,
    'onLeave': 0,
    'unmarked': 1,
  };
}

void main() {
  late Database db;
  late DatabaseHelper dbHelper;
  late InstituteStore instituteStore;
  late TimetableStore timetableStore;
  late SyllabusStore syllabusStore;
  late ScheduledTestStore testStore;
  late NoticeStore noticeStore;
  late AttendanceStore attendanceStore;
  late LeaveStore leaveStore;

  const instId = AppConstants.defaultInstituteId;
  const deptA = 'dept_a';
  const deptB = 'dept_b';
  const classA = 'class_a';
  const classB = 'class_b';
  const subSharedA = 'sub_shared_a';
  const subB = 'sub_b';
  const teacherA = 'teacher_a';
  const teacherB = 'teacher_b';
  const userTeacherA = 'u_teacher_a';
  const userTeacherB = 'u_teacher_b';
  const userUnlinked = 'u_unlinked';
  const userHodA = 'u_hod_a';
  const userHodNone = 'u_hod_none';
  const userAdminNoPerm = 'u_admin_noperm';
  const userStudent = 'u_student';

  final now = DateTime.now().toUtc().toIso8601String();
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

    for (final d in [
      (deptA, 'CS', 'Computer Science'),
      (deptB, 'EE', 'Electrical'),
    ]) {
      await db.insert('departments', {
        'id': d.$1,
        'code': d.$2,
        'name': d.$3,
        'is_active': 1,
        'created_at': now,
        'updated_at': now,
        'sync_status': 'SYNCED',
        'is_deleted': 0,
        'institute_id': instId,
        'is_synced': 1,
      });
    }
    await db.insert('academic_sessions', {
      'id': 'sess_1',
      'name': '2026-2029',
      'start_date': '2026-09-01T00:00:00.000Z',
      'end_date': '2029-06-30T00:00:00.000Z',
      'is_current': 1,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': instId,
      'is_synced': 1,
    });
    for (final c in [(classA, 'CS-1', deptA), (classB, 'EE-1', deptB)]) {
      await db.insert('classes', {
        'id': c.$1,
        'name': c.$2,
        'section': 'A',
        'room': '101',
        'department_id': c.$3,
        'academic_session_id': 'sess_1',
        'class_name': c.$2,
        'current_year': '1st Year',
        'created_at': now,
        'updated_at': now,
        'sync_status': 'SYNCED',
        'is_deleted': 0,
        'institute_id': instId,
        'is_synced': 1,
      });
    }
    await db.insert('students', {
      'id': 'stu_1',
      'name': 'Student One',
      'roll_number': 'CS-01',
      'class_id': classA,
      'department_id': deptA,
      'academic_session_id': 'sess_1',
      'is_active': 1,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': instId,
      'is_synced': 1,
    });
    for (final u in [
      (userTeacherA, 'ta', 'teacher'),
      (userTeacherB, 'tb', 'teacher'),
      (userUnlinked, 'tu', 'teacher'),
      (userHodA, 'hoda', 'hod'),
      (userHodNone, 'hodnone', 'hod'),
      (userAdminNoPerm, 'adminnp', 'admin'),
      (userStudent, 'stu', 'student'),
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
        'is_synced': 1,
      });
    }
    for (final t in [
      (teacherA, userTeacherA, 'Teacher A', deptA),
      (teacherB, userTeacherB, 'Teacher B', deptA),
    ]) {
      await db.insert('teachers', {
        'id': t.$1,
        'user_id': t.$2,
        'name': t.$3,
        'subject': 'CS',
        'department_id': t.$4,
        'is_active': 1,
        'created_at': now,
        'updated_at': now,
        'sync_status': 'SYNCED',
        'is_deleted': 0,
        'institute_id': instId,
        'is_synced': 1,
      });
    }
    await db.insert('subjects', {
      'id': subSharedA,
      'name': 'Algorithms',
      'code': 'CS-101',
      'teacher_name': 'Teacher A',
      'teacher_id': teacherA,
      'class_id': classA,
      'department_id': deptA,
      'academic_session_id': 'sess_1',
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': instId,
      'is_synced': 1,
    });
    await db.insert('subjects', {
      'id': subB,
      'name': 'Circuits',
      'code': 'EE-101',
      'teacher_name': 'Other',
      'class_id': classB,
      'department_id': deptB,
      'academic_session_id': 'sess_1',
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': instId,
      'is_synced': 1,
    });
    // Shared subject: teacherB also teaches subSharedA via timetable_slots
    await db.insert('timetable_slots', {
      'id': 'slot_shared',
      'institute_id': instId,
      'academic_session_id': 'sess_1',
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
      'is_synced': 1,
    });

    await db.insert('subject_chapters', {
      'id': 'ch_1',
      'institute_id': instId,
      'subject_id': subSharedA,
      'title': 'Graphs',
      'chapter_number': 1,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'is_synced': 1,
    });
    await db.insert('subject_topics', {
      'id': 'top_1',
      'institute_id': instId,
      'subject_id': subSharedA,
      'chapter_id': 'ch_1',
      'title': 'BFS',
      'topic_order': 1,
      'is_covered': 0,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'is_synced': 1,
    });

    await db.insert('scheduled_tests', {
      'id': 'test_a',
      'institute_id': instId,
      'class_id': classA,
      'subject_id': subSharedA,
      'teacher_id': teacherA,
      'test_type': 'class_test',
      'title': 'Dept A Quiz By Teacher A',
      'test_date': isoOffset(2),
      'status': 'scheduled',
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'is_synced': 1,
    });
    await db.insert('scheduled_tests', {
      'id': 'test_b_shared',
      'institute_id': instId,
      'class_id': classA,
      'subject_id': subSharedA,
      'teacher_id': teacherB,
      'test_type': 'class_test',
      'title': 'Dept A Quiz By Teacher B',
      'test_date': isoOffset(3),
      'status': 'scheduled',
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'is_synced': 1,
    });
    await db.insert('scheduled_tests', {
      'id': 'test_dept_b',
      'institute_id': instId,
      'class_id': classB,
      'subject_id': subB,
      'teacher_id': teacherB,
      'test_type': 'exam',
      'title': 'Dept B Circuits Exam',
      'test_date': isoOffset(4),
      'status': 'scheduled',
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'is_synced': 1,
    });

    PermissionService.instance.reset();
    PermissionService.instance.loadRoles([
      Role(
        id: 'r_admin_noperm',
        name: 'AdminNoPerm',
        code: 'admin',
        isInstituteWide: true,
      ),
      Role(id: 'r_hod', name: 'HOD', code: 'hod', isInstituteWide: false),
      Role(
        id: 'r_teacher',
        name: 'Teacher',
        code: 'teacher',
        isInstituteWide: false,
      ),
      Role(
        id: 'r_student',
        name: 'Student',
        code: 'student',
        isInstituteWide: false,
      ),
    ]);
    PermissionService.instance.loadRolePermissions({
      'r_admin_noperm': [
        PermissionCodes.dashboardView,
        PermissionCodes.syllabusView,
      ],
      'r_hod': [
        PermissionCodes.dashboardView,
        PermissionCodes.testView,
        PermissionCodes.testManage,
        PermissionCodes.syllabusView,
        PermissionCodes.syllabusManage,
      ],
      'r_teacher': [
        PermissionCodes.dashboardView,
        PermissionCodes.testView,
        PermissionCodes.testManage,
        PermissionCodes.syllabusView,
        PermissionCodes.syllabusManage,
      ],
      'r_student': [
        PermissionCodes.dashboardView,
        PermissionCodes.testView,
        PermissionCodes.syllabusView,
      ],
    });
    PermissionService.instance.assignRoleToUser(userTeacherA, 'r_teacher');
    PermissionService.instance.setUserDepartments(userTeacherA, {deptA});
    PermissionService.instance.assignRoleToUser(userTeacherB, 'r_teacher');
    PermissionService.instance.setUserDepartments(userTeacherB, {deptA});
    PermissionService.instance.assignRoleToUser(userUnlinked, 'r_teacher');
    PermissionService.instance.assignRoleToUser(userHodA, 'r_hod');
    PermissionService.instance.setUserDepartments(userHodA, {deptA});
    PermissionService.instance.assignRoleToUser(userHodNone, 'r_hod');
    PermissionService.instance.assignRoleToUser(
      userAdminNoPerm,
      'r_admin_noperm',
    );
    PermissionService.instance.assignRoleToUser(userStudent, 'r_student');
    PermissionService.instance.currentUserId = userTeacherA;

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
    testStore = ScheduledTestStore(
      repository: ScheduledTestRepository(
        dbHelper: dbHelper,
        ensureOnline: () async {},
      ),
    );
    noticeStore = NoticeStore(repository: NoticeRepository(dbHelper: dbHelper));
    attendanceStore = AttendanceStore(repository: _FakeAttendanceRepository());
    leaveStore = LeaveStore(repository: LeaveRepository(dbHelper: dbHelper));

    await instituteStore.init();
    await timetableStore.init();
    await syllabusStore.init();
    await testStore.init();
    await noticeStore.init();
  });

  tearDown(() async {
    DatabaseHelper.setTestDatabase(null);
    PermissionService.instance.reset();
    await db.close();
  });

  Widget buildApp({required User user, required Widget child}) {
    PermissionService.instance.currentUserId = user.id;
    final rbacStore = RBACStore();
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthStore>.value(value: _FakeAuthStore(user)),
        ChangeNotifierProvider<RBACStore>.value(value: rbacStore),
        ChangeNotifierProvider<InstituteStore>.value(value: instituteStore),
        ChangeNotifierProvider<TimetableStore>.value(value: timetableStore),
        ChangeNotifierProvider<SyllabusStore>.value(value: syllabusStore),
        ChangeNotifierProvider<ScheduledTestStore>.value(value: testStore),
        ChangeNotifierProvider<NoticeStore>.value(value: noticeStore),
        ChangeNotifierProvider<AttendanceStore>.value(value: attendanceStore),
        ChangeNotifierProvider<LeaveStore>.value(value: leaveStore),
      ],
      child: MaterialApp(home: Scaffold(body: child)),
    );
  }

  Future<void> pumpRealAsync(WidgetTester tester, Widget widget) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(widget);
      await Future<void>.delayed(const Duration(milliseconds: 250));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  group('Phase 3 UI guards', () {
    testWidgets(
      'HOD with 0 assigned classes sees 0 tests (no cross-department leak)',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final hodNoneUser = User(
          id: userHodNone,
          username: 'hodnone',
          email: 'hodnone@gilt.edu',
          role: UserRole.hod,
          displayName: 'HOD None',
        );

        await pumpRealAsync(
          tester,
          buildApp(user: hodNoneUser, child: const TestsManagementPage()),
        );

        expect(find.text('Upcoming (0)'), findsOneWidget);
        expect(find.text('Dept A Quiz By Teacher A'), findsNothing);
        expect(find.text('Dept B Circuits Exam'), findsNothing);
      },
    );

    testWidgets(
      'Teacher A only gets manage actions on own test, not Teacher B test on shared subject',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final teacherAUser = User(
          id: userTeacherA,
          username: 'teachera',
          email: 'ta@gilt.edu',
          role: UserRole.teacher,
          displayName: 'Teacher A',
        );

        await pumpRealAsync(
          tester,
          buildApp(user: teacherAUser, child: const TestsManagementPage()),
        );

        expect(find.text('Dept A Quiz By Teacher A'), findsOneWidget);
        expect(find.text('Dept A Quiz By Teacher B'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('publish_results_btn_test_a')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('publish_results_btn_test_b_shared')),
          findsNothing,
        );
        expect(find.widgetWithText(OutlinedButton, 'Cancel'), findsOneWidget);
        expect(
          find.widgetWithText(OutlinedButton, 'Reschedule / Edit'),
          findsOneWidget,
        );
        expect(find.widgetWithText(OutlinedButton, 'Postpone'), findsOneWidget);
      },
    );

    test('resolveTeacherId fails closed without falling back to activeTeachers.first.id', () {
      final subjectWithoutTeacher = instituteStore.subjectById(subB)!;
      final subjectWithTeacher = instituteStore.subjectById(subSharedA)!;

      // Unlinked non-manager teacher -> null even when subject has a teacher & active teachers exist
      expect(
        TestsManagementPage.resolveTeacherId(
          currentTeacher: null,
          canAssignOtherTeacher: false,
          subject: subjectWithTeacher,
          classId: classA,
          instituteStore: instituteStore,
          timetableStore: timetableStore,
        ),
        isNull,
      );

      // Even for managers, if subject & timetable have no teacher -> null (never activeTeachers.first.id)
      expect(
        TestsManagementPage.resolveTeacherId(
          currentTeacher: null,
          canAssignOtherTeacher: true,
          subject: subjectWithoutTeacher,
          classId: classB,
          instituteStore: instituteStore,
          timetableStore: timetableStore,
        ),
        isNull,
      );
    });

    testWidgets(
      'TestResultsEntryPage blocks unauthorized callers even when pushed directly',
      (tester) async {
        final testItem = testStore.testById('test_a')!;

        for (final user in [
          User(
            id: userTeacherB,
            username: 'tb',
            email: 'tb@gilt.edu',
            role: UserRole.teacher,
            displayName: 'Teacher B',
          ),
          User(
            id: userUnlinked,
            username: 'unlinked',
            email: 'u@gilt.edu',
            role: UserRole.teacher,
            displayName: 'Unlinked',
          ),
          User(
            id: userStudent,
            username: 'stu',
            email: 's@gilt.edu',
            role: UserRole.student,
            displayName: 'Student',
          ),
        ]) {
          await pumpRealAsync(
            tester,
            buildApp(
              user: user,
              child: TestResultsEntryPage(test: testItem),
            ),
          );
          expect(find.text('Access Denied'), findsOneWidget);
          expect(
            find.byKey(const ValueKey('publish_results_button')),
            findsNothing,
          );
        }
      },
    );

    testWidgets(
      'SubjectOutlinePage enforces PermissionService instead of bare role code',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final subject = instituteStore.subjectById(subSharedA)!;
        final adminNoPermUser = User(
          id: userAdminNoPerm,
          username: 'adminnoperm',
          email: 'anp@gilt.edu',
          role: UserRole.admin,
          displayName: 'Admin Without Grant',
        );

        await pumpRealAsync(
          tester,
          buildApp(
            user: adminNoPermUser,
            child: SubjectOutlinePage(subject: subject),
          ),
        );

        // Even with role code 'admin', missing syllabus.manage keeps outline read-only.
        expect(find.text('Add chapter'), findsNothing);
        expect(find.text('Add topic'), findsNothing);
      },
    );

    testWidgets(
      'DashboardShell wires onNavigateToTests into DashboardContent',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final teacherAUser = User(
          id: userTeacherA,
          username: 'ta',
          email: 'ta@gilt.edu',
          role: UserRole.teacher,
          displayName: 'Teacher A',
        );

        await pumpRealAsync(
          tester,
          buildApp(user: teacherAUser, child: const DashboardShell()),
        );

        final dashboardContent = tester.widget<DashboardContent>(
          find.byType(DashboardContent),
        );
        expect(dashboardContent.onNavigateToTests, isNotNull);

        // Calling onNavigateToTests routes through TestsManagementPage, NOT directly skipping it.
        final testItem = testStore.testById('test_a')!;
        await tester.runAsync(() async {
          dashboardContent.onNavigateToTests!(testItem);
          await tester.pump();
          await Future<void>.delayed(const Duration(milliseconds: 300));
        });
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(TestsManagementPage), findsOneWidget);
      },
    );
  });
}
