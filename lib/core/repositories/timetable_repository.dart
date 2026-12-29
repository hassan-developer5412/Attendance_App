import 'package:sqflite/sqflite.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/errors/offline_write_exception.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/models/timetable_slot.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/services/sync_service.dart';

/// Thrown when a timetable slot cannot be created or updated because the
/// teacher, class, or room is already booked for the same day and period.
class TimetableConflictException implements Exception {
  final String message;
  const TimetableConflictException(this.message);
  @override
  String toString() => 'TimetableConflictException: $message';
}

/// Persists `timetable_slots` to SQLite and queues Supabase sync records.
///
/// Before inserting or updating, validates that the requested day+period is
/// not already booked for the same teacher, class, or room (case-insensitive
/// room comparison).
class TimetableRepository {
  TimetableRepository({DatabaseHelper? dbHelper})
      : _dbHelper = dbHelper ?? DatabaseHelper.instance;

  final DatabaseHelper _dbHelper;

  /// Throws [PermissionDeniedException] unless the current user can manage
  /// timetables for [departmentId]. Fail-closed: unauthenticated or
  /// suspended users are denied.
  ///
  /// Institute-wide role holders (Admin, Principal, Vice Principal) bypass
  /// department scoping and may manage slots in any department.
  /// Department-scoped role holders (e.g. HOD) holding `timetable.manage`
  /// may only manage slots whose target class belongs to one of their
  /// assigned departments; a `null` or unknown [departmentId] fails closed
  /// for those users.
  Future<void> _requireTimetableManage({String? departmentId}) async {
    final uid = PermissionService.instance.currentUserId;
    if (uid == null || PermissionService.instance.isUserSuspended(uid)) {
      throw PermissionDeniedException(
        PermissionCodes.timetableManage,
        userId: uid,
        departmentId: departmentId,
      );
    }

    // Base grant: every timetable mutation requires `timetable.manage`.
    PermissionService.instance.requirePermission(
      PermissionCodes.timetableManage,
      departmentId: departmentId,
    );

    final hasInstituteWide = PermissionService.instance.roleIdsForUser(uid).any((rid) {
      final role = PermissionService.instance.roleById(rid);
      return role != null &&
          !role.isDeleted &&
          (role.isInstituteWide || Role.isCodeInstituteWide(role.code));
    });

    if (hasInstituteWide) return; // Institute-wide authority: any department.

    if (departmentId == null || departmentId.isEmpty) {
      // The target department cannot be confirmed: fail closed so a
      // department-scoped user cannot touch department-less slots.
      throw PermissionDeniedException(
        PermissionCodes.timetableManage,
        userId: uid,
        departmentId: null,
      );
    }

    if (!PermissionService.instance.canAccessDepartment(departmentId)) {
      throw PermissionDeniedException(
        PermissionCodes.timetableManage,
        userId: uid,
        departmentId: departmentId,
      );
    }
  }

  /// Resolves the department of the class [classId] via
  /// `classes.department_id`. Returns `null` when the class is missing or
  /// has no department assigned.
  Future<String?> _departmentIdForClassId(Database db, String classId) async {
    if (classId.isEmpty) return null;
    final rows = await db.query(
      'classes',
      columns: ['department_id'],
      where: 'id = ? AND is_deleted = 0',
      whereArgs: [classId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['department_id'] as String?;
  }

  /// Returns all non-deleted timetable slots.
  Future<List<TimetableSlot>> getAll() async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'timetable_slots',
      where: 'is_deleted = 0',
      orderBy: 'day_of_week ASC, period_slot ASC',
    );
    return rows.map(TimetableSlot.fromMap).toList();
  }

