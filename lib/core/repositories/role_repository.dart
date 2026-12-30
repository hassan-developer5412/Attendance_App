import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/errors/offline_write_exception.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/repositories/permission_repository.dart';
import 'package:attendance_app/core/repositories/sync_queue_repository.dart';
import 'package:attendance_app/core/repositories/user_role_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/services/sync_service.dart';
import 'package:attendance_app/core/utils/uuid_utils.dart';

/// Thrown when attempting to delete a built-in/system role.
class ProtectedRoleException implements Exception {
  ProtectedRoleException(this.role)
      : message =
            'Cannot delete built-in system role "${role.name}" (${role.code}).';

  final Role role;
  final String message;

  @override
  String toString() => 'ProtectedRoleException: $message';
}

/// Thrown when attempting to delete a role that still has users assigned.
class RoleInUseException implements Exception {
  RoleInUseException({
    required this.role,
    required this.assignedUserCount,
  }) : message =
            'Cannot delete role "${role.name}" because $assignedUserCount '
            '${assignedUserCount == 1 ? 'user is' : 'users are'} still '
            'assigned to it. Please reassign '
            '${assignedUserCount == 1 ? 'this user' : 'these users'} first.';

  final Role role;
  final int assignedUserCount;
  final String message;

  @override
  String toString() => 'RoleInUseException: $message';
}

/// CRUD operations for the `roles` catalogue and `role_permissions` grants.
///
/// Writes are mirrored into the in-memory [PermissionService] cache so
/// `hasPermission` reflects grants immediately without a restart.
class RoleRepository {
  RoleRepository({
    DatabaseHelper? dbHelper,
    UserRoleRepository? userRoleRepository,
    PermissionRepository? permissionRepository,
    SyncQueueRepository? syncQueueRepository,
  })  : _dbHelper = dbHelper ?? DatabaseHelper.instance,
        _userRoleRepository = userRoleRepository ??
            UserRoleRepository(dbHelper: dbHelper ?? DatabaseHelper.instance),
        _permissionRepository = permissionRepository ??
            PermissionRepository(dbHelper: dbHelper ?? DatabaseHelper.instance),
        _syncQueueRepository = syncQueueRepository ??
            SyncQueueRepository(dbHelper: dbHelper ?? DatabaseHelper.instance);

  final DatabaseHelper _dbHelper;
  final UserRoleRepository _userRoleRepository;
  final PermissionRepository _permissionRepository;
  final SyncQueueRepository _syncQueueRepository;

  /// Throws [PermissionDeniedException] unless the current user can manage
  /// roles. Fail-closed: unauthenticated or suspended users are denied.
  void _requireRoleManage() {
    if (!PermissionService.instance.canManageRoles()) {
      throw PermissionDeniedException(PermissionCodes.userManageRoles);
    }
  }

  /// Throws [PermissionDeniedException] when a non-`super_admin` attempts to
  /// mutate the `super_admin` role definition or its permission grants.
  Future<void> _requireSuperAdminForRole(
    String roleId, {
    String? roleCode,
  }) async {
    if (PermissionService.instance.isSyncBypassActive ||
        PermissionService.instance.isSuperAdmin()) {
      return;
    }
    if (roleCode == UserRole.superAdmin.code) {
      throw PermissionDeniedException(
        'super_admin.protected',
        userId: PermissionService.instance.currentUserId,
      );
    }
    final cached = PermissionService.instance.roleById(roleId);
    if (cached != null && cached.code == UserRole.superAdmin.code) {
      throw PermissionDeniedException(
        'super_admin.protected',
        userId: PermissionService.instance.currentUserId,
      );
    }
    final existing = await getById(roleId);
    if (existing != null && existing.code == UserRole.superAdmin.code) {
      throw PermissionDeniedException(
        'super_admin.protected',
        userId: PermissionService.instance.currentUserId,
      );
    }
  }

