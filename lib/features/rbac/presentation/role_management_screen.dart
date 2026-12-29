import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:attendance_app/core/models/permission.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/repositories/role_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/state/auth_store.dart';
import 'package:attendance_app/core/state/rbac_store.dart';
import 'package:attendance_app/core/utils/responsive.dart';
import 'package:attendance_app/core/widgets/online_action_guard.dart';
import 'package:attendance_app/features/rbac/presentation/create_custom_role_dialog.dart';

/// Filter options for the permission editor list.
enum _PermissionFilter { all, enabled, disabled }

/// Layout breakpoint constants.
const double _kSidePanelBreakpoint = AppResponsive.sidePanelBreakpoint;
const double _kTwoColumnGridBreakpoint = AppResponsive.mobileBreakpoint;
const double _kThreeColumnGridBreakpoint = AppResponsive.threeColumnBreakpoint;

/// Returns `true` when [role] is a locked system/institute-wide role whose
/// permissions cannot be modified (matches the existing locking rule).
bool _isLockedRole(Role role) => role.isInstituteWide;

/// Returns `true` when [role] is a custom role eligible for deletion.
bool _canDeleteRole(Role role) => role.isCustom && !role.isPredefined;

/// Checks whether two string sets contain the exact same elements.
bool _setsEqual(Set<String> a, Set<String> b) =>
    a.length == b.length && a.containsAll(b);

/// Returns the number of toggled permissions differing between [a] and [b].
int _diffCount(Set<String> a, Set<String> b) {
  var count = 0;
  for (final item in a) {
    if (!b.contains(item)) count++;
  }
  for (final item in b) {
    if (!a.contains(item)) count++;
  }
  return count;
}

/// Converts a snake_case or dotted identifier segment into a readable title.
String _humanizeSegment(String raw) {
  final words = raw
      .replaceAll(RegExp(r'[_-]+'), ' ')
      .trim()
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty);
  return words
      .map((w) => '${w[0].toUpperCase()}${w.substring(1).toLowerCase()}')
      .join(' ');
}

/// Derives a readable permission title from its machine-readable [code].
String _formatPermissionTitle(Permission permission) {
  final code = permission.code.trim();
  if (code.isEmpty) return 'Permission';
  final parts = code.split('.');
  final action = parts.length > 1 ? parts.sublist(1).join(' ') : parts.first;
  return _humanizeSegment(action);
}

/// Derives a readable module heading from [module].
String _formatModuleTitle(String module) {
  final trimmed = module.trim();
  if (trimmed.isEmpty) return 'General';
  return _humanizeSegment(trimmed);
}

/// Picks a fitting Material icon for a permission module section header.
IconData _moduleIcon(String module) {
  switch (module.trim().toLowerCase()) {
    case 'students':
    case 'student':
      return Icons.school_outlined;
    case 'teachers':
    case 'teacher':
      return Icons.person_outline_rounded;
    case 'attendance':
      return Icons.fact_check_outlined;
    case 'leave':
      return Icons.event_busy_outlined;
    case 'users':
    case 'user':
      return Icons.manage_accounts_outlined;
    case 'classes':
    case 'class':
      return Icons.class_outlined;
    case 'reports':
    case 'report':
      return Icons.bar_chart_rounded;
    case 'fees':
    case 'fee':
      return Icons.payments_outlined;
    case 'lab':
      return Icons.science_outlined;
    case 'settings':
    case 'setting':
      return Icons.settings_outlined;
    case 'dashboard':
      return Icons.dashboard_outlined;
    case 'notices':
    case 'notice':
      return Icons.campaign_outlined;
    case 'timetable':
      return Icons.calendar_view_week_outlined;
    case 'syllabus':
      return Icons.menu_book_outlined;
    case 'tests':
    case 'test':
      return Icons.assignment_outlined;
    default:
      return Icons.tune_rounded;
  }
}

/// Screen for Admin/Principal/VP to manage roles and edit role-permission grants
/// using a responsive Material You card layout.
class RoleManagementScreen extends StatefulWidget {
  final RoleRepository? roleRepository;

  const RoleManagementScreen({super.key, this.roleRepository});

  @override
  State<RoleManagementScreen> createState() => _RoleManagementScreenState();
}

class _RoleManagementScreenState extends State<RoleManagementScreen> {
  late final RoleRepository _roleRepository;
  bool _isLoading = true;
  bool _isSaving = false;
  List<Role> _roles = [];
  Map<String, Set<String>> _grantsByRole = {};

