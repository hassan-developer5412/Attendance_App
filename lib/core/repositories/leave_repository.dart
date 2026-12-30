import 'package:sqflite/sqflite.dart';

import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/database/migrations/migration_helpers.dart';
import 'package:attendance_app/core/errors/offline_write_exception.dart';
import 'package:attendance_app/core/models/leave_request.dart';
import 'package:attendance_app/core/models/permission.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/services/sync_service.dart';

class LeaveRepository {
  LeaveRepository({DatabaseHelper? dbHelper})
      : _dbHelper = dbHelper ?? DatabaseHelper.instance;

  final DatabaseHelper _dbHelper;

  static bool _schemaEnsured = false;

  /// Department IDs resolved for leave requests during the most recent
  /// [getAll] call, keyed by leave request ID.
  final Map<String, String?> lastResolvedDepartments = <String, String?>{};

  /// Leave request IDs owned by [lastMetadataUserId] during the most recent
  /// [getAll] call.
  final Set<String> lastOwnedRequestIds = <String>{};

  /// The user ID for which [lastOwnedRequestIds] was computed.
  String? lastMetadataUserId;

  Future<void> _ensureSchema(DatabaseExecutor db) async {
    if (_schemaEnsured) return;
    await MigrationHelpers.addColumnIfNotExists(
      db,
      'leave_requests',
      'student_id',
      'TEXT',
    );
    await MigrationHelpers.addColumnIfNotExists(
      db,
      'leave_requests',
      'remarks',
      'TEXT',
    );
    await MigrationHelpers.addColumnIfNotExists(
      db,
      'leave_requests',
      'attachment_url',
      'TEXT',
    );
    _schemaEnsured = true;
  }

  Future<bool> _hasColumn(
    DatabaseExecutor db,
    String table,
    String column,
  ) async {
    final rows = await db.rawQuery("PRAGMA table_info('$table')");
    return rows.any((row) => row['name'] == column);
  }

  // -------------------------------------------------------------------------
  // Access control helpers
  // -------------------------------------------------------------------------

  /// The id of the user making the request, resolved from [requestingUserId]
  /// when given or [PermissionService.instance.currentUserId] otherwise.
  ///
  /// Returns null when no authenticated, non-suspended user is known —
  /// callers must treat that as fail-closed.
  String? _effectiveUserId({String? requestingUserId}) {
    final uid = requestingUserId ?? PermissionService.instance.currentUserId;
    if (uid == null || PermissionService.instance.isUserSuspended(uid)) {
      return null;
    }
    return uid;
  }

  bool _isInstituteWide(String uid) {
    return PermissionService.instance.roleIdsForUser(uid).any((roleId) {
      final role = PermissionService.instance.roleById(roleId) ??
          PermissionService.instance.roleByCode(roleId);
      return role != null &&
          !role.isDeleted &&
          (role.isInstituteWide || Role.isCodeInstituteWide(role.code));
    });
  }

  bool _isDepartmentScopedRole(String uid) {
    if (_isInstituteWide(uid)) return false;
    return PermissionService.instance.roleIdsForUser(uid).any((roleId) {
      final role = PermissionService.instance.roleById(roleId) ??
          PermissionService.instance.roleByCode(roleId);
      return role != null &&
          !role.isDeleted &&
          (role.code == 'hod' || role.isCustom);
    });
  }

