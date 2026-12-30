import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/models/attendance_record.dart';
import 'package:attendance_app/core/models/attendance_read_scope.dart';
import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/models/leave_request.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/models/scheduled_test.dart';
import 'package:attendance_app/core/models/timetable_slot.dart';
import 'package:attendance_app/core/repositories/attendance_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';

/// Effective authorization scope passed into [LiveOverviewCalculator],
/// [LiveOverviewReportDrawer], and `ReportsContent`.
///
/// Enforces fail-closed defaults: unauthenticated, suspended, unlinked teacher,
/// or department-scoped users with zero assigned departments resolve to
/// [isDenied] = `true` and receive 0 counts / empty lists.
class LiveOverviewScope {
  const LiveOverviewScope({
    this.isInstituteWide = false,
    this.isDenied = false,
    this.isRegularTeacher = false,
    this.departmentIds = const {},
    this.teacherId,
    this.allowedClassIds = const {},
    this.allowedSubjectIds = const {},
  });

  final bool isInstituteWide;
  final bool isDenied;
  final bool isRegularTeacher;
  final Set<String> departmentIds;
  final String? teacherId;
  final Set<String> allowedClassIds;
  final Set<String> allowedSubjectIds;

  bool get isDepartmentScoped =>
      !isInstituteWide &&
      !isDenied &&
      !isRegularTeacher &&
      departmentIds.isNotEmpty;

  static const LiveOverviewScope unrestricted = LiveOverviewScope(
    isInstituteWide: true,
  );

  static const LiveOverviewScope denied = LiveOverviewScope(isDenied: true);

  /// Resolves the caller's effective scope from [PermissionService], optional
  /// [RBACStore] overrides, and loaded directory models.
  factory LiveOverviewScope.resolve({
    required String? userId,
    required List<SchoolClass> classes,
    required List<Subject> subjects,
    Teacher? linkedTeacher,
    List<TimetableSlot> timetableSlots = const [],
    List<Role>? userRolesOverride,
    Iterable<String>? departmentIdsOverride,
    Set<String>? precomputedAllowedClassIds,
    Set<String>? precomputedAllowedSubjectIds,
  }) {
    if (userId == null ||
        userId.isEmpty ||
        PermissionService.instance.isUserSuspended(userId)) {
      return LiveOverviewScope.denied;
    }

    final roles = (userRolesOverride != null && userRolesOverride.isNotEmpty)
        ? userRolesOverride.where((r) => !r.isDeleted).toList()
        : PermissionService.instance
              .roleIdsForUser(userId)
              .map(
                (id) =>
                    PermissionService.instance.roleById(id) ??
                    PermissionService.instance.roleByCode(id),
              )
              .whereType<Role>()
              .where((r) => !r.isDeleted)
              .toList();

    if (roles.isEmpty) {
      return LiveOverviewScope.denied;
    }

    final hasInstituteWide =
        PermissionService.instance.isSuperAdmin(userId: userId) ||
        roles.any((r) => r.isInstituteWide || Role.isCodeInstituteWide(r.code));
    if (hasInstituteWide) {
      return LiveOverviewScope.unrestricted;
    }

    final hasDeptScopedRole = roles.any((r) => r.code == 'hod' || r.isCustom);
    if (hasDeptScopedRole) {
      final depts =
          (departmentIdsOverride != null && departmentIdsOverride.isNotEmpty)
          ? departmentIdsOverride.where((d) => d.isNotEmpty).toSet()
          : PermissionService.instance
                .departmentIdsForUser(userId)
                .where((d) => d.isNotEmpty)
                .toSet();
      if (depts.isEmpty) {
        return LiveOverviewScope.denied;
      }

      final deptClassIds = classes
          .where((c) => !c.isDeleted && depts.contains(c.departmentId))
          .map((c) => c.id)
          .toSet();
      final deptSubjectIds = subjects
          .where((s) => !s.isDeleted && depts.contains(s.departmentId))
          .map((s) => s.id)
          .toSet();

      return LiveOverviewScope(
        departmentIds: depts,
        teacherId: linkedTeacher?.id,
        allowedClassIds: deptClassIds,
        allowedSubjectIds: deptSubjectIds,
      );
    }

    // Regular teacher: require a linked Teacher record (fail closed if unlinked).
    final hasTeacherRole = roles.any((r) => r.code == 'teacher');
    if (hasTeacherRole) {
      if (linkedTeacher == null || linkedTeacher.id.isEmpty) {
        return LiveOverviewScope.denied;
      }
      final tid = linkedTeacher.id;
      final classIds = <String>{
        if (precomputedAllowedClassIds != null)
          ...precomputedAllowedClassIds.where(
            (id) => id.isNotEmpty && id != AttendanceRepository.deniedScopeId,
          ),
      };
      final subjectIds = <String>{
        if (precomputedAllowedSubjectIds != null)
          ...precomputedAllowedSubjectIds.where(
            (id) => id.isNotEmpty && id != AttendanceRepository.deniedScopeId,
          ),
      };

      for (final s in subjects) {
        if (!s.isDeleted && s.teacherId == tid) {
          subjectIds.add(s.id);
          if (s.classId.isNotEmpty) classIds.add(s.classId);
        }
      }
      for (final slot in timetableSlots) {
        if (!slot.isDeleted && slot.teacherId == tid) {
          if (slot.classId.isNotEmpty) classIds.add(slot.classId);
          if (slot.subjectId.isNotEmpty) subjectIds.add(slot.subjectId);
        }
      }

      return LiveOverviewScope(
        isRegularTeacher: true,
        teacherId: tid,
        allowedClassIds: classIds,
        allowedSubjectIds: subjectIds,
      );
    }

    return LiveOverviewScope.denied;
  }