  /// All roles, optionally including soft-deleted ones.
  Future<List<Role>> getAll({bool includeDeleted = false}) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'roles',
      where: includeDeleted ? null : 'is_deleted = 0',
      orderBy: 'name ASC',
    );
    return rows.map(Role.fromMap).toList();
  }

  /// Finds a role by its primary key [id].
  Future<Role?> getById(String id) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'roles',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return Role.fromMap(rows.first);
  }

  /// Finds a role by its unique [code].
  Future<Role?> getByCode(String code) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'roles',
      where: 'code = ?',
      whereArgs: [code],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return Role.fromMap(rows.first);
  }

  /// Inserts a new role into the catalogue and mirrors to cache.
  Future<String> insert({
    required String name,
    required String code,
    String description = '',
    bool isCustom = true,
    bool isInstituteWide = false,
    String instituteId = AppConstants.defaultInstituteId,
  }) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    _requireRoleManage();
    final db = await _dbHelper.database;
    final id = UuidUtils.generate();
    final now = DateTime.now().toUtc().toIso8601String();

    final role = Role(
      id: id,
      name: name,
      code: code,
      description: description,
      isCustom: isCustom,
      isInstituteWide: isInstituteWide,
      instituteId: instituteId,
    );

    await db.insert('roles', {
      'id': id,
      'name': name,
      'code': code,
      'description': description,
      'is_custom': isCustom ? 1 : 0,
      'is_institute_wide': isInstituteWide ? 1 : 0,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'PENDING',
      'is_deleted': 0,
      'is_synced': 0,
      'institute_id': instituteId,
    });

    SyncService.instance.schedulePush(
      'roles',
      idColumn: 'id',
      idValue: id,
    );

    final currentRoles = PermissionService.instance.roles.toList();
    currentRoles.add(role);
    PermissionService.instance.loadRoles(currentRoles);

    return id;
  }

  /// Updates an existing role's details.
  Future<void> update(Role role) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    _requireRoleManage();
    await _requireSuperAdminForRole(role.id, roleCode: role.code);
    final db = await _dbHelper.database;
    final now = DateTime.now().toUtc().toIso8601String();

    await db.update(
      'roles',
      {
        'name': role.name,
        'description': role.description,
        'is_institute_wide': role.isInstituteWide ? 1 : 0,
        'updated_at': now,
        'sync_status': 'PENDING',
        'is_synced': 0,
      },
      where: 'id = ?',
      whereArgs: [role.id],
    );

    SyncService.instance.schedulePush(
      'roles',
      idColumn: 'id',
      idValue: role.id,
    );

    final allRoles = await getAll();
    PermissionService.instance.loadRoles(allRoles);
  }

  /// Validates that [id] exists, is a custom (non-system) role, and has no
  /// users currently assigned to it. Returns the validated [Role].
  Future<Role> _validateDeletable(String id) async {
    final role = await getById(id);
    if (role == null) {
      throw StateError('Role not found: $id');
    }
    if (!role.isCustom || role.isPredefined) {
      throw ProtectedRoleException(role);
    }
    final assignedCount = await _userRoleRepository.countUsersForRole(id);
    if (assignedCount > 0) {
      throw RoleInUseException(role: role, assignedUserCount: assignedCount);
    }
    return role;
  }

  /// Safely deletes a custom role by [id] when no users are assigned to it.
  ///
  /// 1. Blocks deletion of built-in/system roles ([ProtectedRoleException]).
  /// 2. Blocks deletion if any users are still assigned ([RoleInUseException]).
  /// 3. Deletes all permission grants for the role via [PermissionRepository],
  ///    deletes the role record from local SQLite, refreshes the in-memory
  ///    [PermissionService] cache, and enqueues the delete operations into
  ///    [SyncQueueRepository] for Supabase sync.
  Future<void> deleteRole(String id) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    _requireRoleManage();
    final role = await _validateDeletable(id);

    final deletedPermissionCodes =
        await _permissionRepository.deleteGrantsForRole(id);

    final db = await _dbHelper.database;
    final now = DateTime.now().toUtc().toIso8601String();

    await db.delete(
      'roles',
      where: 'id = ?',
      whereArgs: [id],
    );

    for (final permissionCode in deletedPermissionCodes) {
      final perm = await _permissionRepository.getByCode(permissionCode);
      await _syncQueueRepository.enqueueDelete(
        entityType: 'role_permissions',
        entityId: UuidUtils.deterministic(
          'role_permissions',
          '${id}_$permissionCode',
        ),
        payload: {
          'role_id': id,
          'permission_code': permissionCode,
          if (perm != null) 'permission_id': perm.id,
          'is_deleted': true,
          'updated_at': now,
        },
      );
    }

    await _syncQueueRepository.enqueueDelete(
      entityType: 'roles',
      entityId: id,
      payload: {
        ...role.toSupabaseJson(),
        'is_deleted': true,
        'updated_at': now,
      },
    );

    final allRoles = await getAll();
    PermissionService.instance.loadRoles(allRoles);
  }

  /// Soft deletes a role by [id].
  Future<void> softDelete(String id) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    _requireRoleManage();
    await _validateDeletable(id);
    final db = await _dbHelper.database;
    final now = DateTime.now().toUtc().toIso8601String();

    await db.update(
      'roles',
      {
        'is_deleted': 1,
        'updated_at': now,
        'sync_status': 'PENDING',
        'is_synced': 0,
      },
      where: 'id = ?',
      whereArgs: [id],
    );

    SyncService.instance.schedulePush(
      'roles',
      idColumn: 'id',
      idValue: id,
    );

    final allRoles = await getAll();
    PermissionService.instance.loadRoles(allRoles);
  }

  // -------------------------------------------------------------------------
  // Role → Permission Grants
  // -------------------------------------------------------------------------

  /// Returns the set of permission codes currently granted to [roleId].
  Future<Set<String>> getPermissionCodesForRole(String roleId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'role_permissions',
      columns: ['permission_code'],
      where: 'role_id = ?',
      whereArgs: [roleId],
    );
    return rows.map((r) => r['permission_code'] as String).toSet();
  }

  /// Grants [permissionCode] to [roleId] and mirrors to cache.
  Future<void> grantPermission(String roleId, String permissionCode) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    _requireRoleManage();
    await _requireSuperAdminForRole(roleId);
    final db = await _dbHelper.database;
    final now = DateTime.now().toUtc().toIso8601String();

    await db.insert(
      'role_permissions',
      {
        'role_id': roleId,
        'permission_code': permissionCode,
        'created_at': now,
      },
    );

    PermissionService.instance.grantPermissionToRole(roleId, permissionCode);
  }

  /// Revokes [permissionCode] from [roleId] and mirrors to cache.
  Future<void> revokePermission(String roleId, String permissionCode) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    _requireRoleManage();
    await _requireSuperAdminForRole(roleId);
    final db = await _dbHelper.database;

    await db.delete(
      'role_permissions',
      where: 'role_id = ? AND permission_code = ?',
      whereArgs: [roleId, permissionCode],
    );

    PermissionService.instance.revokePermissionFromRole(roleId, permissionCode);
  }

  /// Replaces all permissions for [roleId] atomically and mirrors to cache.
  Future<void> replaceRolePermissions(
    String roleId,
    Iterable<String> permissionCodes,
  ) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    _requireRoleManage();
    await _requireSuperAdminForRole(roleId);
    final db = await _dbHelper.database;
    final now = DateTime.now().toUtc().toIso8601String();

    await db.transaction((txn) async {
      await txn.delete(
        'role_permissions',
        where: 'role_id = ?',
        whereArgs: [roleId],
      );

      for (final code in permissionCodes) {
        await txn.insert('role_permissions', {
          'role_id': roleId,
          'permission_code': code,
          'created_at': now,
        });
      }
    });

    final currentGrants = <String, Set<String>>{};
    for (final role in PermissionService.instance.roles) {
      if (role.id == roleId) {
        currentGrants[role.id] = permissionCodes.toSet();
      } else {
        currentGrants[role.id] = await getPermissionCodesForRole(role.id);
      }
    }
    PermissionService.instance.loadRolePermissions(currentGrants);
  }
}
