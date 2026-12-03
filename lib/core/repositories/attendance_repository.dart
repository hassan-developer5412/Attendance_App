import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/models/attendance_record.dart';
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

  /// Derives the set of `classId`s and `subjectId`s the current user is
  /// allowed to take attendance for.
  ///
  /// The allowed sets come from `subjects.teacher_id` and
  /// `timetable_slots.teacher_id`, linked via `teachers.user_id =
  /// currentUserId`.
  ///
  /// Returns empty sets (no restriction) when the user holds an institute-wide
  /// role or a department-wide attendance permission, meaning no filtering is
  /// applied. Returns non-empty sets when the user is a regular teacher whose
  /// access must be limited to their own teaching assignments.
  Future<({Set<String> classIds, Set<String> subjectIds})>
      allowedClassAndSubjectIds() async {
    final uid = PermissionService.instance.currentUserId;
    if (uid == null) {
      return (classIds: <String>{}, subjectIds: <String>{});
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

    // 2. Department-wide attendance permission bypasses scoping.
    final depts = PermissionService.instance.departmentIdsForUser(uid);
    final hasDeptWide = depts.any((d) =>
        PermissionService.instance.hasPermission('attendance.view',
            departmentId: d));
    if (hasDeptWide) {
      return (classIds: <String>{}, subjectIds: <String>{});
    }

    // 3. Plain `attendance.view` without department constraint also grants
    //    unrestricted access.
    if (PermissionService.instance.hasPermission('attendance.view')) {
      return (classIds: <String>{}, subjectIds: <String>{});
    }

    // 4. Regular teacher: derive allowed IDs from their teaching assignments.
    final db = await _dbHelper.database;
    final teacherRows = await db.query(
      'teachers',
      where: 'user_id = ? AND is_deleted = 0',
      whereArgs: [uid],
    );
    if (teacherRows.isEmpty) {
      return (classIds: <String>{}, subjectIds: <String>{});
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

    return (classIds: classIds, subjectIds: subjectIds);
  }

  /// Validates [classId] and [subjectId] against the current user's allowed
  /// sets. Throws [PermissionDeniedException] when the user is not authorized
  /// to manage attendance for the given class or subject.
  /// No-op when the user has unrestricted (institute-wide / department-wide)
  /// access.
  Future<void> ensureClassAndSubjectAuthorized(
    String classId,
    String subjectId,
  ) async {
    final allowed = await allowedClassAndSubjectIds();
    final uid = PermissionService.instance.currentUserId;

    if (allowed.classIds.isNotEmpty && !allowed.classIds.contains(classId)) {
      throw PermissionDeniedException(
        PermissionCodes.attendanceMark,
        userId: uid,
        departmentId: null,
      );
    }
    if (allowed.subjectIds.isNotEmpty &&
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
          if (checkInTime != null) 'check_in_time': checkInTime.toUtc().toIso8601String(),
          'updated_at': now,
          'sync_status': 'PENDING',
        },
        where: 'session_id = ? AND student_id = ?',
        whereArgs: [sessionId, studentId],
      );
    } else {
      await db.insert('attendance_records', {
        'id': UuidUtils.deterministic('attendance_records', '$sessionId|$studentId'),
        'session_id': sessionId,
        'student_id': studentId,
        'date': recordDate,
        'status': status.name,
        if (checkInTime != null) 'check_in_time': checkInTime.toUtc().toIso8601String(),
        'created_at': now,
        'updated_at': now,
        'sync_status': 'PENDING',
        'is_deleted': 0,
      });
    }
    SyncService.instance.schedulePush(
      'attendance_records',
      idColumn: 'id',
      idValue: existing.isNotEmpty ? existing.first['id'] as String : UuidUtils.deterministic('attendance_records', '$sessionId|$studentId'),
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

    final departmentId = await _resolveDepartmentId(
      db,
      studentId: studentId,
    );
    _requireAttendanceWritePermission(
      isUpdate: existing.isNotEmpty,
      departmentId: departmentId,
    );

    final now = DateTime.now().toUtc().toIso8601String();
    if (existing.isNotEmpty) {
      await db.update(
        'attendance_records',
        {
          'status': status.name,
          if (checkInTime != null) 'check_in_time': checkInTime.toUtc().toIso8601String(),
          if (checkOutTime != null) 'check_out_time': checkOutTime.toUtc().toIso8601String(),
          'updated_at': now,
          'sync_status': 'PENDING',
        },
        where: 'id = ?',
        whereArgs: [existing.first['id']],
      );
    } else {
      await db.insert('attendance_records', {
        'id': UuidUtils.deterministic('attendance_records', '$studentId|$dateStr'),
        'session_id': null,
        'student_id': studentId,
        'date': dateStr,
        'status': status.name,
        if (checkInTime != null) 'check_in_time': checkInTime.toUtc().toIso8601String(),
        if (checkOutTime != null) 'check_out_time': checkOutTime.toUtc().toIso8601String(),
        'created_at': now,
        'updated_at': now,
        'sync_status': 'PENDING',
        'is_deleted': 0,
      });
    }
    SyncService.instance.schedulePush(
      'attendance_records',
      idColumn: 'id',
      idValue: existing.isNotEmpty ? existing.first['id'] as String : UuidUtils.deterministic('attendance_records', '$studentId|$dateStr'),
    );
  }

  // -------------------------------------------------------------------------
  // Core query helpers used by store layer
  // -------------------------------------------------------------------------
  Future<List<Map<String, dynamic>>> getStudentSubjectAnalytics(String studentId) async {
    final db = await _dbHelper.database;
    return await db.rawQuery('''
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
    ''', [studentId]);
  }

  Future<List<AttendanceRecord>> getForDate(DateTime date) async {
    final db = await _dbHelper.database;
    final dateStr = AppDateUtils.dateKey(date);
    final rows = await db.rawQuery('''
      SELECT a.id, a.session_id, a.student_id, a.date, a.status,
        a.check_in_time, a.check_out_time,
        a.created_at, a.updated_at, a.sync_status, a.is_deleted,
        s.name AS student_name, s.roll_number, s.class_id
      FROM attendance_records a
      INNER JOIN students s ON s.id = a.student_id
      WHERE a.date = ? AND a.is_deleted = 0 AND s.is_deleted = 0
      ORDER BY s.name ASC;
    ''', [dateStr]);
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
      SyncService.instance.schedulePush('attendance_sessions', idColumn: 'id', idValue: sessionId);
    }
    return sessionId;
  }

  Future<List<AttendanceRecord>> getForSession(String sessionId) async {
    final db = await _dbHelper.database;
    final rows = await db.rawQuery('''
      SELECT a.id, a.session_id, a.student_id, a.date, a.status,
        a.check_in_time, a.check_out_time,
        a.created_at, a.updated_at, a.sync_status, a.is_deleted,
        s.name AS student_name, s.roll_number, s.class_id
      FROM attendance_records a
      INNER JOIN students s ON s.id = a.student_id
      WHERE a.session_id = ? AND a.is_deleted = 0 AND s.is_deleted = 0
      ORDER BY s.name ASC;
    ''', [sessionId]);
    return rows.map(AttendanceRecord.fromMap).toList();
  }

  static const Duration defaultEditDeadline = Duration(hours: 24);

  Future<bool> isSessionLocked(String sessionId, {Duration deadline = defaultEditDeadline}) async {
    final db = await _dbHelper.database;
    final rows = await db.query('attendance_sessions', where: 'id = ?', whereArgs: [sessionId]);
    if (rows.isEmpty) return true;
    final createdAt = DateTime.tryParse(rows.first['created_at'] as String? ?? '');
    if (createdAt == null) return true;
    return DateTime.now().toUtc().difference(createdAt) > deadline;
  }

  // -------------------------------------------------------------------------
  // Dashboard / reporting queries
  // -------------------------------------------------------------------------
  Future<int> getTodayLateCount() async {
    final db = await _dbHelper.database;
    final today = AppDateUtils.dateKey(DateTime.now());
    final result = await db.rawQuery('''
      SELECT COUNT(*) AS cnt FROM attendance_records
      WHERE date = ? AND status = 'late' AND is_deleted = 0
    ''', [today]);
    return (result.first['cnt'] as int?) ?? 0;
  }

  Future<Map<String, int>> getTodayOverview() async {
    final db = await _dbHelper.database;
    final today = AppDateUtils.dateKey(DateTime.now());
    final rows = await db.rawQuery('''
      SELECT status, COUNT(*) AS cnt FROM attendance_records
      WHERE date = ? AND is_deleted = 0
      GROUP BY status
    ''', [today]);
    final map = <String, int>{};
    for (final r in rows) {
      map[r['status'] as String] = r['cnt'] as int;
    }
    return map;
  }

  Future<List<Map<String, int>>> getWeeklyStats() async {
    final db = await _dbHelper.database;
    final start = DateTime.now().subtract(const Duration(days: 7));
    final startKey = AppDateUtils.dateKey(start);
    final rows = await db.rawQuery('''
      SELECT date, COUNT(*) AS cnt FROM attendance_records
      WHERE date >= ? AND is_deleted = 0
      GROUP BY date ORDER BY date ASC
    ''', [startKey]);
    return rows.map((r) => {r['date'] as String: r['cnt'] as int}).toList();
  }

  Future<Map<AttendanceStatus, int>> getMonthlyDistribution() async {
    final db = await _dbHelper.database;
    final now = DateTime.now();
    final startKey = '${now.year}-${now.month.toString().padLeft(2, '0')}-01';
    final rows = await db.rawQuery('''
      SELECT status, COUNT(*) AS cnt FROM attendance_records
      WHERE date >= ? AND is_deleted = 0
      GROUP BY status
    ''', [startKey]);
    final map = <AttendanceStatus, int>{};
    for (final r in rows) {
      final statusStr = r['status'] as String;
      final status = AttendanceStatus.values.firstWhere((e) => e.name == statusStr, orElse: () => AttendanceStatus.present);
      map[status] = r['cnt'] as int;
    }
    return map;
  }

  Future<List<AttendanceRecord>> getRecentActivity({int limit = 5}) async {
    final db = await _dbHelper.database;
    final rows = await db.rawQuery('''
      SELECT * FROM attendance_records
      WHERE is_deleted = 0
      ORDER BY created_at DESC LIMIT ?
    ''', [limit]);
    return rows.map(AttendanceRecord.fromMap).toList();
  }

  Future<List<Map<String, dynamic>>> getMonthlyTrend({int months = 6}) async {
    final db = await _dbHelper.database;
    final now = DateTime.now();
    final startMonth = DateTime(now.year, now.month - 5, 1);
    final startKey = AppDateUtils.dateKey(startMonth);
    final rows = await db.rawQuery('''
      SELECT strftime('%Y-%m', date) AS month, COUNT(*) AS cnt
      FROM attendance_records
      WHERE date >= ? AND is_deleted = 0
      GROUP BY month ORDER BY month ASC
    ''', [startKey]);
    return rows;
  }

  Future<List<Map<String, dynamic>>> getClassComparison() async {
    final db = await _dbHelper.database;
    final rows = await db.rawQuery('''
      SELECT c.id AS classId, c.name AS className,
        (SUM(CASE WHEN r.status IN ('present','late') THEN 1 ELSE 0 END) * 100.0) / NULLIF(COUNT(r.id),0) AS attendanceRate
      FROM classes c
      JOIN attendance_sessions s ON s.class_id = c.id AND s.is_deleted = 0
      JOIN attendance_records r ON r.session_id = s.id AND r.is_deleted = 0
      GROUP BY c.id;
    ''');
    return rows;
  }

  Future<List<Map<String, dynamic>>> getTopAttenders({int limit = 5}) async {
    final db = await _dbHelper.database;
    final rows = await db.rawQuery('''
      SELECT st.id, st.name, COUNT(r.id) AS attendedSessions
      FROM students st
      JOIN attendance_records r ON r.student_id = st.id AND r.is_deleted = 0 AND r.status IN ('present','late')
      GROUP BY st.id
      ORDER BY attendedSessions DESC
      LIMIT ?
    ''', [limit]);
    return rows;
  }

  Future<List<Map<String, dynamic>>> getSubjectSessionHistory(String subjectId) async {
    final db = await _dbHelper.database;
    final rows = await db.rawQuery('''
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
    ''', [subjectId]);
    return rows;
  }

  Future<List<Map<String, dynamic>>> getSubjectAttendanceByStudent({required String subjectId, String? classId}) async {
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

  Future<List<Map<String, dynamic>>> getSubjectAttendanceSummary({String? academicSessionId, String? classId}) async {
    final db = await _dbHelper.database;
    final conditions = <String>[];
    final args = <dynamic>[];
    if (academicSessionId != null) {
      conditions.add('s.academic_session_id = ?');
      args.add(academicSessionId);
    }
    if (classId != null) {
      conditions.add('s.class_id = ?');
      args.add(classId);
    }
    final where = conditions.isNotEmpty ? 'WHERE ${conditions.join(' AND ')}' : '';
    final rows = await db.rawQuery('''
      SELECT sub.id AS subjectId, sub.name AS subjectName,
        COUNT(DISTINCT s.id) AS totalSessions,
        SUM(CASE WHEN r.status IN ('present','late') THEN 1 ELSE 0 END) AS attended,
        SUM(CASE WHEN r.status = 'absent' THEN 1 ELSE 0 END) AS absent
      FROM subjects sub
      JOIN attendance_sessions s ON s.subject_id = sub.id AND s.is_deleted = 0
      JOIN attendance_records r ON r.session_id = s.id AND r.is_deleted = 0
      $where
      GROUP BY sub.id;
    ''', args);
    return rows;
  }

  Future<List<Map<String, dynamic>>> getStudentAttendanceBySubject(String studentId) async {
    final db = await _dbHelper.database;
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
      WHERE r.student_id = ? AND r.is_deleted = 0
      GROUP BY sub.id;
    ''', [studentId]);
    return rows;
  }

  Future<List<Map<String, dynamic>>> getDetailedAttendanceForStudent(String studentId) async {
    final db = await _dbHelper.database;
    final rows = await db.rawQuery('''
      SELECT r.*, s.session_date, sub.name AS subject_name, sub.code AS subject_code
      FROM attendance_records r
      JOIN attendance_sessions s ON r.session_id = s.id AND s.is_deleted = 0
      JOIN subjects sub ON s.subject_id = sub.id
      WHERE r.student_id = ? AND r.is_deleted = 0
      ORDER BY s.session_date DESC;
    ''', [studentId]);
    return rows;
  }

  // -------------------------------------------------------------------------
  // All-students attendance summary (for reports / CSV export)
  // -------------------------------------------------------------------------

  /// Returns one row per active student with their overall attendance
  /// percentage across all subjects and sessions.
  ///
  /// Columns: `studentId`, `name`, `roll_number`, `class_id`, `department_id`,
  /// `current_year`, `className`, `departmentCode`, `totalSessions`,
  /// `attendedSessions`, `attendanceRate`.
  Future<List<Map<String, dynamic>>> getAllStudentsAttendanceSummary() async {
    final db = await _dbHelper.database;
    return await db.rawQuery('''
      SELECT
        st.id AS studentId,
        st.name,
        st.roll_number,
        st.class_id,
        st.department_id,
        st.current_year,
        c.name AS className,
        d.code AS departmentCode,
        COUNT(r.id) AS totalSessions,
        SUM(CASE WHEN r.status IN ('present','late') THEN 1 ELSE 0 END) AS attendedSessions,
        (SUM(CASE WHEN r.status IN ('present','late') THEN 1 ELSE 0 END) * 100.0)
          / NULLIF(COUNT(r.id), 0) AS attendanceRate
      FROM students st
      LEFT JOIN attendance_records r
        ON r.student_id = st.id AND r.is_deleted = 0
      LEFT JOIN classes c
        ON c.id = st.class_id AND c.is_deleted = 0
      LEFT JOIN departments d
        ON d.id = st.department_id AND d.is_deleted = 0
      WHERE st.is_deleted = 0
      GROUP BY st.id
      ORDER BY st.name ASC;
    ''');
  }

  // -------------------------------------------------------------------------
  // Recent per‑subject stats for a student
  // -------------------------------------------------------------------------
  Future<Map<String, dynamic>> getSubjectRecentStats(String studentId, String subjectId, {int limit = 5}) async {
    final db = await _dbHelper.database;
    final rows = await db.rawQuery('''
      SELECT r.status
      FROM attendance_records r
      JOIN attendance_sessions s ON r.session_id = s.id
      WHERE r.student_id = ?
        AND s.subject_id = ?
        AND r.is_deleted = 0
        AND s.is_deleted = 0
      ORDER BY s.session_date DESC
      LIMIT ?
    ''', [studentId, subjectId, limit]);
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
