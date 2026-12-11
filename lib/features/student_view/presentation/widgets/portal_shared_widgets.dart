import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/models/leave_request.dart';
import 'package:attendance_app/core/models/notice.dart';
import 'package:attendance_app/core/models/scheduled_test.dart';
import 'package:attendance_app/core/models/timetable_slot.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/state/notice_store.dart';
import 'package:attendance_app/core/state/rbac_store.dart';
import 'package:attendance_app/core/state/scheduled_test_store.dart';
import 'package:attendance_app/core/state/syllabus_store.dart';
import 'package:attendance_app/core/state/timetable_store.dart';
import 'package:attendance_app/core/widgets/permission_guard.dart';

/// Threshold below which subject or overall attendance triggers a warning badge.
const double kMinAttendanceThreshold = 75.0;

/// Aggregated attendance statistics for a single subject.
class SubjectAttendanceSummary {
  const SubjectAttendanceSummary({
    required this.subjectName,
    required this.presentCount,
    required this.lateCount,
    required this.absentCount,
    required this.leaveCount,
    required this.totalCount,
  });

  final String subjectName;
  final int presentCount;
  final int lateCount;
  final int absentCount;
  final int leaveCount;
  final int totalCount;

  int get attendedCount => presentCount + lateCount;

  double get percentage =>
      totalCount > 0 ? (attendedCount / totalCount) * 100.0 : 0.0;

  bool get isBelowThreshold =>
      totalCount > 0 && percentage < kMinAttendanceThreshold;
}

/// Computes subject-wise attendance summaries from raw detailed log rows.
///
/// Each row is expected to contain `subject_name` and `status`.
List<SubjectAttendanceSummary> computeSubjectAttendance(
  List<Map<String, dynamic>> logs,
) {
  final grouped = <String, List<String>>{};
  for (final row in logs) {
    final subject = (row['subject_name'] as String?)?.trim();
    final key = (subject != null && subject.isNotEmpty) ? subject : 'General';
    final status = (row['status'] as String? ?? '').toLowerCase();
    grouped.putIfAbsent(key, () => <String>[]).add(status);
  }

  final summaries = <SubjectAttendanceSummary>[];
  for (final entry in grouped.entries) {
    int present = 0;
    int late = 0;
    int absent = 0;
    int leave = 0;
    for (final s in entry.value) {
      if (s == 'present') {
        present++;
      } else if (s == 'late') {
        late++;
      } else if (s == 'absent') {
        absent++;
      } else if (s == 'leave') {
        leave++;
      }
    }
    summaries.add(
      SubjectAttendanceSummary(
        subjectName: entry.key,
        presentCount: present,
        lateCount: late,
        absentCount: absent,
        leaveCount: leave,
        totalCount: entry.value.length,
      ),
    );
  }

  summaries.sort((a, b) => a.subjectName.compareTo(b.subjectName));
  return summaries;
}

/// Wraps [child] with [PermissionGuard] when RBAC is active in the widget tree.
///
/// When [RBACStore] is authenticated (or [PermissionService.instance.currentUserId]
/// is set), enforces [permission] strictly via [PermissionGuard] and renders
/// [PortalPermissionDeniedView] on denial.
Widget guardPortalSection(
  BuildContext context, {
  required String permission,
  required String sectionName,
  required Widget child,
}) {
  RBACStore? rbacStore;
  try {
    rbacStore = Provider.of<RBACStore>(context, listen: true);
  } catch (_) {
    rbacStore = null;
  }

  final rbacActive = (rbacStore != null && rbacStore.isAuthenticated) ||
      PermissionService.instance.currentUserId != null;

  if (!rbacActive) {
    return child;
  }

  return PermissionGuard(
    permission: permission,
    fallback: PortalPermissionDeniedView(sectionName: sectionName),
    child: child,
  );
}

/// Shown when a user's active RBAC roles lack permission for a portal section.
class PortalPermissionDeniedView extends StatelessWidget {
  const PortalPermissionDeniedView({
    super.key,
    required this.sectionName,
  });

