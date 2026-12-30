import 'dart:convert';

import 'package:bcrypt/bcrypt.dart';
import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/errors/offline_write_exception.dart';
import 'package:attendance_app/core/models/user.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/services/sync_service.dart';
import 'package:attendance_app/core/utils/uuid_utils.dart';

/// Outcome of [UserRepository.authenticate].
class AuthenticationResult {
  const AuthenticationResult({
    required this.user,
    this.wasLegacyHash = false,
    this.isSuspended = false,
    this.isLocked = false,
  });

  /// The authenticated user (password hash excluded from the model).
  final User user;

  /// True when the password was verified against a legacy SHA-256 hash that
  /// has since been transparently upgraded to bcrypt.
  final bool wasLegacyHash;

  /// True when the row exists but the account is suspended. Login must be
  /// blocked even if the password is correct.
  final bool isSuspended;

  /// True when the account is temporarily locked after repeated failed
  /// attempts.
  final bool isLocked;
}

class UserRepository {
  UserRepository({DatabaseHelper? dbHelper})
    : _dbHelper = dbHelper ?? DatabaseHelper.instance;

  final DatabaseHelper _dbHelper;

  /// Throws [PermissionDeniedException] unless the current user may create
  /// users. Fail-closed: unauthenticated or suspended users are denied.
  void _requireUserCreate() {
    if (!PermissionService.instance.hasPermission(PermissionCodes.userCreate)) {
      throw PermissionDeniedException(PermissionCodes.userCreate);
    }
  }

  /// Throws [PermissionDeniedException] unless the current user may edit user
  /// profiles. Fail-closed: unauthenticated or suspended users are denied.
  void _requireUserEdit() {
    if (!PermissionService.instance.hasPermission(PermissionCodes.userEdit)) {
      throw PermissionDeniedException(PermissionCodes.userEdit);
    }
  }

  /// Throws [PermissionDeniedException] unless the current user may manage
  /// user roles/suspension. Fail-closed: unauthenticated or suspended users
  /// are denied.
  void _requireUserManageRoles() {
    if (!PermissionService.instance.hasPermission(
      PermissionCodes.userManageRoles,
    )) {
      throw PermissionDeniedException(PermissionCodes.userManageRoles);
    }
  }

  /// Returns `true` when [userId] holds `super_admin` either via the legacy
  /// `users.role` column or an active `user_roles` assignment.
  Future<bool> _isTargetSuperAdmin(DatabaseExecutor db, String userId) async {
    final userRows = await db.query(
      'users',
      columns: ['role'],
      where: 'id = ?',
      whereArgs: [userId],
      limit: 1,
    );
    if (userRows.isNotEmpty &&
        userRows.first['role'] == UserRole.superAdmin.code) {
      return true;
    }
    final assignedRows = await db.rawQuery(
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
    return assignedRows.isNotEmpty;
  }

  /// Throws [PermissionDeniedException] when a non-`super_admin` attempts to
  /// mutate a `super_admin` account.
  Future<void> _requireSuperAdminForTarget(
    DatabaseExecutor db,
    String targetUserId,
  ) async {
    if (PermissionService.instance.isSuperAdmin()) return;
    if (await _isTargetSuperAdmin(db, targetUserId)) {
      throw PermissionDeniedException(
        'super_admin.protected',
        userId: PermissionService.instance.currentUserId,
      );
    }
  }

  /// Maximum consecutive failed password attempts before the account is
  /// locked.
  static const int maxFailedLoginAttempts = 5;

  /// How long an account stays locked after reaching
  /// [maxFailedLoginAttempts].
  static const Duration lockoutDuration = Duration(minutes: 15);

  /// Looks a user up by UUID primary key.
  Future<User?> getById(String id) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'users',
      where: 'id = ? AND is_deleted = 0',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return User.fromMap(rows.first);
  }