  /// Currently selected role ID for the wide-screen side panel.
  String? _selectedRoleId;

  /// Unsaved local draft grants for [_selectedRoleId].
  Set<String> _draftGrants = <String>{};

  @override
  void initState() {
    super.initState();
    _roleRepository = widget.roleRepository ?? RoleRepository();
    _loadData();
  }

  Role? get _selectedRole {
    final id = _selectedRoleId;
    if (id == null) return null;
    for (final role in _roles) {
      if (role.id == id) return role;
    }
    return null;
  }

  Set<String> _savedGrantsFor(String roleId) =>
      Set<String>.from(_grantsByRole[roleId] ?? const <String>{});

  bool get _hasUnsavedChanges {
    final role = _selectedRole;
    if (role == null || _isLockedRole(role)) return false;
    final saved = _grantsByRole[role.id] ?? const <String>{};
    return !_setsEqual(_draftGrants, saved);
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    try {
      final roles = await _roleRepository.getAll()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      final grants = <String, Set<String>>{};
      for (final role in roles) {
        grants[role.id] =
            await _roleRepository.getPermissionCodesForRole(role.id);
      }
      if (!mounted) return;
      setState(() {
        _roles = roles;
        _grantsByRole = grants;
        _isLoading = false;
        if (_selectedRoleId != null) {
          final stillExists = roles.any((r) => r.id == _selectedRoleId);
          if (stillExists) {
            _draftGrants = Set<String>.from(
              grants[_selectedRoleId!] ?? const <String>{},
            );
          } else {
            _selectedRoleId = null;
            _draftGrants = <String>{};
          }
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to load roles: $e')),
      );
    }
  }

  Future<void> _handleRefresh() async {
    if (_hasUnsavedChanges && _selectedRole != null) {
      final discard = await _confirmDiscardChanges(_selectedRole!);
      if (!discard || !mounted) return;
    }
    await _loadData();
  }

  Future<bool> _confirmDiscardChanges(Role role) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Discard unsaved changes?'),
        content: Text(
          'You have unsaved permission changes for "${role.name}". '
          'Discard them and continue?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Keep Editing'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
              foregroundColor: Theme.of(dialogContext).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    return result == true;
  }

  Future<void> _openRoleEditor(Role role, {required bool useSidePanel}) async {
    if (useSidePanel) {
      if (_selectedRoleId == role.id) return;
      if (_hasUnsavedChanges && _selectedRole != null) {
        final discard = await _confirmDiscardChanges(_selectedRole!);
        if (!discard || !mounted) return;
      }
      setState(() {
        _selectedRoleId = role.id;
        _draftGrants = _savedGrantsFor(role.id);
      });
      return;
    }

    // Narrow screen: push a dedicated full-screen route for comfortable editing.
    final initialGrants = _savedGrantsFor(role.id);
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _RolePermissionsPage(
          role: role,
          initialGrants: initialGrants,
          onSave: (updatedGrants) => _saveRolePermissions(role, updatedGrants),
          confirmDiscard: () => _confirmDiscardChanges(role),
        ),
      ),
    );
  }

  Future<void> _closeSidePanel() async {
    final role = _selectedRole;
    if (role == null) return;
    if (_hasUnsavedChanges) {
      final discard = await _confirmDiscardChanges(role);
      if (!discard || !mounted) return;
    }
    setState(() {
      _selectedRoleId = null;
      _draftGrants = <String>{};
    });
  }

  void _handleDraftToggle(String permissionCode, bool enabled) {
    final role = _selectedRole;
    if (role == null || _isLockedRole(role) || _isSaving) return;
    setState(() {
      final updated = Set<String>.from(_draftGrants);
      if (enabled) {
        updated.add(permissionCode);
      } else {
        updated.remove(permissionCode);
      }
      _draftGrants = updated;
    });
  }

  void _handleDraftDiscard() {
    final role = _selectedRole;
    if (role == null || _isSaving) return;
    setState(() {
      _draftGrants = _savedGrantsFor(role.id);
    });
  }

  Future<void> _handleSidePanelSave() async {
    final role = _selectedRole;
    if (role == null || _isLockedRole(role) || _isSaving) return;
    if (!_hasUnsavedChanges) return;

    setState(() => _isSaving = true);
    final success = await _saveRolePermissions(role, _draftGrants);
    if (!mounted) return;
    setState(() {
      _isSaving = false;
      if (success) {
        _draftGrants = _savedGrantsFor(role.id);
      }
    });
  }

