import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/models/permission.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/models/user.dart';
import 'package:attendance_app/core/models/user_permission_override.dart';
import 'package:attendance_app/core/repositories/role_repository.dart';
import 'package:attendance_app/core/repositories/student_repository.dart';
import 'package:attendance_app/core/repositories/user_role_repository.dart';
import 'package:attendance_app/core/repositories/user_repository.dart';
import 'package:attendance_app/core/repositories/user_permission_override_repository.dart';
import 'package:attendance_app/core/repositories/permission_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/services/profile_photo_service.dart';
import 'package:attendance_app/core/services/sync_service.dart';
import 'package:attendance_app/core/state/auth_store.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/state/rbac_store.dart';
import 'package:attendance_app/core/state/user_store.dart';
import 'package:attendance_app/core/utils/responsive.dart';
import 'package:attendance_app/core/widgets/online_action_guard.dart';
import 'package:attendance_app/core/widgets/permission_guard.dart';
import 'package:attendance_app/core/widgets/profile_photo_picker.dart';
import 'package:attendance_app/core/widgets/contact_action_sheet.dart';
import 'package:attendance_app/core/widgets/phone_whatsapp_fields.dart';
import 'package:attendance_app/core/widgets/themed_dropdown.dart';
import 'package:attendance_app/features/users/presentation/widgets/unified_user_dialog.dart';

/// Screen for managing system users, staff allocations, and account security.
/// Accessible by users with role management or user permissions.
class UserManagementContent extends StatefulWidget {
  const UserManagementContent({super.key});

  @override
  State<UserManagementContent> createState() => _UserManagementContentState();
}

class _UserManagementContentState extends State<UserManagementContent> {
  String _searchQuery = '';
  UserRole? _selectedRoleFilter;
  bool?
  _selectedSuspensionFilter; // null = all, false = active, true = suspended
  Set<String> _superAdminUserIds = const <String>{};
  bool _customAccessOnly = false;
  Map<String, List<UserPermissionOverride>> _customOverrides =
      const <String, List<UserPermissionOverride>>{};

