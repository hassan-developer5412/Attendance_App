// ignore_for_file: depend_on_referenced_packages
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/database/migrations/fresh_database_creator.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v15.dart';
import 'package:attendance_app/core/models/leave_request.dart';
import 'package:attendance_app/core/models/notice.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/models/timetable_slot.dart';
import 'package:attendance_app/core/models/user.dart';
import 'package:attendance_app/core/repositories/leave_repository.dart';
import 'package:attendance_app/core/repositories/notice_repository.dart';
import 'package:attendance_app/core/repositories/timetable_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/state/attendance_store.dart';
import 'package:attendance_app/core/state/auth_store.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/state/leave_store.dart';
import 'package:attendance_app/core/state/notice_store.dart';
import 'package:attendance_app/core/state/rbac_store.dart';
import 'package:attendance_app/core/state/timetable_store.dart';
import 'package:attendance_app/features/parent_view/presentation/parent_view_content.dart';
import 'package:attendance_app/features/student_view/presentation/widgets/portal_shared_widgets.dart';

class _ParentAuthStore extends AuthStore {
  _ParentAuthStore(String userId)
    : _user = User(
        id: userId,
        username: 'parent',
        displayName: 'Parent Account',
        email: 'parent@example.test',
        role: UserRole.student,
      );

  final User _user;

  @override
  User? get currentUser => _user;
}

class _FakeNoticeRepo extends NoticeRepository {
  _FakeNoticeRepo(this.items);
  final List<Notice> items;

  @override
  Future<List<Notice>> getAll({bool includeDeleted = false}) async =>
      List.from(items.where((n) => includeDeleted || !n.isDeleted));
}

class _FakeTimetableRepo extends TimetableRepository {
  _FakeTimetableRepo(this.items);
  final List<TimetableSlot> items;

  @override
  Future<List<TimetableSlot>> getAll({bool includeDeleted = false}) async =>
      List.from(items.where((s) => includeDeleted || !s.isDeleted));
}

class _FakeLeaveRepo extends LeaveRepository {
  _FakeLeaveRepo(this.items);
  final List<LeaveRequest> items;

  @override
  Future<List<LeaveRequest>> getAll({
    String? studentId,
    String? departmentId,
    String? requestingUserId,
    bool includeDeleted = false,
  }) async {
    if (studentId != null && studentId.isNotEmpty) {
      return items.where((r) => r.studentId == studentId).toList();
    }
    return List.from(items);
  }
}

class _FakeAttendanceStore extends AttendanceStore {
  _FakeAttendanceStore(this.logs);
  final List<Map<String, dynamic>> logs;

  @override
  Future<List<Map<String, dynamic>>> getDetailedAttendanceForStudent(
    String studentId,
  ) async {
    return logs;
  }
}