  /// Persists the full [updatedGrants] set for [role] in a single repository
  /// transaction, refreshes [RBACStore], and surfaces a success/error SnackBar.
  Future<bool> _saveRolePermissions(
    Role role,
    Set<String> updatedGrants,
  ) async {
    final auth = context.read<AuthStore>();
    final rbac = context.read<RBACStore>();
    final messenger = ScaffoldMessenger.of(context);
    final errorColor = Theme.of(context).colorScheme.error;

    try {
      await _roleRepository.replaceRolePermissions(role.id, updatedGrants);

      if (mounted) {
        setState(() {
          _grantsByRole = Map<String, Set<String>>.from(_grantsByRole)
            ..[role.id] = Set<String>.from(updatedGrants);
        });
      }

      // Synchronize RBAC store for the signed-in user.
      if (auth.currentUser != null) {
        await rbac.loadForUser(auth.currentUser!.id);
      }

      if (mounted) {
        messenger.showSnackBar(
          SnackBar(
            content: Text('Permissions saved for "${role.name}".'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return true;
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(_extractErrorMessage(e)),
            backgroundColor: errorColor,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return false;
    }
  }

  String _extractErrorMessage(Object error) {
    if (error is RoleInUseException) return error.message;
    if (error is ProtectedRoleException) return error.message;
    if (error is PermissionDeniedException) {
      return 'Permission denied: ${error.permissionCode}';
    }
    if (error is StateError) return error.message;
    return error.toString();
  }

  Future<void> _confirmAndDeleteRole(Role role) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete Role'),
        content: Text(
          'Deleting "${role.name}" will permanently remove the role and all '
          'of its permission grants. This action cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
              foregroundColor: Theme.of(dialogContext).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Remove Role'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    final auth = context.read<AuthStore>();
    final rbac = context.read<RBACStore>();
    final messenger = ScaffoldMessenger.of(context);
    final errorColor = Theme.of(context).colorScheme.error;

    try {
      await _roleRepository.deleteRole(role.id);

      if (mounted) {
        setState(() {
          _roles = _roles.where((r) => r.id != role.id).toList();
          _grantsByRole = Map<String, Set<String>>.from(_grantsByRole)
            ..remove(role.id);
          if (_selectedRoleId == role.id) {
            _selectedRoleId = null;
            _draftGrants = <String>{};
          }
        });
      }

      if (auth.currentUser != null) {
        await rbac.loadForUser(auth.currentUser!.id);
      }

      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text('Role "${role.name}" removed.')),
      );
      await _loadData();
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(_extractErrorMessage(e)),
          backgroundColor: errorColor,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final rbac = context.watch<RBACStore>();
    final canManage = rbac.hasPermission(PermissionCodes.userManageRoles) ||
        PermissionService.instance.canManageRoles();

    if (!canManage) {
      return Scaffold(
        appBar: AppBar(title: const Text('Access Denied')),
        body: const Center(
          child: Text(
            'Unauthorized: only Admin/Principal/VP may manage roles.',
            style: TextStyle(fontSize: 15),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Role & Permission Management'),
        actions: [
          OnlineActionGuard.builder(
            builder: (context, isOnline) => IconButton(
              icon: const Icon(Icons.add),
              tooltip: 'Create custom role',
              onPressed: isOnline
                  ? () async {
                      final result = await showDialog<bool>(
                        context: context,
                        builder: (_) => CreateCustomRoleDialog(
                          roleRepository: _roleRepository,
                          rbacStore: rbac,
                        ),
                      );
                      if (result == true) {
                        _loadData();
                      }
                    }
                  : null,
            ),
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Reload',
            onPressed: _handleRefresh,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _buildResponsiveBody(context),
    );
  }

  Widget _buildResponsiveBody(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final allPermissions = PermissionService.instance.permissions.toList()
      ..sort((a, b) => a.code.compareTo(b.code));

    return LayoutBuilder(
      builder: (context, constraints) {
        final useSidePanel = constraints.maxWidth >= _kSidePanelBreakpoint;
        final selectedRole = useSidePanel ? _selectedRole : null;
        final panelWidth = constraints.maxWidth >= 1200 ? 440.0 : 390.0;

        final visibleRoles = _roles
            .where((role) => role.code.toLowerCase() != 'super_admin')
            .toList();

        final grid = _RoleCardGrid(
          roles: visibleRoles,
          selectedRoleId: selectedRole?.id,
          useSidePanel: useSidePanel,
          onEditOrView: (role) =>
              _openRoleEditor(role, useSidePanel: useSidePanel),
          onDeleteRole: _confirmAndDeleteRole,
        );

        if (!useSidePanel || selectedRole == null) {
          return grid;
        }

        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: grid),
            VerticalDivider(
              width: 1,
              thickness: 1,
              color: colorScheme.outlineVariant.withValues(alpha: 0.7),
            ),
            SizedBox(
              width: panelWidth,
              child: _RolePermissionsEditorPanel(
                key: ValueKey(selectedRole.id),
                role: selectedRole,
                allPermissions: allPermissions,
                savedGrants: _grantsByRole[selectedRole.id] ?? const <String>{},
                draftGrants: _draftGrants,
                isLocked: _isLockedRole(selectedRole),
                isSaving: _isSaving,
                isFullScreen: false,
                onToggle: _handleDraftToggle,
                onDiscard: _handleDraftDiscard,
                onSave: _handleSidePanelSave,
                onClose: _closeSidePanel,
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Responsive grid/list of clean Material You role cards.
class _RoleCardGrid extends StatelessWidget {
  const _RoleCardGrid({
    required this.roles,
    required this.selectedRoleId,
    required this.useSidePanel,
    required this.onEditOrView,
    required this.onDeleteRole,
  });

  final List<Role> roles;
  final String? selectedRoleId;
  final bool useSidePanel;
  final ValueChanged<Role> onEditOrView;
  final ValueChanged<Role> onDeleteRole;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final theme = Theme.of(context);

    if (roles.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.admin_panel_settings_outlined,
                size: 56,
                color: colorScheme.outline,
              ),
              const SizedBox(height: 12),
              Text(
                'No roles found',
                style: theme.textTheme.titleMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final int crossAxisCount;
        if (width >= _kThreeColumnGridBreakpoint) {
          crossAxisCount = 3;
        } else if (width >= _kTwoColumnGridBreakpoint) {
          crossAxisCount = 2;
        } else {
          crossAxisCount = 1;
        }

        const spacing = 12.0;
        final horizontalPadding = width >= _kTwoColumnGridBreakpoint ? 20.0 : 16.0;
        final rowCount = (roles.length + crossAxisCount - 1) ~/ crossAxisCount;

        return ListView.separated(
          padding: EdgeInsets.fromLTRB(
            horizontalPadding,
            16,
            horizontalPadding,
            24,
          ),
          itemCount: rowCount,
          separatorBuilder: (_, _) => const SizedBox(height: spacing),
          itemBuilder: (context, rowIndex) {
            final startIndex = rowIndex * crossAxisCount;

            if (crossAxisCount == 1) {
              final role = roles[startIndex];
              return _RoleCard(
                role: role,
                isSelected: useSidePanel && role.id == selectedRoleId,
                onEditOrView: () => onEditOrView(role),
                onDelete: _canDeleteRole(role) ? () => onDeleteRole(role) : null,
              );
            }

            return IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var col = 0; col < crossAxisCount; col++) ...[
                    if (col > 0) const SizedBox(width: spacing),
                    Expanded(
                      child: (startIndex + col < roles.length)
                          ? () {
                              final role = roles[startIndex + col];
                              return _RoleCard(
                                role: role,
                                isSelected:
                                    useSidePanel && role.id == selectedRoleId,
                                onEditOrView: () => onEditOrView(role),
                                onDelete: _canDeleteRole(role)
                                    ? () => onDeleteRole(role)
                                    : null,
                              );
                            }()
                          : const SizedBox.shrink(),
                    ),
                  ],
                ],
              ),
            );
          },
        );
      },
    );
  }
}

/// Minimal Material You card representing a single RBAC role.
class _RoleCard extends StatelessWidget {
  const _RoleCard({
    required this.role,
    required this.isSelected,
    required this.onEditOrView,
    this.onDelete,
  });

  final Role role;
  final bool isSelected;
  final VoidCallback onEditOrView;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isLocked = _isLockedRole(role);
    final isCustom = role.isCustom && !role.isPredefined;

    final Color backgroundColor;
    final Color borderColor;
    final double borderWidth;

    if (isSelected) {
      backgroundColor = colorScheme.primaryContainer.withValues(alpha: 0.35);
      borderColor = colorScheme.primary;
      borderWidth = 2;
    } else if (isLocked) {
      backgroundColor = colorScheme.surfaceContainerLow;
      borderColor = colorScheme.outlineVariant.withValues(alpha: 0.65);
      borderWidth = 1;
    } else {
      backgroundColor = colorScheme.surfaceContainerLow;
      borderColor = colorScheme.outlineVariant.withValues(alpha: 0.8);
      borderWidth = 1;
    }

    final IconData leadingIcon;
    final Color leadingBg;
    final Color leadingFg;

    if (isLocked) {
      leadingIcon = Icons.lock_outline_rounded;
      leadingBg = colorScheme.surfaceContainerHighest;
      leadingFg = colorScheme.onSurfaceVariant;
    } else if (isCustom) {
      leadingIcon = Icons.tune_rounded;
      leadingBg = colorScheme.tertiaryContainer;
      leadingFg = colorScheme.onTertiaryContainer;
    } else {
      leadingIcon = Icons.shield_outlined;
      leadingBg = colorScheme.primaryContainer;
      leadingFg = colorScheme.onPrimaryContainer;
    }

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: backgroundColor,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: borderColor, width: borderWidth),
      ),
      child: InkWell(
        onTap: onEditOrView,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            mainAxisSize: MainAxisSize.min,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: leadingBg,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(leadingIcon, size: 20, color: leadingFg),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              role.name,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                                color: isLocked
                                    ? colorScheme.onSurface
                                        .withValues(alpha: 0.88)
                                    : colorScheme.onSurface,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              role.code,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                                fontFamily: 'monospace',
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (isLocked)
                    _RoleBadge(
                      label: 'System / Locked',
                      icon: Icons.lock_outline_rounded,
                      backgroundColor: colorScheme.surfaceContainerHighest,
                      foregroundColor: colorScheme.onSurfaceVariant,
                    )
                  else if (isCustom)
                    _RoleBadge(
                      label: 'Custom',
                      icon: Icons.edit_note_rounded,
                      backgroundColor: colorScheme.tertiaryContainer,
                      foregroundColor: colorScheme.onTertiaryContainer,
                    )
                  else
                    _RoleBadge(
                      label: 'Built-in',
                      icon: Icons.verified_user_outlined,
                      backgroundColor: colorScheme.secondaryContainer,
                      foregroundColor: colorScheme.onSecondaryContainer,
                    ),
                ],
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 12),
                  Divider(
                    height: 1,
                    color: colorScheme.outlineVariant.withValues(alpha: 0.6),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (onDelete != null) ...[
                        OnlineActionGuard.builder(
                          builder: (context, isOnline) => IconButton(
                            icon: Icon(
                              Icons.delete_outline_rounded,
                              color: colorScheme.error,
                              size: 20,
                            ),
                            tooltip: 'Delete Role',
                            onPressed: isOnline ? onDelete : null,
                            visualDensity: VisualDensity.compact,
                          ),
                        ),
                        const SizedBox(width: 4),
                      ],
                      if (isLocked)
                        Tooltip(
                          message: 'View (Read-only)',
                          child: TextButton.icon(
                            onPressed: onEditOrView,
                            icon: const Icon(
                              Icons.visibility_outlined,
                              size: 18,
                            ),
                            label: const Text('View'),
                          ),
                        )
                      else
                        FilledButton.tonalIcon(
                          onPressed: onEditOrView,
                          icon: const Icon(Icons.edit_outlined, size: 18),
                          label: const Text('Edit'),
                          style: FilledButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Compact pill badge shown on role cards and in the editor header.
class _RoleBadge extends StatelessWidget {
  const _RoleBadge({
    required this.label,
    required this.backgroundColor,
    required this.foregroundColor,
    this.icon,
  });

  final String label;
  final Color backgroundColor;
  final Color foregroundColor;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: foregroundColor),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: foregroundColor,
            ),
          ),
        ],
      ),
    );
  }
}

