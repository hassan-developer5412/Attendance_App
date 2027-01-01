import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:attendance_app/core/config/supabase_config.dart';
import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/models/scheduled_test.dart';
import 'package:attendance_app/core/services/sync_service.dart';
import 'package:attendance_app/core/utils/responsive.dart';
import 'package:attendance_app/core/state/auth_store.dart';
import 'package:attendance_app/core/state/rbac_store.dart';
import 'package:attendance_app/core/widgets/portal_switcher_menu.dart';
import 'package:attendance_app/core/widgets/profile_avatar.dart';
import 'package:attendance_app/core/widgets/skeleton_loader.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/attendance_content.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/classes_content.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/dashboard_content.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/lab_inventory_content.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/leave_content.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/reports_content.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/settings_content.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/students_content.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/teachers_content.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/tests_management_page.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/timetable_content.dart';
import 'package:attendance_app/features/dashboard/presentation/widgets/sync_status_pill.dart';
import 'package:attendance_app/features/student_view/presentation/student_self_view_content.dart';
import 'package:attendance_app/features/users/presentation/user_management_content.dart';

export 'package:attendance_app/core/widgets/portal_switcher_menu.dart'
    show ActivePortal;

/// Responsive dashboard shell with permission-driven navigation and role-aware routing.
/// Visible navigation items are derived purely from [RBACStore.hasPermission].
class DashboardShell extends StatefulWidget {
  const DashboardShell({super.key, this.waitForInitialHydration = false});

  /// When `true` (e.g., immediately after a fresh login), displays the
  /// role-matched skeleton until the initial Supabase sync pull completes.
  final bool waitForInitialHydration;

  /// Staff dashboard permissions that distinguish administrative operations
  /// from student/parent self-service.
  static const List<String> staffDashboardPermissions = [
    PermissionCodes.attendanceMark,
    PermissionCodes.attendanceEdit,
    PermissionCodes.attendanceDelete,
    PermissionCodes.studentView,
    PermissionCodes.studentCreate,
    PermissionCodes.studentEdit,
    PermissionCodes.studentDelete,
    PermissionCodes.teacherView,
    PermissionCodes.teacherCreate,
    PermissionCodes.teacherEdit,
    PermissionCodes.teacherDelete,
    PermissionCodes.classManage,
    PermissionCodes.userView,
    PermissionCodes.userCreate,
    PermissionCodes.userEdit,
    PermissionCodes.userDelete,
    PermissionCodes.userManageRoles,
    PermissionCodes.reportView,
    PermissionCodes.settingManage,
    PermissionCodes.labView,
    PermissionCodes.labManage,
    PermissionCodes.leaveApprove,
    PermissionCodes.feeView,
    PermissionCodes.feeManage,
    PermissionCodes.timetableManage,
    PermissionCodes.testManage,
    PermissionCodes.noticeManage,
  ];

  /// Returns the permitted menu IDs for a given role according to RBAC layout policies.
  /// Retained for backward compatibility and test access.
  static List<String> getMenuIdsForRole(UserRole role) {
    if (role == UserRole.student) {
      return const ['schedule', 'my_attendance'];
    }
    if (role == UserRole.teacher) {
      return const [
        'dashboard',
        'attendance',
        'timetable',
        'tests_exams',
        'classes',
        'students',
        'leave',
      ];
    }
    if (role == UserRole.hod) {
      return const [
        'dashboard',
        'attendance',
        'timetable',
        'tests_exams',
        'classes',
        'teachers',
        'students',
        'leave',
        'reports',
      ];
    }
    return const [
      'dashboard',
      'attendance',
      'timetable',
      'tests_exams',
      'classes',
      'teachers',
      'students',
      'user_management',
      'leave',
      'reports',
      'institute',
      'settings',
      'lab_inventory',
    ];
  }

  @override
  State<DashboardShell> createState() => _DashboardShellState();
}

class _DashboardShellState extends State<DashboardShell> {
  static const double _kBreakpoint = AppResponsive.desktopBreakpoint;
  static const double _kSidebarWidth = 270;

  static const List<String> _staffDashboardPermissions =
      DashboardShell.staffDashboardPermissions;

  int _selectedIndex = 0;
  String? _preselectedClassId;
  String? _preselectedSubjectId;
  int? _preselectedPeriodSlot;
  ScheduledTestWithTopics? _preselectedTest;
  String? _lastUserId;
  ActivePortal? _activePortal;

