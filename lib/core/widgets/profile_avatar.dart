import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'package:attendance_app/core/services/profile_photo_service.dart';
import 'package:attendance_app/core/services/sync_service.dart';

/// Circular avatar backed by [ProfilePhotoService] with automatic fallback to
/// an initials circle whenever [photoPath] is missing, loading, or offline.
class ProfileAvatar extends StatefulWidget {
  const ProfileAvatar({
    super.key,
    required this.displayName,
    this.photoPath,
    this.previewBytes,
    this.radius = 20,
    this.backgroundColor,
    this.foregroundColor,
    this.initialsStyle,
    this.photoService,
  });

  /// Display name used to derive the fallback initial (e.g. `H` for `Hassan`).
  final String displayName;

  /// Storage path inside the private `profile-photos` bucket (nullable).
  final String? photoPath;

  /// Optional in-memory bytes to display immediately (e.g. picker preview).
  final Uint8List? previewBytes;

  /// Circle radius passed to [CircleAvatar].
  final double radius;

  /// Background color for the fallback initials circle.
  final Color? backgroundColor;

  /// Foreground text color for the fallback initials circle.
  final Color? foregroundColor;

  /// Optional text style override for the fallback initial.
  final TextStyle? initialsStyle;

  /// Optional service override (primarily for tests).
  final ProfilePhotoService? photoService;

  @override
  State<ProfileAvatar> createState() => _ProfileAvatarState();
}

class _ProfileAvatarState extends State<ProfileAvatar> {
  Uint8List? _bytes;
  String? _loadedPath;
  String? _loadingPath;
  bool _wasOnline = SyncService.instance.isOnline;

  ProfilePhotoService get _service =>
      widget.photoService ?? ProfilePhotoService.instance;

  @override
  void initState() {
    super.initState();
    _service.addListener(_onServiceChanged);
    SyncService.instance.addListener(_onSyncServiceChanged);
    _resolveBytes();
  }

  @override
  void didUpdateWidget(covariant ProfileAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.photoService != widget.photoService) {
      (oldWidget.photoService ?? ProfilePhotoService.instance)
          .removeListener(_onServiceChanged);
      _service.addListener(_onServiceChanged);
    }
    _resolveBytes();
  }

  @override
  void dispose() {
    _service.removeListener(_onServiceChanged);
    SyncService.instance.removeListener(_onSyncServiceChanged);
    super.dispose();
  }

  void _onServiceChanged() {
    _resolveBytes();
  }

  void _onSyncServiceChanged() {
    final isOnline = SyncService.instance.isOnline;
    final becameOnline = !_wasOnline && isOnline;
    _wasOnline = isOnline;
    if (becameOnline) _resolveBytes();
  }

  void _resolveBytes() {
    if (widget.previewBytes != null) {
      _bytes = widget.previewBytes;
      _loadedPath = null;
      return;
    }

    final path = widget.photoPath?.trim();
    if (path == null || path.isEmpty) {
      if (_bytes != null || _loadedPath != null) {
        if (mounted) {
          setState(() {
            _bytes = null;
            _loadedPath = null;
          });
        } else {
          _bytes = null;
          _loadedPath = null;
        }
      }
      return;
    }

    final syncBytes = _service.getCachedBytesSync(path);
    if (syncBytes != null) {
      if (_bytes != syncBytes || _loadedPath != path) {
        if (mounted) {
          setState(() {
            _bytes = syncBytes;
            _loadedPath = path;
          });
        } else {
          _bytes = syncBytes;
          _loadedPath = path;
        }
      }
      return;
    }

    if (_loadingPath == path || _loadedPath == path) return;
    _loadingPath = path;
    _service.getPhotoBytes(path).then((fetched) {
      if (_loadingPath == path) _loadingPath = null;
      if (!mounted || widget.previewBytes != null) return;
      if (widget.photoPath?.trim() != path) return;
      if (fetched != null && fetched.isNotEmpty) {
        _loadedPath = path;
      }
      if (fetched != _bytes) {
        setState(() {
          _bytes = fetched;
        });
      }
    });
  }

  String get _initial {
    final trimmed = widget.displayName.trim();
    if (trimmed.isEmpty) return 'U';
    return trimmed[0].toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final bgColor = widget.backgroundColor ?? colorScheme.primaryContainer;
    final fgColor = widget.foregroundColor ?? colorScheme.onPrimaryContainer;
    final effectiveBytes = widget.previewBytes ?? _bytes;

    if (effectiveBytes != null && effectiveBytes.isNotEmpty) {
      return CircleAvatar(
        radius: widget.radius,
        backgroundColor: bgColor,
        backgroundImage: MemoryImage(effectiveBytes),
      );
    }

    return CircleAvatar(
      radius: widget.radius,
      backgroundColor: bgColor,
      child: Text(
        _initial,
        style: widget.initialsStyle ??
            TextStyle(
              color: fgColor,
              fontWeight: FontWeight.bold,
              fontSize: widget.radius * 0.85,
            ),
      ),
    );
  }
}
