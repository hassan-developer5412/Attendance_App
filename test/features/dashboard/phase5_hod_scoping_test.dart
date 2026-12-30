import 'package:material_ui/material_ui.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/database/migrations/fresh_database_creator.dart';
import 'package:attendance_app/core/models/attendance_read_scope.dart';
import 'package:attendance_app/core/models/attendance_record.dart';
import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/models/leave_request.dart';
import 'package:attendance_app/core/models/permission.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/models/scheduled_test.dart';
import 'package:attendance_app/core/models/timetable_slot.dart';
import 'package:attendance_app/core/models/user.dart';
import 'package:attendance_app/core/repositories/academic_session_repository.dart';
import 'package:attendance_app/core/repositories/attendance_repository.dart';
import 'package:attendance_app/core/repositories/class_repository.dart';
import 'package:attendance_app/core/repositories/department_repository.dart';
import 'package:attendance_app/core/repositories/faculty_repository.dart';
import 'package:attendance_app/core/repositories/student_repository.dart';
import 'package:attendance_app/core/repositories/subject_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/services/connectivity_service.dart';
import 'package:attendance_app/core/services/sync_service.dart';
import 'package:attendance_app/core/state/attendance_store.dart';
import 'package:attendance_app/core/state/auth_store.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/state/rbac_store.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/reports_content.dart';
import 'package:attendance_app/features/dashboard/presentation/widgets/live_overview_data.dart';
import 'package:attendance_app/features/dashboard/presentation/widgets/notice_form_dialog.dart';

class _TestAuthStore extends AuthStore {
  _TestAuthStore(this._user, this._permissions);

  final User _user;
  final Set<String> _permissions;

  @override
  User? get currentUser => _user;

  @override
  bool hasPermission(
    String permission, {
    String? userId,
    String? departmentId,
    String? classId,
    String? ownerUserId,
  }) => _permissions.contains(permission);
}

class _NoticeInstituteStore extends InstituteStore {
  _NoticeInstituteStore(this._departments);

  final List<Department> _departments;

  @override
  List<Department> get activeDepartments => _departments;
}

class _TestRBACStore extends RBACStore {
  _TestRBACStore(this._departmentId, this._permissions);

  final String _departmentId;
  final Set<String> _permissions;
  final Role _role = Role(
    id: 'test-hod-role',
    name: 'HOD',
    code: 'hod',
    isInstituteWide: false,
  );

  @override
  bool get isAuthenticated => true;

  @override
  List<Role> get currentUserRoles => [_role];

  @override
  List<String> get currentUserDepartmentIds => [_departmentId];

  @override
  bool hasPermission(
    String permission, {
    String? userId,
    String? departmentId,
    String? classId,
    String? ownerUserId,
  }) => _permissions.contains(permission);
}

class _ReportsAttendanceStore extends AttendanceStore {
  AttendanceReadScope? trendScope;
  AttendanceReadScope? comparisonScope;
  AttendanceReadScope? attendersScope;
  AttendanceReadScope? pdfScope;
  String? classReportClassId;
  String? allowedDepartmentId;
  String? outsideDepartmentId;

  @override
  Future<List<Map<String, dynamic>>> monthlyTrend({
    int months = 6,
    AttendanceReadScope? scope,
  }) async {
    trendScope = scope;
    return const [
      {'month': 'Dec', 'cnt': 6, 'total': 6, 'attended': 5, 'rate': 83.3},
    ];
  }

  @override
  Future<List<Map<String, dynamic>>> classComparison({
    AttendanceReadScope? scope,
  }) async {
    comparisonScope = scope;
    return [
      {
        'classId': classReportClassId,
        'className': 'Scope Class',
        'departmentId': allowedDepartmentId,
        'total': 3,
        'attended': 2,
        'rate': 66.7,
      },
      {
        'classId': 'outside-class',
        'className': 'Outside Class',
        'departmentId': outsideDepartmentId,
        'total': 3,
        'attended': 1,
        'rate': 33.3,
      },
    ];
  }