  /// Whether [deptId] is allowed under this scope.
  bool allowsDepartment(String? deptId) {
    if (isDenied) return false;
    if (isInstituteWide) return true;
    if (deptId == null || deptId.isEmpty) return false;
    if (isDepartmentScoped) return departmentIds.contains(deptId);
    return false;
  }

  /// Whether a class (with optional [deptId]) is allowed under this scope.
  bool allowsClass(String? classId, {String? departmentId}) {
    if (isDenied) return false;
    if (isInstituteWide) return true;
    if (isDepartmentScoped) {
      return departmentId != null &&
          departmentId.isNotEmpty &&
          departmentIds.contains(departmentId);
    }
    if (isRegularTeacher) {
      return classId != null &&
          classId.isNotEmpty &&
          allowedClassIds.contains(classId);
    }
    return false;
  }

  /// Whether a subject (with optional [classId] and [departmentId]) is allowed.
  bool allowsSubject(
    String? subjectId, {
    String? classId,
    String? departmentId,
  }) {
    if (isDenied) return false;
    if (isInstituteWide) return true;
    if (isDepartmentScoped) {
      return departmentId != null &&
          departmentId.isNotEmpty &&
          departmentIds.contains(departmentId);
    }
    if (isRegularTeacher) {
      return subjectId != null &&
          subjectId.isNotEmpty &&
          allowedSubjectIds.contains(subjectId);
    }
    return false;
  }

  /// Whether a student row (with [classId] and [departmentId]) is allowed.
  bool allowsStudent({String? classId, String? departmentId}) {
    if (isDenied) return false;
    if (isInstituteWide) return true;
    if (isDepartmentScoped) {
      return departmentId != null &&
          departmentId.isNotEmpty &&
          departmentIds.contains(departmentId);
    }
    if (isRegularTeacher) {
      return classId != null &&
          classId.isNotEmpty &&
          allowedClassIds.contains(classId);
    }
    return false;
  }

  /// Whether a timetable [slot] is allowed under this scope.
  bool allowsSlot(TimetableSlot slot, {String? departmentId}) {
    if (isDenied) return false;
    if (isInstituteWide) return true;
    if (isDepartmentScoped) {
      return departmentId != null &&
          departmentId.isNotEmpty &&
          departmentIds.contains(departmentId);
    }
    if (isRegularTeacher) {
      if (teacherId != null && slot.teacherId == teacherId) return true;
      return allowedClassIds.contains(slot.classId) &&
          allowedSubjectIds.contains(slot.subjectId);
    }
    return false;
  }

  /// Whether a scheduled [test] is allowed under this scope.
  bool allowsTest(ScheduledTest test, {String? departmentId}) {
    if (isDenied) return false;
    if (isInstituteWide) return true;
    if (isDepartmentScoped) {
      return departmentId != null &&
          departmentId.isNotEmpty &&
          departmentIds.contains(departmentId);
    }
    if (isRegularTeacher) {
      if (teacherId != null && test.teacherId == teacherId) return true;
      return allowedClassIds.contains(test.classId) &&
          allowedSubjectIds.contains(test.subjectId);
    }
    return false;
  }

  AttendanceReadScope toAttendanceReadScope() => AttendanceReadScope(
    isInstituteWide: isInstituteWide,
    isDenied: isDenied,
    isTeacherScoped: isRegularTeacher,
    teacherId: teacherId,
    departmentIds: departmentIds,
    classIds: allowedClassIds,
    subjectIds: allowedSubjectIds,
  );
}

/// Identifies each of the 10 clickable Live Overview KPI cards.
enum LiveOverviewMetricType {
  // Row 1 — Daily Attendance
  presentToday,
  absentToday,
  lateToday,
  onLeaveToday,
  unmarkedSlots,
  // Row 2 — Action Items & Live Academics
  pendingLeaveRequests,
  lowAttendanceAlerts,
  absentFaculty,
  activeLecturesNow,
  pendingTestResults;

  String get title {
    switch (this) {
      case LiveOverviewMetricType.presentToday:
        return 'Present Today';
      case LiveOverviewMetricType.absentToday:
        return 'Absent Today';
      case LiveOverviewMetricType.lateToday:
        return 'Late Today';
      case LiveOverviewMetricType.onLeaveToday:
        return 'On Leave Today';
      case LiveOverviewMetricType.unmarkedSlots:
        return 'Unmarked Slots';
      case LiveOverviewMetricType.pendingLeaveRequests:
        return 'Pending Leave Requests';
      case LiveOverviewMetricType.lowAttendanceAlerts:
        return 'Low Attendance (<75%)';
      case LiveOverviewMetricType.absentFaculty:
        return 'Absent Faculty';
      case LiveOverviewMetricType.activeLecturesNow:
        return 'Active Lectures Now';
      case LiveOverviewMetricType.pendingTestResults:
        return 'Pending Test Results';
    }
  }

