import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/models/leave_request.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/repositories/leave_repository.dart';
import 'package:attendance_app/core/services/connectivity_service.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/services/sync_service.dart';
import 'package:attendance_app/core/state/auth_store.dart';
import 'package:attendance_app/core/state/leave_store.dart';
import 'package:attendance_app/core/state/rbac_store.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/leave_content.dart';

class _FakeLeaveRepo extends LeaveRepository {
  final List<LeaveRequest> items = [];
  String? updatedDepartmentId;

  @override
  Future<List<LeaveRequest>> getAll({
    String? studentId,
    bool includeDeleted = false,
    String? requestingUserId,
    String? departmentId,
  }) async =>
      studentId != null
          ? items.where((r) => r.studentId == studentId).toList()
          : List.from(items);

  @override
  Future<LeaveRequest> insert(LeaveRequest request, {
    String? requestingUserId,
  }) async {
    items.insert(0, request);
    return request;
  }

  @override
  Future<void> updateStatus(
    String id,
    LeaveStatus newStatus, {
    String? remarks,
    String? requestingUserId,
    String? departmentId,
  }) async {
    updatedDepartmentId = departmentId;
    final idx = items.indexWhere((r) => r.id == id);
    if (idx >= 0) {
      items[idx].status = newStatus;
    }
  }
}

class _ScopedLeaveStore extends LeaveStore {
  _ScopedLeaveStore({required super.repository});

  @override
  String? departmentIdFor(LeaveRequest request) => 'leave-department';
}