  @override
  Future<List<Map<String, dynamic>>> topAttenders({
    int limit = 5,
    AttendanceReadScope? scope,
  }) async {
    attendersScope = scope;
    return [
      {
        'id': 'allowed-student',
        'name': 'Allowed Attender',
        'classId': classReportClassId,
        'className': 'Scope Class',
        'departmentId': allowedDepartmentId,
        'totalSessions': 4,
        'attendedSessions': 4,
        'presentCount': 3,
        'rate': 100.0,
        'onTimeRate': 75.0,
      },
      {
        'id': 'outside-student',
        'name': 'Outside Attender',
        'classId': 'outside-class',
        'className': 'Outside Class',
        'departmentId': outsideDepartmentId,
        'totalSessions': 4,
        'attendedSessions': 3,
        'presentCount': 2,
        'rate': 75.0,
        'onTimeRate': 50.0,
      },
    ];
  }

  @override
  Future<List<Map<String, dynamic>>> getSubjectAttendanceSummary({
    String? academicSessionId,
    String? classId,
  }) async {
    if (classId != classReportClassId) return const [];
    return const [
      {
        'subjectId': 'subject-sql',
        'subjectName': 'Phase 5 SQL Subject',
        'subjectCode': 'P5-101',
        'subjectYear': '1st Year',
        'totalSessions': 3,
        'totalRecords': 3,
        'attended': 2,
        'absent': 1,
        'attendanceRate': 66.7,
      },
    ];
  }

  @override
  Future<List<Map<String, dynamic>>> getSubjectSessionHistory(
    String subjectId,
  ) async => const [];

  @override
  Future<List<Map<String, dynamic>>> getStudentAttendanceBySubject(
    String studentId,
  ) async => const [];

  @override
  Future<List<Map<String, dynamic>>> getAllStudentsAttendanceSummary({
    AttendanceReadScope? scope,
  }) async {
    pdfScope = scope;
    return [
      {
        'studentId': 'allowed-student',
        'name': 'Allowed Attender',
        'roll_number': 'A-1',
        'class_id': 'allowed-class',
        'department_id': allowedDepartmentId,
        'current_year': '1st Year',
        'className': 'Scope Class',
        'departmentCode': 'ALW',
        'totalSessions': 4,
        'attendedSessions': 4,
        'attendanceRate': 100.0,
      },
      {
        'studentId': 'outside-student',
        'name': 'Outside Attender',
        'roll_number': 'B-1',
        'class_id': 'outside-class',
        'department_id': outsideDepartmentId,
        'current_year': '1st Year',
        'className': 'Outside Class',
        'departmentCode': 'OUT',
        'totalSessions': 4,
        'attendedSessions': 3,
        'attendanceRate': 75.0,
      },
    ];
  }
}