  final String sectionName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.lock_outline_rounded,
              size: 52,
              color: colorScheme.onSurfaceVariant.withValues(alpha: 0.6),
            ),
            const SizedBox(height: 16),
            Text(
              '$sectionName Restricted',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Your account does not currently have permission to view $sectionName.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Reusable empty/unlinked state card for portal sections.
class PortalEmptyStateCard extends StatelessWidget {
  const PortalEmptyStateCard({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
  });

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Card(
      elevation: 0,
      color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 44,
                color: colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
              ),
              const SizedBox(height: 12),
              Text(
                title,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                message,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Displays the student/child identity card (name, roll number, class, department).
class PortalStudentInfoCard extends StatelessWidget {
  const PortalStudentInfoCard({
    super.key,
    required this.displayName,
    this.student,
    this.studentClass,
    this.department,
    this.roleLabel,
  });

  final String displayName;
  final Student? student;
  final SchoolClass? studentClass;
  final Department? department;
  final String? roleLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            CircleAvatar(
              radius: 28,
              backgroundColor: colorScheme.primaryContainer,
              child: Text(
                displayName.isNotEmpty ? displayName[0].toUpperCase() : 'S',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                  color: colorScheme.onPrimaryContainer,
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          displayName,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      if (roleLabel != null) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: colorScheme.secondaryContainer,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            roleLabel!,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colorScheme.onSecondaryContainer,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (student?.rollNumber.isNotEmpty == true)
                    Text(
                      'Roll No: ${student!.rollNumber}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  if (studentClass != null)
                    Text(
                      'Class: ${studentClass!.displayName}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  if (department != null)
                    Text(
                      'Department: ${department!.name}',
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
    );
  }
}

/// Read-only weekly class & lab timetable view filtered by [classId].
class PortalWeeklyTimetableSection extends StatelessWidget {
  const PortalWeeklyTimetableSection({
    super.key,
    required this.classId,
    required this.isLinked,
    this.unlinkedMessage =
        'No class is linked to this account yet. Timetable will appear once linked.',
  });

  final String? classId;
  final bool isLinked;
  final String unlinkedMessage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    if (!isLinked || classId == null || classId!.isEmpty) {
      return PortalEmptyStateCard(
        icon: Icons.link_off_rounded,
        title: 'Class Not Linked',
        message: unlinkedMessage,
      );
    }

    TimetableStore? timetableStore;
    try {
      timetableStore = Provider.of<TimetableStore>(context, listen: true);
    } catch (_) {
      timetableStore = null;
    }

    if (timetableStore == null) {
      return const PortalEmptyStateCard(
        icon: Icons.schedule_outlined,
        title: 'Timetable Unavailable',
        message: 'Timetable service is currently unavailable offline.',
      );
    }

    InstituteStore? instituteStore;
    try {
      instituteStore = Provider.of<InstituteStore>(context, listen: true);
    } catch (_) {
      instituteStore = null;
    }

    final slots = timetableStore.slotsForClass(classId!);
    if (slots.isEmpty) {
      return const PortalEmptyStateCard(
        icon: Icons.event_note_outlined,
        title: 'No Timetable Scheduled',
        message: 'No weekly class or lab slots have been published for this class yet.',
      );
    }

    // Group slots by dayOfWeek (1 = Monday .. 6 = Saturday)
    final grouped = <int, List<TimetableSlot>>{};
    for (final slot in slots) {
      grouped.putIfAbsent(slot.dayOfWeek, () => <TimetableSlot>[]).add(slot);
    }
    final sortedDays = grouped.keys.toList()..sort();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: sortedDays.map((day) {
        final daySlots = grouped[day]!;
        final dayName = daySlots.first.dayName;

        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.calendar_today_rounded,
                    size: 15,
                    color: colorScheme.primary,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    dayName,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: colorScheme.primary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ...daySlots.map((slot) {
                final subject = instituteStore?.subjectById(slot.subjectId);
                final teacher = instituteStore?.teachers
                    .where((t) => t.id == slot.teacherId)
                    .firstOrNull;
                final subjectLabel = subject != null
                    ? '${subject.name} (${subject.code})'
                    : slot.subjectId;
                final teacherLabel = teacher?.name;

                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(
                      color: slot.isLab
                          ? colorScheme.tertiary.withValues(alpha: 0.5)
                          : colorScheme.outlineVariant,
                    ),
                  ),
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: slot.isLab
                          ? colorScheme.tertiaryContainer
                          : colorScheme.primaryContainer,
                      child: Icon(
                        slot.isLab
                            ? Icons.science_rounded
                            : Icons.menu_book_rounded,
                        size: 20,
                        color: slot.isLab
                            ? colorScheme.onTertiaryContainer
                            : colorScheme.onPrimaryContainer,
                      ),
                    ),
                    title: Text(
                      subjectLabel,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      [
                        '${slot.formattedStartTime} – ${slot.formattedEndTime}',
                        'Room: ${slot.roomName}',
                        if (teacherLabel != null && teacherLabel.isNotEmpty)
                          teacherLabel,
                      ].join(' • '),
                    ),
                    trailing: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: slot.isLab
                            ? colorScheme.tertiaryContainer
                            : colorScheme.secondaryContainer,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        slot.isLab ? 'Lab' : 'Theory',
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: slot.isLab
                              ? colorScheme.onTertiaryContainer
                              : colorScheme.onSecondaryContainer,
                        ),
                      ),
                    ),
                  ),
                );
              }),
            ],
          ),
        );
      }).toList(),
    );
  }
}

/// Shared attendance summary, subject-wise breakdown (<75% warning badge),
/// and detailed attendance history view.
class PortalAttendanceView extends StatelessWidget {
  const PortalAttendanceView({
    super.key,
    required this.logs,
    required this.isLinked,
    this.unlinkedMessage =
        'Account is not linked to a student record. Attendance data will appear once linked.',
    this.onRefresh,
  });