  bool _holdsStudentRole(AuthStore authStore, RBACStore rbacStore) {
    return authStore.currentUserRole == UserRole.student ||
        rbacStore.currentUserRoles.any((r) => r.code == 'student');
  }

  bool _hasStaffDashboardPermissions(RBACStore rbacStore) {
    return rbacStore.hasAnyPermission(_staffDashboardPermissions);
  }

  String _resolvePrimaryStaffRoleName(
    AuthStore authStore,
    RBACStore rbacStore,
  ) {
    final activeCode = rbacStore.activeRoleCode;
    if (activeCode != null) {
      final active = rbacStore.currentUserRoles
          .where((r) => r.code == activeCode)
          .firstOrNull;
      if (active != null) {
        return active.code == 'super_admin' ? 'Owner' : active.name;
      }
    }
    final staffRole = rbacStore.currentUserRoles
        .where((r) => r.code != 'student')
        .firstOrNull;
    if (staffRole != null) {
      return staffRole.name;
    }
    final userRole = authStore.currentUser?.role;
    switch (userRole) {
      case UserRole.superAdmin:
        return 'Super Admin';
      case UserRole.admin:
        return 'Admin';
      case UserRole.hod:
        return 'HOD';
      case UserRole.teacher:
        return 'Teacher';
      case UserRole.student:
      case null:
        return 'Staff';
    }
  }

  void _switchPortal(ActivePortal portal) {
    if (_activePortal == portal) return;
    setState(() {
      _activePortal = portal;
    });
  }

  void _switchActiveStaffRole(RBACStore rbacStore, String roleCode) {
    rbacStore.setActiveRoleCode(roleCode);
    if (_activePortal != ActivePortal.staff) {
      setState(() => _activePortal = ActivePortal.staff);
    }
  }

  Widget _buildRoleLabel({
    required ThemeData theme,
    required ColorScheme colorScheme,
    required RBACStore rbacStore,
    required String roleName,
    required String staffRoleLabel,
    required List<ActivePortal> eligiblePortals,
    required ActivePortal activePortal,
    required bool isDrawer,
  }) {
    final labelStyle = theme.textTheme.bodySmall?.copyWith(
      color: colorScheme.primary,
      fontWeight: FontWeight.bold,
      fontSize: 11,
    );

    final staffRoles = rbacStore.currentUserRoles
        .where(
          (role) =>
              role.code == 'super_admin' ||
              role.code == 'admin' ||
              role.code == 'hod' ||
              role.code == 'teacher',
        )
        .toList();
    final hasStaffSwitcher =
        staffRoles.length > 1 ||
        (eligiblePortals.length >= 2 &&
            staffRoles.length == 1 &&
            eligiblePortals.contains(ActivePortal.student));
    if (!hasStaffSwitcher) {
      return Text(roleName.toUpperCase(), style: labelStyle);
    }

    return PortalSwitcherMenu(
      key: ValueKey(
        isDrawer ? 'portal-switcher-drawer' : 'portal-switcher-sidebar',
      ),
      label: staffRoleLabel,
      staffRoleLabel: staffRoleLabel,
      eligiblePortals: eligiblePortals,
      activePortal: activePortal,
      staffRoles: staffRoles,
      activeStaffRoleCode: rbacStore.activeRoleCode,
      onStaffRoleSelected: (roleCode) =>
          _switchActiveStaffRole(rbacStore, roleCode),
      alignmentOffset: const Offset(-54, 16),
      onSelected: (portal) {
        if (isDrawer) Navigator.of(context).pop();
        _switchPortal(portal);
      },
    );
  }

  void _navigateToAttendance({
    required String classId,
    required String subjectId,
    int? periodSlot,
  }) {
    final rbacStore = context.read<RBACStore>();
    final activeItems = _getActiveItems(rbacStore);
    final idx = activeItems.indexWhere((item) => item.id == 'attendance');
    if (idx != -1) {
      setState(() {
        _preselectedClassId = classId;
        _preselectedSubjectId = subjectId;
        _preselectedPeriodSlot = periodSlot;
        _selectedIndex = idx;
      });
    }
  }

  void _navigateToTests(ScheduledTestWithTopics test) {
    final rbacStore = context.read<RBACStore>();
    final activeItems = _getActiveItems(rbacStore);
    final idx = activeItems.indexWhere((item) => item.id == 'tests_exams');
    if (idx != -1) {
      setState(() {
        _preselectedTest = test;
        _selectedIndex = idx;
      });
    }
  }

