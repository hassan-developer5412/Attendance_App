import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/models/department.dart';
import 'package:attendance_app/core/models/leave_request.dart';
import 'package:attendance_app/core/models/scheduled_test.dart';
import 'package:attendance_app/core/state/auth_store.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/state/leave_store.dart';
import 'package:attendance_app/core/utils/csv_export_service.dart';
import 'package:attendance_app/core/utils/responsive.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/test_results_entry_page.dart';
import 'package:attendance_app/features/dashboard/presentation/widgets/live_overview_data.dart';

/// Slide-over report drawer (desktop/tablet) or modal bottom sheet (mobile)
/// displaying the filtered rows and contextual actions for any of the 10
/// Live Overview KPI cards.
class LiveOverviewReportDrawer extends StatefulWidget {
  const LiveOverviewReportDrawer({
    super.key,
    required this.metricType,
    required this.snapshot,
    this.onNavigateToAttendance,
    this.onNavigateToTimetable,
    this.onNavigateToLeave,
    this.onNavigateToTests,
    this.onDataChanged,
  });

  final LiveOverviewMetricType metricType;
  final LiveOverviewSnapshot snapshot;
  final void Function({
    required String classId,
    required String subjectId,
    int? periodSlot,
  })? onNavigateToAttendance;
  final VoidCallback? onNavigateToTimetable;
  final VoidCallback? onNavigateToLeave;
  final void Function(ScheduledTestWithTopics test)? onNavigateToTests;
  final Future<void> Function()? onDataChanged;

  /// Opens the report drawer as a right-side sheet on wide screens and as a
  /// modal bottom sheet on narrow mobile screens.
  static Future<void> show(
    BuildContext context, {
    required LiveOverviewMetricType metricType,
    required LiveOverviewSnapshot snapshot,
    void Function({
      required String classId,
      required String subjectId,
      int? periodSlot,
    })? onNavigateToAttendance,
    VoidCallback? onNavigateToTimetable,
    VoidCallback? onNavigateToLeave,
    void Function(ScheduledTestWithTopics test)? onNavigateToTests,
    Future<void> Function()? onDataChanged,
  }) {
    final width = MediaQuery.sizeOf(context).width;
    final drawer = LiveOverviewReportDrawer(
      metricType: metricType,
      snapshot: snapshot,
      onNavigateToAttendance: onNavigateToAttendance,
      onNavigateToTimetable: onNavigateToTimetable,
      onNavigateToLeave: onNavigateToLeave,
      onNavigateToTests: onNavigateToTests,
      onDataChanged: onDataChanged,
    );

    if (AppResponsive.isMobileWidth(width)) {
      return showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Theme.of(context).colorScheme.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        builder: (_) => FractionallySizedBox(
          heightFactor: 0.92,
          child: drawer,
        ),
      );
    }

    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close report drawer',
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (dialogCtx, _, _) {
        final panelWidth = width > 1200 ? 600.0 : 520.0;
        return Align(
          alignment: Alignment.centerRight,
          child: Material(
            elevation: 16,
            color: Theme.of(dialogCtx).colorScheme.surface,
            child: SizedBox(
              width: panelWidth.clamp(360.0, width),
              height: double.infinity,
              child: SafeArea(child: drawer),
            ),
          ),
        );
      },
      transitionBuilder: (_, anim, _, child) {
        final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(1, 0),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        );
      },
    );
  }

  @override
  State<LiveOverviewReportDrawer> createState() =>
      _LiveOverviewReportDrawerState();
}