void main() {
  late _FakeLeaveRepo fakeRepo;
  late LeaveStore leaveStore;
  late AuthStore authStore;
  late RBACStore rbacStore;

  setUp(() async {
    SyncService.instance.setConnectivityServiceForTesting(
      ConnectivityService.forTesting(
        initialOnline: true,
        checkConnectivity: () async => [ConnectivityResult.wifi],
        onConnectivityChanged: const Stream<List<ConnectivityResult>>.empty(),
        reachabilityProbe: () async => true,
      ),
    );
    fakeRepo = _FakeLeaveRepo();
    final now = DateTime.now();

    fakeRepo.items.addAll([
      LeaveRequest(
        requesterName: 'Alex Morgan',
        leaveType: 'Sick Leave',
        startDate: now,
        endDate: now.add(const Duration(days: 1)),
        reason: 'Flu symptoms',
        status: LeaveStatus.pending,
      ),
      LeaveRequest(
        requesterName: 'Sophia Chen',
        leaveType: 'Casual Leave',
        startDate: now,
        endDate: now.add(const Duration(days: 2)),
        reason: 'Personal work',
        status: LeaveStatus.pending,
      ),
      LeaveRequest(
        requesterName: 'Marcus Vance',
        leaveType: 'Emergency Leave',
        startDate: now,
        endDate: now.add(const Duration(days: 3)),
        reason: 'Family emergency',
        status: LeaveStatus.pending,
      ),
      ...List.generate(
        8,
        (i) => LeaveRequest(
          requesterName: 'Approved Teacher $i',
          leaveType: 'Casual Leave',
          startDate: now,
          endDate: now,
          reason: 'Reason $i',
          status: LeaveStatus.approved,
        ),
      ),
      LeaveRequest(
        requesterName: 'Rejected Teacher',
        leaveType: 'Sick Leave',
        startDate: now,
        endDate: now,
        reason: 'Not eligible',
        status: LeaveStatus.rejected,
      ),
    ]);

    leaveStore = _ScopedLeaveStore(repository: fakeRepo);
    await leaveStore.loadAll();

    authStore = AuthStore();

    // Configure RBAC so the current user holds institute-wide leave view and
    // approve permissions. Without this, PermissionGuard fails closed and the
    // Apply Leave / Approve / Reject buttons are hidden, and LeaveStore.requests
    // returns an empty list (fail-closed when no user is authenticated).
    PermissionService.instance.reset();
    final adminRole = Role(
      id: 'r_admin',
      name: 'Administrator',
      code: 'admin',
      isInstituteWide: true,
    );
    PermissionService.instance.loadRoles([adminRole]);
    PermissionService.instance.grantPermissionToRole(
        adminRole.id, PermissionCodes.leaveView);
    PermissionService.instance.grantPermissionToRole(
        adminRole.id, PermissionCodes.leaveApprove);
    PermissionService.instance.assignRoleToUser('admin_user_1', adminRole.id);
    PermissionService.instance.currentUserId = 'admin_user_1';

    rbacStore = RBACStore();
  });

  tearDown(() {
    PermissionService.instance.reset();
    SyncService.instance.resetStatusForTesting();
  });

  Widget createWidgetUnderTest() {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<LeaveStore>.value(value: leaveStore),
        ChangeNotifierProvider<AuthStore>.value(value: authStore),
        ChangeNotifierProvider<RBACStore>.value(value: rbacStore),
      ],
      child: const MaterialApp(
        home: Scaffold(
          body: LeaveContent(),
        ),
      ),
    );
  }

  group('LeaveContent Widget Tests', () {
    testWidgets('displays header with title and Apply Leave button',
        (tester) async {
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      expect(find.text('Leave Management'), findsOneWidget);
      expect(find.text('Apply Leave'), findsOneWidget);
    });

    testWidgets(
        'displays summary row with Pending: 3, Approved: 8, Rejected: 1',
        (tester) async {
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      expect(find.text('Pending: 3'), findsOneWidget);
      expect(find.text('Approved: 8'), findsOneWidget);
      expect(find.text('Rejected: 1'), findsOneWidget);
    });

    testWidgets('displays sample leave requests with details and chips',
        (tester) async {
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      expect(find.text('Alex Morgan'), findsOneWidget);
      expect(find.text('Sophia Chen'), findsOneWidget);
      expect(find.text('Marcus Vance'), findsOneWidget);

      expect(find.text('Approve'), findsWidgets);
      expect(find.text('Reject'), findsWidgets);
    });

    testWidgets(
        'tapping Approve on a pending request updates status and counts',
        (tester) async {
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      expect(find.text('Pending: 3'), findsOneWidget);
      expect(find.text('Approved: 8'), findsOneWidget);

      await tester.tap(find.text('Approve').first);
      await tester.pumpAndSettle();

      expect(find.text('Pending: 2'), findsOneWidget);
      expect(find.text('Approved: 9'), findsOneWidget);
      expect(fakeRepo.updatedDepartmentId, 'leave-department');
    });

    testWidgets('tapping Reject on a pending request updates status and counts',
        (tester) async {
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      expect(find.text('Pending: 3'), findsOneWidget);
      expect(find.text('Rejected: 1'), findsOneWidget);

      await tester.tap(find.text('Reject').first);
      await tester.pumpAndSettle();

      expect(find.text('Pending: 2'), findsOneWidget);
      expect(find.text('Rejected: 2'), findsOneWidget);
    });

    testWidgets('opening Apply Leave dialog and submitting creates a request',
        (tester) async {
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Apply Leave'));
      await tester.pumpAndSettle();

      expect(find.text('Apply Leave'), findsWidgets);
      expect(find.text('Cancel'), findsOneWidget);
      expect(find.text('Submit'), findsOneWidget);

      await tester.enterText(
          find.widgetWithText(TextFormField, 'Requester name'),
          'Tariq Mehmood');

      await tester.enterText(
          find.widgetWithText(TextFormField, 'Leave Subject'),
          'Medical appointment');

      await tester.enterText(
          find.widgetWithText(TextFormField, 'Reason (optional)'),
          'Doctor appointment');

      await tester.tap(find.text('Submit'));
      await tester.pumpAndSettle();

      expect(find.text('Pending: 4'), findsOneWidget);
      expect(find.text('Tariq Mehmood'), findsOneWidget);
    });
  });
}
