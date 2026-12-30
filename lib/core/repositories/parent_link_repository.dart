import 'package:sqflite/sqflite.dart';

import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/errors/offline_write_exception.dart';
import 'package:attendance_app/core/models/parent_link.dart';
import 'package:attendance_app/core/models/permission.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/services/sync_service.dart';
import 'package:attendance_app/core/utils/uuid_utils.dart';

class ParentLinkRepository {
  ParentLinkRepository({DatabaseHelper? dbHelper})
    : _dbHelper = dbHelper ?? DatabaseHelper.instance;

  final DatabaseHelper _dbHelper;

  void _requireStudentEdit({String? departmentId}) {
    if (!PermissionService.instance.hasPermission(
      PermissionCodes.studentEdit,
      departmentId: departmentId,
    )) {
      throw PermissionDeniedException(
        PermissionCodes.studentEdit,
        userId: PermissionService.instance.currentUserId,
        departmentId: departmentId,
      );
    }
  }

  /// Resolves the department ID for [studentId] using `students.department_id`
  /// and falling back to `classes.department_id`.
  Future<String?> _resolveStudentDepartmentId(
    DatabaseExecutor db,
    String studentId,
  ) async {
    final studentRows = await db.query(
      'students',
      columns: ['department_id', 'class_id'],
      where: 'id = ? AND is_deleted = 0',
      whereArgs: [studentId],
      limit: 1,
    );
    if (studentRows.isEmpty) return null;
    final studentDept = studentRows.single['department_id'] as String?;
    if (studentDept != null && studentDept.isNotEmpty) return studentDept;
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
    return null;
  }

