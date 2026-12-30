import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/models/attendance_record.dart';
import 'package:attendance_app/core/models/attendance_read_scope.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/services/sync_service.dart';
import 'package:attendance_app/core/utils/date_utils.dart';
import 'package:attendance_app/core/utils/uuid_utils.dart';

/// Repository handling all attendance‑related DB operations.
class AttendanceRepository {
  AttendanceRepository({DatabaseHelper? dbHelper})
    : _dbHelper = dbHelper ?? DatabaseHelper.instance;

  final DatabaseHelper _dbHelper;

  // -------------------------------------------------------------------------
  // Helper / ID generation
  // -------------------------------------------------------------------------
  static String sessionIdFor({
    required String academicSessionId,
    required String classId,
    required String subjectId,
    required DateTime date,
  }) {
    return UuidUtils.deterministic(
      'attendance_sessions',
      '$academicSessionId|$classId|$subjectId|${AppDateUtils.dateKey(date)}',
    );
  }

  // -------------------------------------------------------------------------
  // Teacher-scoped class / subject authorization
  // -------------------------------------------------------------------------

  /// Sentinel placed in the returned sets of [allowedClassAndSubjectIds] when
  /// the current user must be explicitly denied access (fail-closed) rather
  /// than treated as unrestricted.
  ///
  /// Unrestricted access (institute-wide roles only) is represented by empty
  /// sets `{}`. Any set containing [deniedScopeId] causes
  /// [ensureClassAndSubjectAuthorized] to reject the request and SQL filters
  /// to return zero rows.
  static const String deniedScopeId = '__ACCESS_DENIED__';

  /// Helper returning an explicit fail-closed scope.
  static ({Set<String> classIds, Set<String> subjectIds}) _deniedScope() =>
      (classIds: <String>{deniedScopeId}, subjectIds: <String>{deniedScopeId});

  /// Derives the set of `classId`s and `subjectId`s the current user is
  /// allowed to take attendance for.
  ///
  /// Rules:
  ///   1. Unauthenticated / suspended users fail closed ([deniedScopeId]).
  ///   2. Institute-wide roles (`role.isInstituteWide`) return empty sets `{}`
  ///      meaning unrestricted access across all classes and subjects.
  ///   3. Department-scoped roles (e.g. `hod` or custom department roles) with
  ///      `attendance.view` on 1+ assigned department(s) are strictly scoped to
  ///      the `classes` and `subjects` belonging to those departments. If they
  ///      have 0 assigned departments (or no matching classes/subjects), they
  ///      fail closed ([deniedScopeId]).
  ///   4. Regular teachers derive allowed IDs from `subjects.teacher_id` and
  ///      `timetable_slots.teacher_id` linked via `teachers.user_id =
  ///      currentUserId`. Unlinked teachers (`teacherRows.isEmpty`) or teachers
  ///      with no assignments fail closed ([deniedScopeId]).
  Future<({Set<String> classIds, Set<String> subjectIds})>
  allowedClassAndSubjectIds() async {
    final uid = PermissionService.instance.currentUserId;
    if (uid == null || PermissionService.instance.isUserSuspended(uid)) {
      return _deniedScope();
    }

    // 1. Institute-wide roles bypass all scoping.
    final roleIds = PermissionService.instance.roleIdsForUser(uid);
    final hasInstituteWide = roleIds.any((rid) {
      final role = PermissionService.instance.roleById(rid);
      return role != null && !role.isDeleted && role.isInstituteWide;
    });
    if (hasInstituteWide) {
      return (classIds: <String>{}, subjectIds: <String>{});
    }

    final db = await _dbHelper.database;

    // 2. Department-scoped staff roles (HOD / custom roles): strictly scope
    //    to the classes and subjects in the user's assigned department(s).
    //    Never return unrestricted empty sets for a department-scoped role.
    final hasDeptScopedRole = roleIds.any((rid) {
      final role = PermissionService.instance.roleById(rid);
      return role != null &&
          !role.isDeleted &&
          (role.code == 'hod' || role.isCustom);
    });
    if (hasDeptScopedRole) {
      final depts = PermissionService.instance.departmentIdsForUser(uid);
      final authorizedDepts = depts
          .where(
            (d) => PermissionService.instance.hasPermission(
              PermissionCodes.attendanceView,
              departmentId: d,
            ),
          )
          .toList();
      if (authorizedDepts.isEmpty) {
        return _deniedScope();
      }

      final placeholders = List.filled(authorizedDepts.length, '?').join(', ');
      final classIds = <String>{};
      final subjectIds = <String>{};

      final classRows = await db.query(
        'classes',
        columns: ['id'],
        where: 'department_id IN ($placeholders) AND is_deleted = 0',
        whereArgs: authorizedDepts,
      );
      for (final row in classRows) {
        final id = row['id'] as String?;
        if (id != null && id.isNotEmpty) classIds.add(id);
      }

      final subjectRows = await db.query(
        'subjects',
        columns: ['id'],
        where: 'department_id IN ($placeholders) AND is_deleted = 0',
        whereArgs: authorizedDepts,
      );
      for (final row in subjectRows) {
        final id = row['id'] as String?;
        if (id != null && id.isNotEmpty) subjectIds.add(id);
      }

      return (
        classIds: classIds.isEmpty ? <String>{deniedScopeId} : classIds,
        subjectIds: subjectIds.isEmpty ? <String>{deniedScopeId} : subjectIds,
      );
    }

    // 3. Regular teacher: derive allowed IDs from their teaching assignments.
    //    Fail closed when no linked teacher record exists or no assignments
    //    are found.
    final teacherRows = await db.query(
      'teachers',
      where: 'user_id = ? AND is_deleted = 0',
      whereArgs: [uid],
    );
    if (teacherRows.isEmpty) {
      return _deniedScope();
    }
    final teacherId = teacherRows.first['id'] as String;

    final classIds = <String>{};
    final subjectIds = <String>{};

    // From subjects.teacher_id
    final subjectRows = await db.query(
      'subjects',
      where: 'teacher_id = ? AND is_deleted = 0',
      whereArgs: [teacherId],
    );
    for (final row in subjectRows) {
      subjectIds.add(row['id'] as String);
      final cid = row['class_id'] as String?;
      if (cid != null && cid.isNotEmpty) classIds.add(cid);
    }

    // From timetable_slots.teacher_id
    final ttRows = await db.query(
      'timetable_slots',
      where: 'teacher_id = ? AND is_deleted = 0',
      whereArgs: [teacherId],
    );
    for (final row in ttRows) {
      final cid = row['class_id'] as String?;
      if (cid != null && cid.isNotEmpty) classIds.add(cid);
      final sid = row['subject_id'] as String?;
      if (sid != null && sid.isNotEmpty) subjectIds.add(sid);
    }

    if (classIds.isEmpty && subjectIds.isEmpty) {
      return _deniedScope();
    }

    return (
      classIds: classIds.isEmpty ? <String>{deniedScopeId} : classIds,
      subjectIds: subjectIds.isEmpty ? <String>{deniedScopeId} : subjectIds,
    );
  }

  /// Validates [classId] and [subjectId] against the current user's allowed
  /// sets. Throws [PermissionDeniedException] when the user is not authorized
  /// to manage attendance for the given class or subject.
  /// No-op only when the user has unrestricted (institute-wide) access,
  /// represented by empty sets `{}`.
  Future<void> ensureClassAndSubjectAuthorized(
    String classId,
    String subjectId,
  ) async {
    final allowed = await allowedClassAndSubjectIds();
    final uid = PermissionService.instance.currentUserId;

    // Explicit fail-closed sentinel always denies access.
    if (allowed.classIds.contains(deniedScopeId) &&
        allowed.subjectIds.contains(deniedScopeId)) {
      throw PermissionDeniedException(
        PermissionCodes.attendanceMark,
        userId: uid,
        departmentId: null,
      );
    }

    if (allowed.classIds.isNotEmpty && !allowed.classIds.contains(classId)) {
      throw PermissionDeniedException(
        PermissionCodes.attendanceMark,
        userId: uid,
        departmentId: null,
      );
    }
    if (subjectId.isNotEmpty &&
        allowed.subjectIds.isNotEmpty &&
        !allowed.subjectIds.contains(subjectId)) {
      throw PermissionDeniedException(
        PermissionCodes.attendanceMark,
        userId: uid,
        departmentId: null,
      );
    }
  }