  String get emptyMessage {
    switch (this) {
      case LiveOverviewMetricType.presentToday:
        return 'No students marked present today.';
      case LiveOverviewMetricType.absentToday:
        return 'No unexcused absences recorded today.';
      case LiveOverviewMetricType.lateToday:
        return 'No late arrivals recorded today.';
      case LiveOverviewMetricType.onLeaveToday:
        return 'No students or faculty on approved leave today.';
      case LiveOverviewMetricType.unmarkedSlots:
        return 'All scheduled slots for today are marked.';
      case LiveOverviewMetricType.pendingLeaveRequests:
        return 'No pending leave requests awaiting review.';
      case LiveOverviewMetricType.lowAttendanceAlerts:
        return 'No students are currently below the 75% threshold.';
      case LiveOverviewMetricType.absentFaculty:
        return 'No scheduled faculty are on approved leave today.';
      case LiveOverviewMetricType.activeLecturesNow:
        return 'No lectures are currently in session.';
      case LiveOverviewMetricType.pendingTestResults:
        return 'All past scheduled tests have published results.';
    }
  }

  IconData get icon {
    switch (this) {
      case LiveOverviewMetricType.presentToday:
        return Icons.check_circle_rounded;
      case LiveOverviewMetricType.absentToday:
        return Icons.cancel_rounded;
      case LiveOverviewMetricType.lateToday:
        return Icons.schedule_rounded;
      case LiveOverviewMetricType.onLeaveToday:
        return Icons.event_busy_rounded;
      case LiveOverviewMetricType.unmarkedSlots:
        return Icons.pending_actions_rounded;
      case LiveOverviewMetricType.pendingLeaveRequests:
        return Icons.mark_email_unread_rounded;
      case LiveOverviewMetricType.lowAttendanceAlerts:
        return Icons.warning_amber_rounded;
      case LiveOverviewMetricType.absentFaculty:
        return Icons.person_off_rounded;
      case LiveOverviewMetricType.activeLecturesNow:
        return Icons.live_tv_rounded;
      case LiveOverviewMetricType.pendingTestResults:
        return Icons.grading_rounded;
    }
  }

  Color accentColor(ColorScheme colorScheme) {
    switch (this) {
      case LiveOverviewMetricType.presentToday:
        return const Color(0xFF22C55E);
      case LiveOverviewMetricType.absentToday:
        return const Color(0xFFEF4444);
      case LiveOverviewMetricType.lateToday:
        return const Color(0xFFF59E0B);
      case LiveOverviewMetricType.onLeaveToday:
        return const Color(0xFF38BDF8);
      case LiveOverviewMetricType.unmarkedSlots:
        return const Color(0xFFF97316);
      case LiveOverviewMetricType.pendingLeaveRequests:
        return const Color(0xFFA855F7);
      case LiveOverviewMetricType.lowAttendanceAlerts:
        return const Color(0xFFF43F5E);
      case LiveOverviewMetricType.absentFaculty:
        return const Color(0xFFEC4899);
      case LiveOverviewMetricType.activeLecturesNow:
        return colorScheme.primary;
      case LiveOverviewMetricType.pendingTestResults:
        return const Color(0xFF14B8A6);
    }
  }
}

/// Summary descriptor for one KPI card on the Live Overview grid.
class LiveOverviewMetric {
  const LiveOverviewMetric({
    required this.type,
    required this.count,
    required this.subtext,
    this.badgeText,
  });

  final LiveOverviewMetricType type;
  final int count;
  final String subtext;
  final String? badgeText;
}

/// Row model for Present / Absent / Late Today report drawers.
class AttendanceCardRow {
  const AttendanceCardRow({
    required this.studentId,
    required this.studentName,
    required this.rollNumber,
    required this.className,
    required this.departmentId,
    required this.departmentName,
    required this.subjectLabel,
    required this.status,
    this.checkInTime,
    this.minutesLate,
  });

  final String studentId;
  final String studentName;
  final String rollNumber;
  final String className;
  final String? departmentId;
  final String departmentName;
  final String subjectLabel;
  final AttendanceStatus status;
  final DateTime? checkInTime;
  final int? minutesLate;

  String get formattedCheckIn => checkInTime != null
      ? DateFormat('h:mm a').format(checkInTime!.toLocal())
      : '—';

  bool matchesQuery(String query) {
    final q = query.toLowerCase();
    return studentName.toLowerCase().contains(q) ||
        rollNumber.toLowerCase().contains(q) ||
        className.toLowerCase().contains(q) ||
        subjectLabel.toLowerCase().contains(q) ||
        departmentName.toLowerCase().contains(q);
  }
}

/// Row model for On Leave Today & Pending Leave Requests report drawers.
class LeaveCardRow {
  const LeaveCardRow({
    required this.request,
    required this.roleLabel,
    required this.departmentId,
    required this.departmentName,
  });

  final LeaveRequest request;
  final String roleLabel;
  final String? departmentId;
  final String departmentName;

  bool get hasAttachment =>
      request.attachmentUrl != null && request.attachmentUrl!.trim().isNotEmpty;