  void _navigateToMenuId(String menuId) {
    final rbacStore = context.read<RBACStore>();
    final activeItems = _getActiveItems(rbacStore);
    final idx = activeItems.indexWhere((item) => item.id == menuId);
    if (idx != -1) {
      setState(() {
        _selectedIndex = idx;
      });
    }
  }

  bool _isHydrating = false;

  @override
  void initState() {
    super.initState();
    // Startup and post-login pulls are owned by AttendanceBootstrap
    // (SyncService.instance.start) and AuthStore._hydratePostLogin().
    // DashboardShell only runs a pull when explicitly requested via
    // waitForInitialHydration.
    if (widget.waitForInitialHydration && SupabaseConfig.isReady) {
      _isHydrating = true;
      unawaited(_hydrateAndFinish());
    }
  }

  Future<void> _hydrateAndFinish() async {
    try {
      await SyncService.instance.pullAll().catchError((Object e) {
        debugPrint('DashboardShell initial hydration sync failed: $e');
        return const <String>{};
      });
    } finally {
      if (mounted) {
        setState(() => _isHydrating = false);
      }
    }
  }

  /// Master catalogue of navigation items, each guarded by RBAC permissions.
  List<_MenuItem> _getAllMenuItems() {
    return [
      _MenuItem(
        id: 'dashboard',
        icon: Icons.dashboard_rounded,
        label: 'Dashboard',
        permission: PermissionCodes.dashboardView,
        builder: () => DashboardContent(
          onNavigateToAttendance: _navigateToAttendance,
          onNavigateToTimetable: () => _navigateToMenuId('timetable'),
          onNavigateToLeave: () => _navigateToMenuId('leave'),
          onNavigateToTests: _navigateToTests,
        ),
      ),
      _MenuItem(
        id: 'attendance',
        icon: Icons.fingerprint_rounded,
        label: 'Attendance',
        permission: PermissionCodes.attendanceView,
        builder: () => AttendanceContent(
          initialClassId: _preselectedClassId,
          initialSubjectId: _preselectedSubjectId,
          initialPeriodSlot: _preselectedPeriodSlot,
        ),
      ),
      _MenuItem(
        id: 'timetable',
        icon: Icons.calendar_month_rounded,
        label: 'Timetable',
        permission: PermissionCodes.timetableView,
        builder: () =>
            TimetableContent(onNavigateToAttendance: _navigateToAttendance),
      ),
      _MenuItem(
        id: 'tests_exams',
        icon: Icons.assignment_rounded,
        label: 'Tests & Exams',
        permissionCheck: (rbac) =>
            rbac.hasPermission(PermissionCodes.testManage) ||
            rbac.hasPermission(PermissionCodes.testView),
        builder: () => TestsManagementPage(
          initialTestToEnterResults: _preselectedTest,
          onInitialTestConsumed: () {
            if (_preselectedTest != null && mounted) {
              setState(() => _preselectedTest = null);
            }
          },
        ),
      ),
      _MenuItem(
        id: 'classes',
        icon: Icons.class_rounded,
        label: 'Classes',
        permission: PermissionCodes.classManage,
        builder: () => const ClassesContent(),
      ),
      _MenuItem(
        id: 'teachers',
        icon: Icons.school_rounded,
        label: 'Teachers',
        permission: PermissionCodes.teacherView,
        builder: () => const TeachersContent(),
      ),
      _MenuItem(
        id: 'students',
        icon: Icons.groups_rounded,
        label: 'Students',
        permission: PermissionCodes.studentView,
        builder: () => const StudentsContent(),
      ),
      _MenuItem(
        id: 'user_management',
        icon: Icons.manage_accounts_rounded,
        label: 'User & Staff Management',
        permissionCheck: (rbac) =>
            rbac.hasPermission(PermissionCodes.userView) ||
            rbac.hasPermission(PermissionCodes.userCreate),
        builder: () => const UserManagementContent(),
      ),
      _MenuItem(
        id: 'leave',
        icon: Icons.event_busy_rounded,
        label: 'Leave Management',
        permission: PermissionCodes.leaveView,
        builder: () => const LeaveContent(),
      ),
      _MenuItem(
        id: 'reports',
        icon: Icons.bar_chart_rounded,
        label: 'Reports',
        permission: PermissionCodes.reportView,
        builder: () => const ReportsContent(),
      ),
      _MenuItem(
        id: 'lab_inventory',
        icon: Icons.inventory_2_rounded,
        label: 'Lab Inventory',
        permission: PermissionCodes.labView,
        builder: () => const LabInventoryContent(),
      ),
      _MenuItem(
        id: 'settings',
        icon: Icons.settings_rounded,
        label: 'Settings',
        permission: PermissionCodes.settingManage,
        builder: () => const SettingsContent(),
      ),
    ];
  }

