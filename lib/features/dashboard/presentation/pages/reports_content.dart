import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/state/attendance_store.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/utils/csv_export_service.dart';
import 'package:attendance_app/core/utils/responsive.dart';
import 'package:attendance_app/core/widgets/permission_guard.dart';
import 'package:attendance_app/core/widgets/themed_dropdown.dart';

/// Comprehensive Reports page offering 4 distinct views:
/// 1. Student Report: Breakdown across all enrolled subjects
/// 2. Subject Report: Hierarchy-driven session logs and subject attendance rate
/// 3. Class/Year Report: Class-level breakdown across all subjects
/// 4. Trends & Charts: Monthly trend line chart, class bar comparison, and top attenders
class ReportsContent extends StatefulWidget {
  const ReportsContent({super.key});

  @override
  State<ReportsContent> createState() => _ReportsContentState();
}

class _ReportsContentState extends State<ReportsContent>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  // General Analytics Data
  List<Map<String, dynamic>> _monthlyTrend = [];
  List<Map<String, dynamic>> _classComparison = [];
  List<Map<String, dynamic>> _topAttenders = [];
  bool _isLoadingAnalytics = true;

  // View 1: Student Report
  String? _selectedStudentId;
  List<Map<String, dynamic>> _studentSubjectRecords = [];
  bool _isLoadingStudentReport = false;

  // View 2: Subject Report
  String? _subjectReportDeptId;
  String? _subjectReportClassId;
  String _subjectReportYear = AcademicYears.firstYear;
  String? _subjectReportSubjectId;
  List<Map<String, dynamic>> _subjectSessionHistory = [];
  bool _isLoadingSubjectReport = false;

  // View 3: Class Report
  String? _classReportClassId;
  List<Map<String, dynamic>> _classSubjectSummary = [];
  bool _isLoadingClassReport = false;

  // CSV export state
  bool _isExporting = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadGeneralAnalytics();
      _initReportSelections();
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  void _initReportSelections() {
    final store = context.read<InstituteStore>();

    // Init Student
    if (store.students.isNotEmpty) {
      _selectedStudentId = store.students.first.id;
      _loadStudentReport(_selectedStudentId!);
    }

    // Init Subject Report Cascades
    if (store.activeDepartments.isNotEmpty) {
      _subjectReportDeptId = store.activeDepartments.first.id;
      final deptClasses = store.classesForDepartment(_subjectReportDeptId);
      if (deptClasses.isNotEmpty) {
        _subjectReportClassId = deptClasses.first.id;
        _classReportClassId = deptClasses.first.id;
        final classSubjects = store.subjectsForClassAndYear(
          _subjectReportClassId!,
          _subjectReportYear,
        );
        if (classSubjects.isNotEmpty) {
          _subjectReportSubjectId = classSubjects.first.id;
          _loadSubjectReport(_subjectReportSubjectId!);
        }
        _loadClassReport(_classReportClassId!);
      }
    }
  }

  Future<void> _loadGeneralAnalytics() async {
    final store = context.read<AttendanceStore>();
    final trend = await store.monthlyTrend();
    final comparison = await store.classComparison();
    final top = await store.topAttenders();

    if (!mounted) return;
    setState(() {
      _monthlyTrend = trend;
      _classComparison = comparison;
      _topAttenders = top;
      _isLoadingAnalytics = false;
    });
  }

  Future<void> _loadStudentReport(String studentId) async {
    setState(() => _isLoadingStudentReport = true);
    final attendanceStore = context.read<AttendanceStore>();
    final data = await attendanceStore.getStudentAttendanceBySubject(studentId);
    if (!mounted) return;
    setState(() {
      _studentSubjectRecords = data;
      _isLoadingStudentReport = false;
    });
  }

  Future<void> _loadSubjectReport(String subjectId) async {
    setState(() => _isLoadingSubjectReport = true);
    final attendanceStore = context.read<AttendanceStore>();
    final history = await attendanceStore.getSubjectSessionHistory(subjectId);
    if (!mounted) return;
    setState(() {
      _subjectSessionHistory = history;
      _isLoadingSubjectReport = false;
    });
  }

  Future<void> _loadClassReport(String classId) async {
    setState(() => _isLoadingClassReport = true);
    final attendanceStore = context.read<AttendanceStore>();
    final summary =
        await attendanceStore.getSubjectAttendanceSummary(classId: classId);
    if (!mounted) return;
    setState(() {
      _classSubjectSummary = summary;
      _isLoadingClassReport = false;
    });
  }

  // ---------------------------------------------------------------------------
  // Dropdown safety helpers
  // ---------------------------------------------------------------------------

  /// Deduplicates [DropdownMenuItem]s by their [value], keeping the first
  /// occurrence. Prevents the Flutter assertion:
  /// "2 or more [DropdownMenuItem]s were detected with the same value".
  List<DropdownMenuItem<T>> _dedupeItems<T>(List<DropdownMenuItem<T>> items) {
    final seen = <T>{};
    final result = <DropdownMenuItem<T>>[];
    for (final item in items) {
      final value = item.value;
      if (value != null && seen.add(value)) {
        result.add(item);
      }
    }
    return result;
  }

  /// Returns [currentValue] if it exists among [items]; otherwise falls back to
  /// the first item's value, or [null] if the list is empty. Prevents the
  /// Flutter assertion:
  /// "There should be exactly one item with [DropdownButton]'s value".
  T? _safeValue<T>(List<DropdownMenuItem<T>> items, T? currentValue) {
    if (items.isEmpty) return null;
    if (currentValue != null &&
        items.any((item) => item.value == currentValue)) {
      return currentValue;
    }
    return items.first.value;
  }

  // ---------------------------------------------------------------------------
  // CSV Export
  // ---------------------------------------------------------------------------

  Future<void> _exportCsv() async {
    setState(() => _isExporting = true);
    try {
      final instituteStore = context.read<InstituteStore>();
      final attendanceStore = context.read<AttendanceStore>();
      final students = instituteStore.students;
      if (students.isEmpty) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No students to export.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }

      final summary =
          await attendanceStore.getAllStudentsAttendanceSummary();
      if (!mounted) return;

      final now = DateTime.now();
      final fileName =
          'attendance_report_${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}.csv';

      final lines = <String>[];
      lines.add(
        'Student Name,Roll No,Class,Department,Year,Total Sessions,Attended,Absent,Attendance %,Status',
      );
      for (final row in summary) {
        final name = row['name'] as String? ?? '';
        final rollNo = row['roll_number'] as String? ?? '';
        final className = row['className'] as String? ?? '—';
        final deptCode = row['departmentCode'] as String? ?? '—';
        final year = row['current_year'] as String? ?? '—';
        final totalSessions = (row['totalSessions'] as int? ?? 0);
        final attendedSessions = (row['attendedSessions'] as int? ?? 0);
        final absentSessions = totalSessions - attendedSessions;
        final rate = totalSessions > 0
            ? ((row['attendanceRate'] as num?)?.toDouble() ?? 0.0)
            : 0.0;
        final isDefaulter = rate < 75 && totalSessions > 0;
        final status = isDefaulter
            ? 'Defaulter (<75%)'
            : (totalSessions > 0 ? 'OK' : 'No data');
        lines.add(
          '"$name","$rollNo","$className","$deptCode","$year",$totalSessions,$attendedSessions,$absentSessions,${rate.toStringAsFixed(1)},$status',
        );
      }
      final csv = lines.join('\n');

      final path = await saveCsvFile(fileName: fileName, content: csv);

      if (!mounted) return;
      if (path != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('CSV exported to $path'),
            backgroundColor: Colors.green.shade700,
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 4),
          ),
        );
      } else {
        // Web: download triggered by the service
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text(
              'CSV report downloaded (check your Downloads folder).',
            ),
            backgroundColor: Colors.green.shade700,
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 4),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Export failed: $e'),
          backgroundColor: Theme.of(context).colorScheme.error,
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 4),
        ),
      );
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isMobile = AppResponsive.isMobileWidth(constraints.maxWidth);
          final hPad = isMobile ? 16.0 : 20.0;

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              Padding(
                padding: EdgeInsets.fromLTRB(hPad, isMobile ? 12 : 16, hPad, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ResponsivePageHeader(
                      title: Text(
                        'Reports & Analytics',
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      subtitle: Text(
                        'Academic attendance reports and institutional insights',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      actions: [
                        PermissionGuard(
                          permission: PermissionCodes.reportView,
                          child: Tooltip(
                            message: 'Export CSV',
                            child: isMobile
                                ? OutlinedButton.icon(
                                    icon: _isExporting
                                        ? const SizedBox(
                                            width: 16,
                                            height: 16,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : const Icon(
                                            Icons.file_download_outlined,
                                            size: 18,
                                          ),
                                    label: const Text('Export CSV'),
                                    onPressed: _isExporting ? null : _exportCsv,
                                  )
                                : IconButton(
                                    icon: _isExporting
                                        ? const SizedBox(
                                            width: 20,
                                            height: 20,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : const Icon(
                                            Icons.file_download_outlined,
                                          ),
                                    onPressed: _isExporting ? null : _exportCsv,
                                  ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                  ],
                ),
              ),
              TabBar(
                controller: _tabController,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                padding: EdgeInsets.symmetric(horizontal: isMobile ? 8 : 12),
                tabs: const [
                  Tab(icon: Icon(Icons.person_outline), text: 'Student Report'),
                  Tab(icon: Icon(Icons.book_outlined), text: 'Subject Report'),
                  Tab(icon: Icon(Icons.class_outlined), text: 'Class Report'),
                  Tab(icon: Icon(Icons.analytics_outlined), text: 'Trends & Charts'),
                ],
              ),

              // Tab Views
              Expanded(
                child: PermissionGuard(
                  permission: PermissionCodes.reportView,
                  fallback: const SizedBox.shrink(),
                  child: TabBarView(
                    controller: _tabController,
                    children: [
                      _buildStudentReportTab(theme, colorScheme),
                      _buildSubjectReportTab(theme, colorScheme),
                      _buildClassReportTab(theme, colorScheme),
                      _buildTrendsTab(theme, colorScheme),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Tab 1: Student Report
  // ---------------------------------------------------------------------------

  Widget _buildStudentReportTab(ThemeData theme, ColorScheme colorScheme) {
    final instituteStore = context.watch<InstituteStore>();
    final students = instituteStore.students;

    if (students.isEmpty) {
      return _emptyPlaceholder('No students enrolled in the system');
    }

    final selectedStudent = students
        .where((s) => s.id == _selectedStudentId)
        .firstOrNull ??
        students.first;

    // --- Student dropdown (deduped + safe value) ---
    final studentItems = _dedupeItems<String>(
      students
          .map(
            (s) => DropdownMenuItem<String>(
              value: s.id,
              child: Text(
                '${s.name} (${s.rollNumber}) — ${instituteStore.classLabel(s.classId)}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
          )
          .toList(),
    );
    final safeStudentId =
        _safeValue<String>(studentItems, selectedStudent.id);

    final studentClass = instituteStore.classById(selectedStudent.classId);
    final studentDept =
        instituteStore.departmentById(selectedStudent.departmentId ?? studentClass?.departmentId);

    // Compute student aggregate
    final totalSessions = _studentSubjectRecords.fold<int>(
        0, (sum, r) => sum + ((r['totalSessions'] as int?) ?? 0));
    final attendedSessions = _studentSubjectRecords.fold<int>(
        0, (sum, r) => sum + ((r['attendedCount'] as int?) ?? 0));
    final overallRate = totalSessions > 0
        ? (attendedSessions / totalSessions * 100)
        : 0.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isMobile = AppResponsive.isMobileWidth(constraints.maxWidth);
        final rateBadge = Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: (overallRate >= 75
                    ? Colors.green
                    : (overallRate >= 50 ? Colors.orange : Colors.red))
                .withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            children: [
              Text(
                '${overallRate.toStringAsFixed(1)}%',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: overallRate >= 75
                      ? Colors.green.shade800
                      : (overallRate >= 50
                          ? Colors.orange.shade800
                          : Colors.red.shade800),
                ),
              ),
              const Text(
                'Overall',
                style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600),
              ),
            ],
          ),
        );

        final studentInfoRow = Row(
          children: [
            CircleAvatar(
              radius: 24,
              backgroundColor: colorScheme.primaryContainer,
              child: Text(
                selectedStudent.initials,
                style: TextStyle(
                  color: colorScheme.onPrimaryContainer,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    selectedStudent.name,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    'Roll: ${selectedStudent.rollNumber}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  Text(
                    '${studentClass?.displayName ?? 'Unassigned'} • Dept: ${studentDept?.code ?? 'General'} • Year: ${selectedStudent.currentYear}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.primary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
            if (!isMobile) ...[
              const SizedBox(width: 12),
              rateBadge,
            ],
          ],
        );

        return SingleChildScrollView(
          padding: AppResponsive.pagePadding(constraints.maxWidth, bottom: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Student Selector & Info Card
                Card(
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: colorScheme.outlineVariant),
                ),
                child: Padding(
                  padding: AppResponsive.cardPadding(constraints.maxWidth),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AppDropdownButtonFormField<String>(
                        key: ValueKey('rep_stu_$safeStudentId'),
                        initialValue: safeStudentId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Select Student',
                          hintText: 'No students available',
                          prefixIcon: Icon(Icons.person_search_rounded),
                        ),
                        items: studentItems,
                        onChanged: (val) {
                          if (val == null) return;
                          setState(() => _selectedStudentId = val);
                          _loadStudentReport(val);
                        },
                      ),
                      const SizedBox(height: 14),
                      studentInfoRow,
                      if (isMobile) ...[
                        const SizedBox(height: 12),
                        rateBadge,
                      ],
                    ],
                  ),
                ),
              ),
          const SizedBox(height: 16),

          // Subject Breakdown Table
          Text(
            'Enrolled Subjects Attendance Breakdown',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),

          if (_isLoadingStudentReport)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: CircularProgressIndicator(),
              ),
            )
          else if (_studentSubjectRecords.isEmpty)
            _emptyPlaceholder('No attendance sessions recorded for this student.')
          else
            Card(
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: colorScheme.outlineVariant),
              ),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  columnSpacing: 18,
                  headingRowColor: WidgetStateProperty.all(
                    colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                  ),
                  columns: const [
                    DataColumn(label: Text('Subject')),
                    DataColumn(label: Text('Code')),
                    DataColumn(label: Text('Type')),
                    DataColumn(label: Text('Total'), numeric: true),
                    DataColumn(label: Text('Attended'), numeric: true),
                    DataColumn(label: Text('Absent'), numeric: true),
                    DataColumn(label: Text('Leave'), numeric: true),
                    DataColumn(label: Text('Rate %'), numeric: true),
                  ],
                  rows: _studentSubjectRecords.map((r) {
                    final rate = (r['attendanceRate'] as num?)?.toDouble() ?? 0.0;
                    return DataRow(
                      cells: [
                        DataCell(Text(
                          r['subjectName'] as String,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        )),
                        DataCell(Text(r['subjectCode'] as String)),
                        DataCell(Text(r['subjectType'] as String? ?? 'THEORY')),
                        DataCell(Text('${r['totalSessions']}')),
                        DataCell(Text(
                          '${r['attendedCount']}',
                          style: const TextStyle(
                              color: Colors.green, fontWeight: FontWeight.w600),
                        )),
                        DataCell(Text(
                          '${r['absentCount']}',
                          style: TextStyle(
                            color: (r['absentCount'] as int? ?? 0) > 0
                                ? Colors.red
                                : null,
                          ),
                        )),
                        DataCell(Text('${r['leaveCount']}')),
                        DataCell(
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: (rate >= 75
                                      ? Colors.green
                                      : (rate >= 50
                                          ? Colors.orange
                                          : Colors.red))
                                  .withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '${rate.toStringAsFixed(1)}%',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: rate >= 75
                                    ? Colors.green.shade800
                                    : (rate >= 50
                                        ? Colors.orange.shade800
                                        : Colors.red.shade800),
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  }).toList(),
                ),
              ),
            ),
        ],
      ),
    );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // Tab 2: Subject Report
  // ---------------------------------------------------------------------------

  Widget _buildSubjectReportTab(ThemeData theme, ColorScheme colorScheme) {
    final instituteStore = context.watch<InstituteStore>();
    final departments = instituteStore.activeDepartments;
    final classes = instituteStore.classesForDepartment(_subjectReportDeptId);
    final subjects = _subjectReportClassId != null
        ? instituteStore.subjectsForClassAndYear(
            _subjectReportClassId!, _subjectReportYear)
        : <Subject>[];

    final currentSubject =
        instituteStore.subjectById(_subjectReportSubjectId);

    // Compute subject aggregates
    final totalSessions = _subjectSessionHistory.length;
    final totalRecords = _subjectSessionHistory.fold<int>(
        0, (sum, s) => sum + ((s['totalMarked'] as int?) ?? 0));
    final totalAttended = _subjectSessionHistory.fold<int>(
        0,
        (sum, s) =>
            sum +
            ((s['presentCount'] as int?) ?? 0) +
            ((s['lateCount'] as int?) ?? 0));
    final overallSubjectRate =
        totalRecords > 0 ? (totalAttended / totalRecords * 100) : 0.0;

    // --- Department & Class dropdowns (deduped + safe values) ---
    final deptItems = _dedupeItems<String>(
      departments
          .map(
            (d) => DropdownMenuItem<String>(
              value: d.id,
              child: Text(
                '${d.code} — ${d.name}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
          )
          .toList(),
    );
    final safeDeptId =
        _safeValue<String>(deptItems, _subjectReportDeptId);
    final classItems = _dedupeItems<String>(
      classes
          .map(
            (c) => DropdownMenuItem<String>(
              value: c.id,
              child: Text(
                c.displayName,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          )
          .toList(),
    );
    final safeClassId =
        _safeValue<String>(classItems, _subjectReportClassId);

    // --- Year & Subject dropdowns (deduped + safe values) ---
    final yearItems = _dedupeItems<String>(
      AcademicYears.labels
          .map(
            (y) => DropdownMenuItem<String>(
              value: y,
              child: Text(
                y,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          )
          .toList(),
    );
    final safeYear = _safeValue<String>(yearItems, _subjectReportYear);
    final subjectSource = subjects.isNotEmpty
        ? subjects
        : (_subjectReportClassId != null
            ? instituteStore.subjectsForClassAndYear(
                _subjectReportClassId!, _subjectReportYear)
            : instituteStore.subjects);
    final subjectItems = _dedupeItems<String>(
      subjectSource
          .map(
            (s) => DropdownMenuItem<String>(
              value: s.id,
              child: Text(
                '${s.name} (${s.code})',
                overflow: TextOverflow.ellipsis,
              ),
            ),
          )
          .toList(),
    );
    final safeSubjectId =
        _safeValue<String>(subjectItems, _subjectReportSubjectId);

    return SingleChildScrollView(
      padding: AppResponsive.pagePadding(
        MediaQuery.sizeOf(context).width,
        bottom: 20,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Cascading filter card
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: colorScheme.outlineVariant),
            ),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                children: [
                  ResponsiveFormRow(
                    children: [
                      // --- Department dropdown (deduped + safe value) ---
                      AppDropdownButtonFormField<String>(
                        key: ValueKey('rep_dept_$safeDeptId'),
                        initialValue: safeDeptId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Department',
                          hintText: 'No departments available',
                          prefixIcon: Icon(Icons.apartment_rounded),
                        ),
                        items: deptItems,
                        onChanged: (val) {
                          if (val == null) return;
                          setState(() {
                            _subjectReportDeptId = val;
                            // Reset all downstream selections when department changes.
                            final deptCls =
                                instituteStore.classesForDepartment(val);
                            _subjectReportClassId =
                                deptCls.isNotEmpty ? deptCls.first.id : null;
                            _subjectReportSubjectId = null;
                            _classReportClassId = _subjectReportClassId;
                          });
                        },
                      ),
                      // --- Class dropdown (deduped + safe value) ---
                      AppDropdownButtonFormField<String>(
                        key: ValueKey('rep_cls_$safeClassId'),
                        initialValue: safeClassId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Class',
                          hintText: 'No classes available',
                          prefixIcon: Icon(Icons.class_outlined),
                        ),
                        items: classItems,
                        onChanged: (val) {
                          if (val == null) return;
                          setState(() {
                            _subjectReportClassId = val;
                            // Reset subject when class changes; subjects are
                            // filtered by both class and year.
                            _subjectReportSubjectId = null;
                            _classReportClassId = val;
                            final clsSubs =
                                instituteStore.subjectsForClassAndYear(
                              val,
                              _subjectReportYear,
                            );
                            if (clsSubs.isNotEmpty) {
                              _subjectReportSubjectId = clsSubs.first.id;
                              _loadSubjectReport(clsSubs.first.id);
                            }
                          });
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  ResponsiveFormRow(
                    flexes: const [2, 3],
                    children: [
                      // --- Year dropdown (deduped + safe value) ---
                      AppDropdownButtonFormField<String>(
                        key: ValueKey('rep_yr_$safeYear'),
                        initialValue: safeYear,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Year',
                          prefixIcon: Icon(Icons.timeline_rounded),
                          isDense: true,
                        ),
                        items: yearItems,
                        onChanged: (val) {
                          if (val == null) return;
                          setState(() {
                            _subjectReportYear = val;
                            // Subjects are filtered by year; reset subject so it
                            // is re-derived for the new year.
                            _subjectReportSubjectId = null;
                            if (_subjectReportClassId != null) {
                              final clsSubs =
                                  instituteStore.subjectsForClassAndYear(
                                _subjectReportClassId!,
                                val,
                              );
                              if (clsSubs.isNotEmpty) {
                                _subjectReportSubjectId = clsSubs.first.id;
                                _loadSubjectReport(clsSubs.first.id);
                              }
                            }
                          });
                        },
                      ),
                      // --- Subject dropdown (deduped + safe value) ---
                      AppDropdownButtonFormField<String>(
                        key: ValueKey('rep_sub_$safeSubjectId'),
                        initialValue: safeSubjectId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Subject',
                          hintText: 'Select a subject',
                          prefixIcon: Icon(Icons.menu_book_rounded),
                        ),
                        items: subjectItems,
                        onChanged: (val) {
                          if (val == null) return;
                          setState(() {
                            _subjectReportSubjectId = val;
                            // Auto-inherit class/department/year from the selected subject.
                            final subject = instituteStore.subjectById(val);
                            if (subject != null && subject.classId.isNotEmpty) {
                              final cls =
                                  instituteStore.classById(subject.classId);
                              if (cls != null) {
                                _subjectReportClassId = cls.id;
                                _subjectReportDeptId = cls.departmentId;
                                if (cls.currentYear.isNotEmpty) {
                                  _subjectReportYear = cls.currentYear;
                                }
                              }
                            }
                          });
                          _loadSubjectReport(val);
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          if (currentSubject != null) ...[
            // Subject KPI Cards
            LayoutBuilder(
              builder: (context, kpiConstraints) {
                final kpiWidth = AppResponsive.isMobileWidth(kpiConstraints.maxWidth)
                    ? (kpiConstraints.maxWidth - 12) / 2
                    : 155.0;
                return Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    _kpiCard(
                      icon: Icons.event_repeat_rounded,
                      title: 'Total Sessions',
                      value: '$totalSessions',
                      color: Colors.blue,
                      theme: theme,
                      width: kpiWidth,
                    ),
                    _kpiCard(
                      icon: Icons.people_outline_rounded,
                      title: 'Student Entries',
                      value: '$totalRecords',
                      color: Colors.deepPurple,
                      theme: theme,
                      width: kpiWidth,
                    ),
                    _kpiCard(
                      icon: Icons.percent_rounded,
                      title: 'Average Attendance',
                      value: '${overallSubjectRate.toStringAsFixed(1)}%',
                      color: overallSubjectRate >= 75
                          ? Colors.green
                          : Colors.orange,
                      theme: theme,
                      width: kpiWidth,
                    ),
                    _kpiCard(
                      icon: Icons.person_pin_circle_outlined,
                      title: 'Instructor',
                      value: currentSubject.teacherName,
                      color: Colors.teal,
                      theme: theme,
                      width: kpiWidth,
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 20),

            // Sessions History Table
            Text(
              'Session Records Log',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),

            if (_isLoadingSubjectReport)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(32),
                  child: CircularProgressIndicator(),
                ),
              )
            else if (_subjectSessionHistory.isEmpty)
              _emptyPlaceholder('No attendance sessions logged for this subject.')
            else
              Card(
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: colorScheme.outlineVariant),
                ),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: DataTable(
                    columnSpacing: 18,
                    headingRowColor: WidgetStateProperty.all(
                      colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                    ),
                    columns: const [
                      DataColumn(label: Text('Date')),
                      DataColumn(label: Text('Marked'), numeric: true),
                      DataColumn(label: Text('Present'), numeric: true),
                      DataColumn(label: Text('Late'), numeric: true),
                      DataColumn(label: Text('Absent'), numeric: true),
                      DataColumn(label: Text('Leave'), numeric: true),
                      DataColumn(label: Text('Rate %'), numeric: true),
                      DataColumn(label: Text('Topic Covered')),
                    ],
                    rows: _subjectSessionHistory.map((s) {
                      final rate = (s['attendanceRate'] as num?)?.toDouble() ?? 0.0;
                      return DataRow(
                        cells: [
                          DataCell(Text(
                            s['sessionDate'] as String? ?? '',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          )),
                          DataCell(Text('${s['totalMarked']}')),
                          DataCell(Text('${s['presentCount']}',
                              style: const TextStyle(color: Colors.green))),
                          DataCell(Text('${s['lateCount']}',
                              style: const TextStyle(color: Colors.orange))),
                          DataCell(Text('${s['absentCount']}',
                              style: const TextStyle(color: Colors.red))),
                          DataCell(Text('${s['leaveCount']}',
                              style: const TextStyle(color: Colors.blue))),
                          DataCell(Text('${rate.toStringAsFixed(1)}%')),
                          DataCell(Text(
                            (s['remarks'] as String?)?.isNotEmpty == true
                                ? s['remarks'] as String
                                : '—',
                            style: const TextStyle(fontStyle: FontStyle.italic),
                          )),
                        ],
                      );
                    }).toList(),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Tab 3: Class Report
  // ---------------------------------------------------------------------------

  Widget _buildClassReportTab(ThemeData theme, ColorScheme colorScheme) {
    final instituteStore = context.watch<InstituteStore>();
    final classes = instituteStore.classes;

    if (classes.isEmpty) {
      return _emptyPlaceholder('No classes registered');
    }

    final selectedClass = classes
        .where((c) => c.id == _classReportClassId)
        .firstOrNull ??
        classes.first;

    // --- Class dropdown (deduped + safe value) ---
    final classItems = _dedupeItems<String>(
      classes
          .map(
            (c) => DropdownMenuItem<String>(
              value: c.id,
              child: Text(
                '${c.displayName} (Sec: ${c.section}, Room: ${c.room})',
              ),
            ),
          )
          .toList(),
    );
    final safeClassId = _safeValue<String>(classItems, selectedClass.id);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Class Picker
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: colorScheme.outlineVariant),
            ),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                children: [
                  AppDropdownButtonFormField<String>(
                    key: ValueKey('rep_cls_pick_$safeClassId'),
                    initialValue: safeClassId,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: 'Select Class & Year',
                      prefixIcon: Icon(Icons.class_rounded),
                    ),
                    items: classItems,
                    onChanged: (val) {
                      if (val == null) return;
                      setState(() => _classReportClassId = val);
                      _loadClassReport(val);
                    },
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          Text(
            'Subjects Summary for ${selectedClass.displayName}',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),

          if (_isLoadingClassReport)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: CircularProgressIndicator(),
              ),
            )
          else if (_classSubjectSummary.isEmpty)
            _emptyPlaceholder('No subjects or attendance data found for this class.')
          else
            Card(
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: colorScheme.outlineVariant),
              ),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  columnSpacing: 20,
                  headingRowColor: WidgetStateProperty.all(
                    colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                  ),
                  columns: const [
                    DataColumn(label: Text('Subject')),
                    DataColumn(label: Text('Code')),
                    DataColumn(label: Text('Year')),
                    DataColumn(label: Text('Total Marked'), numeric: true),
                    DataColumn(label: Text('Present'), numeric: true),
                    DataColumn(label: Text('Attendance %'), numeric: true),
                  ],
                  rows: _classSubjectSummary.map((sub) {
                    final pct = (sub['percentage'] as num?)?.toDouble() ?? 0.0;
                    return DataRow(
                      cells: [
                        DataCell(Text(
                          sub['name'] as String,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        )),
                        DataCell(Text(sub['code'] as String)),
                        DataCell(Text(sub['year'] as String? ?? '—')),
                        DataCell(Text('${sub['total']}')),
                        DataCell(Text(
                          '${sub['present']}',
                          style: const TextStyle(color: Colors.green),
                        )),
                        DataCell(
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: (pct >= 75
                                      ? Colors.green
                                      : (pct >= 50
                                          ? Colors.orange
                                          : Colors.red))
                                  .withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '${pct.toStringAsFixed(1)}%',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: pct >= 75
                                    ? Colors.green.shade800
                                    : (pct >= 50
                                        ? Colors.orange.shade800
                                        : Colors.red.shade800),
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  }).toList(),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Tab 4: Overall Trends & Charts
  // ---------------------------------------------------------------------------

  Widget _buildTrendsTab(ThemeData theme, ColorScheme colorScheme) {
    if (_isLoadingAnalytics) {
      return const Center(child: CircularProgressIndicator());
    }

    return RefreshIndicator(
      onRefresh: _loadGeneralAnalytics,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Monthly Trend Line Chart
            _sectionTitle('Monthly Attendance Trend'),
            const SizedBox(height: 12),
            _buildMonthlyTrendChart(colorScheme),
            const SizedBox(height: 28),

            // Class Comparison Bar Chart
            _sectionTitle('Attendance by Class'),
            const SizedBox(height: 12),
            _buildClassComparisonChart(colorScheme),
            const SizedBox(height: 28),

            // Top Attenders Table
            _sectionTitle('Top Attenders This Month'),
            const SizedBox(height: 12),
            _buildTopAttendersTable(theme, colorScheme),
          ],
        ),
      ),
    );
  }

  Widget _sectionTitle(String title) {
    return Text(
      title,
      style: Theme.of(context).textTheme.titleMedium?.copyWith(
        fontWeight: FontWeight.bold,
      ),
    );
  }

  Widget _buildMonthlyTrendChart(ColorScheme colorScheme) {
    if (_monthlyTrend.isEmpty ||
        _monthlyTrend.every((m) => (m['rate'] as double) == 0)) {
      return _emptyPlaceholder('No attendance data for the trend chart');
    }

    return SizedBox(
      height: 220,
      child: LineChart(
        LineChartData(
          minY: 0,
          maxY: 100,
          lineBarsData: [
            LineChartBarData(
              spots: List.generate(
                _monthlyTrend.length,
                (i) => FlSpot(i.toDouble(), (_monthlyTrend[i]['rate'] as double)),
              ),
              isCurved: true,
              color: colorScheme.primary,
              barWidth: 3,
              dotData: const FlDotData(show: true),
              belowBarData: BarAreaData(
                show: true,
                color: colorScheme.primary.withValues(alpha: 0.1),
              ),
            ),
          ],
          titlesData: FlTitlesData(
            topTitles:
                const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            rightTitles:
                const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                getTitlesWidget: (value, _) {
                  final idx = value.toInt();
                  if (idx < 0 || idx >= _monthlyTrend.length) {
                    return const SizedBox.shrink();
                  }
                  return Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      _monthlyTrend[idx]['month'] as String,
                      style: const TextStyle(fontSize: 11),
                    ),
                  );
                },
              ),
            ),
            leftTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 36,
                getTitlesWidget: (value, _) {
                  if (value % 25 != 0) return const SizedBox.shrink();
                  return Text(
                    '${value.toInt()}%',
                    style: const TextStyle(fontSize: 10),
                  );
                },
              ),
            ),
          ),
          borderData: FlBorderData(show: false),
          gridData: FlGridData(
            show: true,
            drawVerticalLine: false,
            horizontalInterval: 25,
            getDrawingHorizontalLine: (value) => FlLine(
              color: colorScheme.outlineVariant.withValues(alpha: 0.5),
              strokeWidth: 1,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildClassComparisonChart(ColorScheme colorScheme) {
    if (_classComparison.isEmpty) {
      return _emptyPlaceholder('No class data available');
    }

    return SizedBox(
      height: 220,
      child: BarChart(
        BarChartData(
          alignment: BarChartAlignment.spaceAround,
          maxY: 100,
          barGroups: List.generate(_classComparison.length, (i) {
            return BarChartGroupData(
              x: i,
              barRods: [
                BarChartRodData(
                  toY: (_classComparison[i]['rate'] as double),
                  color: colorScheme.primary,
                  width: 22,
                  borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(4),
                    topRight: Radius.circular(4),
                  ),
                ),
              ],
            );
          }),
          titlesData: FlTitlesData(
            topTitles:
                const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            rightTitles:
                const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                getTitlesWidget: (value, _) {
                  final idx = value.toInt();
                  if (idx < 0 || idx >= _classComparison.length) {
                    return const SizedBox.shrink();
                  }
                  return Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      _classComparison[idx]['className'] as String,
                      style: const TextStyle(fontSize: 10),
                      overflow: TextOverflow.ellipsis,
                    ),
                  );
                },
              ),
            ),
            leftTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 36,
                getTitlesWidget: (value, _) {
                  if (value % 25 != 0) return const SizedBox.shrink();
                  return Text('${value.toInt()}%',
                      style: const TextStyle(fontSize: 10));
                },
              ),
            ),
          ),
          borderData: FlBorderData(show: false),
          gridData: FlGridData(
            show: true,
            drawVerticalLine: false,
            horizontalInterval: 25,
            getDrawingHorizontalLine: (value) => FlLine(
              color: colorScheme.outlineVariant.withValues(alpha: 0.5),
              strokeWidth: 1,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopAttendersTable(ThemeData theme, ColorScheme colorScheme) {
    if (_topAttenders.isEmpty) {
      return _emptyPlaceholder('No student attendance data yet');
    }

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: DataTable(
            columnSpacing: 16,
            columns: const [
              DataColumn(label: Text('Student')),
              DataColumn(label: Text('Class')),
              DataColumn(label: Text('Rate'), numeric: true),
              DataColumn(label: Text('On-Time'), numeric: true),
            ],
            rows: _topAttenders.map((a) {
              return DataRow(cells: [
                DataCell(Text(
                  a['name'] as String,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                )),
                DataCell(Text(a['className'] as String)),
                DataCell(Text('${a['rate']}%')),
                DataCell(Text('${a['onTimeRate']}%')),
              ]);
            }).toList(),
          ),
        ),
      ),
    );
  }

  Widget _kpiCard({
    required IconData icon,
    required String title,
    required String value,
    required Color color,
    required ThemeData theme,
    double width = 155,
  }) {
    return SizedBox(
      width: width,
      child: Card(
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: color, size: 22),
              const SizedBox(height: 8),
              Text(
                value,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                title,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _emptyPlaceholder(String message) {
    return SizedBox(
      height: 120,
      child: Center(
        child: Text(
          message,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
