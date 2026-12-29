import 'package:sqflite/sqflite.dart';

import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/errors/offline_write_exception.dart';
import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/models/permission.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/services/sync_service.dart';
import 'package:attendance_app/core/utils/uuid_utils.dart';

class FacultyRepository {
  FacultyRepository({DatabaseHelper? dbHelper})
    : _dbHelper = dbHelper ?? DatabaseHelper.instance;

  final DatabaseHelper _dbHelper;

  /// Throws [PermissionDeniedException] unless the current user can create
  /// teachers. Fail-closed: unauthenticated or suspended users are denied.
  void _requireTeacherCreate({String? departmentId}) {
    if (!PermissionService.instance.hasPermission(
      PermissionCodes.teacherCreate,
      departmentId: departmentId,
    )) {
      throw PermissionDeniedException(
        PermissionCodes.teacherCreate,
        userId: PermissionService.instance.currentUserId,
        departmentId: departmentId,
      );
    }
  }

  /// Throws [PermissionDeniedException] unless the current user can edit
  /// teachers. Fail-closed: unauthenticated or suspended users are denied.
  void _requireTeacherEdit({String? departmentId}) {
    if (!PermissionService.instance.hasPermission(
      PermissionCodes.teacherEdit,
      departmentId: departmentId,
    )) {
      throw PermissionDeniedException(
        PermissionCodes.teacherEdit,
        userId: PermissionService.instance.currentUserId,
        departmentId: departmentId,
      );
    }
  }

  /// Throws [PermissionDeniedException] unless the current user can delete
  /// teachers. Fail-closed: unauthenticated or suspended users are denied.
  void _requireTeacherDelete({String? departmentId}) {
    if (!PermissionService.instance.hasPermission(
      PermissionCodes.teacherDelete,
      departmentId: departmentId,
    )) {
      throw PermissionDeniedException(
        PermissionCodes.teacherDelete,
        userId: PermissionService.instance.currentUserId,
        departmentId: departmentId,
      );
    }
  }

  Future<List<Teacher>> getAll({bool includeDeleted = false}) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'teachers',
      where: includeDeleted ? null : 'is_deleted = 0',
      orderBy: 'name ASC',
    );
    return rows.map(Teacher.fromMap).toList();
  }

  /// Look up a teacher by its UUID primary key.
  Future<Teacher?> getById(String id) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'teachers',
      where: 'id = ? AND is_deleted = 0',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return Teacher.fromMap(rows.first);
  }

  Future<Teacher> insert({
    required String name,
    required String subject,
    String email = '',
    String username = '',
    String password = '',
    String? classId,
    String? employeeCode,
    String designation = 'Instructor',
    String? departmentId,
  }) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    _requireTeacherCreate(departmentId: departmentId);

    final db = await _dbHelper.database;
    final now = DateTime.now().toUtc().toIso8601String();
    final id = UuidUtils.generate();
    final resolvedEmployeeCode = employeeCode ?? 'FAC-${id.substring(0, 8)}';
    final rowMap = {
      'id': id,
      'name': name.trim(),
      'subject': subject.trim(),
      'email': email.trim(),
      'username': username.trim(),
      'password': password.trim(),
      'class_id': classId,
      'is_active': 1,
      'employee_code': resolvedEmployeeCode,
      'designation': designation,
      'department_id': departmentId,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'PENDING',
      'is_deleted': 0,
    };
    await db.insert('teachers', rowMap);
    SyncService.instance.schedulePush('teachers', idColumn: 'id', idValue: id);
    return Teacher(
      id: id,
      name: name.trim(),
      subject: subject.trim(),
      email: email.trim(),
      username: username.trim(),
      password: password.trim(),
      classId: classId,
      employeeCode: resolvedEmployeeCode,
      designation: designation,
      departmentId: departmentId,
    );
  }

  Future<void> update(Teacher teacher, {DatabaseExecutor? executor}) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    _requireTeacherEdit(departmentId: teacher.departmentId);

    final db = executor ?? await _dbHelper.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.update(
      'teachers',
      {
        'name': teacher.name.trim(),
        'subject': teacher.subject.trim(),
        'email': teacher.email.trim(),
        'username': teacher.username.trim(),
        'password': teacher.password.trim(),
        'class_id': teacher.classId,
        'is_active': teacher.isActive ? 1 : 0,
        'employee_code': teacher.employeeCode,
        'designation': teacher.designation,
        'department_id': teacher.departmentId,
        'updated_at': now,
        'sync_status': 'PENDING',
      },
      where: 'id = ?',
      whereArgs: [teacher.id],
    );
    if (executor == null) {
      SyncService.instance.schedulePush(
        'teachers',
        idColumn: 'id',
        idValue: teacher.id,
      );
    }
  }

  Future<void> softDelete(String id, {DatabaseExecutor? executor}) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    final db = executor ?? await _dbHelper.database;
    final rows = await db.query(
      'teachers',
      where: 'id = ? AND is_deleted = 0',
      whereArgs: [id],
      limit: 1,
    );
    final teacher = rows.isEmpty ? null : Teacher.fromMap(rows.first);
    _requireTeacherDelete(departmentId: teacher?.departmentId);

    final now = DateTime.now().toUtc().toIso8601String();
    await db.update(
      'teachers',
      {'is_deleted': 1, 'updated_at': now, 'sync_status': 'PENDING'},
      where: 'id = ?',
      whereArgs: [id],
    );
    if (executor == null) {
      SyncService.instance.schedulePush(
        'teachers',
        idColumn: 'id',
        idValue: id,
      );
    }
  }

  Future<List<Teacher>> getPendingSync() async {
    final db = await _dbHelper.database;
    final rows = await db.query('teachers', where: "sync_status = 'PENDING'");
    return rows.map(Teacher.fromMap).toList();
  }
}