  bool matchesQuery(String query) {
    final q = query.toLowerCase();
    return request.requesterName.toLowerCase().contains(q) ||
        request.leaveType.toLowerCase().contains(q) ||
        request.reason.toLowerCase().contains(q) ||
        roleLabel.toLowerCase().contains(q) ||
        departmentName.toLowerCase().contains(q);
  }
}

/// Row model for Unmarked Slots, Absent Faculty, & Active Lectures Now drawers.
class SlotCardRow {
  const SlotCardRow({
    required this.slot,
    required this.className,
    required this.subjectName,
    required this.teacherName,
    required this.departmentId,
    required this.departmentName,
    required this.isMarked,
    this.isTeacherOnLeave = false,
  });

  final TimetableSlot slot;
  final String className;
  final String subjectName;
  final String teacherName;
  final String? departmentId;
  final String departmentName;
  final bool isMarked;
  final bool isTeacherOnLeave;

  String get timeRange =>
      '${slot.formattedStartTime} – ${slot.formattedEndTime}';

  bool matchesQuery(String query) {
    final q = query.toLowerCase();
    return className.toLowerCase().contains(q) ||
        subjectName.toLowerCase().contains(q) ||
        teacherName.toLowerCase().contains(q) ||
        slot.roomName.toLowerCase().contains(q) ||
        departmentName.toLowerCase().contains(q) ||
        'period ${slot.periodSlot}'.contains(q);
  }
}

/// Row model for Low Attendance Alerts report drawer.
class LowAttendanceRow {
  const LowAttendanceRow({
    required this.studentId,
    required this.studentName,
    required this.rollNumber,
    required this.className,
    required this.departmentId,
    required this.departmentName,
    required this.totalSessions,
    required this.attendedSessions,
    required this.attendanceRate,
  });

  final String studentId;
  final String studentName;
  final String rollNumber;
  final String className;
  final String? departmentId;
  final String departmentName;
  final int totalSessions;
  final int attendedSessions;
  final double attendanceRate;

  int get missedSessions =>
      totalSessions > attendedSessions ? totalSessions - attendedSessions : 0;

  bool matchesQuery(String query) {
    final q = query.toLowerCase();
    return studentName.toLowerCase().contains(q) ||
        rollNumber.toLowerCase().contains(q) ||
        className.toLowerCase().contains(q) ||
        departmentName.toLowerCase().contains(q);
  }
}

/// Row model for Pending Test Results report drawer.
class PendingTestRow {
  const PendingTestRow({
    required this.testWithTopics,
    required this.className,
    required this.subjectName,
    required this.teacherName,
    required this.departmentId,
    required this.departmentName,
  });

  final ScheduledTestWithTopics testWithTopics;
  final String className;
  final String subjectName;
  final String teacherName;
  final String? departmentId;
  final String departmentName;

  ScheduledTest get test => testWithTopics.test;

  bool matchesQuery(String query) {
    final q = query.toLowerCase();
    return test.title.toLowerCase().contains(q) ||
        test.testType.label.toLowerCase().contains(q) ||
        subjectName.toLowerCase().contains(q) ||
        className.toLowerCase().contains(q) ||
        teacherName.toLowerCase().contains(q) ||
        departmentName.toLowerCase().contains(q);
  }
}

/// Complete computed snapshot powering all 10 Live Overview KPI cards and
/// their interactive report drawers.
class LiveOverviewSnapshot {
  const LiveOverviewSnapshot({
    required this.generatedAt,
    required this.metrics,
    required this.presentRows,
    required this.absentRows,
    required this.lateRows,
    required this.onLeaveRows,
    required this.unmarkedSlotRows,
    required this.pendingLeaveRows,
    required this.lowAttendanceRows,
    required this.absentFacultyRows,
    required this.activeLectureRows,
    required this.pendingTestRows,
    this.scope = LiveOverviewScope.denied,
  });

  final DateTime generatedAt;
  final List<LiveOverviewMetric> metrics;
  final List<AttendanceCardRow> presentRows;
  final List<AttendanceCardRow> absentRows;
  final List<AttendanceCardRow> lateRows;
  final List<LeaveCardRow> onLeaveRows;
  final List<SlotCardRow> unmarkedSlotRows;
  final List<LeaveCardRow> pendingLeaveRows;
  final List<LowAttendanceRow> lowAttendanceRows;
  final List<SlotCardRow> absentFacultyRows;
  final List<SlotCardRow> activeLectureRows;
  final List<PendingTestRow> pendingTestRows;
  final LiveOverviewScope scope;

  factory LiveOverviewSnapshot.empty({
    DateTime? now,
    LiveOverviewScope scope = LiveOverviewScope.denied,
  }) {
    final ts = now ?? DateTime.now();
    return LiveOverviewSnapshot(
      generatedAt: ts,
      scope: scope,
      metrics: LiveOverviewMetricType.values
          .where(
            (t) =>
                !(scope.isRegularTeacher &&
                    t == LiveOverviewMetricType.absentFaculty),
          )
          .map(
            (t) => LiveOverviewMetric(
              type: t,
              count: 0,
              subtext: _defaultEmptySubtext(t),
            ),
          )
          .toList(),
      presentRows: const [],
      absentRows: const [],
      lateRows: const [],
      onLeaveRows: const [],
      unmarkedSlotRows: const [],
      pendingLeaveRows: const [],
      lowAttendanceRows: const [],
      absentFacultyRows: const [],
      activeLectureRows: const [],
      pendingTestRows: const [],
    );
  }

