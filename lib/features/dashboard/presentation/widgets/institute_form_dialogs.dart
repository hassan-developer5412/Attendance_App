import 'package:material_ui/material_ui.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/migrations/migration_helpers.dart';
import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/models/lab_inventory.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/utils/responsive.dart';
import 'package:attendance_app/core/widgets/themed_dropdown.dart';
import 'package:attendance_app/features/users/presentation/widgets/department_scope_section.dart';
import 'package:attendance_app/features/users/presentation/widgets/teacher_subjects_section.dart';

class AddClassResult {
  const AddClassResult({
    required this.name,
    required this.section,
    required this.room,
    this.departmentId,
    this.academicSessionId,
    this.className,
    this.currentYear = '1st Year',
  });

  final String name;
  final String section;
  final String room;
  final String? departmentId;
  final String? academicSessionId;
  final String? className;
  final String currentYear;
}

class AddTeacherResult {
  const AddTeacherResult({
    required this.name,
    required this.email,
    required this.username,
    required this.password,
    required this.subjectIds,
    this.departmentId,
    this.employeeCode,
    this.designation = 'Instructor',
    this.classId,
  });

  final String name;
  final String email;
  final String username;
  final String password;
  final List<String> subjectIds;
  final String? departmentId;
  final String? employeeCode;
  final String designation;
  final String? classId;
}

class EditTeacherResult {
  const EditTeacherResult({
    required this.name,
    required this.email,
    required this.username,
    required this.password,
    required this.subjectIds,
    this.departmentIds = const [],
    this.departmentId,
    this.employeeCode,
    this.designation = 'Instructor',
    this.classId,
  });

  final String name;
  final String email;
  final String username;
  final String password;
  final List<String> subjectIds;
  final List<String> departmentIds;
  final String? departmentId;
  final String? employeeCode;
  final String designation;
  final String? classId;
}

class AddStudentResult {
  const AddStudentResult({
    required this.name,
    required this.rollNumber,
    required this.classId,
    this.registrationNo,
    this.fatherName = '',
    this.departmentId,
    this.academicSessionId,
    this.currentYear = '1st Year',
    this.status = 'ACTIVE',
  });

  final String name;
  final String rollNumber;
  final String classId;
  final String? registrationNo;
  final String fatherName;
  final String? departmentId;
  final String? academicSessionId;
  final String currentYear;
  final String status;
}

class PromoteStudentResult {
  const PromoteStudentResult({
    required this.newClassId,
    required this.newYear,
    this.newAcademicSessionId,
    this.newDepartmentId,
  });

  final String newClassId;
  final String newYear;
  final String? newAcademicSessionId;
  final String? newDepartmentId;
}

class AddAcademicSessionResult {
  const AddAcademicSessionResult({
    required this.name,
    required this.startDate,
    required this.endDate,
    this.isCurrent = false,
  });

  final String name;
  final DateTime startDate;
  final DateTime endDate;
  final bool isCurrent;
}

class AddDepartmentResult {
  const AddDepartmentResult({
    required this.name,
    required this.code,
    this.description = '',
    required this.isActive,
  });

  final String name;
  final String code;
  final String description;
  final bool isActive;
}

class EditDepartmentResult {
  const EditDepartmentResult({
    required this.id,
    required this.name,
    required this.code,
    this.description = '',
    required this.isActive,
  });

  final String id;
  final String name;
  final String code;
  final String description;
  final bool isActive;
}

class EditAcademicSessionResult {
  const EditAcademicSessionResult({
    required this.id,
    required this.name,
    required this.startDate,
    required this.endDate,
    this.isCurrent = false,
  });

  final String id;
  final String name;
  final DateTime startDate;
  final DateTime endDate;
  final bool isCurrent;
}

/// Dialog for creating a class in GILT's Class_Name Current_Year structure (e.g. CIT-1st Year).
class AddClassDialog extends StatefulWidget {
  const AddClassDialog({
    super.key,
    this.departments = const [],
    this.sessions = const [],
  });

  final List<Department> departments;
  final List<AcademicSession> sessions;

  @override
  State<AddClassDialog> createState() => _AddClassDialogState();
}