/// Full-screen route used on narrow/mobile screens to edit or view role permissions.
class _RolePermissionsPage extends StatefulWidget {
  const _RolePermissionsPage({
    required this.role,
    required this.initialGrants,
    required this.onSave,
    required this.confirmDiscard,
  });

  final Role role;
  final Set<String> initialGrants;
  final Future<bool> Function(Set<String> updatedGrants) onSave;
  final Future<bool> Function() confirmDiscard;

  @override
  State<_RolePermissionsPage> createState() => _RolePermissionsPageState();
}

class _RolePermissionsPageState extends State<_RolePermissionsPage> {
  late Set<String> _savedGrants;
  late Set<String> _draftGrants;
  bool _isSaving = false;

  bool get _isLocked => _isLockedRole(widget.role);

  bool get _hasUnsavedChanges =>
      !_isLocked && !_setsEqual(_draftGrants, _savedGrants);

  @override
  void initState() {
    super.initState();
    _savedGrants = Set<String>.from(widget.initialGrants);
    _draftGrants = Set<String>.from(widget.initialGrants);
  }

  void _handleToggle(String code, bool enabled) {
    if (_isLocked || _isSaving) return;
    setState(() {
      final updated = Set<String>.from(_draftGrants);
      if (enabled) {
        updated.add(code);
      } else {
        updated.remove(code);
      }
      _draftGrants = updated;
    });
  }