  /// Returns the slot with [id], or null when not found / deleted.
  Future<TimetableSlot?> getById(String id) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'timetable_slots',
      where: 'id = ? AND is_deleted = 0',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return TimetableSlot.fromMap(rows.first);
  }

  /// Returns all non-deleted slots for a given class.
  Future<List<TimetableSlot>> getByClass(String classId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'timetable_slots',
      where: 'class_id = ? AND is_deleted = 0',
      whereArgs: [classId],
      orderBy: 'day_of_week ASC, period_slot ASC',
    );
    return rows.map(TimetableSlot.fromMap).toList();
  }

  /// Returns all non-deleted slots for a given teacher.
  Future<List<TimetableSlot>> getByTeacher(String teacherId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'timetable_slots',
      where: 'teacher_id = ? AND is_deleted = 0',
      whereArgs: [teacherId],
      orderBy: 'day_of_week ASC, period_slot ASC',
    );
    return rows.map(TimetableSlot.fromMap).toList();
  }

  /// Inserts [slot] after validating there is no conflict with an existing
  /// booking for the same day in the same institute and academic session.
  ///
  /// Permission is checked against the department of [slot.classId]:
  /// institute-wide authority manages any department; department-scoped roles
  /// must be assigned to that class's department.
  Future<TimetableSlot> insert(TimetableSlot slot) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    final db = await _dbHelper.database;
    final departmentId = await _departmentIdForClassId(db, slot.classId);
    await _requireTimetableManage(departmentId: departmentId);
    await _assertNoConflict(db, slot, excludeId: null);
    await db.insert('timetable_slots', slot.toMap());
    SyncService.instance.schedulePush(
      'timetable_slots',
      idColumn: 'id',
      idValue: slot.id,
    );
    return slot;
  }

  /// Updates [slot] after validating there is no conflict with an existing
  /// booking for the same day in the same institute and academic session.
  ///
  /// Permission is checked on both the existing slot's class department and
  /// the new target class department, so a slot cannot be moved across
  /// departments illegally. Institute-wide authority manages any department;
  /// department-scoped roles must be assigned to every involved department.
  Future<void> update(TimetableSlot slot) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    final db = await _dbHelper.database;
    final existing = await db.query(
      'timetable_slots',
      columns: ['class_id'],
      where: 'id = ?',
      whereArgs: [slot.id],
      limit: 1,
    );
    final existingClassId = existing.isNotEmpty ? existing.first['class_id'] as String? : null;
    final existingDept = existingClassId != null && existingClassId.isNotEmpty
        ? await _departmentIdForClassId(db, existingClassId)
        : null;
    final newDept = await _departmentIdForClassId(db, slot.classId);

    // Check both the existing slot's department (when present) and the new
    // target class department so a user cannot move a slot across departments
    // or onto/from an unresolved department illegally.
    await _requireTimetableManage(departmentId: newDept);
    if (existing.isNotEmpty && existingDept != newDept) {
      await _requireTimetableManage(departmentId: existingDept);
    }

    final now = DateTime.now().toUtc();
    final updated = slot.copyWith(
      updatedAt: now,
      syncStatus: SyncStatus.pending,
      isSynced: false,
    );
    await _assertNoConflict(db, updated, excludeId: slot.id);
    await db.update(
      'timetable_slots',
      updated.toMap(),
      where: 'id = ?',
      whereArgs: [slot.id],
    );
    SyncService.instance.schedulePush(
      'timetable_slots',
      idColumn: 'id',
      idValue: slot.id,
    );
  }

  /// Soft-deletes the slot with [id] and queues a Supabase sync record.
  ///
  /// Permission is checked against the department of the slot's class.
  Future<void> softDelete(String id) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    final db = await _dbHelper.database;
    final rows = await db.query(
      'timetable_slots',
      columns: ['class_id'],
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    String? departmentId;
    if (rows.isNotEmpty) {
      final classId = rows.first['class_id'] as String?;
      if (classId != null && classId.isNotEmpty) {
        departmentId = await _departmentIdForClassId(db, classId);
      }
    }
    await _requireTimetableManage(departmentId: departmentId);
    final now = DateTime.now().toUtc().toIso8601String();
    await db.update(
      'timetable_slots',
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
      'timetable_slots',
      idColumn: 'id',
      idValue: id,
    );
  }

  /// Returns all slots pending sync to Supabase.
  Future<List<TimetableSlot>> getPendingSync() async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'timetable_slots',
      where: "sync_status = 'PENDING'",
    );
    return rows.map(TimetableSlot.fromMap).toList();
  }

  /// Ensures no non-deleted slot already occupies the same `day_of_week` in
  /// the same `institute_id` and `academic_session_id` for the same teacher,
  /// class, or room.
  ///
  /// Conflict scope rules:
  /// * Rows are limited to the same institute and academic session, so slots
  ///   in different sessions never block each other. A `NULL`
  ///   `academic_session_id` (legacy unversioned slot) only matches other
  ///   `NULL` sessions — it never matches a real session and vice versa.
  /// * Soft-deleted rows are excluded, and [excludeId] is skipped when
  ///   editing an existing slot.
  /// * Besides equal `period_slot`, overlapping `start_time`/`end_time`
  ///   intervals on the same day also conflict (`startA < endB && startB <
  ///   endA`), so adjacent periods with varying times cannot silently
  ///   double-book a teacher, class, or room.
  /// * Room matching is case-insensitive and trims surrounding whitespace.
  Future<void> _assertNoConflict(
    Database db,
    TimetableSlot slot, {
    String? excludeId,
  }) async {
    final where = StringBuffer('institute_id = ?');
    final whereArgs = <Object>[slot.instituteId];
    if (slot.academicSessionId == null) {
      where.write(' AND academic_session_id IS NULL');
    } else {
      where.write(' AND academic_session_id = ?');
      whereArgs.add(slot.academicSessionId!);
    }
    where.write(' AND day_of_week = ? AND is_deleted = 0');
    whereArgs.add(slot.dayOfWeek);
    if (excludeId != null) {
      where.write(' AND id != ?');
      whereArgs.add(excludeId);
    }
    // start_time < slot.endTime  (startB < endA)
    // slot.startTime < end_time  (startA < endB)
    whereArgs.addAll(<Object>[slot.periodSlot, slot.endTime, slot.startTime]);
    where.write('''
      AND (
        period_slot = ?
        OR (start_time < ? AND ? < end_time)
      )
    ''');
    final rows = await db.query(
      'timetable_slots',
      where: where.toString(),
      whereArgs: whereArgs,
    );
    final normalizedNewRoom = slot.roomName.trim().toLowerCase();
    for (final row in rows) {
      final existingRoom = (row['room_name'] as String? ?? '').trim().toLowerCase();
      if (row['teacher_id'].toString() == slot.teacherId) {
        throw TimetableConflictException(
          'Teacher is already booked for ${slot.dayName} period ${slot.periodSlot}.',
        );
      }
      if (row['class_id'].toString() == slot.classId) {
        throw TimetableConflictException(
          'Class is already scheduled for ${slot.dayName} period ${slot.periodSlot}.',
        );
      }
      if (normalizedNewRoom.isNotEmpty && existingRoom == normalizedNewRoom) {
        throw TimetableConflictException(
          'Room "${slot.roomName}" is already booked for ${slot.dayName} period ${slot.periodSlot}.',
        );
      }
    }
  }
}