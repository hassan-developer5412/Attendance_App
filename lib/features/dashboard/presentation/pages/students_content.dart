import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:flutter/services.dart';

import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/models/user.dart';
import 'package:attendance_app/core/services/profile_photo_service.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/state/user_store.dart';
import 'package:attendance_app/core/utils/student_id_card_pdf_service.dart';
import 'package:attendance_app/features/dashboard/presentation/widgets/institute_form_dialogs.dart';
import 'package:attendance_app/features/dashboard/presentation/widgets/student_id_card_export_dialog.dart';
import 'package:attendance_app/features/users/presentation/widgets/unified_user_dialog.dart';
import 'package:attendance_app/core/widgets/themed_dropdown.dart';
import 'package:attendance_app/core/models/permission.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/utils/responsive.dart';
import 'package:attendance_app/core/utils/contact_launcher.dart';
import 'package:attendance_app/core/widgets/online_action_guard.dart';
import 'package:attendance_app/core/widgets/permission_guard.dart';

/// Student roster with admin add, promote/move, and delete actions.
/// Displays academic context: Department, Academic Session, Class Name, and Current Year (e.g. CIT-3rd Year).
class StudentsContent extends StatefulWidget {
  const StudentsContent({super.key});

  @override
  State<StudentsContent> createState() => _StudentsContentState();
}

class _StudentsContentState extends State<StudentsContent> {
  String _searchQuery = '';
  String? _filterClassId;
  late final TextEditingController _searchController;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<Student> _filtered(InstituteStore store) {
    var list = store.students;

    if (_filterClassId != null) {
      list = list.where((s) => s.classId == _filterClassId).toList();
    }

    if (_searchQuery.trim().isEmpty) return list;
    final query = _searchQuery.toLowerCase().trim();
    return list
        .where(
          (student) =>
              student.name.toLowerCase().contains(query) ||
              student.rollNumber.toLowerCase().contains(query) ||
              store.classLabel(student.classId).toLowerCase().contains(query) ||
              student.currentYear.toLowerCase().contains(query),
        )
        .toList();
  }