void main() {
  late Database db;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    await FreshDatabaseCreator.createAndSeed(db);
    await SchemaMigrationV15.execute(db);
    DatabaseHelper.setTestDatabase(db);
  });

  tearDownAll(() async {
    PermissionService.instance.reset();
    DatabaseHelper.setTestDatabase(null);
    await db.close();
  });

  group('ParentViewContent — Read-Only Portal & RBAC', () {
    late RBACStore rbacStore;
    late NoticeStore noticeStore;
    late TimetableStore timetableStore;
    late InstituteStore instituteStore;
    late LeaveStore leaveStore;
    late _FakeAttendanceStore attendanceStore;
    late String childId;
    late String classId;
    late String deptId;

    setUp(() async {
      PermissionService.instance.reset();
      await db.delete('students');
      await db.delete('classes');
      await db.delete('departments');
      await db.delete('subjects');
      await db.delete('teachers');
      await db.delete('parents');

      deptId = 'dept_cs';
      classId = 'class_cs_1';
      childId = 'child_1';

      final now = DateTime.now().toUtc().toIso8601String();
      await db.insert('departments', {
        'id': deptId,
        'institute_id': AppConstants.defaultInstituteId,
        'name': 'Computer Science',
        'code': 'CS',
        'created_at': now,
        'updated_at': now,
        'sync_status': 'synced',
        'is_deleted': 0,
      });
      await db.insert('departments', {
        'id': 'dept_mech',
        'institute_id': AppConstants.defaultInstituteId,
        'name': 'Mechanical Engineering',
        'code': 'ME',
        'created_at': now,
        'updated_at': now,
        'sync_status': 'synced',
        'is_deleted': 0,
      });
      await db.insert('classes', {
        'id': classId,
        'institute_id': AppConstants.defaultInstituteId,
        'name': 'BSCS-A',
        'section': 'A',
        'room': 'Room 204',
        'department_id': deptId,
        'current_year': '2nd Year',
        'created_at': now,
        'updated_at': now,
        'sync_status': 'synced',
        'is_deleted': 0,
      });
      await db.insert('teachers', {
        'id': 'tea_1',
        'institute_id': AppConstants.defaultInstituteId,
        'name': 'Prof. Ayesha',
        'subject': 'Databases',
        'is_active': 1,
        'created_at': now,
        'updated_at': now,
        'sync_status': 'synced',
        'is_deleted': 0,
      });
      await db.insert('subjects', {
        'id': 'sub_db',
        'institute_id': AppConstants.defaultInstituteId,
        'name': 'Database Systems',
        'code': 'CS-301',
        'class_id': classId,
        'teacher_id': 'tea_1',
        'teacher_name': 'Prof. Ayesha',
        'subject_type': 'theory',
        'year': '2nd Year',
        'created_at': now,
        'updated_at': now,
        'sync_status': 'synced',
        'is_deleted': 0,
      });
      await db.insert('subjects', {
        'id': 'sub_dblab',
        'institute_id': AppConstants.defaultInstituteId,
        'name': 'Database Lab',
        'code': 'CS-301L',
        'class_id': classId,
        'teacher_id': 'tea_1',
        'teacher_name': 'Prof. Ayesha',
        'subject_type': 'lab',
        'year': '2nd Year',
        'created_at': now,
        'updated_at': now,
        'sync_status': 'synced',
        'is_deleted': 0,
      });
      await db.insert('students', {
        'id': childId,
        'institute_id': AppConstants.defaultInstituteId,
        'name': 'Sara Ahmed',
        'roll_number': 'CS-22',
        'roll_no': 'CS-22',
        'full_name': 'Sara Ahmed',
        'class_id': classId,
        'department_id': deptId,
        'current_year': '2nd Year',
        'is_active': 1,
        'created_at': now,
        'updated_at': now,
        'sync_status': 'synced',
        'is_deleted': 0,
      });

      instituteStore = InstituteStore();
      await instituteStore.init();

      final parentRole = Role(
        id: 'role_parent',
        name: 'Parent',
        code: 'parent',
      );
      PermissionService.instance.loadRoles([parentRole]);
      PermissionService.instance.grantPermissionToRole(
        parentRole.id,
        PermissionCodes.timetableView,
      );
      PermissionService.instance.grantPermissionToRole(
        parentRole.id,
        PermissionCodes.attendanceView,
      );
      PermissionService.instance.grantPermissionToRole(
        parentRole.id,
        PermissionCodes.leaveView,
      );
      PermissionService.instance.grantPermissionToRole(
        parentRole.id,
        PermissionCodes.noticeView,
      );
      PermissionService.instance.grantPermissionToRole(
        parentRole.id,
        PermissionCodes.testView,
      );
      PermissionService.instance.assignRoleToUser(
        'user_parent_1',
        parentRole.id,
      );
      PermissionService.instance.currentUserId = 'user_parent_1';

      rbacStore = RBACStore()..isLoaded = true;

      timetableStore = TimetableStore(
        repository: _FakeTimetableRepo([
          TimetableSlot(
            id: 'slot_p1',
            instituteId: AppConstants.defaultInstituteId,
            classId: classId,
            subjectId: 'sub_db',
            teacherId: 'tea_1',
            roomName: 'Room 204',
            dayOfWeek: 1,
            periodSlot: 1,
            startTime: '08:30',
            endTime: '09:20',
            isLab: false,
          ),
          TimetableSlot(
            id: 'slot_p2',
            instituteId: AppConstants.defaultInstituteId,
            classId: classId,
            subjectId: 'sub_dblab',
            teacherId: 'tea_1',
            roomName: 'DB Lab 2',
            dayOfWeek: 4,
            periodSlot: 3,
            startTime: '13:00',
            endTime: '14:30',
            isLab: true,
          ),
          TimetableSlot(
            id: 'slot_other',
            instituteId: AppConstants.defaultInstituteId,
            classId: 'unrelated_class',
            subjectId: 'sub_db',
            teacherId: 'tea_1',
            roomName: 'Room 505',
            dayOfWeek: 5,
            periodSlot: 1,
            startTime: '09:00',
            endTime: '09:50',
          ),
        ]),
      );
      await timetableStore.init();

      noticeStore = NoticeStore(
        repository: _FakeNoticeRepo([
          Notice(
            id: 'pn_inst',
            instituteId: AppConstants.defaultInstituteId,
            title: 'Parent-Teacher Meeting',
            body: 'Scheduled for next Saturday at 10 AM.',
            publishedBy: 'admin',
            publishedByName: 'Principal',
            targetRole: 'parent',
            departmentId: null,
            isPinned: true,
          ),
          Notice(
            id: 'pn_dept',
            instituteId: AppConstants.defaultInstituteId,
            title: 'CS Project Showcase',
            body: 'Parents are invited to the CS department showcase.',
            publishedBy: 'hod',
            publishedByName: 'CS HOD',
            targetRole: null,
            departmentId: deptId,
          ),
          Notice(
            id: 'pn_teacher',
            instituteId: AppConstants.defaultInstituteId,
            title: 'Faculty Grading Deadline',
            body: 'Submit grades by Friday.',
            publishedBy: 'admin',
            publishedByName: 'Admin',
            targetRole: 'teacher',
            departmentId: null,
          ),
          Notice(
            id: 'pn_other_dept',
            instituteId: AppConstants.defaultInstituteId,
            title: 'Mech Lab Inspection',
            body: 'Only Mechanical department.',
            publishedBy: 'hod',
            publishedByName: 'ME HOD',
            targetRole: 'all',
            departmentId: 'dept_mech',
          ),
        ]),
      );
      await noticeStore.init();

      leaveStore = LeaveStore(
        repository: _FakeLeaveRepo([
          LeaveRequest(
            id: 'lv_1',
            requesterName: 'Sara Ahmed',
            leaveType: 'Sick Leave',
            startDate: DateTime(2026, 11, 10),
            endDate: DateTime(2026, 11, 11),
            reason: 'High fever',
            status: LeaveStatus.approved,
            studentId: childId,
            remarks: 'Approved by class advisor.',
          ),
        ]),
      );
      await leaveStore.loadAll(studentId: childId);

      attendanceStore = _FakeAttendanceStore([
        // Database Systems: 4/5 = 80% (>= 75%)
        {
          'subject_name': 'Database Systems',
          'status': 'present',
          'session_date': '2026-11-18',
        },
        {
          'subject_name': 'Database Systems',
          'status': 'present',
          'session_date': '2026-11-19',
        },
        {
          'subject_name': 'Database Systems',
          'status': 'present',
          'session_date': '2026-11-20',
        },
        {
          'subject_name': 'Database Systems',
          'status': 'present',
          'session_date': '2026-11-21',
        },
        {
          'subject_name': 'Database Systems',
          'status': 'absent',
          'session_date': '2026-11-22',
        },
        // Database Lab: 2/4 = 50% (< 75%)
        {
          'subject_name': 'Database Lab',
          'status': 'present',
          'session_date': '2026-11-18',
        },
        {
          'subject_name': 'Database Lab',
          'status': 'present',
          'session_date': '2026-11-19',
        },
        {
          'subject_name': 'Database Lab',
          'status': 'absent',
          'session_date': '2026-11-20',
        },
        {
          'subject_name': 'Database Lab',
          'status': 'absent',
          'session_date': '2026-11-21',
        },
      ]);
    });

    Future<void> pumpParentPortal(
      WidgetTester tester, {
      int initialTab = 0,
      String? overrideStudentId,
      bool omitStudentId = false,
      String? signedInParentId,
    }) async {
      await tester.runAsync(() async {
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<RBACStore>.value(value: rbacStore),
              ChangeNotifierProvider<NoticeStore>.value(value: noticeStore),
              ChangeNotifierProvider<TimetableStore>.value(
                value: timetableStore,
              ),
              ChangeNotifierProvider<InstituteStore>.value(
                value: instituteStore,
              ),
              ChangeNotifierProvider<AttendanceStore>.value(
                value: attendanceStore,
              ),
              ChangeNotifierProvider<LeaveStore>.value(value: leaveStore),
              ChangeNotifierProvider<AuthStore>.value(
                value: signedInParentId == null
                    ? AuthStore()
                    : _ParentAuthStore(signedInParentId),
              ),
            ],
            child: MaterialApp(
              home: ParentViewContent(
                initialTab: initialTab,
                studentId: omitStudentId
                    ? null
                    : (overrideStudentId ?? childId),
              ),
            ),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 650));
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
    }

    Future<void> linkChildren(String parentId, List<String> studentIds) async {
      final now = DateTime.now().toUtc().toIso8601String();
      for (var index = 0; index < studentIds.length; index++) {
        await db.insert('parents', {
          'id': 'parent-link-$parentId-$index',
          'user_id': parentId,
          'student_id': studentIds[index],
          'relationship': index == 0 ? 'Mother' : 'Guardian',
          'institute_id': AppConstants.defaultInstituteId,
          'created_at': now,
          'updated_at': now,
          'is_deleted': 0,
          'sync_status': 'SYNCED',
          'is_synced': 1,
        });
      }
      await instituteStore.init();
    }

    testWidgets('authoritative parent with zero children sees contact state', (
      tester,
    ) async {
      await pumpParentPortal(
        tester,
        omitStudentId: true,
        signedInParentId: 'parent-empty',
      );

      expect(
        find.text(
          'No student linked to your account yet. Please contact the administration.',
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('parent-child-switcher-child_1')),
        findsNothing,
      );
    });

    testWidgets('one linked child has no switcher chrome', (tester) async {
      await tester.runAsync(() => linkChildren('parent-one', [childId]));
      await pumpParentPortal(
        tester,
        omitStudentId: true,
        signedInParentId: 'parent-one',
      );

      expect(find.text('Parent Portal — Sara Ahmed'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('parent-child-switcher-child_1')),
        findsNothing,
      );
    });

    for (final width in [360.0, 1280.0]) {
      testWidgets('multiple children switch all portal sections at $width dp', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.runAsync(() async {
          await db.insert('students', {
            'id': 'child_2',
            'institute_id': AppConstants.defaultInstituteId,
            'name': 'Mina Ahmed',
            'roll_number': 'CS-23',
            'roll_no': 'CS-23',
            'full_name': 'Mina Ahmed',
            'class_id': classId,
            'department_id': deptId,
            'current_year': '2nd Year',
            'is_active': 1,
            'created_at': DateTime.now().toUtc().toIso8601String(),
            'updated_at': DateTime.now().toUtc().toIso8601String(),
            'sync_status': 'synced',
            'is_deleted': 0,
          });
          await linkChildren('parent-two', [childId, 'child_2']);
        });
        await pumpParentPortal(
          tester,
          overrideStudentId: childId,
          signedInParentId: 'parent-two',
        );

        expect(
          find.byKey(const ValueKey('parent-child-switcher-child_1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('parent-child-switcher-child_2')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<PortalWeeklyTimetableSection>(
                find.byType(PortalWeeklyTimetableSection),
              )
              .studentId,
          childId,
        );
        expect(
          tester
              .widget<PortalStudentInfoCard>(find.byType(PortalStudentInfoCard))
              .studentId,
          childId,
        );

        await tester.tap(
          find.byKey(const ValueKey('parent-child-switcher-child_2')),
        );
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<PortalWeeklyTimetableSection>(
                find.byType(PortalWeeklyTimetableSection),
              )
              .studentId,
          'child_2',
        );

        final attendanceTab = find.text('Attendance').first;
        await tester.ensureVisible(attendanceTab);
        await tester.pumpAndSettle();
        await tester.tap(attendanceTab);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<PortalAttendanceView>(find.byType(PortalAttendanceView))
              .studentId,
          'child_2',
        );

        final noticesTab = find.text('Notices').first;
        await tester.ensureVisible(noticesTab);
        await tester.pumpAndSettle();
        await tester.tap(noticesTab);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<PortalNoticesView>(find.byType(PortalNoticesView))
              .studentId,
          'child_2',
        );

        final testsTab = find.text('Tests & Exams').first;
        await tester.ensureVisible(testsTab);
        await tester.pumpAndSettle();
        await tester.tap(testsTab);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<PortalTestsAndExamsView>(
                find.byType(PortalTestsAndExamsView),
              )
              .studentId,
          'child_2',
        );
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets(
      'renders child weekly timetable filtered by classId with Lab & Theory badges',
      (tester) async {
        await pumpParentPortal(tester, initialTab: 0);

        expect(find.text('Parent Portal — Sara Ahmed'), findsOneWidget);
        expect(find.text('Weekly Class & Lab Timetable'), findsOneWidget);

        // Expand Full Week to view both Monday and Thursday slots
        final fullWeekFinder = find.text('Full Week');
        expect(fullWeekFinder, findsOneWidget);
        await tester.ensureVisible(fullWeekFinder);
        await tester.pumpAndSettle();
        await tester.tap(fullWeekFinder);
        await tester.pumpAndSettle();

        expect(find.text('Database Systems (CS-301)'), findsWidgets);
        expect(find.text('Database Lab (CS-301L)'), findsWidgets);
        expect(find.text('Theory'), findsOneWidget);
        expect(find.text('Lab'), findsWidgets);
        expect(find.textContaining('Room 505'), findsNothing);

        // Strictly read-only: no dropdowns or edit/add buttons
        expect(find.byType(DropdownButton<dynamic>), findsNothing);
        expect(find.byType(DropdownButtonFormField<dynamic>), findsNothing);
        expect(find.byIcon(Icons.add), findsNothing);
        expect(find.byIcon(Icons.edit), findsNothing);
        expect(find.byIcon(Icons.edit_outlined), findsNothing);
      },
    );

    testWidgets(
      'renders child subject-wise attendance with Below 75% warning badge',
      (tester) async {
        await pumpParentPortal(tester, initialTab: 1);

        expect(find.text('Subject-wise Attendance'), findsOneWidget);
        expect(find.text('Database Systems'), findsWidgets);
        expect(find.text('80.0%'), findsOneWidget);
        expect(find.text('Database Lab'), findsWidgets);
        expect(find.text('50.0%'), findsOneWidget);
        // Overall is 6/9 = 66.7% (<75%) and Database Lab is 50.0% (<75%)
        expect(find.text('Below 75%'), findsNWidgets(2));
      },
    );

    testWidgets('renders child leaves in read-only mode without Apply button', (
      tester,
    ) async {
      await pumpParentPortal(tester, initialTab: 2);

      expect(
        find.text('Child\'s Leave Applications (Read-Only)'),
        findsOneWidget,
      );
      expect(find.text('High fever'), findsOneWidget);
      expect(find.text('Approved by class advisor.'), findsOneWidget);
      expect(find.text('Apply for Leave'), findsNothing);
    });

    testWidgets(
      'admin + parent sees only parent-audience notices',
      (tester) async {
        final adminRole = Role(
          id: 'role_admin',
          name: 'Administrator',
          code: 'admin',
          isInstituteWide: true,
        );
        PermissionService.instance.loadRoles([
          ...PermissionService.instance.roles,
          adminRole,
        ]);
        PermissionService.instance.grantPermissionToRole(
          adminRole.id,
          PermissionCodes.noticeManage,
        );
        PermissionService.instance.assignRoleToUser(
          'user_parent_1',
          adminRole.id,
        );

        expect(
          PermissionService.instance.hasPermission(
            PermissionCodes.noticeManage,
          ),
          isTrue,
        );
        await pumpParentPortal(tester, initialTab: 3);

        expect(find.text('Parent-Teacher Meeting'), findsOneWidget);
        expect(find.text('CS Project Showcase'), findsOneWidget);
        expect(find.text('Faculty Grading Deadline'), findsNothing);
        expect(find.text('Mech Lab Inspection'), findsNothing);
      },
    );

    testWidgets(
      'PermissionGuard blocks Attendance tab when attendance.view is revoked',
      (tester) async {
        PermissionService.instance.revokePermissionFromRole(
          'role_parent',
          PermissionCodes.attendanceView,
        );

        await pumpParentPortal(tester, initialTab: 1);

        expect(find.text('Attendance Restricted'), findsOneWidget);
        expect(find.text('Subject-wise Attendance'), findsNothing);
      },
    );

    testWidgets('shows graceful unlinked state when no child is linked', (
      tester,
    ) async {
      await pumpParentPortal(tester, initialTab: 0, omitStudentId: true);

      expect(find.text('Class Not Linked'), findsOneWidget);
    });
  });
}