  static String _defaultEmptySubtext(LiveOverviewMetricType type) {
    switch (type) {
      case LiveOverviewMetricType.presentToday:
      case LiveOverviewMetricType.absentToday:
      case LiveOverviewMetricType.lateToday:
        return 'No records today';
      case LiveOverviewMetricType.onLeaveToday:
        return 'All active today';
      case LiveOverviewMetricType.unmarkedSlots:
        return 'All marked';
      case LiveOverviewMetricType.pendingLeaveRequests:
        return 'All caught up';
      case LiveOverviewMetricType.lowAttendanceAlerts:
        return 'None below 75%';
      case LiveOverviewMetricType.absentFaculty:
        return 'No substitutions';
      case LiveOverviewMetricType.activeLecturesNow:
        return 'None in session';
      case LiveOverviewMetricType.pendingTestResults:
        return 'All published';
    }
  }
}

/// Pure calculator that derives [LiveOverviewSnapshot] from existing store
/// snapshots without mutating any state or issuing database calls.
class LiveOverviewCalculator {
  LiveOverviewCalculator._();

  static const double lowAttendanceThreshold = 75.0;

  static LiveOverviewSnapshot compute({
    required DateTime now,
    required List<AttendanceRecord> todayRecords,
    required Map<String, dynamic> todayOverview,
    required List<LeaveRequest> leaveRequests,
    required List<TimetableSlot> todaySlots,
    required List<ScheduledTestWithTopics> scheduledTests,
    required Set<String> testIdsWithResults,
    required List<Map<String, dynamic>> studentSummaries,
    required List<SchoolClass> classes,
    required List<Subject> subjects,
    required List<Teacher> teachers,
    required List<Student> students,
    required List<Department> departments,
    LiveOverviewScope scope = LiveOverviewScope.denied,
    Set<String> markedSlotSessionKeys = const {},
  }) {
    if (scope.isDenied) {
      return LiveOverviewSnapshot.empty(now: now, scope: scope);
    }

    final todayDate = DateTime(now.year, now.month, now.day);
    final todayIso = _isoDate(todayDate);
    final currentMinutes = now.hour * 60 + now.minute;

    final classById = {for (final c in classes) c.id: c};
    final subjectById = {for (final s in subjects) s.id: s};
    final teacherById = {for (final t in teachers) t.id: t};
    final studentById = {for (final s in students) s.id: s};
    final deptById = {for (final d in departments) d.id: d};

    String resolveDeptName(String? deptId) {
      if (deptId == null || deptId.isEmpty) return 'General';
      final dept = deptById[deptId];
      if (dept == null) return 'General';
      return dept.name.isNotEmpty ? dept.name : dept.code;
    }

    String resolveClassName(String? classId) {
      if (classId == null || classId.isEmpty) return 'Unassigned';
      return classById[classId]?.displayName ?? 'Unassigned';
    }

    String resolveSubjectName(String? subjectId) {
      if (subjectId == null || subjectId.isEmpty) return 'General Session';
      final sub = subjectById[subjectId];
      if (sub == null) return 'General Session';
      return sub.code.isNotEmpty ? '${sub.name} (${sub.code})' : sub.name;
    }

    String resolveTeacherName(String? teacherId) {
      if (teacherId == null || teacherId.isEmpty) return 'Unassigned';
      return teacherById[teacherId]?.name ?? 'Unassigned';
    }

    bool allowsLeave({
      required LeaveRequest leave,
      required String? deptId,
      required String? classId,
      required Teacher? matchedTeacher,
    }) {
      if (scope.isInstituteWide) return true;
      if (scope.isDepartmentScoped) {
        return deptId != null &&
            deptId.isNotEmpty &&
            scope.departmentIds.contains(deptId);
      }
      if (scope.isRegularTeacher) {
        if (leave.studentId != null && leave.studentId!.isNotEmpty) {
          return classId != null && scope.allowedClassIds.contains(classId);
        }
        return scope.teacherId != null &&
            matchedTeacher != null &&
            matchedTeacher.id == scope.teacherId;
      }
      return false;
    }

    // -------------------------------------------------------------------------
    // Leaves: On Leave Today & Pending Leave Requests
    // -------------------------------------------------------------------------
    final approvedTodayLeaves = leaveRequests.where((r) {
      if (r.isDeleted || r.status != LeaveStatus.approved) return false;
      final start = DateTime(
        r.startDate.year,
        r.startDate.month,
        r.startDate.day,
      );
      final end = DateTime(r.endDate.year, r.endDate.month, r.endDate.day);
      return !todayDate.isBefore(start) && !todayDate.isAfter(end);
    }).toList();

    final onLeaveStudentIds = <String>{};
    final onLeaveNamesLower = <String>{};
    final onLeaveRows = <LeaveCardRow>[];

    for (final leave in approvedTodayLeaves) {
      String roleLabel = 'Faculty / Staff';
      String? deptId;
      String? classId;
      Teacher? matchedTeacher;

      if (leave.studentId != null && leave.studentId!.isNotEmpty) {
        roleLabel = 'Student';
        final st = studentById[leave.studentId!];
        classId = st?.classId;
        deptId = st?.departmentId ?? classById[st?.classId]?.departmentId;
      } else {
        final nameKey = leave.requesterName.trim().toLowerCase();
        matchedTeacher = teachers
            .where(
              (t) => !t.isDeleted && t.name.trim().toLowerCase() == nameKey,
            )
            .firstOrNull;
        if (matchedTeacher != null) {
          deptId = matchedTeacher.departmentId;
        }
      }

      if (!allowsLeave(
        leave: leave,
        deptId: deptId,
        classId: classId,
        matchedTeacher: matchedTeacher,
      )) {
        continue;
      }

      if (leave.studentId != null && leave.studentId!.isNotEmpty) {
        onLeaveStudentIds.add(leave.studentId!);
      } else {
        final nameKey = leave.requesterName.trim().toLowerCase();
        if (nameKey.isNotEmpty) onLeaveNamesLower.add(nameKey);
      }

      onLeaveRows.add(
        LeaveCardRow(
          request: leave,
          roleLabel: roleLabel,
          departmentId: deptId,
          departmentName: resolveDeptName(deptId),
        ),
      );
    }

    final pendingLeaveRows = <LeaveCardRow>[];
    for (final leave in leaveRequests) {
      if (leave.isDeleted || leave.status != LeaveStatus.pending) continue;
      String roleLabel = 'Faculty / Staff';
      String? deptId;
      String? classId;
      Teacher? matchedTeacher;
      if (leave.studentId != null && leave.studentId!.isNotEmpty) {
        roleLabel = 'Student';
        final st = studentById[leave.studentId!];
        classId = st?.classId;
        deptId = st?.departmentId ?? classById[st?.classId]?.departmentId;
      } else {
        final nameKey = leave.requesterName.trim().toLowerCase();
        matchedTeacher = teachers
            .where(
              (t) => !t.isDeleted && t.name.trim().toLowerCase() == nameKey,
            )
            .firstOrNull;
        deptId = matchedTeacher?.departmentId;
      }
      if (!allowsLeave(
        leave: leave,
        deptId: deptId,
        classId: classId,
        matchedTeacher: matchedTeacher,
      )) {
        continue;
      }
      pendingLeaveRows.add(
        LeaveCardRow(
          request: leave,
          roleLabel: roleLabel,
          departmentId: deptId,
          departmentName: resolveDeptName(deptId),
        ),
      );
    }

    // -------------------------------------------------------------------------
    // Daily Attendance: Present, Absent, Late
    // -------------------------------------------------------------------------
    final presentByStudent = <String, AttendanceCardRow>{};
    final absentByStudent = <String, AttendanceCardRow>{};
    final lateByStudent = <String, AttendanceCardRow>{};
    final markedSessionIds = <String>{};

    for (final record in todayRecords) {
      if (record.isDeleted) continue;
      final st = studentById[record.studentId];
      final classId = record.studentClassId ?? st?.classId;
      final deptId = st?.departmentId ?? classById[classId]?.departmentId;
      if (!scope.allowsStudent(classId: classId, departmentId: deptId)) {
        continue;
      }

      if (record.sessionId != null && record.sessionId!.isNotEmpty) {
        markedSessionIds.add(record.sessionId!);
      }

      int? minutesLate;
      if (record.status == AttendanceStatus.late &&
          record.checkInTime != null) {
        final localIn = record.checkInTime!.toLocal();
        final expectedMinutes =
            AppConstants.lateHour * 60 + AppConstants.lateMinute;
        final actualMinutes = localIn.hour * 60 + localIn.minute;
        final diff = actualMinutes - expectedMinutes;
        minutesLate = diff > 0 ? diff : null;
      }

      final row = AttendanceCardRow(
        studentId: record.studentId,
        studentName: record.studentName ?? st?.name ?? 'Unknown Student',
        rollNumber: record.studentRollNumber ?? st?.rollNumber ?? '—',
        className: resolveClassName(classId),
        departmentId: deptId,
        departmentName: resolveDeptName(deptId),
        subjectLabel: record.sessionId != null
            ? 'Scheduled Class'
            : 'Daily Attendance',
        status: record.status,
        checkInTime: record.checkInTime,
        minutesLate: minutesLate,
      );

      switch (record.status) {
        case AttendanceStatus.present:
          presentByStudent[record.studentId] = row;
          break;
        case AttendanceStatus.absent:
          if (!onLeaveStudentIds.contains(record.studentId)) {
            absentByStudent[record.studentId] = row;
          }
          break;
        case AttendanceStatus.late:
          lateByStudent[record.studentId] = row;
          break;
        case AttendanceStatus.leave:
          break;
      }
    }

    final presentRows = presentByStudent.values.toList()
      ..sort((a, b) => a.studentName.compareTo(b.studentName));
    final absentRows = absentByStudent.values.toList()
      ..sort((a, b) => a.studentName.compareTo(b.studentName));
    final lateRows = lateByStudent.values.toList()
      ..sort((a, b) => (b.minutesLate ?? 0).compareTo(a.minutesLate ?? 0));

    // Fallback counts from todayOverview only when detailed records aren't loaded
    // (and only because todayOverview is itself scoped by AttendanceRepository).
    final fallbackPresent = (todayOverview['present'] as num?)?.toInt() ?? 0;
    final fallbackAbsent = (todayOverview['absent'] as num?)?.toInt() ?? 0;
    final fallbackLate = (todayOverview['late'] as num?)?.toInt() ?? 0;

    final presentCount = todayRecords.isNotEmpty
        ? presentRows.length
        : fallbackPresent;
    final absentCount = todayRecords.isNotEmpty
        ? absentRows.length
        : fallbackAbsent;
    final lateCount = todayRecords.isNotEmpty ? lateRows.length : fallbackLate;

    // -------------------------------------------------------------------------
    // Timetable Slots: Unmarked Slots, Absent Faculty, Active Lectures Now
    // -------------------------------------------------------------------------
    final unmarkedSlotRows = <SlotCardRow>[];
    final absentFacultyRows = <SlotCardRow>[];
    final activeLectureRows = <SlotCardRow>[];
    var scopedSlotCount = 0;

    for (final slot in todaySlots) {
      if (slot.isDeleted) continue;
      final cls = classById[slot.classId];
      final sub = subjectById[slot.subjectId];
      final deptId = cls?.departmentId ?? sub?.departmentId;
      if (!scope.allowsSlot(slot, departmentId: deptId)) {
        continue;
      }
      scopedSlotCount++;

      final teacher = teacherById[slot.teacherId];
      final teacherName = resolveTeacherName(slot.teacherId);
      final teacherNameLower = teacherName.trim().toLowerCase();

      final slotKey = '${slot.classId}|${slot.subjectId}';
      final deterministicSessionId = AttendanceRepository.sessionIdFor(
        academicSessionId: slot.academicSessionId ?? '',
        classId: slot.classId,
        subjectId: slot.subjectId,
        date: todayDate,
      );
      final isMarked =
          markedSlotSessionKeys.contains(slotKey) ||
          markedSessionIds.contains(deterministicSessionId);

      // Never surface cross-department or unresolved teachers labeled 'Unassigned'
      // in the Absent Faculty card.
      final teacherInScope =
          teacher != null &&
          (scope.isInstituteWide ||
              (scope.isDepartmentScoped &&
                  teacher.departmentId != null &&
                  scope.departmentIds.contains(teacher.departmentId)));
      final isTeacherOnLeave =
          !scope.isRegularTeacher &&
          teacherInScope &&
          teacherNameLower != 'unassigned' &&
          onLeaveNamesLower.contains(teacherNameLower);

      final row = SlotCardRow(
        slot: slot,
        className: resolveClassName(slot.classId),
        subjectName: resolveSubjectName(slot.subjectId),
        teacherName: teacherName,
        departmentId: deptId,
        departmentName: resolveDeptName(deptId),
        isMarked: isMarked,
        isTeacherOnLeave: isTeacherOnLeave,
      );

      if (!isMarked) {
        unmarkedSlotRows.add(row);
      }
      if (isTeacherOnLeave) {
        absentFacultyRows.add(row);
      }

      final startMin = _timeToMinutes(slot.startTime);
      final endMin = _timeToMinutes(slot.endTime);
      if (startMin != null &&
          endMin != null &&
          currentMinutes >= startMin &&
          currentMinutes < endMin) {
        activeLectureRows.add(row);
      }
    }

    // -------------------------------------------------------------------------
    // Low Attendance Alerts (< 75%)
    // -------------------------------------------------------------------------
    final lowAttendanceRows = <LowAttendanceRow>[];
    for (final summary in studentSummaries) {
      final totalSessions = (summary['totalSessions'] as num?)?.toInt() ?? 0;
      if (totalSessions <= 0) continue;
      final attendedSessions =
          (summary['attendedSessions'] as num?)?.toInt() ?? 0;
      final rawRate = (summary['attendanceRate'] as num?)?.toDouble();
      final rate = (rawRate != null && rawRate.isFinite)
          ? rawRate
          : (attendedSessions * 100.0 / totalSessions);
      if (rate.isNaN || !rate.isFinite || rate >= lowAttendanceThreshold) {
        continue;
      }
      final classId = summary['class_id']?.toString();
      final deptId =
          summary['department_id']?.toString() ??
          classById[classId]?.departmentId;
      if (!scope.allowsStudent(classId: classId, departmentId: deptId)) {
        continue;
      }
      final className = (summary['className'] as String?)?.isNotEmpty == true
          ? summary['className'] as String
          : resolveClassName(classId);

      lowAttendanceRows.add(
        LowAttendanceRow(
          studentId: summary['studentId']?.toString() ?? '',
          studentName: summary['name']?.toString() ?? 'Unknown Student',
          rollNumber: summary['roll_number']?.toString() ?? '—',
          className: className,
          departmentId: deptId,
          departmentName: resolveDeptName(deptId),
          totalSessions: totalSessions,
          attendedSessions: attendedSessions,
          attendanceRate: rate,
        ),
      );
    }
    lowAttendanceRows.sort(
      (a, b) => a.attendanceRate.compareTo(b.attendanceRate),
    );

    // -------------------------------------------------------------------------
    // Pending Test Results
    // -------------------------------------------------------------------------
    final pendingTestRows = <PendingTestRow>[];
    for (final item in scheduledTests) {
      final test = item.test;
      if (test.isDeleted || test.status == TestStatus.cancelled) continue;
      // Only past or today's scheduled tests are awaiting results.
      if (test.testDate.compareTo(todayIso) > 0) continue;
      if (testIdsWithResults.contains(test.id)) continue;

      final cls = classById[test.classId];
      final sub = subjectById[test.subjectId];
      final deptId = cls?.departmentId ?? sub?.departmentId;
      if (!scope.allowsTest(test, departmentId: deptId)) {
        continue;
      }

      pendingTestRows.add(
        PendingTestRow(
          testWithTopics: item,
          className: resolveClassName(test.classId),
          subjectName: resolveSubjectName(test.subjectId),
          teacherName: resolveTeacherName(test.teacherId),
          departmentId: deptId,
          departmentName: resolveDeptName(deptId),
        ),
      );
    }
    pendingTestRows.sort((a, b) => b.test.testDate.compareTo(a.test.testDate));

    final totalToday = presentCount + absentCount + lateCount;
    final attendanceRateText = totalToday > 0
        ? '${((presentCount + lateCount) * 100.0 / totalToday).toStringAsFixed(0)}%'
        : null;

    final metrics = <LiveOverviewMetric>[
      LiveOverviewMetric(
        type: LiveOverviewMetricType.presentToday,
        count: presentCount,
        subtext: presentCount > 0 ? 'Marked present' : 'No records today',
        badgeText: attendanceRateText,
      ),
      LiveOverviewMetric(
        type: LiveOverviewMetricType.absentToday,
        count: absentCount,
        subtext: absentCount > 0 ? 'Unexcused absences' : 'No absences today',
      ),
      LiveOverviewMetric(
        type: LiveOverviewMetricType.lateToday,
        count: lateCount,
        subtext: lateCount > 0 ? 'Arrived after cutoff' : 'No late arrivals',
      ),
      LiveOverviewMetric(
        type: LiveOverviewMetricType.onLeaveToday,
        count: onLeaveRows.length,
        subtext: onLeaveRows.isNotEmpty
            ? 'Approved leaves active'
            : 'All active today',
      ),
      LiveOverviewMetric(
        type: LiveOverviewMetricType.unmarkedSlots,
        count: unmarkedSlotRows.length,
        subtext: scopedSlotCount == 0
            ? 'No slots today'
            : unmarkedSlotRows.isEmpty
            ? 'All marked'
            : 'Needs attendance',
        badgeText: unmarkedSlotRows.isNotEmpty ? 'ACTION' : null,
      ),
      LiveOverviewMetric(
        type: LiveOverviewMetricType.pendingLeaveRequests,
        count: pendingLeaveRows.length,
        subtext: pendingLeaveRows.isNotEmpty
            ? 'Awaiting approval'
            : 'All caught up',
        badgeText: pendingLeaveRows.isNotEmpty ? 'REVIEW' : null,
      ),
      LiveOverviewMetric(
        type: LiveOverviewMetricType.lowAttendanceAlerts,
        count: lowAttendanceRows.length,
        subtext: lowAttendanceRows.isNotEmpty
            ? 'Below 75% overall'
            : 'None below 75%',
        badgeText: lowAttendanceRows.isNotEmpty ? '< 75%' : null,
      ),
      if (!scope.isRegularTeacher)
        LiveOverviewMetric(
          type: LiveOverviewMetricType.absentFaculty,
          count: absentFacultyRows.length,
          subtext: absentFacultyRows.isNotEmpty
              ? 'Slots need substitute'
              : 'No substitutions',
          badgeText: absentFacultyRows.isNotEmpty ? 'COVER' : null,
        ),
      LiveOverviewMetric(
        type: LiveOverviewMetricType.activeLecturesNow,
        count: activeLectureRows.length,
        subtext: activeLectureRows.isNotEmpty
            ? 'In progress now'
            : 'None in session',
        badgeText: activeLectureRows.isNotEmpty ? 'LIVE' : null,
      ),
      LiveOverviewMetric(
        type: LiveOverviewMetricType.pendingTestResults,
        count: pendingTestRows.length,
        subtext: pendingTestRows.isNotEmpty
            ? 'Results not published'
            : 'All published',
        badgeText: pendingTestRows.isNotEmpty ? 'ENTER' : null,
      ),
    ];

    return LiveOverviewSnapshot(
      generatedAt: now,
      metrics: metrics,
      presentRows: presentRows,
      absentRows: absentRows,
      lateRows: lateRows,
      onLeaveRows: onLeaveRows,
      unmarkedSlotRows: unmarkedSlotRows,
      pendingLeaveRows: pendingLeaveRows,
      lowAttendanceRows: lowAttendanceRows,
      absentFacultyRows: absentFacultyRows,
      activeLectureRows: activeLectureRows,
      pendingTestRows: pendingTestRows,
      scope: scope,
    );
  }

  static String _isoDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  static int? _timeToMinutes(String time) {
    final parts = time.trim().split(':');
    if (parts.length < 2) return null;
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null) return null;
    return h * 60 + m;
  }
}
