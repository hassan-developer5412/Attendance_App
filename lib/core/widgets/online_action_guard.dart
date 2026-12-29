import 'package:material_ui/material_ui.dart';

import 'package:attendance_app/core/errors/offline_write_exception.dart';
import 'package:attendance_app/core/services/sync_service.dart';

/// Disables non-attendance write actions (Add / Edit / Delete / Publish /
/// Upload) while [SyncService.instance.isOnline] is `false`.
///
/// Modeled after [PermissionGuard], this widget listens reactively to
/// [SyncService.instance] so buttons re-enable automatically when connectivity
/// returns.
///
/// Prefer the [builder] form when wrapping buttons so `onPressed: null` is
/// passed natively (preserving Material disabled button semantics):
///
/// ```dart
/// OnlineActionGuard.builder(
///   builder: (context, isOnline) => FilledButton.icon(
///     onPressed: isOnline ? _onAdd : null,
///     icon: const Icon(Icons.add),
///     label: const Text('Add'),
///   ),
/// )
/// ```
///
/// Or wrap an existing widget directly:
///
/// ```dart
/// OnlineActionGuard(
///   child: FilledButton(
///     onPressed: _onAdd,
///     child: const Text('Add'),
///   ),
/// )
/// ```
class OnlineActionGuard extends StatelessWidget {
  const OnlineActionGuard({
    super.key,
    required Widget this.child,
    this.tooltip = offlineTooltipMessage,
  }) : builder = null;

  const OnlineActionGuard.builder({
    super.key,
    required Widget Function(BuildContext context, bool isOnline) this.builder,
    this.tooltip = offlineTooltipMessage,
  }) : child = null;

  /// Default tooltip shown when an action is disabled due to being offline.
  static const String offlineTooltipMessage =
      'No internet connection — connect to make changes';

  /// Disabled opacity applied to muted controls when offline.
  static const double disabledOpacity = 0.45;

  /// Child widget rendered normally online and disabled/muted offline.
  final Widget? child;

  /// Builder invoked with the live `isOnline` flag.
  final Widget Function(BuildContext context, bool isOnline)? builder;

  /// Tooltip displayed when offline.
  final String tooltip;

  /// Re-checks connectivity inside already-open dialog Save / Submit handlers.
  ///
  /// When offline, displays a clear [SnackBar] and returns `false` so callers
  /// can abort before invoking a repository mutation.
  static bool ensureOnline(
    BuildContext context, {
    String message = OfflineWriteException.defaultMessage,
  }) {
    if (SyncService.instance.isOnline) return true;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
      ),
    );
    return false;
  }

  /// Displays a clean offline error [SnackBar] when catching
  /// [OfflineWriteException].
  static void showOfflineSnackBar(
    BuildContext context, [
    String message = OfflineWriteException.defaultMessage,
  ]) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  static const ColorFilter _greyscaleFilter = ColorFilter.matrix(<double>[
    0.2126, 0.7152, 0.0722, 0, 0,
    0.2126, 0.7152, 0.0722, 0, 0,
    0.2126, 0.7152, 0.0722, 0, 0,
    0,      0,      0,      1, 0,
  ]);

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: SyncService.instance,
      builder: (context, _) {
        final isOnline = SyncService.instance.isOnline;
        final built = builder != null ? builder!(context, isOnline) : child!;

        if (isOnline) {
          return built;
        }

        return Tooltip(
          message: tooltip,
          child: AbsorbPointer(
            absorbing: true,
            child: ColorFiltered(
              colorFilter: _greyscaleFilter,
              child: Opacity(
                opacity: disabledOpacity,
                child: built,
              ),
            ),
          ),
        );
      },
    );
  }
}