  Future<void> _confirmDelete(InstituteStore store, Student student) async {
    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete student'),
        content: Text(
          'Remove ${student.name} (${student.rollNumber}) from the student roster?',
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
        await store.deleteStudent(student.id);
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
          content: Text('${student.name} deleted'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _showAddDialog(InstituteStore store) async {
    if (store.classes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Please add a class first, then enroll students in it.',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final created = await showDialog<bool>(
      context: context,
      builder: (ctx) => UnifiedUserDialog(
        mode: UnifiedUserEntryMode.addStudent,
        classes: store.classes,
        departments: store.activeDepartments,
        subjects: store.subjectsSortedByAssignment,
        store: store,
      ),
    );

    if (created != true || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Student added'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _showEditDialog(
    InstituteStore store,
    Student student, {
    String? loginUsername,
  }) async {
    final updated = await showDialog<Student>(
      context: context,
      builder: (ctx) => EditStudentDialog(
        student: student,
        classes: store.classes,
        loginUsername: loginUsername,
      ),
    );
    if (updated == null || !mounted) return;

    try {
      await store.updateStudent(updated);
    } on PermissionDeniedException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Permission denied: ${error.permissionCode}'),
          backgroundColor: Theme.of(context).colorScheme.error,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  bool _hasContactNumbers(Student student) => [
    student.parentPhone,
    student.parentWhatsapp,
    student.studentPhone,
    student.studentWhatsapp,
  ].any((number) => number?.trim().isNotEmpty == true);

  Future<void> _showContactActions(Student student, String classLabel) async {
    final isMobile = AppResponsive.isMobileWidth(
      MediaQuery.sizeOf(context).width,
    );
    final greeting =
        'Assalam-o-Alaikum, regarding student ${student.name} '
        '(Roll No. ${student.rollNumber}, $classLabel)...';

    if (isMobile) {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (context) =>
            SafeArea(child: _contactActionsContent(context, student, greeting)),
      );
    } else {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Contact student / parent'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: _contactActionsContent(context, student, greeting),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    }
  }

  Widget _contactActionsContent(
    BuildContext context,
    Student student,
    String greeting,
  ) {
    final groups = <Widget>[];
    if (_hasNumber(student.parentPhone) || _hasNumber(student.parentWhatsapp)) {
      groups.add(
        _contactGroup(
          context,
          title: 'Parent',
          phone: student.parentPhone,
          whatsapp: student.parentWhatsapp,
          greeting: greeting,
        ),
      );
    }
    if (_hasNumber(student.studentPhone) ||
        _hasNumber(student.studentWhatsapp)) {
      if (groups.isNotEmpty) groups.add(const Divider(height: 24));
      groups.add(
        _contactGroup(
          context,
          title: 'Student',
          phone: student.studentPhone,
          whatsapp: student.studentWhatsapp,
          greeting: greeting,
        ),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: groups,
      ),
    );
  }

  bool _hasNumber(String? value) => value?.trim().isNotEmpty == true;

  Widget _contactGroup(
    BuildContext context, {
    required String title,
    required String? phone,
    required String? whatsapp,
    required String greeting,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        if (_hasNumber(phone))
          _contactNumberRow(
            context,
            label: 'Phone',
            number: phone!,
            actionLabel: 'Call',
            actionIcon: Icons.call_outlined,
            onAction: () => ContactLauncher.launchPhoneCall(context, phone),
          ),
        if (_hasNumber(whatsapp))
          _contactNumberRow(
            context,
            label: 'WhatsApp',
            number: whatsapp!,
            actionLabel: 'WhatsApp',
            actionIcon: Icons.chat_outlined,
            onAction: () => ContactLauncher.launchWhatsApp(
              context,
              whatsapp,
              message: greeting,
            ),
          ),
      ],
    );
  }

  Widget _contactNumberRow(
    BuildContext context, {
    required String label,
    required String number,
    required String actionLabel,
    required IconData actionIcon,
    required VoidCallback onAction,
  }) {
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$label: $number', maxLines: 2, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            children: [
              TextButton.icon(
                onPressed: onAction,
                icon: Icon(actionIcon, size: 18),
                label: Text(actionLabel),
              ),
              TextButton.icon(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: number));
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Phone number copied'),
                      behavior: SnackBarBehavior.floating,
                      duration: Duration(seconds: 2),
                    ),
                  );
                },
                icon: const Icon(Icons.copy_outlined, size: 18),
                label: const Text('Copy'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _showPromoteDialog(InstituteStore store, Student student) async {
    final result = await showDialog<PromoteStudentResult>(
      context: context,
      builder: (ctx) => PromoteStudentDialog(
        student: student,
        classes: store.classes,
        sessions: store.academicSessions,
      ),
    );

    if (result == null || !mounted) return;

    try {
      await store.promoteOrMoveStudent(
        studentId: student.id,
        newClassId: result.newClassId,
        newYear: result.newYear,
        newAcademicSessionId: result.newAcademicSessionId,
        newDepartmentId: result.newDepartmentId,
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
        content: Text(
          '${student.name} advanced to ${result.newYear} (${store.classLabel(result.newClassId)})',
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _exportIdCards(
    InstituteStore store,
    List<Student> candidates,
    List<User> users,
  ) async {
    final missingPhotos = <String>{};
    for (final student in candidates) {
      final linkedUser = student.userId == null
          ? null
          : users.where((user) => user.id == student.userId).firstOrNull;
      final photoPath = linkedUser?.photoPath ?? student.photoPath;
      if (photoPath == null || photoPath.trim().isEmpty) {
        missingPhotos.add(student.id);
      }
    }

    final firstStudent = candidates.first;
    final firstClass = store.classById(firstStudent.classId);
    final initialSession = store.academicSessionById(
      firstStudent.academicSessionId ?? firstClass?.academicSessionId,
    );
    final options = await StudentIdCardExportDialog.show(
      context: context,
      students: candidates,
      initialSession: initialSession ?? store.currentAcademicSession,
      studentsMissingPhotos: missingPhotos,
    );
    if (options == null || !mounted) return;

    try {
      final cards = await Future.wait(
        options.students.map((student) async {
          final cls = store.classById(student.classId);
          final department = store.departmentById(
            student.departmentId ?? cls?.departmentId,
          );
          final session = store.academicSessionById(
            student.academicSessionId ?? cls?.academicSessionId,
          );
          final linkedUser = student.userId == null
              ? null
              : users.where((user) => user.id == student.userId).firstOrNull;
          final photoBytes = await ProfilePhotoService.instance.getPhotoBytes(
            linkedUser?.photoPath ?? student.photoPath,
          );
          final fallbackYear = DateTime.now().year;
          final academicYear =
              session?.name ??
              store.currentAcademicSession?.name ??
              '$fallbackYear-${(fallbackYear + 1).toString().substring(2)}';
          final className = cls?.className.trim().isNotEmpty == true
              ? cls!.className.trim()
              : store.classLabel(student.classId);
          return StudentIdCardData(
            student: student,
            departmentCode: department?.code ?? '-',
            technologyLabel: department?.code ?? department?.name ?? '-',
            classLabel: '$className - ${student.currentYear}',
            yearLabel: student.currentYear,
            academicYear: academicYear,
            issueDate: options.issueDate,
            validDate: options.validDate,
            photoBytes: photoBytes,
            includeQrCode: options.includeQrCode,
          );
        }),
      );
      final isBatchExport = candidates.length > 1;
      final bytes = isBatchExport
          ? await StudentIdCardPdfService.buildBatchA4Pdf(cards)
          : await StudentIdCardPdfService.buildSingleCardPdf(cards.single);
      final fileName = isBatchExport
          ? 'student_id_cards.pdf'
          : 'student_id_${cards.single.student.rollNumber}.pdf';
      if (options.sharePdf) {
        await StudentIdCardPdfService.sharePdf(bytes, fileName: fileName);
      } else {
        await StudentIdCardPdfService.printPdf(bytes, fileName: fileName);
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not export ID cards: $error'),
          backgroundColor: Theme.of(context).colorScheme.error,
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
    final users = context.watch<UserStore>().users;
    final students = _filtered(store);
    final guardDepartmentId =
        PermissionService.instance
            .departmentIdsForUser(PermissionService.instance.currentUserId)
            .firstOrNull ??
        '__ACCESS_DENIED__';
    final exportableStudents = students.where((student) {
      final cls = store.classById(student.classId);
      return PermissionService.instance.hasPermission(
        PermissionCodes.studentEdit,
        departmentId: student.departmentId ?? cls?.departmentId,
      );
    }).toList();

    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isMobile = AppResponsive.isMobileWidth(constraints.maxWidth);

          return Padding(
            padding: AppResponsive.pagePadding(constraints.maxWidth, bottom: 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ResponsivePageHeader(
                  title: Text(
                    'Students',
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  subtitle: Text(
                    '${students.length} ${students.length == 1 ? 'student' : 'students'}',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colorScheme.onPrimaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  actions: [
                    PermissionGuard(
                      permission: PermissionCodes.studentEdit,
                      departmentId: guardDepartmentId,
                      fallback: const SizedBox.shrink(),
                      child: IconButton(
                        tooltip: 'Batch Print ID Cards',
                        onPressed: exportableStudents.isEmpty
                            ? null
                            : () => _exportIdCards(
                                store,
                                exportableStudents,
                                users,
                              ),
                        icon: const Icon(Icons.print_outlined),
                      ),
                    ),
                    PermissionGuard(
                      permission: PermissionCodes.studentCreate,
                      departmentId: guardDepartmentId,
                      child: OnlineActionGuard.builder(
                        builder: (context, isOnline) => FilledButton.icon(
                          onPressed: isOnline
                              ? () => _showAddDialog(store)
                              : null,
                          icon: const Icon(Icons.add_rounded),
                          label: const Text('Add student'),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // Search and Class Filter (stacks below 600 dp)
                ResponsiveFormRow(
                  flexes: const [3, 2],
                  children: [
                    TextField(
                      controller: _searchController,
                      onChanged: (value) =>
                          setState(() => _searchQuery = value),
                      decoration: InputDecoration(
                        hintText: 'Search by name, roll number, or year...',
                        prefixIcon: Icon(
                          Icons.search_rounded,
                          color: colorScheme.onSurfaceVariant,
                        ),
                        suffixIcon: _searchQuery.isNotEmpty
                            ? IconButton(
                                icon: Icon(
                                  Icons.clear_rounded,
                                  color: colorScheme.onSurfaceVariant,
                                ),
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() => _searchQuery = '');
                                },
                              )
                            : null,
                        isDense: true,
                      ),
                    ),
                    AppDropdownButtonFormField<String?>(
                      initialValue: _filterClassId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Class',
                        prefixIcon: Icon(Icons.class_outlined),
                        isDense: true,
                      ),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('All Classes'),
                        ),
                        ...store.classes.map(
                          (c) => DropdownMenuItem<String?>(
                            value: c.id,
                            child: Text(
                              c.displayName,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                      onChanged: (val) => setState(() => _filterClassId = val),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                Expanded(
                  child: students.isEmpty
                      ? Center(
                          child: Text(
                            'No students found',
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        )
                      : ListView.builder(
                          itemCount: students.length,
                          padding: const EdgeInsets.only(bottom: 24),
                          itemBuilder: (context, index) {
                            final student = students[index];
                            final cls = store.classById(student.classId);
                            final dept = store.departmentById(
                              student.departmentId ?? cls?.departmentId,
                            );
                            final session = store.academicSessionById(
                              student.academicSessionId ??
                                  cls?.academicSessionId,
                            );
                            final linkedUser = student.userId == null
                                ? null
                                : users
                                      .where(
                                        (user) => user.id == student.userId,
                                      )
                                      .firstOrNull;
                            final hasContactNumbers = _hasContactNumbers(
                              student,
                            );
                            final classLabel =
                                cls?.displayName ??
                                store.classLabel(student.classId);

                            final actionButtons = <Widget>[
                              IconButton(
                                tooltip: hasContactNumbers
                                    ? 'Contact student / parent'
                                    : 'No contact numbers saved',
                                visualDensity: isMobile
                                    ? VisualDensity.compact
                                    : VisualDensity.standard,
                                icon: Icon(
                                  Icons.contact_phone_outlined,
                                  color: hasContactNumbers
                                      ? colorScheme.primary
                                      : colorScheme.onSurface.withValues(
                                          alpha: 0.38,
                                        ),
                                ),
                                onPressed: hasContactNumbers
                                    ? () => _showContactActions(
                                        student,
                                        classLabel,
                                      )
                                    : null,
                              ),
                              PermissionGuard(
                                permission: PermissionCodes.studentEdit,
                                departmentId:
                                    student.departmentId ?? cls?.departmentId,
                                fallback: const SizedBox.shrink(),
                                child: IconButton(
                                  tooltip: 'Export ID card',
                                  visualDensity: isMobile
                                      ? VisualDensity.compact
                                      : VisualDensity.standard,
                                  icon: Icon(
                                    Icons.badge_outlined,
                                    color: colorScheme.primary,
                                  ),
                                  onPressed: () =>
                                      _exportIdCards(store, [student], users),
                                ),
                              ),
                              PermissionGuard(
                                permission: PermissionCodes.studentEdit,
                                departmentId:
                                    student.departmentId ?? cls?.departmentId,
                                fallback: const SizedBox.shrink(),
                                child: OnlineActionGuard.builder(
                                  builder: (context, isOnline) => IconButton(
                                    tooltip: 'Edit student',
                                    visualDensity: isMobile
                                        ? VisualDensity.compact
                                        : VisualDensity.standard,
                                    icon: Icon(
                                      Icons.edit_outlined,
                                      color: colorScheme.primary,
                                    ),
                                    onPressed: isOnline
                                        ? () => _showEditDialog(
                                            store,
                                            student,
                                            loginUsername: linkedUser?.username,
                                          )
                                        : null,
                                  ),
                                ),
                              ),
                              PermissionGuard(
                                permission: PermissionCodes.studentEdit,
                                departmentId:
                                    student.departmentId ?? cls?.departmentId,
                                fallback: const SizedBox.shrink(),
                                child: OnlineActionGuard.builder(
                                  builder: (context, isOnline) => IconButton(
                                    tooltip: 'Promote / Change Year',
                                    visualDensity: isMobile
                                        ? VisualDensity.compact
                                        : VisualDensity.standard,
                                    icon: Icon(
                                      Icons.upgrade_rounded,
                                      color: colorScheme.primary,
                                    ),
                                    onPressed: isOnline
                                        ? () =>
                                              _showPromoteDialog(store, student)
                                        : null,
                                  ),
                                ),
                              ),
                              PermissionGuard(
                                permission: PermissionCodes.studentDelete,
                                departmentId:
                                    student.departmentId ?? cls?.departmentId,
                                fallback: const SizedBox.shrink(),
                                child: OnlineActionGuard.builder(
                                  builder: (context, isOnline) => IconButton(
                                    tooltip: 'Delete student',
                                    visualDensity: isMobile
                                        ? VisualDensity.compact
                                        : VisualDensity.standard,
                                    icon: Icon(
                                      Icons.delete_outline_rounded,
                                      color: colorScheme.error,
                                    ),
                                    onPressed: isOnline
                                        ? () => _confirmDelete(store, student)
                                        : null,
                                  ),
                                ),
                              ),
                            ];

                            return Card(
                              margin: const EdgeInsets.symmetric(vertical: 4),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                                side: BorderSide(
                                  color: colorScheme.outlineVariant,
                                ),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      crossAxisAlignment: isMobile
                                          ? CrossAxisAlignment.start
                                          : CrossAxisAlignment.center,
                                      children: [
                                        CircleAvatar(
                                          radius: 20,
                                          backgroundColor:
                                              colorScheme.primaryContainer,
                                          child: Text(
                                            student.initials,
                                            style: TextStyle(
                                              color: colorScheme
                                                  .onPrimaryContainer,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Wrap(
                                                spacing: 6,
                                                runSpacing: 4,
                                                crossAxisAlignment:
                                                    WrapCrossAlignment.center,
                                                children: [
                                                  Text(
                                                    student.name,
                                                    style: const TextStyle(
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      fontSize: 14,
                                                    ),
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                  if (dept != null)
                                                    Container(
                                                      padding:
                                                          const EdgeInsets.symmetric(
                                                            horizontal: 6,
                                                            vertical: 1,
                                                          ),
                                                      decoration: BoxDecoration(
                                                        color: colorScheme
                                                            .secondaryContainer,
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              4,
                                                            ),
                                                      ),
                                                      child: Text(
                                                        dept.code,
                                                        style: TextStyle(
                                                          fontSize: 10,
                                                          fontWeight:
                                                              FontWeight.bold,
                                                          color: colorScheme
                                                              .onSecondaryContainer,
                                                        ),
                                                      ),
                                                    ),
                                                ],
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                'Roll: ${student.rollNumber}',
                                                style: theme.textTheme.bodySmall
                                                    ?.copyWith(
                                                      color: colorScheme
                                                          .onSurfaceVariant,
                                                    ),
                                              ),
                                              const SizedBox(height: 2),
                                              Wrap(
                                                spacing: 6,
                                                children: [
                                                  Text(
                                                    cls?.displayName ??
                                                        store.classLabel(
                                                          student.classId,
                                                        ),
                                                    style: TextStyle(
                                                      fontSize: 11,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color:
                                                          colorScheme.primary,
                                                    ),
                                                  ),
                                                  if (session != null)
                                                    Text(
                                                      '• Session: ${session.name}',
                                                      style: TextStyle(
                                                        fontSize: 11,
                                                        color: colorScheme
                                                            .onSurfaceVariant,
                                                      ),
                                                    ),
                                                ],
                                              ),
                                              const SizedBox(height: 4),
                                              Align(
                                                alignment: Alignment.centerLeft,
                                                child: Chip(
                                                  visualDensity:
                                                      VisualDensity.compact,
                                                  avatar: Icon(
                                                    student.userId == null
                                                        ? Icons.link_off_rounded
                                                        : Icons.link_rounded,
                                                    size: 15,
                                                  ),
                                                  label: Text(
                                                    linkedUser != null
                                                        ? 'Linked to @${linkedUser.username}'
                                                        : student.userId == null
                                                        ? 'No login account'
                                                        : 'Linked to login account',
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        if (!isMobile) ...actionButtons,
                                      ],
                                    ),
                                    if (isMobile) ...[
                                      const SizedBox(height: 6),
                                      const Divider(height: 1),
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.end,
                                        children: actionButtons,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