  final List<Map<String, dynamic>> logs;
  final bool isLinked;
  final String unlinkedMessage;
  final Future<void> Function()? onRefresh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    if (!isLinked && logs.isEmpty) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: PortalEmptyStateCard(
          icon: Icons.link_off_rounded,
          title: 'Student Record Not Linked',
          message: unlinkedMessage,
        ),
      );
    }

    final presentCount = logs
        .where((l) => (l['status'] as String?)?.toLowerCase() == 'present')
        .length;
    final lateCount = logs
        .where((l) => (l['status'] as String?)?.toLowerCase() == 'late')
        .length;
    final absentCount = logs
        .where((l) => (l['status'] as String?)?.toLowerCase() == 'absent')
        .length;
    final leaveCount = logs
        .where((l) => (l['status'] as String?)?.toLowerCase() == 'leave')
        .length;
    final total = logs.length;
    final overallPct =
        total > 0 ? ((presentCount + lateCount) / total * 100.0) : null;
    final rateLabel =
        overallPct != null ? '${overallPct.toStringAsFixed(1)}%' : '--%';
    final isOverallLow =
        overallPct != null && overallPct < kMinAttendanceThreshold;

    final subjectSummaries = computeSubjectAttendance(logs);

    final content = SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Overall Attendance Card
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Overall Attendance',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          if (isOverallLow) ...[
                            const SizedBox(height: 4),
                            const _LowAttendanceBadge(),
                          ],
                        ],
                      ),
                      Text(
                        rateLabel,
                        style: theme.textTheme.headlineMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: overallPct == null
                              ? colorScheme.onSurfaceVariant
                              : isOverallLow
                                  ? Colors.red
                                  : Colors.green,
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: 24),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _statItem('Present', presentCount, Colors.green),
                      _statItem('Late', lateCount, Colors.orange),
                      _statItem('Absent', absentCount, Colors.red),
                      _statItem('Leave', leaveCount, Colors.blue),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),

          // Subject-wise Attendance Breakdown
          Text(
            'Subject-wise Attendance',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 12),
          if (subjectSummaries.isEmpty)
            const PortalEmptyStateCard(
              icon: Icons.bar_chart_rounded,
              title: 'No Subject Attendance Yet',
              message:
                  'Subject-wise percentages will appear here once attendance sessions are recorded or synced.',
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: subjectSummaries.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (ctx, idx) {
                final item = subjectSummaries[idx];
                final pctText = '${item.percentage.toStringAsFixed(1)}%';
                final barColor =
                    item.isBelowThreshold ? Colors.red : Colors.green;

                return Card(
                  margin: EdgeInsets.zero,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(
                      color: item.isBelowThreshold
                          ? Colors.red.withValues(alpha: 0.4)
                          : colorScheme.outlineVariant,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                item.subjectName,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            if (item.isBelowThreshold) ...[
                              const _LowAttendanceBadge(),
                              const SizedBox(width: 8),
                            ],
                            Text(
                              pctText,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.bold,
                                color: barColor,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: (item.percentage / 100.0).clamp(0.0, 1.0),
                            minHeight: 6,
                            backgroundColor: colorScheme.surfaceContainerHighest,
                            valueColor: AlwaysStoppedAnimation<Color>(barColor),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Attended ${item.attendedCount} of ${item.totalCount} sessions'
                          ' • Absent: ${item.absentCount}'
                          '${item.leaveCount > 0 ? ' • Leave: ${item.leaveCount}' : ''}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),

          const SizedBox(height: 20),
          Text(
            'Attendance History',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 12),
          if (logs.isEmpty)
            const PortalEmptyStateCard(
              icon: Icons.event_note_outlined,
              title: 'No Attendance Records',
              message: 'No attendance records found yet.',
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: logs.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (ctx, idx) {
                final row = logs[idx];
                final statusStr =
                    (row['status'] as String? ?? 'present').toUpperCase();
                final date = row['session_date'] ?? row['date'] ?? '';
                final subject = row['subject_name'] ?? 'Class Session';
                Color statusColor = Colors.green;
                if (statusStr == 'LATE') statusColor = Colors.orange;
                if (statusStr == 'ABSENT') statusColor = Colors.red;
                if (statusStr == 'LEAVE') statusColor = Colors.blue;

                return Card(
                  margin: EdgeInsets.zero,
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: statusColor.withValues(alpha: 0.15),
                      child: Icon(Icons.event, color: statusColor, size: 20),
                    ),
                    title: Text(
                      subject.toString(),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text('Date: $date'),
                    trailing: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: statusColor.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        statusStr,
                        style: TextStyle(
                          color: statusColor,
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );

    if (onRefresh != null) {
      return RefreshIndicator(onRefresh: onRefresh!, child: content);
    }
    return content;
  }

  Widget _statItem(String label, int count, Color color) {
    return Column(
      children: [
        Text(
          '$count',
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.bold,
            color: color,
          ),
        ),
        const SizedBox(height: 4),
        Text(label, style: const TextStyle(fontSize: 12)),
      ],
    );
  }
}

class _LowAttendanceBadge extends StatelessWidget {
  const _LowAttendanceBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.red.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.red.withValues(alpha: 0.45)),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.warning_amber_rounded,
            size: 13,
            color: Colors.red,
          ),
          SizedBox(width: 4),
          Text(
            'Below 75%',
            style: TextStyle(
              color: Colors.red,
              fontSize: 11,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }
}

/// Read-only Notice Board & Circulars view for Student and Parent portals.
class PortalNoticesView extends StatelessWidget {
  const PortalNoticesView({
    super.key,
    required this.audienceRole,
    this.departmentId,
    this.onRefresh,
  });

  /// Audience role filter (`'student'` or `'parent'`), or `null` for managers.
  final String? audienceRole;
  final String? departmentId;
  final Future<void> Function()? onRefresh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    NoticeStore? noticeStore;
    try {
      noticeStore = Provider.of<NoticeStore>(context, listen: true);
    } catch (_) {
      noticeStore = null;
    }

    if (noticeStore == null) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: PortalEmptyStateCard(
          icon: Icons.campaign_outlined,
          title: 'Notice Board Unavailable',
          message: 'Notice board is currently unavailable offline.',
        ),
      );
    }

    final filtered = noticeStore.noticesForUser(
      role: audienceRole,
      departmentId: departmentId,
    );

    final pinned = filtered.where((n) => n.isPinned).toList();
    final unpinned = filtered.where((n) => !n.isPinned).toList();

    if (filtered.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.campaign_outlined,
                size: 56,
                color: colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
              ),
              const SizedBox(height: 16),
              Text(
                'No notices for you right now.',
                style: theme.textTheme.titleMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Check back later for institute announcements and circulars.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    }

    final list = SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (pinned.isNotEmpty) ...[
            Row(
              children: [
                Icon(Icons.push_pin_rounded, size: 16, color: colorScheme.primary),
                const SizedBox(width: 6),
                Text(
                  'Pinned',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: colorScheme.primary,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ...pinned.map((n) => _buildNoticeCard(
                  context,
                  n,
                  theme,
                  colorScheme,
                  isPinnedSection: true,
                )),
            const SizedBox(height: 20),
          ],
          if (unpinned.isNotEmpty) ...[
            Text(
              'Recent Announcements',
              style: theme.textTheme.labelLarge?.copyWith(
                color: colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            ...unpinned.map((n) => _buildNoticeCard(
                  context,
                  n,
                  theme,
                  colorScheme,
                  isPinnedSection: false,
                )),
          ],
        ],
      ),
    );

    if (onRefresh != null) {
      return RefreshIndicator(onRefresh: onRefresh!, child: list);
    }
    return list;
  }

  Widget _buildNoticeCard(
    BuildContext context,
    Notice notice,
    ThemeData theme,
    ColorScheme colorScheme, {
    required bool isPinnedSection,
  }) {
    final dateStr = DateFormat('d MMM yyyy').format(notice.createdAt.toLocal());
    final publisher = notice.publishedByName ?? 'Admin';

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        elevation: isPinnedSection ? 2 : 1,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: isPinnedSection
                ? colorScheme.primary.withValues(alpha: 0.5)
                : colorScheme.outlineVariant,
            width: isPinnedSection ? 1.5 : 1,
          ),
        ),
        color: isPinnedSection
            ? colorScheme.primaryContainer.withValues(alpha: 0.15)
            : null,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _showNoticeDetail(context, notice, theme),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (isPinnedSection) ...[
                      Padding(
                        padding: const EdgeInsets.only(right: 6, top: 2),
                        child: Icon(
                          Icons.push_pin_rounded,
                          size: 14,
                          color: colorScheme.primary,
                        ),
                      ),
                    ],
                    Expanded(
                      child: Text(
                        notice.title,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        dateStr,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                          fontSize: 10,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  notice.body,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Icon(
                      Icons.person_outline_rounded,
                      size: 12,
                      color: colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      publisher,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        fontSize: 11,
                      ),
                    ),
                    if (notice.attachmentUrl != null &&
                        notice.attachmentUrl!.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Icon(
                        Icons.attachment_rounded,
                        size: 12,
                        color: colorScheme.primary,
                      ),
                      const SizedBox(width: 2),
                      Text(
                        'Attachment',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.primary,
                          fontSize: 11,
                        ),
                      ),
                    ],
                    const Spacer(),
                    Text(
                      'Tap to read more →',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.primary,
                        fontSize: 10,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showNoticeDetail(BuildContext context, Notice notice, ThemeData theme) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          notice.title,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(notice.body, style: theme.textTheme.bodyMedium),
              if (notice.attachmentUrl != null &&
                  notice.attachmentUrl!.isNotEmpty) ...[
                const SizedBox(height: 12),
                const Divider(),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Icon(
                      Icons.attachment_rounded,
                      size: 16,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        notice.attachmentUrl!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.primary,
                          decoration: TextDecoration.underline,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              Text(
                'By ${notice.publishedByName ?? "Admin"} · '
                '${DateFormat("d MMM yyyy").format(notice.createdAt.toLocal())}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}

/// Shared read-only leave request card showing status badge, date range,
/// supporting attachment pill, and teacher/admin remarks.
class PortalLeaveRequestCard extends StatelessWidget {
  const PortalLeaveRequestCard({
    super.key,
    required this.item,
  });

  final LeaveRequest item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final statusColor = item.status.color;
    final diff = item.endDate.difference(item.startDate).inDays + 1;
    final durationText = diff <= 1 ? '1 day' : '$diff days';

    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: colorScheme.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: colorScheme.primaryContainer.withValues(alpha: 0.7),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(
                          Icons.calendar_month_rounded,
                          size: 20,
                          color: colorScheme.onPrimaryContainer,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          item.leaveType,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: statusColor.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        item.status == LeaveStatus.approved
                            ? Icons.check_circle_rounded
                            : item.status == LeaveStatus.rejected
                                ? Icons.cancel_rounded
                                : Icons.hourglass_top_rounded,
                        size: 14,
                        color: statusColor,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        item.status.displayName,
                        style: TextStyle(
                          color: statusColor,
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(
                  Icons.date_range_rounded,
                  size: 16,
                  color: colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 6),
                Text(
                  item.dateRange,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '• $durationText',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (item.reason.isNotEmpty)
              Text(
                item.reason,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurface,
                ),
              ),
            if (item.attachmentUrl != null &&
                item.attachmentUrl!.isNotEmpty) ...[
              const SizedBox(height: 10),
              _buildAttachmentPill(item.attachmentUrl!, colorScheme, theme),
            ],
            const Divider(height: 20),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: item.remarks != null && item.remarks!.isNotEmpty
                    ? (item.status == LeaveStatus.approved
                        ? Colors.green.withValues(alpha: 0.08)
                        : item.status == LeaveStatus.rejected
                            ? Colors.red.withValues(alpha: 0.08)
                            : colorScheme.surfaceContainerHighest
                                .withValues(alpha: 0.4))
                    : colorScheme.surfaceContainerHighest.withValues(alpha: 0.25),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: item.remarks != null && item.remarks!.isNotEmpty
                      ? (item.status == LeaveStatus.approved
                          ? Colors.green.withValues(alpha: 0.3)
                          : item.status == LeaveStatus.rejected
                              ? Colors.red.withValues(alpha: 0.3)
                              : colorScheme.outlineVariant)
                      : colorScheme.outlineVariant.withValues(alpha: 0.4),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.rate_review_outlined,
                        size: 15,
                        color: colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'Teacher / Admin Remarks',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    item.remarks != null && item.remarks!.trim().isNotEmpty
                        ? item.remarks!
                        : (item.status == LeaveStatus.pending
                            ? 'Awaiting review and remarks from faculty or administration.'
                            : 'No remarks recorded.'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontStyle:
                          item.remarks == null || item.remarks!.trim().isEmpty
                              ? FontStyle.italic
                              : FontStyle.normal,
                      color:
                          item.remarks != null && item.remarks!.trim().isNotEmpty
                              ? colorScheme.onSurface
                              : colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAttachmentPill(
    String url,
    ColorScheme colorScheme,
    ThemeData theme,
  ) {
    final isOfflineQueued = url.startsWith('offline_queued://');
    final displayName = isOfflineQueued
        ? url.replaceFirst('offline_queued://', '').split('/').last
        : url.split('/').last;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: colorScheme.primaryContainer.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isOfflineQueued
                ? Icons.cloud_queue_rounded
                : Icons.attachment_rounded,
            size: 16,
            color: colorScheme.primary,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              isOfflineQueued
                  ? 'Queued Attachment: $displayName'
                  : 'Medical / Supporting Document: $displayName',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.primary,
                fontWeight: FontWeight.w600,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (isOfflineQueued) ...[
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.amber.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(4),
              ),
              child: const Text(
                'Offline Queued',
                style: TextStyle(
                  fontSize: 10,
                  color: Colors.orange,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ============================================================================
// Phase 4: Student & Parent Portal - Tests & Exams Integration
// ============================================================================

/// Today's date as an ISO string (YYYY-MM-DD) in local time.
String _portalTodayIso() {
  final now = DateTime.now();
  return '${now.year.toString().padLeft(4, '0')}-'
      '${now.month.toString().padLeft(2, '0')}-'
      '${now.day.toString().padLeft(2, '0')}';
}

/// Parses a 'YYYY-MM-DD' test date string into a local [DateTime] (start of day).
DateTime? _portalParseTestDate(String? dateStr) {
  if (dateStr == null || dateStr.isEmpty) return null;
  try {
    return DateTime.parse(dateStr);
  } catch (_) {
    return null;
  }
}

/// Formats a test date for display.
String _portalFormatTestDate(String? dateStr) {
  final d = _portalParseTestDate(dateStr);
  if (d == null) return dateStr ?? '--';
  return DateFormat('d MMM yyyy').format(d);
}

/// Countdown badge text for a test date (parent view).
String _portalCountdownLabel(String? dateStr) {
  final d = _portalParseTestDate(dateStr);
  if (d == null) return '';
  final today = DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day);
  final testDay = DateTime(d.year, d.month, d.day);
  final diff = testDay.difference(today).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Tomorrow';
  if (diff > 0) return 'In $diff days';
  if (diff == -1) return 'Yesterday';
  return 'Completed ${-diff} days ago';
}

/// Whether a test is urgent (upcoming within the next 48 hours / 2 days).
bool _portalIsTestUrgent(String? dateStr) {
  final d = _portalParseTestDate(dateStr);
  if (d == null) return false;
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final testDay = DateTime(d.year, d.month, d.day);
  final diff = testDay.difference(today).inDays;
  return diff >= 0 && diff <= 2;
}

/// Marks text: "Total: 100 • Passing: 40" (only parts that are set).
String _portalMarksText(ScheduledTest test) {
  final parts = <String>[];
  if (test.totalMarks != null) parts.add('Total: ${test.totalMarks!.toInt()}');
  if (test.passingMarks != null) parts.add('Passing: ${test.passingMarks!.toInt()}');
  return parts.join(' • ');
}

/// Status badge widget for postponed/cancelled tests (null when scheduled).
Widget? _portalStatusBadge(
  ScheduledTest test, {
  required ColorScheme colorScheme,
}) {
  if (test.status == TestStatus.scheduled) return null;
  late Color color;
  late IconData icon;
  late String label;
  switch (test.status) {
    case TestStatus.postponed:
      color = Colors.amber;
      icon = Icons.schedule_rounded;
      label = 'Postponed';
      break;
    case TestStatus.cancelled:
      color = Colors.red;
      icon = Icons.cancel_rounded;
      label = 'Cancelled';
      break;
    case TestStatus.scheduled:
      return null;
  }
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.15),
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: color.withValues(alpha: 0.5)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 12, color: color),
        const SizedBox(width: 4),
        Text(
          label,
          style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.bold),
        ),
      ],
    ),
  );
}

/// ---------------------------------------------------------------------------
/// UpcomingTestsSummaryCard
/// ---------------------------------------------------------------------------

/// A summary card showing the next 2-3 upcoming tests for a student's class
/// and active academic session. Includes a "View All" button that switches
/// to the Tests & Exams tab via [onViewAll].
///
/// Fully offline-capable: reads from [ScheduledTestStore] (SQLite-backed).
class UpcomingTestsSummaryCard extends StatelessWidget {
  const UpcomingTestsSummaryCard({
    super.key,
    required this.classId,
    required this.academicSessionId,
    this.onViewAll,
  });

  final String? classId;
  final String? academicSessionId;
  final VoidCallback? onViewAll;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    ScheduledTestStore? testStore;
    try {
      testStore = Provider.of<ScheduledTestStore>(context, listen: true);
    } catch (_) {
      testStore = null;
    }
    final todayIso = _portalTodayIso();
    final upcoming = <ScheduledTestWithTopics>[];
    if (testStore != null && classId != null && classId!.isNotEmpty) {
      for (final item in testStore.testsWithTopics) {
        final test = item.test;
        if (test.isDeleted) {
          continue;
        }
        if (test.status == TestStatus.cancelled) {
          continue;
        }
        if (academicSessionId != null &&
            academicSessionId!.isNotEmpty &&
            test.academicSessionId != academicSessionId) {
          continue;
        }
        if (test.classId != classId) {
          continue;
        }
        if (test.testDate.compareTo(todayIso) < 0) {
          continue;
        }
        upcoming.add(item);
      }
      upcoming.sort((a, b) {
        final dc = a.test.testDate.compareTo(b.test.testDate);
        if (dc != 0) return dc;
        return (a.test.startTime ?? '').compareTo(b.test.startTime ?? '');
      });
    }
    final display = upcoming.take(3).toList();
    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: colorScheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.event_busy_rounded, color: colorScheme.primary, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Upcoming Tests & Exams',
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                  ),
                ),
                if (onViewAll != null)
                  TextButton(
                    onPressed: onViewAll,
                    child: const Text('View All'),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (display.isEmpty)
              const PortalEmptyStateCard(
                icon: Icons.event_outlined,
                title: 'No Upcoming Tests',
                message: 'No tests or exams scheduled for your class yet.',
              )
            else
              ...display.map((item) => _PortalUpcomingTestItem(test: item)),
          ],
        ),
      ),
    );
  }
}

/// Single upcoming test row inside the summary card.
class _PortalUpcomingTestItem extends StatelessWidget {
  const _PortalUpcomingTestItem({required this.test});

  final ScheduledTestWithTopics test;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final dateStr = _portalFormatTestDate(test.test.testDate);
    final timeStr = test.test.startTime != null && test.test.startTime!.isNotEmpty
        ? test.test.startTime!
        : null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: colorScheme.primaryContainer.withValues(alpha: 0.2),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              test.test.testType.label,
              style: TextStyle(
                color: colorScheme.onPrimaryContainer,
                fontSize: 10,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  test.test.title,
                  style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  '$dateStr${timeStr != null ? ' • $timeStr' : ''}',
                  style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          if (test.test.status == TestStatus.postponed) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.amber.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: Colors.amber.withValues(alpha: 0.5)),
              ),
              child: const Text(
                'Postponed',
                style: TextStyle(fontSize: 10, color: Colors.amber, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// PortalTestsAndExamsView
// ---------------------------------------------------------------------------

/// Full Tests & Exams view for student and parent portals.
///
/// Displays two sub-tabs: **Upcoming Tests** (`test_date >= today`) and
/// **Past / Completed Tests** (`test_date < today`). Tests automatically
/// transition from upcoming to past once their date passes.
///
/// Each test card shows subject name & code, assessment type badge
/// (Class Test vs Exam), status badge (Postponed / Cancelled), date &
/// optional start time/period, total/passing marks (if set), an expandable
/// Chapters & Topics Covered list, and teacher notes/instructions.
///
/// When [isParentView] is true, each card is enhanced with parent-focused
/// callouts: countdown badges, syllabus coverage highlights, urgent-exam
/// warnings within 48 hours, and recently completed/postponed status.
class PortalTestsAndExamsView extends StatefulWidget {
  const PortalTestsAndExamsView({
    super.key,
    required this.classId,
    required this.academicSessionId,
    this.isParentView = false,
  });

  final String? classId;
  final String? academicSessionId;
  final bool isParentView;

  @override
  State<PortalTestsAndExamsView> createState() => _PortalTestsAndExamsViewState();
}

class _PortalTestsAndExamsViewState extends State<PortalTestsAndExamsView>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this, initialIndex: 0);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Tests & Exams',
          style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 6),
        Text(
          widget.isParentView
              ? "Track your child's upcoming and past assessments."
              : 'View your scheduled tests and exams.',
          style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 14),
        TabBar(
          controller: _tabController,
          labelColor: colorScheme.primary,
          unselectedLabelColor: colorScheme.onSurfaceVariant,
          indicatorColor: colorScheme.primary,
          indicatorWeight: 2,
          tabs: const [
            Tab(icon: Icon(Icons.event_note_rounded), text: 'Upcoming Tests'),
            Tab(icon: Icon(Icons.history_rounded), text: 'Past / Completed'),
          ],
        ),
        const SizedBox(height: 12),
        Expanded(
          child: TabBarView(
            controller: _tabController,
            children: [
              _PortalTestsTabContent(
                classId: widget.classId,
                academicSessionId: widget.academicSessionId,
                upcomingOnly: true,
                isParentView: widget.isParentView,
              ),
              _PortalTestsTabContent(
                classId: widget.classId,
                academicSessionId: widget.academicSessionId,
                upcomingOnly: false,
                isParentView: widget.isParentView,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Content for a single tests sub-tab (upcoming or past/completed).
class _PortalTestsTabContent extends StatelessWidget {
  const _PortalTestsTabContent({
    required this.classId,
    required this.academicSessionId,
    required this.upcomingOnly,
    required this.isParentView,
  });

  final String? classId;
  final String? academicSessionId;
  final bool upcomingOnly;
  final bool isParentView;

  @override
  Widget build(BuildContext context) {
    final todayIso = _portalTodayIso();
    ScheduledTestStore? testStore;
    InstituteStore? instituteStore;
    SyllabusStore? syllabusStore;
    try {
      testStore = Provider.of<ScheduledTestStore>(context, listen: true);
    } catch (_) {}
    try {
      instituteStore = Provider.of<InstituteStore>(context, listen: true);
    } catch (_) {}
    try {
      syllabusStore = Provider.of<SyllabusStore>(context, listen: true);
    } catch (_) {}
    final items = <ScheduledTestWithTopics>[];
    if (testStore != null && classId != null && classId!.isNotEmpty) {
      for (final item in testStore.testsWithTopics) {
        final test = item.test;
        if (test.isDeleted) {
          continue;
        }
        if (academicSessionId != null &&
            academicSessionId!.isNotEmpty &&
            test.academicSessionId != academicSessionId) {
          continue;
        }
        if (test.classId != classId) {
          continue;
        }
        final isUpcoming =
            test.testDate.compareTo(todayIso) >= 0 && test.status != TestStatus.cancelled;
        if (upcomingOnly) {
          if (!isUpcoming) {
            continue;
          }
        } else {
          if (isUpcoming) {
            continue;
          }
        }
        items.add(item);
      }
      items.sort((a, b) {
        final dc = a.test.testDate.compareTo(b.test.testDate);
        if (dc != 0) return dc;
        return (a.test.startTime ?? '').compareTo(b.test.startTime ?? '');
      });
    }
    final emptyIcon = upcomingOnly ? Icons.event_outlined : Icons.history_rounded;
    final emptyTitle = upcomingOnly ? 'No Upcoming Tests' : 'No Past Tests';
    final emptyMessage = upcomingOnly
        ? 'There are no upcoming tests or exams scheduled for your class.'
        : 'No past or completed assessments found.';
    if (items.isEmpty) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: PortalEmptyStateCard(
          icon: emptyIcon,
          title: emptyTitle,
          message: emptyMessage,
        ),
      );
    }
    return SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ...items.map(
            (item) => _PortalTestCard(
              item: item,
              instituteStore: instituteStore,
              syllabusStore: syllabusStore,
              isParentView: isParentView,
            ),
          ),
        ],
      ),
    );
  }
}