  /// Authenticates [identifier]/[password] against the local SQLite store.
  ///
  /// [identifier] may be a username or roll number.
  ///
  /// Supports two hash formats:
  ///  * legacy SHA-256 (64 hex characters) — on a successful match the hash
  ///    is transparently upgraded to bcrypt and persisted back to SQLite;
  ///  * bcrypt (`$2a$`/`$2b$`/`$2y$`) — verified directly with [BCrypt.checkpw].
  ///
  /// Returns `null` when the user does not exist, is soft-deleted, or the
  /// password does not match (failed attempts are counted in that case).
  /// Returns a result with [AuthenticationResult.isSuspended] /
  /// [AuthenticationResult.isLocked] set when the account exists but must
  /// not be logged into.
  Future<AuthenticationResult?> authenticate(
    String identifier,
    String password,
  ) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'users',
      where: '(username = ? OR roll_no = ?) AND is_deleted = 0',
      whereArgs: [identifier.trim(), identifier.trim()],
      limit: 1,
    );
    if (rows.isEmpty) return null;

    final row = rows.first;
    final storedHash = row['password_hash'] as String;
    final user = User.fromMap(row);

    // Suspended accounts can never log in — never even check the password,
    // so no information about the password is leaked for suspended rows.
    if (user.isSuspended) {
      return AuthenticationResult(user: user, isSuspended: true);
    }

    // Locked accounts must wait out the lockout window.
    if (user.isLocked) {
      return AuthenticationResult(user: user, isLocked: true);
    }

    final isLegacySha256 = _isLegacySha256Hash(storedHash);
    final valid = isLegacySha256
        ? _sha256(password) == storedHash
        : BCrypt.checkpw(password, storedHash);

    if (!valid) {
      await _recordFailedAttempt(user.id);
      return null;
    }

    // Successful login: clear the failure counter and any lockout.
    await _clearFailedAttempts(user.id);

    // Transparently upgrade legacy SHA-256 hashes to bcrypt on first
    // successful login so existing accounts are migrated without a reset.
    if (isLegacySha256) {
      await _rehashToBcrypt(user.id, password);
    }

    return AuthenticationResult(user: user, wasLegacyHash: isLegacySha256);
  }

  /// Looks a user up by email address (used by the OTP password-recovery
  /// flow). Comparison is case-insensitive.
  Future<User?> getByEmail(String email) async {
    final db = await _dbHelper.database;
    final normalized = email.trim().toLowerCase();
    final rows = await db.query(
      'users',
      where: 'LOWER(email) = ? AND is_deleted = 0',
      whereArgs: [normalized],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return User.fromMap(rows.first);
  }

  /// Replaces a legacy SHA-256 hash with a bcrypt hash for [userId] and flags
  /// the row for the next sync push.
  Future<void> _rehashToBcrypt(String userId, String password) async {
    final db = await _dbHelper.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.update(
      'users',
      {
        'password_hash': BCrypt.hashpw(password, BCrypt.gensalt()),
        'updated_at': now,
        'sync_status': 'PENDING',
      },
      where: 'id = ?',
      whereArgs: [userId],
    );
    SyncService.instance.schedulePush('users', idColumn: 'id', idValue: userId);
  }

  /// Updates [userId]'s password to a bcrypt hash of [newPassword], clears the
  /// default-password flag, records the change timestamp, and flags the row
  /// for sync.
  Future<void> updatePassword(String userId, String newPassword) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    final db = await _dbHelper.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.update(
      'users',
      {
        'password_hash': BCrypt.hashpw(newPassword, BCrypt.gensalt()),
        'is_default_password': 0,
        'password_changed_at': now,
        'updated_at': now,
        'sync_status': 'PENDING',
      },
      where: 'id = ?',
      whereArgs: [userId],
    );
    SyncService.instance.schedulePush('users', idColumn: 'id', idValue: userId);
  }

  /// Records the session timestamps for [userId] (last login and absolute
  /// session expiry) and flags the row for sync.
  Future<void> updateSessionTimestamps({
    required String userId,
    required DateTime lastLoginAt,
    required DateTime sessionExpiresAt,
  }) async {
    final db = await _dbHelper.database;
    await db.update(
      'users',
      {
        'last_login_at': lastLoginAt.toUtc().toIso8601String(),
        'session_expires_at': sessionExpiresAt.toUtc().toIso8601String(),
        'updated_at': lastLoginAt.toUtc().toIso8601String(),
        'sync_status': 'PENDING',
      },
      where: 'id = ?',
      whereArgs: [userId],
    );
    SyncService.instance.schedulePush('users', idColumn: 'id', idValue: userId);
  }

  /// Returns `true` when [hash] looks like a legacy unsalted SHA-256 digest
  /// (exactly 64 hex characters) rather than a bcrypt hash.
  static bool _isLegacySha256Hash(String hash) =>
      RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(hash);

  static String _sha256(String input) =>
      sha256.convert(utf8.encode(input)).toString();

  /// Records a failed password attempt for [userId]: increments
  /// [failed_login_attempts] and, when [maxFailedLoginAttempts] is reached,
  /// sets [locked_until] to now + [lockoutDuration].
  Future<void> _recordFailedAttempt(String userId) async {
    final db = await _dbHelper.database;
    final currentRow = await db.query(
      'users',
      columns: ['failed_login_attempts'],
      where: 'id = ?',
      whereArgs: [userId],
      limit: 1,
    );
    final current =
        (currentRow.first['failed_login_attempts'] as int? ?? 0) + 1;
    final now = DateTime.now().toUtc().toIso8601String();
    final updates = <String, dynamic>{
      'failed_login_attempts': current,
      'updated_at': now,
      'sync_status': 'PENDING',
    };
    if (current >= maxFailedLoginAttempts) {
      updates['locked_until'] = DateTime.now()
          .toUtc()
          .add(lockoutDuration)
          .toIso8601String();
    }
    await db.update('users', updates, where: 'id = ?', whereArgs: [userId]);
    SyncService.instance.schedulePush('users', idColumn: 'id', idValue: userId);
  }

  /// Clears failed attempts and any lockout for [userId] after a successful
  /// login, and stamps [last_login_at].
  Future<void> _clearFailedAttempts(String userId) async {
    final db = await _dbHelper.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.update(
      'users',
      {
        'failed_login_attempts': 0,
        'locked_until': null,
        'last_login_at': now,
        'updated_at': now,
        'sync_status': 'PENDING',
      },
      where: 'id = ?',
      whereArgs: [userId],
    );
    SyncService.instance.schedulePush('users', idColumn: 'id', idValue: userId);
  }

  /// Updates the profile of the user identified by UUID.
  Future<void> updateProfile({
    required String id,
    required String displayName,
    required String email,
    String? phone,
    String? whatsapp,
    bool updateContacts = false,
  }) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    _requireUserEdit();
    final db = await _dbHelper.database;
    final now = DateTime.now().toUtc().toIso8601String();
    final updates = <String, dynamic>{
      'display_name': displayName.trim(),
      'email': email.trim(),
      'updated_at': now,
      'sync_status': 'PENDING',
    };
    if (updateContacts) {
      updates['phone'] = phone;
      updates['whatsapp'] = whatsapp;
    }
    final teacherIds = <Object?>[];
    final studentIds = <Object?>[];
    await db.transaction((txn) async {
      await txn.update('users', updates, where: 'id = ?', whereArgs: [id]);
      if (!updateContacts) return;
      final teachers = await txn.query(
        'teachers',
        columns: ['id'],
        where: 'user_id = ? AND is_deleted = 0',
        whereArgs: [id],
      );
      for (final teacher in teachers) {
        teacherIds.add(teacher['id']);
        await txn.update(
          'teachers',
          {
            'phone': phone,
            'whatsapp': whatsapp,
            'updated_at': now,
            'sync_status': 'PENDING',
          },
          where: 'id = ?',
          whereArgs: [teacher['id']],
        );
      }
      final students = await txn.query(
        'students',
        columns: ['id'],
        where: 'user_id = ? AND is_deleted = 0',
        whereArgs: [id],
      );
      for (final student in students) {
        studentIds.add(student['id']);
        await txn.update(
          'students',
          {
            'student_phone': phone,
            'student_whatsapp': whatsapp,
            'updated_at': now,
            'sync_status': 'PENDING',
          },
          where: 'id = ?',
          whereArgs: [student['id']],
        );
      }
    });
    SyncService.instance.schedulePush('users', idColumn: 'id', idValue: id);
    for (final teacherId in teacherIds) {
      SyncService.instance.schedulePush(
        'teachers',
        idColumn: 'id',
        idValue: teacherId,
      );
    }
    for (final studentId in studentIds) {
      SyncService.instance.schedulePush(
        'students',
        idColumn: 'id',
        idValue: studentId,
      );
    }
  }

  Future<void> softDelete(String id) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    _requireUserManageRoles();
    final db = await _dbHelper.database;
    await _requireSuperAdminForTarget(db, id);
    final now = DateTime.now().toUtc().toIso8601String();
    await db.update(
      'users',
      {'is_deleted': 1, 'updated_at': now, 'sync_status': 'PENDING'},
      where: 'id = ?',
      whereArgs: [id],
    );
    SyncService.instance.schedulePush('users', idColumn: 'id', idValue: id);
  }

  /// Returns all active users in the system, ordered by display name.
  Future<List<User>> getAll({bool includeDeleted = false}) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'users',
      where: includeDeleted ? null : 'is_deleted = 0',
      orderBy: 'display_name ASC, username ASC',
    );
    return rows.map(User.fromMap).toList();
  }

  /// Creates a new user account with hashed password and initial role/assignments.
  Future<User> createUser({
    required String username,
    required String displayName,
    required String password,
    required UserRole role,
    String? email,
    String? rollNo,
    String? employeeId,
    String? departmentId,
    String? classId,
    bool isDefaultPassword = true,
    bool createTeacherProfile = false,
    bool createStudentRecord = false,
    String? linkedTeacherId,
    String? phone,
    String? whatsapp,
    String? parentPhone,
    String? parentWhatsapp,
  }) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    _requireUserCreate();
    final db = await _dbHelper.database;
    final id = UuidUtils.generate();
    final now = DateTime.now().toUtc().toIso8601String();
    final passwordHash = BCrypt.hashpw(password, BCrypt.gensalt());
    final cleanEmail = (email != null && email.trim().isNotEmpty)
        ? email.trim()
        : '${username.trim().toLowerCase()}@institute.edu';
    final existingTeacher = !createTeacherProfile || linkedTeacherId == null
        ? <Map<String, Object?>>[]
        : await db.query(
            'teachers',
            where: 'id = ? AND user_id IS NULL AND is_deleted = 0',
            whereArgs: [linkedTeacherId],
            limit: 1,
          );
    if (createTeacherProfile &&
        linkedTeacherId != null &&
        existingTeacher.isEmpty) {
      throw ArgumentError('Teacher cannot be linked: $linkedTeacherId');
    }
    final linkedTeacher = existingTeacher.isEmpty
        ? null
        : existingTeacher.first;
    final resolvedPhone = phone ?? linkedTeacher?['phone'] as String?;
    final resolvedWhatsapp = whatsapp ?? linkedTeacher?['whatsapp'] as String?;

    final userMap = <String, dynamic>{
      'id': id,
      'username': username.trim(),
      'roll_no': rollNo?.trim().isNotEmpty == true ? rollNo!.trim() : null,
      'employee_id': employeeId?.trim().isNotEmpty == true
          ? employeeId!.trim()
          : null,
      'password_hash': passwordHash,
      'display_name': displayName.trim(),
      'email': cleanEmail,
      'role': role.value,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'PENDING',
      'is_deleted': 0,
      'institute_id': AppConstants.defaultInstituteId,
      'is_synced': 0,
      'is_default_password': isDefaultPassword ? 1 : 0,
      'is_suspended': 0,
      'failed_login_attempts': 0,
      'phone': resolvedPhone,
      'whatsapp': resolvedWhatsapp,
    };

    await db.insert('users', userMap);
    SyncService.instance.schedulePush('users', idColumn: 'id', idValue: id);

    // Link user to role in user_roles table if the role exists
    final roleRows = await db.query(
      'roles',
      where: 'code = ? AND is_deleted = 0',
      whereArgs: [role.value],
      limit: 1,
    );
    if (roleRows.isNotEmpty) {
      final roleId = roleRows.first['id'] as String;
      final userRoleId = UuidUtils.generate();
      await db.insert('user_roles', {
        'id': userRoleId,
        'user_id': id,
        'role_id': roleId,
        'institute_id': AppConstants.defaultInstituteId,
        'assigned_at': now,
        'sync_status': 'PENDING',
        'is_deleted': 0,
      });
      SyncService.instance.schedulePush(
        'user_roles',
        idColumn: 'user_id',
        idValue: id,
      );
    }

    // Link user to department in user_departments if specified
    if (departmentId != null && departmentId.isNotEmpty) {
      final userDeptId = UuidUtils.generate();
      await db.insert('user_departments', {
        'id': userDeptId,
        'user_id': id,
        'department_id': departmentId,
        'created_at': now,
        'sync_status': 'PENDING',
        'is_deleted': 0,
      });
      SyncService.instance.schedulePush(
        'user_departments',
        idColumn: 'user_id',
        idValue: id,
      );
    }

    // Profile creation is explicit; never infer it from a parser that can map
    // unknown/custom role codes to `teacher`.
    if (createTeacherProfile) {
      if (existingTeacher.isNotEmpty) {
        await db.update(
          'teachers',
          {
            'user_id': id,
            'department_id':
                departmentId ?? existingTeacher.first['department_id'],
            'class_id': classId ?? existingTeacher.first['class_id'],
            'phone': resolvedPhone,
            'whatsapp': resolvedWhatsapp,
            'updated_at': now,
            'sync_status': 'PENDING',
          },
          where: 'id = ?',
          whereArgs: [existingTeacher.first['id']],
        );
        SyncService.instance.schedulePush(
          'teachers',
          idColumn: 'id',
          idValue: existingTeacher.first['id'],
        );
      } else {
        final teacherId = UuidUtils.generate();
        await db.insert('teachers', {
          'id': teacherId,
          'user_id': id,
          'name': displayName.trim(),
          'subject': 'General',
          'email': cleanEmail,
          'username': username.trim(),
          'password': '',
          'class_id': classId,
          'department_id': departmentId,
          'is_active': 1,
          'employee_code': employeeId?.trim().isNotEmpty == true
              ? employeeId!.trim()
              : 'FAC-${id.substring(0, 8)}',
          'designation': role == UserRole.hod
              ? 'Head of Department'
              : 'Instructor',
          'phone': resolvedPhone,
          'whatsapp': resolvedWhatsapp,
          'created_at': now,
          'updated_at': now,
          'sync_status': 'PENDING',
          'is_deleted': 0,
        });
        SyncService.instance.schedulePush(
          'teachers',
          idColumn: 'id',
          idValue: teacherId,
        );
      }
    }

    if (createStudentRecord && rollNo != null && rollNo.trim().isNotEmpty) {
      final existingStudent = await db.query(
        'students',
        where: 'roll_number = ? OR roll_no = ?',
        whereArgs: [rollNo.trim(), rollNo.trim()],
        limit: 1,
      );
      if (existingStudent.isEmpty && classId != null) {
        final studentId = UuidUtils.generate();
        await db.insert('students', {
          'id': studentId,
          'name': displayName.trim(),
          'roll_number': rollNo.trim(),
          'roll_no': rollNo.trim(),
          'class_id': classId,
          'department_id': departmentId,
          'current_year': '1st Year',
          'is_active': 1,
          'status': 'ACTIVE',
          'student_phone': resolvedPhone,
          'student_whatsapp': resolvedWhatsapp,
          'parent_phone': parentPhone,
          'parent_whatsapp': parentWhatsapp,
          'user_id': id,
          'created_at': now,
          'updated_at': now,
          'sync_status': 'PENDING',
          'is_deleted': 0,
        });
        SyncService.instance.schedulePush(
          'students',
          idColumn: 'id',
          idValue: studentId,
        );
      }
    }

    return User.fromMap(userMap);
  }

  /// Toggles suspension status for a user.
  Future<void> toggleSuspension(
    String userId, {
    required bool suspend,
    String? reason,
  }) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    _requireUserManageRoles();
    final db = await _dbHelper.database;
    await _requireSuperAdminForTarget(db, userId);
    final now = DateTime.now().toUtc().toIso8601String();
    await db.update(
      'users',
      {
        'is_suspended': suspend ? 1 : 0,
        'suspended_at': suspend ? now : null,
        'suspended_reason': suspend
            ? (reason ?? 'Suspended by Administrator')
            : null,
        'updated_at': now,
        'sync_status': 'PENDING',
      },
      where: 'id = ?',
      whereArgs: [userId],
    );
    SyncService.instance.schedulePush('users', idColumn: 'id', idValue: userId);
  }

  /// Updates only the legacy `users.role` display/compatibility column for
  /// [userId]. This does **not** touch `user_roles`, so multi-role assignments
  /// are preserved. Use this for the "Edit User" legacy role column sync.
  Future<void> updateLegacyRoleColumn(String userId, UserRole newRole) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    _requireUserManageRoles();
    final db = await _dbHelper.database;
    if (newRole == UserRole.superAdmin &&
        !PermissionService.instance.isSuperAdmin()) {
      throw PermissionDeniedException(
        'super_admin.protected',
        userId: PermissionService.instance.currentUserId,
      );
    }
    await _requireSuperAdminForTarget(db, userId);
    final now = DateTime.now().toUtc().toIso8601String();
    final rowsChanged = await db.update(
      'users',
      {'role': newRole.value, 'updated_at': now, 'sync_status': 'PENDING'},
      where: 'id = ?',
      whereArgs: [userId],
    );
    if (rowsChanged > 0) {
      SyncService.instance.schedulePush(
        'users',
        idColumn: 'id',
        idValue: userId,
      );
    }
  }

  /// Updates a user's legacy `users.role` column and keeps the RBAC
  /// `user_roles` catalogue in sync. Kept for backward compatibility — callers
  /// that need multi-role-safe edits should use [updateLegacyRoleColumn]
  /// instead, which only touches the legacy column.
  Future<void> updateUserRole(String userId, UserRole newRole) async {
    await updateLegacyRoleColumn(userId, newRole);
  }

  /// Assigns a teacher to a department and/or primary class.
  ///
  /// Schedules a `teachers` sync push when at least one row was changed.
  Future<void> assignTeacherDetails({
    required String userId,
    String? departmentId,
    String? classId,
  }) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    _requireUserManageRoles();
    final db = await _dbHelper.database;
    await _requireSuperAdminForTarget(db, userId);
    final now = DateTime.now().toUtc().toIso8601String();

    final teacherRows = await db.query(
      'teachers',
      columns: ['id'],
      where: 'user_id = ?',
      whereArgs: [userId],
      limit: 1,
    );
    final teacherId = teacherRows.isNotEmpty
        ? teacherRows.first['id'] as String
        : null;

    final rowsChanged = await db.update(
      'teachers',
      {
        'department_id': departmentId,
        'class_id': classId,
        'updated_at': now,
        'sync_status': 'PENDING',
      },
      where: 'user_id = ?',
      whereArgs: [userId],
    );

    if (rowsChanged > 0 && teacherId != null) {
      SyncService.instance.schedulePush(
        'teachers',
        idColumn: 'id',
        idValue: teacherId,
      );
    }

    if (departmentId != null) {
      await db.delete(
        'user_departments',
        where: 'user_id = ?',
        whereArgs: [userId],
      );
      final deptAssignmentId = UuidUtils.generate();
      await db.insert('user_departments', {
        'id': deptAssignmentId,
        'user_id': userId,
        'department_id': departmentId,
        'created_at': now,
        'sync_status': 'PENDING',
        'is_deleted': 0,
      });
      SyncService.instance.schedulePush(
        'user_departments',
        idColumn: 'user_id',
        idValue: userId,
      );
    }
  }
}