  // -------------------------------------------------------------------------
  // RBAC & department-scoping helpers
  // -------------------------------------------------------------------------

  /// Resolves the target department ID from [departmentId], [sessionId],
  /// [studentId], or [classId]. Returns `null` when no department is linked.
  Future<String?> _resolveDepartmentId(
    dynamic db, {
    String? departmentId,
    String? sessionId,
    String? studentId,
    String? classId,
  }) async {
    if (departmentId != null && departmentId.isNotEmpty) {
      return departmentId;
    }

    String? resolvedClassId = classId;

    if (sessionId != null && sessionId.isNotEmpty) {
      final sessionRows = await db.query(
        'attendance_sessions',
        columns: ['department_id', 'class_id'],
        where: 'id = ? AND is_deleted = 0',
        whereArgs: [sessionId],
        limit: 1,
      );
      if (sessionRows.isNotEmpty) {
        final sessDept = sessionRows.first['department_id'] as String?;
        if (sessDept != null && sessDept.isNotEmpty) return sessDept;
        final sessClass = sessionRows.first['class_id'] as String?;
        if (sessClass != null && sessClass.isNotEmpty) {
          resolvedClassId ??= sessClass;
        }
      }
    }

    if (studentId != null && studentId.isNotEmpty) {
      final studentRows = await db.query(
        'students',
        columns: ['department_id', 'class_id'],
        where: 'id = ? AND is_deleted = 0',
        whereArgs: [studentId],
        limit: 1,
      );
      if (studentRows.isNotEmpty) {
        final stuDept = studentRows.first['department_id'] as String?;
        if (stuDept != null && stuDept.isNotEmpty) return stuDept;
        final stuClass = studentRows.first['class_id'] as String?;
        if (stuClass != null && stuClass.isNotEmpty) {
          resolvedClassId ??= stuClass;
        }
      }
    }

    if (resolvedClassId != null && resolvedClassId.isNotEmpty) {
      final classRows = await db.query(
        'classes',
        columns: ['department_id'],
        where: 'id = ? AND is_deleted = 0',
        whereArgs: [resolvedClassId],
        limit: 1,
      );
      if (classRows.isNotEmpty) {
        final classDept = classRows.first['department_id'] as String?;
        if (classDept != null && classDept.isNotEmpty) return classDept;
      }
    }

    return null;
  }

  /// Enforces attendance write permission ([PermissionCodes.attendanceMark] for
  /// new records, [PermissionCodes.attendanceEdit] or
  /// [PermissionCodes.attendanceMark] for updates) and department-level scope.
  ///
  /// Fail-closed: throws [PermissionDeniedException] when unauthenticated,
  /// suspended, missing the permission, or outside the user's department(s).
  void _requireAttendanceWritePermission({
    required bool isUpdate,
    String? departmentId,
  }) {
    final uid = PermissionService.instance.currentUserId;
    final primaryCode = isUpdate
        ? PermissionCodes.attendanceEdit
        : PermissionCodes.attendanceMark;

    if (uid == null || PermissionService.instance.isUserSuspended(uid)) {
      throw PermissionDeniedException(
        primaryCode,
        userId: uid,
        departmentId: departmentId,
      );
    }

    if (isUpdate) {
      if (!PermissionService.instance.hasPermission(
        PermissionCodes.attendanceMark,
        departmentId: departmentId,
      )) {
        PermissionService.instance.requirePermission(
          PermissionCodes.attendanceEdit,
          departmentId: departmentId,
        );
      }
    } else {
      PermissionService.instance.requirePermission(
        PermissionCodes.attendanceMark,
        departmentId: departmentId,
      );
    }

    if (!PermissionService.instance.canAccessDepartment(departmentId)) {
      throw PermissionDeniedException(
        primaryCode,
        userId: uid,
        departmentId: departmentId,
      );
    }
  }

  // -------------------------------------------------------------------------
  // Upsert methods
  // -------------------------------------------------------------------------
  Future<void> upsertAttendanceForSession({
    required String sessionId,
    required String studentId,
    required AttendanceStatus status,
    DateTime? checkInTime,
    bool isOverride = false,
  }) async {
    final db = await _dbHelper.database;
    final existing = await db.query(
      'attendance_records',
      where: 'session_id = ? AND student_id = ?',
      whereArgs: [sessionId, studentId],
      limit: 1,
    );

    final departmentId = await _resolveDepartmentId(
      db,
      sessionId: sessionId,
      studentId: studentId,
    );
    _requireAttendanceWritePermission(
      isUpdate: existing.isNotEmpty,
      departmentId: departmentId,
    );

    // Authorize class/subject access for non-institute-wide / non-department-wide users.
    // Resolve classId/subjectId from the session.
    final sessionRows = await db.query(
      'attendance_sessions',
      where: 'id = ? AND is_deleted = 0',
      whereArgs: [sessionId],
      limit: 1,
    );
    if (sessionRows.isNotEmpty) {
      final sclassId = sessionRows.first['class_id'] as String?;
      final ssubjectId = sessionRows.first['subject_id'] as String?;
      if (sclassId != null && ssubjectId != null) {
        await ensureClassAndSubjectAuthorized(sclassId, ssubjectId);
      }
    }

    final sessionDate = sessionRows.isNotEmpty
        ? sessionRows.first['session_date'] as String?
        : null;
    final recordDate = (sessionDate != null && sessionDate.isNotEmpty)
        ? sessionDate
        : AppDateUtils.dateKey(DateTime.now());

    final now = DateTime.now().toUtc().toIso8601String();
    if (existing.isNotEmpty) {
      await db.update(
        'attendance_records',
        {
          'status': status.name,
          if (checkInTime != null)
            'check_in_time': checkInTime.toUtc().toIso8601String(),
          'updated_at': now,
          'sync_status': 'PENDING',
        },
        where: 'session_id = ? AND student_id = ?',
        whereArgs: [sessionId, studentId],
      );
    } else {
      await db.insert('attendance_records', {
        'id': UuidUtils.deterministic(
          'attendance_records',
          '$sessionId|$studentId',
        ),
        'session_id': sessionId,
        'student_id': studentId,
        'date': recordDate,
        'status': status.name,
        if (checkInTime != null)
          'check_in_time': checkInTime.toUtc().toIso8601String(),
        'created_at': now,
        'updated_at': now,
        'sync_status': 'PENDING',
        'is_deleted': 0,
      });
    }
    SyncService.instance.schedulePush(
      'attendance_records',
      idColumn: 'id',
      idValue: existing.isNotEmpty
          ? existing.first['id'] as String
          : UuidUtils.deterministic(
              'attendance_records',
              '$sessionId|$studentId',
            ),
    );
  }

