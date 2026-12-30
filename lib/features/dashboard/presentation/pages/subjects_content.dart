import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/state/rbac_store.dart';
import 'package:attendance_app/core/state/syllabus_store.dart';
import 'package:attendance_app/core/utils/responsive.dart';
import 'package:attendance_app/core/widgets/online_action_guard.dart';
import 'package:attendance_app/core/widgets/permission_guard.dart';
import 'package:attendance_app/core/widgets/themed_dropdown.dart';
import 'package:attendance_app/features/dashboard/presentation/pages/subject_outline_page.dart';

/// Page that lists subjects for a given class and lets the user add or remove them.
class SubjectsContent extends StatefulWidget {
  const SubjectsContent({super.key, required this.schoolClass});

  final SchoolClass schoolClass;

  @override
  State<SubjectsContent> createState() => _SubjectsContentState();
}

class _SubjectsContentState extends State<SubjectsContent> {
  Future<void> _showAddSubjectDialog(InstituteStore store) async {
    final result = await showDialog<_AddSubjectResult>(
      context: context,
      builder: (ctx) => _AddSubjectDialog(
        teachers: store.teachers,
        defaultYear: widget.schoolClass.currentYear,
        departmentId: widget.schoolClass.departmentId,
      ),
    );

    if (result == null || !mounted) return;

    try {
      await store.addSubject(
        name: result.name,
        code: result.code,
        teacherName: result.teacherName,
        classId: widget.schoolClass.id,
        departmentId: widget.schoolClass.departmentId,
        academicSessionId: widget.schoolClass.academicSessionId,
        year: result.year.isNotEmpty
            ? result.year
            : widget.schoolClass.currentYear,
        subjectType: result.subjectType,
        contactHours: result.contactHours,
        teacherId: result.teacherId,
      );
    } on PermissionDeniedException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Permission denied: ${e.permissionCode}'),
          backgroundColor: Theme.of(context).colorScheme.error,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Subject "${result.name}" added'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _confirmDelete(InstituteStore store, Subject subject) async {
    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete subject'),
        content: Text(
          'Remove "${subject.name} (${subject.code})" from ${widget.schoolClass.displayName}?',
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
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (shouldDelete == true && mounted) {
      try {
        await store.deleteSubject(subject.id);
      } on PermissionDeniedException catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Permission denied: ${e.permissionCode}'),
            backgroundColor: Theme.of(context).colorScheme.error,
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${subject.name} deleted'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final store = context.watch<InstituteStore>();
    final rbacStore = context.watch<RBACStore>();
    final syllabusStore = context.watch<SyllabusStore>();
    final subjects = store.subjectsForClass(widget.schoolClass.id);
    final dept = store.departmentById(widget.schoolClass.departmentId);
    final session =
        store.academicSessionById(widget.schoolClass.academicSessionId);

    /// Whether the current user may open a subject's course outline (read or
    /// manage permission).
    final canViewOutline = rbacStore.hasPermission(PermissionCodes.syllabusView) ||
        rbacStore.hasPermission(PermissionCodes.syllabusManage);

    return Scaffold(
      appBar: AppBar(
        title: Text(
          '${widget.schoolClass.displayName} — Subjects',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 1,
      ),
      floatingActionButton: PermissionGuard(
        permission: PermissionCodes.classManage,
        departmentId: widget.schoolClass.departmentId,
        child: OnlineActionGuard.builder(
          builder: (context, isOnline) => FloatingActionButton.extended(
            onPressed: isOnline ? () => _showAddSubjectDialog(store) : null,
            icon: const Icon(Icons.add_rounded),
            label: const Text('Add Subject'),
          ),
        ),
      ),
      body: SafeArea(
        child: Padding(
          padding: AppResponsive.pagePadding(MediaQuery.sizeOf(context).width),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Class info header
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: colorScheme.primaryContainer.withValues(alpha: 0.3),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: colorScheme.primaryContainer,
                  ),
                ),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 24,
                      backgroundColor: colorScheme.primaryContainer,
                      child: Icon(
                        Icons.class_rounded,
                        color: colorScheme.onPrimaryContainer,
                        size: 28,
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.schoolClass.displayName,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            children: [
                              Text(
                                '${subjects.length} ${subjects.length == 1 ? 'subject' : 'subjects'}',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                              if (dept != null)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 1),
                                  decoration: BoxDecoration(
                                    color: colorScheme.secondaryContainer,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    dept.code,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                      color: colorScheme.onSecondaryContainer,
                                    ),
                                  ),
                                ),
                              if (session != null)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 1),
                                  decoration: BoxDecoration(
                                    color: colorScheme.surfaceContainerHighest,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    session.name,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      'Subjects for ${widget.schoolClass.currentYear.isNotEmpty ? widget.schoolClass.currentYear : "All Years"}',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${subjects.length} ${subjects.length == 1 ? "Subject" : "Subjects"}',
                    softWrap: false,
                    style: TextStyle(
                      fontSize: 12,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child: subjects.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.menu_book_outlined,
                              size: 64,
                              color: colorScheme.onSurfaceVariant
                                  .withValues(alpha: 0.4),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              'No subjects yet',
                              style: theme.textTheme.titleMedium?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Tap the button below to add a subject',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: colorScheme.onSurfaceVariant
                                    .withValues(alpha: 0.7),
                              ),
                            ),
                          ],
                        ),
                      )
                    : ListView.builder(
                        itemCount: subjects.length,
                        itemBuilder: (context, index) {
                          final subject = subjects[index];
                          final subjectChapters =
                              syllabusStore.chaptersForSubject(subject.id);
                          final subjectTopics =
                              syllabusStore.topicsForSubject(subject.id);
                          final coveredPct = subjectTopics.isEmpty
                              ? 0
                              : (syllabusStore
                                      .completionRatioForSubject(subject.id) *
                                  100)
                                  .round();
                          final isMobile = AppResponsive.isMobile(context);
                          final subjectActions = <Widget>[
                            PermissionGuard(
                              permission: PermissionCodes.syllabusView,
                              departmentId: widget.schoolClass.departmentId,
                              child: IconButton(
                                tooltip: 'Course Outline',
                                visualDensity: isMobile
                                    ? VisualDensity.compact
                                    : VisualDensity.standard,
                                icon: const Icon(Icons.description_rounded),
                                onPressed: () => _openCourseOutline(subject),
                              ),
                            ),
                            PermissionGuard(
                              permission: PermissionCodes.classManage,
                              departmentId: widget.schoolClass.departmentId,
                              fallback: const SizedBox.shrink(),
                              child: OnlineActionGuard.builder(
                                builder: (context, isOnline) => IconButton(
                                  tooltip: 'Delete subject',
                                  visualDensity: isMobile
                                      ? VisualDensity.compact
                                      : VisualDensity.standard,
                                  icon: Icon(
                                    Icons.delete_outline_rounded,
                                    color: colorScheme.error,
                                  ),
                                  onPressed: isOnline
                                      ? () => _confirmDelete(store, subject)
                                      : null,
                                ),
                              ),
                            ),
                          ];

                          return Card(
                            margin: const EdgeInsets.symmetric(vertical: 6),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(16),
                              onTap: canViewOutline
                                  ? () => _openCourseOutline(subject)
                                  : null,
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      crossAxisAlignment: isMobile
                                          ? CrossAxisAlignment.start
                                          : CrossAxisAlignment.center,
                                      children: [
                                        CircleAvatar(
                                          backgroundColor:
                                              colorScheme.secondaryContainer,
                                          child: Icon(
                                            Icons.menu_book_rounded,
                                            color: colorScheme
                                                .onSecondaryContainer,
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Wrap(
                                                spacing: 8,
                                                runSpacing: 4,
                                                crossAxisAlignment:
                                                    WrapCrossAlignment.center,
                                                children: [
                                                  Text(
                                                    subject.name,
                                                    style: const TextStyle(
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      fontSize: 15,
                                                    ),
                                                  ),
                                                  Container(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                        horizontal: 6,
                                                        vertical: 2),
                                                    decoration: BoxDecoration(
                                                      color: colorScheme
                                                          .tertiaryContainer,
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              6),
                                                    ),
                                                    child: Text(
                                                      subject.subjectType.label,
                                                      style: TextStyle(
                                                        fontSize: 10,
                                                        fontWeight:
                                                            FontWeight.bold,
                                                        color: colorScheme
                                                            .onTertiaryContainer,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                              const SizedBox(height: 4),
                                              Wrap(
                                                spacing: 8,
                                                runSpacing: 4,
                                                crossAxisAlignment:
                                                    WrapCrossAlignment.center,
                                                children: [
                                                  Text(
                                                    subject.code,
                                                    style: TextStyle(
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      color:
                                                          colorScheme.primary,
                                                    ),
                                                  ),
                                                  Text(
                                                      '• ${subject.teacherName}'),
                                                  if (subject.contactHours > 0)
                                                    Text(
                                                        '• ${subject.contactHours.toStringAsFixed(1)} hrs/wk'),
                                                  if (subject.year.isNotEmpty &&
                                                      widget.schoolClass
                                                          .currentYear.isEmpty)
                                                    Container(
                                                      padding: const EdgeInsets
                                                          .symmetric(
                                                          horizontal: 5,
                                                          vertical: 1),
                                                      decoration: BoxDecoration(
                                                        color: colorScheme
                                                            .surfaceContainerHighest,
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(4),
                                                      ),
                                                      child: Text(
                                                        subject.year,
                                                        style: const TextStyle(
                                                            fontSize: 10),
                                                      ),
                                                    ),
                                                  Text(
                                                    '${subjectChapters.length} Chapters • ${subjectTopics.length} Topics • $coveredPct% Covered',
                                                    style: theme
                                                        .textTheme.bodySmall
                                                        ?.copyWith(
                                                      color: colorScheme
                                                          .onSurfaceVariant,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ],
                                          ),
                                        ),
                                        if (!isMobile) ...subjectActions,
                                      ],
                                    ),
                                    if (isMobile) ...[
                                      const SizedBox(height: 6),
                                      const Divider(height: 1),
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.end,
                                        children: subjectActions,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openCourseOutline(Subject subject) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SubjectOutlinePage(subject: subject),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Add Subject Dialog
// ---------------------------------------------------------------------------

class _AddSubjectResult {
  const _AddSubjectResult({
    required this.name,
    required this.code,
    required this.teacherName,
    required this.year,
    required this.subjectType,
    required this.contactHours,
    this.teacherId,
  });

  final String name;
  final String code;
  final String teacherName;
  final String year;
  final SubjectType subjectType;
  final double contactHours;
  final String? teacherId;
}

class _AddSubjectDialog extends StatefulWidget {
  const _AddSubjectDialog({
    required this.teachers,
    this.defaultYear = '1st Year',
    this.departmentId,
  });

  final List<Teacher> teachers;
  final String defaultYear;
  final String? departmentId;

  @override
  State<_AddSubjectDialog> createState() => _AddSubjectDialogState();
}

class _AddSubjectDialogState extends State<_AddSubjectDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _codeController;
  late final TextEditingController _hoursController;
  late String _selectedYear;
  SubjectType _selectedType = SubjectType.theory;
  Teacher? _selectedTeacher;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController();
    _codeController = TextEditingController();
    _hoursController = TextEditingController();
    _selectedYear = widget.defaultYear.isNotEmpty
        ? widget.defaultYear
        : AcademicYears.defaultValue;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _codeController.dispose();
    _hoursController.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final hours = double.tryParse(_hoursController.text.trim()) ?? 0.0;
    Navigator.of(context).pop(
      _AddSubjectResult(
        name: _nameController.text.trim(),
        code: _codeController.text.trim(),
        teacherName: _selectedTeacher?.name ?? 'Unassigned',
        year: _selectedYear,
        subjectType: _selectedType,
        contactHours: hours,
        teacherId: _selectedTeacher?.id,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final deptTeachers = widget.departmentId != null
        ? widget.teachers
            .where((t) => t.departmentId == widget.departmentId)
            .toList()
        : <Teacher>[];
    final otherTeachers = widget.departmentId != null
        ? widget.teachers
            .where((t) => t.departmentId != widget.departmentId)
            .toList()
        : widget.teachers;
    final orderedTeachers = [...deptTeachers, ...otherTeachers];

    return AlertDialog(
      insetPadding: AppResponsive.dialogInsetPadding,
      title: const Text('Add subject'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 450),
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
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: 'Subject name',
                      hintText: 'e.g. Programming Concepts',
                      prefixIcon: Icon(Icons.menu_book_outlined),
                    ),
                    validator: _required,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _codeController,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: 'Subject code',
                      hintText: 'e.g. CIT-101',
                      prefixIcon: Icon(Icons.code_rounded),
                    ),
                    validator: _required,
                  ),
                  const SizedBox(height: 12),
                  AppDropdownButtonFormField<SubjectType>(
                    isExpanded: true,
                    initialValue: _selectedType,
                    decoration: const InputDecoration(
                      labelText: 'Subject Type',
                      prefixIcon: Icon(Icons.category_rounded),
                    ),
                    items: SubjectType.values
                        .map(
                          (t) => DropdownMenuItem(
                            value: t,
                            child: Text(
                              t.label,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (val) {
                      if (val != null) setState(() => _selectedType = val);
                    },
                  ),
                  const SizedBox(height: 12),
                  AppDropdownButtonFormField<Teacher>(
                    initialValue: _selectedTeacher,
                    decoration: const InputDecoration(
                      labelText: 'Assigned Teacher',
                      prefixIcon: Icon(Icons.person_outline_rounded),
                    ),
                    isExpanded: true,
                    items: [
                      const DropdownMenuItem<Teacher>(
                        value: null,
                        child: Text(
                          'Unassigned',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      ...orderedTeachers.map(
                        (teacher) {
                          final isOtherDept = deptTeachers.isNotEmpty &&
                              teacher.departmentId != widget.departmentId;
                          return DropdownMenuItem<Teacher>(
                            value: teacher,
                            child: Text(
                              isOtherDept
                                  ? '${teacher.name} [Other Dept]'
                                  : teacher.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                          );
                        },
                      ),
                    ],
                    onChanged: (value) =>
                        setState(() => _selectedTeacher = value),
                  ),
                  if (_selectedYear.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Auto-linked to $_selectedYear',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 4),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    childrenPadding: const EdgeInsets.only(top: 8, bottom: 4),
                    initiallyExpanded: false,
                    title: Text(
                      'More details (optional)',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                    children: [
                      TextFormField(
                        controller: _hoursController,
                        textInputAction: TextInputAction.done,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: const InputDecoration(
                          labelText: 'Contact Hrs',
                          hintText: '0',
                          prefixIcon: Icon(Icons.schedule_rounded),
                        ),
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
          onPressed: _submit,
          child: const Text('Add'),
        ),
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
