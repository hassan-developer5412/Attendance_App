import 'package:material_ui/material_ui.dart';
import 'package:attendance_app/core/models/role.dart';

/// Represents the active portal view for multi-role users.
enum ActivePortal { staff, student }

/// Compact Material 3 [MenuAnchor] switcher shared between the staff dashboard
/// profile card and the Student Portal header.
class PortalSwitcherMenu extends StatelessWidget {
  const PortalSwitcherMenu({
    super.key,
    required this.label,
    required this.staffRoleLabel,
    required this.eligiblePortals,
    required this.activePortal,
    required this.onSelected,
    this.staffRoles = const [],
    this.activeStaffRoleCode,
    this.onStaffRoleSelected,
    this.alignmentOffset = const Offset(0, 6),
  });

  final String label;
  final String staffRoleLabel;
  final List<ActivePortal> eligiblePortals;
  final ActivePortal activePortal;
  final ValueChanged<ActivePortal> onSelected;
  final Offset alignmentOffset;
  final List<Role> staffRoles;
  final String? activeStaffRoleCode;
  final ValueChanged<String>? onStaffRoleSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final labelStyle = theme.textTheme.bodySmall?.copyWith(
      color: colorScheme.primary,
      fontWeight: FontWeight.bold,
      fontSize: 11,
    );

    return MenuAnchor(
      alignmentOffset: alignmentOffset,
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(colorScheme.surfaceContainer),
        elevation: const WidgetStatePropertyAll(4),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(vertical: 6),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: colorScheme.outlineVariant),
          ),
        ),
      ),
      menuChildren: [
        for (final role in staffRoles)
          MenuItemButton(
            onPressed: () => onStaffRoleSelected?.call(role.code),
            style: MenuItemButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              backgroundColor: activeStaffRoleCode == role.code
                  ? colorScheme.primaryContainer.withValues(alpha: 0.45)
                  : Colors.transparent,
            ),
            leadingIcon: Icon(
              Icons.admin_panel_settings_rounded,
              size: 18,
              color: activeStaffRoleCode == role.code
                  ? colorScheme.primary
                  : colorScheme.onSurfaceVariant,
            ),
            trailingIcon: activeStaffRoleCode == role.code
                ? Icon(
                    Icons.check_rounded,
                    size: 18,
                    color: colorScheme.primary,
                  )
                : null,
            child: Text(
              role.code == 'super_admin' ? 'Owner' : role.name.toUpperCase(),
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: activeStaffRoleCode == role.code
                    ? FontWeight.w700
                    : FontWeight.w500,
                color: activeStaffRoleCode == role.code
                    ? colorScheme.primary
                    : colorScheme.onSurface,
              ),
            ),
          ),
        for (final portal in eligiblePortals)
          MenuItemButton(
            onPressed: () => onSelected(portal),
            style: MenuItemButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              backgroundColor: activePortal == portal
                  ? colorScheme.primaryContainer.withValues(alpha: 0.45)
                  : Colors.transparent,
            ),
            leadingIcon: Icon(
              portal == ActivePortal.staff
                  ? Icons.admin_panel_settings_rounded
                  : Icons.school_rounded,
              size: 18,
              color: activePortal == portal
                  ? colorScheme.primary
                  : colorScheme.onSurfaceVariant,
            ),
            trailingIcon: activePortal == portal
                ? Icon(
                    Icons.check_rounded,
                    size: 18,
                    color: colorScheme.primary,
                  )
                : null,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  portal == ActivePortal.staff
                      ? 'Staff / Admin View'
                      : 'Student Portal',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: activePortal == portal
                        ? FontWeight.w700
                        : FontWeight.w500,
                    color: activePortal == portal
                        ? colorScheme.primary
                        : colorScheme.onSurface,
                  ),
                ),
                if (portal == ActivePortal.staff)
                  Text(
                    staffRoleLabel,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                      fontSize: 11,
                    ),
                  ),
              ],
            ),
          ),
      ],
      builder: (context, controller, child) {
        return InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: () {
            if (controller.isOpen) {
              controller.close();
            } else {
              controller.open();
            }
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    label.toUpperCase(),
                    style: labelStyle,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 2),
                Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 15,
                  color: colorScheme.primary,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