  void _handleDiscard() {
    if (_isSaving) return;
    setState(() {
      _draftGrants = Set<String>.from(_savedGrants);
    });
  }

  Future<void> _handleSave() async {
    if (_isLocked || !_hasUnsavedChanges || _isSaving) return;
    setState(() => _isSaving = true);
    final success = await widget.onSave(_draftGrants);
    if (!mounted) return;
    setState(() {
      _isSaving = false;
      if (success) {
        _savedGrants = Set<String>.from(_draftGrants);
      }
    });
  }

  Future<void> _handleClose() async {
    if (_hasUnsavedChanges) {
      final discard = await widget.confirmDiscard();
      if (!discard || !mounted) return;
    }
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final allPermissions = PermissionService.instance.permissions.toList()
      ..sort((a, b) => a.code.compareTo(b.code));

    final navigator = Navigator.of(context);
    return PopScope(
      canPop: !_hasUnsavedChanges && !_isSaving,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || _isSaving) return;
        final discard = await widget.confirmDiscard();
        if (discard && mounted) {
          navigator.pop();
        }
      },
      child: Scaffold(
        body: SafeArea(
          child: _RolePermissionsEditorPanel(
            role: widget.role,
            allPermissions: allPermissions,
            savedGrants: _savedGrants,
            draftGrants: _draftGrants,
            isLocked: _isLocked,
            isSaving: _isSaving,
            isFullScreen: true,
            onToggle: _handleToggle,
            onDiscard: _handleDiscard,
            onSave: _handleSave,
            onClose: _handleClose,
          ),
        ),
      ),
    );
  }
}

