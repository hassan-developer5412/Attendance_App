import 'package:sqflite/sqflite.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/errors/offline_write_exception.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/models/user_role.dart';
import 'package:attendance_app/core/repositories/role_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/services/sync_service.dart';
import 'package:attendance_app/core/utils/uuid_utils.dart';

/// Assigns and revokes user↔role assignments plus user→department scopes.
///
/// Writes are mirrored into the in-memory [PermissionService] cache so
/// `hasPermission` reflects assignments immediately without a restart.
class UserRoleRepository {
  UserRoleRepository({DatabaseHelper? dbHelper})
    : _dbHelper = dbHelper ?? DatabaseHelper.instance;

  final DatabaseHelper _dbHelper;

  /// Throws [PermissionDeniedException] unless the current user can manage
  /// roles. Fail-closed: unauthenticated or suspended users are denied.
  void _requireRoleManage() {
    if (!PermissionService.instance.canManageRoles()) {
      throw PermissionDeniedException(PermissionCodes.userManageRoles);
    }
  }

  bool get _isCallerSuperAdmin =>
      PermissionService.instance.isSyncBypassActive ||
      PermissionService.instance.isSuperAdmin();

  /// Returns `true` when [roleId] refers to the `super_admin` role in either
  /// the in-memory cache or the database.
  Future<bool> _isSuperAdminRole(DatabaseExecutor db, String roleId) async {
    final cached = PermissionService.instance.roleById(roleId);
    if (cached != null && cached.code == UserRole.superAdmin.code) {
      return true;
    }
    final rows = await db.query(
      'roles',
      columns: ['code'],
      where: 'id = ?',
      whereArgs: [roleId],
      limit: 1,
    );
    return rows.isNotEmpty && rows.first['code'] == UserRole.superAdmin.code;
  }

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

  Future<void> _requireSuperAdminForAssignment(
    DatabaseExecutor db,
    String userId,
    String roleId,
  ) async {
    if (_isCallerSuperAdmin) return;
    if (await _isSuperAdminRole(db, roleId) ||
        await _userHoldsSuperAdminRole(db, userId)) {
      throw PermissionDeniedException(
        'super_admin.protected',
        userId: PermissionService.instance.currentUserId,
      );
    }
  }

  Future<void> _enforceStudentExclusivity(
    DatabaseExecutor db,
    String userId,
    String roleId,
  ) async {
    final targetRole = await db.query(
      'roles',
      columns: ['code'],
      where: 'id = ?',
      whereArgs: [roleId],
      limit: 1,
    );
    final targetCode = targetRole.isEmpty
        ? null
        : targetRole.first['code'] as String?;
    if (targetCode == null) return;

    final assigned = await db.rawQuery(
      '''
      SELECT r.code
      FROM user_roles ur
      INNER JOIN roles r ON r.id = ur.role_id
      WHERE ur.user_id = ? AND ur.is_deleted = 0 AND r.is_deleted = 0
      ''',
      [userId],
    );
    final codes = assigned
        .map((row) => row['code'] as String?)
        .whereType<String>()
        .toSet();

    final selectingStudent = targetCode == 'student';
    final selectingStaff =
        targetCode == 'admin' || targetCode == 'hod' || targetCode == 'teacher';
    if (selectingStudent &&
        codes.any(
          (code) => code == 'admin' || code == 'hod' || code == 'teacher',
        )) {
      throw StateError('Student accounts cannot be combined with staff roles.');
    }
    if (selectingStaff && codes.contains('student')) {
      throw StateError('Student accounts cannot be combined with staff roles.');
    }
  }

  /// Roles currently assigned to [userId] (as full [Role] objects).
  Future<List<Role>> getRolesForUser(
    String userId, {
    RoleRepository? roleRepository,
  }) async {
    final repo = roleRepository ?? RoleRepository(dbHelper: _dbHelper);
    final assignments = await getAssignmentsForUser(userId);
    final roles = <Role>[];
    for (final assignment in assignments) {
      final role = await repo.getById(assignment.roleId);
      if (role != null && !role.isDeleted) roles.add(role);
    }
    roles.sort((a, b) => a.name.compareTo(b.name));
    return roles;
  }

