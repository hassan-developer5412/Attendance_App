import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/database/migrations/fresh_database_creator.dart';
import 'package:attendance_app/core/models/attendance_record.dart';
import 'package:attendance_app/core/models/attendance_read_scope.dart';
import 'package:attendance_app/core/models/leave_request.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/models/scheduled_test.dart';
import 'package:attendance_app/core/models/timetable_slot.dart';
import 'package:attendance_app/core/models/user.dart';
import 'package:attendance_app/core/repositories/academic_session_repository.dart';
import 'package:attendance_app/core/repositories/class_repository.dart';
import 'package:attendance_app/core/repositories/department_repository.dart';
import 'package:attendance_app/core/repositories/faculty_repository.dart';
import 'package:attendance_app/core/repositories/scheduled_test_repository.dart';
import 'package:attendance_app/core/repositories/student_repository.dart';
import 'package:attendance_app/core/repositories/subject_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/theme/app_theme.dart';
import 'package:attendance_app/core/state/attendance_store.dart';
import 'package:attendance_app/core/state/auth_store.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/state/leave_store.dart';
import 'package:attendance_app/core/state/notice_store.dart';
import 'package:attendance_app/core/state/scheduled_test_store.dart';
import 'package:attendance_app/core/state/timetable_store.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/dashboard_content.dart';
import 'package:attendance_app/features/dashboard/presentation/widgets/live_overview_data.dart';

class _TestAuthStore extends AuthStore {
  _TestAuthStore({this._user, Set<String>? permissions})
    : _permissions = permissions ?? const {};
  final User? _user;
  final Set<String> _permissions;

  @override
  User? get currentUser => _user;

  @override
  bool get isLoggedIn => _user != null;

  @override
  UserRole? get currentUserRole => _user?.role;

  @override
  bool hasPermission(String permission, {String? departmentId}) =>
      _permissions.contains(permission);
}

class _TestAttendanceStore extends AttendanceStore {
  _TestAttendanceStore({this.todayRecords = const []});

  final List<AttendanceRecord> todayRecords;

  @override
  List<AttendanceRecord> get records => List.unmodifiable(todayRecords);

  @override
  Future<void> loadForDate(DateTime date) async {}

  @override
  Future<Map<String, dynamic>> todayOverview({
    AttendanceReadScope? scope,
  }) async => const {};

  @override
  Future<List<Map<String, int>>> weeklyStats({
    AttendanceReadScope? scope,
  }) async => const [];

  @override
  Future<Map<AttendanceStatus, int>> monthlyDistribution({
    AttendanceReadScope? scope,
  }) async => const {};

  @override
  Future<List<AttendanceRecord>> recentActivity({
    int limit = 5,
    AttendanceReadScope? scope,
  }) async => const [];

  @override
  Future<List<Map<String, dynamic>>> getAllStudentsAttendanceSummary({
    AttendanceReadScope? scope,
  }) async => const [];
}

class _TestLeaveStore extends LeaveStore {
  _TestLeaveStore(this._items);
  final List<LeaveRequest> _items;

  @override
  List<LeaveRequest> get requests => List.unmodifiable(_items);

  @override
  Future<void> updateStatus(
    String id,
    LeaveStatus newStatus, {
    String? remarks,
    String? departmentId,
  }) async {
    final item = _items.firstWhere((r) => r.id == id);
    item.status = newStatus;
    notifyListeners();
  }
}

class _TestTimetableStore extends TimetableStore {
  _TestTimetableStore(this._items);
  final List<TimetableSlot> _items;

  @override
  List<TimetableSlot> slotsForDay(int dayOfWeek, {String? academicSessionId}) =>
      _items.where((s) => s.dayOfWeek == dayOfWeek).toList();
}

class _TestScheduledTestStore extends ScheduledTestStore {
  _TestScheduledTestStore(this._items);
  final List<ScheduledTestWithTopics> _items;