  Future<void> upsertAttendance({
    required String studentId,
    required DateTime date,
    required AttendanceStatus status,
    DateTime? checkInTime,
    DateTime? checkOutTime,
  }) async {
    final db = await _dbHelper.database;
    final dateStr = AppDateUtils.dateKey(date);
    final existing = await db.query(
      'attendance_records',
      where: 'student_id = ? AND date = ?',
      whereArgs: [studentId, dateStr],
      limit: 1,
    );

    final departmentId = await _resolveDepartmentId(db, studentId: studentId);
    _requireAttendanceWritePermission(
      isUpdate: existing.isNotEmpty,
      departmentId: departmentId,
    );

    // Enforce class/subject/department scoping on the daily non-session path.
    String? classId;
    String? subjectId;
    final studentRows = await db.query(
      'students',
      columns: ['class_id'],
      where: 'id = ? AND is_deleted = 0',
      whereArgs: [studentId],
      limit: 1,
    );
    if (studentRows.isNotEmpty) {
      classId = studentRows.first['class_id'] as String?;
    }
    if (existing.isNotEmpty) {
      final existingSessionId = existing.first['session_id'] as String?;
      if (existingSessionId != null && existingSessionId.isNotEmpty) {
        final sessionRows = await db.query(
          'attendance_sessions',
          columns: ['class_id', 'subject_id'],
          where: 'id = ? AND is_deleted = 0',
          whereArgs: [existingSessionId],
          limit: 1,
        );
        if (sessionRows.isNotEmpty) {
          final sessClass = sessionRows.first['class_id'] as String?;
          if (sessClass != null && sessClass.isNotEmpty) classId = sessClass;
          final sessSubject = sessionRows.first['subject_id'] as String?;
          if (sessSubject != null && sessSubject.isNotEmpty) {
            subjectId = sessSubject;
          }
        }
      }
    }
    await ensureClassAndSubjectAuthorized(classId ?? '', subjectId ?? '');

    final now = DateTime.now().toUtc().toIso8601String();
    if (existing.isNotEmpty) {
      await db.update(
        'attendance_records',
        {
          'status': status.name,
          if (checkInTime != null)
            'check_in_time': checkInTime.toUtc().toIso8601String(),
          if (checkOutTime != null)
            'check_out_time': checkOutTime.toUtc().toIso8601String(),
          'updated_at': now,
          'sync_status': 'PENDING',
        },
        where: 'id = ?',
        whereArgs: [existing.first['id']],
      );
    } else {
      await db.insert('attendance_records', {
        'id': UuidUtils.deterministic(
          'attendance_records',
          '$studentId|$dateStr',
        ),
        'session_id': null,
        'student_id': studentId,
        'date': dateStr,
        'status': status.name,
        if (checkInTime != null)
          'check_in_time': checkInTime.toUtc().toIso8601String(),
        if (checkOutTime != null)
          'check_out_time': checkOutTime.toUtc().toIso8601String(),
        'created_at': now,
        'updated_at': now,
        'sync_status': 'PENDING',
        'is_deleted': 0,
      });
    }
    SyncService.instance.schedulePush(
      'attendance_records',
      idColumn: 'id',
      idValue: existing.isNotEmpty
          ? existing.first['id'] as String
          : UuidUtils.deterministic(
              'attendance_records',
              '$studentId|$dateStr',
            ),
    );
  }

  // -------------------------------------------------------------------------
  // Core query helpers used by store layer
  // -------------------------------------------------------------------------
  Future<List<Map<String, dynamic>>> getStudentSubjectAnalytics(
    String studentId,
  ) async {
    final db = await _dbHelper.database;
    return await db.rawQuery(
      '''
      SELECT
        sub.id AS subjectId,
        sub.name AS subjectName,
        sub.code AS subjectCode,
        sub.year AS subjectYear,
        sub.subject_type AS subjectType,
        COUNT(DISTINCT sess.id) AS totalSessions,
        SUM(CASE WHEN rec.status IN ('present','late') THEN 1 ELSE 0 END) AS attendedCount,
        SUM(CASE WHEN rec.status = 'present' THEN 1 ELSE 0 END) AS presentCount,
        SUM(CASE WHEN rec.status = 'late' THEN 1 ELSE 0 END) AS lateCount,
        SUM(CASE WHEN rec.status = 'absent' THEN 1 ELSE 0 END) AS absentCount,
        SUM(CASE WHEN rec.status = 'leave' THEN 1 ELSE 0 END) AS leaveCount,
        (SUM(CASE WHEN rec.status IN ('present','late') THEN 1 ELSE 0 END) * 100.0) / NULLIF(COUNT(rec.id), 0) AS attendanceRate
      FROM attendance_sessions sess
      JOIN attendance_records rec ON rec.session_id = sess.id
      JOIN subjects sub ON sub.id = sess.subject_id
      WHERE rec.student_id = ?
        AND rec.is_deleted = 0
        AND sess.is_deleted = 0
      GROUP BY sub.id;
    ''',
      [studentId],
    );
  }

  // -------------------------------------------------------------------------
  // Read-scope helper (dashboard & reporting queries)
  // -------------------------------------------------------------------------

  /// Resolves the caller's read scope for dashboard KPIs, charts, reports, and
  /// PDF exports. Strictly fail-closed:
  ///   * Unauthenticated / suspended users -> `isDenied: true`.
  ///   * Institute-wide roles (`isInstituteWide` or code in
  ///     [Role.instituteWideCodes]) -> `isInstituteWide: true`.
  ///   * Department-scoped staff roles (`hod` / custom roles) holding at least
  ///     one of `attendance.view`, `dashboard.view`, or `report.view` on 1+
  ///     assigned department(s) -> scoped to those departments. Zero authorized
  ///     departments -> `isDenied: true`.
  ///   * Regular teachers -> linked via `teachers.user_id = currentUserId` and
  ///     scoped to assigned `subjects` / `timetable_slots`. Unlinked teachers
  ///     or teachers with no assignments -> `isDenied: true` (0 counts instead
  ///     of institute-wide raw SQL totals).
  Future<
    ({
      bool isDenied,
      bool isInstituteWide,
      bool isTeacherScoped,
      Set<String> departmentIds,
      Set<String> classIds,
      Set<String> subjectIds,
    })
  >
  _resolvePermissionReadScope() async {
    final uid = PermissionService.instance.currentUserId;
    if (uid == null || PermissionService.instance.isUserSuspended(uid)) {
      return (
        isDenied: true,
        isInstituteWide: false,
        isTeacherScoped: false,
        departmentIds: const <String>{},
        classIds: const <String>{},
        subjectIds: const <String>{},
      );
    }

    final roleIds = PermissionService.instance.roleIdsForUser(uid);
    if (roleIds.isEmpty) {
      return (
        isDenied: true,
        isInstituteWide: false,
        isTeacherScoped: false,
        departmentIds: const <String>{},
        classIds: const <String>{},
        subjectIds: const <String>{},
      );
    }

    final hasInstituteWide = roleIds.any((rid) {
      final role =
          PermissionService.instance.roleById(rid) ??
          PermissionService.instance.roleByCode(rid);
      return role != null &&
          !role.isDeleted &&
          (role.isInstituteWide ||
              role.code == 'admin' ||
              role.code == 'super_admin');
    });
    if (hasInstituteWide) {
      return (
        isDenied: false,
        isInstituteWide: true,
        isTeacherScoped: false,
        departmentIds: const <String>{},
        classIds: const <String>{},
        subjectIds: const <String>{},
      );
    }

    final db = await _dbHelper.database;

    final hasDeptScopedRole = roleIds.any((rid) {
      final role =
          PermissionService.instance.roleById(rid) ??
          PermissionService.instance.roleByCode(rid);
      return role != null &&
          !role.isDeleted &&
          (role.code == 'hod' || role.isCustom);
    });
    if (hasDeptScopedRole) {
      final depts = PermissionService.instance.departmentIdsForUser(uid);
      final authorizedDepts = depts
          .where(
            (d) =>
                PermissionService.instance.hasPermission(
                  PermissionCodes.attendanceView,
                  departmentId: d,
                ) ||
                PermissionService.instance.hasPermission(
                  PermissionCodes.dashboardView,
                  departmentId: d,
                ) ||
                PermissionService.instance.hasPermission(
                  PermissionCodes.reportView,
                  departmentId: d,
                ),
          )
          .toSet();
      if (authorizedDepts.isEmpty) {
        return (
          isDenied: true,
          isInstituteWide: false,
          isTeacherScoped: false,
          departmentIds: const <String>{},
          classIds: const <String>{},
          subjectIds: const <String>{},
        );
      }

      final deptList = authorizedDepts.toList();
      final placeholders = List.filled(deptList.length, '?').join(', ');
      final classIds = <String>{};
      final subjectIds = <String>{};

      final classRows = await db.query(
        'classes',
        columns: ['id'],
        where: 'department_id IN ($placeholders) AND is_deleted = 0',
        whereArgs: deptList,
      );
      for (final row in classRows) {
        final id = row['id'] as String?;
        if (id != null && id.isNotEmpty) classIds.add(id);
      }

      final subjectRows = await db.query(
        'subjects',
        columns: ['id'],
        where: 'department_id IN ($placeholders) AND is_deleted = 0',
        whereArgs: deptList,
      );
      for (final row in subjectRows) {
        final id = row['id'] as String?;
        if (id != null && id.isNotEmpty) subjectIds.add(id);
      }

      return (
        isDenied: false,
        isInstituteWide: false,
        isTeacherScoped: false,
        departmentIds: authorizedDepts,
        classIds: classIds,
        subjectIds: subjectIds,
      );
    }

    // Regular teacher (or non-dept-scoped user): require linked teacher row.
    final teacherRows = await db.query(
      'teachers',
      columns: ['id'],
      where: 'user_id = ? AND is_deleted = 0',
      whereArgs: [uid],
      limit: 1,
    );
    if (teacherRows.isEmpty) {
      return (
        isDenied: true,
        isInstituteWide: false,
        isTeacherScoped: true,
        departmentIds: const <String>{},
        classIds: const <String>{},
        subjectIds: const <String>{},
      );
    }
    final teacherId = teacherRows.first['id'] as String;

    final classIds = <String>{};
    final subjectIds = <String>{};

    final subjectRows = await db.query(
      'subjects',
      columns: ['id', 'class_id'],
      where: 'teacher_id = ? AND is_deleted = 0',
      whereArgs: [teacherId],
    );
    for (final row in subjectRows) {
      final sid = row['id'] as String?;
      if (sid != null && sid.isNotEmpty) subjectIds.add(sid);
      final cid = row['class_id'] as String?;
      if (cid != null && cid.isNotEmpty) classIds.add(cid);
    }

    final ttRows = await db.query(
      'timetable_slots',
      columns: ['class_id', 'subject_id'],
      where: 'teacher_id = ? AND is_deleted = 0',
      whereArgs: [teacherId],
    );
    for (final row in ttRows) {
      final cid = row['class_id'] as String?;
      if (cid != null && cid.isNotEmpty) classIds.add(cid);
      final sid = row['subject_id'] as String?;
      if (sid != null && sid.isNotEmpty) subjectIds.add(sid);
    }

    if (classIds.isEmpty && subjectIds.isEmpty) {
      return (
        isDenied: true,
        isInstituteWide: false,
        isTeacherScoped: true,
        departmentIds: const <String>{},
        classIds: const <String>{},
        subjectIds: const <String>{},
      );
    }

    return (
      isDenied: false,
      isInstituteWide: false,
      isTeacherScoped: true,
      departmentIds: const <String>{},
      classIds: classIds,
      subjectIds: subjectIds,
    );
  }