  /// True when [studentId] refers to [uid] either directly (legacy/staff rows
  /// storing `user.id` in `student_id`) or via `students.user_id == uid`.
  Future<bool> _isStudentOwnedByUser(
    DatabaseExecutor db,
    String studentId,
    String uid,
  ) async {
    if (studentId.isEmpty || uid.isEmpty) return false;
    if (studentId == uid) return true;
    final hasUserId = await _hasColumn(db, 'students', 'user_id');
    if (!hasUserId) return false;
    final rows = await db.query(
      'students',
      columns: ['id'],
      where: 'id = ? AND user_id = ? AND is_deleted = 0',
      whereArgs: [studentId, uid],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  /// True when a staff leave request (with no `student_id`) matches [uid]'s
  /// linked teacher record or non-student user display name.
  Future<bool> _isStaffRequestOwnedByUser(
    DatabaseExecutor db,
    LeaveRequest request,
    String uid,
  ) async {
    final normalizedName = request.requesterName.trim().toLowerCase();
    if (normalizedName.isEmpty) return false;

    final hasTeacherUserId = await _hasColumn(db, 'teachers', 'user_id');
    if (hasTeacherUserId) {
      final teacherRows = await db.query(
        'teachers',
        columns: ['name'],
        where: 'user_id = ? AND is_deleted = 0',
        whereArgs: [uid],
      );
      if (teacherRows.any(
        (row) =>
            (row['name'] as String? ?? '').trim().toLowerCase() ==
            normalizedName,
      )) {
        return true;
      }
    }

    final userRows = await db.query(
      'users',
      columns: ['display_name', 'role'],
      where: 'id = ? AND is_deleted = 0',
      whereArgs: [uid],
      limit: 1,
    );
    if (userRows.isNotEmpty) {
      final role = (userRows.single['role'] as String? ?? '').toLowerCase();
      final displayName =
          (userRows.single['display_name'] as String? ?? '').trim().toLowerCase();
      if (role != 'student' && displayName == normalizedName) {
        return true;
      }
    }

    return false;
  }

  /// True when [request] belongs to [uid] (an own leave request).
  ///
  /// For student leaves (`student_id` set), checks direct `uid` match and
  /// authoritative `students.user_id == uid` linkage. For staff leaves (no
  /// `student_id`), resolves against the requester's linked teacher / staff
  /// user account.
  Future<bool> _isOwner(
    DatabaseExecutor db,
    LeaveRequest request,
    String uid,
  ) async {
    final studentId = request.studentId;
    if (studentId != null && studentId.isNotEmpty) {
      return _isStudentOwnedByUser(db, studentId, uid);
    }
    return _isStaffRequestOwnedByUser(db, request, uid);
  }

  /// Resolves the department ID associated with [studentId] via
  /// `students.department_id`, falling back to `classes.department_id`.
  Future<String?> _resolveDepartmentForStudentId(
    DatabaseExecutor db,
    String studentId,
  ) async {
    if (studentId.isEmpty) return null;
    final studentRows = await db.query(
      'students',
      columns: ['department_id', 'class_id'],
      where: 'id = ? AND is_deleted = 0',
      whereArgs: [studentId],
      limit: 1,
    );
    if (studentRows.isNotEmpty) {
      final deptId = studentRows.single['department_id'] as String?;
      if (deptId != null && deptId.isNotEmpty) return deptId;
      final classId = studentRows.single['class_id'] as String?;
      if (classId != null && classId.isNotEmpty) {
        final classRows = await db.query(
          'classes',
          columns: ['department_id'],
          where: 'id = ? AND is_deleted = 0',
          whereArgs: [classId],
          limit: 1,
        );
        if (classRows.isNotEmpty) {
          final classDept = classRows.single['department_id'] as String?;
          if (classDept != null && classDept.isNotEmpty) return classDept;
        }
      }
    }
    return null;
  }

  /// Resolves the department ID associated with [request] from the linked
  /// student (`students.department_id ?? classes.department_id`) or matching
  /// teacher record (`teachers.department_id`).
  Future<String?> _resolveDepartmentIdForRequest(
    DatabaseExecutor db,
    LeaveRequest request,
  ) async {
    final studentId = request.studentId;
    if (studentId != null && studentId.isNotEmpty) {
      final studentDept = await _resolveDepartmentForStudentId(db, studentId);
      if (studentDept != null && studentDept.isNotEmpty) return studentDept;

      // Legacy/staff convention where student_id holds a teacher's user_id.
      final hasTeacherUserId = await _hasColumn(db, 'teachers', 'user_id');
      if (hasTeacherUserId) {
        final teacherRows = await db.query(
          'teachers',
          columns: ['department_id'],
          where: 'user_id = ? AND is_deleted = 0',
          whereArgs: [studentId],
          limit: 1,
        );
        if (teacherRows.isNotEmpty) {
          final deptId = teacherRows.single['department_id'] as String?;
          if (deptId != null && deptId.isNotEmpty) return deptId;
        }
      }
    }

    final normalizedName = request.requesterName.trim().toLowerCase();
    if (normalizedName.isNotEmpty) {
      final teacherRows = await db.query(
        'teachers',
        columns: ['name', 'department_id'],
        where: 'is_deleted = 0',
      );
      for (final row in teacherRows) {
        final name = (row['name'] as String? ?? '').trim().toLowerCase();
        if (name == normalizedName) {
          final deptId = row['department_id'] as String?;
          if (deptId != null && deptId.isNotEmpty) return deptId;
        }
      }
    }

    return null;
  }

  /// Resolves department IDs and ownership flags for [requests] in batch.
  Future<({Map<String, String?> departments, Set<String> ownedIds})>
      _resolveBatchMetadata(
    DatabaseExecutor db,
    List<LeaveRequest> requests,
    String uid,
  ) async {
    final departments = <String, String?>{};
    final ownedIds = <String>{};
    if (requests.isEmpty) {
      return (departments: departments, ownedIds: ownedIds);
    }

    final hasStudentUserId = await _hasColumn(db, 'students', 'user_id');
    final studentColumns = hasStudentUserId
        ? ['id', 'user_id', 'department_id', 'class_id']
        : ['id', 'department_id', 'class_id'];
    final studentRows = await db.query(
      'students',
      columns: studentColumns,
      where: 'is_deleted = 0',
    );
    final studentById = <String, Map<String, Object?>>{
      for (final row in studentRows)
        row['id']! as String: row.cast<String, Object?>(),
    };

    final classRows = await db.query(
      'classes',
      columns: ['id', 'department_id'],
      where: 'is_deleted = 0',
    );
    final classDeptById = <String, String?>{
      for (final row in classRows)
        row['id']! as String: row['department_id'] as String?,
    };

    final hasTeacherUserId = await _hasColumn(db, 'teachers', 'user_id');
    final teacherColumns = hasTeacherUserId
        ? ['user_id', 'name', 'department_id']
        : ['name', 'department_id'];
    final teacherRows = await db.query(
      'teachers',
      columns: teacherColumns,
      where: 'is_deleted = 0',
    );
    final teacherDeptByUserId = <String, String?>{};
    final teacherDeptByName = <String, String?>{};
    final currentUserTeacherNames = <String>{};
    for (final row in teacherRows) {
      final tUserId = hasTeacherUserId ? row['user_id'] as String? : null;
      final tName = (row['name'] as String? ?? '').trim().toLowerCase();
      final tDept = row['department_id'] as String?;
      if (tUserId != null && tUserId.isNotEmpty) {
        if (tDept != null && tDept.isNotEmpty) {
          teacherDeptByUserId[tUserId] = tDept;
        }
        if (tUserId == uid && tName.isNotEmpty) {
          currentUserTeacherNames.add(tName);
        }
      }
      if (tName.isNotEmpty && tDept != null && tDept.isNotEmpty) {
        teacherDeptByName.putIfAbsent(tName, () => tDept);
      }
    }

    String? currentStaffDisplayName;
    final userRows = await db.query(
      'users',
      columns: ['display_name', 'role'],
      where: 'id = ? AND is_deleted = 0',
      whereArgs: [uid],
      limit: 1,
    );
    if (userRows.isNotEmpty) {
      final role = (userRows.single['role'] as String? ?? '').toLowerCase();
      if (role != 'student') {
        final dn = (userRows.single['display_name'] as String? ?? '')
            .trim()
            .toLowerCase();
        if (dn.isNotEmpty) currentStaffDisplayName = dn;
      }
    }

    for (final req in requests) {
      final sid = req.studentId;
      final normName = req.requesterName.trim().toLowerCase();

      // Ownership
      bool isOwner = false;
      if (sid != null && sid.isNotEmpty) {
        if (sid == uid) {
          isOwner = true;
        } else if (hasStudentUserId) {
          final st = studentById[sid];
          if (st != null && st['user_id'] == uid) {
            isOwner = true;
          }
        }
      } else if (normName.isNotEmpty) {
        isOwner = currentUserTeacherNames.contains(normName) ||
            (currentStaffDisplayName != null &&
                currentStaffDisplayName == normName);
      }
      if (isOwner) ownedIds.add(req.id);

      // Department resolution
      String? deptId;
      if (sid != null && sid.isNotEmpty) {
        final st = studentById[sid];
        if (st != null) {
          final sDept = st['department_id'] as String?;
          final cId = st['class_id'] as String?;
          deptId = (sDept != null && sDept.isNotEmpty)
              ? sDept
              : (cId != null ? classDeptById[cId] : null);
        } else {
          deptId = teacherDeptByUserId[sid];
        }
      }
      if ((deptId == null || deptId.isEmpty) && normName.isNotEmpty) {
        deptId = teacherDeptByName[normName];
      }
      departments[req.id] =
          (deptId != null && deptId.isNotEmpty) ? deptId : null;
    }

    return (departments: departments, ownedIds: ownedIds);
  }

  /// True when [uid] may view or modify a request owned by someone else,
  /// optionally scoped to [departmentId]. Holds `leave.view` or
  /// `leave.approve` (department-scoped where applicable) is sufficient.
  bool _mayAccessOthers(String uid, {String? departmentId}) {
    return PermissionService.instance.hasPermission(
            PermissionCodes.leaveView,
            userId: uid,
            departmentId: departmentId) ||
        PermissionService.instance.hasPermission(
            PermissionCodes.leaveApprove,
            userId: uid,
            departmentId: departmentId);
  }

  Future<List<LeaveRequest>> getAll({
    String? studentId,
    bool includeDeleted = false,
    String? requestingUserId,
    String? departmentId,
  }) async {
    final db = await _dbHelper.database;
    await _ensureSchema(db);

    final uid = _effectiveUserId(requestingUserId: requestingUserId);
    if (uid == null) {
      // Fail-closed: unauthenticated or suspended users see nothing.
      lastResolvedDepartments.clear();
      lastOwnedRequestIds.clear();
      lastMetadataUserId = null;
      return const <LeaveRequest>[];
    }

    final whereClauses = <String>[];
    final whereArgs = <dynamic>[];

    if (!includeDeleted) {
      whereClauses.add('is_deleted = 0');
    }
    if (studentId != null && studentId.isNotEmpty) {
      whereClauses.add('student_id = ?');
      whereArgs.add(studentId);
    }

    // A user may always list their own requests (matching direct uid or
    // authoritative students.user_id). Listing anyone else's requests
    // requires leave.view or leave.approve, honoring department scoping where
    // applicable.
    if (studentId != null && studentId.isNotEmpty) {
      final isOwnStudent = await _isStudentOwnedByUser(db, studentId, uid);
      if (!isOwnStudent) {
        final studentDept =
            await _resolveDepartmentForStudentId(db, studentId);
        final allowedCallerDept = _mayAccessOthers(
          uid,
          departmentId: departmentId,
        );
        final allowedStudentDept = studentDept == null ||
            _mayAccessOthers(uid, departmentId: studentDept);
        if (!allowedCallerDept || !allowedStudentDept) {
          throw PermissionDeniedException(
            PermissionCodes.leaveView,
            userId: uid,
            departmentId: studentDept ?? departmentId,
          );
        }
      }
    } else if (!_mayAccessOthers(uid, departmentId: departmentId)) {
      lastResolvedDepartments.clear();
      lastOwnedRequestIds.clear();
      lastMetadataUserId = uid;
      return const <LeaveRequest>[];
    }

    final rows = await db.query(
      'leave_requests',
      where: whereClauses.isEmpty ? null : whereClauses.join(' AND '),
      whereArgs: whereArgs.isEmpty ? null : whereArgs,
      orderBy: 'created_at DESC',
    );
    final allRequests = rows.map(LeaveRequest.fromMap).toList();
    final metadata = await _resolveBatchMetadata(db, allRequests, uid);
    lastResolvedDepartments
      ..clear()
      ..addAll(metadata.departments);
    lastOwnedRequestIds
      ..clear()
      ..addAll(metadata.ownedIds);
    lastMetadataUserId = uid;

    // When listing all requests (no explicit studentId filter), apply
    // role/department/ownership scoping so teachers only see their own
    // requests and HODs only see their assigned department(s) + own requests.
    if (studentId == null || studentId.isEmpty) {
      if (_isInstituteWide(uid)) {
        return allRequests;
      }
      if (_isDepartmentScopedRole(uid)) {
        final depts = PermissionService.instance.departmentIdsForUser(uid);
        return allRequests.where((req) {
          if (metadata.ownedIds.contains(req.id)) return true;
          final reqDept = metadata.departments[req.id];
          if (reqDept == null || !depts.contains(reqDept)) return false;
          if (departmentId != null &&
              departmentId.isNotEmpty &&
              reqDept != departmentId) {
            return false;
          }
          return true;
        }).toList();
      }
      // Preserve non-department-scoped approvers (e.g. legacy 'staff' role).
      if (PermissionService.instance.hasPermission(
        PermissionCodes.leaveApprove,
        userId: uid,
        departmentId: departmentId,
      )) {
        return allRequests;
      }
      // Regular/unlinked teachers & students see only their own requests.
      return allRequests
          .where((req) => metadata.ownedIds.contains(req.id))
          .toList();
    }

    return allRequests;
  }

  /// Convenience lookup filtered by student ID.
  Future<List<LeaveRequest>> getByStudentId(
    String studentId, {
    bool includeDeleted = false,
    String? requestingUserId,
    String? departmentId,
  }) =>
      getAll(
        studentId: studentId,
        includeDeleted: includeDeleted,
        requestingUserId: requestingUserId,
        departmentId: departmentId,
      );

  /// Look up a leave request by its UUID primary key.
  ///
  /// Owners may always read their own request; any other caller must hold
  /// `leave.view` or `leave.approve` (department-scoped where applicable).
  Future<LeaveRequest?> getById(String id, {
    String? requestingUserId,
    String? departmentId,
  }) async {
    final db = await _dbHelper.database;
    await _ensureSchema(db);
    final rows = await db.query(
      'leave_requests',
      where: 'id = ? AND is_deleted = 0',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final request = LeaveRequest.fromMap(rows.first);

    final uid = _effectiveUserId(requestingUserId: requestingUserId);
    if (uid == null) return null; // Fail-closed: nothing to show.

    if (await _isOwner(db, request, uid)) return request;

    final resolvedDept = await _resolveDepartmentIdForRequest(db, request);
    final allowedCallerDept =
        _mayAccessOthers(uid, departmentId: departmentId);
    final allowedResolvedDept =
        resolvedDept == null || _mayAccessOthers(uid, departmentId: resolvedDept);
    if (!allowedCallerDept || !allowedResolvedDept) {
      throw PermissionDeniedException(
        PermissionCodes.leaveView,
        userId: uid,
        departmentId: resolvedDept ?? departmentId,
      );
    }
    return request;
  }

  Future<LeaveRequest> insert(LeaveRequest request, {
    String? requestingUserId,
  }) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    final uid = _effectiveUserId(requestingUserId: requestingUserId);
    if (uid == null) {
      // Fail-closed: submission requires an authenticated user. leave.view is
      // the leave-module access gate; no administrative (leave.approve) grant
      // is required to submit one's own request.
      throw PermissionDeniedException(
        PermissionCodes.leaveView,
        userId: null,
      );
    }

    final db = await _dbHelper.database;
    // Users may submit their own requests without administrative permissions.
    // Submitting on behalf of another user requires leave.view / leave.approve
    // (honoring department scoping where applicable).
    final requestStudentId = request.studentId;
    if (requestStudentId != null && requestStudentId.isNotEmpty) {
      final isOwn = await _isStudentOwnedByUser(db, requestStudentId, uid);
      if (!isOwn) {
        final resolvedDept = await _resolveDepartmentIdForRequest(db, request);
        if (!_mayAccessOthers(uid, departmentId: resolvedDept)) {
          throw PermissionDeniedException(
            PermissionCodes.leaveView,
            userId: uid,
            departmentId: resolvedDept,
          );
        }
      }
    }

    final now = DateTime.now().toUtc().toIso8601String();
    final rowMap = {
      'id': request.id,
      'requester_name': request.requesterName.trim(),
      'leave_type': request.leaveType,
      'start_date': request.startDate.toIso8601String(),
      'end_date': request.endDate.toIso8601String(),
      'reason': request.reason.trim(),
      'status': request.status.value,
      'student_id': request.studentId,
      'remarks': request.remarks,
      'attachment_url': request.attachmentUrl,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'PENDING',
      'is_deleted': 0,
    };
    // Run schema check and insert inside a transaction so that the active
    // Transaction object (`txn`) is used instead of the main Database handle,
    // preventing SQLite lock contention during concurrent writes.
    await db.transaction((txn) async {
      await _ensureSchema(txn);
      await txn.insert('leave_requests', rowMap);
    });
    SyncService.instance.schedulePush(
      'leave_requests',
      idColumn: 'id',
      idValue: request.id,
    );
    return request;
  }

  Future<void> updateStatus(
    String id,
    LeaveStatus newStatus, {
    String? remarks,
    String? requestingUserId,
    String? departmentId,
  }) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    final currentUserId = _effectiveUserId(requestingUserId: requestingUserId);

    if (currentUserId == null ||
        !PermissionService.instance.hasPermission(
          PermissionCodes.leaveApprove,
          userId: currentUserId,
          departmentId: departmentId,
        )) {
      throw PermissionDeniedException(
        PermissionCodes.leaveApprove,
        userId: currentUserId,
        departmentId: departmentId,
      );
    }

    final db = await _dbHelper.database;
    await _ensureSchema(db);

    final rows = await db.query(
      'leave_requests',
      where: 'id = ? AND is_deleted = 0',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isNotEmpty) {
      final request = LeaveRequest.fromMap(rows.first);
      final resolvedDept = await _resolveDepartmentIdForRequest(db, request);
      if (resolvedDept != null &&
          resolvedDept.isNotEmpty &&
          !PermissionService.instance.hasPermission(
            PermissionCodes.leaveApprove,
            userId: currentUserId,
            departmentId: resolvedDept,
          )) {
        throw PermissionDeniedException(
          PermissionCodes.leaveApprove,
          userId: currentUserId,
          departmentId: resolvedDept,
        );
      }

      // Prevent users with leave.approve from approving their own requests.
      if (await _isOwner(db, request, currentUserId)) {
        throw PermissionDeniedException(
          PermissionCodes.leaveApprove,
          userId: currentUserId,
          departmentId: resolvedDept ?? departmentId,
        );
      }
    }

    final now = DateTime.now().toUtc().toIso8601String();
    final updateData = <String, dynamic>{
      'status': newStatus.value,
      'updated_at': now,
      'sync_status': 'PENDING',
      'is_synced': 0,
    };
    if (remarks != null) {
      updateData['remarks'] = remarks.trim();
    }
    await db.update(
      'leave_requests',
      updateData,
      where: 'id = ?',
      whereArgs: [id],
    );
    SyncService.instance.schedulePush(
      'leave_requests',
      idColumn: 'id',
      idValue: id,
    );
  }

  Future<void> softDelete(String id, {
    String? requestingUserId,
    String? departmentId,
  }) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    final uid = _effectiveUserId(requestingUserId: requestingUserId);
    if (uid == null) {
      throw PermissionDeniedException(
        PermissionCodes.leaveView,
        userId: null,
        departmentId: departmentId,
      );
    }

    final db = await _dbHelper.database;
    await _ensureSchema(db);

    final rows = await db.query(
      'leave_requests',
      where: 'id = ? AND is_deleted = 0',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return; // Nothing to delete.
    final request = LeaveRequest.fromMap(rows.first);

    // Deleting is a modification: owners may delete their own request; anyone
    // else needs leave.view or leave.approve (department-scoped where applicable).
    if (!await _isOwner(db, request, uid)) {
      final resolvedDept = await _resolveDepartmentIdForRequest(db, request);
      final allowedCallerDept =
          _mayAccessOthers(uid, departmentId: departmentId);
      final allowedResolvedDept = resolvedDept == null ||
          _mayAccessOthers(uid, departmentId: resolvedDept);
      if (!allowedCallerDept || !allowedResolvedDept) {
        throw PermissionDeniedException(
          PermissionCodes.leaveView,
          userId: uid,
          departmentId: resolvedDept ?? departmentId,
        );
      }
    }

    final now = DateTime.now().toUtc().toIso8601String();
    await db.update(
      'leave_requests',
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
      'leave_requests',
      idColumn: 'id',
      idValue: id,
    );
  }

  Future<List<LeaveRequest>> getPendingSync() async {
    final db = await _dbHelper.database;
    await _ensureSchema(db);
    final rows = await db.query(
      'leave_requests',
      where: "sync_status = 'PENDING'",
    );
    return rows.map(LeaveRequest.fromMap).toList();
  }
}
