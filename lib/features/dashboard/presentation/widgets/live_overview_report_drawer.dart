import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/models/department.dart';
import 'package:attendance_app/core/models/leave_request.dart';
import 'package:attendance_app/core/models/scheduled_test.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/state/auth_store.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/state/leave_store.dart';
import 'package:attendance_app/core/utils/pdf_report_service.dart';
import 'package:attendance_app/core/utils/responsive.dart';
import 'package:attendance_app/core/widgets/themed_dropdown.dart';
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
  })?
  onNavigateToAttendance;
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
    })?
    onNavigateToAttendance,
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
        builder: (_) => FractionallySizedBox(heightFactor: 0.92, child: drawer),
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
        final curved = CurvedAnimation(
          parent: anim,
          curve: Curves.easeOutCubic,
        );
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
  bool _didInitDeptFilter = false;
  final Set<String> _processingLeaveIds = {};
  final Set<String> _resolvedLeaveIds = {};
  bool _isExporting = false;

  LiveOverviewScope get _scope => widget.snapshot.scope;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_didInitDeptFilter) return;
    _didInitDeptFilter = true;
    final departments = _loadDepartments();
    if (!_scope.isInstituteWide && departments.isNotEmpty) {
      _selectedDepartmentId = departments.first.id;
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  bool _canWrite(String permissionCode, {String? departmentId}) {
    final uid = _effectiveUserId();
    if (uid == null || uid.isEmpty) return false;
    try {
      final authStore = Provider.of<AuthStore>(context, listen: false);
      return authStore.hasPermission(
        permissionCode,
        departmentId: departmentId,
      );
    } catch (_) {
      return PermissionService.instance.hasPermission(
        permissionCode,
        userId: uid,
        departmentId: departmentId,
      );
    }
  }

  bool _canApproveLeave(LeaveCardRow row) =>
      _scope.allowsDepartment(row.departmentId) &&
      _canWrite(PermissionCodes.leaveApprove, departmentId: row.departmentId);

  String? _effectiveUserId() {
    try {
      final authStore = Provider.of<AuthStore>(context, listen: false);
      return authStore.currentUser?.id ??
          PermissionService.instance.currentUserId;
    } catch (_) {
      return PermissionService.instance.currentUserId;
    }
  }

  List<Department> _loadDepartments() {
    List<Department> all;
    InstituteStore? instituteStore;
    try {
      instituteStore = Provider.of<InstituteStore>(context, listen: false);
      all = instituteStore.activeDepartments.isNotEmpty
          ? instituteStore.activeDepartments
          : instituteStore.departments;
    } catch (_) {
      all = const [];
    }
    if (_scope.isInstituteWide) return all;
    if (_scope.isDepartmentScoped) {
      return all.where((d) => _scope.departmentIds.contains(d.id)).toList();
    }
    if (_scope.isRegularTeacher) {
      final classDepartmentIds =
          instituteStore?.classes
              .where((c) => _scope.allowedClassIds.contains(c.id))
              .map((c) => c.departmentId)
              .whereType<String>()
              .toSet() ??
          const <String>{};
      return all.where((d) => classDepartmentIds.contains(d.id)).toList();
    }
    return const [];
  }

  bool _matchesDept(String? deptId) {
    if (_scope.isDenied) return false;
    if (!_scope.isInstituteWide && _scope.isDepartmentScoped) {
      if (deptId == null ||
          deptId.isEmpty ||
          !_scope.departmentIds.contains(deptId)) {
        return false;
      }
    }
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
            .where(
              (r) =>
                  _matchesDept(r.departmentId) &&
                  (q.isEmpty || r.matchesQuery(q)),
            )
            .toList();
      case LiveOverviewMetricType.absentToday:
        return widget.snapshot.absentRows
            .where(
              (r) =>
                  _matchesDept(r.departmentId) &&
                  (q.isEmpty || r.matchesQuery(q)),
            )
            .toList();
      case LiveOverviewMetricType.lateToday:
        return widget.snapshot.lateRows
            .where(
              (r) =>
                  _matchesDept(r.departmentId) &&
                  (q.isEmpty || r.matchesQuery(q)),
            )
            .toList();
      case LiveOverviewMetricType.onLeaveToday:
        return widget.snapshot.onLeaveRows
            .where(
              (r) =>
                  _matchesDept(r.departmentId) &&
                  (q.isEmpty || r.matchesQuery(q)),
            )
            .toList();
      case LiveOverviewMetricType.unmarkedSlots:
        return widget.snapshot.unmarkedSlotRows
            .where(
              (r) =>
                  _matchesDept(r.departmentId) &&
                  (q.isEmpty || r.matchesQuery(q)),
            )
            .toList();
      case LiveOverviewMetricType.pendingLeaveRequests:
        return widget.snapshot.pendingLeaveRows
            .where(
              (r) =>
                  !_resolvedLeaveIds.contains(r.request.id) &&
                  _matchesDept(r.departmentId) &&
                  (q.isEmpty || r.matchesQuery(q)),
            )
            .toList();
      case LiveOverviewMetricType.lowAttendanceAlerts:
        return widget.snapshot.lowAttendanceRows
            .where(
              (r) =>
                  _matchesDept(r.departmentId) &&
                  (q.isEmpty || r.matchesQuery(q)),
            )
            .toList();
      case LiveOverviewMetricType.absentFaculty:
        return widget.snapshot.absentFacultyRows
            .where(
              (r) =>
                  _matchesDept(r.departmentId) &&
                  (q.isEmpty || r.matchesQuery(q)),
            )
            .toList();
      case LiveOverviewMetricType.activeLecturesNow:
        return widget.snapshot.activeLectureRows
            .where(
              (r) =>
                  _matchesDept(r.departmentId) &&
                  (q.isEmpty || r.matchesQuery(q)),
            )
            .toList();
      case LiveOverviewMetricType.pendingTestResults:
        return widget.snapshot.pendingTestRows
            .where(
              (r) =>
                  _matchesDept(r.departmentId) &&
                  (q.isEmpty || r.matchesQuery(q)),
            )
            .toList();
    }
  }

  Future<void> _exportPdf(List<Object> rows) async {
    if (rows.isEmpty || _isExporting) return;
    setState(() => _isExporting = true);

    final now = DateTime.now();
    final stamp = DateFormat('yyyyMMdd_HHmm').format(now);
    final fileName = '${widget.metricType.name}_$stamp.pdf';

    final departments = _loadDepartments();
    final selectedDept = _selectedDepartmentId == null
        ? null
        : departments.where((d) => d.id == _selectedDepartmentId).firstOrNull;
    final deptLabel = selectedDept != null
        ? (selectedDept.code.isNotEmpty
              ? '${selectedDept.code} - ${selectedDept.name}'
              : selectedDept.name)
        : (_scope.isInstituteWide ? 'All Departments' : 'Assigned Scope');
    final queryLabel = _searchQuery.trim().isNotEmpty
        ? ' | Search: "${_searchQuery.trim()}"'
        : '';
    final dateLabel = DateFormat('EEEE, d MMMM yyyy')
        .format(widget.snapshot.generatedAt);
    final subtitle = '$dateLabel | $deptLabel$queryLabel';

    List<String> headers;
    final tableRows = <List<String>>[];
    final defaulterIndices = <int>{};
    var rightAlignedCols = <int>{};
    int? statusColIndex;
    final kpis = <PdfKpiItem>[
      PdfKpiItem(label: 'Total Records', value: '${rows.length}'),
      PdfKpiItem(
        label: 'Department',
        value: selectedDept?.code.isNotEmpty == true
            ? selectedDept!.code
            : (selectedDept?.name ??
                  (_scope.isInstituteWide ? 'All' : 'Scoped')),
      ),
    ];

    switch (widget.metricType) {
      case LiveOverviewMetricType.presentToday:
      case LiveOverviewMetricType.absentToday:
      case LiveOverviewMetricType.lateToday:
        headers = const [
          'Student',
          'Roll No',
          'Class',
          'Dept',
          'Subject',
          'Status',
          'Check-in',
          'Late (m)',
        ];
        rightAlignedCols = const {7};
        statusColIndex = 5;
        final attRows = rows.cast<AttendanceCardRow>();
        var lateCount = 0;
        for (final r in attRows) {
          if (r.minutesLate != null && r.minutesLate! > 0) lateCount++;
          tableRows.add([
            r.studentName,
            r.rollNumber,
            r.className,
            r.departmentName,
            r.subjectLabel,
            r.status.label,
            r.formattedCheckIn,
            r.minutesLate?.toString() ?? '-',
          ]);
        }
        kpis.add(
          PdfKpiItem(
            label: 'Report Date',
            value: DateFormat('dd MMM yyyy')
                .format(widget.snapshot.generatedAt),
          ),
        );
        kpis.add(
          PdfKpiItem(
            label: widget.metricType == LiveOverviewMetricType.lateToday
                ? 'With Late Mins'
                : 'Status',
            value: widget.metricType == LiveOverviewMetricType.lateToday
                ? '$lateCount'
                : widget.metricType.title.replaceAll(' Today', ''),
          ),
        );
        break;

      case LiveOverviewMetricType.onLeaveToday:
      case LiveOverviewMetricType.pendingLeaveRequests:
        headers = const [
          'Applicant',
          'Role',
          'Dept',
          'Type',
          'Date Range',
          'Reason',
          'Status',
        ];
        statusColIndex = 6;
        final leaveRows = rows.cast<LeaveCardRow>();
        for (final r in leaveRows) {
          tableRows.add([
            r.request.requesterName,
            r.roleLabel,
            r.departmentName,
            r.request.leaveType,
            r.request.dateRange,
            r.request.reason,
            r.request.status.displayName,
          ]);
        }
        kpis.add(
          PdfKpiItem(
            label: 'Report Date',
            value: DateFormat('dd MMM yyyy')
                .format(widget.snapshot.generatedAt),
          ),
        );
        break;

      case LiveOverviewMetricType.unmarkedSlots:
      case LiveOverviewMetricType.absentFaculty:
      case LiveOverviewMetricType.activeLecturesNow:
        headers = const [
          'Period',
          'Time',
          'Class',
          'Subject',
          'Teacher',
          'Room',
          'Dept',
          'Status',
        ];
        statusColIndex = 7;
        final slotRows = rows.cast<SlotCardRow>();
        var markedCount = 0;
        var unmarkedCount = 0;
        for (final r in slotRows) {
          if (r.isMarked) {
            markedCount++;
          } else {
            unmarkedCount++;
          }
          tableRows.add([
            'P${r.slot.periodSlot}',
            r.timeRange,
            r.className,
            r.subjectName,
            r.teacherName,
            r.slot.roomName,
            r.departmentName,
            r.isMarked ? 'Marked' : 'Unmarked',
          ]);
        }
        kpis.add(PdfKpiItem(label: 'Marked', value: '$markedCount'));
        kpis.add(
          PdfKpiItem(
            label: 'Unmarked',
            value: '$unmarkedCount',
            valueColor: unmarkedCount > 0 ? PdfReportService.dangerText : null,
            backgroundColor: unmarkedCount > 0
                ? PdfReportService.dangerTint
                : null,
          ),
        );
        break;

      case LiveOverviewMetricType.lowAttendanceAlerts:
        headers = const [
          'Roll No',
          'Student',
          'Class',
          'Dept',
          'Total',
          'Attended',
          'Missed',
          'Rate %',
          'Status',
        ];
        rightAlignedCols = const {4, 5, 6, 7};
        statusColIndex = 8;
        final lowRows = rows.cast<LowAttendanceRow>();
        var rateSum = 0.0;
        for (var i = 0; i < lowRows.length; i++) {
          final r = lowRows[i];
          rateSum += r.attendanceRate;
          if (r.attendanceRate < 75) {
            defaulterIndices.add(i);
          }
          tableRows.add([
            r.rollNumber,
            r.studentName,
            r.className,
            r.departmentName,
            '${r.totalSessions}',
            '${r.attendedSessions}',
            '${r.missedSessions}',
            '${r.attendanceRate.toStringAsFixed(1)}%',
            r.attendanceRate < 75 ? 'Defaulter (<75%)' : 'OK',
          ]);
        }
        final avgRate = lowRows.isNotEmpty ? rateSum / lowRows.length : 0.0;
        kpis.add(
          PdfKpiItem(
            label: 'Avg Attendance',
            value: '${avgRate.toStringAsFixed(1)}%',
            valueColor: PdfReportService.dangerText,
            backgroundColor: PdfReportService.dangerTint,
          ),
        );
        kpis.add(
          PdfKpiItem(
            label: 'Defaulters (<75%)',
            value: '${defaulterIndices.length}',
            valueColor: PdfReportService.dangerText,
            backgroundColor: PdfReportService.dangerTint,
          ),
        );
        break;

      case LiveOverviewMetricType.pendingTestResults:
        headers = const [
          'Title',
          'Type',
          'Subject',
          'Class',
          'Teacher',
          'Dept',
          'Date',
        ];
        final testRows = rows.cast<PendingTestRow>();
        for (final r in testRows) {
          tableRows.add([
            r.test.title,
            r.test.testType.label,
            r.subjectName,
            r.className,
            r.teacherName,
            r.departmentName,
            r.test.testDate,
          ]);
        }
        kpis.add(
          PdfKpiItem(
            label: 'Report Date',
            value: DateFormat('dd MMM yyyy')
                .format(widget.snapshot.generatedAt),
          ),
        );
        break;
    }

    try {
      await PdfReportService.exportTablePdf(
        fileName: fileName,
        reportTitle: widget.metricType.title,
        subtitle: subtitle,
        kpis: kpis,
        headers: headers,
        rows: tableRows,
        defaulterRowIndices: defaulterIndices.isNotEmpty
            ? defaulterIndices
            : null,
        rightAlignedColumns: rightAlignedCols,
        statusColumnIndex: statusColIndex,
        generatedAt: now,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('PDF export failed: $e'),
          backgroundColor: Theme.of(context).colorScheme.error,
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
    if (!_canApproveLeave(row)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text(
              'You are not authorized to update this leave request.',
            ),
            backgroundColor: Theme.of(context).colorScheme.error,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }

    LeaveStore? leaveStore;
    try {
      leaveStore = Provider.of<LeaveStore>(context, listen: false);
    } catch (_) {
      leaveStore = null;
    }
    if (leaveStore == null) return;

    setState(() => _processingLeaveIds.add(row.request.id));
    try {
      await leaveStore.updateStatus(
        row.request.id,
        decision,
        departmentId: row.departmentId,
      );
      if (!mounted) return;
      setState(() => _resolvedLeaveIds.add(row.request.id));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${row.request.requesterName}\'s request ${decision == LeaveStatus.approved ? "approved" : "rejected"}.',
          ),
          backgroundColor: decision == LeaveStatus.approved
              ? Colors.green
              : Colors.red,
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
    final dateSubtitle = DateFormat('EEEE, d MMMM yyyy')
        .format(widget.snapshot.generatedAt);

    final validDeptSelection =
        departments.any((d) => d.id == _selectedDepartmentId)
        ? _selectedDepartmentId
        : (_scope.isInstituteWide ? null : departments.firstOrNull?.id);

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
                  tooltip: 'Export PDF',
                  onPressed: _isExporting ? null : () => _exportPdf(rows),
                  icon: _isExporting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.picture_as_pdf_outlined),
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

              final deptFilter = AppDropdownButtonFormField<String?>(
                key: const ValueKey('report-drawer-dept-filter'),
                initialValue: validDeptSelection,
                isExpanded: true,
                decoration: InputDecoration(
                  isDense: true,
                  labelText: 'Department',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                ),
                hintText: _scope.isInstituteWide
                    ? 'All Departments'
                    : 'Assigned Department',
                items: [
                  if (_scope.isInstituteWide)
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text(
                        'All Departments',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ...departments.map(
                    (d) => DropdownMenuItem<String?>(
                      value: d.id,
                      child: Text(
                        d.code.isNotEmpty ? '${d.code} - ${d.name}' : d.name,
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
    final departments = _loadDepartments();
    final defaultDeptId = _scope.isInstituteWide
        ? null
        : departments.firstOrNull?.id;
    final hasActiveFilter =
        _searchQuery.trim().isNotEmpty ||
        _selectedDepartmentId != defaultDeptId;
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
                    _selectedDepartmentId = defaultDeptId;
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
    final badgeText =
        row.status == AttendanceStatus.late && row.minutesLate != null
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
                  'Roll: ${row.rollNumber} | ${row.className}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${row.departmentName} | ${row.subjectLabel} | ${row.formattedCheckIn}',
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
    final isPending =
        widget.metricType == LiveOverviewMetricType.pendingLeaveRequests;
    final canApprove = _canApproveLeave(row);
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
            '${row.departmentName} | ${row.request.leaveType} | ${row.request.dateRange}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          if (row.request.reason.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(row.request.reason, style: theme.textTheme.bodySmall),
          ],
          if (row.hasAttachment) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Icon(
                  Icons.attach_file_rounded,
                  size: 14,
                  color: colorScheme.primary,
                ),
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
    final canMark =
        _scope.allowsSlot(row.slot, departmentId: row.departmentId) &&
        _canWrite(
          PermissionCodes.attendanceMark,
          departmentId: row.departmentId,
        );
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
                row.isMarked
                    ? const Color(0xFF22C55E)
                    : const Color(0xFFF97316),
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
            '${row.className} | ${row.departmentName}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            'Faculty: ${row.teacherName}${row.slot.roomName.isNotEmpty ? " | Room: ${row.slot.roomName}" : ""}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: isAbsentFacultyCard
                  ? accent
                  : colorScheme.onSurfaceVariant,
              fontWeight: isAbsentFacultyCard
                  ? FontWeight.w600
                  : FontWeight.normal,
            ),
          ),
          if (isUnmarkedCard &&
              canMark &&
              widget.onNavigateToAttendance != null) ...[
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
                  'Roll: ${row.rollNumber} | ${row.className} | ${row.departmentName}',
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
    final hasOwnerOrDeptAccess =
        _scope.isInstituteWide ||
        (_scope.isDepartmentScoped &&
            row.departmentId != null &&
            row.departmentId!.isNotEmpty &&
            _scope.departmentIds.contains(row.departmentId)) ||
        (_scope.isRegularTeacher &&
            _scope.teacherId != null &&
            row.test.teacherId == _scope.teacherId);
    final canEnter =
        hasOwnerOrDeptAccess &&
        _canWrite(PermissionCodes.testManage, departmentId: row.departmentId);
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
            '${row.subjectName} | ${row.className} | ${row.departmentName}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            'Test Date: ${row.test.testDate} | Faculty: ${row.teacherName}',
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