  late final TextEditingController _searchController;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<UserStore>().loadUsers();
      _refreshSuperAdminUserIds();
      _refreshOverrides();
    });
  }

  Future<void> _refreshSuperAdminUserIds() async {
    try {
      final roleRepo = RoleRepository();
      final superAdminRole = await roleRepo.getByCode(UserRole.superAdmin.code);
      if (superAdminRole == null) return;
      final assignments = await UserRoleRepository().getUsersForRole(
        superAdminRole.id,
      );
      if (!mounted) return;
      setState(() {
        _superAdminUserIds = assignments
            .where((a) => !a.isDeleted)
            .map((a) => a.userId)
            .toSet();
      });
    } catch (_) {
      // Fall back to legacy user.role check when DB is unavailable (e.g. widget tests).
    }
  }

  Future<void> _refreshOverrides() async {
    try {
      final overrides = await UserPermissionOverrideRepository()
          .getAllActiveOverridesByUser();
      if (!mounted) return;
      setState(() => _customOverrides = overrides);
    } catch (_) {}
  }

  bool _isCallerSuperAdmin(RBACStore rbacStore) {
    return PermissionService.instance.isSuperAdmin() ||
        rbacStore.currentUserRoles.any(
          (r) => r.code == UserRole.superAdmin.code,
        );
  }

  bool _isSuperAdminRow(User user) {
    return user.role == UserRole.superAdmin ||
        _superAdminUserIds.contains(user.id);
  }

  Future<bool> _isTargetSuperAdmin(User user, RBACStore rbacStore) async {
    if (user.role == UserRole.superAdmin) return true;
    try {
      final userRoleRepo = UserRoleRepository();
      final assignedRoles = await userRoleRepo.getRolesForUser(user.id);
      if (assignedRoles.any((r) => r.code == UserRole.superAdmin.code)) {
        return true;
      }
      final allRoles = await RoleRepository().getAll();
      final superAdminRoleIds = allRoles
          .where((r) => !r.isDeleted && r.code == UserRole.superAdmin.code)
          .map((r) => r.id)
          .toSet();
      final assignments = await userRoleRepo.getAssignmentsForUser(user.id);
      return assignments.any(
        (a) => !a.isDeleted && superAdminRoleIds.contains(a.roleId),
      );
    } catch (_) {
      final superAdminRoleIds = rbacStore.roles
          .where((r) => !r.isDeleted && r.code == UserRole.superAdmin.code)
          .map((r) => r.id)
          .toSet();
      return _superAdminUserIds.contains(user.id) ||
          superAdminRoleIds.any(
            (id) =>
                PermissionService.instance.roleIdsForUser(user.id).contains(id),
          );
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  bool _isUserAuthorized(RBACStore rbacStore) {
    if (rbacStore.hasPermission(PermissionCodes.userManageRoles)) {
      return true;
    }
    return rbacStore.hasPermission(PermissionCodes.userView) ||
        rbacStore.hasPermission(PermissionCodes.userCreate);
  }

  bool _canManageRoles(RBACStore rbacStore) {
    return rbacStore.hasPermission(PermissionCodes.userManageRoles);
  }

  List<User> _filteredUsers(List<User> users) {
    return users.where((user) {
      if (_customAccessOnly && !_customOverrides.containsKey(user.id)) {
        return false;
      }
      if (_selectedRoleFilter != null && user.role != _selectedRoleFilter) {
        return false;
      }
      if (_selectedSuspensionFilter != null &&
          user.isSuspended != _selectedSuspensionFilter) {
        return false;
      }
      if (_searchQuery.trim().isEmpty) return true;
      final q = _searchQuery.toLowerCase().trim();
      return user.displayName.toLowerCase().contains(q) ||
          user.username.toLowerCase().contains(q) ||
          (user.rollNo ?? '').toLowerCase().contains(q) ||
          user.email.toLowerCase().contains(q);
    }).toList();
  }

  Future<List<Role>> _loadAvailableRoles(RBACStore rbacStore) async {
    List<Role> roles = [];
    try {
      roles = await RoleRepository().getAll();
    } catch (_) {}
    if (roles.isEmpty) {
      roles = rbacStore.roles;
    }
    final isSuperAdmin = rbacStore.currentUserRoles.any(
      (r) => r.code == UserRole.superAdmin.code,
    );
    final activeRoles =
        roles
            .where(
              (r) =>
                  !r.isDeleted &&
                  !r.isCustom &&
                  const {
                    'admin',
                    'hod',
                    'teacher',
                    'student',
                    'super_admin',
                  }.contains(r.code) &&
                  (isSuperAdmin || r.code != UserRole.superAdmin.code),
            )
            .toList()
          ..sort((a, b) => a.name.compareTo(b.name));
    return activeRoles;
  }

  Future<void> _showCreateUserDialog(
    BuildContext context, {
    required bool canManageRoles,
  }) async {
    final instituteStore = context.read<InstituteStore>();
    final created = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => UnifiedUserDialog(
        mode: UnifiedUserEntryMode.createUser,
        classes: instituteStore.classes,
        departments: instituteStore.activeDepartments,
        subjects: instituteStore.subjectsSortedByAssignment,
        store: instituteStore,
      ),
    );
    if (created == true && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('User account created successfully!'),
          backgroundColor: Colors.green,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _showAssignRoleDialog(BuildContext context, User user) async {
    final userRoleRepo = UserRoleRepository();
    final rbacStore = context.read<RBACStore>();
    final instituteStore = context.read<InstituteStore>();
    final userStore = context.read<UserStore>();
    final authStore = context.read<AuthStore>();

    final isCallerSuperAdmin = _isCallerSuperAdmin(rbacStore);
    if (!isCallerSuperAdmin && await _isTargetSuperAdmin(user, rbacStore)) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text(
              'Only a Super Admin can edit or assign roles on a Super Admin account.',
            ),
            backgroundColor: Colors.red.shade700,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }

    // Load available roles from repository (with RBACStore.roles fallback)
    final availableRoles = await _loadAvailableRoles(rbacStore);
    final availableRoleIds = availableRoles.map((r) => r.id).toSet();

    // Load available departments
    final availableDepartments = instituteStore.activeDepartments.isNotEmpty
        ? instituteStore.activeDepartments
        : instituteStore.departments;

    // Load user's current role assignments (excluding deleted/unavailable roles)
    final currentAssignments = await userRoleRepo.getAssignmentsForUser(
      user.id,
    );
    final selectedRoleIds = currentAssignments
        .where((a) => !a.isDeleted && availableRoleIds.contains(a.roleId))
        .map((a) => a.roleId)
        .toSet();

    // Fallback: if user_roles had no assignment yet, match legacy user.role
    if (selectedRoleIds.isEmpty) {
      for (final r in availableRoles) {
        if (r.code == user.role.value) {
          selectedRoleIds.add(r.id);
          break;
        }
      }
    }

    // Load user's current departments from user_departments
    final currentDeptIds = await userRoleRepo.getDepartmentsForUser(user.id);
    final selectedDeptIds = Set<String>.from(currentDeptIds);
    final studentRepo = StudentRepository();
    final instituteStudents = await studentRepo.getAll();
    final linkedStudent = instituteStudents
        .where((student) => student.userId == user.id)
        .firstOrNull;
    String? selectedStudentId = linkedStudent?.id;

    if (!context.mounted) return;

    final isAdmin = isCurrentUserAdmin(authStore, rbacStore);
    bool isSaving = false;
    Uint8List? pendingPhotoBytes;
    bool removePhoto = false;
    final canEditContacts = PermissionService.instance.hasPermission(
      PermissionCodes.userEdit,
    );
    String? editedPhone = user.phone;
    String? editedWhatsapp = user.whatsapp;

    final updated = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            final theme = Theme.of(ctx);
            final colorScheme = theme.colorScheme;
            final selectedRoleCodes = availableRoles
                .where((role) => selectedRoleIds.contains(role.id))
                .map((role) => role.code)
                .toSet();
            final unlinkedStudents = instituteStudents
                .where(
                  (student) =>
                      student.isActive &&
                      !student.isDeleted &&
                      (student.userId == null || student.userId == user.id),
                )
                .fold(<String, Student>{}, (items, student) {
                  items.putIfAbsent(student.id, () => student);
                  return items;
                })
                .values
                .toList();
            final safeSelectedStudentId =
                unlinkedStudents.any(
                  (student) => student.id == selectedStudentId,
                )
                ? selectedStudentId
                : null;

            return AlertDialog(
              title: Row(
                children: [
                  if (isAdmin)
                    ProfilePhotoPicker(
                      compact: true,
                      displayName: user.displayName,
                      existingPhotoPath: user.photoPath,
                      pendingBytes: pendingPhotoBytes,
                      markedForRemoval: removePhoto,
                      isBusy: isSaving,
                      onPick: () async {
                        final bytes = await pickProfilePhotoWithFeedback(ctx);
                        if (bytes == null || !ctx.mounted) return;
                        setDialogState(() {
                          pendingPhotoBytes = bytes;
                          removePhoto = false;
                        });
                      },
                      onRemove: () => setDialogState(() {
                        pendingPhotoBytes = null;
                        removePhoto = true;
                      }),
                    ),
                  if (!isAdmin)
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(
                        Icons.manage_accounts_rounded,
                        color: colorScheme.onPrimaryContainer,
                        size: 20,
                      ),
                    ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Edit User: ${user.displayName}',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          '@${user.username}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              content: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: SizedBox(
                  width: double.maxFinite,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        PhoneWhatsAppFields(
                          initialPhone: user.phone,
                          initialWhatsapp: user.whatsapp,
                          enabled: canEditContacts,
                          onChanged: (value) {
                            editedPhone = value.phone;
                            editedWhatsapp = value.whatsapp;
                          },
                        ),
                        const SizedBox(height: 8),
                        // Role Multi-Selector Chips backed by RBACStore.roles & UserRoleRepository
                        Row(
                          children: [
                            Icon(
                              Icons.shield_outlined,
                              size: 18,
                              color: colorScheme.primary,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'Assigned Roles',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Select one or more roles for this account:',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 10),
                        if (availableRoles.isEmpty)
                          Text(
                            'No roles defined in catalogue.',
                            style: TextStyle(color: colorScheme.error),
                          )
                        else
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: availableRoles.map((role) {
                              final isSelected = selectedRoleIds.contains(
                                role.id,
                              );
                              return FilterChip(
                                key: ValueKey('role_chip_${role.code}'),
                                label: Text(role.name),
                                selected: isSelected,
                                tooltip: role.description.isNotEmpty
                                    ? role.description
                                    : null,
                                onSelected: isSaving
                                    ? null
                                    : (selected) {
                                        final nextCodes = Set<String>.of(
                                          availableRoles
                                              .where(
                                                (r) =>
                                                    selectedRoleIds.contains(
                                                      r.id,
                                                    ) ||
                                                    r.id == role.id && selected,
                                              )
                                              .where(
                                                (r) =>
                                                    r.id != role.id || selected,
                                              )
                                              .map((r) => r.code),
                                        );
                                        if (!selected) {
                                          nextCodes.remove(role.code);
                                        }
                                        const staffCodes = {
                                          'admin',
                                          'hod',
                                          'teacher',
                                        };
                                        if (nextCodes.contains('student') &&
                                            nextCodes.any(
                                              staffCodes.contains,
                                            )) {
                                          ScaffoldMessenger.of(ctx)
                                              .showSnackBar(
                                                const SnackBar(
                                                  content: Text(
                                                    'Student accounts cannot be combined with staff roles.',
                                                  ),
                                                  behavior:
                                                      SnackBarBehavior.floating,
                                                ),
                                              );
                                          return;
                                        }
                                        setDialogState(() {
                                          if (selected) {
                                            selectedRoleIds.add(role.id);
                                          } else {
                                            selectedRoleIds.remove(role.id);
                                          }
                                        });
                                      },
                              );
                            }).toList(),
                          ),
                        const SizedBox(height: 20),
                        const Divider(),
                        const SizedBox(height: 12),

                        // Department Multi-Selector (user_departments)
                        Row(
                          children: [
                            Icon(
                              Icons.apartment_rounded,
                              size: 18,
                              color: colorScheme.primary,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'Assigned Departments',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Assign staff to one or more departments (user_departments scope):',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 10),
                        if (availableDepartments.isEmpty)
                          Text(
                            'No active departments found.',
                            style: TextStyle(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          )
                        else
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: availableDepartments.map((dept) {
                              final isSelected = selectedDeptIds.contains(
                                dept.id,
                              );
                              return FilterChip(
                                key: ValueKey('dept_chip_${dept.id}'),
                                label: Text('${dept.code} â€” ${dept.name}'),
                                selected: isSelected,
                                onSelected: isSaving
                                    ? null
                                    : (selected) {
                                        setDialogState(() {
                                          if (selected) {
                                            selectedDeptIds.add(dept.id);
                                          } else {
                                            selectedDeptIds.remove(dept.id);
                                          }
                                        });
                                      },
                              );
                            }).toList(),
                          ),
                        if (selectedRoleCodes.contains('student')) ...[
                          const SizedBox(height: 16),
                          Text(
                            'Student Login Link',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          if (linkedStudent != null) ...[
                            const SizedBox(height: 8),
                            Chip(
                              avatar: const Icon(Icons.link_rounded, size: 18),
                              label: Text(
                                'Linked: ${linkedStudent.name} â€¢ ${linkedStudent.rollNumber}',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                          const SizedBox(height: 8),
                          AppDropdownButtonFormField<String?>(
                            key: ValueKey(
                              'edit-student-link-${safeSelectedStudentId ?? 'none'}',
                            ),
                            initialValue: safeSelectedStudentId,
                            isExpanded: true,
                            decoration: InputDecoration(
                              labelText: 'Linked student record',
                              prefixIcon: const Icon(Icons.school_outlined),
                              helperText:
                                  'Choose an unlinked student or No link.',
                            ),
                            items: [
                              const DropdownMenuItem<String?>(
                                value: null,
                                child: Text('No linked student'),
                              ),
                              ...unlinkedStudents.map(
                                (student) => DropdownMenuItem<String?>(
                                  key: ValueKey(
                                    'edit-link-option-${student.id}',
                                  ),
                                  value: student.id,
                                  child: Text(
                                    '${student.name} â€¢ ${student.rollNumber}',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                            ],
                            onChanged: (value) =>
                                setDialogState(() => selectedStudentId = value),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSaving
                      ? null
                      : () => Navigator.of(ctx).pop(false),
                  child: const Text('Cancel'),
                ),
                FilledButton.icon(
                  onPressed: isSaving
                      ? null
                      : () async {
                          if (selectedRoleIds.isEmpty) {
                            ScaffoldMessenger.of(ctx).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Please select at least one role.',
                                ),
                                backgroundColor: Colors.orange,
                              ),
                            );
                            return;
                          }

                          final unlinkStudentOnSave =
                              !selectedRoleCodes.contains('student') &&
                              linkedStudent != null;

                          if (unlinkStudentOnSave) {
                            final unlinkDetails = <String>[
                              '• Student login link: ${linkedStudent.name} (${linkedStudent.rollNumber})',
                            ];
                            final confirmed = await showDialog<bool>(
                              context: ctx,
                              builder: (confirmCtx) => AlertDialog(
                                title: const Text('Unlink Existing Records?'),
                                content: Text(
                                  'Removing the selected role(s) will also unlink '
                                  'the following record(s) for ${user.displayName}:\n\n'
                                  '${unlinkDetails.join('\n')}\n\n'
                                  'Continue and save these changes?',
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () =>
                                        Navigator.of(confirmCtx).pop(false),
                                    child: const Text('Cancel'),
                                  ),
                                  FilledButton(
                                    onPressed: () =>
                                        Navigator.of(confirmCtx).pop(true),
                                    child: const Text('Unlink & Save'),
                                  ),
                                ],
                              ),
                            );
                            if (confirmed != true) return;
                            if (!ctx.mounted) return;
                          }

                          setDialogState(() => isSaving = true);

                          try {
                            if (canEditContacts &&
                                (editedPhone != user.phone ||
                                    editedWhatsapp != user.whatsapp)) {
                              await UserRepository().updateProfile(
                                id: user.id,
                                displayName: user.displayName,
                                email: user.email,
                                phone: editedPhone,
                                whatsapp: editedWhatsapp,
                                updateContacts: true,
                              );
                            }
                            // 1. Synchronize roles in user_roles via UserRoleRepository.
                            // Never drop currently assigned roles that were hidden
                            // from [availableRoleIds] (e.g. role filters).
                            final current = await userRoleRepo
                                .getAssignmentsForUser(user.id);
                            final existingIds = current
                                .where((a) => !a.isDeleted)
                                .map((a) => a.roleId)
                                .toSet();
                            final hiddenAssignedIds = existingIds
                                .where((id) => !availableRoleIds.contains(id))
                                .toSet();
                            final desiredRoleIds = <String>{
                              ...selectedRoleIds,
                              ...hiddenAssignedIds,
                            };

                            // Assign newly selected roles
                            for (final roleId in selectedRoleIds) {
                              if (!existingIds.contains(roleId)) {
                                await userRoleRepo.assignRoleToUser(
                                  userId: user.id,
                                  roleId: roleId,
                                  assignedBy: authStore.currentUser?.id,
                                );
                              }
                            }

                            // Revoke only unselected *visible* roles
                            for (final roleId in existingIds) {
                              if (!desiredRoleIds.contains(roleId)) {
                                await userRoleRepo.revokeRoleFromUser(
                                  user.id,
                                  roleId,
                                );
                              }
                            }

                            // 2. Synchronize departments in user_departments via UserRoleRepository
                            await userRoleRepo.setUserDepartments(
                              userId: user.id,
                              departmentIds: selectedDeptIds,
                            );

                            // 3. Keep legacy user.role in sync with highest selected role
                            //    (never overwrite when hidden roles are still assigned).
                            final selectedRoles = availableRoles
                                .where((r) => selectedRoleIds.contains(r.id))
                                .toList();
                            UserRole? primaryRole;
                            for (final r in selectedRoles) {
                              final matched = UserRole.fromString(r.code);
                              if (primaryRole == null ||
                                  matched.index < primaryRole.index) {
                                primaryRole = matched;
                              }
                            }
                            if (hiddenAssignedIds.isEmpty &&
                                primaryRole != null &&
                                primaryRole != user.role) {
                              await userStore.updateLegacyRoleColumn(
                                user.id,
                                primaryRole,
                              );
                            }

                            if (unlinkStudentOnSave) {
                              final db = await DatabaseHelper.instance.database;
                              await db.transaction((txn) async {
                                await studentRepo.linkToUser(
                                  studentId: linkedStudent.id,
                                  userId: null,
                                  executor: txn,
                                );
                              });
                              SyncService.instance.schedulePush(
                                'students',
                                idColumn: 'id',
                                idValue: linkedStudent.id,
                              );
                            }

                            if (selectedRoleCodes.contains('student') &&
                                selectedStudentId != linkedStudent?.id) {
                              await studentRepo.swapUserLink(
                                oldStudentId: linkedStudent?.id,
                                newStudentId: selectedStudentId,
                                userId: user.id,
                              );
                            }

                            // If this was the signed-in user, refresh RBACStore
                            if (authStore.currentUser?.id == user.id) {
                              await rbacStore.loadForUser(user.id);
                            }

                            // Admin-only photo upload / replacement / removal
                            String? photoWarning;
                            if (isAdmin &&
                                (pendingPhotoBytes != null || removePhoto)) {
                              final PhotoUploadResult photoResult;
                              if (pendingPhotoBytes != null) {
                                photoResult = await ProfilePhotoService.instance
                                    .uploadUserPhoto(
                                      userId: user.id,
                                      rawBytes: pendingPhotoBytes!,
                                      authStore: authStore,
                                    );
                              } else {
                                photoResult = await ProfilePhotoService.instance
                                    .removeUserPhoto(
                                      userId: user.id,
                                      photoPath: user.photoPath,
                                      authStore: authStore,
                                    );
                              }
                              if (!photoResult.success) {
                                photoWarning = photoResult.warning;
                              }
                            }

                            if (selectedRoleCodes.contains('student') ||
                                unlinkStudentOnSave) {
                              await instituteStore.init();
                            }
                            await userStore.loadUsers();

                            if (ctx.mounted && photoWarning != null) {
                              ScaffoldMessenger.of(ctx).showSnackBar(
                                SnackBar(
                                  content: Text(photoWarning),
                                  backgroundColor: Colors.orange.shade800,
                                  behavior: SnackBarBehavior.floating,
                                ),
                              );
                            }
                            if (ctx.mounted) Navigator.of(ctx).pop(true);
                          } on PermissionDeniedException catch (e) {
                            setDialogState(() => isSaving = false);
                            if (ctx.mounted) {
                              ScaffoldMessenger.of(ctx).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Permission denied: ${e.permissionCode}',
                                  ),
                                  backgroundColor: Colors.red.shade700,
                                  behavior: SnackBarBehavior.floating,
                                ),
                              );
                            }
                          } catch (e) {
                            setDialogState(() => isSaving = false);
                            if (ctx.mounted) {
                              ScaffoldMessenger.of(ctx).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Error updating user assignments: $e',
                                  ),
                                  backgroundColor: Colors.red.shade700,
                                ),
                              );
                            }
                          }
                        },
                  icon: isSaving
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.check_rounded, size: 18),
                  label: Text(isSaving ? 'Saving...' : 'Save Assignments'),
                ),
              ],
            );
          },
        );
      },
    );

    if (updated == true && context.mounted) {
      _refreshSuperAdminUserIds();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Roles and department assignments updated for ${user.displayName}',
          ),
          backgroundColor: Colors.green,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _showAssignTeacherDialog(BuildContext context, User user) async {
    final rbacStore = context.read<RBACStore>();
    final instituteStore = context.read<InstituteStore>();
    final userStore = context.read<UserStore>();
    final userRoleRepo = UserRoleRepository();

    if (!_isCallerSuperAdmin(rbacStore) &&
        await _isTargetSuperAdmin(user, rbacStore)) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text(
              'Only a Super Admin can modify a Super Admin account.',
            ),
            backgroundColor: Colors.red.shade700,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }

    final departments = instituteStore.activeDepartments.isNotEmpty
        ? instituteStore.activeDepartments
        : instituteStore.departments;
    final classes = instituteStore.classes;

    // Load existing user_departments
    final existingDepts = await userRoleRepo.getDepartmentsForUser(user.id);
    final selectedDeptIds = Set<String>.from(existingDepts);
    String? selectedDeptId = selectedDeptIds.isNotEmpty
        ? selectedDeptIds.first
        : null;
    String? selectedClassId;

    if (!context.mounted) return;

    final updated = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              title: Text('Assign Staff: ${user.displayName}'),
              content: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: SizedBox(
                  width: double.maxFinite,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Assign departments and primary class for @${user.username}:',
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                        const SizedBox(height: 16),
                        // Department Multi-Selector (user_departments)
                        Text(
                          'Assigned Departments (user_departments):',
                          style: Theme.of(context).textTheme.labelMedium
                              ?.copyWith(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 8),
                        if (departments.isEmpty)
                          const Text('No departments available.')
                        else
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: departments.map((d) {
                              final isSelected = selectedDeptIds.contains(d.id);
                              return FilterChip(
                                label: Text('${d.code} â€” ${d.name}'),
                                selected: isSelected,
                                onSelected: (selected) {
                                  setDialogState(() {
                                    if (selected) {
                                      selectedDeptIds.add(d.id);
                                    } else {
                                      selectedDeptIds.remove(d.id);
                                    }
                                    if (selectedDeptIds.isNotEmpty) {
                                      selectedDeptId = selectedDeptIds.first;
                                    } else {
                                      selectedDeptId = null;
                                    }
                                  });
                                },
                              );
                            }).toList(),
                          ),
                        const SizedBox(height: 16),
                        AppDropdownButtonFormField<String?>(
                          initialValue: selectedClassId,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Primary Class',
                            prefixIcon: Icon(Icons.class_outlined),
                          ),
                          items: [
                            const DropdownMenuItem(
                              value: null,
                              child: Text('None (General Faculty)'),
                            ),
                            ...classes.map(
                              (c) => DropdownMenuItem(
                                value: c.id,
                                child: Text(c.displayName),
                              ),
                            ),
                          ],
                          onChanged: (val) {
                            setDialogState(() {
                              selectedClassId = val;
                              if (val != null) {
                                final cls = instituteStore.classById(val);
                                if (cls?.departmentId != null) {
                                  selectedDeptId = cls!.departmentId;
                                  selectedDeptIds.add(cls.departmentId!);
                                }
                              }
                            });
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () async {
                    try {
                      await userStore.assignTeacher(
                        userId: user.id,
                        departmentId: selectedDeptIds.isNotEmpty
                            ? selectedDeptIds.first
                            : selectedDeptId,
                        classId: selectedClassId,
                      );
                      await userRoleRepo.setUserDepartments(
                        userId: user.id,
                        departmentIds: selectedDeptIds,
                      );
                      if (ctx.mounted) Navigator.of(ctx).pop(true);
                    } on PermissionDeniedException catch (e) {
                      if (ctx.mounted) {
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Permission denied: ${e.permissionCode}',
                            ),
                            backgroundColor: Colors.red.shade700,
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      }
                    } catch (e) {
                      if (ctx.mounted) {
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          SnackBar(content: Text('Error assigning staff: $e')),
                        );
                      }
                    }
                  },
                  child: const Text('Save Assignments'),
                ),
              ],
            );
          },
        );
      },
    );

    if (updated == true && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Staff assignments updated for ${user.displayName}'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _confirmToggleSuspension(BuildContext context, User user) async {
    final rbacStore = context.read<RBACStore>();
    final userStore = context.read<UserStore>();
    if (!_isCallerSuperAdmin(rbacStore) &&
        await _isTargetSuperAdmin(user, rbacStore)) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text(
              'Only a Super Admin can suspend or reactivate a Super Admin account.',
            ),
            backgroundColor: Colors.red.shade700,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }
    if (!context.mounted) return;
    final isSuspending = !user.isSuspended;
    final reasonController = TextEditingController(
      text: isSuspending ? 'Administrative hold / Disciplinary action' : '',
    );

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isSuspending ? 'Suspend Account' : 'Reactivate Account'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isSuspending
                    ? 'Are you sure you want to suspend @${user.username} (${user.displayName})? Suspended users cannot log in.'
                    : 'Reactivate @${user.username} (${user.displayName})? The user will immediately regain access to the portal.',
              ),
              if (isSuspending) ...[
                const SizedBox(height: 14),
                TextField(
                  controller: reasonController,
                  decoration: const InputDecoration(
                    labelText: 'Suspension Reason',
                    prefixIcon: Icon(Icons.notes_rounded),
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: isSuspending
                  ? Colors.red.shade700
                  : Colors.green.shade700,
            ),
            child: Text(isSuspending ? 'Suspend' : 'Activate'),
          ),
        ],
      ),
    );

    if (confirmed == true && context.mounted) {
      try {
        await userStore.toggleSuspension(
          user.id,
          suspend: isSuspending,
          reason: isSuspending ? reasonController.text.trim() : null,
        );
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isSuspending
                  ? 'Account @${user.username} suspended.'
                  : 'Account @${user.username} reactivated.',
            ),
            backgroundColor: isSuspending
                ? Colors.orange.shade800
                : Colors.green.shade700,
            behavior: SnackBarBehavior.floating,
          ),
        );
      } on PermissionDeniedException catch (e) {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Permission denied: ${e.permissionCode}'),
            backgroundColor: Colors.red.shade700,
            behavior: SnackBarBehavior.floating,
          ),
        );
      } catch (e) {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to update status: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _showEditPermissionsDialog(
    BuildContext context,
    User user,
  ) async {
    if (user.role == UserRole.student &&
        !_superAdminUserIds.contains(user.id)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Student accounts cannot have per-user permission overrides.',
          ),
        ),
      );
      return;
    }
    if (!SyncService.instance.isOnline ||
        !OnlineActionGuard.ensureOnline(context)) {
      return;
    }

    final roles = await UserRoleRepository().getRolesForUser(user.id);
    final baseRoleNames = roles
        .where((role) => !role.isDeleted)
        .map((role) => role.code == 'super_admin' ? 'Owner' : role.name)
        .toSet()
        .join(', ');
    final permissions = (await PermissionRepository().getAll())
        .where((permission) => !permission.isDeleted)
        .toList();
    final overrideRepo = UserPermissionOverrideRepository();
    final overrides = await overrideRepo.getForUser(user.id);
    final overrideByCode = {
      for (final override in overrides) override.permissionCode: override,
    };

    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final theme = Theme.of(dialogContext);
        final colorScheme = theme.colorScheme;
        final localOverrides = Map<String, UserPermissionOverride>.from(
          overrideByCode,
        );
        return StatefulBuilder(
          builder: (dialogContext, setDialogState) {
            final grouped = <String, List<Permission>>{};
            for (final permission in permissions) {
              final module = permission.module.trim().isEmpty
                  ? permission.code.split('.').first
                  : permission.module;
              grouped.putIfAbsent(module, () => <Permission>[]).add(permission);
            }
            final modules = grouped.keys.toList()..sort();

            return AlertDialog(
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Edit Permissions'),
                  const SizedBox(height: 4),
                  Text(
                    user.displayName.isNotEmpty
                        ? user.displayName
                        : user.username,
                    style: theme.textTheme.titleMedium,
                  ),
                  Text(
                    'Base roles: ${baseRoleNames.isEmpty ? user.role.value : baseRoleNames}',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Department scope follows this user\'s assigned department(s).',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              content: SizedBox(
                width: 720,
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      for (final module in modules) ...[
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Padding(
                            padding: const EdgeInsets.only(top: 10, bottom: 6),
                            child: Text(
                              module,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                        for (final permission in grouped[module]!)
                          Builder(
                            builder: (_) {
                              final override = localOverrides[permission.code];
                              return Card(
                                margin: const EdgeInsets.only(bottom: 6),
                                child: Padding(
                                  padding: const EdgeInsets.all(10),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              permission.code,
                                              style: theme.textTheme.bodyMedium
                                                  ?.copyWith(
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                            ),
                                            if (permission
                                                .description
                                                .isNotEmpty)
                                              Text(
                                                permission.description,
                                                style:
                                                    theme.textTheme.bodySmall,
                                              ),
                                          ],
                                        ),
                                      ),
                                      Wrap(
                                        spacing: 4,
                                        children: [
                                          ChoiceChip(
                                            label: const Text('Default'),
                                            selected: override == null,
                                            onSelected: (selected) async {
                                              if (!selected) return;
                                              await overrideRepo.clearOverride(
                                                userId: user.id,
                                                permissionCode: permission.code,
                                              );
                                              setDialogState(() {
                                                localOverrides.remove(
                                                  permission.code,
                                                );
                                              });
                                            },
                                          ),
                                          ChoiceChip(
                                            label: const Text('+ Extra Grant'),
                                            selected:
                                                override?.effect ==
                                                OverrideEffect.grant,
                                            selectedColor: Colors.green
                                                .withValues(alpha: 0.25),
                                            onSelected: (selected) async {
                                              if (!selected) return;
                                              await overrideRepo.upsertOverride(
                                                userId: user.id,
                                                permissionCode: permission.code,
                                                effect: OverrideEffect.grant,
                                              );
                                              setDialogState(() {
                                                localOverrides[permission
                                                        .code] =
                                                    UserPermissionOverride(
                                                      userId: user.id,
                                                      permissionCode:
                                                          permission.code,
                                                      effect:
                                                          OverrideEffect.grant,
                                                    );
                                              });
                                            },
                                          ),
                                          ChoiceChip(
                                            label: const Text('− Revoked'),
                                            selected:
                                                override?.effect ==
                                                OverrideEffect.revoke,
                                            selectedColor: Colors.red
                                                .withValues(alpha: 0.25),
                                            onSelected: (selected) async {
                                              if (!selected) return;
                                              await overrideRepo.upsertOverride(
                                                userId: user.id,
                                                permissionCode: permission.code,
                                                effect: OverrideEffect.revoke,
                                              );
                                              setDialogState(() {
                                                localOverrides[permission
                                                        .code] =
                                                    UserPermissionOverride(
                                                      userId: user.id,
                                                      permissionCode:
                                                          permission.code,
                                                      effect:
                                                          OverrideEffect.revoke,
                                                    );
                                              });
                                            },
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                      ],
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () async {
                    await overrideRepo.resetAllForUser(user.id);
                    setDialogState(localOverrides.clear);
                    await _refreshOverrides();
                  },
                  child: const Text('Reset to Role Defaults'),
                ),
                FilledButton(
                  onPressed: () async {
                    await _refreshOverrides();
                    if (dialogContext.mounted) {
                      Navigator.of(dialogContext).pop();
                    }
                  },
                  child: const Text('Done'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Color _roleColor(UserRole role) {
    switch (role) {
      case UserRole.superAdmin:
      case UserRole.admin:
        return Colors.purple;
      case UserRole.hod:
        return Colors.blue;
      case UserRole.teacher:
        return Colors.teal;
      case UserRole.student:
        return Colors.orange;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final rbacStore = context.watch<RBACStore>();
    final userStore = context.watch<UserStore>();

    final isAuthorized = _isUserAuthorized(rbacStore);
    final canManageRoles = _canManageRoles(rbacStore);

    if (!isAuthorized) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.shield_outlined, size: 64, color: colorScheme.error),
              const SizedBox(height: 16),
              Text(
                'Access Restricted',
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: colorScheme.error,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'This screen is accessible ONLY by users with role management permissions.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    }

    final users = _filteredUsers(userStore.users);
    final totalCount = userStore.users.length;
    final activeCount = userStore.users.where((u) => !u.isSuspended).length;
    final suspendedCount = userStore.users.where((u) => u.isSuspended).length;

    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isMobile = AppResponsive.isMobileWidth(constraints.maxWidth);
          final pagePadding = AppResponsive.pagePadding(constraints.maxWidth);

          final searchField = TextField(
            controller: _searchController,
            onChanged: (val) => setState(() => _searchQuery = val),
            decoration: InputDecoration(
              hintText: 'Search name, username, or roll no...',
              prefixIcon: const Icon(Icons.search_rounded),
              isDense: true,
              suffixIcon: _searchQuery.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear_rounded),
                      onPressed: () {
                        _searchController.clear();
                        setState(() => _searchQuery = '');
                      },
                    )
                  : null,
            ),
          );

          final roleFilterField = AppDropdownButtonFormField<UserRole?>(
            initialValue: _selectedRoleFilter,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Role Filter',
              prefixIcon: Icon(Icons.filter_list_rounded),
              isDense: true,
            ),
            items: const [
              DropdownMenuItem(value: null, child: Text('All Roles')),
              DropdownMenuItem(value: UserRole.admin, child: Text('Admins')),
              DropdownMenuItem(value: UserRole.hod, child: Text('HODs')),
              DropdownMenuItem(
                value: UserRole.teacher,
                child: Text('Teachers'),
              ),
              DropdownMenuItem(
                value: UserRole.student,
                child: Text('Students'),
              ),
            ],
            onChanged: (val) => setState(() => _selectedRoleFilter = val),
          );

          final statusFilterField = AppDropdownButtonFormField<bool?>(
            initialValue: _selectedSuspensionFilter,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Status',
              prefixIcon: Icon(Icons.toggle_on_rounded),
              isDense: true,
            ),
            items: const [
              DropdownMenuItem(value: null, child: Text('All Statuses')),
              DropdownMenuItem(value: false, child: Text('Active Only')),
              DropdownMenuItem(value: true, child: Text('Suspended Only')),
            ],
            onChanged: (val) => setState(() => _selectedSuspensionFilter = val),
          );

          final metricCards = [
            _metricCard(
              theme,
              colorScheme,
              label: 'Total Accounts',
              count: totalCount,
              icon: Icons.people_alt_rounded,
              color: colorScheme.primary,
            ),
            _metricCard(
              theme,
              colorScheme,
              label: 'Active Users',
              count: activeCount,
              icon: Icons.check_circle_outline_rounded,
              color: Colors.green,
            ),
            _metricCard(
              theme,
              colorScheme,
              label: 'Suspended',
              count: suspendedCount,
              icon: Icons.block_rounded,
              color: Colors.red,
            ),
          ];

          return Padding(
            padding: pagePadding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Top Header (stacks below 600 dp)
                ResponsivePageHeader(
                  title: Text(
                    'User & Staff Management',
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  subtitle: Text(
                    'Manage credentials, assign roles & departments, and enforce account security',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  actions: [
                    PermissionGuard(
                      permission: PermissionCodes.userCreate,
                      fallback: const SizedBox.shrink(),
                      child: OnlineActionGuard.builder(
                        builder: (context, isOnline) => FilledButton.icon(
                          onPressed: isOnline
                              ? () => _showCreateUserDialog(
                                  context,
                                  canManageRoles: canManageRoles,
                                )
                              : null,
                          icon: const Icon(Icons.person_add_rounded),
                          label: const Text('Create User'),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // Summary metrics cards
                if (isMobile)
                  Column(
                    children: [
                      Row(
                        children: [
                          Expanded(child: metricCards[0]),
                          const SizedBox(width: 10),
                          Expanded(child: metricCards[1]),
                        ],
                      ),
                      const SizedBox(height: 10),
                      SizedBox(width: double.infinity, child: metricCards[2]),
                    ],
                  )
                else
                  Row(
                    children: [
                      Expanded(child: metricCards[0]),
                      const SizedBox(width: 12),
                      Expanded(child: metricCards[1]),
                      const SizedBox(width: 12),
                      Expanded(child: metricCards[2]),
                    ],
                  ),
                const SizedBox(height: 14),

                // Search & Filter controls
                if (isMobile)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      searchField,
                      const SizedBox(height: 10),
                      ResponsiveFormRow(
                        minRowWidth: 440,
                        children: [roleFilterField, statusFilterField],
                      ),
                      const SizedBox(height: 8),
                      FilterChip(
                        label: const Text('Custom Access'),
                        selected: _customAccessOnly,
                        onSelected: (value) =>
                            setState(() => _customAccessOnly = value),
                      ),
                    ],
                  )
                else
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      SizedBox(width: 360, child: searchField),
                      SizedBox(width: 220, child: roleFilterField),
                      SizedBox(width: 220, child: statusFilterField),
                      FilterChip(
                        label: const Text('Custom Access'),
                        selected: _customAccessOnly,
                        onSelected: (value) =>
                            setState(() => _customAccessOnly = value),
                      ),
                    ],
                  ),
                const SizedBox(height: 12),

                // User Accounts Table / List
                Expanded(
                  child: userStore.isLoading
                      ? const Center(child: CircularProgressIndicator())
                      : users.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.person_search_rounded,
                                size: 48,
                                color: colorScheme.onSurfaceVariant,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                'No matching users found.',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        )
                      : ListView.separated(
                          itemCount: users.length,
                          separatorBuilder: (context, index) =>
                              const SizedBox(height: 6),
                          itemBuilder: (context, index) {
                            final user = users[index];
                            final roleColor = _roleColor(user.role);
                            final isProtectedSuperAdmin =
                                _isSuperAdminRow(user) &&
                                !_isCallerSuperAdmin(rbacStore);
                            final isPureStudent =
                                user.role == UserRole.student &&
                                !_superAdminUserIds.contains(user.id);
                            final customOverrides =
                                _customOverrides[user.id] ??
                                const <UserPermissionOverride>[];
                            final grantCount = customOverrides
                                .where(
                                  (override) =>
                                      override.effect == OverrideEffect.grant,
                                )
                                .length;
                            final revokeCount = customOverrides
                                .where(
                                  (override) =>
                                      override.effect == OverrideEffect.revoke,
                                )
                                .length;

                            final actionButtons = <Widget>[
                              ContactActionButton(
                                title: user.displayName.isNotEmpty
                                    ? user.displayName
                                    : user.username,
                                subtitle: user.displayName,
                                groups: [
                                  ContactActionGroup(
                                    title: 'User',
                                    phone: user.phone,
                                    whatsapp: user.whatsapp,
                                  ),
                                ],
                                visualDensity: isMobile
                                    ? VisualDensity.compact
                                    : VisualDensity.standard,
                              ),
                              if (!canManageRoles)
                                ...const <Widget>[]
                              else if (isProtectedSuperAdmin)
                                const Tooltip(
                                  message: 'Protected Super Admin account',
                                  child: Padding(
                                    padding: EdgeInsets.all(8),
                                    child: Icon(
                                      Icons.lock_outline_rounded,
                                      size: 20,
                                    ),
                                  ),
                                )
                              else ...<Widget>[
                                if (!isPureStudent)
                                  IconButton(
                                    icon: const Icon(Icons.tune_rounded),
                                    tooltip: 'Edit Permissions',
                                    onPressed: () => _showEditPermissionsDialog(
                                      context,
                                      user,
                                    ),
                                  ),
                                IconButton(
                                  icon: const Icon(Icons.security_rounded),
                                  tooltip: 'Edit Roles & Departments',
                                  onPressed: () =>
                                      _showAssignRoleDialog(context, user),
                                ),
                                IconButton(
                                  icon: const Icon(
                                    Icons.assignment_ind_rounded,
                                  ),
                                  tooltip: 'Assign Department & Primary Class',
                                  onPressed: () =>
                                      _showAssignTeacherDialog(context, user),
                                ),
                                IconButton(
                                  icon: Icon(
                                    user.isSuspended
                                        ? Icons.lock_open_rounded
                                        : Icons.block_rounded,
                                    color: user.isSuspended
                                        ? Colors.green
                                        : Colors.red,
                                  ),
                                  tooltip: user.isSuspended
                                      ? 'Reactivate Account'
                                      : 'Suspend Account',
                                  onPressed: () =>
                                      _confirmToggleSuspension(context, user),
                                ),
                              ],
                            ];

                            final detailsColumn = Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      user.displayName.isNotEmpty
                                          ? user.displayName
                                          : user.username,
                                      style: theme.textTheme.titleSmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.bold,
                                          ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    Text(
                                      '@${user.username}',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: colorScheme.onSurfaceVariant,
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: roleColor.withValues(
                                          alpha: 0.15,
                                        ),
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Text(
                                        user.role.value.toUpperCase(),
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.bold,
                                          color: roleColor,
                                        ),
                                      ),
                                    ),
                                    if (customOverrides.isNotEmpty)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.amber.withValues(
                                            alpha: 0.18,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            12,
                                          ),
                                          border: Border.all(
                                            color: Colors.amber,
                                          ),
                                        ),
                                        child: Text(
                                          'Custom Access  +$grantCount / −$revokeCount',
                                          style: const TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Wrap(
                                  spacing: 12,
                                  runSpacing: 4,
                                  children: [
                                    if (user.rollNo != null &&
                                        user.rollNo!.isNotEmpty)
                                      Text(
                                        'Roll: ${user.rollNo}',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    if (user.email.isNotEmpty)
                                      Text(
                                        user.email,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: colorScheme.onSurfaceVariant,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    if (user.isDefaultPassword)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 1,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.amber.shade100,
                                          borderRadius: BorderRadius.circular(
                                            4,
                                          ),
                                        ),
                                        child: Text(
                                          'Default Password',
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.bold,
                                            color: Colors.amber.shade900,
                                          ),
                                        ),
                                      ),
                                    if (user.isSuspended)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 1,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.red.shade100,
                                          borderRadius: BorderRadius.circular(
                                            4,
                                          ),
                                        ),
                                        child: Text(
                                          'Suspended${user.suspendedReason != null ? ': ${user.suspendedReason}' : ''}',
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.bold,
                                            color: Colors.red.shade900,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            );

                            return Card(
                              elevation: 0,
                              margin: EdgeInsets.zero,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                                side: BorderSide(
                                  color: user.isSuspended
                                      ? Colors.red.withValues(alpha: 0.4)
                                      : colorScheme.outlineVariant,
                                ),
                              ),
                              color: user.isSuspended
                                  ? Colors.red.withValues(alpha: 0.04)
                                  : null,
                              child: Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: isMobile ? 12 : 14,
                                  vertical: 10,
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
                                          backgroundColor: roleColor.withValues(
                                            alpha: 0.2,
                                          ),
                                          child: Text(
                                            user.displayName.isNotEmpty
                                                ? user.displayName[0]
                                                      .toUpperCase()
                                                : user.username[0]
                                                      .toUpperCase(),
                                            style: TextStyle(
                                              fontWeight: FontWeight.bold,
                                              color: roleColor,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(child: detailsColumn),
                                        if (!isMobile &&
                                            actionButtons.isNotEmpty) ...[
                                          const SizedBox(width: 8),
                                          ...actionButtons,
                                        ],
                                      ],
                                    ),
                                    if (isMobile &&
                                        actionButtons.isNotEmpty) ...[
                                      const SizedBox(height: 8),
                                      const Divider(height: 1),
                                      const SizedBox(height: 2),
                                      Align(
                                        alignment: Alignment.centerRight,
                                        child: Wrap(
                                          spacing: 4,
                                          children: actionButtons,
                                        ),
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

  Widget _metricCard(
    ThemeData theme,
    ColorScheme colorScheme, {
    required String label,
    required int count,
    required IconData icon,
    required Color color,
  }) {
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(icon, color: color, size: 20),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    count.toString(),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    label,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                      fontSize: 11,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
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
