import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/services/profile_photo_service.dart';
import 'package:attendance_app/core/services/user_provisioning_service.dart';
import 'package:attendance_app/core/state/auth_store.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/state/rbac_store.dart';
import 'package:attendance_app/core/state/user_store.dart';
import 'package:attendance_app/core/utils/responsive.dart';
import 'package:attendance_app/core/widgets/online_action_guard.dart';
import 'package:attendance_app/core/widgets/profile_photo_picker.dart';
import 'package:attendance_app/core/widgets/themed_dropdown.dart';
import 'package:attendance_app/features/users/presentation/widgets/department_scope_section.dart';
import 'package:attendance_app/features/users/presentation/widgets/student_account_link_section.dart';
import 'package:attendance_app/features/users/presentation/widgets/student_enrollment_section.dart';
import 'package:attendance_app/features/users/presentation/widgets/teacher_subjects_section.dart';

/// Entry modes for [UnifiedUserDialog].
enum UnifiedUserEntryMode { createUser, addTeacher, addStudent }

/// 2-step unified role-aware user creation dialog.
class UnifiedUserDialog extends StatefulWidget {
  const UnifiedUserDialog({
    super.key,
    required this.mode,
    this.classes = const [],
    this.departments = const [],
    this.subjects = const [],
    this.store,
    this.provisioningService,
  });

  final UnifiedUserEntryMode mode;
  final List<SchoolClass> classes;
  final List<Department> departments;
  final List<Subject> subjects;
  final InstituteStore? store;
  final UserProvisioningService? provisioningService;

  @override
  State<UnifiedUserDialog> createState() => _UnifiedUserDialogState();
}