  Future<
    ({
      bool isDenied,
      bool isInstituteWide,
      bool isTeacherScoped,
      Set<String> departmentIds,
      Set<String> classIds,
      Set<String> subjectIds,
    })
  >
  _resolveReadScope({AttendanceReadScope? requestedScope}) async {
    final authorizedScope = await _resolvePermissionReadScope();
    if (requestedScope == null) return authorizedScope;
    if (authorizedScope.isDenied || requestedScope.isDenied) {
      return (
        isDenied: true,
        isInstituteWide: false,
        isTeacherScoped: false,
        departmentIds: const <String>{},
        classIds: const <String>{},
        subjectIds: const <String>{},
      );
    }

    if (authorizedScope.isInstituteWide) {
      if (requestedScope.isInstituteWide) return authorizedScope;
      if (requestedScope.isTeacherScoped) {
        if (requestedScope.classIds.isEmpty &&
            requestedScope.subjectIds.isEmpty) {
          return _deniedReadScope();
        }
        return (
          isDenied: false,
          isInstituteWide: false,
          isTeacherScoped: true,
          departmentIds: const <String>{},
          classIds: requestedScope.classIds,
          subjectIds: requestedScope.subjectIds,
        );
      }
      if (requestedScope.departmentIds.isNotEmpty) {
        return (
          isDenied: false,
          isInstituteWide: false,
          isTeacherScoped: false,
          departmentIds: requestedScope.departmentIds,
          classIds: requestedScope.classIds,
          subjectIds: requestedScope.subjectIds,
        );
      }
      return _deniedReadScope();
    }

    if (requestedScope.isInstituteWide) return authorizedScope;

    if (authorizedScope.isTeacherScoped && requestedScope.isTeacherScoped) {
      final classIds = authorizedScope.classIds.intersection(
        requestedScope.classIds,
      );
      final subjectIds = authorizedScope.subjectIds.intersection(
        requestedScope.subjectIds,
      );
      if (classIds.isEmpty && subjectIds.isEmpty) return _deniedReadScope();
      return (
        isDenied: false,
        isInstituteWide: false,
        isTeacherScoped: true,
        departmentIds: const <String>{},
        classIds: classIds,
        subjectIds: subjectIds,
      );
    }

    if (!authorizedScope.isTeacherScoped &&
        !requestedScope.isTeacherScoped &&
        requestedScope.departmentIds.isNotEmpty) {
      final departmentIds = authorizedScope.departmentIds.intersection(
        requestedScope.departmentIds,
      );
      if (departmentIds.isEmpty) return _deniedReadScope();
      return (
        isDenied: false,
        isInstituteWide: false,
        isTeacherScoped: false,
        departmentIds: departmentIds,
        classIds: authorizedScope.classIds.intersection(
          requestedScope.classIds,
        ),
        subjectIds: authorizedScope.subjectIds.intersection(
          requestedScope.subjectIds,
        ),
      );
    }

    return _deniedReadScope();
  }

  ({
    bool isDenied,
    bool isInstituteWide,
    bool isTeacherScoped,
    Set<String> departmentIds,
    Set<String> classIds,
    Set<String> subjectIds,
  })
  _deniedReadScope() => (
    isDenied: true,
    isInstituteWide: false,
    isTeacherScoped: false,
    departmentIds: const <String>{},
    classIds: const <String>{},
    subjectIds: const <String>{},
  );

  String _inPlaceholders(int count) => List.filled(count, '?').join(', ');

  /// Appends a SQL WHERE predicate + bind args scoping attendance records
  /// (aliased [recAlias], optionally joined to `attendance_sessions` as
  /// [sessAlias], `students` as [stuAlias], and `classes` as [clsAlias]).
  void _appendRecordScopeClause({
    required ({
      bool isDenied,
      bool isInstituteWide,
      bool isTeacherScoped,
      Set<String> departmentIds,
      Set<String> classIds,
      Set<String> subjectIds,
    })
    scope,
    required List<String> conditions,
    required List<dynamic> args,
    String recAlias = 'r',
    String sessAlias = 'sess',
    String stuAlias = 'st',
    String clsAlias = 'c',
  }) {
    if (scope.isInstituteWide) return;
    if (scope.isDenied) {
      conditions.add('1 = 0');
      return;
    }
    if (scope.isTeacherScoped) {
      final parts = <String>[];
      if (scope.subjectIds.isNotEmpty) {
        parts.add(
          '$sessAlias.subject_id IN (${_inPlaceholders(scope.subjectIds.length)})',
        );
        args.addAll(scope.subjectIds);
      }
      if (scope.classIds.isNotEmpty) {
        parts.add(
          '($recAlias.session_id IS NULL AND $stuAlias.class_id IN (${_inPlaceholders(scope.classIds.length)}))',
        );
        args.addAll(scope.classIds);
      }
      conditions.add(parts.isEmpty ? '1 = 0' : '(${parts.join(' OR ')})');
      return;
    }
    if (scope.departmentIds.isNotEmpty) {
      conditions.add(
        "COALESCE(NULLIF($sessAlias.department_id, ''), NULLIF($stuAlias.department_id, ''), $clsAlias.department_id) IN (${_inPlaceholders(scope.departmentIds.length)})",
      );
      args.addAll(scope.departmentIds);
      return;
    }
    conditions.add('1 = 0');
  }

