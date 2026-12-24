import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/models/permission.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/state/auth_store.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/state/rbac_store.dart';

/// View modes available in the staff timetable screen.
enum TimetableViewMode {
  live,
  mySchedule,
  byClass,
  byTeacher,
  room,
}

/// Pure, role-adaptive configuration resolved for the staff timetable view.
///
/// Use [TimetableViewConfig.resolve] to derive the preset from the current
/// authentication, RBAC, permission, and institute state without requiring a
/// `BuildContext`.
class TimetableViewConfig {
  const TimetableViewConfig({
    required this.defaultMode,
    required this.allowedModes,
    required this.linkedTeacher,
    required this.scopedDepartmentIds,
    required this.defaultLabsOnly,
    required this.canManageAny,
    required this.showQuickAttendance,
    required this._canManageDepartmentFn,
  });

  /// Initial mode selected when the staff timetable opens.
  final TimetableViewMode defaultMode;

  /// Modes the user may switch between (never empty for users with
  /// `timetable.view`).
  final List<TimetableViewMode> allowedModes;

  /// Active, non-deleted [Teacher] record linked to the signed-in user
  /// (`userId == currentUser.id`), or `null` when none exists.
  final Teacher? linkedTeacher;

  /// `null` for institute-wide roles; otherwise the user's assigned department
  /// IDs (possibly empty if no department has been assigned yet).
  final Set<String>? scopedDepartmentIds;

  /// Whether the room view should default to labs only (`true` for
  /// `lab_in_charge`, `false` otherwise).
  final bool defaultLabsOnly;

  /// `true` when the user is authenticated and holds `timetable.manage`
  /// globally or on at least one assigned department.
  final bool canManageAny;

  /// `true` when [linkedTeacher] is present and the user holds
  /// `attendance.mark` or `attendance.view`.
  final bool showQuickAttendance;

  final bool Function(String? departmentId) _canManageDepartmentFn;

  /// Whether the timetable view is restricted to specific departments.
  bool get isDepartmentScoped => scopedDepartmentIds != null;

  /// Whether the current user may manage timetable slots for [departmentId].
  bool canManageDepartment(String? departmentId) =>
      _canManageDepartmentFn(departmentId);

  /// Whether the current user may manage timetable slots for [cls].
  bool canManageClass(SchoolClass cls) =>
      _canManageDepartmentFn(cls.departmentId);

