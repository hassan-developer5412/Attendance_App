import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/state/auth_store.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/state/rbac_store.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/services/profile_photo_service.dart';
import 'package:attendance_app/core/theme/theme_notifier.dart';
import 'package:attendance_app/core/utils/responsive.dart';
import 'package:attendance_app/core/utils/uuid_utils.dart';
import 'package:attendance_app/features/auth/presentation/password_change_screen.dart';
import 'package:attendance_app/features/dashboard/presentation/widgets/institute_form_dialogs.dart';
import 'package:attendance_app/core/widgets/online_action_guard.dart';
import 'package:attendance_app/core/widgets/permission_guard.dart';
import 'package:attendance_app/core/widgets/profile_avatar.dart';
import 'package:attendance_app/core/widgets/profile_photo_picker.dart';
import 'package:attendance_app/core/widgets/themed_dropdown.dart';

/// Settings page with profile editing, academic session management, and department directory.
class SettingsContent extends StatefulWidget {
  const SettingsContent({super.key});

  @override
  State<SettingsContent> createState() => _SettingsContentState();
}

class _SettingsContentState extends State<SettingsContent> {
  bool _notificationsEnabled = true;

  Future<void> _handleUpdateOwnPhoto() async {
    final authStore = context.read<AuthStore>();
    final rbacStore = context.read<RBACStore>();
    final user = authStore.currentUser;
    if (user == null || !isCurrentUserAdmin(authStore, rbacStore)) return;

    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: Text(
                user.photoPath != null && user.photoPath!.isNotEmpty
                    ? 'Replace photo'
                    : 'Upload photo',
              ),
              onTap: () => Navigator.of(ctx).pop('pick'),
            ),
            if (user.photoPath != null && user.photoPath!.isNotEmpty)
              ListTile(
                leading: Icon(
                  Icons.delete_outline_rounded,
                  color: Theme.of(ctx).colorScheme.error,
                ),
                title: Text(
                  'Remove photo',
                  style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                ),
                onTap: () => Navigator.of(ctx).pop('remove'),
              ),
          ],
        ),
      ),
    );

    if (action == null || !mounted) return;

    if (action == 'remove') {
      final result = await ProfilePhotoService.instance.removeUserPhoto(
        userId: user.id,
        photoPath: user.photoPath,
        authStore: authStore,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.warning ??
                (result.success ? 'Photo removed.' : 'Failed to remove photo.'),
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final rawBytes = await pickProfilePhotoWithFeedback(context);
    if (rawBytes == null || !mounted) return;

    final result = await ProfilePhotoService.instance.uploadUserPhoto(
      userId: user.id,
      rawBytes: rawBytes,
      authStore: authStore,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result.warning ??
              (result.success
                  ? 'Profile photo updated.'
                  : 'Photo upload failed.'),
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _showEditProfileDialog() async {
    final authStore = context.read<AuthStore>();
    final user = authStore.currentUser;
    if (user == null) return;

    final result = await showDialog<_ProfileEditResult>(
      context: context,
      builder: (ctx) => _EditProfileDialog(
        currentName: user.displayName,
        currentEmail: user.email,
      ),
    );

    if (result == null || !mounted) return;

    await authStore.updateProfile(
      displayName: result.name,
      email: result.email,
    );

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Profile updated'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  /// Opens the voluntary password-change screen. On success (pop returns
  /// true) shows a confirmation snackbar.
  Future<void> _showChangePassword() async {
    final authStore = context.read<AuthStore>();
    if (authStore.currentUser == null) return;

    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => const PasswordChangeScreen(isMandatory: false),
      ),
    );

    if (!mounted) return;
    if (changed == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Password changed successfully.'),
          backgroundColor: Colors.green,
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: 3),
        ),
      );
    }
  }

  Future<void> _showAddAcademicSessionDialog(InstituteStore store) async {
    final result = await showDialog<AddAcademicSessionResult>(
      context: context,
      builder: (ctx) => const AddAcademicSessionDialog(),
    );

    if (result == null || !mounted) return;

    final session = AcademicSession(
      id: UuidUtils.generate(),
      name: result.name,
      startDate: result.startDate,
      endDate: result.endDate,
      isCurrent: result.isCurrent,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );

    try {
      await store.addAcademicSession(session);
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
        content: Text('Academic Session ${session.name} created'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _showAddDepartmentDialog(InstituteStore store) async {
    final result = await showDialog<AddDepartmentResult>(
      context: context,
      builder: (ctx) => const AddDepartmentDialog(),
    );

    if (result == null || !mounted) return;

    try {
      await store.addDepartment(
        Department(
          id: UuidUtils.generate(),
          name: result.name,
          code: result.code,
          description: result.description,
          isActive: result.isActive,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        ),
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
      const SnackBar(
        content: Text('Department added'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _showEditDepartmentDialog(
    InstituteStore store,
    Department department,
  ) async {
    final result = await showDialog<EditDepartmentResult>(
      context: context,
      builder: (ctx) => EditDepartmentDialog(department: department),
    );

    if (result == null || !mounted) return;

    try {
      await store.updateDepartment(
        Department(
          id: result.id,
          name: result.name,
          code: result.code,
          description: result.description,
          isActive: result.isActive,
          createdAt: department.createdAt,
          updatedAt: DateTime.now(),
        ),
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
      const SnackBar(
        content: Text('Department updated'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _confirmDeleteDepartment(
    InstituteStore store,
    Department department,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete department'),
        content: Text('Delete "${department.name}"? This cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      try {
        await store.deleteDepartment(department.id);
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
        const SnackBar(
          content: Text('Department deleted'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _showEditAcademicSessionDialog(
    InstituteStore store,
    AcademicSession session,
  ) async {
    final result = await showDialog<EditAcademicSessionResult>(
      context: context,
      builder: (ctx) => EditAcademicSessionDialog(session: session),
    );

    if (result == null || !mounted) return;

    try {
      await store.updateAcademicSession(
        AcademicSession(
          id: result.id,
          name: result.name,
          startDate: result.startDate,
          endDate: result.endDate,
          isCurrent: result.isCurrent,
          createdAt: session.createdAt,
          updatedAt: DateTime.now(),
        ),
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
      const SnackBar(
        content: Text('Academic Session updated'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _confirmDeleteAcademicSession(
    InstituteStore store,
    AcademicSession session,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete academic session'),
        content: Text('Delete "${session.name}"? This cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      try {
        await store.deleteAcademicSession(session.id);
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
        const SnackBar(
          content: Text('Academic Session deleted'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final authStore = context.watch<AuthStore>();
    final rbacStore = context.watch<RBACStore>();
    final isAdmin = isCurrentUserAdmin(authStore, rbacStore);
    final instituteStore = context.watch<InstituteStore>();
    final themeNotifier = context.watch<ThemeNotifier>();
    final user = authStore.currentUser;
    final displayName = user?.displayName ?? 'User';
    final email = user?.email ?? '';

    final sessions = instituteStore.academicSessions;
    final departments = instituteStore.departments;

    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isMobile = AppResponsive.isMobileWidth(constraints.maxWidth);
          final isDesktop = AppResponsive.isDesktopWidth(constraints.maxWidth);
          final padding = AppResponsive.pagePadding(
            constraints.maxWidth,
            bottom: isDesktop ? 28 : 20,
          );
          final sectionSpacing = AppResponsive.sectionGap(constraints.maxWidth);

          return SingleChildScrollView(
            padding: padding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Settings & Administration',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                SizedBox(height: sectionSpacing * 0.75),

                // Profile Section
                Text(
                  'Profile',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 10),
                Card(
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: colorScheme.outlineVariant),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        Stack(
                          clipBehavior: Clip.none,
                          children: [
                            ProfileAvatar(
                              displayName: displayName,
                              photoPath: user?.photoPath,
                              radius: 28,
                              backgroundColor: colorScheme.primaryContainer,
                              foregroundColor: colorScheme.onPrimaryContainer,
                              initialsStyle: theme.textTheme.headlineSmall
                                  ?.copyWith(
                                    color: colorScheme.onPrimaryContainer,
                                    fontWeight: FontWeight.bold,
                                  ),
                            ),
                            if (isAdmin)
                              Positioned(
                                right: -4,
                                bottom: -4,
                                child: Material(
                                  color: colorScheme.primary,
                                  shape: const CircleBorder(),
                                  elevation: 1,
                                  child: InkWell(
                                    key: const ValueKey(
                                      'settings_photo_edit_button',
                                    ),
                                    customBorder: const CircleBorder(),
                                    onTap: _handleUpdateOwnPhoto,
                                    child: Padding(
                                      padding: const EdgeInsets.all(5),
                                      child: Icon(
                                        Icons.camera_alt_rounded,
                                        size: 14,
                                        color: colorScheme.onPrimary,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                displayName,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              Text(
                                email,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: _showEditProfileDialog,
                          icon: const Icon(Icons.edit_outlined),
                          tooltip: 'Edit profile',
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                // Change Password — available to every logged-in user
                ListTile(
                  leading: const Icon(Icons.lock_outline_rounded),
                  title: const Text('Change Password'),
                  subtitle: const Text(
                    'Update your account password (synced to the cloud when online)',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: _showChangePassword,
                ),
                SizedBox(height: sectionSpacing),

                // Academic Sessions & Shifts Management (Admin)
                PermissionGuard(
                  permission: PermissionCodes.settingManage,
                  fallback: const SizedBox.shrink(),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ResponsivePageHeader(
                        title: Text(
                          'Academic Sessions',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        actions: [
                          OnlineActionGuard.builder(
                            builder: (context, isOnline) => TextButton.icon(
                              onPressed: isOnline
                                  ? () => _showAddAcademicSessionDialog(
                                      instituteStore,
                                    )
                                  : null,
                              icon: const Icon(Icons.add_rounded, size: 18),
                              label: const Text('Add Session'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Card(
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(color: colorScheme.outlineVariant),
                        ),
                        child: ListView.separated(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: sessions.length,
                          separatorBuilder: (context, index) =>
                              const Divider(height: 1),
                          itemBuilder: (context, index) {
                            final s = sessions[index];
                            final titleWidget = Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  s.name,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                if (s.isCurrent)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.green.withValues(
                                        alpha: 0.15,
                                      ),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: const Text(
                                      'ACTIVE',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                        color: Colors.green,
                                      ),
                                    ),
                                  ),
                              ],
                            );
                            final dateText = Text(
                              '${DateFormat('d MMM yyyy').format(s.startDate)} — ${DateFormat('d MMM yyyy').format(s.endDate)}',
                              style: theme.textTheme.bodySmall,
                            );
                            final actionButtons = Wrap(
                              spacing: 4,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                if (!s.isCurrent)
                                  TextButton(
                                    onPressed: () => instituteStore
                                        .setActiveAcademicSession(s.id),
                                    child: const Text('Set as Active'),
                                  ),
                                IconButton(
                                  icon: const Icon(
                                    Icons.edit_outlined,
                                    size: 20,
                                  ),
                                  onPressed: () =>
                                      _showEditAcademicSessionDialog(
                                        instituteStore,
                                        s,
                                      ),
                                  tooltip: 'Edit session',
                                ),
                                IconButton(
                                  icon: const Icon(
                                    Icons.delete_outline_rounded,
                                    size: 20,
                                  ),
                                  color: colorScheme.error,
                                  onPressed: () =>
                                      _confirmDeleteAcademicSession(
                                        instituteStore,
                                        s,
                                      ),
                                  tooltip: 'Delete session',
                                ),
                              ],
                            );

                            if (isMobile) {
                              return Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  12,
                                  12,
                                  8,
                                  8,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Icon(
                                          s.isCurrent
                                              ? Icons
                                                    .radio_button_checked_rounded
                                              : Icons.radio_button_off_rounded,
                                          color: s.isCurrent
                                              ? colorScheme.primary
                                              : colorScheme.onSurfaceVariant,
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              titleWidget,
                                              const SizedBox(height: 2),
                                              dateText,
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Align(
                                      alignment: Alignment.centerRight,
                                      child: actionButtons,
                                    ),
                                  ],
                                ),
                              );
                            }

                            return ListTile(
                              leading: Icon(
                                s.isCurrent
                                    ? Icons.radio_button_checked_rounded
                                    : Icons.radio_button_off_rounded,
                                color: s.isCurrent
                                    ? colorScheme.primary
                                    : colorScheme.onSurfaceVariant,
                              ),
                              title: titleWidget,
                              subtitle: dateText,
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (!s.isCurrent)
                                    TextButton(
                                      onPressed: () => instituteStore
                                          .setActiveAcademicSession(s.id),
                                      child: const Text('Set as Active'),
                                    ),
                                  IconButton(
                                    icon: const Icon(
                                      Icons.edit_outlined,
                                      size: 20,
                                    ),
                                    onPressed: () =>
                                        _showEditAcademicSessionDialog(
                                          instituteStore,
                                          s,
                                        ),
                                    tooltip: 'Edit session',
                                  ),
                                  IconButton(
                                    icon: const Icon(
                                      Icons.delete_outline_rounded,
                                      size: 20,
                                    ),
                                    color: colorScheme.error,
                                    onPressed: () =>
                                        _confirmDeleteAcademicSession(
                                          instituteStore,
                                          s,
                                        ),
                                    tooltip: 'Delete session',
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(height: sectionSpacing),

                // Departments / DAE Trades Directory (Admin)
                PermissionGuard(
                  permission: PermissionCodes.settingManage,
                  fallback: const SizedBox.shrink(),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ResponsivePageHeader(
                        title: Text(
                          'Departments',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        actions: [
                          OnlineActionGuard.builder(
                            builder: (context, isOnline) => TextButton.icon(
                              onPressed: isOnline
                                  ? () =>
                                        _showAddDepartmentDialog(instituteStore)
                                  : null,
                              icon: const Icon(Icons.add_rounded, size: 18),
                              label: const Text('Add Department'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Card(
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(color: colorScheme.outlineVariant),
                        ),
                        child: ListView.separated(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: departments.length,
                          separatorBuilder: (context, index) =>
                              const Divider(height: 1),
                          itemBuilder: (context, index) {
                            final dept = departments[index];
                            final deptEnum = AcademicDepartment.fromCode(
                              dept.code,
                            );
                            final statusBadge = Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: dept.isActive
                                    ? Colors.green.withValues(alpha: 0.15)
                                    : Colors.grey.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                dept.isActive ? 'Active' : 'Inactive',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: dept.isActive
                                      ? Colors.green
                                      : Colors.grey,
                                ),
                              ),
                            );
                            final subtitleText =
                                deptEnum != null &&
                                    deptEnum.classPrograms.isNotEmpty
                                ? 'Programs: ${deptEnum.classPrograms.join(', ')}'
                                : (dept.description.isNotEmpty
                                      ? dept.description
                                      : 'Academic Department');

                            if (isMobile) {
                              return Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  12,
                                  12,
                                  8,
                                  8,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        CircleAvatar(
                                          radius: 18,
                                          backgroundColor:
                                              colorScheme.secondaryContainer,
                                          child: Text(
                                            dept.code,
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.bold,
                                              color: colorScheme
                                                  .onSecondaryContainer,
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
                                                spacing: 8,
                                                runSpacing: 4,
                                                crossAxisAlignment:
                                                    WrapCrossAlignment.center,
                                                children: [
                                                  Text(
                                                    dept.name,
                                                    style: const TextStyle(
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                                  ),
                                                  statusBadge,
                                                ],
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                subtitleText,
                                                style:
                                                    theme.textTheme.bodySmall,
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.end,
                                      children: [
                                        IconButton(
                                          icon: const Icon(
                                            Icons.edit_outlined,
                                            size: 20,
                                          ),
                                          onPressed: () =>
                                              _showEditDepartmentDialog(
                                                instituteStore,
                                                dept,
                                              ),
                                          tooltip: 'Edit department',
                                        ),
                                        IconButton(
                                          icon: const Icon(
                                            Icons.delete_outline_rounded,
                                            size: 20,
                                          ),
                                          color: colorScheme.error,
                                          onPressed: () =>
                                              _confirmDeleteDepartment(
                                                instituteStore,
                                                dept,
                                              ),
                                          tooltip: 'Delete department',
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              );
                            }

                            return ListTile(
                              leading: CircleAvatar(
                                radius: 18,
                                backgroundColor: colorScheme.secondaryContainer,
                                child: Text(
                                  dept.code,
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: colorScheme.onSecondaryContainer,
                                  ),
                                ),
                              ),
                              title: Text(
                                dept.name,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle: Text(
                                subtitleText,
                                style: theme.textTheme.bodySmall,
                              ),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  statusBadge,
                                  const SizedBox(width: 8),
                                  IconButton(
                                    icon: const Icon(
                                      Icons.edit_outlined,
                                      size: 20,
                                    ),
                                    onPressed: () => _showEditDepartmentDialog(
                                      instituteStore,
                                      dept,
                                    ),
                                    tooltip: 'Edit department',
                                  ),
                                  IconButton(
                                    icon: const Icon(
                                      Icons.delete_outline_rounded,
                                      size: 20,
                                    ),
                                    color: colorScheme.error,
                                    onPressed: () => _confirmDeleteDepartment(
                                      instituteStore,
                                      dept,
                                    ),
                                    tooltip: 'Delete department',
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(height: sectionSpacing),

                // Preferences
                Text(
                  'Preferences',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                Card(
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: colorScheme.outlineVariant),
                  ),
                  child: Column(
                    children: [
                      SwitchListTile(
                        title: const Text('Notifications'),
                        subtitle: const Text(
                          'Receive attendance alerts & notifications',
                        ),
                        value: _notificationsEnabled,
                        onChanged: (value) {
                          setState(() => _notificationsEnabled = value);
                        },
                        secondary: const Icon(Icons.notifications_outlined),
                      ),
                      const Divider(height: 1),
                      if (isMobile)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Icon(Icons.brightness_6_rounded),
                                  const SizedBox(width: 16),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Theme',
                                          style: theme.textTheme.bodyLarge,
                                        ),
                                        Text(
                                          'Current: ${_themeModeLabel(themeNotifier.themeMode)}',
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                color: colorScheme
                                                    .onSurfaceVariant,
                                              ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              SizedBox(
                                width: double.infinity,
                                child: AppDropdownButtonFormField<ThemeMode>(
                                  initialValue: themeNotifier.themeMode,
                                  isExpanded: false,
                                  decoration: const InputDecoration(
                                    labelText: 'Theme',
                                  ),
                                  items: const [
                                    DropdownMenuItem(
                                      value: ThemeMode.system,
                                      child: Text('Device Theme'),
                                    ),
                                    DropdownMenuItem(
                                      value: ThemeMode.light,
                                      child: Text('Light'),
                                    ),
                                    DropdownMenuItem(
                                      value: ThemeMode.dark,
                                      child: Text('Dark'),
                                    ),
                                  ],
                                  onChanged: (value) {
                                    if (value != null) {
                                      themeNotifier.setThemeMode(value);
                                    }
                                  },
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                            ],
                          ),
                        )
                      else
                        ListTile(
                          leading: const Icon(Icons.brightness_6_rounded),
                          title: const Text('Theme'),
                          subtitle: Text(
                            'Current: ${_themeModeLabel(themeNotifier.themeMode)}',
                          ),
                          trailing: SizedBox(
                            width: 180,
                            child: AppDropdownButtonFormField<ThemeMode>(
                              initialValue: themeNotifier.themeMode,
                              isExpanded: false,
                              decoration: const InputDecoration(
                                labelText: 'Theme',
                              ),
                              items: const [
                                DropdownMenuItem(
                                  value: ThemeMode.system,
                                  child: Text('Device Theme'),
                                ),
                                DropdownMenuItem(
                                  value: ThemeMode.light,
                                  child: Text('Light'),
                                ),
                                DropdownMenuItem(
                                  value: ThemeMode.dark,
                                  child: Text('Dark'),
                                ),
                              ],
                              onChanged: (value) {
                                if (value != null) {
                                  themeNotifier.setThemeMode(value);
                                }
                              },
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          onTap: null,
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),

                // About
                Text(
                  'About System',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                Card(
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: colorScheme.outlineVariant),
                  ),
                  child: Column(
                    children: [
                      const ListTile(
                        leading: Icon(Icons.school_rounded),
                        title: Text('Institution'),
                        subtitle: Text(
                          'Govt. Institute of Leather Technology (GILT)',
                        ),
                      ),
                      const ListTile(
                        leading: Icon(Icons.info_outline_rounded),
                        title: Text('Academic Structure'),
                        subtitle: Text(
                          'Department → Academic Session → Class → Year → Subject',
                        ),
                      ),
                      const ListTile(
                        leading: Icon(Icons.app_shortcut_rounded),
                        title: Text('Application Version'),
                        subtitle: Text('2.0.0 (Subject-Based Attendance)'),
                      ),
                      const ListTile(
                        leading: Icon(Icons.storage_rounded),
                        title: Text('Database Engine'),
                        subtitle: Text('SQLite Local Database (Migration V4)'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  String _themeModeLabel(ThemeMode mode) {
    switch (mode) {
      case ThemeMode.system:
        return 'Device Theme';
      case ThemeMode.light:
        return 'Light';
      case ThemeMode.dark:
        return 'Dark';
    }
  }
}

// ---------------------------------------------------------------------------
// Edit Profile Dialog
// ---------------------------------------------------------------------------

class _ProfileEditResult {
  const _ProfileEditResult({required this.name, required this.email});

  final String name;
  final String email;
}

class _EditProfileDialog extends StatefulWidget {
  const _EditProfileDialog({
    required this.currentName,
    required this.currentEmail,
  });

  final String currentName;
  final String currentEmail;

  @override
  State<_EditProfileDialog> createState() => _EditProfileDialogState();
}

class _EditProfileDialogState extends State<_EditProfileDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _emailController;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.currentName);
    _emailController = TextEditingController(text: widget.currentEmail);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    Navigator.of(context).pop(
      _ProfileEditResult(
        name: _nameController.text,
        email: _emailController.text,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      insetPadding: AppResponsive.dialogInsetPadding,
      title: const Text('Edit Profile'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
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
                    decoration: const InputDecoration(
                      labelText: 'Display name',
                      prefixIcon: Icon(Icons.person_outline_rounded),
                    ),
                    validator: (value) {
                      if (value == null || value.trim().isEmpty) {
                        return 'Required';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _emailController,
                    decoration: const InputDecoration(
                      labelText: 'Email',
                      prefixIcon: Icon(Icons.email_outlined),
                    ),
                    validator: (value) {
                      if (value == null || value.trim().isEmpty) {
                        return 'Required';
                      }
                      if (!value.contains('@')) return 'Invalid email';
                      return null;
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