/// Individual test card rendered inside the Tests & Exams view.
class _PortalTestCard extends StatelessWidget {
  const _PortalTestCard({
    required this.item,
    this.instituteStore,
    this.syllabusStore,
    required this.isParentView,
  });

  final ScheduledTestWithTopics item;
  final InstituteStore? instituteStore;
  final SyllabusStore? syllabusStore;
  final bool isParentView;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final test = item.test;
    final subject = instituteStore?.subjectById(test.subjectId);
    final subjectLabel = subject != null
        ? '${subject.name} (${subject.code})'
        : test.title;
    final subjectCode = subject?.code ?? '';
    final dateStr = _portalFormatTestDate(test.testDate);
    final timeStr = test.startTime != null && test.startTime!.isNotEmpty
        ? test.startTime!
        : null;
    final marksText = _portalMarksText(test);
    final statusBadge = _portalStatusBadge(test, colorScheme: colorScheme);
    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      elevation: 1,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: colorScheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: colorScheme.primaryContainer
                                  .withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              test.testType.label,
                              style: TextStyle(
                                color: colorScheme.onPrimaryContainer,
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          if (statusBadge != null) ...[
                            const SizedBox(width: 8),
                            statusBadge,
                          ],
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        subjectLabel,
                        style: theme.textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                      if (subjectCode.isNotEmpty)
                        Text(
                          subjectCode,
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: colorScheme.onSurfaceVariant),
                        ),
                    ],
                  ),
                ),
                if (isParentView) ...[
                  const SizedBox(width: 10),
                  _PortalCountdownBadge(
                    testDate: test.testDate,
                    theme: theme,
                    colorScheme: colorScheme,
                  ),
                ],
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(
                  Icons.calendar_today_rounded,
                  size: 16,
                  color: colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 6),
                Text(dateStr, style: theme.textTheme.bodyMedium),
                if (timeStr != null) ...[
                  const SizedBox(width: 12),
                  Icon(
                    Icons.access_time_rounded,
                    size: 16,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Text(timeStr, style: theme.textTheme.bodyMedium),
                ],
                const Spacer(),
                if (marksText.isNotEmpty) ...[
                  Icon(
                    Icons.grade_rounded,
                    size: 16,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    marksText,
                    style: theme.textTheme.bodyMedium,
                  ),
                ],
              ],
            ),
            if (item.topicTitles.isNotEmpty) ...[
              const SizedBox(height: 12),
              _PortalTopicsList(
                topicTitles: item.topicTitles,
                topicIds: item.topicIds,
                subjectId: test.subjectId,
                syllabusStore: syllabusStore,
                isParentView: isParentView,
                theme: theme,
                colorScheme: colorScheme,
              ),
            ],
            if (test.instructions != null && test.instructions!.isNotEmpty) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Icon(
                    Icons.note_rounded,
                    size: 16,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      test.instructions!,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontStyle: FontStyle.italic,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ],
            if (isParentView) ...[
              const SizedBox(height: 12),
              _PortalParentCallouts(
                test: test,
                item: item,
                syllabusStore: syllabusStore,
                theme: theme,
                colorScheme: colorScheme,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Countdown badge shown in parent view (Today / Tomorrow / In N days / Completed N days ago).
class _PortalCountdownBadge extends StatelessWidget {
  const _PortalCountdownBadge({
    required this.testDate,
    required this.theme,
    required this.colorScheme,
  });

  final String? testDate;
  final ThemeData theme;
  final ColorScheme colorScheme;

  @override
  Widget build(BuildContext context) {
    final label = _portalCountdownLabel(testDate);
    if (label.isEmpty) return const SizedBox.shrink();
    Color color;
    IconData icon;
    if (label == 'Today') {
      color = Colors.red;
      icon = Icons.today_rounded;
    } else if (label == 'Tomorrow') {
      color = Colors.orange;
      icon = Icons.calendar_today_rounded;
    } else if (label.startsWith('In ')) {
      color = Colors.blue;
      icon = Icons.event_note_rounded;
    } else if (label == 'Yesterday' || label.startsWith('Completed ')) {
      color = Colors.green;
      icon = Icons.check_circle_rounded;
    } else {
      color = colorScheme.onSurfaceVariant;
      icon = Icons.event_rounded;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.bold),
          ),
        ],
      ),
    );
  }
}

