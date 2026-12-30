import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/services/profile_photo_service.dart';
import 'package:attendance_app/core/state/auth_store.dart';
import 'package:attendance_app/core/state/rbac_store.dart';
import 'package:attendance_app/core/widgets/online_action_guard.dart';
import 'package:attendance_app/core/widgets/profile_avatar.dart';

/// Returns `true` strictly when the active user holds `admin` or `super_admin`.
bool isCurrentUserAdmin(AuthStore authStore, RBACStore rbacStore) {
  final role = authStore.currentUser?.role;
  if (role == UserRole.admin || role == UserRole.superAdmin) {
    return true;
  }
  return rbacStore.currentUserRoles.any(
    (r) =>
        !r.isDeleted &&
        (r.code == UserRole.admin.code || r.code == UserRole.superAdmin.code),
  );
}

/// Reusable admin-only photo preview & picker control used in create/edit
/// dialogs for users, teachers, and students.
class ProfilePhotoPicker extends StatelessWidget {
  const ProfilePhotoPicker({
    super.key,
    required this.displayName,
    this.existingPhotoPath,
    this.pendingBytes,
    this.markedForRemoval = false,
    this.isBusy = false,
    required this.onPick,
    required this.onRemove,
    this.label = 'Profile photo',
    this.compact = false,
  });

  final String displayName;
  final String? existingPhotoPath;
  final Uint8List? pendingBytes;
  final bool markedForRemoval;
  final bool isBusy;
  final VoidCallback onPick;
  final VoidCallback onRemove;
  final String label;
  final bool compact;

  bool get _hasEffectivePhoto =>
      pendingBytes != null ||
      (!markedForRemoval &&
          existingPhotoPath != null &&
          existingPhotoPath!.trim().isNotEmpty);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final effectivePhotoPath = markedForRemoval ? null : existingPhotoPath;

    if (compact) {
      return OnlineActionGuard.builder(
        builder: (context, isOnline) => SizedBox(
          width: 52,
          height: 52,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: InkWell(
                  onTap: (isBusy || !isOnline) ? null : onPick,
                  customBorder: const CircleBorder(),
                  child: ProfileAvatar(
                    displayName: displayName,
                    photoPath: effectivePhotoPath,
                    previewBytes: pendingBytes,
                    radius: 22,
                    backgroundColor: colorScheme.primaryContainer,
                    foregroundColor: colorScheme.onPrimaryContainer,
                  ),
                ),
              ),
              Positioned(
                right: -2,
                bottom: -2,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colorScheme.primary,
                      shape: BoxShape.circle,
                      border: Border.all(color: colorScheme.surface, width: 2),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(3),
                      child: Icon(
                        Icons.camera_alt_outlined,
                        size: 12,
                        color: colorScheme.onPrimary,
                      ),
                    ),
                  ),
                ),
              ),
              if (_hasEffectivePhoto)
                Positioned(
                  right: -3,
                  top: -3,
                  child: Material(
                    color: colorScheme.errorContainer,
                    shape: const CircleBorder(),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: (isBusy || !isOnline) ? null : onRemove,
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: Icon(
                          Icons.close_rounded,
                          size: 12,
                          color: colorScheme.onErrorContainer,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: colorScheme.outlineVariant.withValues(alpha: 0.7),
        ),
      ),
      child: Row(
        children: [
          ProfileAvatar(
            displayName: displayName,
            photoPath: effectivePhotoPath,
            previewBytes: pendingBytes,
            radius: 26,
            backgroundColor: colorScheme.primaryContainer,
            foregroundColor: colorScheme.onPrimaryContainer,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  pendingBytes != null
                      ? 'New photo ready (resized to 400×500 JPEG on save)'
                      : markedForRemoval
                      ? 'Photo will be removed when saved'
                      : _hasEffectivePhoto
                      ? 'Uploaded • Admin only'
                      : 'Optional • JPG, PNG, or WEBP',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    OnlineActionGuard.builder(
                      builder: (context, isOnline) => OutlinedButton.icon(
                        onPressed: (isBusy || !isOnline) ? null : onPick,
                        icon: Icon(
                          _hasEffectivePhoto
                              ? Icons.photo_camera_outlined
                              : Icons.add_a_photo_outlined,
                          size: 16,
                        ),
                        label: Text(_hasEffectivePhoto ? 'Replace' : 'Upload'),
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                    ),
                    if (_hasEffectivePhoto)
                      OnlineActionGuard.builder(
                        builder: (context, isOnline) => TextButton.icon(
                          onPressed: (isBusy || !isOnline) ? null : onRemove,
                          icon: Icon(
                            Icons.delete_outline_rounded,
                            size: 16,
                            color: colorScheme.error,
                          ),
                          label: Text(
                            'Remove',
                            style: TextStyle(color: colorScheme.error),
                          ),
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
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
    );
  }
}

/// Helper to pick an image and gracefully report any error via snackbar.
Future<Uint8List?> pickProfilePhotoWithFeedback(BuildContext context) async {
  try {
    return await ProfilePhotoService.pickImageBytes();
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not open image picker: $e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
    return null;
  }
}