class _LiveOverviewReportDrawerState extends State<LiveOverviewReportDrawer> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String? _selectedDepartmentId;
  final Set<String> _processingLeaveIds = {};
  final Set<String> _resolvedLeaveIds = {};
  bool _isExporting = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  bool _canWrite(String permissionCode) {
    try {
      final authStore = Provider.of<AuthStore>(context, listen: false);
      return authStore.hasPermission(permissionCode);
    } catch (_) {
      return false;
    }
  }

  List<Department> _loadDepartments() {
    try {
      final instituteStore =
          Provider.of<InstituteStore>(context, listen: false);
      return instituteStore.activeDepartments.isNotEmpty
          ? instituteStore.activeDepartments
          : instituteStore.departments;
    } catch (_) {
      return const [];
    }
  }

  bool _matchesDept(String? deptId) {
    if (_selectedDepartmentId == null || _selectedDepartmentId!.isEmpty) {
      return true;
    }
    return deptId == _selectedDepartmentId;
  }

  List<Object> _filteredItems() {
    final q = _searchQuery.trim();
    switch (widget.metricType) {
      case LiveOverviewMetricType.presentToday:
        return widget.snapshot.presentRows
            .where((r) => _matchesDept(r.departmentId) && (q.isEmpty || r.matchesQuery(q)))
            .toList();
      case LiveOverviewMetricType.absentToday:
        return widget.snapshot.absentRows
            .where((r) => _matchesDept(r.departmentId) && (q.isEmpty || r.matchesQuery(q)))
            .toList();
      case LiveOverviewMetricType.lateToday:
        return widget.snapshot.lateRows
            .where((r) => _matchesDept(r.departmentId) && (q.isEmpty || r.matchesQuery(q)))
            .toList();
      case LiveOverviewMetricType.onLeaveToday:
        return widget.snapshot.onLeaveRows
            .where((r) => _matchesDept(r.departmentId) && (q.isEmpty || r.matchesQuery(q)))
            .toList();
      case LiveOverviewMetricType.unmarkedSlots:
        return widget.snapshot.unmarkedSlotRows
            .where((r) => _matchesDept(r.departmentId) && (q.isEmpty || r.matchesQuery(q)))
            .toList();
      case LiveOverviewMetricType.pendingLeaveRequests:
        return widget.snapshot.pendingLeaveRows
            .where((r) =>
                !_resolvedLeaveIds.contains(r.request.id) &&
                _matchesDept(r.departmentId) &&
                (q.isEmpty || r.matchesQuery(q)))
            .toList();
      case LiveOverviewMetricType.lowAttendanceAlerts:
        return widget.snapshot.lowAttendanceRows
            .where((r) => _matchesDept(r.departmentId) && (q.isEmpty || r.matchesQuery(q)))
            .toList();
      case LiveOverviewMetricType.absentFaculty:
        return widget.snapshot.absentFacultyRows
            .where((r) => _matchesDept(r.departmentId) && (q.isEmpty || r.matchesQuery(q)))
            .toList();
      case LiveOverviewMetricType.activeLecturesNow:
        return widget.snapshot.activeLectureRows
            .where((r) => _matchesDept(r.departmentId) && (q.isEmpty || r.matchesQuery(q)))
            .toList();
      case LiveOverviewMetricType.pendingTestResults:
        return widget.snapshot.pendingTestRows
            .where((r) => _matchesDept(r.departmentId) && (q.isEmpty || r.matchesQuery(q)))
            .toList();
    }
  }

  String _csvEscape(String value) {
    if (value.contains(',') || value.contains('"') || value.contains('\n')) {
      return '"${value.replaceAll('"', '""')}"';
    }
    return value;
  }

  String _buildCsv(List<Object> rows) {
    final buffer = StringBuffer();
    switch (widget.metricType) {
      case LiveOverviewMetricType.presentToday:
      case LiveOverviewMetricType.absentToday:
      case LiveOverviewMetricType.lateToday:
        buffer.writeln('Student,Roll No,Class,Department,Subject,Status,Check-in,Minutes Late');
        for (final r in rows.cast<AttendanceCardRow>()) {
          buffer.writeln([
            r.studentName,
            r.rollNumber,
            r.className,
            r.departmentName,
            r.subjectLabel,
            r.status.label,
            r.formattedCheckIn,
            r.minutesLate?.toString() ?? '',
          ].map(_csvEscape).join(','));
        }
        break;
      case LiveOverviewMetricType.onLeaveToday:
      case LiveOverviewMetricType.pendingLeaveRequests:
        buffer.writeln('Applicant,Role,Department,Type,Date Range,Reason,Status');
        for (final r in rows.cast<LeaveCardRow>()) {
          buffer.writeln([
            r.request.requesterName,
            r.roleLabel,
            r.departmentName,
            r.request.leaveType,
            r.request.dateRange,
            r.request.reason,
            r.request.status.displayName,
          ].map(_csvEscape).join(','));
        }
        break;
      case LiveOverviewMetricType.unmarkedSlots:
      case LiveOverviewMetricType.absentFaculty:
      case LiveOverviewMetricType.activeLecturesNow:
        buffer.writeln('Period,Time,Class,Subject,Teacher,Room,Department,Marked');
        for (final r in rows.cast<SlotCardRow>()) {
          buffer.writeln([
            'P${r.slot.periodSlot}',
            r.timeRange,
            r.className,
            r.subjectName,
            r.teacherName,
            r.slot.roomName,
            r.departmentName,
            r.isMarked ? 'Marked' : 'Unmarked',
          ].map(_csvEscape).join(','));
        }
        break;
      case LiveOverviewMetricType.lowAttendanceAlerts:
        buffer.writeln('Student,Roll No,Class,Department,Attendance %,Attended,Total,Missed');
        for (final r in rows.cast<LowAttendanceRow>()) {
          buffer.writeln([
            r.studentName,
            r.rollNumber,
            r.className,
            r.departmentName,
            r.attendanceRate.toStringAsFixed(1),
            r.attendedSessions.toString(),
            r.totalSessions.toString(),
            r.missedSessions.toString(),
          ].map(_csvEscape).join(','));
        }
        break;
      case LiveOverviewMetricType.pendingTestResults:
        buffer.writeln('Title,Type,Subject,Class,Teacher,Department,Date');
        for (final r in rows.cast<PendingTestRow>()) {
          buffer.writeln([
            r.test.title,
            r.test.testType.label,
            r.subjectName,
            r.className,
            r.teacherName,
            r.departmentName,
            r.test.testDate,
          ].map(_csvEscape).join(','));
        }
        break;
    }
    return buffer.toString();
  }

  Future<void> _exportCsv(List<Object> rows) async {
    if (rows.isEmpty || _isExporting) return;
    setState(() => _isExporting = true);
    final csv = _buildCsv(rows);
    final stamp = DateFormat('yyyyMMdd_HHmm').format(DateTime.now());
    final fileName = '${widget.metricType.name}_$stamp.csv';

    try {
      final path = await saveCsvFile(fileName: fileName, content: csv);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            path != null ? 'Exported CSV to $path' : 'Downloaded $fileName',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: csv));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('CSV copied to clipboard.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  Future<void> _handleLeaveDecision(
    LeaveCardRow row,
    LeaveStatus decision,
  ) async {
    LeaveStore? leaveStore;
    try {
      leaveStore = Provider.of<LeaveStore>(context, listen: false);
    } catch (_) {
      leaveStore = null;
    }
    if (leaveStore == null) return;

    setState(() => _processingLeaveIds.add(row.request.id));
    try {
      await leaveStore.updateStatus(row.request.id, decision);
      if (!mounted) return;
      setState(() => _resolvedLeaveIds.add(row.request.id));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${row.request.requesterName}\'s request ${decision == LeaveStatus.approved ? "approved" : "rejected"}.',
          ),
          backgroundColor:
              decision == LeaveStatus.approved ? Colors.green : Colors.red,
          behavior: SnackBarBehavior.floating,
        ),
      );
      await widget.onDataChanged?.call();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not update leave request: $e'),
          backgroundColor: Theme.of(context).colorScheme.error,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _processingLeaveIds.remove(row.request.id));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final accent = widget.metricType.accentColor(colorScheme);
    final departments = _loadDepartments();
    final rows = _filteredItems();
    final dateSubtitle =
        DateFormat('EEEE, d MMMM yyyy').format(widget.snapshot.generatedAt);

    final validDeptSelection = departments.any((d) => d.id == _selectedDepartmentId)
        ? _selectedDepartmentId
        : null;

    return Column(
      children: [
        // Drawer Header
        Container(
          padding: const EdgeInsets.fromLTRB(20, 16, 12, 14),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: colorScheme.outlineVariant),
            ),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(widget.metricType.icon, color: accent, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            widget.metricType.title,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          key: const ValueKey('report-drawer-count-pill'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            '${rows.length}',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: accent,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      dateSubtitle,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (rows.isNotEmpty)
                IconButton(
                  tooltip: 'Export CSV',
                  onPressed: _isExporting ? null : () => _exportCsv(rows),
                  icon: _isExporting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.download_rounded),
                ),
              IconButton(
                key: const ValueKey('report-drawer-close'),
                tooltip: 'Close',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
        ),

        // Search & Department Filter Bar
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final searchField = TextField(
                key: const ValueKey('report-drawer-search'),
                controller: _searchController,
                onChanged: (v) => setState(() => _searchQuery = v),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: 'Search name, roll no., subject, class…',
                  prefixIcon: const Icon(Icons.search_rounded, size: 18),
                  suffixIcon: _searchQuery.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear_rounded, size: 16),
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _searchQuery = '');
                          },
                        )
                      : null,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              );

              final deptFilter = DropdownButtonFormField<String?>(
                key: const ValueKey('report-drawer-dept-filter'),
                initialValue: validDeptSelection,
                isExpanded: true,
                decoration: InputDecoration(
                  isDense: true,
                  labelText: 'Department',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                ),
                hint: const Text('All Departments'),
                items: [
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('All Departments', overflow: TextOverflow.ellipsis),
                  ),
                  ...departments.map(
                    (d) => DropdownMenuItem<String?>(
                      value: d.id,
                      child: Text(
                        d.code.isNotEmpty ? '${d.code} — ${d.name}' : d.name,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
                onChanged: (val) => setState(() => _selectedDepartmentId = val),
              );

              if (constraints.maxWidth < 420) {
                return Column(
                  children: [
                    searchField,
                    const SizedBox(height: 10),
                    deptFilter,
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(flex: 3, child: searchField),
                  const SizedBox(width: 10),
                  Expanded(flex: 2, child: deptFilter),
                ],
              );
            },
          ),
        ),

        const Divider(height: 1),

        // Body List / Empty State
        Expanded(
          child: rows.isEmpty
              ? _buildEmptyState(theme, colorScheme, accent)
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: rows.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (_, idx) =>
                      _buildRowCard(rows[idx], theme, colorScheme, accent),
                ),
        ),
      ],
    );
  }

  Widget _buildEmptyState(
    ThemeData theme,
    ColorScheme colorScheme,
    Color accent,
  ) {
    final hasActiveFilter =
        _searchQuery.trim().isNotEmpty || _selectedDepartmentId != null;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              hasActiveFilter
                  ? Icons.filter_alt_off_rounded
                  : widget.metricType.icon,
              size: 48,
              color: colorScheme.outline,
            ),
            const SizedBox(height: 12),
            Text(
              hasActiveFilter
                  ? 'No matching records'
                  : widget.metricType.emptyMessage,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w500,
              ),
            ),
            if (hasActiveFilter) ...[
              const SizedBox(height: 12),
              TextButton.icon(
                onPressed: () {
                  _searchController.clear();
                  setState(() {
                    _searchQuery = '';
                    _selectedDepartmentId = null;
                  });
                },
                icon: const Icon(Icons.clear_all_rounded, size: 18),
                label: const Text('Clear filters'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildRowCard(
    Object row,
    ThemeData theme,
    ColorScheme colorScheme,
    Color accent,
  ) {
    if (row is AttendanceCardRow) {
      return _buildAttendanceRow(row, theme, colorScheme, accent);
    }
    if (row is LeaveCardRow) {
      return _buildLeaveRow(row, theme, colorScheme, accent);
    }
    if (row is SlotCardRow) {
      return _buildSlotRow(row, theme, colorScheme, accent);
    }
    if (row is LowAttendanceRow) {
      return _buildLowAttendanceRow(row, theme, colorScheme, accent);
    }
    if (row is PendingTestRow) {
      return _buildPendingTestRow(row, theme, colorScheme, accent);
    }
    return const SizedBox.shrink();
  }

  Widget _cardContainer({
    required ColorScheme colorScheme,
    required Widget child,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: child,
    );
  }

  Widget _statusChip(String label, Color color, ThemeData theme) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(
          color: color,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  Widget _buildAttendanceRow(
    AttendanceCardRow row,
    ThemeData theme,
    ColorScheme colorScheme,
    Color accent,
  ) {
    final badgeText = row.status == AttendanceStatus.late && row.minutesLate != null
        ? '${row.minutesLate}m late'
        : row.status.label;

    return _cardContainer(
      colorScheme: colorScheme,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 18,
            backgroundColor: accent.withValues(alpha: 0.16),
            child: Text(
              row.studentName.isNotEmpty
                  ? row.studentName[0].toUpperCase()
                  : '?',
              style: TextStyle(color: accent, fontWeight: FontWeight.bold),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  row.studentName,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Roll: ${row.rollNumber} • ${row.className}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${row.departmentName} • ${row.subjectLabel} • ${row.formattedCheckIn}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          _statusChip(badgeText, accent, theme),
        ],
      ),
    );
  }

  Widget _buildLeaveRow(
    LeaveCardRow row,
    ThemeData theme,
    ColorScheme colorScheme,
    Color accent,
  ) {
    final isPending = widget.metricType == LiveOverviewMetricType.pendingLeaveRequests;
    final canApprove = _canWrite(PermissionCodes.leaveApprove);
    final isBusy = _processingLeaveIds.contains(row.request.id);

    return _cardContainer(
      colorScheme: colorScheme,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  row.request.requesterName,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              _statusChip(row.roleLabel, accent, theme),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${row.departmentName} • ${row.request.leaveType} • ${row.request.dateRange}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          if (row.request.reason.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              row.request.reason,
              style: theme.textTheme.bodySmall,
            ),
          ],
          if (row.hasAttachment) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Icon(Icons.attach_file_rounded, size: 14, color: colorScheme.primary),
                const SizedBox(width: 4),
                Text(
                  'Attachment available',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colorScheme.primary,
                  ),
                ),
              ],
            ),
          ],
          if (isPending && canApprove) ...[
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton.icon(
                  onPressed: isBusy
                      ? null
                      : () => _handleLeaveDecision(row, LeaveStatus.rejected),
                  icon: const Icon(Icons.close_rounded, size: 16),
                  label: const Text('Reject'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: colorScheme.error,
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: isBusy
                      ? null
                      : () => _handleLeaveDecision(row, LeaveStatus.approved),
                  icon: isBusy
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.check_rounded, size: 16),
                  label: const Text('Approve'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSlotRow(
    SlotCardRow row,
    ThemeData theme,
    ColorScheme colorScheme,
    Color accent,
  ) {
    final canMark = _canWrite(PermissionCodes.attendanceMark);
    final isUnmarkedCard =
        widget.metricType == LiveOverviewMetricType.unmarkedSlots;
    final isAbsentFacultyCard =
        widget.metricType == LiveOverviewMetricType.absentFaculty;

    return _cardContainer(
      colorScheme: colorScheme,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _statusChip('P${row.slot.periodSlot}', accent, theme),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  row.timeRange,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              _statusChip(
                row.isMarked ? 'Marked' : 'Unmarked',
                row.isMarked ? const Color(0xFF22C55E) : const Color(0xFFF97316),
                theme,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            row.subjectName,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '${row.className} • ${row.departmentName}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            'Faculty: ${row.teacherName}${row.slot.roomName.isNotEmpty ? " • Room: ${row.slot.roomName}" : ""}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: isAbsentFacultyCard ? accent : colorScheme.onSurfaceVariant,
              fontWeight:
                  isAbsentFacultyCard ? FontWeight.w600 : FontWeight.normal,
            ),
          ),
          if (isUnmarkedCard && canMark && widget.onNavigateToAttendance != null) ...[
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                onPressed: () {
                  Navigator.of(context).pop();
                  widget.onNavigateToAttendance?.call(
                    classId: row.slot.classId,
                    subjectId: row.slot.subjectId,
                    periodSlot: row.slot.periodSlot,
                  );
                },
                icon: const Icon(Icons.fingerprint_rounded, size: 16),
                label: const Text('Mark Attendance'),
              ),
            ),
          ],
          if (isAbsentFacultyCard && widget.onNavigateToTimetable != null) ...[
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: OutlinedButton.icon(
                onPressed: () {
                  Navigator.of(context).pop();
                  widget.onNavigateToTimetable?.call();
                },
                icon: const Icon(Icons.calendar_month_rounded, size: 16),
                label: const Text('Open Timetable'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildLowAttendanceRow(
    LowAttendanceRow row,
    ThemeData theme,
    ColorScheme colorScheme,
    Color accent,
  ) {
    return _cardContainer(
      colorScheme: colorScheme,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  row.studentName,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Roll: ${row.rollNumber} • ${row.className} • ${row.departmentName}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${row.missedSessions} missed (${row.attendedSessions}/${row.totalSessions} sessions)',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          _statusChip(
            '${row.attendanceRate.toStringAsFixed(1)}%',
            accent,
            theme,
          ),
        ],
      ),
    );
  }

  Widget _buildPendingTestRow(
    PendingTestRow row,
    ThemeData theme,
    ColorScheme colorScheme,
    Color accent,
  ) {
    final canEnter = _canWrite(PermissionCodes.testManage);
    return _cardContainer(
      colorScheme: colorScheme,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  row.test.title,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              _statusChip(row.test.testType.label, accent, theme),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${row.subjectName} • ${row.className} • ${row.departmentName}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            'Test Date: ${row.test.testDate} • Faculty: ${row.teacherName}',
            style: theme.textTheme.labelSmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          if (canEnter) ...[
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                onPressed: () {
                  final nav = Navigator.of(context);
                  nav.pop();
                  if (widget.onNavigateToTests != null) {
                    widget.onNavigateToTests!(row.testWithTopics);
                  } else {
                    nav.push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            TestResultsEntryPage(test: row.testWithTopics),
                      ),
                    );
                  }
                },
                icon: const Icon(Icons.edit_note_rounded, size: 18),
                label: const Text('Enter Results'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