  Future<List<ParentLink>> linksForParent(String userId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'parents',
      where: 'user_id = ? AND is_deleted = 0',
      whereArgs: [userId],
      orderBy: 'student_id ASC',
    );
    return rows.map(ParentLink.fromMap).toList();
  }

  Future<List<ParentLink>> getAllActive() async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'parents',
      where: 'is_deleted = 0',
      orderBy: 'user_id ASC, student_id ASC',
    );
    return rows.map(ParentLink.fromMap).toList();
  }

  Future<List<String>> studentIdsForParent(String userId) async =>
      (await linksForParent(userId)).map((link) => link.studentId).toList();

  Future<List<ParentLink>> linksForStudent(String studentId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'parents',
      where: 'student_id = ? AND is_deleted = 0',
      whereArgs: [studentId],
      orderBy: 'user_id ASC',
    );
    return rows.map(ParentLink.fromMap).toList();
  }

  Future<String> upsertLink({
    required String userId,
    required String studentId,
    String relationship = 'Guardian',
    required String instituteId,
    DatabaseExecutor? executor,
  }) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    final db = executor ?? await _dbHelper.database;
    final departmentId = await _resolveStudentDepartmentId(db, studentId);
    _requireStudentEdit(departmentId: departmentId);
    final now = DateTime.now().toUtc().toIso8601String();
    final existing = await db.query(
      'parents',
      where: 'user_id = ? AND student_id = ?',
      whereArgs: [userId, studentId],
      limit: 1,
    );
    final id = existing.isEmpty
        ? UuidUtils.generate()
        : existing.single['id']! as String;
    if (existing.isEmpty) {
      await db.insert('parents', {
        'id': id,
        'user_id': userId,
        'student_id': studentId,
        'relationship': relationship,
        'institute_id': instituteId,
        'created_at': now,
        'updated_at': now,
        'is_deleted': 0,
        'sync_status': 'PENDING',
        'is_synced': 0,
      });
    } else {
      await db.update(
        'parents',
        {
          'relationship': relationship,
          'institute_id': instituteId,
          'updated_at': now,
          'is_deleted': 0,
          'sync_status': 'PENDING',
          'is_synced': 0,
        },
        where: 'user_id = ? AND student_id = ?',
        whereArgs: [userId, studentId],
      );
    }
    if (executor == null) _schedulePush(id);
    return id;
  }

  Future<String?> softDeleteLink({
    required String userId,
    required String studentId,
    DatabaseExecutor? executor,
  }) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    final db = executor ?? await _dbHelper.database;
    final departmentId = await _resolveStudentDepartmentId(db, studentId);
    _requireStudentEdit(departmentId: departmentId);
    final existing = await db.query(
      'parents',
      columns: ['id'],
      where: 'user_id = ? AND student_id = ? AND is_deleted = 0',
      whereArgs: [userId, studentId],
      limit: 1,
    );
    if (existing.isEmpty) return null;
    final id = existing.single['id']! as String;
    await db.update(
      'parents',
      {
        'is_deleted': 1,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
        'sync_status': 'PENDING',
        'is_synced': 0,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    if (executor == null) _schedulePush(id);
    return id;
  }

  Future<List<String>> replaceLinksForParent({
    required String userId,
    required List<({String studentId, String relationship})> desired,
    required String instituteId,
    DatabaseExecutor? executor,
  }) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    _requireStudentEdit();
    final db = executor ?? await _dbHelper.database;
    final now = DateTime.now().toUtc().toIso8601String();
    final existingRows = await db.query(
      'parents',
      where: 'user_id = ?',
      whereArgs: [userId],
    );
    final existing = <String, Map<String, Object?>>{
      for (final row in existingRows)
        row['student_id']! as String: row.cast<String, Object?>(),
    };
    final desiredByStudent = <String, String>{
      for (final link in desired) link.studentId: link.relationship,
    };
    // Verify department-scoped student.edit for every student link that will
    // be removed, inserted, reactivated, or updated BEFORE mutating any row.
    final affectedStudentIds = <String>{
      for (final row in existing.entries)
        if (!desiredByStudent.containsKey(row.key) &&
            row.value['is_deleted'] != 1)
          row.key,
      for (final entry in desiredByStudent.entries)
        if (existing[entry.key] == null ||
            existing[entry.key]!['is_deleted'] == 1 ||
            existing[entry.key]!['relationship'] != entry.value ||
            existing[entry.key]!['institute_id'] != instituteId)
          entry.key,
    };
    for (final studentId in affectedStudentIds) {
      final departmentId = await _resolveStudentDepartmentId(db, studentId);
      _requireStudentEdit(departmentId: departmentId);
    }

    final changedIds = <String>[];

    for (final row in existing.entries) {
      if (!desiredByStudent.containsKey(row.key) &&
          row.value['is_deleted'] != 1) {
        await db.update(
          'parents',
          {
            'is_deleted': 1,
            'updated_at': now,
            'sync_status': 'PENDING',
            'is_synced': 0,
          },
          where: 'id = ?',
          whereArgs: [row.value['id']],
        );
        changedIds.add(row.value['id']! as String);
      }
    }

    for (final entry in desiredByStudent.entries) {
      final old = existing[entry.key];
      if (old == null) {
        final id = UuidUtils.generate();
        await db.insert('parents', {
          'id': id,
          'user_id': userId,
          'student_id': entry.key,
          'relationship': entry.value,
          'institute_id': instituteId,
          'created_at': now,
          'updated_at': now,
          'is_deleted': 0,
          'sync_status': 'PENDING',
          'is_synced': 0,
        });
        changedIds.add(id);
      } else if (old['is_deleted'] == 1 ||
          old['relationship'] != entry.value ||
          old['institute_id'] != instituteId) {
        await db.update(
          'parents',
          {
            'relationship': entry.value,
            'institute_id': instituteId,
            'updated_at': now,
            'is_deleted': 0,
            'sync_status': 'PENDING',
            'is_synced': 0,
          },
          where: 'id = ?',
          whereArgs: [old['id']],
        );
        changedIds.add(old['id']! as String);
      }
    }

    if (executor == null) {
      for (final id in changedIds) {
        _schedulePush(id);
      }
    }
    return changedIds;
  }

  void _schedulePush(String id) {
    SyncService.instance.schedulePush('parents', idColumn: 'id', idValue: id);
  }
}