  /// Visible navigation items derived purely from RBAC permissions.
  List<_MenuItem> _getActiveItems(RBACStore rbacStore) {
    if (!rbacStore.isAuthenticated) {
      return const [];
    }
    return _getAllMenuItems()
        .where((item) => item.isPermitted(rbacStore))
        .toList();
  }

  Future<void> _confirmLogout() async {
    final shouldLogout = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Logout'),
        content: const Text(
          'Are you sure you want to log out of your account?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            child: const Text('Logout'),
          ),
        ],
      ),
    );

    if (shouldLogout == true && mounted) {
      try {
        await context
            .read<AuthStore>()
            .logout(clearSecure: true)
            .timeout(const Duration(seconds: 10));
      } catch (e) {
        debugPrint('Logout failed in DashboardShell: $e');
      }
      // AttendanceApp reacts to authStore.logout() and transitions back to
      // LoginScreen via AnimatedSwitcher.
    }
  }

  Widget _buildNoModulesView(ThemeData theme, ColorScheme colorScheme) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.lock_person_rounded,
              size: 56,
              color: colorScheme.outline,
            ),
            const SizedBox(height: 16),
            Text(
              'No Accessible Modules',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Your account does not have permission to access any administrative modules.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // -----------------------------------------------------------------------
  // Sidebar content (shared between permanent sidebar and Drawer)
  // -----------------------------------------------------------------------
  Widget _buildSidebarContent({
    required bool isDrawer,
    required List<_MenuItem> items,
    required int safeIndex,
    required List<ActivePortal> eligiblePortals,
    required ActivePortal activePortal,
    required String staffRoleLabel,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final authStore = context.watch<AuthStore>();
    final rbacStore = context.watch<RBACStore>();
    final displayName = authStore.currentUser?.displayName ?? 'User';
    final roleName = rbacStore.currentUserRoles.isNotEmpty
        ? rbacStore.currentUserRoles.first.name
        : (authStore.currentUser?.role.name ?? 'user');

    return Column(
      children: [
        // Brand Header
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(20, 28, 20, 20),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                ),
                clipBehavior: Clip.antiAlias,
                child: Image.asset(
                  theme.brightness == Brightness.dark
                      ? 'assets/images/GILT_Logo_Light.png' // <-- exact filename
                      : 'assets/images/GILT_Logo.png', // <-- exact filename
                  fit: BoxFit.contain,
                  errorBuilder: (context, error, stackTrace) {
                    debugPrint('Sidebar logo failed to load: $error');
                    return const Icon(Icons.school_rounded, size: 24);
                  },
                ),
              ),

              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      AppConstants.appName,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      'All-in-One GILT Management Solution',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),

        // User Profile Card
        Container(
          margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colorScheme.primaryContainer.withValues(alpha: 0.3),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Container(
                decoration: BoxDecoration(
                  color: colorScheme.primaryContainer,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: colorScheme.outlineVariant,
                    width: 1,
                  ),
                ),
                child: ProfileAvatar(
                  displayName: displayName,
                  photoPath: authStore.currentUser?.photoPath,
                  radius: 18,
                  backgroundColor: colorScheme.primaryContainer,
                  foregroundColor: colorScheme.onPrimaryContainer,
                  initialsStyle: TextStyle(
                    color: colorScheme.onPrimaryContainer,
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      displayName,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    _buildRoleLabel(
                      theme: theme,
                      colorScheme: colorScheme,
                      rbacStore: rbacStore,
                      roleName: roleName,
                      staffRoleLabel: staffRoleLabel,
                      eligiblePortals: eligiblePortals,
                      activePortal: activePortal,
                      isDrawer: isDrawer,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        // Menu Items
        Expanded(
          child: items.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      'No accessible modules',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  itemCount: items.length,
                  itemBuilder: (context, index) {
                    final item = items[index];
                    final isSelected = safeIndex == index;

                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Material(
                        color: Colors.transparent,
                        borderRadius: BorderRadius.circular(12),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () {
                            setState(() {
                              _selectedIndex = index;
                              if (items[index].id != 'attendance') {
                                _preselectedClassId = null;
                                _preselectedSubjectId = null;
                                _preselectedPeriodSlot = null;
                              }
                              if (items[index].id != 'tests_exams') {
                                _preselectedTest = null;
                              }
                            });
                            if (isDrawer) Navigator.of(context).pop();
                          },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? colorScheme.primary.withValues(alpha: 0.12)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  item.icon,
                                  size: 22,
                                  color: isSelected
                                      ? colorScheme.primary
                                      : colorScheme.onSurfaceVariant,
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Text(
                                    item.label,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      fontWeight: isSelected
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                      color: isSelected
                                          ? colorScheme.primary
                                          : colorScheme.onSurface,
                                    ),
                                  ),
                                ),
                                if (isSelected)
                                  Container(
                                    width: 6,
                                    height: 6,
                                    decoration: BoxDecoration(
                                      color: colorScheme.primary,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),

        // Logout Button
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.all(12),
          child: SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _confirmLogout,
              icon: Icon(
                Icons.logout_rounded,
                size: 20,
                color: colorScheme.error,
              ),
              label: Text('Logout', style: TextStyle(color: colorScheme.error)),
              style: OutlinedButton.styleFrom(
                side: BorderSide(
                  color: colorScheme.error.withValues(alpha: 0.4),
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final authStore = context.watch<AuthStore>();
    final rbacStore = context.watch<RBACStore>();

    // Reset active portal when the signed-in user changes or logs out.
    final currentUserId = authStore.currentUser?.id;
    if (currentUserId != _lastUserId) {
      _lastUserId = currentUserId;
      _activePortal = null;
    }

    final holdsStudent = _holdsStudentRole(authStore, rbacStore);
    final holdsParentOnly = rbacStore.currentUserRoles.any(
      (r) => r.code == 'parent',
    );
    final hasStaff = _hasStaffDashboardPermissions(rbacStore);
    final eligiblePortals = <ActivePortal>[
      if (hasStaff) ActivePortal.staff,
      if (holdsStudent) ActivePortal.student,
    ];

    final effectivePortal =
        _activePortal != null && eligiblePortals.contains(_activePortal)
        ? _activePortal!
        : (eligiblePortals.isNotEmpty
              ? eligiblePortals.first
              : ActivePortal.staff);

    final staffRoleLabel = _resolvePrimaryStaffRoleName(authStore, rbacStore);
    final activeItems = _getActiveItems(rbacStore);
    final safeIndex = activeItems.isEmpty
        ? 0
        : _selectedIndex.clamp(0, activeItems.length - 1);
    final currentItem = activeItems.isNotEmpty ? activeItems[safeIndex] : null;

    final Widget content;
    if (_isHydrating) {
      final isPortalOnly = (holdsStudent || holdsParentOnly) && !hasStaff;
      content = isPortalOnly
          ? const PortalSkeletonView(key: ValueKey('shell_portal_skeleton'))
          : const DashboardSkeletonView(
              key: ValueKey('shell_dashboard_skeleton'),
            );
    } else if (effectivePortal == ActivePortal.student && holdsStudent) {
      content = StudentSelfViewContent(
        key: const ValueKey('shell_student_portal'),
        availablePortals: eligiblePortals,
        activePortal: effectivePortal,
        onSwitchPortal: _switchPortal,
        staffRoleLabel: staffRoleLabel,
      );
    } else {
      content = KeyedSubtree(
        key: const ValueKey('shell_staff_dashboard'),
        child: _buildStaffShell(
          context: context,
          activeItems: activeItems,
          safeIndex: safeIndex,
          currentItem: currentItem,
          eligiblePortals: eligiblePortals,
          effectivePortal: effectivePortal,
          staffRoleLabel: staffRoleLabel,
        ),
      );
    }

    return AnimatedSwitcher(duration: kSkeletonFadeDuration, child: content);
  }

  Widget _buildStaffShell({
    required BuildContext context,
    required List<_MenuItem> activeItems,
    required int safeIndex,
    required _MenuItem? currentItem,
    required List<ActivePortal> eligiblePortals,
    required ActivePortal effectivePortal,
    required String staffRoleLabel,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= _kBreakpoint;
        final isMobile = AppResponsive.isMobileWidth(constraints.maxWidth);
        final giltLogoPath = theme.brightness == Brightness.dark
            ? 'assets/images/header_logo_horizontal_white_transparent.png'
            : 'assets/images/header_logo_horizontal_brown_transparent.png';
        final double logoHeight = isMobile ? 42 : 54;
        final double dividerGap = isMobile ? 10 : 14;

        final appBarLogos = Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerRight,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.asset(
                    theme.brightness == Brightness.dark
                        ? 'assets/images/TEVTA_Logo_Dark.png'
                        : 'assets/images/TEVTA_Logo.png',
                    height: logoHeight,
                    fit: BoxFit.contain,
                  ),
                ),
              ),
            ),
            SizedBox(width: dividerGap),
            Container(
              width: 1,
              height: logoHeight - 6,
              color: theme.brightness == Brightness.dark
                  ? Colors.white24
                  : Colors.black26,
            ),
            SizedBox(width: dividerGap),
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: Image.asset(
                  giltLogoPath,
                  height: logoHeight,
                  fit: BoxFit.contain,
                ),
              ),
            ),
          ],
        );
        if (isWide) {
          // Desktop / Tablet layout
          return Scaffold(
            appBar: AppBar(
              title: appBarLogos,
              centerTitle: true,
              toolbarHeight: 68,
              automaticallyImplyLeading: false,
              elevation: 0,
              scrolledUnderElevation: 1,
              bottom: PreferredSize(
                preferredSize: const Size.fromHeight(1),
                child: Divider(
                  height: 1,
                  thickness: 1,
                  color: colorScheme.outlineVariant.withValues(alpha: 0.5),
                ),
              ),
              actions: const [
                Padding(
                  padding: EdgeInsets.only(right: 20),
                  child: SyncStatusPill(),
                ),
              ],
            ),
            body: Row(
              children: [
                // Permanent Sidebar
                Container(
                  width: _kSidebarWidth,
                  decoration: BoxDecoration(
                    color: colorScheme.surface,
                    border: Border(
                      right: BorderSide(
                        color: colorScheme.outlineVariant.withValues(
                          alpha: 0.5,
                        ),
                      ),
                    ),
                  ),
                  child: SafeArea(
                    child: _buildSidebarContent(
                      isDrawer: false,
                      items: activeItems,
                      safeIndex: safeIndex,
                      eligiblePortals: eligiblePortals,
                      activePortal: effectivePortal,
                      staffRoleLabel: staffRoleLabel,
                    ),
                  ),
                ),
                // Main Content Area
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 250),
                    child: KeyedSubtree(
                      key: ValueKey(
                        '${currentItem?.id ?? 'default'}_${_preselectedClassId ?? ''}_${_preselectedSubjectId ?? ''}',
                      ),
                      child: currentItem != null
                          ? currentItem.builder()
                          : _buildNoModulesView(theme, colorScheme),
                    ),
                  ),
                ),
              ],
            ),
          );
        }

        // Mobile drawer layout
        return Scaffold(
          appBar: AppBar(
            centerTitle: true,
            toolbarHeight: 68,
            title: appBarLogos,
            elevation: 0,
            scrolledUnderElevation: 1,
            actions: const [
              Padding(
                padding: EdgeInsets.only(right: 12),
                child: SyncStatusPill(),
              ),
            ],

            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(1),
              child: Divider(
                height: 1,
                thickness: 1,
                color: colorScheme.outlineVariant.withValues(alpha: 0.5),
              ),
            ),
          ),
          drawer: SizedBox(
            width: _kSidebarWidth,
            child: Drawer(
              child: SafeArea(
                child: _buildSidebarContent(
                  isDrawer: true,
                  items: activeItems,
                  safeIndex: safeIndex,
                  eligiblePortals: eligiblePortals,
                  activePortal: effectivePortal,
                  staffRoleLabel: staffRoleLabel,
                ),
              ),
            ),
          ),
          body: AnimatedSwitcher(
            duration: const Duration(milliseconds: 250),
            child: KeyedSubtree(
              key: ValueKey(
                '${currentItem?.id ?? 'default'}_${_preselectedClassId ?? ''}_${_preselectedSubjectId ?? ''}',
              ),
              child: currentItem != null
                  ? currentItem.builder()
                  : _buildNoModulesView(theme, colorScheme),
            ),
          ),
        );
      },
    );
  }
}

/// Menu item descriptor with dynamic widget builder and RBAC permission checks.
class _MenuItem {
  const _MenuItem({
    required this.id,
    required this.icon,
    required this.label,
    required this.builder,
    this.permission,
    this.permissionCheck,
  });

  final String id;
  final IconData icon;
  final String label;
  final Widget Function() builder;
  final String? permission;
  final bool Function(RBACStore rbacStore)? permissionCheck;

  bool isPermitted(RBACStore rbacStore) {
    if (permissionCheck != null) {
      return permissionCheck!(rbacStore);
    }
    if (permission != null) {
      return rbacStore.hasPermission(permission!);
    }
    return true;
  }
}
