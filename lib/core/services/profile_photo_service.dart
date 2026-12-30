import 'dart:io' as io;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide User;

import 'package:attendance_app/core/config/supabase_config.dart';
import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/errors/offline_write_exception.dart';
import 'package:attendance_app/core/services/sync_service.dart';
import 'package:attendance_app/core/state/auth_store.dart';

/// Result returned by [ProfilePhotoService] upload / remove operations.
///
/// Failures return a non-fatal [warning] rather than throwing so account
/// creation flows (like `UnifiedUserDialog`) never roll back when a photo
/// upload fails offline or hits a transient storage error.
class PhotoUploadResult {
  const PhotoUploadResult({
    required this.success,
    this.photoPath,
    this.bytes,
    this.warning,
  });

  final bool success;
  final String? photoPath;
  final Uint8List? bytes;
  final String? warning;
}

typedef PhotoStorageUploader = Future<void> Function(
  String path,
  Uint8List bytes,
  String contentType,
);

typedef PhotoStorageDownloader = Future<Uint8List?> Function(String path);

typedef PhotoStorageRemover = Future<void> Function(String path);

typedef PhotoDbUpdater = Future<void> Function({
  required String table,
  required String id,
  required String? photoPath,
});

typedef PhotoSupabaseUpdater = Future<void> Function({
  required String table,
  required String id,
  required String? photoPath,
  required String updatedAt,
});

/// Manages admin-only profile & student photos backed by the private Supabase
/// Storage bucket `profile-photos`.
///
/// Deterministic storage paths:
/// - Login user: `<institute_id>/users/<user_id>.jpg`
/// - Standalone student (`user_id == null`): `<institute_id>/students/<student_id>.jpg`
///
/// Photos are resized & compressed client-side to ~`400×500` px JPEG (~40–80 KB),
/// cached in memory and (on non-web platforms) in application support storage
/// so avatars and future PDF ID cards share a single offline-ready cache.
class ProfilePhotoService with ChangeNotifier {
  ProfilePhotoService({
    this.uploader,
    this.downloader,
    this.remover,
    this.dbUpdater,
    this.supabaseUpdater,
    this.onDbChanged,
    bool? enableDiskCache,
  }) : _enableDiskCache = enableDiskCache ?? !kIsWeb;

  static ProfilePhotoService instance = ProfilePhotoService();

  static const String bucketName = 'profile-photos';
  static const int targetWidth = 400;
  static const int targetHeight = 500;
  static const int targetJpegQuality = 78;
  static const int maxInputBytes = 10 * 1024 * 1024; // 10 MB safety cap

  final PhotoStorageUploader? uploader;
  final PhotoStorageDownloader? downloader;
  final PhotoStorageRemover? remover;
  final PhotoDbUpdater? dbUpdater;
  final PhotoSupabaseUpdater? supabaseUpdater;
  final Future<void> Function()? onDbChanged;
  final bool _enableDiskCache;

  final Map<String, Uint8List> _memoryCache = <String, Uint8List>{};
  final Set<String> _missingCache = <String>{};

  /// Deterministic storage path for a login user account.
  static String userPhotoPath({
    required String instituteId,
    required String userId,
  }) => '$instituteId/users/$userId.jpg';

  /// Deterministic storage path for a standalone student record.
  static String studentPhotoPath({
    required String instituteId,
    required String studentId,
  }) => '$instituteId/students/$studentId.jpg';