  Future<List<AttendanceRecord>> getForDate(DateTime date) async {
    final scope = await _resolveReadScope();
    if (scope.isDenied) return const [];

    final db = await _dbHelper.database;
    final dateStr = AppDateUtils.dateKey(date);
    final conditions = <String>[
      'a.date = ?',
      'a.is_deleted = 0',
      's.is_deleted = 0',
    ];
    final args = <dynamic>[dateStr];
    _appendRecordScopeClause(
      scope: scope,
      conditions: conditions,
      args: args,
      recAlias: 'a',
      sessAlias: 'sess',
      stuAlias: 's',
      clsAlias: 'c',
    );

    final rows = await db.rawQuery('''
      SELECT a.id, a.session_id, a.student_id, a.date, a.status,
        a.check_in_time, a.check_out_time,
        a.created_at, a.updated_at, a.sync_status, a.is_deleted,
        s.name AS student_name, s.roll_number, s.class_id
      FROM attendance_records a
      INNER JOIN students s ON s.id = a.student_id
      LEFT JOIN attendance_sessions sess
        ON sess.id = a.session_id AND sess.is_deleted = 0
      LEFT JOIN classes c
        ON c.id = COALESCE(sess.class_id, s.class_id) AND c.is_deleted = 0
      WHERE ${conditions.join(' AND ')}
      ORDER BY s.name ASC;
    ''', args);
    return rows.map(AttendanceRecord.fromMap).toList();
  }

  Future<String> ensureSession({
    required String departmentId,
    required String academicSessionId,
    required String classId,
    required String year,
    required String subjectId,
    required DateTime date,
    String subjectCode = '',
    String? teacherId,
    String remarks = '',
  }) async {
    final db = await _dbHelper.database;
    final resolvedDeptId = await _resolveDepartmentId(
      db,
      departmentId: departmentId,
      classId: classId,
    );
    _requireAttendanceWritePermission(
      isUpdate: false,
      departmentId: resolvedDeptId,
    );

    // Authorize class/subject access for non-institute-wide / non-department-wide users.
    await ensureClassAndSubjectAuthorized(classId, subjectId);

    final dateStr = AppDateUtils.dateKey(date);
    final sessionId = sessionIdFor(
      academicSessionId: academicSessionId,
      classId: classId,
      subjectId: subjectId,
      date: date,
    );
    final existing = await db.query(
      'attendance_sessions',
      where: 'id = ?',
      whereArgs: [sessionId],
      limit: 1,
    );
    if (existing.isEmpty) {
      final now = DateTime.now().toUtc().toIso8601String();
      await db.insert('attendance_sessions', {
        'id': sessionId,
        'subject_code': subjectCode,
        'department_id': departmentId,
        'faculty_id': teacherId ?? '',
        'session_date': dateStr,
        'academic_session_id': academicSessionId,
        'class_id': classId,
        'year': year,
        'subject_id': subjectId,
        'remarks': remarks,
        'created_at': now,
        'updated_at': now,
        'sync_status': 'PENDING',
        'is_deleted': 0,
      });
      SyncService.instance.schedulePush(
        'attendance_sessions',
        idColumn: 'id',
        idValue: sessionId,
      );
    }
    return sessionId;
  }

  Future<List<AttendanceRecord>> getForSession(String sessionId) async {
    final db = await _dbHelper.database;
    final rows = await db.rawQuery(
      '''
      SELECT a.id, a.session_id, a.student_id, a.date, a.status,
        a.check_in_time, a.check_out_time,
        a.created_at, a.updated_at, a.sync_status, a.is_deleted,
        s.name AS student_name, s.roll_number, s.class_id
      FROM attendance_records a
      INNER JOIN students s ON s.id = a.student_id
      WHERE a.session_id = ? AND a.is_deleted = 0 AND s.is_deleted = 0
      ORDER BY s.name ASC;
    ''',
      [sessionId],
    );
    return rows.map(AttendanceRecord.fromMap).toList();
  }

  static const Duration defaultEditDeadline = Duration(hours: 24);