  /// All assignment rows for [userId].
  Future<List<UserRoleAssignment>> getAssignmentsForUser(String userId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'user_roles',
      where: 'user_id = ? AND is_deleted = 0',
      whereArgs: [userId],
    );
    return rows.map(UserRoleAssignment.fromMap).toList();
  }

  /// Users currently assigned to [roleId].
  Future<List<UserRoleAssignment>> getUsersForRole(String roleId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'user_roles',
      where: 'role_id = ? AND is_deleted = 0',
      whereArgs: [roleId],
    );
    return rows.map(UserRoleAssignment.fromMap).toList();
  }

  /// Returns the number of users currently assigned to [roleId].
  Future<int> countUsersForRole(String roleId) async {
    final db = await _dbHelper.database;
    final rows = await db.rawQuery(
      'SELECT COUNT(*) AS cnt FROM user_roles WHERE role_id = ? AND is_deleted = 0',
      [roleId],
    );
    return (rows.first['cnt'] as int?) ?? 0;
  }

  /// Assigns [roleId] to [userId]. Returns the assignment id.
  ///
  /// Because `user_roles` uses `PRIMARY KEY (user_id, role_id)`, re-assigning a
  /// previously soft-deleted `(user_id, role_id)` reactivates the existing row
  /// (`is_deleted = 0`, fresh `assigned_at`/`updated_at`/`assigned_by`,
  /// `sync_status = 'PENDING'`, `is_synced = 0`) instead of performing a bare
  /// `INSERT` that would throw a constraint error.
  Future<String> assignRoleToUser({
    required String userId,
    required String roleId,
    String? assignedBy,
    String? instituteId,
    DatabaseExecutor? executor,
  }) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    _requireRoleManage();
    final db = executor ?? await _dbHelper.database;
    await _requireSuperAdminForAssignment(db, userId, roleId);
    await _enforceStudentExclusivity(db, userId, roleId);
    final now = DateTime.now().toUtc().toIso8601String();
    final institute = instituteId ?? 'default_institute';

    final existing = await db.query(
      'user_roles',
      where: 'user_id = ? AND role_id = ?',
      whereArgs: [userId, roleId],
      limit: 1,
    );

    String assignmentId;
    if (existing.isNotEmpty) {
      // Reactivate a previously soft-deleted assignment.
      assignmentId = existing.first['id']?.toString() ?? UuidUtils.generate();
      await db.update(
        'user_roles',
        {
          'id': assignmentId,
          'institute_id': institute,
          'assigned_at': now,
          'assigned_by': assignedBy,
          'updated_at': now,
          'sync_status': 'PENDING',
          'is_deleted': 0,
          'is_synced': 0,
        },
        where: 'user_id = ? AND role_id = ?',
        whereArgs: [userId, roleId],
      );
      if (executor == null) {
        SyncService.instance.schedulePush(
          'user_roles',
          idColumn: 'user_id',
          idValue: userId,
        );
      }
    } else {
      assignmentId = UuidUtils.generate();
      await db.insert('user_roles', {
        'id': assignmentId,
        'user_id': userId,
        'role_id': roleId,
        'institute_id': institute,
        'assigned_at': now,
        'assigned_by': assignedBy,
        'sync_status': 'PENDING',
        'is_deleted': 0,
        'is_synced': 0,
      });
      if (executor == null) {
        SyncService.instance.schedulePush(
          'user_roles',
          idColumn: 'user_id',
          idValue: userId,
        );
      }
    }
    if (executor == null) {
      PermissionService.instance.assignRoleToUser(userId, roleId);
    }
    return assignmentId;
  }

  /// Revokes [roleId] from [userId].
  ///
  /// When [executor] is provided (e.g. a [Transaction]), writes run within that
  /// executor's context instead of opening a new database connection.
  Future<void> revokeRoleFromUser(
    String userId,
    String roleId, {
    DatabaseExecutor? executor,
  }) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    _requireRoleManage();

    final db = executor ?? await _dbHelper.database;
    await _requireSuperAdminForAssignment(db, userId, roleId);
    final now = DateTime.now().toUtc().toIso8601String();
    await db.update(
      'user_roles',
      {
        'is_deleted': 1,
        'updated_at': now,
        'sync_status': 'PENDING',
        'is_synced': 0,
      },
      where: 'user_id = ? AND role_id = ? AND is_deleted = 0',
      whereArgs: [userId, roleId],
    );
    if (executor == null) {
      SyncService.instance.schedulePush(
        'user_roles',
        idColumn: 'user_id',
        idValue: userId,
      );
      PermissionService.instance.revokeRoleFromUser(userId, roleId);
    }
  }

  /// Revokes every role from [userId].
  Future<void> revokeAllRolesForUser(String userId) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    _requireRoleManage();

    final db = await _dbHelper.database;
    if (!_isCallerSuperAdmin && await _userHoldsSuperAdminRole(db, userId)) {
      throw PermissionDeniedException(
        'super_admin.protected',
        userId: PermissionService.instance.currentUserId,
      );
    }
    await db.update(
      'user_roles',
      {'is_deleted': 1, 'updated_at': DateTime.now().toUtc().toIso8601String()},
      where: 'user_id = ? AND is_deleted = 0',
      whereArgs: [userId],
    );
    SyncService.instance.schedulePush(
      'user_roles',
      idColumn: 'user_id',
      idValue: userId,
    );
    PermissionService.instance.setUserRoles(userId, <String>{});
  }

  // -----------------------------------------------------------------------
  // User → department scopes (department-scoped roles such as HOD)
  // -----------------------------------------------------------------------

  /// Departments [userId] is scoped to.
  Future<Set<String>> getDepartmentsForUser(String userId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'user_departments',
      where: 'user_id = ? AND is_deleted = 0',
      whereArgs: [userId],
    );
    return rows.map((r) => r['department_id'] as String).toSet();
  }

  /// Replaces the departments [userId] is scoped to with [departmentIds].
  ///
  /// When [executor] is provided (e.g. a [Transaction]), writes run within that
  /// executor's context instead of opening a new database connection.
  Future<void> setUserDepartments({
    required String userId,
    required Iterable<String> departmentIds,
    DatabaseExecutor? executor,
  }) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    _requireRoleManage();
    final ids = Set<String>.from(departmentIds);
    final db = executor ?? await _dbHelper.database;
    final now = DateTime.now().toUtc().toIso8601String();
    final existing = await db.query(
      'user_departments',
      where: 'user_id = ?',
      whereArgs: [userId],
    );
    final assignments = <String, Map<String, Object?>>{
      for (final row in existing)
        row['department_id'] as String: row.cast<String, Object?>(),
    };

    final batch = db.batch();
    for (final assignment in assignments.entries) {
      if (!ids.contains(assignment.key) &&
          assignment.value['is_deleted'] != 1) {
        batch.update(
          'user_departments',
          {'is_deleted': 1, 'sync_status': 'PENDING'},
          where: 'user_id = ? AND department_id = ?',
          whereArgs: [userId, assignment.key],
        );
      }
    }
    for (final departmentId in ids) {
      final assignment = assignments[departmentId];
      if (assignment == null) {
        batch.insert('user_departments', {
          'id': UuidUtils.generate(),
          'user_id': userId,
          'department_id': departmentId,
          'created_at': now,
          'sync_status': 'PENDING',
          'is_deleted': 0,
        });
      } else {
        batch.update(
          'user_departments',
          {'created_at': now, 'sync_status': 'PENDING', 'is_deleted': 0},
          where: 'user_id = ? AND department_id = ?',
          whereArgs: [userId, departmentId],
        );
      }
    }
    await batch.commit(noResult: true);
    if (executor == null) {
      SyncService.instance.schedulePush(
        'user_departments',
        idColumn: 'user_id',
        idValue: userId,
      );
      PermissionService.instance.setUserDepartments(userId, ids);
    }
  }
}