  /// Picks an image file from the device and returns its raw bytes, or `null`
  /// if the user cancels.
  static Future<Uint8List?> pickImageBytes() async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp'],
    );
    if (picked == null) return null;
    final bytes = await picked.readAsBytes();
    if (bytes.isNotEmpty) {
      return bytes;
    }
    if (!kIsWeb && picked.path != null && picked.path!.isNotEmpty) {
      final file = io.File(picked.path!);
      if (await file.exists()) {
        return await file.readAsBytes();
      }
    }
    return null;
  }

  /// Resizes & center-crops [rawBytes] to a portrait JPEG (~`400×500` px)
  /// suitable for avatars and PDF ID cards.
  static Uint8List compressToPortraitJpeg(
    Uint8List rawBytes, {
    int width = targetWidth,
    int height = targetHeight,
    int quality = targetJpegQuality,
  }) {
    final decoded = img.decodeImage(rawBytes);
    if (decoded == null) {
      throw const FormatException('Unsupported or corrupted image file.');
    }

    final oriented = img.bakeOrientation(decoded);

    // Center-crop to match the target aspect ratio before resizing.
    final targetAspect = width / height;
    final srcAspect = oriented.width / oriented.height;
    img.Image cropped;
    if ((srcAspect - targetAspect).abs() > 0.01) {
      if (srcAspect > targetAspect) {
        final cropWidth = (oriented.height * targetAspect).round().clamp(
          1,
          oriented.width,
        );
        final offsetX = ((oriented.width - cropWidth) / 2).round();
        cropped = img.copyCrop(
          oriented,
          x: offsetX,
          y: 0,
          width: cropWidth,
          height: oriented.height,
        );
      } else {
        final cropHeight = (oriented.width / targetAspect).round().clamp(
          1,
          oriented.height,
        );
        final offsetY = ((oriented.height - cropHeight) / 2).round();
        cropped = img.copyCrop(
          oriented,
          x: 0,
          y: offsetY,
          width: oriented.width,
          height: cropHeight,
        );
      }
    } else {
      cropped = oriented;
    }

    final resized = img.copyResize(
      cropped,
      width: width,
      height: height,
      interpolation: img.Interpolation.average,
    );

    final encoded = img.encodeJpg(resized, quality: quality);
    return Uint8List.fromList(encoded);
  }

  /// Returns cached image bytes from memory synchronously when already loaded.
  Uint8List? getCachedBytesSync(String? photoPath) {
    final normalized = _normalizePath(photoPath);
    if (normalized == null) return null;
    return _memoryCache[normalized];
  }

  /// Fetches cached/signed image bytes for [photoPath].
  ///
  /// Order of resolution:
  /// 1. In-memory cache (instant, shared across avatars & PDFs).
  /// 2. Local disk cache on non-web platforms (offline-ready).
  /// 3. Private Supabase Storage bucket `profile-photos` download.
  ///
  /// Returns `null` cleanly when missing, offline, or unauthorized.
  Future<Uint8List?> getPhotoBytes(
    String? photoPath, {
    bool forceRefresh = false,
  }) async {
    final normalized = _normalizePath(photoPath);
    if (normalized == null) return null;

    if (!forceRefresh) {
      final cached = _memoryCache[normalized];
      if (cached != null) return cached;
      if (_missingCache.contains(normalized)) return null;

      if (_enableDiskCache) {
        final diskBytes = await _readFromDisk(normalized);
        if (diskBytes != null && diskBytes.isNotEmpty) {
          _memoryCache[normalized] = diskBytes;
          return diskBytes;
        }
      }
    } else {
      _missingCache.remove(normalized);
    }

    try {
      final bytes = await _downloadFromStorage(normalized);
      if (bytes != null && bytes.isNotEmpty) {
        _memoryCache[normalized] = bytes;
        _missingCache.remove(normalized);
        if (_enableDiskCache) {
          await _writeToDisk(normalized, bytes);
        }
        return bytes;
      }
      return null;
    } catch (e) {
      debugPrint(
        'ProfilePhotoService.getPhotoBytes failed for "$normalized": $e',
      );
      return null;
    }
  }

  /// Compresses and uploads a login user's photo, updates `users.photo_path`,
  /// refreshes the local cache, and notifies listening avatars.
  Future<PhotoUploadResult> uploadUserPhoto({
    required String userId,
    required Uint8List rawBytes,
    String? instituteId,
    AuthStore? authStore,
  }) {
    if (!SyncService.instance.isOnline) {
      return Future.value(
        const PhotoUploadResult(
          success: false,
          warning: OfflineWriteException.defaultMessage,
        ),
      );
    }
    final resolvedInstituteId =
        (instituteId != null && instituteId.trim().isNotEmpty)
        ? instituteId.trim()
        : (SupabaseConfig.instituteId.trim().isNotEmpty
              ? SupabaseConfig.instituteId.trim()
              : AppConstants.defaultInstituteId);
    final path = userPhotoPath(
      instituteId: resolvedInstituteId,
      userId: userId,
    );
    return _uploadPhoto(
      table: 'users',
      id: userId,
      storagePath: path,
      rawBytes: rawBytes,
      authStore: authStore,
    );
  }

  /// Compresses and uploads a standalone student's photo, updates
  /// `students.photo_path`, refreshes the local cache, and notifies avatars.
  Future<PhotoUploadResult> uploadStudentPhoto({
    required String studentId,
    required Uint8List rawBytes,
    String? instituteId,
  }) {
    if (!SyncService.instance.isOnline) {
      return Future.value(
        const PhotoUploadResult(
          success: false,
          warning: OfflineWriteException.defaultMessage,
        ),
      );
    }
    final resolvedInstituteId =
        (instituteId != null && instituteId.trim().isNotEmpty)
        ? instituteId.trim()
        : (SupabaseConfig.instituteId.trim().isNotEmpty
              ? SupabaseConfig.instituteId.trim()
              : AppConstants.defaultInstituteId);
    final path = studentPhotoPath(
      instituteId: resolvedInstituteId,
      studentId: studentId,
    );
    return _uploadPhoto(
      table: 'students',
      id: studentId,
      storagePath: path,
      rawBytes: rawBytes,
    );
  }

  /// Removes a login user's photo from Storage (best-effort), clears
  /// `users.photo_path`, evicts the cache, and notifies avatars.
  Future<PhotoUploadResult> removeUserPhoto({
    required String userId,
    String? photoPath,
    AuthStore? authStore,
  }) {
    if (!SyncService.instance.isOnline) {
      return Future.value(
        const PhotoUploadResult(
          success: false,
          warning: OfflineWriteException.defaultMessage,
        ),
      );
    }
    return _removePhoto(
      table: 'users',
      id: userId,
      photoPath: photoPath,
      authStore: authStore,
    );
  }

  /// Removes a student's photo from Storage (best-effort), clears
  /// `students.photo_path`, evicts the cache, and notifies avatars.
  Future<PhotoUploadResult> removeStudentPhoto({
    required String studentId,
    String? photoPath,
  }) {
    if (!SyncService.instance.isOnline) {
      return Future.value(
        const PhotoUploadResult(
          success: false,
          warning: OfflineWriteException.defaultMessage,
        ),
      );
    }
    return _removePhoto(table: 'students', id: studentId, photoPath: photoPath);
  }

  /// Evicts [photoPath] (or all entries if null) from memory and disk caches.
  Future<void> clearCache({String? photoPath}) async {
    if (photoPath == null) {
      _memoryCache.clear();
      _missingCache.clear();
      if (_enableDiskCache) {
        try {
          final dir = await _cacheDirectory();
          if (dir != null && await dir.exists()) {
            await dir.delete(recursive: true);
          }
        } catch (_) {}
      }
      notifyListeners();
      return;
    }

    final normalized = _normalizePath(photoPath);
    if (normalized == null) return;
    _memoryCache.remove(normalized);
    _missingCache.remove(normalized);
    if (_enableDiskCache) {
      await _deleteFromDisk(normalized);
    }
    notifyListeners();
  }

  Future<PhotoUploadResult> _uploadPhoto({
    required String table,
    required String id,
    required String storagePath,
    required Uint8List rawBytes,
    AuthStore? authStore,
  }) async {
    if (rawBytes.isEmpty) {
      return const PhotoUploadResult(
        success: false,
        warning: 'Selected image file is empty.',
      );
    }
    if (rawBytes.lengthInBytes > maxInputBytes) {
      return const PhotoUploadResult(
        success: false,
        warning: 'Image is too large. Please choose a file under 10 MB.',
      );
    }

    Uint8List jpegBytes;
    try {
      jpegBytes = rawBytes.lengthInBytes > 50 * 1024
          ? await compute(_compressWorker, rawBytes)
          : compressToPortraitJpeg(rawBytes);
    } catch (e) {
      return PhotoUploadResult(
        success: false,
        warning: 'Could not process image: $e',
      );
    }

    try {
      await _uploadToStorage(storagePath, jpegBytes, 'image/jpeg');
    } catch (e) {
      debugPrint('ProfilePhotoService upload failed for "$storagePath": $e');
      return PhotoUploadResult(
        success: false,
        warning: 'Photo upload failed. You can retry later.',
      );
    }

    try {
      await _updateDatabasePhotoPath(
        table: table,
        id: id,
        photoPath: storagePath,
      );
    } catch (e) {
      debugPrint('ProfilePhotoService DB update failed for $table/$id: $e');
      return PhotoUploadResult(
        success: false,
        photoPath: storagePath,
        bytes: jpegBytes,
        warning: 'Photo uploaded, but saving its reference failed: $e',
      );
    }

    if (table == 'users' && authStore?.currentUser?.id == id) {
      authStore!.updateCurrentUserPhotoPath(storagePath);
    }
    _memoryCache[storagePath] = jpegBytes;
    _missingCache.remove(storagePath);
    if (_enableDiskCache) {
      await _writeToDisk(storagePath, jpegBytes);
    }
    notifyListeners();

    return PhotoUploadResult(
      success: true,
      photoPath: storagePath,
      bytes: jpegBytes,
    );
  }

  Future<PhotoUploadResult> _removePhoto({
    required String table,
    required String id,
    String? photoPath,
    AuthStore? authStore,
  }) async {
    final normalized = _normalizePath(photoPath);
    String? warning;

    if (normalized != null) {
      try {
        await _removeFromStorage(normalized);
      } catch (e) {
        debugPrint('ProfilePhotoService remove failed for "$normalized": $e');
        warning = 'Photo cleared locally, but remote cleanup failed.';
      }
    }

    try {
      await _updateDatabasePhotoPath(table: table, id: id, photoPath: null);
    } catch (e) {
      debugPrint('ProfilePhotoService DB clear failed for $table/$id: $e');
      return PhotoUploadResult(
        success: false,
        warning: 'Failed to remove photo reference.',
      );
    }

    if (normalized != null) {
      _memoryCache.remove(normalized);
      _missingCache.add(normalized);
      if (_enableDiskCache) {
        await _deleteFromDisk(normalized);
      }
    }
    if (table == 'users' && authStore?.currentUser?.id == id) {
      authStore!.updateCurrentUserPhotoPath(null);
    }
    notifyListeners();
    return PhotoUploadResult(success: true, photoPath: null, warning: warning);
  }

  Future<void> _uploadToStorage(
    String path,
    Uint8List bytes,
    String contentType,
  ) async {
    if (uploader != null) {
      return uploader!(path, bytes, contentType);
    }
    if (!SupabaseConfig.isReady ||
        Supabase.instance.client.auth.currentUser == null) {
      throw StateError('Not connected to Supabase.');
    }
    await Supabase.instance.client.storage
        .from(bucketName)
        .uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(
            upsert: true,
            contentType: contentType,
            cacheControl: '300',
          ),
        );
  }

  Future<Uint8List?> _downloadFromStorage(String path) async {
    if (downloader != null) {
      return downloader!(path);
    }
    if (!SupabaseConfig.isReady ||
        Supabase.instance.client.auth.currentUser == null) {
      return null;
    }
    final bytes = await Supabase.instance.client.storage
        .from(bucketName)
        .download(path);
    return bytes;
  }

  Future<void> _removeFromStorage(String path) async {
    if (remover != null) {
      return remover!(path);
    }
    if (!SupabaseConfig.isReady ||
        Supabase.instance.client.auth.currentUser == null) {
      return;
    }
    await Supabase.instance.client.storage.from(bucketName).remove(<String>[
      path,
    ]);
  }

  Future<void> _updateDatabasePhotoPath({
    required String table,
    required String id,
    required String? photoPath,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await _updateSupabasePhotoPath(
      table: table,
      id: id,
      photoPath: photoPath,
      updatedAt: now,
    );

    if (dbUpdater != null) {
      await dbUpdater!(table: table, id: id, photoPath: photoPath);
    } else {
      final db = await DatabaseHelper.instance.database;
      await db.update(
        table,
        <String, Object?>{
          'photo_path': photoPath,
          'updated_at': now,
          'sync_status': SyncStatus.synced.value,
          'is_synced': 1,
        },
        where: 'id = ?',
        whereArgs: <Object?>[id],
        conflictAlgorithm: ConflictAlgorithm.abort,
      );
    }
    if (onDbChanged != null) {
      await onDbChanged!();
    }
  }

  Future<void> _updateSupabasePhotoPath({
    required String table,
    required String id,
    required String? photoPath,
    required String updatedAt,
  }) async {
    if (supabaseUpdater != null) {
      return supabaseUpdater!(
        table: table,
        id: id,
        photoPath: photoPath,
        updatedAt: updatedAt,
      );
    }
    if (!SupabaseConfig.isReady ||
        Supabase.instance.client.auth.currentUser == null) {
      throw StateError('Not connected to Supabase.');
    }
    await Supabase.instance.client
        .from(table)
        .update(<String, Object?>{
          'photo_path': photoPath,
          'updated_at': updatedAt,
        })
        .eq('id', id);
  }

  static String? _normalizePath(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  String _diskFileName(String storagePath) {
    return storagePath
        .replaceAll('\\', '__')
        .replaceAll('/', '__')
        .replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
  }

  Future<io.Directory?> _cacheDirectory() async {
    if (!_enableDiskCache) return null;
    try {
      final base = await getApplicationSupportDirectory();
      final dir = io.Directory(p.join(base.path, 'profile_photos'));
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      return dir;
    } catch (_) {
      return null;
    }
  }

  Future<Uint8List?> _readFromDisk(String storagePath) async {
    try {
      final dir = await _cacheDirectory();
      if (dir == null) return null;
      final file = io.File(p.join(dir.path, _diskFileName(storagePath)));
      if (!await file.exists()) return null;
      return await file.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeToDisk(String storagePath, Uint8List bytes) async {
    try {
      final dir = await _cacheDirectory();
      if (dir == null) return;
      final file = io.File(p.join(dir.path, _diskFileName(storagePath)));
      await file.writeAsBytes(bytes, flush: true);
    } catch (_) {}
  }

  Future<void> _deleteFromDisk(String storagePath) async {
    try {
      final dir = await _cacheDirectory();
      if (dir == null) return;
      final file = io.File(p.join(dir.path, _diskFileName(storagePath)));
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }
}

Uint8List _compressWorker(Uint8List rawBytes) =>
    ProfilePhotoService.compressToPortraitJpeg(rawBytes);