  Future<bool> isSessionLocked(
    String sessionId, {
    Duration deadline = defaultEditDeadline,
  }) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'attendance_sessions',
      where: 'id = ?',
      whereArgs: [sessionId],
    );
    if (rows.isEmpty) return true;
    final createdAt = DateTime.tryParse(
      rows.first['created_at'] as String? ?? '',
    );
    if (createdAt == null) return true;
    return DateTime.now().toUtc().difference(createdAt) > deadline;
  }

  // -------------------------------------------------------------------------
  // Dashboard / reporting queries (all scoped & fail-closed)
  // -------------------------------------------------------------------------
  Future<int> getTodayLateCount() async {
    final scope = await _resolveReadScope();
    if (scope.isDenied) return 0;

    final db = await _dbHelper.database;
    final today = AppDateUtils.dateKey(DateTime.now());
    final conditions = <String>[
      'r.date = ?',
      "r.status = 'late'",
      'r.is_deleted = 0',
      'st.is_deleted = 0',
    ];
    final args = <dynamic>[today];
    _appendRecordScopeClause(scope: scope, conditions: conditions, args: args);

    final result = await db.rawQuery('''
      SELECT COUNT(*) AS cnt
      FROM attendance_records r
      INNER JOIN students st ON st.id = r.student_id
      LEFT JOIN attendance_sessions sess
        ON sess.id = r.session_id AND sess.is_deleted = 0
      LEFT JOIN classes c
        ON c.id = COALESCE(sess.class_id, st.class_id) AND c.is_deleted = 0
      WHERE ${conditions.join(' AND ')}
    ''', args);
    return (result.first['cnt'] as num?)?.toInt() ?? 0;
  }

  Future<Map<String, int>> getTodayOverview({
    AttendanceReadScope? requestedScope,
  }) async {
    final scope = await _resolveReadScope(requestedScope: requestedScope);
    if (scope.isDenied) return const {};

    final db = await _dbHelper.database;
    final today = AppDateUtils.dateKey(DateTime.now());
    final conditions = <String>[
      'r.date = ?',
      'r.is_deleted = 0',
      'st.is_deleted = 0',
    ];
    final args = <dynamic>[today];
    _appendRecordScopeClause(scope: scope, conditions: conditions, args: args);

    final rows = await db.rawQuery('''
      SELECT r.status, COUNT(*) AS cnt
      FROM attendance_records r
      INNER JOIN students st ON st.id = r.student_id
      LEFT JOIN attendance_sessions sess
        ON sess.id = r.session_id AND sess.is_deleted = 0
      LEFT JOIN classes c
        ON c.id = COALESCE(sess.class_id, st.class_id) AND c.is_deleted = 0
      WHERE ${conditions.join(' AND ')}
      GROUP BY r.status
    ''', args);
    final map = <String, int>{};
    for (final r in rows) {
      final status = r['status'] as String?;
      if (status != null) {
        map[status] = (r['cnt'] as num?)?.toInt() ?? 0;
      }
    }
    return map;
  }

  Future<List<Map<String, int>>> getWeeklyStats({
    AttendanceReadScope? requestedScope,
  }) async {
    final scope = await _resolveReadScope(requestedScope: requestedScope);
    if (scope.isDenied) return const [];

    final db = await _dbHelper.database;
    final now = DateTime.now();
    // Monday..Friday of the current week.
    final monday = DateTime(
      now.year,
      now.month,
      now.day,
    ).subtract(Duration(days: now.weekday - DateTime.monday));
    final friday = monday.add(const Duration(days: 4));
    final startKey = AppDateUtils.dateKey(monday);
    final endKey = AppDateUtils.dateKey(friday);

    final conditions = <String>[
      'r.date >= ?',
      'r.date <= ?',
      'r.is_deleted = 0',
      'st.is_deleted = 0',
    ];
    final args = <dynamic>[startKey, endKey];
    _appendRecordScopeClause(scope: scope, conditions: conditions, args: args);

    final rows = await db.rawQuery('''
      SELECT
        r.date,
        SUM(CASE WHEN r.status IN ('present','late') THEN 1 ELSE 0 END) AS present_cnt,
        SUM(CASE WHEN r.status = 'absent' THEN 1 ELSE 0 END) AS absent_cnt,
        SUM(CASE WHEN r.status = 'late' THEN 1 ELSE 0 END) AS late_cnt,
        SUM(CASE WHEN r.status = 'leave' THEN 1 ELSE 0 END) AS leave_cnt
      FROM attendance_records r
      INNER JOIN students st ON st.id = r.student_id
      LEFT JOIN attendance_sessions sess
        ON sess.id = r.session_id AND sess.is_deleted = 0
      LEFT JOIN classes c
        ON c.id = COALESCE(sess.class_id, st.class_id) AND c.is_deleted = 0
      WHERE ${conditions.join(' AND ')}
      GROUP BY r.date
      ORDER BY r.date ASC
    ''', args);

    final byDate = <String, Map<String, int>>{};
    for (final r in rows) {
      final dateKey = r['date'] as String?;
      if (dateKey == null) continue;
      byDate[dateKey] = {
        'present': (r['present_cnt'] as num?)?.toInt() ?? 0,
        'absent': (r['absent_cnt'] as num?)?.toInt() ?? 0,
        'late': (r['late_cnt'] as num?)?.toInt() ?? 0,
        'leave': (r['leave_cnt'] as num?)?.toInt() ?? 0,
      };
    }

    return List.generate(5, (i) {
      final key = AppDateUtils.dateKey(monday.add(Duration(days: i)));
      return byDate[key] ??
          const {'present': 0, 'absent': 0, 'late': 0, 'leave': 0};
    });
  }

  Future<Map<AttendanceStatus, int>> getMonthlyDistribution({
    AttendanceReadScope? requestedScope,
  }) async {
    final scope = await _resolveReadScope(requestedScope: requestedScope);
    if (scope.isDenied) return const {};

    final db = await _dbHelper.database;
    final now = DateTime.now();
    final startKey = '${now.year}-${now.month.toString().padLeft(2, '0')}-01';
    final conditions = <String>[
      'r.date >= ?',
      'r.is_deleted = 0',
      'st.is_deleted = 0',
    ];
    final args = <dynamic>[startKey];
    _appendRecordScopeClause(scope: scope, conditions: conditions, args: args);

    final rows = await db.rawQuery('''
      SELECT r.status, COUNT(*) AS cnt
      FROM attendance_records r
      INNER JOIN students st ON st.id = r.student_id
      LEFT JOIN attendance_sessions sess
        ON sess.id = r.session_id AND sess.is_deleted = 0
      LEFT JOIN classes c
        ON c.id = COALESCE(sess.class_id, st.class_id) AND c.is_deleted = 0
      WHERE ${conditions.join(' AND ')}
      GROUP BY r.status
    ''', args);
    final map = <AttendanceStatus, int>{};
    for (final r in rows) {
      final statusStr = r['status'] as String?;
      if (statusStr == null) continue;
      final status = AttendanceStatus.values.firstWhere(
        (e) => e.name == statusStr,
        orElse: () => AttendanceStatus.present,
      );
      map[status] = (r['cnt'] as num?)?.toInt() ?? 0;
    }
    return map;
  }

  Future<List<AttendanceRecord>> getRecentActivity({
    int limit = 5,
    AttendanceReadScope? requestedScope,
  }) async {
    final scope = await _resolveReadScope(requestedScope: requestedScope);
    if (scope.isDenied) return const [];

    final db = await _dbHelper.database;
    final conditions = <String>['r.is_deleted = 0', 'st.is_deleted = 0'];
    final args = <dynamic>[];
    _appendRecordScopeClause(scope: scope, conditions: conditions, args: args);
    args.add(limit);

    final rows = await db.rawQuery('''
      SELECT r.*, st.name AS student_name, st.roll_number, st.class_id
      FROM attendance_records r
      INNER JOIN students st ON st.id = r.student_id
      LEFT JOIN attendance_sessions sess
        ON sess.id = r.session_id AND sess.is_deleted = 0
      LEFT JOIN classes c
        ON c.id = COALESCE(sess.class_id, st.class_id) AND c.is_deleted = 0
      WHERE ${conditions.join(' AND ')}
      ORDER BY r.created_at DESC
      LIMIT ?
    ''', args);
    return rows.map(AttendanceRecord.fromMap).toList();
  }

  Future<List<Map<String, dynamic>>> getMonthlyTrend({
    int months = 6,
    AttendanceReadScope? requestedScope,
  }) async {
    final scope = await _resolveReadScope(requestedScope: requestedScope);
    if (scope.isDenied) return const [];

    final db = await _dbHelper.database;
    final now = DateTime.now();
    final safeMonths = months < 1 ? 1 : months;
    final startMonth = DateTime(now.year, now.month - (safeMonths - 1), 1);
    final startKey = AppDateUtils.dateKey(startMonth);

    final conditions = <String>[
      'r.date >= ?',
      'r.is_deleted = 0',
      'st.is_deleted = 0',
    ];
    final args = <dynamic>[startKey];
    _appendRecordScopeClause(scope: scope, conditions: conditions, args: args);

    final rows = await db.rawQuery('''
      SELECT
        strftime('%Y-%m', r.date) AS month,
        COUNT(r.id) AS cnt,
        COUNT(r.id) AS total,
        SUM(CASE WHEN r.status IN ('present','late') THEN 1 ELSE 0 END) AS attended,
        (SUM(CASE WHEN r.status IN ('present','late') THEN 1 ELSE 0 END) * 100.0)
          / NULLIF(COUNT(r.id), 0) AS rate
      FROM attendance_records r
      INNER JOIN students st ON st.id = r.student_id
      LEFT JOIN attendance_sessions sess
        ON sess.id = r.session_id AND sess.is_deleted = 0
      LEFT JOIN classes c
        ON c.id = COALESCE(sess.class_id, st.class_id) AND c.is_deleted = 0
      WHERE ${conditions.join(' AND ')}
      GROUP BY month
      ORDER BY month ASC
    ''', args);

    return rows.map((r) {
      final total = (r['total'] as num?)?.toInt() ?? 0;
      final attended = (r['attended'] as num?)?.toInt() ?? 0;
      final rawRate = (r['rate'] as num?)?.toDouble();
      final rate = (rawRate != null && rawRate.isFinite)
          ? rawRate
          : (total > 0 ? attended * 100.0 / total : 0.0);
      return <String, dynamic>{
        'month': r['month']?.toString() ?? '',
        'cnt': total,
        'total': total,
        'attended': attended,
        'rate': rate,
      };
    }).toList();
  }

  Future<List<Map<String, dynamic>>> getClassComparison({
    AttendanceReadScope? requestedScope,
  }) async {
    final scope = await _resolveReadScope(requestedScope: requestedScope);
    if (scope.isDenied) return const [];

    final db = await _dbHelper.database;
    final conditions = <String>['c.is_deleted = 0'];
    final args = <dynamic>[];
    if (!scope.isInstituteWide) {
      if (scope.isTeacherScoped) {
        if (scope.subjectIds.isNotEmpty) {
          conditions.add(
            's.subject_id IN (${_inPlaceholders(scope.subjectIds.length)})',
          );
          args.addAll(scope.subjectIds);
        } else if (scope.classIds.isNotEmpty) {
          conditions.add('c.id IN (${_inPlaceholders(scope.classIds.length)})');
          args.addAll(scope.classIds);
        } else {
          return const [];
        }
      } else if (scope.departmentIds.isNotEmpty) {
        conditions.add(
          'c.department_id IN (${_inPlaceholders(scope.departmentIds.length)})',
        );
        args.addAll(scope.departmentIds);
      } else {
        return const [];
      }
    }

    final rows = await db.rawQuery('''
      SELECT
        c.id AS classId,
        c.name AS className,
        c.department_id AS departmentId,
        COUNT(r.id) AS total,
        SUM(CASE WHEN r.status IN ('present','late') THEN 1 ELSE 0 END) AS attended,
        (SUM(CASE WHEN r.status IN ('present','late') THEN 1 ELSE 0 END) * 100.0)
          / NULLIF(COUNT(r.id), 0) AS attendanceRate
      FROM classes c
      JOIN attendance_sessions s ON s.class_id = c.id AND s.is_deleted = 0
      JOIN attendance_records r ON r.session_id = s.id AND r.is_deleted = 0
      WHERE ${conditions.join(' AND ')}
      GROUP BY c.id
      ORDER BY c.name ASC;
    ''', args);

    return rows.map((r) {
      final total = (r['total'] as num?)?.toInt() ?? 0;
      final attended = (r['attended'] as num?)?.toInt() ?? 0;
      final rawRate = (r['attendanceRate'] as num?)?.toDouble();
      final rate = (rawRate != null && rawRate.isFinite)
          ? rawRate
          : (total > 0 ? attended * 100.0 / total : 0.0);
      return <String, dynamic>{
        'classId': r['classId']?.toString() ?? '',
        'className': r['className']?.toString() ?? 'Unknown',
        'departmentId': r['departmentId']?.toString(),
        'total': total,
        'attended': attended,
        'attendanceRate': rate,
        'rate': rate,
      };
    }).toList();
  }

  Future<List<Map<String, dynamic>>> getTopAttenders({
    int limit = 5,
    AttendanceReadScope? requestedScope,
  }) async {
    final scope = await _resolveReadScope(requestedScope: requestedScope);
    if (scope.isDenied) return const [];

    final db = await _dbHelper.database;
    final conditions = <String>['st.is_deleted = 0', 'r.is_deleted = 0'];
    final args = <dynamic>[];
    _appendRecordScopeClause(scope: scope, conditions: conditions, args: args);
    args.add(limit);

    final rows = await db.rawQuery('''
      SELECT
        st.id,
        st.name,
        st.class_id AS classId,
        st.department_id AS departmentId,
        COALESCE(c.name, 'Unassigned') AS className,
        COUNT(r.id) AS totalSessions,
        SUM(CASE WHEN r.status IN ('present','late') THEN 1 ELSE 0 END) AS attendedSessions,
        SUM(CASE WHEN r.status = 'present' THEN 1 ELSE 0 END) AS presentCount
      FROM students st
      JOIN attendance_records r ON r.student_id = st.id
      LEFT JOIN attendance_sessions sess
        ON sess.id = r.session_id AND sess.is_deleted = 0
      LEFT JOIN classes c
        ON c.id = COALESCE(sess.class_id, st.class_id) AND c.is_deleted = 0
      WHERE ${conditions.join(' AND ')}
      GROUP BY st.id
      HAVING totalSessions > 0
      ORDER BY (attendedSessions * 100.0 / totalSessions) DESC, attendedSessions DESC
      LIMIT ?
    ''', args);

    return rows.map((r) {
      final total = (r['totalSessions'] as num?)?.toInt() ?? 0;
      final attended = (r['attendedSessions'] as num?)?.toInt() ?? 0;
      final present = (r['presentCount'] as num?)?.toInt() ?? 0;
      final rate = total > 0
          ? double.parse((attended * 100.0 / total).toStringAsFixed(1))
          : 0.0;
      final onTimeRate = total > 0
          ? double.parse((present * 100.0 / total).toStringAsFixed(1))
          : 0.0;
      return <String, dynamic>{
        'id': r['id']?.toString() ?? '',
        'name': r['name']?.toString() ?? 'Unknown',
        'classId': r['classId']?.toString(),
        'className': r['className']?.toString() ?? 'Unassigned',
        'departmentId': r['departmentId']?.toString(),
        'totalSessions': total,
        'attendedSessions': attended,
        'presentCount': present,
        'attendanceRate': rate,
        'rate': rate,
        'onTimeRate': onTimeRate,
      };
    }).toList();
  }

  Future<List<Map<String, dynamic>>> getSubjectSessionHistory(
    String subjectId,
  ) async {
    final scope = await _resolveReadScope();
    if (scope.isDenied) return const [];
    if (!scope.isInstituteWide && !scope.subjectIds.contains(subjectId)) {
      return const [];
    }

    final db = await _dbHelper.database;
    final rows = await db.rawQuery(
      '''
      SELECT
        s.id,
        s.session_date,
        s.session_date AS sessionDate,
        s.department_id AS departmentId,
        s.created_at AS createdAt,
        s.remarks,
        COUNT(r.id) AS totalMarked,
        SUM(CASE WHEN r.status = 'present' THEN 1 ELSE 0 END) AS presentCount,
        SUM(CASE WHEN r.status = 'late' THEN 1 ELSE 0 END) AS lateCount,
        SUM(CASE WHEN r.status = 'absent' THEN 1 ELSE 0 END) AS absentCount,
        SUM(CASE WHEN r.status = 'leave' THEN 1 ELSE 0 END) AS leaveCount,
        (SUM(CASE WHEN r.status IN ('present','late') THEN 1 ELSE 0 END) * 100.0)
          / NULLIF(COUNT(r.id), 0) AS attendanceRate
      FROM attendance_sessions s
      LEFT JOIN attendance_records r ON r.session_id = s.id AND r.is_deleted = 0
      WHERE s.subject_id = ? AND s.is_deleted = 0
      GROUP BY s.id
      ORDER BY s.session_date DESC;
    ''',
      [subjectId],
    );
    return rows;
  }

  Future<List<Map<String, dynamic>>> getSubjectAttendanceByStudent({
    required String subjectId,
    String? classId,
  }) async {
    final scope = await _resolveReadScope();
    if (scope.isDenied) return const [];
    if (!scope.isInstituteWide) {
      if (!scope.subjectIds.contains(subjectId)) return const [];
      if (classId != null && !scope.classIds.contains(classId)) return const [];
    }

    final db = await _dbHelper.database;
    final whereClause = classId != null ? 'AND s.class_id = ?' : '';
    final args = <dynamic>[subjectId];
    if (classId != null) args.add(classId);
    final rows = await db.rawQuery('''
      SELECT st.id AS studentId, st.name, r.status, r.date
      FROM attendance_records r
      JOIN attendance_sessions s ON r.session_id = s.id AND s.is_deleted = 0
      JOIN students st ON r.student_id = st.id AND st.is_deleted = 0
      WHERE s.subject_id = ? $whereClause AND r.is_deleted = 0
      ORDER BY st.name ASC;
    ''', args);
    return rows;
  }

  Future<List<Map<String, dynamic>>> getSubjectAttendanceSummary({
    String? academicSessionId,
    String? classId,
  }) async {
    final scope = await _resolveReadScope();
    if (scope.isDenied) return const [];
    if (!scope.isInstituteWide &&
        classId != null &&
        !scope.classIds.contains(classId)) {
      return const [];
    }

    final db = await _dbHelper.database;
    final conditions = <String>['sub.is_deleted = 0'];
    final args = <dynamic>[];
    if (academicSessionId != null) {
      conditions.add('s.academic_session_id = ?');
      args.add(academicSessionId);
    }
    if (classId != null) {
      conditions.add('s.class_id = ?');
      args.add(classId);
    }
    if (!scope.isInstituteWide) {
      if (scope.isTeacherScoped) {
        if (scope.subjectIds.isEmpty) return const [];
        conditions.add(
          'sub.id IN (${_inPlaceholders(scope.subjectIds.length)})',
        );
        args.addAll(scope.subjectIds);
      } else if (scope.departmentIds.isNotEmpty) {
        conditions.add(
          "COALESCE(NULLIF(s.department_id, ''), sub.department_id) IN (${_inPlaceholders(scope.departmentIds.length)})",
        );
        args.addAll(scope.departmentIds);
      } else {
        return const [];
      }
    }
    final where = 'WHERE ${conditions.join(' AND ')}';
    final rows = await db.rawQuery('''
      SELECT
        sub.id AS subjectId,
        sub.name AS subjectName,
        sub.code AS subjectCode,
        sub.year AS subjectYear,
        COUNT(DISTINCT s.id) AS totalSessions,
        COUNT(r.id) AS totalRecords,
        SUM(CASE WHEN r.status IN ('present','late') THEN 1 ELSE 0 END) AS attended,
        SUM(CASE WHEN r.status = 'absent' THEN 1 ELSE 0 END) AS absent,
        (SUM(CASE WHEN r.status IN ('present','late') THEN 1 ELSE 0 END) * 100.0)
          / NULLIF(COUNT(r.id), 0) AS attendanceRate
      FROM subjects sub
      JOIN attendance_sessions s ON s.subject_id = sub.id AND s.is_deleted = 0
      JOIN attendance_records r ON r.session_id = s.id AND r.is_deleted = 0
      $where
      GROUP BY sub.id
      ORDER BY sub.name ASC;
    ''', args);
    return rows;
  }

  Future<List<Map<String, dynamic>>> getStudentAttendanceBySubject(
    String studentId,
  ) async {
    final scope = await _resolveReadScope();
    if (scope.isDenied) return const [];

    final db = await _dbHelper.database;
    final conditions = <String>['r.student_id = ?', 'r.is_deleted = 0'];
    final args = <dynamic>[studentId];

    if (!scope.isInstituteWide) {
      final stuRows = await db.query(
        'students',
        columns: ['class_id', 'department_id'],
        where: 'id = ? AND is_deleted = 0',
        whereArgs: [studentId],
        limit: 1,
      );
      if (stuRows.isEmpty) return const [];
      final stuClassId = stuRows.first['class_id'] as String?;
      final stuDeptId = stuRows.first['department_id'] as String?;

      if (scope.isTeacherScoped) {
        if (stuClassId == null || !scope.classIds.contains(stuClassId)) {
          return const [];
        }
        if (scope.subjectIds.isNotEmpty) {
          conditions.add(
            'sub.id IN (${_inPlaceholders(scope.subjectIds.length)})',
          );
          args.addAll(scope.subjectIds);
        }
      } else {
        final allowedDept =
            (stuDeptId != null && scope.departmentIds.contains(stuDeptId)) ||
            (stuClassId != null && scope.classIds.contains(stuClassId));
        if (!allowedDept) return const [];
      }
    }

    final rows = await db.rawQuery('''
      SELECT
        sub.id AS subjectId,
        sub.name AS subjectName,
        sub.code AS subjectCode,
        sub.subject_type AS subjectType,
        COUNT(*) AS totalSessions,
        SUM(CASE WHEN r.status = 'present' THEN 1 ELSE 0 END) AS presentCount,
        SUM(CASE WHEN r.status = 'late' THEN 1 ELSE 0 END) AS lateCount,
        SUM(CASE WHEN r.status IN ('present','late') THEN 1 ELSE 0 END) AS attended,
        SUM(CASE WHEN r.status IN ('present','late') THEN 1 ELSE 0 END) AS attendedCount,
        SUM(CASE WHEN r.status = 'absent' THEN 1 ELSE 0 END) AS absentCount,
        SUM(CASE WHEN r.status = 'leave' THEN 1 ELSE 0 END) AS leaveCount,
        (SUM(CASE WHEN r.status IN ('present','late') THEN 1 ELSE 0 END) * 100.0)
          / NULLIF(COUNT(*), 0) AS attendanceRate
      FROM attendance_records r
      JOIN attendance_sessions s ON r.session_id = s.id AND s.is_deleted = 0
      JOIN subjects sub ON s.subject_id = sub.id
      WHERE ${conditions.join(' AND ')}
      GROUP BY sub.id;
    ''', args);
    return rows;
  }

  Future<List<Map<String, dynamic>>> getDetailedAttendanceForStudent(
    String studentId,
  ) async {
    final db = await _dbHelper.database;
    final rows = await db.rawQuery(
      '''
      SELECT r.*, s.session_date, sub.name AS subject_name, sub.code AS subject_code
      FROM attendance_records r
      JOIN attendance_sessions s ON r.session_id = s.id AND s.is_deleted = 0
      JOIN subjects sub ON s.subject_id = sub.id
      WHERE r.student_id = ? AND r.is_deleted = 0
      ORDER BY s.session_date DESC;
    ''',
      [studentId],
    );
    return rows;
  }

  // -------------------------------------------------------------------------
  // All-students attendance summary (for reports / CSV / PDF export)
  // -------------------------------------------------------------------------

  /// Returns one row per active student within the caller's authorized scope
  /// with their overall attendance percentage across subjects and sessions.
  ///
  /// Columns: `studentId`, `name`, `roll_number`, `class_id`, `department_id`,
  /// `current_year`, `className`, `departmentCode`, `totalSessions`,
  /// `attendedSessions`, `attendanceRate`.
  Future<List<Map<String, dynamic>>> getAllStudentsAttendanceSummary({
    AttendanceReadScope? requestedScope,
  }) async {
    final scope = await _resolveReadScope(requestedScope: requestedScope);
    if (scope.isDenied) return const [];

    final db = await _dbHelper.database;
    final whereConditions = <String>['st.is_deleted = 0'];
    final args = <dynamic>[];
    String recordJoinExtra = '';

    if (!scope.isInstituteWide) {
      if (scope.isTeacherScoped) {
        if (scope.classIds.isEmpty) return const [];
        whereConditions.add(
          'st.class_id IN (${_inPlaceholders(scope.classIds.length)})',
        );
        args.addAll(scope.classIds);
        if (scope.subjectIds.isNotEmpty) {
          recordJoinExtra =
              ' AND sess.subject_id IN (${_inPlaceholders(scope.subjectIds.length)})';
          // args for JOIN come BEFORE WHERE args!
          args.insertAll(0, scope.subjectIds);
        }
      } else if (scope.departmentIds.isNotEmpty) {
        whereConditions.add(
          "COALESCE(NULLIF(st.department_id, ''), c.department_id) IN (${_inPlaceholders(scope.departmentIds.length)})",
        );
        args.addAll(scope.departmentIds);
      } else {
        return const [];
      }
    }

    return await db.rawQuery('''
      SELECT
        st.id AS studentId,
        st.name,
        st.roll_number,
        st.class_id,
        COALESCE(NULLIF(st.department_id, ''), c.department_id) AS department_id,
        st.current_year,
        c.name AS className,
        d.code AS departmentCode,
        COUNT(r.id) AS totalSessions,
        SUM(CASE WHEN r.status IN ('present','late') THEN 1 ELSE 0 END) AS attendedSessions,
        (SUM(CASE WHEN r.status IN ('present','late') THEN 1 ELSE 0 END) * 100.0)
          / NULLIF(COUNT(r.id), 0) AS attendanceRate
      FROM students st
      LEFT JOIN classes c
        ON c.id = st.class_id AND c.is_deleted = 0
      LEFT JOIN departments d
        ON d.id = COALESCE(NULLIF(st.department_id, ''), c.department_id) AND d.is_deleted = 0
      LEFT JOIN attendance_records r
        ON r.student_id = st.id AND r.is_deleted = 0
        AND (
          r.session_id IS NULL OR EXISTS (
            SELECT 1 FROM attendance_sessions sess
            WHERE sess.id = r.session_id AND sess.is_deleted = 0$recordJoinExtra
          )
        )
      WHERE ${whereConditions.join(' AND ')}
      GROUP BY st.id
      ORDER BY st.name ASC;
    ''', args);
  }

  // -------------------------------------------------------------------------
  // Recent per‑subject stats for a student
  // -------------------------------------------------------------------------
  Future<Map<String, dynamic>> getSubjectRecentStats(
    String studentId,
    String subjectId, {
    int limit = 5,
  }) async {
    final db = await _dbHelper.database;
    final rows = await db.rawQuery(
      '''
      SELECT r.status
      FROM attendance_records r
      JOIN attendance_sessions s ON r.session_id = s.id
      WHERE r.student_id = ?
        AND s.subject_id = ?
        AND r.is_deleted = 0
        AND s.is_deleted = 0
      ORDER BY s.session_date DESC
      LIMIT ?
    ''',
      [studentId, subjectId, limit],
    );
    final total = rows.length;
    int attended = 0;
    for (final row in rows) {
      final status = row['status'] as String? ?? '';
      if (status == 'present' || status == 'late') attended++;
    }
    final double? rate = total > 0 ? attended * 100.0 / total : null;
    return {'recentSessions': total, 'recentRate': rate};
  }
}