  @override
  List<ScheduledTestWithTopics> get testsWithTopics =>
      List.unmodifiable(_items);

  @override
  Future<List<TestResultWithAssessments>> getResultsWithAssessmentsForTest(
    String scheduledTestId,
  ) async => const [];
}

void main() {
  late Database db;
  late DatabaseHelper dbHelper;
  late InstituteStore instituteStore;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    PermissionService.instance.reset();
    final adminRole = Role(
      id: 'role_admin',
      name: 'Admin',
      code: 'admin',
      isInstituteWide: true,
    );
    PermissionService.instance.loadRoles([adminRole]);
    PermissionService.instance.assignRoleToUser('test_admin', adminRole.id);
    PermissionService.instance.currentUserId = 'test_admin';

    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    await FreshDatabaseCreator.createAndSeed(db);
    dbHelper = DatabaseHelper.forTesting(db);

    instituteStore = InstituteStore(
      classRepository: ClassRepository(dbHelper: dbHelper),
      facultyRepository: FacultyRepository(dbHelper: dbHelper),
      studentRepository: StudentRepository(dbHelper: dbHelper),
      subjectRepository: SubjectRepository(dbHelper: dbHelper),
      departmentRepository: DepartmentRepository(dbHelper: dbHelper),
      academicSessionRepository: AcademicSessionRepository(dbHelper: dbHelper),
      databaseHelper: dbHelper,
    );
    await instituteStore.init();
  });

  tearDown(() async {
    PermissionService.instance.reset();
    await db.close();
  });

  Widget buildDashboard({
    required AttendanceStore attendanceStore,
    required LeaveStore leaveStore,
    required TimetableStore timetableStore,
    required ScheduledTestStore testStore,
    AuthStore? authStore,
    ThemeData? theme,
  }) {
    final resolvedAuth =
        authStore ??
        _TestAuthStore(
          user: User(
            id: 'test_admin',
            username: 'admin',
            displayName: 'Admin User',
            email: 'admin@gilt.edu',
            role: UserRole.admin,
          ),
          permissions: PermissionCodes.allCodes.toSet(),
        );

    return MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthStore>.value(value: resolvedAuth),
        ChangeNotifierProvider<InstituteStore>.value(value: instituteStore),
        ChangeNotifierProvider<AttendanceStore>.value(value: attendanceStore),
        ChangeNotifierProvider<LeaveStore>.value(value: leaveStore),
        ChangeNotifierProvider<TimetableStore>.value(value: timetableStore),
        ChangeNotifierProvider<ScheduledTestStore>.value(value: testStore),
        ChangeNotifierProvider<NoticeStore>(create: (_) => NoticeStore()),
      ],
      child: MaterialApp(
        theme: theme ?? AppTheme.light,
        home: const Scaffold(body: DashboardContent()),
      ),
    );
  }

  void expectDepartmentDropdownTheme(WidgetTester tester, ThemeData theme) {
    final menu = tester.widget<DropdownMenu<String?>>(
      find.descendant(
        of: find.byKey(const ValueKey('report-drawer-dept-filter')),
        matching: find.byType(DropdownMenu<String?>),
      ),
    );
    final inputTheme = menu.inputDecorationTheme!;
    final inputBorder = inputTheme.enabledBorder! as OutlineInputBorder;
    final menuShape = menu.menuStyle!.shape!.resolve({})!
        as RoundedRectangleBorder;

    expect(menu.hintText, 'All Departments');
    expect(inputTheme.fillColor, theme.colorScheme.surfaceContainerHigh);
    expect(inputBorder.borderRadius, BorderRadius.circular(12));
    expect(
      menu.menuStyle!.backgroundColor!.resolve({}),
      theme.colorScheme.surfaceContainerHigh,
    );
    expect(menuShape.borderRadius, BorderRadius.circular(12));
    expect(theme.popupMenuTheme.color, theme.colorScheme.surfaceContainerHigh);
  }

  group('Live Overview 10 Action Cards & Report Drawers', () {
    testWidgets('renders all 10 cards in empty state without NaN or errors', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        buildDashboard(
          attendanceStore: _TestAttendanceStore(),
          leaveStore: _TestLeaveStore(const []),
          timetableStore: _TestTimetableStore(const []),
          testStore: _TestScheduledTestStore(const []),
        ),
      );
      await tester.pumpAndSettle();

      for (final metric in LiveOverviewMetricType.values) {
        expect(
          find.byKey(ValueKey('kpi-card-${metric.name}')),
          findsOneWidget,
          reason: 'Card ${metric.title} should be visible',
        );
        expect(find.text(metric.title), findsOneWidget);
      }

      // Must never display NaN
      expect(find.textContaining('NaN'), findsNothing);
      // Old static cards must be gone
      expect(find.text('Total Students'), findsNothing);
      expect(find.text('Faculty Members'), findsNothing);
    });

    testWidgets(
      'Late Today drawer uses rounded dropdown surfaces in light and dark themes',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        Widget dashboardWithTheme(ThemeData theme) => buildDashboard(
          attendanceStore: _TestAttendanceStore(),
          leaveStore: _TestLeaveStore(const []),
          timetableStore: _TestTimetableStore(const []),
          testStore: _TestScheduledTestStore(const []),
          theme: theme,
        );

        void openLateToday(WidgetTester tester) {
          tester
              .widget<InkWell>(
                find.byKey(const ValueKey('kpi-card-lateToday')),
              )
              .onTap!
              .call();
        }

        await tester.pumpWidget(dashboardWithTheme(AppTheme.light));
        await tester.pumpAndSettle();
        openLateToday(tester);
        await tester.pumpAndSettle();
        expectDepartmentDropdownTheme(tester, AppTheme.light);
        tester
            .widget<IconButton>(
              find.byKey(const ValueKey('report-drawer-close')),
            )
            .onPressed!
            .call();
        await tester.pumpAndSettle();

        await tester.pumpWidget(dashboardWithTheme(AppTheme.dark));
        await tester.pumpAndSettle();
        openLateToday(tester);
        await tester.pumpAndSettle();
        expectDepartmentDropdownTheme(tester, AppTheme.dark);
      },
    );

    testWidgets(
      'clicking Late Today, Unmarked Slots, Pending Leave Requests, and Pending Test Results opens report drawers with search and department filter',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final now = DateTime.now();
        final deptCit = instituteStore.departments.first;
        final deptOther = instituteStore.departments.length > 1
            ? instituteStore.departments[1]
            : deptCit;
        final session = instituteStore.currentAcademicSession;

        final cls1 = (await tester.runAsync(
          () => instituteStore.addClass(
            name: 'CIT-1st',
            departmentId: deptCit.id,
            academicSessionId: session?.id,
          ),
        ))!;
        final cls2 = (await tester.runAsync(
          () => instituteStore.addClass(
            name: 'LT-1st',
            departmentId: deptOther.id,
            academicSessionId: session?.id,
          ),
        ))!;
        final sub1 = (await tester.runAsync(
          () => instituteStore.addSubject(
            name: 'Programming',
            code: 'CIT-101',
            teacherName: 'Prof. Ali',
            classId: cls1.id,
            departmentId: deptCit.id,
            academicSessionId: session?.id,
          ),
        ))!;

        final todayRecords = [
          AttendanceRecord(
            studentId: 'stu-1',
            studentName: 'Ayesha Khan',
            studentRollNumber: 'CIT-001',
            studentClassId: cls1.id,
            date: now,
            status: AttendanceStatus.late,
            checkInTime: DateTime(now.year, now.month, now.day, 9, 45),
          ),
          AttendanceRecord(
            studentId: 'stu-2',
            studentName: 'Bilal Ahmed',
            studentRollNumber: 'LT-002',
            studentClassId: cls2.id,
            date: now,
            status: AttendanceStatus.late,
            checkInTime: DateTime(now.year, now.month, now.day, 10, 0),
          ),
        ];

        final todaySlots = [
          TimetableSlot(
            instituteId: AppConstants.defaultInstituteId,
            academicSessionId: session?.id,
            classId: cls1.id,
            subjectId: sub1.id,
            teacherId: 't-1',
            roomName: 'Lab 2',
            dayOfWeek: now.weekday,
            periodSlot: 1,
            startTime: '08:00',
            endTime: '09:00',
          ),
        ];

        final leaveItems = [
          LeaveRequest(
            id: 'leave-1',
            requesterName: 'Hamza Tariq',
            leaveType: 'Sick',
            startDate: now,
            endDate: now,
            reason: 'Fever',
            status: LeaveStatus.pending,
          ),
        ];

        final testItems = [
          ScheduledTestWithTopics(
            test: ScheduledTest(
              id: 'test-1',
              instituteId: AppConstants.defaultInstituteId,
              academicSessionId: session?.id,
              classId: cls1.id,
              subjectId: sub1.id,
              teacherId: 't-1',
              testType: TestType.classTest,
              title: 'Midterm Quiz 1',
              testDate:
                  '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}',
            ),
            topicIds: const [],
            topicTitles: const [],
          ),
        ];

        await tester.pumpWidget(
          buildDashboard(
            attendanceStore: _TestAttendanceStore(todayRecords: todayRecords),
            leaveStore: _TestLeaveStore(leaveItems),
            timetableStore: _TestTimetableStore(todaySlots),
            testStore: _TestScheduledTestStore(testItems),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Late Today drawer + search filter
        await tester.tap(find.byKey(const ValueKey('kpi-card-lateToday')));
        await tester.pumpAndSettle();
        expect(find.text('Ayesha Khan'), findsOneWidget);
        expect(find.text('Bilal Ahmed'), findsOneWidget);

        await tester.enterText(
          find.byKey(const ValueKey('report-drawer-search')),
          'Ayesha',
        );
        await tester.pumpAndSettle();
        expect(find.text('Ayesha Khan'), findsOneWidget);
        expect(find.text('Bilal Ahmed'), findsNothing);

        // Clear search and test department filter dropdown
        await tester.enterText(
          find.byKey(const ValueKey('report-drawer-search')),
          '',
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('report-drawer-dept-filter')),
        );
        await tester.pumpAndSettle();
        expect(find.text('All Departments'), findsWidgets);
        await tester.tap(find.text('${deptCit.code} — ${deptCit.name}').last);
        await tester.pumpAndSettle();
        expect(find.text('Ayesha Khan'), findsOneWidget);
        if (deptOther.id != deptCit.id) {
          expect(find.text('Bilal Ahmed'), findsNothing);
        }

        await tester.tap(find.byKey(const ValueKey('report-drawer-close')));
        await tester.pumpAndSettle();

        // 2. Unmarked Slots drawer
        await tester.tap(find.byKey(const ValueKey('kpi-card-unmarkedSlots')));
        await tester.pumpAndSettle();
        expect(find.text('Programming (CIT-101)'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('report-drawer-close')));
        await tester.pumpAndSettle();

        // 3. Pending Leave Requests drawer
        await tester.tap(
          find.byKey(const ValueKey('kpi-card-pendingLeaveRequests')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Hamza Tariq'), findsOneWidget);
        expect(find.text('Approve'), findsOneWidget);
        expect(find.text('Reject'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('report-drawer-close')));
        await tester.pumpAndSettle();

        // 4. Pending Test Results drawer
        await tester.tap(
          find.byKey(const ValueKey('kpi-card-pendingTestResults')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Midterm Quiz 1'), findsOneWidget);
        expect(find.text('Enter Results'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('report-drawer-close')));
        await tester.pumpAndSettle();
      },
    );
  });
}