  /// Resolves the staff timetable preset from current app stores and RBAC
  /// state.
  factory TimetableViewConfig.resolve({
    required AuthStore authStore,
    required RBACStore rbacStore,
    required PermissionService permissionService,
    required InstituteStore instituteStore,
  }) {
    final currentUser = authStore.currentUser;
    final userId = currentUser?.id ??
        rbacStore.currentUserId ??
        permissionService.currentUserId;

    final isAuthenticated = currentUser != null &&
        rbacStore.isAuthenticated &&
        rbacStore.isLoaded &&
        !rbacStore.isSuspended &&
        (userId != null && !permissionService.isUserSuspended(userId));

    // Resolve active, non-deleted roles from RBACStore first, falling back to
    // PermissionService when RBACStore's role list was not separately seeded.
    final List<Role> activeRoles;
    if (rbacStore.currentUserRoles.isNotEmpty) {
      activeRoles =
          rbacStore.currentUserRoles.where((r) => !r.isDeleted).toList();
    } else if (userId != null) {
      activeRoles = permissionService
          .roleIdsForUser(userId)
          .map(
            (id) =>
                permissionService.roleById(id) ??
                permissionService.roleByCode(id),
          )
          .whereType<Role>()
          .where((r) => !r.isDeleted)
          .toList();
    } else {
      activeRoles = const <Role>[];
    }

    final roleCodes = activeRoles.map((r) => r.code).toSet();

    final isInstituteWide = activeRoles.any(
      (r) => r.isInstituteWide || Role.isCodeInstituteWide(r.code),
    );

    final Set<String>? scopedDepartmentIds = isInstituteWide
        ? null
        : Set<String>.unmodifiable(
            userId == null
                ? const <String>{}
                : permissionService.departmentIdsForUser(userId),
          );

    Teacher? linkedTeacher;
    if (currentUser != null) {
      for (final teacher in instituteStore.teachers) {
        if (!teacher.isDeleted &&
            teacher.isActive &&
            teacher.userId == currentUser.id) {
          linkedTeacher = teacher;
          break;
        }
      }
    }

    bool canManageDepartment(String? departmentId) {
      if (!isAuthenticated) return false;
      if (isInstituteWide) {
        return permissionService.hasPermission(
          PermissionCodes.timetableManage,
          userId: userId,
        );
      }
      if (departmentId == null || departmentId.isEmpty) {
        return false;
      }
      return permissionService.hasPermission(
        PermissionCodes.timetableManage,
        userId: userId,
        departmentId: departmentId,
      );
    }

    final canManageAny = isAuthenticated &&
        (isInstituteWide
            ? permissionService.hasPermission(
                PermissionCodes.timetableManage,
                userId: userId,
              )
            : (scopedDepartmentIds != null &&
                scopedDepartmentIds.any(
                  (deptId) => permissionService.hasPermission(
                    PermissionCodes.timetableManage,
                    userId: userId,
                    departmentId: deptId,
                  ),
                )));

    final showQuickAttendance = isAuthenticated &&
        linkedTeacher != null &&
        permissionService.hasAnyPermission(
          const <String>[
            PermissionCodes.attendanceMark,
            PermissionCodes.attendanceView,
          ],
          userId: userId,
        );

    final hasLinkedTeacher = linkedTeacher != null;

    // 1. Institute-wide roles (super_admin, admin, principal, vice_principal,
    //    or institute-wide custom role).
    if (isInstituteWide) {
      return TimetableViewConfig(
        defaultMode: TimetableViewMode.live,
        allowedModes: List<TimetableViewMode>.unmodifiable([
          if (hasLinkedTeacher) TimetableViewMode.mySchedule,
          TimetableViewMode.live,
          TimetableViewMode.byClass,
          TimetableViewMode.byTeacher,
          TimetableViewMode.room,
        ]),
        linkedTeacher: linkedTeacher,
        scopedDepartmentIds: null,
        defaultLabsOnly: false,
        canManageAny: canManageAny,
        showQuickAttendance: showQuickAttendance,
        canManageDepartmentFn: canManageDepartment,
      );
    }

    // 2. HOD or department-scoped custom role with timetable.manage.
    //    Higher-privilege preset wins over teacher/lab presets while keeping
    //    mySchedule first when a linked Teacher record exists.
    if (roleCodes.contains('hod') || canManageAny) {
      return TimetableViewConfig(
        defaultMode: TimetableViewMode.byClass,
        allowedModes: List<TimetableViewMode>.unmodifiable([
          if (hasLinkedTeacher) TimetableViewMode.mySchedule,
          TimetableViewMode.byClass,
          TimetableViewMode.byTeacher,
          TimetableViewMode.room,
        ]),
        linkedTeacher: linkedTeacher,
        scopedDepartmentIds: scopedDepartmentIds,
        defaultLabsOnly: false,
        canManageAny: canManageAny,
        showQuickAttendance: showQuickAttendance,
        canManageDepartmentFn: canManageDepartment,
      );
    }

    // 3. Lab In-Charge.
    if (roleCodes.contains('lab_in_charge')) {
      return TimetableViewConfig(
        defaultMode: TimetableViewMode.room,
        allowedModes: List<TimetableViewMode>.unmodifiable([
          if (hasLinkedTeacher) TimetableViewMode.mySchedule,
          TimetableViewMode.room,
          TimetableViewMode.live,
          TimetableViewMode.byClass,
        ]),
        linkedTeacher: linkedTeacher,
        scopedDepartmentIds: scopedDepartmentIds,
        defaultLabsOnly: true,
        canManageAny: canManageAny,
        showQuickAttendance: showQuickAttendance,
        canManageDepartmentFn: canManageDepartment,
      );
    }

    // 4. Teacher (or any non-manager user with a linked Teacher record).
    if (hasLinkedTeacher) {
      return TimetableViewConfig(
        defaultMode: TimetableViewMode.mySchedule,
        allowedModes: List<TimetableViewMode>.unmodifiable(const [
          TimetableViewMode.mySchedule,
          TimetableViewMode.byClass,
          TimetableViewMode.room,
        ]),
        linkedTeacher: linkedTeacher,
        scopedDepartmentIds: scopedDepartmentIds,
        defaultLabsOnly: false,
        canManageAny: canManageAny,
        showQuickAttendance: showQuickAttendance,
        canManageDepartmentFn: canManageDepartment,
      );
    }

    // 5. Fallback for unlinked teacher accounts and read-only department-scoped
    //    staff (assistant, accountant, or read-only custom role).
    return TimetableViewConfig(
      defaultMode: TimetableViewMode.byClass,
      allowedModes: List<TimetableViewMode>.unmodifiable(const [
        TimetableViewMode.byClass,
        TimetableViewMode.byTeacher,
        TimetableViewMode.room,
      ]),
      linkedTeacher: null,
      scopedDepartmentIds: scopedDepartmentIds,
      defaultLabsOnly: false,
      canManageAny: canManageAny,
      showQuickAttendance: false,
      canManageDepartmentFn: canManageDepartment,
    );
  }
}