/// Topics covered list, grouped by chapter when syllabus data is available.
/// For parent views, each topic shows a coverage indicator.
class _PortalTopicsList extends StatelessWidget {
  const _PortalTopicsList({
    required this.topicTitles,
    required this.topicIds,
    required this.subjectId,
    this.syllabusStore,
    required this.isParentView,
    required this.theme,
    required this.colorScheme,
  });

  final List<String> topicTitles;
  final List<String> topicIds;
  final String subjectId;
  final SyllabusStore? syllabusStore;
  final bool isParentView;
  final ThemeData theme;
  final ColorScheme colorScheme;

  @override
  Widget build(BuildContext context) {
    final grouped = <String, List<Map<String, dynamic>>>{};
    final sortedChapterKeys = <String>[];
    final store = syllabusStore;
    if (store != null) {
      final chapters = store.chaptersForSubject(subjectId);
      final chapterOrder = <String, int>{};
      for (var i = 0; i < chapters.length; i++) {
        chapterOrder[chapters[i].id] = i;
      }
      final topics = store.topicsForSubject(subjectId);
      final topicById = {for (final t in topics) t.id: t};
      final chapterById = {for (final c in chapters) c.id: c};
      for (var i = 0; i < topicIds.length; i++) {
        final topicId = topicIds[i];
        final topic = topicById[topicId];
        final chapterId = topic?.chapterId ?? '';
        final chapter = chapterById[chapterId];
        final chapterLabel = chapter != null
            ? 'Chapter ${chapter.chapterNumber}: ${chapter.title}'
            : 'General';
        grouped.putIfAbsent(chapterLabel, () => []).add({
          'title': i < topicTitles.length ? topicTitles[i] : 'Topic',
          'isCovered': topic?.isCovered ?? false,
        });
        if (!sortedChapterKeys.contains(chapterLabel)) {
          sortedChapterKeys.add(chapterLabel);
        }
      }
      sortedChapterKeys.sort((a, b) {
        final ca = chapters.where((c) =>
            'Chapter ${c.chapterNumber}: ${c.title}' == a).firstOrNull;
        final cb = chapters.where((c) =>
            'Chapter ${c.chapterNumber}: ${c.title}' == b).firstOrNull;
        final na = ca != null ? chapterOrder[ca.id] ?? 999 : 999;
        final nb = cb != null ? chapterOrder[cb.id] ?? 999 : 999;
        return na.compareTo(nb);
      });
    } else {
      grouped['Topics'] = List.generate(
        topicTitles.length,
        (i) => {'title': topicTitles[i], 'isCovered': false},
      );
      sortedChapterKeys.add('Topics');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(
            'Chapters & Topics Covered',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        ...sortedChapterKeys.map((chapterLabel) {
          final topics = grouped[chapterLabel] ?? const [];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 4),
                child: Text(
                  chapterLabel,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: colorScheme.primary,
                  ),
                ),
              ),
              ...topics.map((topic) {
                return Padding(
                  padding: const EdgeInsets.only(left: 8, bottom: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      if (isParentView) ...[
                        Icon(
                          (topic['isCovered'] as bool)
                              ? Icons.check_circle_rounded
                              : Icons.radio_button_unchecked_rounded,
                          size: 16,
                          color: (topic['isCovered'] as bool)
                              ? Colors.green
                              : colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 6),
                      ],
                      Expanded(
                        child: Text(
                          topic['title'] as String,
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ],
          );
        }),
      ],
    );
  }
}

/// Parent-focused preparation & status callouts for a test card.
class _PortalParentCallouts extends StatelessWidget {
  const _PortalParentCallouts({
    required this.test,
    required this.item,
    this.syllabusStore,
    required this.theme,
    required this.colorScheme,
  });