void main() {
  late Database db;
  late InstituteStore instituteStore;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    PermissionService.instance.reset();
    SyncService.instance.setConnectivityServiceForTesting(
      ConnectivityService.forTesting(
        initialOnline: true,
        checkConnectivity: () async => [ConnectivityResult.wifi],
        onConnectivityChanged: const Stream<List<ConnectivityResult>>.empty(),
        reachabilityProbe: () async => true,
      ),
    );
    final adminRole = Role(
      id: 'phase5-admin-role',
      name: 'Administrator',
      code: 'admin',
      isInstituteWide: true,
    );
    PermissionService.instance.loadRoles([adminRole]);
    PermissionService.instance.grantPermissionToRole(
      adminRole.id,
      PermissionCodes.classManage,
    );
    PermissionService.instance.grantPermissionToRole(
      adminRole.id,
      PermissionCodes.studentCreate,
    );
    PermissionService.instance.assignRoleToUser('phase5-admin', adminRole.id);
    PermissionService.instance.currentUserId = 'phase5-admin';

    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    await FreshDatabaseCreator.createAndSeed(db);
    final dbHelper = DatabaseHelper.forTesting(db);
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
    SyncService.instance.resetStatusForTesting();
    await db.close();
  });

  void signInHod(String userId, String departmentId, Set<String> permissions) {
    final role = Role(
      id: 'phase5-hod-role',
      name: 'HOD',
      code: 'hod',
      isInstituteWide: false,
    );
    PermissionService.instance.reset();
    PermissionService.instance.loadRoles([role]);
    PermissionService.instance.loadPermissions(
      permissions.map(
        (code) => Permission(
          id: 'phase5-$code',
          module: 'phase5',
          code: code,
          description: code,
        ),
      ),
    );
    for (final permission in permissions) {
      PermissionService.instance.grantPermissionToRole(role.id, permission);
    }
    PermissionService.instance.assignRoleToUser(userId, role.id);
    PermissionService.instance.setUserDepartments(userId, [departmentId]);
    PermissionService.instance.currentUserId = userId;
  }

  User hodUser(String userId) => User(
    id: userId,
    username: userId,
    displayName: 'Department Head',
    email: '$userId@example.test',
    role: UserRole.hod,
  );

  group('Live Overview dashboard scoping', () {
    test('HOD sees only assigned-department values across all 10 KPIs', () {
      final now = DateTime(2026, 12, 30, 9, 30);
      const departmentA = 'department-a';
      const departmentB = 'department-b';
      const classA = 'class-a';
      const classB = 'class-b';
      const subjectA = 'subject-a';
      const subjectB = 'subject-b';
      const teacherAId = 'teacher-a';
      const teacherBId = 'teacher-b';

      final classes = [
        SchoolClass(
          id: classA,
          name: 'Allowed Class',
          section: 'A',
          room: '101',
          departmentId: departmentA,
        ),
        SchoolClass(
          id: classB,
          name: 'Outside Class',
          section: 'B',
          room: '202',
          departmentId: departmentB,
        ),
      ];
      final subjects = [
        Subject(
          id: subjectA,
          name: 'Allowed Subject',
          code: 'A-101',
          teacherName: 'Teacher A',
          classId: classA,
          departmentId: departmentA,
          teacherId: teacherAId,
        ),
        Subject(
          id: subjectB,
          name: 'Outside Subject',
          code: 'B-101',
          teacherName: 'Teacher B',
          classId: classB,
          departmentId: departmentB,
          teacherId: teacherBId,
        ),
      ];
      final teachers = [
        Teacher(
          id: teacherAId,
          name: 'Teacher A',
          subject: 'Allowed Subject',
          departmentId: departmentA,
        ),
        Teacher(
          id: teacherBId,
          name: 'Teacher B',
          subject: 'Outside Subject',
          departmentId: departmentB,
        ),
      ];
      final students = [
        Student(
          id: 'a-present',
          name: 'Allowed Present',
          rollNumber: 'A-1',
          classId: classA,
          departmentId: departmentA,
        ),
        Student(
          id: 'a-absent',
          name: 'Allowed Absent',
          rollNumber: 'A-2',
          classId: classA,
          departmentId: departmentA,
        ),
        Student(
          id: 'a-late',
          name: 'Allowed Late',
          rollNumber: 'A-3',
          classId: classA,
          departmentId: departmentA,
        ),
        Student(
          id: 'a-leave',
          name: 'Allowed Leave',
          rollNumber: 'A-4',
          classId: classA,
          departmentId: departmentA,
        ),
        Student(
          id: 'b-present',
          name: 'Outside Present',
          rollNumber: 'B-1',
          classId: classB,
          departmentId: departmentB,
        ),
        Student(
          id: 'b-absent',
          name: 'Outside Absent',
          rollNumber: 'B-2',
          classId: classB,
          departmentId: departmentB,
        ),
        Student(
          id: 'b-late',
          name: 'Outside Late',
          rollNumber: 'B-3',
          classId: classB,
          departmentId: departmentB,
        ),
        Student(
          id: 'b-leave',
          name: 'Outside Leave',
          rollNumber: 'B-4',
          classId: classB,
          departmentId: departmentB,
        ),
      ];
      final records = [
        for (final item in [
          ('a-present', classA, AttendanceStatus.present),
          ('a-absent', classA, AttendanceStatus.absent),
          ('a-late', classA, AttendanceStatus.late),
          ('b-present', classB, AttendanceStatus.present),
          ('b-absent', classB, AttendanceStatus.absent),
          ('b-late', classB, AttendanceStatus.late),
        ])
          AttendanceRecord(
            studentId: item.$1,
            studentClassId: item.$2,
            studentName: item.$1,
            date: now,
            status: item.$3,
          ),
      ];
      final todayLeaves = [
        LeaveRequest(
          id: 'approved-a',
          requesterName: 'Allowed Leave',
          leaveType: 'Sick',
          startDate: now,
          endDate: now,
          reason: '',
          status: LeaveStatus.approved,
          studentId: 'a-leave',
        ),
        LeaveRequest(
          id: 'approved-b',
          requesterName: 'Outside Leave',
          leaveType: 'Sick',
          startDate: now,
          endDate: now,
          reason: '',
          status: LeaveStatus.approved,
          studentId: 'b-leave',
        ),
        LeaveRequest(
          id: 'faculty-a',
          requesterName: 'Teacher A',
          leaveType: 'Sick',
          startDate: now,
          endDate: now,
          reason: '',
          status: LeaveStatus.approved,
        ),
        LeaveRequest(
          id: 'pending-a',
          requesterName: 'Allowed Present',
          leaveType: 'Personal',
          startDate: now,
          endDate: now,
          reason: '',
          studentId: 'a-present',
        ),
        LeaveRequest(
          id: 'pending-b',
          requesterName: 'Outside Present',
          leaveType: 'Personal',
          startDate: now,
          endDate: now,
          reason: '',
          studentId: 'b-present',
        ),
      ];
      final slots = [
        for (final item in [
          (classA, subjectA, teacherAId),
          (classB, subjectB, teacherBId),
        ])
          TimetableSlot(
            instituteId: AppConstants.defaultInstituteId,
            classId: item.$1,
            subjectId: item.$2,
            teacherId: item.$3,
            roomName: 'Room',
            dayOfWeek: now.weekday,
            periodSlot: 1,
            startTime: '09:00',
            endTime: '10:00',
          ),
      ];
      final tests = [
        for (final item in [
          (classA, subjectA, teacherAId, 'Allowed Test'),
          (classB, subjectB, teacherBId, 'Outside Test'),
        ])
          ScheduledTestWithTopics(
            test: ScheduledTest(
              id: 'test-${item.$1}',
              instituteId: AppConstants.defaultInstituteId,
              classId: item.$1,
              subjectId: item.$2,
              teacherId: item.$3,
              testType: TestType.classTest,
              title: item.$4,
              testDate: '2026-12-30',
            ),
            topicIds: const [],
            topicTitles: const [],
          ),
      ];

      final snapshot = LiveOverviewCalculator.compute(
        now: now,
        todayRecords: records,
        todayOverview: const {},
        leaveRequests: todayLeaves,
        todaySlots: slots,
        scheduledTests: tests,
        testIdsWithResults: const {},
        studentSummaries: const [
          {
            'studentId': 'a-low',
            'name': 'Allowed Low',
            'class_id': classA,
            'department_id': departmentA,
            'totalSessions': 10,
            'attendedSessions': 3,
            'attendanceRate': 30.0,
          },
          {
            'studentId': 'b-low',
            'name': 'Outside Low',
            'class_id': classB,
            'department_id': departmentB,
            'totalSessions': 10,
            'attendedSessions': 2,
            'attendanceRate': 20.0,
          },
        ],
        classes: classes,
        subjects: subjects,
        teachers: teachers,
        students: students,
        departments: [
          Department(id: departmentA, name: 'Allowed Department', code: 'ALW'),
          Department(id: departmentB, name: 'Outside Department', code: 'OUT'),
        ],
        scope: const LiveOverviewScope(
          departmentIds: {departmentA},
          allowedClassIds: {classA},
          allowedSubjectIds: {subjectA},
        ),
      );

      final counts = {
        for (final metric in snapshot.metrics) metric.type: metric.count,
      };
      expect(snapshot.metrics, hasLength(10));
      expect(counts, {
        LiveOverviewMetricType.presentToday: 1,
        LiveOverviewMetricType.absentToday: 1,
        LiveOverviewMetricType.lateToday: 1,
        LiveOverviewMetricType.onLeaveToday: 2,
        LiveOverviewMetricType.unmarkedSlots: 1,
        LiveOverviewMetricType.pendingLeaveRequests: 1,
        LiveOverviewMetricType.lowAttendanceAlerts: 1,
        LiveOverviewMetricType.absentFaculty: 1,
        LiveOverviewMetricType.activeLecturesNow: 1,
        LiveOverviewMetricType.pendingTestResults: 1,
      });
      expect(snapshot.presentRows.map((row) => row.studentName), ['a-present']);

      final unlinked = LiveOverviewCalculator.compute(
        now: now,
        todayRecords: records,
        todayOverview: const {'present': 50, 'absent': 20},
        leaveRequests: todayLeaves,
        todaySlots: slots,
        scheduledTests: tests,
        testIdsWithResults: const {},
        studentSummaries: const [],
        classes: classes,
        subjects: subjects,
        teachers: teachers,
        students: students,
        departments: const [],
        scope: LiveOverviewScope.denied,
      );
      expect(unlinked.metrics.every((metric) => metric.count == 0), isTrue);
    });

    test(
      'HOD SQL dashboard, trend, and PDF-summary queries stay in scope',
      () async {
        const departmentA = 'sql-department-a';
        const departmentB = 'sql-department-b';
        const classA = 'sql-class-a';
        const classB = 'sql-class-b';
        const studentA = 'sql-student-a';
        const studentB = 'sql-student-b';
        final now = DateTime.now();
        final date =
            '${now.year.toString().padLeft(4, '0')}-'
            '${now.month.toString().padLeft(2, '0')}-'
            '${now.day.toString().padLeft(2, '0')}';
        final timestamp = now.toUtc().toIso8601String();

        for (final department in [
          (departmentA, 'Allowed', 'ALW'),
          (departmentB, 'Outside', 'OUT'),
        ]) {
          await db.insert('departments', {
            'id': department.$1,
            'name': department.$2,
            'code': department.$3,
            'created_at': timestamp,
            'updated_at': timestamp,
            'sync_status': 'synced',
            'is_deleted': 0,
            'institute_id': AppConstants.defaultInstituteId,
          });
        }
        for (final item in [
          (classA, 'Allowed Class', departmentA),
          (classB, 'Outside Class', departmentB),
        ]) {
          await db.insert('classes', {
            'id': item.$1,
            'name': item.$2,
            'section': 'A',
            'room': '101',
            'department_id': item.$3,
            'created_at': timestamp,
            'updated_at': timestamp,
            'sync_status': 'synced',
            'is_deleted': 0,
            'institute_id': AppConstants.defaultInstituteId,
          });
        }
        for (final item in [
          (studentA, 'Allowed Student', classA, departmentA),
          (studentB, 'Outside Student', classB, departmentB),
        ]) {
          await db.insert('students', {
            'id': item.$1,
            'name': item.$2,
            'roll_number': item.$1,
            'roll_no': item.$1,
            'class_id': item.$3,
            'department_id': item.$4,
            'created_at': timestamp,
            'updated_at': timestamp,
            'sync_status': 'synced',
            'is_deleted': 0,
            'institute_id': AppConstants.defaultInstituteId,
          });
        }
        for (final item in [
          ('session-a', classA, departmentA),
          ('session-b', classB, departmentB),
        ]) {
          await db.insert('attendance_sessions', {
            'id': item.$1,
            'department_id': item.$3,
            'session_date': date,
            'class_id': item.$2,
            'created_at': timestamp,
            'updated_at': timestamp,
            'sync_status': 'synced',
            'is_deleted': 0,
            'institute_id': AppConstants.defaultInstituteId,
          });
        }
        for (final item in [
          ('record-a', 'session-a', studentA, 'present'),
          ('record-b', 'session-b', studentB, 'absent'),
        ]) {
          await db.insert('attendance_records', {
            'id': item.$1,
            'session_id': item.$2,
            'student_id': item.$3,
            'date': date,
            'status': item.$4,
            'created_at': timestamp,
            'updated_at': timestamp,
            'sync_status': 'synced',
            'is_deleted': 0,
            'institute_id': AppConstants.defaultInstituteId,
          });
        }

        signInHod('sql-hod', departmentA, {PermissionCodes.reportView});
        final repository = AttendanceRepository(
          dbHelper: DatabaseHelper.forTesting(db),
        );
        final scope = AttendanceReadScope(departmentIds: {departmentA});

        expect(await repository.getTodayOverview(requestedScope: scope), {
          'present': 1,
        });
        final weekly = await repository.getWeeklyStats(requestedScope: scope);
        expect(weekly.fold<int>(0, (sum, day) => sum + day['present']!), 1);
        expect(await repository.getMonthlyDistribution(requestedScope: scope), {
          AttendanceStatus.present: 1,
        });
        final recent = await repository.getRecentActivity(
          requestedScope: scope,
        );
        expect(recent.map((record) => record.studentName), ['Allowed Student']);

        final trend = await repository.getMonthlyTrend(requestedScope: scope);
        expect(trend, hasLength(1));
        expect(trend.single['rate'], 100.0);
        final comparison = await repository.getClassComparison(
          requestedScope: scope,
        );
        expect(comparison.map((row) => row['classId']), [classA]);
        final attenders = await repository.getTopAttenders(
          requestedScope: scope,
        );
        expect(attenders.map((row) => row['name']), ['Allowed Student']);
        final pdfRows = await repository.getAllStudentsAttendanceSummary(
          requestedScope: scope,
        );
        expect(pdfRows.map((row) => row['studentId']), [studentA]);
      },
    );
  });

  group('NoticeFormDialog department scope', () {
    testWidgets('HOD cannot select or submit All Departments', (tester) async {
      final department = Department(
        id: 'hod-department',
        name: 'Allowed Department',
        code: 'ALW',
      );
      const userId = 'hod-user';
      signInHod(userId, department.id, {PermissionCodes.noticeManage});
      final authStore = _TestAuthStore(hodUser(userId), {
        PermissionCodes.noticeManage,
      });
      late Future<NoticeFormResult?> publishResult;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthStore>.value(value: authStore),
            ChangeNotifierProvider<InstituteStore>.value(
              value: _NoticeInstituteStore([department]),
            ),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: FilledButton(
                  onPressed: () {
                    publishResult = NoticeFormDialog.showPublishDialog(context);
                  },
                  child: const Text('Open notice form'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open notice form'));
      await tester.pumpAndSettle();
      expect(find.text('All Departments'), findsNothing);
      expect(find.text('Allowed Department'), findsOneWidget);

      await tester.enterText(find.byType(TextFormField).at(0), 'Scoped notice');
      await tester.enterText(find.byType(TextFormField).at(1), 'Scoped body');
      await tester.tap(find.text('Publish'));
      await tester.pumpAndSettle();

      final result = await publishResult;
      expect(result?.departmentId, department.id);
    });
  });

  group('Reports schema-key mapping and scope propagation', () {
    testWidgets(
      'Class Report and Trends use repository keys and department scope',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final allowedDepartment = instituteStore.activeDepartments.first;
        final outsideDepartment = instituteStore.activeDepartments.firstWhere(
          (department) => department.id != allowedDepartment.id,
          orElse: () => instituteStore.activeDepartments.last,
        );
        final sessionId = instituteStore.currentAcademicSession?.id;
        final allowedClass = (await tester.runAsync(
          () => instituteStore.addClass(
            name: 'Phase 5 Class',
            departmentId: allowedDepartment.id,
            academicSessionId: sessionId,
            currentYear: AcademicYears.firstYear,
          ),
        ))!;
        final outsideClass = (await tester.runAsync(
          () => instituteStore.addClass(
            name: 'Outside Phase 5 Class',
            departmentId: outsideDepartment.id,
            academicSessionId: sessionId,
            currentYear: AcademicYears.firstYear,
          ),
        ))!;
        await tester.runAsync(
          () => instituteStore.addStudent(
            name: 'Allowed Attender',
            rollNumber: 'P5-A1',
            classId: allowedClass.id,
            departmentId: allowedDepartment.id,
            academicSessionId: sessionId,
          ),
        );
        await tester.runAsync(
          () => instituteStore.addStudent(
            name: 'Outside Attender',
            rollNumber: 'P5-B1',
            classId: outsideClass.id,
            departmentId: outsideDepartment.id,
            academicSessionId: sessionId,
          ),
        );
        await tester.runAsync(
          () => instituteStore.addSubject(
            name: 'Phase 5 SQL Subject',
            code: 'P5-101',
            teacherName: 'Teacher',
            classId: allowedClass.id,
            departmentId: allowedDepartment.id,
            academicSessionId: sessionId,
            year: AcademicYears.firstYear,
          ),
        );
        final attendanceStore = _ReportsAttendanceStore()
          ..classReportClassId = allowedClass.id
          ..allowedDepartmentId = allowedDepartment.id
          ..outsideDepartmentId = outsideDepartment.id;
        const userId = 'report-hod';
        signInHod(userId, allowedDepartment.id, {PermissionCodes.reportView});

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AuthStore>.value(
                value: _TestAuthStore(hodUser(userId), {
                  PermissionCodes.reportView,
                }),
              ),
              ChangeNotifierProvider<InstituteStore>.value(
                value: instituteStore,
              ),
              ChangeNotifierProvider<RBACStore>.value(
                value: _TestRBACStore(allowedDepartment.id, {
                  PermissionCodes.reportView,
                }),
              ),
              ChangeNotifierProvider<AttendanceStore>.value(
                value: attendanceStore,
              ),
            ],
            child: const MaterialApp(home: Scaffold(body: ReportsContent())),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Class Report'));
        await tester.pumpAndSettle();
        expect(find.text('Phase 5 SQL Subject'), findsOneWidget);
        expect(find.text('3'), findsOneWidget);
        expect(find.text('2'), findsOneWidget);
        expect(find.text('1'), findsOneWidget);
        expect(find.text('66.7%'), findsOneWidget);
        expect(find.textContaining('NaN'), findsNothing);

        await tester.tap(find.text('Trends & Charts'));
        await tester.pumpAndSettle();
        expect(find.text('Allowed Attender'), findsOneWidget);
        expect(find.text('Outside Attender'), findsNothing);
        expect(find.text('100.0%'), findsOneWidget);
        expect(find.text('75.0%'), findsOneWidget);
        expect(find.textContaining('NaN'), findsNothing);
        expect(attendanceStore.trendScope?.departmentIds, {
          allowedDepartment.id,
        });
        expect(attendanceStore.comparisonScope?.departmentIds, {
          allowedDepartment.id,
        });
        expect(attendanceStore.attendersScope?.departmentIds, {
          allowedDepartment.id,
        });
      },
    );
  });
}
