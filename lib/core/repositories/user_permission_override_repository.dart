import 'package:sqflite/sqflite.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/errors/offline_write_exception.dart';
import 'package:attendance_app/core/models/user_permission_override.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/services/sync_service.dart';

/// Per-user permission overrides (`grant` / `revoke`) layered on top of the
/// core RBAC roles.
///
/// Writes are guarded by `user.manage_roles` and are mirrored into the
/// in-memory [PermissionService] cache so `hasPermission` reflects overrides
/// immediately without a restart.
class UserPermissionOverrideRepository {
  UserPermissionOverrideRepository({DatabaseHelper? dbHelper})
    : _dbHelper = dbHelper ?? DatabaseHelper.instance;

  final DatabaseHelper _dbHelper;

  /// Throws [PermissionDeniedException] unless the current user can manage
  /// roles. Fail-closed: unauthenticated or suspended users are denied.
  void _requireOverrideManage() {
    if (!PermissionService.instance.canManageRoles()) {
      throw PermissionDeniedException(PermissionCodes.userManageRoles);
    }
  }

  bool get _isCallerSuperAdmin =>
      PermissionService.instance.isSyncBypassActive ||
      PermissionService.instance.isSuperAdmin();

  /// Returns `true` when [userId] currently holds an active `super_admin`
  /// assignment in `user_roles`.
  Future<bool> _userHoldsSuperAdminRole(
    DatabaseExecutor db,
    String userId,
  ) async {
    final rows = await db.rawQuery(
      '''
      SELECT 1
      FROM user_roles ur
      INNER JOIN roles r ON r.id = ur.role_id
      WHERE ur.user_id = ?
        AND ur.is_deleted = 0
        AND r.is_deleted = 0
        AND r.code = ?
      LIMIT 1
      ''',
      [userId, UserRole.superAdmin.code],
    );
    return rows.isNotEmpty;
  }

  /// Returns the active role codes assigned to [userId].
  Future<Set<String>> _activeRoleCodesForUser(
    DatabaseExecutor db,
    String userId,
  ) async {
    final assignments = await db.query(
      'user_roles',
      where: 'user_id = ? AND is_deleted = 0',
      whereArgs: [userId],
    );
    final roleIds = assignments
        .map((r) => r['role_id'] as String?)
        .whereType<String>()
        .toSet();
    if (roleIds.isEmpty) return <String>{};
    final placeholders = List.filled(roleIds.length, '?').join(',');
    final rows = await db.query(
      'roles',
      columns: ['code'],
      where: 'id IN ($placeholders) AND is_deleted = 0',
      whereArgs: roleIds.toList(),
    );
    return rows.map((r) => r['code'] as String?).whereType<String>().toSet();
  }

  /// Whether [userId] is an Owner (`super_admin`).
  Future<bool> _isOwner(DatabaseExecutor db, String userId) async =>
      _userHoldsSuperAdminRole(db, userId);

  /// Whether [userId] is a pure `student` — the only active role is `student`
  /// (no staff or `super_admin` role).
  Future<bool> _isPureStudent(DatabaseExecutor db, String userId) async {
    final codes = await _activeRoleCodesForUser(db, userId);
    return codes.contains(UserRole.student.code) && codes.length == 1;
  }

  // -------------------------------------------------------------------------
  // Reads
  // -------------------------------------------------------------------------