class _AddClassDialogState extends State<AddClassDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _programController;

  String? _selectedDepartmentId;
  String? _selectedSessionId;
  String _selectedYear = AcademicYears.defaultValue;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController();
    _programController = TextEditingController(text: 'CIT');

    if (widget.departments.isNotEmpty) {
      _selectedDepartmentId = widget.departments.first.id;
      final deptCode = widget.departments.first.code;
      final deptEnum = AcademicDepartment.fromCode(deptCode);
      if (deptEnum != null && deptEnum.classPrograms.isNotEmpty) {
        _programController.text = deptEnum.classPrograms.first;
      }
    }
    if (widget.sessions.isNotEmpty) {
      final current =
          widget.sessions.where((s) => s.isCurrent).firstOrNull ??
          widget.sessions.first;
      _selectedSessionId = current.id;
    }
    _syncDisplayName();
  }

  void _syncDisplayName() {
    final prog = _programController.text.trim();
    if (prog.isNotEmpty) {
      _nameController.text = '$prog-$_selectedYear';
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _programController.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final prog = _programController.text.trim();
    final finalName = _nameController.text.trim().isNotEmpty
        ? _nameController.text.trim()
        : '$prog-$_selectedYear';

    String effectiveClassName = prog;
    String effectiveYear = _selectedYear;

    if (finalName.contains('-')) {
      final parts = finalName.split('-');
      effectiveClassName = parts[0].trim();
      effectiveYear = parts.sublist(1).join('-').trim();
    } else if (finalName.isNotEmpty && finalName != '$prog-$_selectedYear') {
      effectiveClassName = finalName;
      if (widget.departments.isEmpty) {
        effectiveYear = '';
      }
    }

    Navigator.of(context).pop(
      AddClassResult(
        name: finalName,
        className: effectiveClassName.isNotEmpty
            ? effectiveClassName
            : finalName,
        currentYear: effectiveYear,
        departmentId: _selectedDepartmentId,
        academicSessionId: _selectedSessionId,
        section: '',
        room: '',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return AlertDialog(
      insetPadding: AppResponsive.dialogInsetPadding,
      title: const Text('Add class'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SizedBox(
          width: double.maxFinite,
          child: Form(
            key: _formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (widget.departments.isNotEmpty) ...[
                    AppDropdownButtonFormField<String>(
                      initialValue: _selectedDepartmentId,
                      decoration: InputDecoration(
                        labelText: 'Department',
                        prefixIcon: Icon(Icons.apartment_rounded),
                      ),
                      isExpanded: true,
                      items: widget.departments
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
                          final dept = widget.departments.firstWhere(
                            (d) => d.id == val,
                          );
                          final deptEnum = AcademicDepartment.fromCode(
                            dept.code,
                          );
                          if (deptEnum != null &&
                              deptEnum.classPrograms.isNotEmpty) {
                            _programController.text =
                                deptEnum.classPrograms.first;
                          } else {
                            _programController.text = dept.code;
                          }
                          _syncDisplayName();
                        });
                      },
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (widget.sessions.isNotEmpty) ...[
                    AppDropdownButtonFormField<String>(
                      initialValue: _selectedSessionId,
                      decoration: InputDecoration(
                        labelText: 'Academic Session',
                        prefixIcon: Icon(Icons.date_range_rounded),
                      ),
                      isExpanded: true,
                      items: widget.sessions
                          .map(
                            (s) => DropdownMenuItem(
                              value: s.id,
                              child: Text(
                                s.isCurrent
                                    ? '${s.name} (Current Session)'
                                    : s.name,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (val) =>
                          setState(() => _selectedSessionId = val),
                    ),
                    const SizedBox(height: 12),
                  ],
                  ResponsiveFormRow(
                    flexes: const [3, 4],
                    children: [
                      TextFormField(
                        controller: _programController,
                        textInputAction: TextInputAction.next,
                        decoration: InputDecoration(
                          labelText: 'Program / Code',
                          hintText: 'e.g. CIT, LT, FW',
                          prefixIcon: Icon(Icons.school_outlined),
                        ),
                        validator: _required,
                        onChanged: (_) => _syncDisplayName(),
                      ),
                      AppDropdownButtonFormField<String>(
                        isExpanded: true,
                        initialValue: _selectedYear,
                        decoration: InputDecoration(
                          labelText: 'Current Year',
                          prefixIcon: Icon(Icons.timeline_rounded),
                        ),
                        items: AcademicYears.labels
                            .map(
                              (y) => DropdownMenuItem(
                                value: y,
                                child: Text(y, overflow: TextOverflow.ellipsis),
                              ),
                            )
                            .toList(),
                        onChanged: (val) {
                          if (val != null) {
                            setState(() {
                              _selectedYear = val;
                              _syncDisplayName();
                            });
                          }
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    key: const Key('classNameField'),
                    controller: _nameController,
                    textInputAction: TextInputAction.done,
                    onFieldSubmitted: (_) => _submit(),
                    decoration: InputDecoration(
                      labelText: 'Display Class Name',
                      hintText: 'e.g. CIT-1st Year',
                      prefixIcon: Icon(Icons.class_outlined),
                    ),
                    validator: _required,
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainerHighest.withValues(
                        alpha: 0.5,
                      ),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: colorScheme.outlineVariant),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.info_outline,
                          size: 18,
                          color: colorScheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Recognized format: ${_programController.text.trim()}-$_selectedYear',
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('confirmAddButton'),
          onPressed: _submit,
          child: const Text('Add'),
        ),
      ],
    );
  }
}

@Deprecated('Use UnifiedUserDialog with addTeacher mode instead.')
class AddTeacherDialog extends StatefulWidget {
  const AddTeacherDialog({
    super.key,
    required this.subjects,
    this.departments = const [],
    this.classes = const [],
  });

  /// All subjects sorted with unassigned first.
  final List<Subject> subjects;
  final List<Department> departments;
  final List<SchoolClass> classes;

  @override
  State<AddTeacherDialog> createState() => _AddTeacherDialogState();
}

class _AddTeacherDialogState extends State<AddTeacherDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _emailController;
  late final TextEditingController _usernameController;
  late final TextEditingController _passwordController;
  String? _selectedDepartmentId;
  String? _selectedClassId;
  final Set<String> _selectedSubjectIds = {};
  bool _obscurePassword = true;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController();
    _emailController = TextEditingController();
    _usernameController = TextEditingController();
    _passwordController = TextEditingController();

    if (widget.departments.isNotEmpty) {
      _selectedDepartmentId = widget.departments.first.id;
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    Navigator.of(context).pop(
      AddTeacherResult(
        name: _nameController.text,
        email: _emailController.text,
        username: _usernameController.text,
        password: _passwordController.text,
        subjectIds: _selectedSubjectIds.toList(),
        departmentId: _selectedDepartmentId,
        employeeCode: null,
        designation: 'Instructor',
        classId: _selectedClassId,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final visibleSubjects = _selectedClassId != null
        ? widget.subjects.where((s) => s.classId == _selectedClassId).toList()
        : widget.subjects;

    return AlertDialog(
      insetPadding: AppResponsive.dialogInsetPadding,
      title: const Text('Add teacher'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SizedBox(
          width: double.maxFinite,
          child: Form(
            key: _formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextFormField(
                    key: const Key('teacherNameField'),
                    controller: _nameController,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(
                      labelText: 'Full name',
                      prefixIcon: Icon(Icons.person_outline_rounded),
                    ),
                    validator: _required,
                  ),
                  const SizedBox(height: 12),
                  if (widget.departments.isNotEmpty) ...[
                    AppDropdownButtonFormField<String>(
                      key: ValueKey('add_teacher_dept_$_selectedDepartmentId'),
                      initialValue: _selectedDepartmentId,
                      decoration: InputDecoration(
                        labelText: 'Department',
                        prefixIcon: Icon(Icons.apartment_rounded),
                      ),
                      isExpanded: true,
                      items: widget.departments
                          .map(
                            (d) => DropdownMenuItem(
                              value: d.id,
                              child: Text(
                                '${d.code} \u2014 ${d.name}',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (val) =>
                          setState(() => _selectedDepartmentId = val),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (widget.classes.isNotEmpty) ...[
                    AppDropdownButtonFormField<String?>(
                      key: ValueKey('add_teacher_cls_$_selectedClassId'),
                      initialValue: _selectedClassId,
                      decoration: const InputDecoration(
                        labelText: 'Primary Class (Optional)',
                        prefixIcon: Icon(Icons.class_outlined),
                      ),
                      isExpanded: true,
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('None (All Classes)'),
                        ),
                        ...widget.classes.map(
                          (c) => DropdownMenuItem<String?>(
                            value: c.id,
                            child: Text(
                              c.displayName,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                      onChanged: (val) {
                        setState(() {
                          _selectedClassId = val;
                          if (val != null) {
                            final selectedClass = widget.classes
                                .where((c) => c.id == val)
                                .firstOrNull;
                            if (selectedClass?.departmentId != null) {
                              _selectedDepartmentId =
                                  selectedClass!.departmentId;
                            }
                          }
                        });
                      },
                    ),
                    const SizedBox(height: 12),
                  ],
                  TextFormField(
                    key: const Key('teacherEmailField'),
                    controller: _emailController,
                    textInputAction: TextInputAction.next,
                    keyboardType: TextInputType.emailAddress,
                    decoration: InputDecoration(
                      labelText: 'Email',
                      hintText: 'e.g. teacher@institute.edu',
                      prefixIcon: Icon(Icons.email_outlined),
                    ),
                    validator: _required,
                  ),
                  const SizedBox(height: 12),
                  ResponsiveFormRow(
                    children: [
                      TextFormField(
                        key: const Key('teacherUsernameField'),
                        controller: _usernameController,
                        textInputAction: TextInputAction.next,
                        decoration: InputDecoration(
                          labelText: 'Username',
                          hintText: 'e.g. teacher01',
                          prefixIcon: Icon(Icons.alternate_email_rounded),
                        ),
                        validator: _required,
                      ),
                      TextFormField(
                        key: const Key('teacherPasswordField'),
                        controller: _passwordController,
                        textInputAction: TextInputAction.next,
                        obscureText: _obscurePassword,
                        decoration: InputDecoration(
                          labelText: 'Password',
                          prefixIcon: const Icon(Icons.lock_outline_rounded),
                          suffixIcon: IconButton(
                            icon: Icon(
                              _obscurePassword
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                            ),
                            onPressed: () => setState(
                              () => _obscurePassword = !_obscurePassword,
                            ),
                          ),
                        ),
                        validator: _required,
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Assign subjects',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Select the subjects this teacher will teach.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (visibleSubjects.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        _selectedClassId != null
                            ? 'No subjects found for the selected class.'
                            : 'No subjects available. Add subjects to classes first.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  else
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 180),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border.all(color: colorScheme.outlineVariant),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: ListView.builder(
                          shrinkWrap: true,
                          itemCount: visibleSubjects.length,
                          padding: EdgeInsets.zero,
                          itemBuilder: (context, index) {
                            final subject = visibleSubjects[index];
                            final isUnassigned =
                                subject.teacherName == 'Unassigned' ||
                                subject.teacherName.trim().isEmpty;
                            final isSelected = _selectedSubjectIds.contains(
                              subject.id,
                            );
                            return CheckboxListTile(
                              dense: true,
                              value: isSelected,
                              onChanged: (checked) {
                                setState(() {
                                  if (checked == true) {
                                    _selectedSubjectIds.add(subject.id);
                                  } else {
                                    _selectedSubjectIds.remove(subject.id);
                                  }
                                });
                              },
                              title: Text(
                                '${subject.name} (${subject.code})',
                                style: const TextStyle(fontSize: 14),
                              ),
                              subtitle: Text(
                                isUnassigned
                                    ? 'Unassigned'
                                    : 'Assigned to ${subject.teacherName}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: isUnassigned
                                      ? colorScheme.primary
                                      : colorScheme.onSurfaceVariant,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('confirmAddButton'),
          onPressed: _submit,
          child: const Text('Add'),
        ),
      ],
    );
  }
}

class EditTeacherDialog extends StatefulWidget {
  const EditTeacherDialog({
    super.key,
    required this.teacher,
    required this.subjects,
    required this.assignedSubjectIds,
    this.departments = const [],
    this.classes = const [],
    this.store,
  });

  final Teacher teacher;
  final List<Subject> subjects;
  final Set<String> assignedSubjectIds;
  final List<Department> departments;
  final List<SchoolClass> classes;
  final InstituteStore? store;

  @override
  State<EditTeacherDialog> createState() => _EditTeacherDialogState();
}

class _EditTeacherDialogState extends State<EditTeacherDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _emailController;
  late final TextEditingController _usernameController;
  late final TextEditingController _passwordController;
  String? _selectedDepartmentId;
  late final Set<String> _selectedDepartmentIds;
  String? _selectedClassId;
  late final Set<String> _selectedSubjectIds;
  bool _obscurePassword = true;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.teacher.name);
    _emailController = TextEditingController(text: widget.teacher.email);
    _usernameController = TextEditingController(text: widget.teacher.username);
    _passwordController = TextEditingController(text: widget.teacher.password);
    _selectedDepartmentId = widget.teacher.departmentId;
    _selectedDepartmentIds = {
      if (widget.teacher.departmentId != null) widget.teacher.departmentId!,
    };
    _selectedClassId = widget.teacher.classId;
    _selectedSubjectIds = Set<String>.from(widget.assignedSubjectIds);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    Navigator.of(context).pop(
      EditTeacherResult(
        name: _nameController.text,
        email: _emailController.text,
        username: _usernameController.text,
        password: _passwordController.text,
        subjectIds: _selectedSubjectIds.toList(),
        departmentIds: _selectedDepartmentIds.toList(),
        departmentId: _selectedDepartmentId,
        employeeCode: widget.teacher.employeeCode,
        designation: widget.teacher.designation,
        classId: _selectedClassId,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      insetPadding: AppResponsive.dialogInsetPadding,
      title: const Text('Edit teacher'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SizedBox(
          width: double.maxFinite,
          child: Form(
            key: _formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextFormField(
                    controller: _nameController,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(
                      labelText: 'Full name',
                      prefixIcon: Icon(Icons.person_outline_rounded),
                    ),
                    validator: _required,
                  ),
                  const SizedBox(height: 12),
                  if (widget.teacher.userId != null)
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.link_rounded),
                        title: const Text('Linked login account'),
                        subtitle: Text('User ID: ${widget.teacher.userId}'),
                        dense: true,
                      ),
                    ),
                  if (widget.departments.isNotEmpty) ...[
                    DepartmentScopeSection(
                      departments: widget.departments,
                      initialSelectedIds: _selectedDepartmentIds,
                      label: 'Assigned Departments',
                      store: widget.store,
                      onChanged: (ids) {
                        setState(() {
                          _selectedDepartmentIds
                            ..clear()
                            ..addAll(ids);
                          _selectedDepartmentId = ids.firstOrNull;
                        });
                      },
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (widget.classes.isNotEmpty) ...[
                    AppDropdownButtonFormField<String?>(
                      key: ValueKey('edit_teacher_cls_$_selectedClassId'),
                      initialValue: _selectedClassId,
                      decoration: const InputDecoration(
                        labelText: 'Primary Class (Optional)',
                        prefixIcon: Icon(Icons.class_outlined),
                      ),
                      isExpanded: true,
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('None (All Classes)'),
                        ),
                        ...widget.classes.map(
                          (c) => DropdownMenuItem<String?>(
                            value: c.id,
                            child: Text(
                              c.displayName,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                      onChanged: (val) {
                        setState(() {
                          _selectedClassId = val;
                          if (val != null) {
                            final selectedClass = widget.classes
                                .where((c) => c.id == val)
                                .firstOrNull;
                            if (selectedClass?.departmentId != null) {
                              _selectedDepartmentId =
                                  selectedClass!.departmentId;
                              _selectedDepartmentIds.add(
                                selectedClass.departmentId!,
                              );
                            }
                          }
                        });
                      },
                    ),
                    const SizedBox(height: 12),
                  ],
                  TextFormField(
                    controller: _emailController,
                    textInputAction: TextInputAction.next,
                    keyboardType: TextInputType.emailAddress,
                    decoration: InputDecoration(
                      labelText: 'Email',
                      hintText: 'e.g. teacher@institute.edu',
                      prefixIcon: Icon(Icons.email_outlined),
                    ),
                    validator: _required,
                  ),
                  const SizedBox(height: 12),
                  ResponsiveFormRow(
                    children: [
                      TextFormField(
                        controller: _usernameController,
                        textInputAction: TextInputAction.next,
                        decoration: InputDecoration(
                          labelText: 'Username',
                          hintText: 'e.g. teacher01',
                          prefixIcon: Icon(Icons.alternate_email_rounded),
                        ),
                        validator: _required,
                      ),
                      TextFormField(
                        controller: _passwordController,
                        textInputAction: TextInputAction.next,
                        obscureText: _obscurePassword,
                        decoration: InputDecoration(
                          labelText: 'Password',
                          prefixIcon: const Icon(Icons.lock_outline_rounded),
                          suffixIcon: IconButton(
                            icon: Icon(
                              _obscurePassword
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                            ),
                            onPressed: () => setState(
                              () => _obscurePassword = !_obscurePassword,
                            ),
                          ),
                        ),
                        validator: _required,
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  TeacherSubjectsSection(
                    subjects:
                        widget.store?.subjectsSortedByAssignment ??
                        widget.subjects,
                    initialSelectedIds: _selectedSubjectIds,
                    selectedClassId: _selectedClassId,
                    teacherId: widget.teacher.id,
                    teacherName: widget.teacher.name,
                    store: widget.store,
                    onChanged: (ids) {
                      setState(() {
                        _selectedSubjectIds
                          ..clear()
                          ..addAll(ids);
                      });
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Save')),
      ],
    );
  }
}

@Deprecated('Use UnifiedUserDialog with addStudent mode instead.')
class AddStudentDialog extends StatefulWidget {
  const AddStudentDialog({super.key, required this.classes});

  final List<SchoolClass> classes;

  @override
  State<AddStudentDialog> createState() => _AddStudentDialogState();
}

class _AddStudentDialogState extends State<AddStudentDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _rollController;
  late String _classId;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController();
    _rollController = TextEditingController();
    _classId = _availableClasses.firstOrNull?.id ?? '';
  }

  List<SchoolClass> get _availableClasses => widget.classes
      .where((schoolClass) => schoolClass.id.isNotEmpty)
      .fold(<String, SchoolClass>{}, (items, schoolClass) {
        items.putIfAbsent(schoolClass.id, () => schoolClass);
        return items;
      })
      .values
      .toList();

  @override
  void dispose() {
    _nameController.dispose();
    _rollController.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final selectedClass = _availableClasses
        .where((schoolClass) => schoolClass.id == _classId)
        .firstOrNull;
    if (selectedClass == null) return;
    Navigator.of(context).pop(
      AddStudentResult(
        name: _nameController.text,
        rollNumber: _rollController.text,
        classId: _classId,
        fatherName: '',
        registrationNo: null,
        departmentId: selectedClass.departmentId,
        academicSessionId: selectedClass.academicSessionId,
        currentYear: selectedClass.currentYear.isNotEmpty
            ? selectedClass.currentYear
            : AcademicYears.defaultValue,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final classes = _availableClasses;
    final safeClassId = classes.any((schoolClass) => schoolClass.id == _classId)
        ? _classId
        : null;

    return AlertDialog(
      insetPadding: AppResponsive.dialogInsetPadding,
      title: const Text('Add student'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SizedBox(
          width: double.maxFinite,
          child: Form(
            key: _formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextFormField(
                    key: const Key('studentNameField'),
                    controller: _nameController,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(
                      labelText: 'Full name',
                      prefixIcon: Icon(Icons.person_outline_rounded),
                    ),
                    validator: _required,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    key: const Key('studentRollField'),
                    controller: _rollController,
                    textInputAction: TextInputAction.done,
                    decoration: InputDecoration(
                      labelText: 'Roll number',
                      hintText: 'e.g. 09A-21',
                      prefixIcon: Icon(Icons.badge_outlined),
                    ),
                    validator: _required,
                  ),
                  const SizedBox(height: 12),
                  AppDropdownButtonFormField<String>(
                    key: ValueKey('studentClassField-$safeClassId'),
                    initialValue: safeClassId,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: 'Class & Year',
                      prefixIcon: Icon(Icons.class_rounded),
                    ),
                    items: classes
                        .map(
                          (item) => DropdownMenuItem(
                            value: item.id,
                            child: Text(
                              item.displayName,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (value) {
                      if (value != null &&
                          classes.any(
                            (schoolClass) => schoolClass.id == value,
                          )) {
                        _classId = value;
                      }
                    },
                    validator: (value) =>
                        value == null ||
                            !classes.any(
                              (schoolClass) => schoolClass.id == value,
                            )
                        ? 'Class is required'
                        : null,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('confirmAddButton'),
          onPressed: _submit,
          child: const Text('Add'),
        ),
      ],
    );
  }
}

class EditStudentDialog extends StatefulWidget {
  const EditStudentDialog({
    super.key,
    required this.student,
    required this.classes,
    this.loginUsername,
  });

  final Student student;
  final List<SchoolClass> classes;
  final String? loginUsername;

  @override
  State<EditStudentDialog> createState() => _EditStudentDialogState();
}

class _EditStudentDialogState extends State<EditStudentDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _rollController;
  late String _classId;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.student.name);
    _rollController = TextEditingController(text: widget.student.rollNumber);
    _classId = widget.student.classId;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _rollController.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    Navigator.of(context).pop(
      widget.student.copyWith(
        name: _nameController.text.trim(),
        rollNumber: _rollController.text.trim(),
        classId: _classId,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final classItems = <String, SchoolClass>{
      for (final schoolClass in widget.classes) schoolClass.id: schoolClass,
    }.values.toList();
    final safeClassId = classItems.any((item) => item.id == _classId)
        ? _classId
        : classItems.firstOrNull?.id;

    return AlertDialog(
      insetPadding: AppResponsive.dialogInsetPadding,
      title: Text('Edit ${widget.student.name}'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SizedBox(
          width: double.maxFinite,
          child: Form(
            key: _formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextFormField(
                    controller: _nameController,
                    decoration: const InputDecoration(
                      labelText: 'Full name *',
                      prefixIcon: Icon(Icons.person_outline_rounded),
                    ),
                    validator: _required,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _rollController,
                    decoration: const InputDecoration(
                      labelText: 'Roll number *',
                      prefixIcon: Icon(Icons.badge_outlined),
                    ),
                    validator: _required,
                  ),
                  const SizedBox(height: 12),
                  AppDropdownButtonFormField<String>(
                    key: ValueKey('edit-student-class-$safeClassId'),
                    initialValue: safeClassId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Class',
                      prefixIcon: Icon(Icons.class_outlined),
                    ),
                    items: classItems
                        .map(
                          (schoolClass) => DropdownMenuItem<String>(
                            key: ValueKey(
                              'edit-student-class-option-${schoolClass.id}',
                            ),
                            value: schoolClass.id,
                            child: Text(
                              schoolClass.displayName,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (value) {
                      if (value != null &&
                          classItems.any((item) => item.id == value)) {
                        setState(() => _classId = value);
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Chip(
                      avatar: Icon(
                        widget.student.userId == null
                            ? Icons.link_off_rounded
                            : Icons.link_rounded,
                        size: 18,
                      ),
                      label: Text(
                        widget.student.userId == null
                            ? 'No login account'
                            : widget.loginUsername != null
                            ? 'Linked to @${widget.loginUsername}'
                            : 'Linked to login account',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      backgroundColor: colors.surfaceContainerHigh,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Save')),
      ],
    );
  }
}

/// Dialog to promote or move a student to a different class / academic year / session.
class PromoteStudentDialog extends StatefulWidget {
  const PromoteStudentDialog({
    super.key,
    required this.student,
    required this.classes,
    this.sessions = const [],
  });

  final Student student;
  final List<SchoolClass> classes;
  final List<AcademicSession> sessions;

  @override
  State<PromoteStudentDialog> createState() => _PromoteStudentDialogState();
}

class _PromoteStudentDialogState extends State<PromoteStudentDialog> {
  late String _selectedClassId;
  late String _selectedYear;

  @override
  void initState() {
    super.initState();
    _selectedClassId = widget.student.classId;
    _selectedYear = widget.student.currentYear;

    // Suggest next year if 1st Year or 2nd Year
    if (_selectedYear == '1st Year') {
      _selectedYear = '2nd Year';
    } else if (_selectedYear == '2nd Year') {
      _selectedYear = '3rd Year';
    }
  }

  void _submit() {
    final selectedClass = widget.classes
        .where((c) => c.id == _selectedClassId)
        .firstOrNull;
    Navigator.of(context).pop(
      PromoteStudentResult(
        newClassId: _selectedClassId,
        newYear: _selectedYear,
        newAcademicSessionId:
            selectedClass?.academicSessionId ??
            widget.student.academicSessionId,
        newDepartmentId: selectedClass?.departmentId,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      insetPadding: AppResponsive.dialogInsetPadding,
      title: const Text('Promote / Move Student'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Move ${widget.student.name} to the next academic year or session without modifying previous attendance records.',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: 12),
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: const EdgeInsets.only(top: 8, bottom: 4),
                  initiallyExpanded: false,
                  title: Text(
                    'Target class & year (optional)',
                    style: Theme.of(context).textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  children: [
                    AppDropdownButtonFormField<String>(
                      initialValue: _selectedClassId,
                      decoration: const InputDecoration(
                        labelText: 'Target Class',
                        prefixIcon: Icon(Icons.class_rounded),
                      ),
                      isExpanded: true,
                      items: widget.classes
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
                        if (val != null) {
                          setState(() {
                            _selectedClassId = val;
                            // Auto-fill year from the selected class (override allowed).
                            final selectedClass = widget.classes
                                .where((c) => c.id == val)
                                .firstOrNull;
                            if (selectedClass != null &&
                                selectedClass.currentYear.isNotEmpty) {
                              _selectedYear = selectedClass.currentYear;
                            }
                          });
                        }
                      },
                    ),
                    const SizedBox(height: 12),
                    AppDropdownButtonFormField<String>(
                      key: ValueKey('promote_year_$_selectedYear'),
                      isExpanded: true,
                      initialValue: _selectedYear,
                      decoration: const InputDecoration(
                        labelText: 'Academic Year',
                        prefixIcon: Icon(Icons.timeline_rounded),
                      ),
                      items: AcademicYears.labels
                          .map(
                            (y) => DropdownMenuItem(
                              value: y,
                              child: Text(y, overflow: TextOverflow.ellipsis),
                            ),
                          )
                          .toList(),
                      onChanged: (val) {
                        if (val != null) setState(() => _selectedYear = val);
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Confirm Move')),
      ],
    );
  }
}

/// Dialog to add a new academic session (e.g. 2026-27).
class AddAcademicSessionDialog extends StatefulWidget {
  const AddAcademicSessionDialog({super.key});

  @override
  State<AddAcademicSessionDialog> createState() =>
      _AddAcademicSessionDialogState();
}

class _AddAcademicSessionDialogState extends State<AddAcademicSessionDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  final DateTime _startDate = DateTime.now();
  final DateTime _endDate = DateTime.now().add(const Duration(days: 365));
  bool _isCurrent = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(
      text: MigrationHelpers.currentAcademicSessionName(DateTime.now()),
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    Navigator.of(context).pop(
      AddAcademicSessionResult(
        name: _nameController.text.trim(),
        startDate: _startDate,
        endDate: _endDate,
        isCurrent: _isCurrent,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      insetPadding: AppResponsive.dialogInsetPadding,
      title: const Text('Add Academic Session'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SizedBox(
          width: double.maxFinite,
          child: Form(
            key: _formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: _nameController,
                    decoration: InputDecoration(
                      labelText: 'Session Name',
                      hintText: 'e.g. 2026-27',
                      prefixIcon: Icon(Icons.date_range_rounded),
                    ),
                    validator: _required,
                  ),
                  const SizedBox(height: 12),
                  SwitchListTile(
                    value: _isCurrent,
                    title: const Text('Set as Current Active Session'),
                    onChanged: (val) => setState(() => _isCurrent = val),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Add Session')),
      ],
    );
  }
}

/// Dialog to add a new department.
class AddDepartmentDialog extends StatefulWidget {
  const AddDepartmentDialog({super.key});

  @override
  State<AddDepartmentDialog> createState() => _AddDepartmentDialogState();
}

class _AddDepartmentDialogState extends State<AddDepartmentDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _codeController;
  late final TextEditingController _descriptionController;
  bool _isActive = true;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController();
    _codeController = TextEditingController();
    _descriptionController = TextEditingController();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _codeController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    Navigator.of(context).pop(
      AddDepartmentResult(
        name: _nameController.text.trim(),
        code: _codeController.text.trim().toUpperCase(),
        description: _descriptionController.text.trim(),
        isActive: _isActive,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      insetPadding: AppResponsive.dialogInsetPadding,
      title: const Text('Add department'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SizedBox(
          width: double.maxFinite,
          child: Form(
            key: _formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextFormField(
                    key: const Key('departmentNameField'),
                    controller: _nameController,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(
                      labelText: 'Department name',
                      hintText: 'e.g. Computer Information Technology',
                      prefixIcon: Icon(Icons.apartment_rounded),
                    ),
                    validator: _required,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    key: const Key('departmentCodeField'),
                    controller: _codeController,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(
                      labelText: 'Department code',
                      hintText: 'e.g. CIT',
                      prefixIcon: Icon(Icons.label_outline_rounded),
                    ),
                    validator: _required,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _descriptionController,
                    textInputAction: TextInputAction.done,
                    decoration: InputDecoration(
                      labelText: 'Description',
                      hintText: 'Optional description',
                      prefixIcon: Icon(Icons.note_outlined),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SwitchListTile(
                    value: _isActive,
                    title: const Text('Active'),
                    subtitle: const Text(
                      'Inactive departments are hidden from pickers',
                    ),
                    onChanged: (val) => setState(() => _isActive = val),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('confirmAddButton'),
          onPressed: _submit,
          child: const Text('Add'),
        ),
      ],
    );
  }
}

/// Dialog to edit an existing department.
class EditDepartmentDialog extends StatefulWidget {
  const EditDepartmentDialog({super.key, required this.department});

  final Department department;

  @override
  State<EditDepartmentDialog> createState() => _EditDepartmentDialogState();
}

class _EditDepartmentDialogState extends State<EditDepartmentDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _codeController;
  late final TextEditingController _descriptionController;
  late bool _isActive;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.department.name);
    _codeController = TextEditingController(text: widget.department.code);
    _descriptionController = TextEditingController(
      text: widget.department.description,
    );
    _isActive = widget.department.isActive;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _codeController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    Navigator.of(context).pop(
      EditDepartmentResult(
        id: widget.department.id,
        name: _nameController.text.trim(),
        code: _codeController.text.trim().toUpperCase(),
        description: _descriptionController.text.trim(),
        isActive: _isActive,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      insetPadding: AppResponsive.dialogInsetPadding,
      title: const Text('Edit department'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SizedBox(
          width: double.maxFinite,
          child: Form(
            key: _formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextFormField(
                    key: const Key('editDepartmentNameField'),
                    controller: _nameController,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(
                      labelText: 'Department name',
                      hintText: 'e.g. Computer Information Technology',
                      prefixIcon: Icon(Icons.apartment_rounded),
                    ),
                    validator: _required,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    key: const Key('editDepartmentCodeField'),
                    controller: _codeController,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(
                      labelText: 'Department code',
                      hintText: 'e.g. CIT',
                      prefixIcon: Icon(Icons.label_outline_rounded),
                    ),
                    validator: _required,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _descriptionController,
                    textInputAction: TextInputAction.done,
                    decoration: InputDecoration(
                      labelText: 'Description',
                      hintText: 'Optional description',
                      prefixIcon: Icon(Icons.note_outlined),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SwitchListTile(
                    value: _isActive,
                    title: const Text('Active'),
                    subtitle: const Text(
                      'Inactive departments are hidden from pickers',
                    ),
                    onChanged: (val) => setState(() => _isActive = val),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('confirmSaveButton'),
          onPressed: _submit,
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// Dialog to edit an existing academic session (e.g. 2026-27).
class EditAcademicSessionDialog extends StatefulWidget {
  const EditAcademicSessionDialog({super.key, required this.session});

  final AcademicSession session;

  @override
  State<EditAcademicSessionDialog> createState() =>
      _EditAcademicSessionDialogState();
}

class _EditAcademicSessionDialogState extends State<EditAcademicSessionDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final DateTime _startDate;
  late final DateTime _endDate;
  late bool _isCurrent;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.session.name);
    _startDate = widget.session.startDate;
    _endDate = widget.session.endDate;
    _isCurrent = widget.session.isCurrent;
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    Navigator.of(context).pop(
      EditAcademicSessionResult(
        id: widget.session.id,
        name: _nameController.text.trim(),
        startDate: _startDate,
        endDate: _endDate,
        isCurrent: _isCurrent,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      insetPadding: AppResponsive.dialogInsetPadding,
      title: const Text('Edit Academic Session'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SizedBox(
          width: double.maxFinite,
          child: Form(
            key: _formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: _nameController,
                    decoration: InputDecoration(
                      labelText: 'Session Name',
                      hintText: 'e.g. 2026-27',
                      prefixIcon: Icon(Icons.date_range_rounded),
                    ),
                    validator: _required,
                  ),
                  const SizedBox(height: 12),
                  SwitchListTile(
                    value: _isCurrent,
                    title: const Text('Set as Current Active Session'),
                    onChanged: (val) => setState(() => _isCurrent = val),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Save')),
      ],
    );
  }
}

String? _required(String? value) {
  if (value == null || value.trim().isEmpty) {
    return 'Required';
  }
  return null;
}

/// Result returned by [showLabInventoryFormDialog].
///
/// [id] is `null` when adding a new item and holds the existing item's id
/// when editing.
class LabInventoryFormResult {
  const LabInventoryFormResult({
    this.id,
    required this.itemName,
    required this.departmentId,
    required this.category,
    required this.currentStock,
    required this.unit,
    required this.reorderLevel,
  });

  final String? id;
  final String itemName;
  final String departmentId;
  final InventoryCategory category;
  final double currentStock;
  final String unit;
  final double reorderLevel;

  /// Builds a [LabInventory] from the form result. For new items the model
  /// generates its own id; for edits [id] is preserved.
  LabInventory toInventory() => LabInventory(
    id: id,
    itemName: itemName,
    departmentId: departmentId,
    category: category,
    currentStock: currentStock,
    unit: unit,
    reorderLevel: reorderLevel,
  );
}

/// Shows a form dialog to add a new lab inventory item or edit an existing
/// one. When [item] is `null` the dialog creates a new record; otherwise the
/// form is pre-populated for editing [item].
///
/// [departments] drives the department dropdown. `LabInventory.departmentId`
/// is required, so saving is blocked when no departments are available.
Future<LabInventoryFormResult?> showLabInventoryFormDialog({
  required BuildContext context,
  required List<Department> departments,
  LabInventory? item,
}) async {
  return showDialog<LabInventoryFormResult>(
    context: context,
    builder: (ctx) =>
        _LabInventoryFormDialog(departments: departments, item: item),
  );
}

class _LabInventoryFormDialog extends StatefulWidget {
  const _LabInventoryFormDialog({required this.departments, this.item});

  final List<Department> departments;
  final LabInventory? item;

  @override
  State<_LabInventoryFormDialog> createState() =>
      _LabInventoryFormDialogState();
}

class _LabInventoryFormDialogState extends State<_LabInventoryFormDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _itemNameController;
  late final TextEditingController _unitController;
  late final TextEditingController _currentStockController;
  late final TextEditingController _reorderLevelController;
  String? _selectedDepartmentId;
  late InventoryCategory _selectedCategory;

  @override
  void initState() {
    super.initState();
    _itemNameController = TextEditingController(
      text: widget.item?.itemName ?? '',
    );
    _unitController = TextEditingController(text: widget.item?.unit ?? 'pcs');
    _currentStockController = TextEditingController(
      text: widget.item?.currentStock.toString() ?? '',
    );
    _reorderLevelController = TextEditingController(
      text: widget.item?.reorderLevel.toString() ?? '',
    );
    _selectedDepartmentId = widget.item?.departmentId;
    _selectedCategory =
        widget.item?.category ?? InventoryCategory.hardwareEquipment;
  }

  @override
  void dispose() {
    _itemNameController.dispose();
    _unitController.dispose();
    _currentStockController.dispose();
    _reorderLevelController.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    if (_selectedDepartmentId == null || _selectedDepartmentId!.isEmpty) {
      return;
    }
    Navigator.of(context).pop(
      LabInventoryFormResult(
        id: widget.item?.id,
        itemName: _itemNameController.text.trim(),
        departmentId: _selectedDepartmentId!,
        category: _selectedCategory,
        currentStock:
            double.tryParse(_currentStockController.text.trim()) ?? 0.0,
        unit: _unitController.text.trim().isNotEmpty
            ? _unitController.text.trim()
            : 'pcs',
        reorderLevel:
            double.tryParse(_reorderLevelController.text.trim()) ?? 0.0,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isEdit = widget.item != null;

    return AlertDialog(
      insetPadding: AppResponsive.dialogInsetPadding,
      title: Text(isEdit ? 'Edit inventory item' : 'Add inventory item'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SizedBox(
          width: double.maxFinite,
          child: Form(
            key: _formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextFormField(
                    key: const Key('labInventoryItemNameField'),
                    controller: _itemNameController,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(
                      labelText: 'Item name',
                      hintText: 'e.g. Burette, 50 mL',
                      prefixIcon: const Icon(Icons.inventory_2_outlined),
                    ),
                    validator: _required,
                  ),
                  const SizedBox(height: 12),
                  if (widget.departments.isNotEmpty) ...[
                    AppDropdownButtonFormField<String>(
                      initialValue: _selectedDepartmentId,
                      decoration: InputDecoration(
                        labelText: 'Department',
                        prefixIcon: const Icon(Icons.apartment_rounded),
                      ),
                      isExpanded: true,
                      items: widget.departments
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
                      onChanged: (val) =>
                          setState(() => _selectedDepartmentId = val),
                    ),
                    const SizedBox(height: 12),
                  ] else ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        'No departments available. Add a department first.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                  AppDropdownButtonFormField<InventoryCategory>(
                    initialValue: _selectedCategory,
                    decoration: InputDecoration(
                      labelText: 'Category',
                      prefixIcon: const Icon(Icons.category_outlined),
                    ),
                    isExpanded: true,
                    items: InventoryCategory.values
                        .map(
                          (c) => DropdownMenuItem(
                            value: c,
                            child: Text(
                              c.label,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (val) =>
                        setState(() => _selectedCategory = val!),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    key: const Key('labInventoryUnitField'),
                    controller: _unitController,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(
                      labelText: 'Unit',
                      hintText: 'e.g. pcs, kg, L',
                      prefixIcon: const Icon(Icons.scale_outlined),
                    ),
                    validator: _required,
                  ),
                  const SizedBox(height: 12),
                  ResponsiveFormRow(
                    children: [
                      TextFormField(
                        key: const Key('labInventoryCurrentStockField'),
                        controller: _currentStockController,
                        textInputAction: TextInputAction.next,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: 'Current stock',
                          prefixIcon: const Icon(Icons.numbers_outlined),
                        ),
                        validator: (val) {
                          if (val == null || val.trim().isEmpty) {
                            return 'Required';
                          }
                          if (double.tryParse(val.trim()) == null) {
                            return 'Enter a number';
                          }
                          return null;
                        },
                      ),
                      TextFormField(
                        key: const Key('labInventoryReorderLevelField'),
                        controller: _reorderLevelController,
                        textInputAction: TextInputAction.done,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: 'Reorder level',
                          prefixIcon: const Icon(Icons.warning_outlined),
                        ),
                        validator: (val) {
                          if (val == null || val.trim().isEmpty) {
                            return 'Required';
                          }
                          if (double.tryParse(val.trim()) == null) {
                            return 'Enter a number';
                          }
                          return null;
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('labInventorySaveButton'),
          onPressed: _submit,
          child: Text(isEdit ? 'Save' : 'Add'),
        ),
      ],
    );
  }
}