/// Shared permission editor UI used by both the wide-screen side panel and the
/// narrow-screen full-screen route.
class _RolePermissionsEditorPanel extends StatefulWidget {
  const _RolePermissionsEditorPanel({
    super.key,
    required this.role,
    required this.allPermissions,
    required this.savedGrants,
    required this.draftGrants,
    required this.isLocked,
    required this.isSaving,
    required this.isFullScreen,
    required this.onToggle,
    required this.onDiscard,
    required this.onSave,
    required this.onClose,
  });

  final Role role;
  final List<Permission> allPermissions;
  final Set<String> savedGrants;
  final Set<String> draftGrants;
  final bool isLocked;
  final bool isSaving;
  final bool isFullScreen;
  final void Function(String permissionCode, bool enabled) onToggle;
  final VoidCallback onDiscard;
  final VoidCallback onSave;
  final VoidCallback onClose;

  @override
  State<_RolePermissionsEditorPanel> createState() =>
      _RolePermissionsEditorPanelState();
}

class _RolePermissionsEditorPanelState
    extends State<_RolePermissionsEditorPanel> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  _PermissionFilter _filter = _PermissionFilter.all;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  bool _isEffectivelyEnabled(String code) =>
      widget.isLocked || widget.draftGrants.contains(code);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final hasChanges =
        !widget.isLocked && !_setsEqual(widget.draftGrants, widget.savedGrants);
    final changeCount =
        widget.isLocked ? 0 : _diffCount(widget.draftGrants, widget.savedGrants);

    final totalCount = widget.allPermissions.length;
    final enabledCount = widget.isLocked
        ? totalCount
        : widget.allPermissions
            .where((p) => widget.draftGrants.contains(p.code))
            .length;
    final disabledCount = totalCount - enabledCount;

    final query = _searchQuery.trim().toLowerCase();
    final filteredPermissions = widget.allPermissions.where((perm) {
      final enabled = _isEffectivelyEnabled(perm.code);
      if (_filter == _PermissionFilter.enabled && !enabled) return false;
      if (_filter == _PermissionFilter.disabled && enabled) return false;
      if (query.isEmpty) return true;
      final title = _formatPermissionTitle(perm).toLowerCase();
      return title.contains(query) ||
          perm.code.toLowerCase().contains(query) ||
          perm.description.toLowerCase().contains(query) ||
          perm.module.toLowerCase().contains(query);
    }).toList();

    // Group filtered permissions by their module field.
    final grouped = <String, List<Permission>>{};
    for (final perm in filteredPermissions) {
      final moduleKey = perm.module.trim().isEmpty ? 'general' : perm.module.trim();
      grouped.putIfAbsent(moduleKey, () => <Permission>[]).add(perm);
    }
    final sortedModules = grouped.keys.toList()
      ..sort(
        (a, b) => _formatModuleTitle(a)
            .toLowerCase()
            .compareTo(_formatModuleTitle(b).toLowerCase()),
      );

    // Precompute module totals across the full catalogue for section headers.
    final moduleTotalCounts = <String, int>{};
    final moduleEnabledCounts = <String, int>{};
    for (final perm in widget.allPermissions) {
      final key = perm.module.trim().isEmpty ? 'general' : perm.module.trim();
      moduleTotalCounts[key] = (moduleTotalCounts[key] ?? 0) + 1;
      if (_isEffectivelyEnabled(perm.code)) {
        moduleEnabledCounts[key] = (moduleEnabledCounts[key] ?? 0) + 1;
      }
    }

    return ColoredBox(
      color: colorScheme.surface,
      child: Column(
        children: [
          // Header
          Container(
            padding: const EdgeInsets.fromLTRB(16, 14, 8, 12),
            decoration: BoxDecoration(
              color: colorScheme.surface,
              border: Border(
                bottom: BorderSide(
                  color: colorScheme.outlineVariant.withValues(alpha: 0.6),
                ),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.isFullScreen) ...[
                  IconButton(
                    icon: const Icon(Icons.arrow_back_rounded),
                    tooltip: 'Back',
                    onPressed: widget.isSaving ? null : widget.onClose,
                  ),
                  const SizedBox(width: 4),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.role.name,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            widget.role.code,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                              fontFamily: 'monospace',
                            ),
                          ),
                          if (widget.isLocked)
                            _RoleBadge(
                              label: 'System / Locked (Read-only)',
                              icon: Icons.lock_outline_rounded,
                              backgroundColor:
                                  colorScheme.surfaceContainerHighest,
                              foregroundColor: colorScheme.onSurfaceVariant,
                            )
                          else if (hasChanges)
                            _RoleBadge(
                              label: changeCount == 1
                                  ? '1 unsaved change'
                                  : '$changeCount unsaved changes',
                              icon: Icons.circle,
                              backgroundColor: colorScheme.primaryContainer,
                              foregroundColor: colorScheme.onPrimaryContainer,
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (!widget.isFullScreen)
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    tooltip: 'Close',
                    onPressed: widget.isSaving ? null : widget.onClose,
                  ),
              ],
            ),
          ),

          // Search & Quick Filter Bar
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _searchController,
                  onChanged: (value) => setState(() => _searchQuery = value),
                  decoration: InputDecoration(
                    hintText: 'Search by name, code, or description...',
                    prefixIcon: const Icon(Icons.search_rounded, size: 20),
                    suffixIcon: _searchQuery.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.clear_rounded, size: 18),
                            tooltip: 'Clear search',
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _searchQuery = '');
                            },
                          ),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      ChoiceChip(
                        label: Text('All ($totalCount)'),
                        selected: _filter == _PermissionFilter.all,
                        onSelected: (_) =>
                            setState(() => _filter = _PermissionFilter.all),
                        visualDensity: VisualDensity.compact,
                      ),
                      const SizedBox(width: 8),
                      ChoiceChip(
                        label: Text('Enabled ($enabledCount)'),
                        selected: _filter == _PermissionFilter.enabled,
                        onSelected: (_) =>
                            setState(() => _filter = _PermissionFilter.enabled),
                        visualDensity: VisualDensity.compact,
                      ),
                      const SizedBox(width: 8),
                      ChoiceChip(
                        label: Text('Disabled ($disabledCount)'),
                        selected: _filter == _PermissionFilter.disabled,
                        onSelected: (_) => setState(
                          () => _filter = _PermissionFilter.disabled,
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // Grouped vertical permission list
          Expanded(
            child: _buildPermissionsList(
              context,
              sortedModules: sortedModules,
              grouped: grouped,
              moduleTotalCounts: moduleTotalCounts,
              moduleEnabledCounts: moduleEnabledCounts,
            ),
          ),

          // Sticky bottom action bar
          Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerLow,
              border: Border(
                top: BorderSide(
                  color: colorScheme.outlineVariant.withValues(alpha: 0.7),
                ),
              ),
            ),
            child: SafeArea(
              top: false,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.isLocked
                          ? 'System roles always hold all permissions.'
                          : hasChanges
                              ? (changeCount == 1
                                  ? '1 pending change'
                                  : '$changeCount pending changes')
                              : 'All changes saved',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: hasChanges
                            ? colorScheme.primary
                            : colorScheme.onSurfaceVariant,
                        fontWeight:
                            hasChanges ? FontWeight.w600 : FontWeight.normal,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 12),
                  if (!widget.isLocked) ...[
                    TextButton(
                      onPressed: (!hasChanges || widget.isSaving)
                          ? null
                          : widget.onDiscard,
                      child: const Text('Discard'),
                    ),
                    const SizedBox(width: 8),
                  ],
                  FilledButton(
                    onPressed:
                        (widget.isLocked || !hasChanges || widget.isSaving)
                            ? null
                            : widget.onSave,
                    child: widget.isSaving
                        ? const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                              SizedBox(width: 8),
                              Text('Saving...'),
                            ],
                          )
                        : const Text('Save Changes'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPermissionsList(
    BuildContext context, {
    required List<String> sortedModules,
    required Map<String, List<Permission>> grouped,
    required Map<String, int> moduleTotalCounts,
    required Map<String, int> moduleEnabledCounts,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    if (widget.allPermissions.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.security_outlined,
                size: 48,
                color: colorScheme.outline,
              ),
              const SizedBox(height: 12),
              Text(
                'No permissions available',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (sortedModules.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.filter_list_off_rounded,
                size: 44,
                color: colorScheme.outline,
              ),
              const SizedBox(height: 12),
              Text(
                'No matching permissions',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () {
                  _searchController.clear();
                  setState(() {
                    _searchQuery = '';
                    _filter = _PermissionFilter.all;
                  });
                },
                child: const Text('Clear filters'),
              ),
            ],
          ),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      itemCount: sortedModules.length,
      itemBuilder: (context, index) {
        final moduleKey = sortedModules[index];
        final perms = grouped[moduleKey]!
          ..sort((a, b) => a.code.compareTo(b.code));
        final totalInModule = moduleTotalCounts[moduleKey] ?? perms.length;
        final enabledInModule = moduleEnabledCounts[moduleKey] ?? 0;

        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
                child: Row(
                  children: [
                    Icon(
                      _moduleIcon(moduleKey),
                      size: 18,
                      color: colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _formatModuleTitle(moduleKey),
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: colorScheme.onSurface,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '$enabledInModule / $totalInModule',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              for (final perm in perms) ...[
                _PermissionCard(
                  permission: perm,
                  enabled: _isEffectivelyEnabled(perm.code),
                  isModified: !widget.isLocked &&
                      widget.draftGrants.contains(perm.code) !=
                          widget.savedGrants.contains(perm.code),
                  isReadOnly: widget.isLocked || widget.isSaving,
                  onChanged: (value) => widget.onToggle(perm.code, value),
                ),
                const SizedBox(height: 8),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// Card representing a single permission toggle inside a module section.
class _PermissionCard extends StatelessWidget {
  const _PermissionCard({
    required this.permission,
    required this.enabled,
    required this.isModified,
    required this.isReadOnly,
    required this.onChanged,
  });

  final Permission permission;
  final bool enabled;
  final bool isModified;
  final bool isReadOnly;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final title = _formatPermissionTitle(permission);
    final description = permission.description.trim().isNotEmpty
        ? permission.description.trim()
        : permission.code;

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: isModified
          ? colorScheme.primaryContainer.withValues(alpha: 0.22)
          : colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: isModified
              ? colorScheme.primary.withValues(alpha: 0.7)
              : colorScheme.outlineVariant.withValues(alpha: 0.65),
          width: isModified ? 1.5 : 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    description,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Switch(
              value: enabled,
              onChanged: isReadOnly ? null : onChanged,
            ),
          ],
        ),
      ),
    );
  }
}