class _UnifiedUserDialogState extends State<UnifiedUserDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _displayNameController;
  late final TextEditingController _emailController;
  late final TextEditingController _usernameController;
  late final TextEditingController _passwordController;
  late final TextEditingController _teacherSearchController;

  List<String> _selectedRoleIds = [];
  List<String> _selectedRoleCodes = [];
  bool _createLoginAccount = false;
  bool _createTeacherProfile = false;
  bool _createStudentRecord = false;
  String? _primaryClassId;
  List<String> _departmentIds = [];
  List<String> _subjectIds = [];
  String? _rollNumber;
  String _fatherName = '';
  String? _studentPhone;
  String? _studentWhatsapp;
  String? _parentPhone;
  String? _parentWhatsapp;
  String? _linkExistingStudentId;
  String? _linkExistingTeacherId;
  String _lastAutoFilledUsername = '';
  bool _isStudentMode = false;
  bool _allowAdditionalRoles = false;
  bool _isSaving = false;
  bool _obscurePassword = true;
  bool _usernameEditedManually = false;
  int _step = 1;
  Uint8List? _pendingPhotoBytes;

  bool get _isAdmin {
    final authStore = context.read<AuthStore?>();
    final rbacStore = context.read<RBACStore>();
    if (authStore == null) {
      return rbacStore.currentUserRoles.any(
        (r) =>
            !r.isDeleted &&
            (r.code == UserRole.admin.code ||
                r.code == UserRole.superAdmin.code),
      );
    }
    return isCurrentUserAdmin(authStore, rbacStore);
  }

  bool get _canManageRoles {
    final rbac = context.read<RBACStore>();
    return rbac.hasPermission(PermissionCodes.userManageRoles);
  }

  bool get _canCreateUser {
    final rbac = context.read<RBACStore>();
    return rbac.hasPermission(PermissionCodes.userCreate);
  }

  @override
  void initState() {
    super.initState();
    _displayNameController = TextEditingController();
    _emailController = TextEditingController();
    _usernameController = TextEditingController();
    _passwordController = TextEditingController(text: 'Welcome@123');
    _teacherSearchController = TextEditingController();
    _initializeModePresets();
  }

  bool get _canAutoFillUsername {
    final username = _usernameController.text;
    return !_usernameEditedManually &&
        (username.trim().isEmpty || username == _lastAutoFilledUsername);
  }

  void _autoFillUsername(String value) {
    if (value.trim().isEmpty || !_canAutoFillUsername) return;
    _usernameController.text = value;
    _lastAutoFilledUsername = value;
  }

  void _initializeModePresets() {
    switch (widget.mode) {
      case UnifiedUserEntryMode.addTeacher:
        _isStudentMode = false;
        _createLoginAccount = _canCreateUser;
        _createTeacherProfile = true;
        _selectRoleByCode(UserRole.teacher.code, locked: true);
        break;
      case UnifiedUserEntryMode.addStudent:
        _isStudentMode = true;
        _createLoginAccount = false;
        _createTeacherProfile = false;
        _createStudentRecord = true;
        _selectRoleByCode(UserRole.student.code, locked: true);
        break;
      case UnifiedUserEntryMode.createUser:
        _isStudentMode = false;
        _createLoginAccount = _canCreateUser;
        _createTeacherProfile = true;
        _selectRoleByCode(UserRole.teacher.code, locked: false);
        break;
    }
  }

  void _selectRoleByCode(String code, {required bool locked}) {
    final role = _allRoles.firstWhere(
      (r) => r.code == code,
      orElse: () => _allRoles.first,
    );
    _selectedRoleIds = locked ? [role.id] : [role.id];
    _selectedRoleCodes = [role.code];
  }

  bool get _isSuperAdmin {
    final rbac = context.read<RBACStore>();
    return rbac.currentUserRoles.any((r) => r.code == UserRole.superAdmin.code);
  }

  List<Role> get _allRoles {
    final rbac = context.read<RBACStore>();
    final roles = rbac.roles;
    if (roles.isNotEmpty) {
      if (_isSuperAdmin) return roles;
      return roles.where((r) => r.code != UserRole.superAdmin.code).toList();
    }
    return [
      Role(
        id: 'admin',
        name: 'Administrator',
        code: 'admin',
        isInstituteWide: true,
      ),
      Role(id: 'hod', name: 'Head of Department', code: 'hod'),
      Role(id: 'teacher', name: 'Teacher / Faculty', code: 'teacher'),
      Role(id: 'student', name: 'Student', code: 'student'),
    ];
  }

  bool get _roleLocked {
    switch (widget.mode) {
      case UnifiedUserEntryMode.addTeacher:
        return !_allowAdditionalRoles;
      case UnifiedUserEntryMode.addStudent:
        return true;
      case UnifiedUserEntryMode.createUser:
        return false;
    }
  }

  bool get _showStep2 {
    final selectedRoles = _allRoles.where(
      (role) => _selectedRoleIds.contains(role.id),
    );
    return _createTeacherProfile ||
        _createStudentRecord ||
        (_selectedRoleCodes.contains('student') && _createLoginAccount) ||
        (selectedRoles.any(
              (role) =>
                  !role.isInstituteWide && !Role.isCodeInstituteWide(role.code),
            ) &&
            widget.departments.isNotEmpty) ||
        _departmentIds.isNotEmpty ||
        _subjectIds.isNotEmpty;
  }

  bool get _showLoginNote {
    return !_canCreateUser &&
        (widget.mode == UnifiedUserEntryMode.addTeacher ||
            widget.mode == UnifiedUserEntryMode.addStudent);
  }

  List<String> get _teachingProfileRoleCodes {
    return <String>['teacher', 'hod', 'admin'];
  }

  bool get _canOfferTeachingProfile => _allRoles.any(
    (role) =>
        _selectedRoleIds.contains(role.id) &&
        (_teachingProfileRoleCodes.contains(role.code) || role.isCustom),
  );

  @override
  void dispose() {
    _displayNameController.dispose();
    _emailController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _teacherSearchController.dispose();
    super.dispose();
  }

  void _nextStep() {
    if (!_formKey.currentState!.validate()) return;
    if (!_showStep2) {
      _submit();
      return;
    }
    setState(() => _step = 2);
  }

  void _prevStep() {
    setState(() => _step = 1);
  }

  Future<void> _submit() async {
    if (!OnlineActionGuard.ensureOnline(context)) return;
    if (!_formKey.currentState!.validate()) return;
    final isLoginStudent =
        _createLoginAccount && _selectedRoleCodes.contains('student');
    if (isLoginStudent && _displayNameController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Full name is required.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    if (_createLoginAccount && _usernameController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Username is required.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    if (_createLoginAccount &&
        _selectedRoleCodes.contains('student') &&
        !_createStudentRecord &&
        (_linkExistingStudentId == null || _linkExistingStudentId!.isEmpty)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Select an existing unlinked student to continue.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    setState(() => _isSaving = true);

    try {
      final service = widget.provisioningService ?? UserProvisioningService();
      final userStore = context.read<UserStore>();
      final instituteStore = context.read<InstituteStore>();
      final request = UnifiedUserRequest(
        createLoginAccount: _createLoginAccount,
        displayName: _displayNameController.text.trim(),
        email: _emailController.text.trim().isNotEmpty
            ? _emailController.text.trim()
            : null,
        username: _usernameController.text.trim().isNotEmpty
            ? _usernameController.text.trim()
            : null,
        password: _passwordController.text.trim().isNotEmpty
            ? _passwordController.text.trim()
            : null,
        isDefaultPassword: true,
        roleIds: _selectedRoleIds,
        roleCodes: _selectedRoleCodes,
        departmentIds: _departmentIds,
        createTeacherProfile: _createTeacherProfile,
        linkedTeacherId: _linkExistingTeacherId,
        primaryClassId: _primaryClassId,
        subjectIds: _subjectIds,
        createStudentRecord: _createStudentRecord,
        rollNumber: _rollNumber,
        fatherName: _fatherName,
        studentPhone: _studentPhone,
        studentWhatsapp: _studentWhatsapp,
        parentPhone: _parentPhone,
        parentWhatsapp: _parentWhatsapp,
        linkExistingStudentId: _linkExistingStudentId,
      );

      final result = await service.provision(request);

      // Upload optional photo AFTER provision-user returns the canonical id.
      // Failures are non-fatal and must never roll back account creation.
      String? photoWarning;
      if (_pendingPhotoBytes != null && _isAdmin) {
        final photoResult = request.createLoginAccount || result.user != null
            ? await ProfilePhotoService.instance.uploadUserPhoto(
                userId: result.userId,
                rawBytes: _pendingPhotoBytes!,
              )
            : (result.studentId != null && result.studentId!.isNotEmpty)
            ? await ProfilePhotoService.instance.uploadStudentPhoto(
                studentId: result.studentId!,
                rawBytes: _pendingPhotoBytes!,
              )
            : const PhotoUploadResult(
                success: false,
                warning:
                    'Account created, but no photo target ID was returned.',
              );
        if (!photoResult.success) {
          photoWarning =
              photoResult.warning ??
              'Account created, but photo upload failed. You can retry later.';
        }
      }

      if (!mounted) return;
      await userStore.loadUsers();
      await instituteStore.init();

      if (!mounted) return;
      if (photoWarning != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(photoWarning),
            backgroundColor: Colors.orange.shade800,
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 5),
          ),
        );
      }
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Error creating account: $e'),
          backgroundColor: Colors.red.shade700,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final step1Title = switch (widget.mode) {
      UnifiedUserEntryMode.createUser => 'Create User Account',
      UnifiedUserEntryMode.addTeacher => 'Add Teacher',
      UnifiedUserEntryMode.addStudent => 'Add Student',
    };

    return AlertDialog(
      insetPadding: AppResponsive.dialogInsetPadding,
      title: Text(step1Title),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SizedBox(
          width: double.maxFinite,
          child: Form(
            key: _formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_step == 1) ..._buildStep1(theme, colorScheme),
                  if (_step == 2) ..._buildStep2(theme, colorScheme),
                ],
              ),
            ),
          ),
        ),
      ),
      actions: [
        if (_step == 2)
          TextButton(
            onPressed: _isSaving ? null : _prevStep,
            child: const Text('Back'),
          ),
        TextButton(
          onPressed: _isSaving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _isSaving ? null : (_step == 1 ? _nextStep : _submit),
          child: _isSaving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(
                  _step == 2
                      ? 'Create'
                      : (_showStep2 ? 'Next' : 'Create Account'),
                ),
        ),
      ],
    );
  }

  List<Widget> _buildStep1(ThemeData theme, ColorScheme colorScheme) {
    return [
      TextFormField(
        controller: _displayNameController,
        decoration: const InputDecoration(
          labelText: 'Full Name *',
          hintText: 'e.g. Ahmad Khan',
          prefixIcon: Icon(Icons.person_outline_rounded),
        ),
        validator: (v) =>
            (v == null || v.trim().isEmpty) &&
                !(_createLoginAccount && _selectedRoleCodes.contains('student'))
            ? 'Full name is required'
            : null,
      ),
      const SizedBox(height: 12),

      TextFormField(
        controller: _emailController,
        keyboardType: TextInputType.emailAddress,
        decoration: const InputDecoration(
          labelText: 'Email (Optional)',
          hintText: 'Used for cloud login / password recovery. Leave blank to auto-generate.',
          prefixIcon: Icon(Icons.email_outlined),
        ),
      ),
      const SizedBox(height: 12),

      Text(
        'Account Roles',
        style: theme.textTheme.labelMedium?.copyWith(
          fontWeight: FontWeight.bold,
        ),
      ),
      const SizedBox(height: 6),
      if (widget.mode == UnifiedUserEntryMode.addTeacher && _canManageRoles)
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Add additional roles'),
          value: _allowAdditionalRoles,
          onChanged: (value) => setState(() => _allowAdditionalRoles = value),
        ),
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: _allRoles
            .where(
              (role) =>
                  _roleLocked ||
                  _canManageRoles ||
                  !_isRestrictedRole(role.code),
            )
            .map((role) {
              final selected = _selectedRoleIds.contains(role.id);
              return FilterChip(
                label: Text(
                  role.isCustom ? '${role.name} (Custom)' : role.name,
                ),
                selected: selected,
                onSelected: _roleLocked
                    ? null
                    : (value) => _toggleRole(role, value),
              );
            })
            .toList(),
      ),
      if (_isAdmin) ...[
        const SizedBox(height: 12),
        ProfilePhotoPicker(
          displayName: _displayNameController.text.trim().isNotEmpty
              ? _displayNameController.text.trim()
              : 'User',
          pendingBytes: _pendingPhotoBytes,
          isBusy: _isSaving,
          label: widget.mode == UnifiedUserEntryMode.addStudent
              ? 'Student photo'
              : 'Profile photo',
          onPick: () async {
            final bytes = await pickProfilePhotoWithFeedback(context);
            if (bytes == null || !mounted) return;
            setState(() => _pendingPhotoBytes = bytes);
          },
          onRemove: () => setState(() => _pendingPhotoBytes = null),
        ),
      ],
      const SizedBox(height: 12),

      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Checkbox(
          value: _createLoginAccount,
          onChanged: _canCreateUser
              ? (val) => setState(() => _createLoginAccount = val ?? false)
              : null,
        ),
        title: const Text('Create login account'),
        subtitle: const Text(
          'Creates credentials so the user can sign in.',
          style: TextStyle(fontSize: 12),
        ),
        onTap: _canCreateUser
            ? () => setState(() => _createLoginAccount = !_createLoginAccount)
            : null,
      ),
      if (_showLoginNote) ...[
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Colors.amber.shade50,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: Colors.amber.shade200),
          ),
          child: Row(
            children: [
              Icon(Icons.info_outline, size: 18, color: Colors.amber.shade800),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'You can create a profile but need `user.create` to generate login credentials.',
                  style: TextStyle(fontSize: 12, color: Colors.amber.shade800),
                ),
              ),
            ],
          ),
        ),
      ],
      if (_createLoginAccount) ...[
        const SizedBox(height: 12),
        TextFormField(
          controller: _usernameController,
          onChanged: (_) => _usernameEditedManually = true,
          decoration: const InputDecoration(
            labelText: 'Username *',
            hintText: 'e.g. ahmad_khan',
            prefixIcon: Icon(Icons.alternate_email_rounded),
          ),
          validator: (v) =>
              _createLoginAccount &&
                  (v == null || v.trim().isEmpty) &&
                  !_selectedRoleCodes.contains('student')
              ? 'Username is required'
              : null,
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _passwordController,
          obscureText: _obscurePassword,
          decoration: InputDecoration(
            labelText: 'Initial Password *',
            prefixIcon: const Icon(Icons.lock_outline_rounded),
            suffixIcon: IconButton(
              icon: Icon(
                _obscurePassword
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
              ),
              onPressed: () =>
                  setState(() => _obscurePassword = !_obscurePassword),
            ),
          ),
          validator: (v) => _createLoginAccount && (v == null || v.length < 6)
              ? 'Password must be at least 6 characters'
              : null,
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.blue.shade50,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: Colors.blue.shade200),
          ),
          child: Row(
            children: [
              Icon(
                Icons.info_outline_rounded,
                size: 18,
                color: Colors.blue.shade800,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'This account will be flagged with a default password. The user must change it on first login.',
                  style: TextStyle(fontSize: 12, color: Colors.blue.shade900),
                ),
              ),
            ],
          ),
        ),
      ],
      if (!_isStudentMode &&
          _canOfferTeachingProfile &&
          _selectedRoleCodes.every((code) => code != 'teacher')) ...[
        const SizedBox(height: 12),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Checkbox(
            value: _createTeacherProfile,
            onChanged: (val) =>
                setState(() => _createTeacherProfile = val ?? false),
          ),
          title: const Text('Also create teaching profile & assign subjects'),
          subtitle: const Text(
            'Optional for non-teacher roles.',
            style: TextStyle(fontSize: 12),
          ),
          onTap: () =>
              setState(() => _createTeacherProfile = !_createTeacherProfile),
        ),
      ],
    ];
  }

  List<Widget> _buildStep2(ThemeData theme, ColorScheme colorScheme) {
    final sections = <Widget>[];
    final classes = <String, SchoolClass>{
      for (final schoolClass in widget.classes)
        if (schoolClass.id.isNotEmpty) schoolClass.id: schoolClass,
    }.values.toList();
    final safePrimaryClassId =
        classes.any((schoolClass) => schoolClass.id == _primaryClassId)
        ? _primaryClassId
        : null;

    final hasDepartmentScopedRole = _allRoles
        .where((role) => _selectedRoleIds.contains(role.id))
        .any(
          (role) =>
              !role.isInstituteWide && !Role.isCodeInstituteWide(role.code),
        );
    final hasStudentRole = _selectedRoleCodes.contains('student');
    if (hasStudentRole && _canCreateUser) {
      sections.add(
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Checkbox(
            value: _createLoginAccount,
            onChanged: (value) =>
                setState(() => _createLoginAccount = value ?? false),
          ),
          title: const Text('Create login account'),
          subtitle: const Text(
            'Create or link a login account for this student.',
            style: TextStyle(fontSize: 12),
          ),
          onTap: () =>
              setState(() => _createLoginAccount = !_createLoginAccount),
        ),
      );
      sections.add(const SizedBox(height: 8));
    }

    if (hasDepartmentScopedRole && widget.departments.isNotEmpty) {
      sections.add(
        DepartmentScopeSection(
          departments: widget.departments,
          initialSelectedIds: _departmentIds.toSet(),
          primaryClassId: _primaryClassId,
          store: widget.store,
          onChanged: (ids) => setState(() => _departmentIds = ids.toList()),
        ),
      );
      sections.add(const SizedBox(height: 16));
    }

    if (_createTeacherProfile && classes.isNotEmpty) {
      sections.add(
        Text(
          'Primary Class',
          style: theme.textTheme.labelMedium?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
      );
      sections.add(const SizedBox(height: 6));
      sections.add(
        AppDropdownButtonFormField<String?>(
          key: ValueKey('primary-class-${safePrimaryClassId ?? 'none'}'),
          initialValue: safePrimaryClassId,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Primary Class',
            prefixIcon: Icon(Icons.class_outlined),
          ),
          items: [
            const DropdownMenuItem<String?>(
              value: null,
              child: Text('None (All Classes)'),
            ),
            ...classes.map(
              (c) => DropdownMenuItem<String?>(
                value: c.id,
                child: Text(c.displayName, overflow: TextOverflow.ellipsis),
              ),
            ),
          ],
          onChanged: (val) {
            setState(() {
              _primaryClassId = val;
              if (val != null) {
                final cls = classes.firstWhere((c) => c.id == val);
                final departmentId = cls.departmentId;
                if (departmentId != null &&
                    !_departmentIds.contains(departmentId)) {
                  _departmentIds.add(departmentId);
                }
              }
            });
          },
        ),
      );
      sections.add(const SizedBox(height: 16));

      sections.add(
        TeacherSubjectsSection(
          subjects: widget.store?.subjectsSortedByAssignment ?? widget.subjects,
          initialSelectedIds: _subjectIds.toSet(),
          selectedClassId: _primaryClassId,
          store: widget.store,
          onChanged: (ids) => setState(() => _subjectIds = ids.toList()),
        ),
      );
      sections.add(const SizedBox(height: 16));
    }

    if (_createTeacherProfile && _createLoginAccount) {
      sections.add(_buildTeacherLinkSection());
      sections.add(const SizedBox(height: 16));
    }

    if (hasStudentRole && _createLoginAccount) {
      final instituteStore = widget.store ?? context.read<InstituteStore>();
      sections.add(
        StudentAccountLinkSection(
          classes: classes,
          unlinkedStudents: instituteStore.students,
          displayNameController: _displayNameController,
          usernameController: _usernameController,
          initialCreateStudentRecord: _createStudentRecord,
          initialExistingStudentId: _linkExistingStudentId,
          initialRollNumber: _rollNumber,
          initialClassId: _primaryClassId,
          store: instituteStore,
          onUsernameAutoFill: _autoFillUsername,
          onChanged: (selection) {
            if (selection.existingStudentRollNumber != null) {
              _autoFillUsername(selection.existingStudentRollNumber!);
            }
            if (selection.enrollment != null) {
              _autoFillUsername(selection.enrollment!.rollNumber);
            }
            setState(() {
              _createStudentRecord = selection.createStudentRecord;
              _linkExistingStudentId = selection.existingStudentId;
              if (selection.existingStudentRollNumber != null) {
                _rollNumber = selection.existingStudentRollNumber;
              }
              if (selection.enrollment != null) {
                _rollNumber = selection.enrollment!.rollNumber;
                _fatherName = selection.enrollment!.fatherName;
                _primaryClassId = selection.enrollment!.classId;
                final classId = selection.enrollment!.classId;
                if (classId != null) {
                  final selectedClass = classes
                      .where((schoolClass) => schoolClass.id == classId)
                      .firstOrNull;
                  final departmentId = selectedClass?.departmentId;
                  if (departmentId != null &&
                      !_departmentIds.contains(departmentId)) {
                    _departmentIds.add(departmentId);
                  }
                }
              }
            });
          },
        ),
      );
      sections.add(const SizedBox(height: 16));
    } else if (_createStudentRecord && classes.isNotEmpty) {
      sections.add(
        StudentEnrollmentSection(
          classes: classes,
          initialRollNumber: _rollNumber,
          initialClassId: _primaryClassId,
          createLogin: _createLoginAccount,
          canCreateLogin: false,
          store: widget.store,
          onChanged: (result) {
            setState(() {
              _rollNumber = result.rollNumber;
              _fatherName = result.fatherName;
              _studentPhone = result.studentPhone;
              _studentWhatsapp = result.studentWhatsapp;
              _parentPhone = result.parentPhone;
              _parentWhatsapp = result.parentWhatsapp;
              _primaryClassId = result.classId;
              _createLoginAccount = result.createLogin;
              if (result.classId != null) {
                final enrolledClass = classes.firstWhere(
                  (schoolClass) => schoolClass.id == result.classId,
                );
                final departmentId = enrolledClass.departmentId;
                if (departmentId != null &&
                    !_departmentIds.contains(departmentId)) {
                  _departmentIds.add(departmentId);
                }
              }
              if (result.username != null) {
                _autoFillUsername(result.username!);
              }
            });
          },
        ),
      );
      sections.add(const SizedBox(height: 16));
    }

    if (sections.isEmpty) {
      sections.add(
        Text(
          'No additional setup required for this role.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }

    return sections;
  }

  Widget _buildTeacherLinkSection() {
    final instituteStore = widget.store ?? context.read<InstituteStore>();
    final teachers = instituteStore.teachers
        .where(
          (teacher) =>
              teacher.isActive && !teacher.isDeleted && teacher.userId == null,
        )
        .fold(<String, Teacher>{}, (items, teacher) {
          items.putIfAbsent(teacher.id, () => teacher);
          return items;
        })
        .values
        .toList();
    final query = _teacherSearchController.text.trim().toLowerCase();
    final filteredTeachers = teachers.where((teacher) {
      return query.isEmpty ||
          teacher.name.toLowerCase().contains(query) ||
          teacher.username.toLowerCase().contains(query) ||
          teacher.email.toLowerCase().contains(query) ||
          (teacher.employeeCode ?? '').toLowerCase().contains(query);
    }).toList();
    final selectedTeacher = teachers
        .where((teacher) => teacher.id == _linkExistingTeacherId)
        .firstOrNull;

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Link existing teacher (optional)',
              style: Theme.of(context).textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _teacherSearchController,
              decoration: InputDecoration(
                labelText: 'Find unlinked teacher',
                hintText: 'Search name, username, email, or employee code',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _teacherSearchController.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        onPressed: () {
                          _teacherSearchController.clear();
                          setState(() {});
                        },
                        icon: const Icon(Icons.close_rounded),
                      ),
                isDense: true,
              ),
              onChanged: (_) => setState(() {}),
            ),
            if (filteredTeachers.isNotEmpty)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 180),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: filteredTeachers.length,
                  itemBuilder: (context, index) {
                    final teacher = filteredTeachers[index];
                    final isSelected = teacher.id == _linkExistingTeacherId;
                    final detail = teacher.username.isNotEmpty
                        ? '@${teacher.username}'
                        : (teacher.employeeCode ?? teacher.email);
                    return ListTile(
                      key: ValueKey('unlinked-teacher-${teacher.id}'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        teacher.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: detail.isEmpty ? null : Text(detail),
                      trailing: isSelected
                          ? Icon(
                              Icons.check_circle,
                              color: Theme.of(context).colorScheme.primary,
                            )
                          : const Icon(Icons.add_circle_outline_rounded),
                      selected: isSelected,
                      onTap: () {
                        setState(() {
                          _linkExistingTeacherId = isSelected
                              ? null
                              : teacher.id;
                          if (!isSelected &&
                              _displayNameController.text.trim().isEmpty) {
                            _displayNameController.text = teacher.name;
                          }
                        });
                      },
                    );
                  },
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  teachers.isEmpty
                      ? 'No active unlinked teachers are available.'
                      : 'No unlinked teachers match this search.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            if (selectedTeacher != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('Selected: ${selectedTeacher.name}'),
              ),
          ],
        ),
      ),
    );
  }

  void _toggleRole(Role role, bool selected) {
    setState(() {
      if (selected) {
        _selectedRoleIds.add(role.id);
        _selectedRoleCodes.add(role.code);
      } else {
        if (_selectedRoleIds.length == 1 ||
            (widget.mode == UnifiedUserEntryMode.addTeacher &&
                role.code == UserRole.teacher.code) ||
            (widget.mode == UnifiedUserEntryMode.addStudent &&
                role.code == UserRole.student.code)) {
          return;
        }
        _selectedRoleIds.remove(role.id);
        _selectedRoleCodes.remove(role.code);
      }
      if (role.code == 'teacher') {
        _createTeacherProfile = selected;
      } else if (role.code == 'student') {
        _createStudentRecord = selected;
        if (selected) _createLoginAccount = false;
      }
    });
  }

  bool _isRestrictedRole(String code) {
    if (!_canManageRoles) {
      return code != 'teacher' && code != 'student';
    }
    return false;
  }
}
