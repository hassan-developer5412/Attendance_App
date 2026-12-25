import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/state/attendance_store.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/state/rbac_store.dart';
import 'package:attendance_app/core/utils/responsive.dart';
import 'package:attendance_app/core/widgets/permission_guard.dart';
import 'package:attendance_app/core/widgets/themed_dropdown.dart';

/// Subject-based Attendance page following the strict academic hierarchy:
/// Department → Academic Session → Class → Year → Subject → Date → Student List → Mark Attendance.
/// Includes dual tabs: "Mark Attendance" and "Session History".
class AttendanceContent extends StatefulWidget {
  const AttendanceContent({
    super.key,
    this.initialClassId,
    this.initialSubjectId,
    this.initialPeriodSlot,
  });

  final String? initialClassId;
  final String? initialSubjectId;
  final int? initialPeriodSlot;

  @override
  State<AttendanceContent> createState() => _AttendanceContentState();
}

class _AttendanceContentState extends State<AttendanceContent>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  // Selection Chain State
  String? _selectedDepartmentId;
  String? _selectedSessionId;
  String? _selectedClassId;
  String _selectedYear = AcademicYears.firstYear;
  String? _selectedSubjectId;
  DateTime _selectedDate = DateTime.now();

  final TextEditingController _remarksController = TextEditingController();
  bool _isLoadingRoster = false;
  bool _isSaving = false;

  // History Tab Filter State
  String? _historySubjectId;
  bool _isLoadingHistory = false;
  List<Map<String, dynamic>> _historySessions = [];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _initDefaultSelections());
  }

  @override
  void dispose() {
    _tabController.dispose();
    _remarksController.dispose();
    super.dispose();
  }

  void _initDefaultSelections() {
    final instituteStore = context.read<InstituteStore>();

    if (widget.initialClassId != null) {
      final targetClass = instituteStore.classById(widget.initialClassId);
      if (targetClass != null) {
        _selectedDepartmentId = targetClass.departmentId ??
            (instituteStore.activeDepartments.isNotEmpty
                ? instituteStore.activeDepartments.first.id
                : null);
        _selectedSessionId = targetClass.academicSessionId ??
            (instituteStore.currentAcademicSession?.id ??
                (instituteStore.academicSessions.isNotEmpty
                    ? instituteStore.academicSessions.first.id
                    : null));
        _selectedClassId = targetClass.id;
        _selectedYear = targetClass.currentYear.isNotEmpty
            ? targetClass.currentYear
            : AcademicYears.firstYear;

        if (widget.initialSubjectId != null) {
          _selectedSubjectId = widget.initialSubjectId;
          if (mounted) setState(() {});
          _loadAttendanceRoster();
          return;
        } else {
          _syncSubjects();
          return;
        }
      }
    }

    // 1. Department
    final depts = instituteStore.activeDepartments;
    if (depts.isNotEmpty && _selectedDepartmentId == null) {
      _selectedDepartmentId = depts.first.id;
    }

    // 2. Academic Session
    final sessions = instituteStore.academicSessions;
    if (sessions.isNotEmpty && _selectedSessionId == null) {
      _selectedSessionId =
          instituteStore.currentAcademicSession?.id ?? sessions.first.id;
    }

    // 3. Class
    _syncClassesAndSubjects();
  }

  void _syncClassesAndSubjects() {
    final instituteStore = context.read<InstituteStore>();
    final availableClasses = instituteStore.classesForContext(
      departmentId: _selectedDepartmentId,
      academicSessionId: _selectedSessionId,
    );

    if (availableClasses.isNotEmpty) {
      if (_selectedClassId == null ||
          !availableClasses.any((c) => c.id == _selectedClassId)) {
        _selectedClassId = availableClasses.first.id;
        _selectedYear = availableClasses.first.currentYear.isNotEmpty
            ? availableClasses.first.currentYear
            : AcademicYears.firstYear;
      }
    } else {
      _selectedClassId = null;
    }

    _syncSubjects();
  }

  void _syncSubjects() {
    final instituteStore = context.read<InstituteStore>();
    if (_selectedClassId != null) {
      final availableSubjects = instituteStore.subjectsForClassAndYear(
        _selectedClassId!,
        _selectedYear,
      );

      if (availableSubjects.isNotEmpty) {
        if (_selectedSubjectId == null ||
            !availableSubjects.any((s) => s.id == _selectedSubjectId)) {
          _selectedSubjectId = availableSubjects.first.id;
        }
      } else {
        // Fallback to any subject in the class if year-specific is empty
        final classSubjects = instituteStore.subjectsForClass(_selectedClassId!);
        if (classSubjects.isNotEmpty) {
          _selectedSubjectId = classSubjects.first.id;
        } else {
          _selectedSubjectId = null;
        }
      }
    } else {
      _selectedSubjectId = null;
    }

    if (mounted) setState(() {});
    if (_selectedSubjectId != null) {
      _loadAttendanceRoster();
    }
  }

  List<Student> _getTargetStudents() {
    final instituteStore = context.read<InstituteStore>();
    if (_selectedClassId == null) return [];

    var students = instituteStore.studentsForClassAndYear(
      _selectedClassId!,
      _selectedYear,
    );
    if (students.isEmpty) {
      students = instituteStore.studentsForClass(_selectedClassId!);
    }
    return students;
  }

  Future<void> _loadAttendanceRoster() async {
    if (_selectedClassId == null ||
        _selectedSubjectId == null ||
        _selectedDepartmentId == null ||
        _selectedSessionId == null) {
      return;
    }

    final instituteStore = context.read<InstituteStore>();
    final attendanceStore = context.read<AttendanceStore>();
    final students = _getTargetStudents();
    final subject = instituteStore.subjectById(_selectedSubjectId);

    setState(() => _isLoadingRoster = true);

    await attendanceStore.loadSubjectAttendance(
      departmentId: _selectedDepartmentId!,
      academicSessionId: _selectedSessionId!,
      classId: _selectedClassId!,
      year: _selectedYear,
      subjectId: _selectedSubjectId!,
      date: _selectedDate,
      students: students,
      subjectCode: subject?.code ?? '',
    );

    _remarksController.text = attendanceStore.sessionRemarks;

    if (mounted) {
      setState(() => _isLoadingRoster = false);
    }
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 30)),
    );
    if (picked != null && mounted) {
      setState(() => _selectedDate = picked);
      _loadAttendanceRoster();
    }
  }

  Future<void> _saveAttendance() async {
    if (_selectedClassId == null ||
        _selectedSubjectId == null ||
        _selectedDepartmentId == null ||
        _selectedSessionId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select all academic levels first')),
      );
      return;
    }

    final instituteStore = context.read<InstituteStore>();
    final attendanceStore = context.read<AttendanceStore>();
    final rbacStore = context.read<RBACStore>();

    final canOverride = rbacStore.hasPermission(
      PermissionCodes.attendanceCorrectAfterDeadline,
      departmentId: _selectedDepartmentId,
    );

    if (attendanceStore.isSessionLocked && !canOverride) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Session Locked: Edits past the 24-hour deadline require HOD or Administrator override.',
          ),
          backgroundColor: Colors.red,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final students = _getTargetStudents();
    final subject = instituteStore.subjectById(_selectedSubjectId);

    setState(() => _isSaving = true);

    try {
      await attendanceStore.saveSubjectAttendance(
        departmentId: _selectedDepartmentId!,
        academicSessionId: _selectedSessionId!,
        classId: _selectedClassId!,
        year: _selectedYear,
        subjectId: _selectedSubjectId!,
        date: _selectedDate,
        students: students,
        subjectCode: subject?.code ?? '',
        teacherId: subject?.teacherId,
        remarks: _remarksController.text.trim(),
        isOverride: canOverride,
      );

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            attendanceStore.isSessionLocked
                ? 'Attendance updated (HOD/Admin Override) for ${subject?.name ?? 'Subject'} on ${DateFormat('d MMM yyyy').format(_selectedDate)}'
                : 'Attendance recorded for ${subject?.name ?? 'Subject'} on ${DateFormat('d MMM yyyy').format(_selectedDate)}',
          ),
          backgroundColor: Colors.green.shade700,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } on PermissionDeniedException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Permission denied (${e.permissionCode}): you are not authorized to mark or edit attendance for this department.',
          ),
          backgroundColor: Colors.red.shade700,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Error saving attendance: $e'),
          backgroundColor: Colors.red.shade700,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _loadHistory(String subjectId) async {
    setState(() {
      _historySubjectId = subjectId;
      _isLoadingHistory = true;
    });

    final attendanceStore = context.read<AttendanceStore>();
    final sessions = await attendanceStore.getSubjectSessionHistory(subjectId);

    if (mounted) {
      setState(() {
        _historySessions = sessions;
        _isLoadingHistory = false;
      });
    }
  }

  void _editSessionFromHistory(Map<String, dynamic> session) {
    setState(() {
      if (session['departmentId'] != null) {
        _selectedDepartmentId = session['departmentId'] as String;
      }
      if (session['academicSessionId'] != null) {
        _selectedSessionId = session['academicSessionId'] as String;
      }
      if (session['classId'] != null) {
        _selectedClassId = session['classId'] as String;
      }
      if (session['year'] != null && (session['year'] as String).isNotEmpty) {
        _selectedYear = session['year'] as String;
      }
      if (_historySubjectId != null) {
        _selectedSubjectId = _historySubjectId;
      }
      if (session['sessionDate'] != null) {
        _selectedDate = DateTime.tryParse(session['sessionDate'] as String) ??
            DateTime.now();
      }
      _remarksController.text = (session['remarks'] as String?) ?? '';
    });

    _tabController.animateTo(0);
    _loadAttendanceRoster();
  }

  bool _canWriteAttendance(RBACStore rbacStore, AttendanceStore attendanceStore) {
    final isPreviouslySaved = attendanceStore.isPreviouslySaved;
    final hasWritePerm = isPreviouslySaved
        ? rbacStore.hasAnyPermission(
            const [
              PermissionCodes.attendanceEdit,
              PermissionCodes.attendanceMark,
            ],
            departmentId: _selectedDepartmentId,
          )
        : rbacStore.hasPermission(
            PermissionCodes.attendanceMark,
            departmentId: _selectedDepartmentId,
          );
    final hasDeptAccess = _selectedDepartmentId == null ||
        PermissionService.instance.canAccessDepartment(_selectedDepartmentId);
    return hasWritePerm && hasDeptAccess;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final rbacStore = context.watch<RBACStore>();
    final attendanceStore = context.watch<AttendanceStore>();

    final canOverride = rbacStore.hasPermission(
      PermissionCodes.attendanceCorrectAfterDeadline,
      departmentId: _selectedDepartmentId,
    );
    final isLocked = attendanceStore.isSessionLocked;
    final canWrite = _canWriteAttendance(rbacStore, attendanceStore);

    return PermissionGuard(
      permission: PermissionCodes.attendanceView,
      fallback: const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('You do not have permission to view attendance.'),
        ),
      ),
      child: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isMobile = AppResponsive.isMobileWidth(constraints.maxWidth);
            final hPad = isMobile ? 16.0 : 20.0;

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Header & Tab Bar
                Padding(
                  padding: EdgeInsets.fromLTRB(hPad, isMobile ? 12 : 16, hPad, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ResponsivePageHeader(
                        title: Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              'Attendance',
                              style: theme.textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            if (isLocked)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: (canOverride ? Colors.amber : Colors.red)
                                      .withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: (canOverride
                                            ? Colors.amber.shade700
                                            : Colors.red)
                                        .withValues(alpha: 0.4),
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      canOverride
                                          ? Icons.admin_panel_settings_rounded
                                          : Icons.lock_rounded,
                                      size: 14,
                                      color: canOverride
                                          ? Colors.amber.shade900
                                          : Colors.red.shade900,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      canOverride
                                          ? 'Locked (HOD/Admin Override)'
                                          : 'Locked',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                        color: canOverride
                                            ? Colors.amber.shade900
                                            : Colors.red.shade900,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                        actions: [
                          if (_tabController.index == 0 && canWrite)
                            if (isLocked && !canOverride)
                              FilledButton.icon(
                                key: const Key('saveAttendanceHeaderButton'),
                                onPressed: null,
                                icon: const Icon(Icons.lock_rounded, size: 16),
                                label: const Text('Locked (Past 24h Deadline)'),
                                style: FilledButton.styleFrom(
                                  disabledBackgroundColor: Colors.red.shade100,
                                  disabledForegroundColor: Colors.red.shade800,
                                ),
                              )
                            else if (isLocked && canOverride)
                              FilledButton.icon(
                                key: const Key('saveAttendanceHeaderButton'),
                                onPressed: _isSaving ? null : _saveAttendance,
                                icon: _isSaving
                                    ? const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white,
                                        ),
                                      )
                                    : const Icon(
                                        Icons.admin_panel_settings_rounded,
                                        size: 18),
                                label: Text(_isSaving
                                    ? 'Saving...'
                                    : 'Save (HOD/Admin Override)'),
                                style: FilledButton.styleFrom(
                                  backgroundColor: Colors.amber.shade900,
                                ),
                              )
                            else
                              FilledButton.icon(
                                key: const Key('saveAttendanceHeaderButton'),
                                onPressed: _isSaving ? null : _saveAttendance,
                                icon: _isSaving
                                    ? const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white,
                                        ),
                                      )
                                    : const Icon(
                                        Icons.check_circle_outline_rounded),
                                label: Text(
                                    _isSaving ? 'Saving...' : 'Save Attendance'),
                              ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TabBar(
                        controller: _tabController,
                        onTap: (index) {
                          setState(() {});
                          if (index == 1 &&
                              _selectedSubjectId != null &&
                              _historySubjectId != _selectedSubjectId) {
                            _loadHistory(_selectedSubjectId!);
                          }
                        },
                        tabs: const [
                          Tab(
                            icon: Icon(Icons.assignment_turned_in_outlined),
                            text: 'Mark Attendance',
                          ),
                          Tab(
                            icon: Icon(Icons.history_rounded),
                            text: 'Session History',
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                // Tab Views
                Expanded(
                  child: TabBarView(
                    controller: _tabController,
                    children: [
                      _buildMarkAttendanceTab(theme, colorScheme),
                      _buildHistoryTab(theme, colorScheme),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Tab 1: Mark Attendance
  // ---------------------------------------------------------------------------

  Widget _buildMarkAttendanceTab(ThemeData theme, ColorScheme colorScheme) {
    final instituteStore = context.watch<InstituteStore>();
    final attendanceStore = context.watch<AttendanceStore>();
    final rbacStore = context.watch<RBACStore>();

    final canOverride = rbacStore.hasPermission(
      PermissionCodes.attendanceCorrectAfterDeadline,
      departmentId: _selectedDepartmentId,
    );
    final isLocked = attendanceStore.isSessionLocked;
    final canWrite = _canWriteAttendance(rbacStore, attendanceStore);
    final isEditable = (!isLocked || canOverride) && canWrite;

    final departments = instituteStore.activeDepartments;
    final sessions = instituteStore.academicSessions;
    final availableClasses = instituteStore.classesForContext(
      departmentId: _selectedDepartmentId,
      academicSessionId: _selectedSessionId,
    );
    final availableSubjects = _selectedClassId != null
        ? instituteStore.subjectsForClassAndYear(_selectedClassId!, _selectedYear)
        : <Subject>[];

    final students = _getTargetStudents();
    final draftStatuses = attendanceStore.draftStatuses;

    final presentCount = draftStatuses.values
        .where((s) => s == AttendanceStatus.present)
        .length;
    final lateCount =
        draftStatuses.values.where((s) => s == AttendanceStatus.late).length;
    final absentCount =
        draftStatuses.values.where((s) => s == AttendanceStatus.absent).length;
    final leaveCount =
        draftStatuses.values.where((s) => s == AttendanceStatus.leave).length;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1. Cascading Academic Selector Card
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: colorScheme.outlineVariant),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.account_tree_outlined,
                          size: 18, color: colorScheme.primary),
                      const SizedBox(width: 8),
                      Text(
                        'Academic Hierarchy',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  // Row 1: Department & Session
                  ResponsiveFormRow(
                    children: [
                      AppDropdownButtonFormField<String>(
                        key: ValueKey('dept_$_selectedDepartmentId'),
                        initialValue: _selectedDepartmentId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Department',
                          hintText: 'No departments available',
                          prefixIcon: Icon(Icons.apartment_rounded),
                        ),
                        items: departments
                            .map(
                              (d) => DropdownMenuItem(
                                value: d.id,
                                child: Text(
                                  '${d.code} — ${d.name}',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: (val) {
                          setState(() {
                            _selectedDepartmentId = val;
                            _syncClassesAndSubjects();
                          });
                        },
                      ),
                      AppDropdownButtonFormField<String>(
                        key: ValueKey('sess_$_selectedSessionId'),
                        initialValue: _selectedSessionId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Academic Session',
                          hintText: 'No sessions available',
                          prefixIcon: Icon(Icons.date_range_rounded),
                        ),
                        items: sessions
                            .map(
                              (s) => DropdownMenuItem(
                                value: s.id,
                                child: Text(
                                  s.isCurrent ? '${s.name} (Current)' : s.name,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: (val) {
                          setState(() {
                            _selectedSessionId = val;
                            _syncClassesAndSubjects();
                          });
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  // Row 2: Class (year is derived automatically from the selected class)
                  AppDropdownButtonFormField<String>(
                    key: ValueKey('cls_$_selectedClassId'),
                    initialValue: _selectedClassId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Class',
                      hintText: 'No classes available',
                      prefixIcon: Icon(Icons.class_outlined),
                    ),
                    items: availableClasses
                        .map(
                          (c) => DropdownMenuItem(
                            value: c.id,
                            child: Text(
                              c.section.isNotEmpty
                                  ? '${c.displayName} (Sec: ${c.section})'
                                  : c.displayName,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (val) {
                      setState(() {
                        _selectedClassId = val;
                        final cls = availableClasses
                            .where((c) => c.id == val)
                            .firstOrNull;
                        if (cls != null && cls.currentYear.isNotEmpty) {
                          _selectedYear = cls.currentYear;
                        }
                        _syncSubjects();
                      });
                    },
                  ),
                  const SizedBox(height: 12),
                  // Row 3: Subject & Date
                  ResponsiveFormRow(
                    flexes: const [3, 2],
                    children: [
                      AppDropdownButtonFormField<String>(
                        key: ValueKey('sub_$_selectedSubjectId'),
                        initialValue: _selectedSubjectId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Subject',
                          hintText: 'Select a subject',
                          prefixIcon: Icon(Icons.menu_book_rounded),
                        ),
                        items: (availableSubjects.isNotEmpty
                                ? availableSubjects
                                : (_selectedClassId != null
                                    ? instituteStore
                                        .subjectsForClass(_selectedClassId!)
                                    : instituteStore.subjects))
                            .map(
                              (s) => DropdownMenuItem(
                                value: s.id,
                                child: Text(
                                  '${s.name} (${s.code}) [${s.subjectType.label}]',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: (val) {
                          setState(() {
                            _selectedSubjectId = val;
                            // Auto-inherit class/department/session/year from the selected subject.
                            if (val != null) {
                              final subject = instituteStore.subjectById(val);
                              if (subject != null &&
                                  subject.classId.isNotEmpty) {
                                final cls =
                                    instituteStore.classById(subject.classId);
                                if (cls != null) {
                                  _selectedClassId = cls.id;
                                  _selectedDepartmentId = cls.departmentId;
                                  _selectedSessionId = cls.academicSessionId;
                                  if (cls.currentYear.isNotEmpty) {
                                    _selectedYear = cls.currentYear;
                                  }
                                }
                              }
                            }
                          });
                          _loadAttendanceRoster();
                        },
                      ),
                      InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: _pickDate,
                        child: InputDecorator(
                          decoration: const InputDecoration(
                            labelText: 'Session Date',
                            prefixIcon: Icon(Icons.calendar_today_rounded),
                            isDense: true,
                          ),
                          child: Text(
                            DateFormat('dd/MM/yyyy').format(_selectedDate),
                            softWrap: false,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          // Warning / helper if no subject is configured
          if (_selectedSubjectId == null)
            Card(
              color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Icon(Icons.info_outline, color: colorScheme.primary),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        _selectedClassId == null
                            ? 'Please select a Class to view and mark attendance.'
                            : 'No subjects configured for this class and year. Please add subjects in the Subjects tab.',
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else ...[
            // Status Summary & Fast Action Buttons
            Card(
              elevation: 0,
              color: colorScheme.surfaceContainerLow,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: colorScheme.outlineVariant),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Column(
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Wrap(
                          spacing: 8,
                          children: [
                            _statusChip('Total', students.length, colorScheme.primary),
                            _statusChip('Present', presentCount, Colors.green),
                            _statusChip('Late', lateCount, Colors.orange),
                            _statusChip('Absent', absentCount, Colors.red),
                            _statusChip('Leave', leaveCount, Colors.blue),
                          ],
                        ),
                        Wrap(
                          spacing: 8,
                          children: [
                            OutlinedButton.icon(
                              onPressed: isEditable
                                  ? () => attendanceStore
                                      .markAll(AttendanceStatus.present)
                                  : null,
                              icon: const Icon(Icons.check_circle_outline,
                                  color: Colors.green, size: 18),
                              label: const Text('All Present'),
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                              ),
                            ),
                            OutlinedButton.icon(
                              onPressed: isEditable
                                  ? () => attendanceStore
                                      .markAll(AttendanceStatus.absent)
                                  : null,
                              icon: const Icon(Icons.cancel_outlined,
                                  color: Colors.red, size: 18),
                              label: const Text('All Absent'),
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const Divider(height: 20),
                    // Topic Covered / Remarks field
                    TextField(
                      controller: _remarksController,
                      readOnly: !isEditable,
                      decoration: InputDecoration(
                        labelText: 'Topic Covered / Session Remarks (Optional)',
                        hintText: 'e.g. Chapter 3: Leather Tanning Processes',
                        prefixIcon: const Icon(Icons.edit_note_rounded),
                        isDense: true,
                        suffixIcon: !isEditable
                            ? const Icon(Icons.lock_rounded, size: 16)
                            : null,
                      ),
                      onChanged: (val) => attendanceStore.updateRemarks(val),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),

            // Lock / Override / Saved session notice banners
            if (isLocked && !canOverride)
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: Colors.red.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.red.shade300),
                ),
                child: Row(
                  children: [
                    Icon(Icons.lock_rounded,
                        color: Colors.red.shade800, size: 22),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Session Locked (Deadline Expired)',
                            style: TextStyle(
                              color: Colors.red.shade900,
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'This attendance session was created more than 24 hours ago. Modifications are locked for teachers. Contact your HOD or Administrator to request corrections.',
                            style: TextStyle(
                              color: Colors.red.shade800,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              )
            else if (isLocked && canOverride)
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: Colors.amber.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.amber.shade400),
                ),
                child: Row(
                  children: [
                    Icon(Icons.admin_panel_settings_rounded,
                        color: Colors.amber.shade900, size: 22),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Locked Session — HOD/Admin Override Active',
                            style: TextStyle(
                              color: Colors.amber.shade900,
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'This session is past the 24-hour editing deadline. You hold administrative authority to correct and update this attendance record.',
                            style: TextStyle(
                              color: Colors.amber.shade900,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              )
            else if (attendanceStore.isPreviouslySaved)
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: Colors.green.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.green.shade300),
                ),
                child: Row(
                  children: [
                    Icon(Icons.history_rounded,
                        color: Colors.green.shade800, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Session records exist for this date. Modifying status and saving will update attendance.',
                        style: TextStyle(
                          color: Colors.green.shade900,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

            // Student Roster
            if (_isLoadingRoster)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(32),
                  child: CircularProgressIndicator(),
                ),
              )
            else if (students.isEmpty)
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    children: [
                      Icon(Icons.people_outline_rounded,
                          size: 48, color: colorScheme.onSurfaceVariant),
                      const SizedBox(height: 12),
                      Text(
                        'No students found in $_selectedYear',
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Enroll students in this Class & Year to mark subject attendance.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              )
            else
              ListView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: students.length,
                itemBuilder: (ctx, index) {
                  final student = students[index];
                  final currentStatus = attendanceStore.getStatus(student.id);

                  final isMobile = AppResponsive.isMobile(context);
                  final statusToggle = _buildStatusToggle(
                    student.id,
                    currentStatus,
                    attendanceStore,
                    isEditable: isEditable,
                  );

                  return Card(
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                      side: BorderSide(
                        color: _statusColor(currentStatus).withValues(alpha: 0.3),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              CircleAvatar(
                                radius: 18,
                                backgroundColor: colorScheme.primaryContainer,
                                child: Text(
                                  student.initials,
                                  style: TextStyle(
                                    color: colorScheme.onPrimaryContainer,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      student.name,
                                      style: theme.textTheme.bodyMedium?.copyWith(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    Text(
                                      'Roll: ${student.rollNumber}',
                                      style: theme.textTheme.bodySmall?.copyWith(
                                        color: colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (!isMobile) ...[
                                const SizedBox(width: 8),
                                statusToggle,
                              ],
                            ],
                          ),
                          if (isMobile) ...[
                            const SizedBox(height: 8),
                            SizedBox(
                              width: double.infinity,
                              child: statusToggle,
                            ),
                          ],
                        ],
                      ),
                    ),
                  );
                },
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildStatusToggle(
    String studentId,
    AttendanceStatus currentStatus,
    AttendanceStore attendanceStore, {
    bool isEditable = true,
  }) {
    return SegmentedButton<AttendanceStatus>(
      showSelectedIcon: false,
      segments: const [
        ButtonSegment(
          value: AttendanceStatus.present,
          label: Text('P', style: TextStyle(fontWeight: FontWeight.bold)),
          tooltip: 'Present',
        ),
        ButtonSegment(
          value: AttendanceStatus.late,
          label: Text('L', style: TextStyle(fontWeight: FontWeight.bold)),
          tooltip: 'Late',
        ),
        ButtonSegment(
          value: AttendanceStatus.absent,
          label: Text('A', style: TextStyle(fontWeight: FontWeight.bold)),
          tooltip: 'Absent',
        ),
        ButtonSegment(
          value: AttendanceStatus.leave,
          label: Text('LV', style: TextStyle(fontWeight: FontWeight.bold)),
          tooltip: 'Leave',
        ),
      ],
      selected: {currentStatus},
      onSelectionChanged: isEditable
          ? (newSelection) {
              if (newSelection.isNotEmpty) {
                attendanceStore.setStatus(studentId, newSelection.first);
              }
            }
          : null,
      style: ButtonStyle(
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return _statusColor(currentStatus).withValues(alpha: 0.2);
          }
          return null;
        }),
        foregroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return _statusColor(currentStatus);
          }
          return null;
        }),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Tab 2: Session History
  // ---------------------------------------------------------------------------

  Widget _buildHistoryTab(ThemeData theme, ColorScheme colorScheme) {
    final instituteStore = context.watch<InstituteStore>();

    final classes = instituteStore.classes;
    final subjects = _selectedClassId != null
        ? instituteStore.subjectsForClass(_selectedClassId!)
        : instituteStore.subjects;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Filter Bar
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: colorScheme.outlineVariant),
            ),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: ResponsiveFormRow(
                children: [
                  AppDropdownButtonFormField<String>(
                    key: ValueKey('hist_cls_$_selectedClassId'),
                    initialValue: _selectedClassId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Filter by Class',
                      hintText: 'No classes available',
                      prefixIcon: Icon(Icons.class_outlined),
                    ),
                    items: classes
                        .map(
                          (c) => DropdownMenuItem(
                            value: c.id,
                            child: Text(
                              c.displayName,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (val) {
                      setState(() {
                        _selectedClassId = val;
                        final clsSubs = instituteStore.subjectsForClass(val!);
                        if (clsSubs.isNotEmpty) {
                          _historySubjectId = clsSubs.first.id;
                          _loadHistory(_historySubjectId!);
                        }
                      });
                    },
                  ),
                  AppDropdownButtonFormField<String>(
                    key: ValueKey(
                        'hist_sub_${_historySubjectId ?? _selectedSubjectId}'),
                    initialValue: _historySubjectId ?? _selectedSubjectId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Subject',
                      hintText: 'Select a class first',
                      prefixIcon: Icon(Icons.menu_book_rounded),
                    ),
                    items: subjects
                        .map(
                          (s) => DropdownMenuItem(
                            value: s.id,
                            child: Text(
                              '${s.name} (${s.code})',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (val) {
                      if (val != null) {
                        setState(() {
                          _historySubjectId = val;
                          // Auto-inherit class/department/session/year from the selected subject.
                          final subject = instituteStore.subjectById(val);
                          if (subject != null && subject.classId.isNotEmpty) {
                            final cls =
                                instituteStore.classById(subject.classId);
                            if (cls != null) {
                              _selectedClassId = cls.id;
                              _selectedDepartmentId = cls.departmentId;
                              _selectedSessionId = cls.academicSessionId;
                              if (cls.currentYear.isNotEmpty) {
                                _selectedYear = cls.currentYear;
                              }
                            }
                          }
                        });
                        _loadHistory(val);
                      }
                    },
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // History Content
          if (_isLoadingHistory)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: CircularProgressIndicator(),
              ),
            )
          else if (_historySessions.isEmpty)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  children: [
                    Icon(Icons.history_toggle_off_rounded,
                        size: 48, color: colorScheme.onSurfaceVariant),
                    const SizedBox(height: 12),
                    Text(
                      'No past sessions recorded for this subject.',
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Mark and save attendance in the Mark Attendance tab to build session history.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            ListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _historySessions.length,
              itemBuilder: (ctx, index) {
                final session = _historySessions[index];
                final dateStr = session['sessionDate'] as String? ?? '';
                final parsedDate = DateTime.tryParse(dateStr);
                final formattedDate = parsedDate != null
                    ? DateFormat('EEEE, d MMMM yyyy').format(parsedDate)
                    : dateStr;

                final createdAtStr = session['createdAt'] as String?;
                DateTime? createdDate;
                if (createdAtStr != null) {
                  createdDate = DateTime.tryParse(createdAtStr)?.toUtc();
                } else if (parsedDate != null) {
                  createdDate = parsedDate.toUtc();
                }
                final bool isPastDeadline = createdDate != null &&
                    DateTime.now().toUtc().difference(createdDate) >
                        const Duration(hours: 24);

                final rbacStore = context.watch<RBACStore>();
                final canOverride = rbacStore.hasPermission(
                  PermissionCodes.attendanceCorrectAfterDeadline,
                  departmentId: _selectedDepartmentId,
                );

                final rate = (session['attendanceRate'] as num?)?.toDouble() ?? 0.0;
                final total = session['totalMarked'] ?? 0;
                final present = session['presentCount'] ?? 0;
                final late = session['lateCount'] ?? 0;
                final absent = session['absentCount'] ?? 0;
                final leave = session['leaveCount'] ?? 0;
                final remarks = session['remarks'] as String? ?? '';

                return Card(
                  margin: const EdgeInsets.symmetric(vertical: 6),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: colorScheme.outlineVariant),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.event_note_rounded,
                                          size: 20, color: colorScheme.primary),
                                      const SizedBox(width: 8),
                                      Flexible(
                                        child: Text(
                                          formattedDate,
                                          style: theme.textTheme.titleSmall
                                              ?.copyWith(
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (isPastDeadline)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 7, vertical: 2),
                                      decoration: BoxDecoration(
                                        color:
                                            Colors.red.withValues(alpha: 0.12),
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(
                                          color: Colors.red
                                              .withValues(alpha: 0.35),
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(Icons.lock_rounded,
                                              size: 12,
                                              color: Colors.red.shade800),
                                          const SizedBox(width: 4),
                                          Text(
                                            'Locked',
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.bold,
                                              color: Colors.red.shade800,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: (rate >= 75
                                        ? Colors.green
                                        : (rate >= 50
                                            ? Colors.orange
                                            : Colors.red))
                                    .withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: Text(
                                '${rate.toStringAsFixed(1)}%',
                                softWrap: false,
                                maxLines: 1,
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                  color: rate >= 75
                                      ? Colors.green.shade800
                                      : (rate >= 50
                                          ? Colors.orange.shade800
                                          : Colors.red.shade800),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 12,
                          children: [
                            Text('Total: $total',
                                style: const TextStyle(
                                    fontSize: 12, fontWeight: FontWeight.w600)),
                            Text('Present: $present',
                                style: const TextStyle(
                                    fontSize: 12, color: Colors.green)),
                            Text('Late: $late',
                                style: const TextStyle(
                                    fontSize: 12, color: Colors.orange)),
                            Text('Absent: $absent',
                                style: const TextStyle(
                                    fontSize: 12, color: Colors.red)),
                            Text('Leave: $leave',
                                style: const TextStyle(
                                    fontSize: 12, color: Colors.blue)),
                          ],
                        ),
                        if (remarks.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text(
                            'Remarks / Topic: $remarks',
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontStyle: FontStyle.italic,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton.icon(
                            onPressed: () => _editSessionFromHistory(session),
                            icon: Icon(
                              isPastDeadline
                                  ? (canOverride
                                      ? Icons.lock_open_rounded
                                      : Icons.visibility_outlined)
                                  : Icons.edit_calendar_rounded,
                              size: 16,
                              color: isPastDeadline && canOverride
                                  ? Colors.amber.shade900
                                  : null,
                            ),
                            label: Text(
                              isPastDeadline
                                  ? (canOverride
                                      ? 'Override & Edit'
                                      : 'View Session (Locked)')
                                  : 'Edit / Load Session',
                              style: TextStyle(
                                color: isPastDeadline && canOverride
                                    ? Colors.amber.shade900
                                    : null,
                                fontWeight: isPastDeadline && canOverride
                                    ? FontWeight.bold
                                    : null,
                              ),
                            ),
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Helper Widgets
  // ---------------------------------------------------------------------------

  Widget _statusChip(String label, int count, Color color) {
    return Chip(
      avatar: CircleAvatar(
        backgroundColor: color,
        radius: 5,
      ),
      label: Text('$label: $count', style: const TextStyle(fontSize: 12)),
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 4),
    );
  }

  static Color _statusColor(AttendanceStatus status) {
    switch (status) {
      case AttendanceStatus.present:
        return Colors.green;
      case AttendanceStatus.late:
        return Colors.orange;
      case AttendanceStatus.absent:
        return Colors.red;
      case AttendanceStatus.leave:
        return Colors.blue;
    }
  }
}