  /// Active (non-deleted) permission overrides for [userId].
  Future<List<UserPermissionOverride>> getForUser(String userId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'user_permission_overrides',
      where: 'user_id = ? AND is_deleted = 0',
      whereArgs: [userId],
      orderBy: 'permission_code ASC',
    );
    return rows.map(UserPermissionOverride.fromMap).toList();
  }

  /// All active overrides grouped by user id (only users that have at least
  /// one override). Used for the `Custom Access` badge and filter.
  Future<Map<String, List<UserPermissionOverride>>>
  getAllActiveOverridesByUser() async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'user_permission_overrides',
      where: 'is_deleted = 0',
      orderBy: 'user_id ASC, permission_code ASC',
    );
    final grouped = <String, List<UserPermissionOverride>>{};
    for (final row in rows) {
      final override = UserPermissionOverride.fromMap(row);
      grouped.putIfAbsent(override.userId, () => <UserPermissionOverride>[]);
      grouped[override.userId]!.add(override);
    }
    return grouped;
  }

  // -------------------------------------------------------------------------
  // Writes
  // -------------------------------------------------------------------------

  /// Creates or updates the override for `(userId, permissionCode)`.
  ///
  /// A previously soft-deleted composite-PK row is reactivated cleanly
  /// (`is_deleted = 0`, fresh `updated_at`, `sync_status = 'PENDING'`) instead
  /// of throwing a constraint error.
  ///
  /// * Blocks modifying an Owner (`super_admin`) account unless the caller is
  ///   also an Owner.
  /// * Blocks modifying a pure `student` account.
  Future<void> upsertOverride({
    required String userId,
    required String permissionCode,
    required OverrideEffect effect,
    String? updatedBy,
    DatabaseExecutor? executor,
  }) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    _requireOverrideManage();

    final db = executor ?? await _dbHelper.database;
    final now = DateTime.now().toUtc().toIso8601String();
    final instituteId = AppConstants.defaultInstituteId;

    // Guard: never modify an Owner unless the caller is also an Owner.
    final targetIsOwner = await _isOwner(db, userId);
    if (targetIsOwner && !_isCallerSuperAdmin) {
      throw PermissionDeniedException(
        'super_admin.protected',
        userId: PermissionService.instance.currentUserId,
      );
    }

    // Guard: never modify overrides on a pure `student` account.
    if (await _isPureStudent(db, userId)) {
      throw PermissionDeniedException(
        'student.protected',
        userId: PermissionService.instance.currentUserId,
      );
    }

    final existing = await db.query(
      'user_permission_overrides',
      where: 'user_id = ? AND permission_code = ?',
      whereArgs: [userId, permissionCode],
      limit: 1,
    );

    if (existing.isNotEmpty) {
      await db.update(
        'user_permission_overrides',
        {
          'effect': effect.value,
          'updated_by': updatedBy,
          'updated_at': now,
          'sync_status': 'PENDING',
          'is_deleted': 0,
          'is_synced': 0,
        },
        where: 'user_id = ? AND permission_code = ?',
        whereArgs: [userId, permissionCode],
      );
    } else {
      await db.insert('user_permission_overrides', {
        'user_id': userId,
        'permission_code': permissionCode,
        'effect': effect.value,
        'institute_id': instituteId,
        'updated_by': updatedBy,
        'updated_at': now,
        'sync_status': 'PENDING',
        'is_deleted': 0,
        'is_synced': 0,
      });
    }

    if (executor == null) {
      SyncService.instance.schedulePush(
        'user_permission_overrides',
        idColumn: 'user_id',
        idValue: userId,
      );
      PermissionService.instance.setUserPermissionOverrides(
        userId,
        await getForUser(userId),
      );
    }
  }

  /// Soft-deletes a single override and queues it for sync.
  Future<void> clearOverride({
    required String userId,
    required String permissionCode,
    DatabaseExecutor? executor,
  }) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    _requireOverrideManage();

    final db = executor ?? await _dbHelper.database;
    final now = DateTime.now().toUtc().toIso8601String();

    final targetIsOwner = await _isOwner(db, userId);
    if (targetIsOwner && !_isCallerSuperAdmin) {
      throw PermissionDeniedException(
        'super_admin.protected',
        userId: PermissionService.instance.currentUserId,
      );
    }
    if (await _isPureStudent(db, userId)) {
      throw PermissionDeniedException(
        'student.protected',
        userId: PermissionService.instance.currentUserId,
      );
    }

    await db.update(
      'user_permission_overrides',
      {
        'is_deleted': 1,
        'updated_at': now,
        'sync_status': 'PENDING',
        'is_synced': 0,
      },
      where: 'user_id = ? AND permission_code = ? AND is_deleted = 0',
      whereArgs: [userId, permissionCode],
    );

    if (executor == null) {
      SyncService.instance.schedulePush(
        'user_permission_overrides',
        idColumn: 'user_id',
        idValue: userId,
      );
      PermissionService.instance.setUserPermissionOverrides(
        userId,
        await getForUser(userId),
      );
    }
  }

  /// Soft-deletes every active override for [userId] ("Reset to Role Defaults")
  /// and queues the changes for sync.
  Future<void> resetAllForUser(
    String userId, {
    DatabaseExecutor? executor,
  }) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    _requireOverrideManage();

    final db = executor ?? await _dbHelper.database;
    final now = DateTime.now().toUtc().toIso8601String();

    final targetIsOwner = await _isOwner(db, userId);
    if (targetIsOwner && !_isCallerSuperAdmin) {
      throw PermissionDeniedException(
        'super_admin.protected',
        userId: PermissionService.instance.currentUserId,
      );
    }
    if (await _isPureStudent(db, userId)) {
      throw PermissionDeniedException(
        'student.protected',
        userId: PermissionService.instance.currentUserId,
      );
    }

    await db.update(
      'user_permission_overrides',
      {
        'is_deleted': 1,
        'updated_at': now,
        'sync_status': 'PENDING',
        'is_synced': 0,
      },
      where: 'user_id = ? AND is_deleted = 0',
      whereArgs: [userId],
    );

    if (executor == null) {
      SyncService.instance.schedulePush(
        'user_permission_overrides',
        idColumn: 'user_id',
        idValue: userId,
      );
      PermissionService.instance.setUserPermissionOverrides(
        userId,
        await getForUser(userId),
      );
    }
  }
}