  final ScheduledTest test;
  final ScheduledTestWithTopics item;
  final SyllabusStore? syllabusStore;
  final ThemeData theme;
  final ColorScheme colorScheme;

  @override
  Widget build(BuildContext context) {
    final callouts = <Widget>[];
    if (test.status != TestStatus.cancelled &&
        test.testDate.compareTo(_portalTodayIso()) >= 0 &&
        _portalIsTestUrgent(test.testDate)) {
      callouts.add(
        _PortalCalloutChip(
          label: 'Urgent: exam within 48 hours',
          icon: Icons.warning_amber_rounded,
          color: Colors.orange,
        ),
      );
    }
    if (syllabusStore != null && item.topicIds.isNotEmpty) {
      final topics = syllabusStore!.topicsForSubject(test.subjectId);
      final topicById = {for (final t in topics) t.id: t};
      final uncovered = item.topicIds.where((tid) {
        final t = topicById[tid];
        return t != null && !t.isCovered;
      }).length;
      final total = item.topicIds.length;
      if (uncovered > 0) {
        callouts.add(
          _PortalCalloutChip(
            label: '$uncovered of $total syllabus topics not yet covered',
            icon: Icons.school_rounded,
            color: Colors.amber,
          ),
        );
      } else {
        callouts.add(
          _PortalCalloutChip(
            label: 'All syllabus topics covered',
            icon: Icons.check_circle_rounded,
            color: Colors.green,
          ),
        );
      }
    }
    if (test.status == TestStatus.postponed) {
      callouts.add(
        _PortalCalloutChip(
          label: 'This assessment has been postponed',
          icon: Icons.schedule_rounded,
          color: Colors.amber,
        ),
      );
    } else if (test.status == TestStatus.cancelled) {
      callouts.add(
        _PortalCalloutChip(
          label: 'This assessment has been cancelled',
          icon: Icons.cancel_rounded,
          color: Colors.red,
        ),
      );
    } else if (test.testDate.compareTo(_portalTodayIso()) < 0) {
      callouts.add(
        _PortalCalloutChip(
          label: 'Assessment completed',
          icon: Icons.check_circle_rounded,
          color: Colors.green,
        ),
      );
    }
    if (callouts.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Preparation & Status',
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.bold,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: callouts,
        ),
      ],
    );
  }
}

/// A small callout chip used by [PortalParentCallouts].
class _PortalCalloutChip extends StatelessWidget {
  const _PortalCalloutChip({
    required this.label,
    required this.icon,
    required this.color,
  });

  final String label;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
