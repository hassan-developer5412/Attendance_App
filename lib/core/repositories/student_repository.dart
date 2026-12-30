import 'package:sqflite/sqflite.dart';

import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/errors/offline_write_exception.dart';
import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/models/permission.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/services/sync_service.dart';
import 'package:attendance_app/core/utils/uuid_utils.dart';

class StudentRepository {
  StudentRepository({DatabaseHelper? dbHelper})
      : _dbHelper = dbHelper ?? DatabaseHelper.instance;

  final DatabaseHelper _dbHelper;

  /// Throws [PermissionDeniedException] unless the current user can create
  /// students. Fail-closed: unauthenticated or suspended users are denied.
  void _requireStudentCreate({String? departmentId}) {
    if (!PermissionService.instance.hasPermission(
          PermissionCodes.studentCreate,
          departmentId: departmentId,
        )) {
      throw PermissionDeniedException(
        PermissionCodes.studentCreate,
        userId: PermissionService.instance.currentUserId,
        departmentId: departmentId,
      );
    }
  }

  /// Throws [PermissionDeniedException] unless the current user can edit
  /// students. Fail-closed: unauthenticated or suspended users are denied.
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

  /// Throws [PermissionDeniedException] unless the current user can delete
  /// students. Fail-closed: unauthenticated or suspended users are denied.
  void _requireStudentDelete({String? departmentId}) {
    if (!PermissionService.instance.hasPermission(
          PermissionCodes.studentDelete,
          departmentId: departmentId,
        )) {
      throw PermissionDeniedException(
        PermissionCodes.studentDelete,
        userId: PermissionService.instance.currentUserId,
        departmentId: departmentId,
      );
    }
  }

  Future<List<Student>> getAll({bool includeDeleted = false}) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'students',
      where: includeDeleted ? null : 'is_deleted = 0',
      orderBy: 'name ASC',
    );
    return rows.map(Student.fromMap).toList();
  }

  /// Look up a student by its UUID primary key.
  Future<Student?> getById(String id) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'students',
      where: 'id = ? AND is_deleted = 0',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return Student.fromMap(rows.first);
  }

  Future<Student?> getByUserId(String userId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'students',
      where: 'user_id = ? AND is_deleted = 0',
      whereArgs: [userId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return Student.fromMap(rows.first);
  }

  Future<List<Student>> unlinkedStudents() async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'students',
      where: 'user_id IS NULL AND is_deleted = 0',
      orderBy: 'name ASC',
    );
    return rows.map(Student.fromMap).toList();
  }

  Future<void> linkToUser({
    required String studentId,
    required String? userId,
    DatabaseExecutor? executor,
  }) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    final db = executor ?? await _dbHelper.database;
    final studentRows = await db.query(
      'students',
      columns: ['department_id'],
      where: 'id = ? AND is_deleted = 0',
      whereArgs: [studentId],
      limit: 1,
    );
    if (studentRows.isEmpty) {
      throw ArgumentError('Active student not found: $studentId');
    }
    final departmentId = studentRows.single['department_id'] as String?;
    _requireStudentEdit(departmentId: departmentId);

    if (userId != null) {
      final otherStudentRows = await db.query(
        'students',
        columns: ['id'],
        where: 'user_id = ? AND is_deleted = 0 AND id != ?',
        whereArgs: [userId, studentId],
        limit: 1,
      );
      if (otherStudentRows.isNotEmpty) {
        throw StateError(
          'User $userId is already linked to active student '
          '${otherStudentRows.single['id']}.',
        );
      }
    }

    await db.update(
      'students',
      {
        'user_id': userId,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
        'sync_status': 'PENDING',
        'is_synced': 0,
      },
      where: 'id = ?',
      whereArgs: [studentId],
    );
    if (executor == null) {
      SyncService.instance.schedulePush(
        'students',
        idColumn: 'id',
        idValue: studentId,
      );
    }
  }

  /// Atomically swaps a user's login link from [oldStudentId] to [newStudentId]
  /// inside a single SQLite transaction, then schedules sync pushes for both
  /// affected student rows after commit.
  Future<void> swapUserLink({
    required String? oldStudentId,
    required String? newStudentId,
    required String userId,
  }) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    if (oldStudentId == newStudentId) return;
    final db = await _dbHelper.database;
    await db.transaction((txn) async {
      if (oldStudentId != null) {
        await linkToUser(
          studentId: oldStudentId,
          userId: null,
          executor: txn,
        );
      }
      if (newStudentId != null) {
        await linkToUser(
          studentId: newStudentId,
          userId: userId,
          executor: txn,
        );
      }
    });
    if (oldStudentId != null) {
      SyncService.instance.schedulePush(
        'students',
        idColumn: 'id',
        idValue: oldStudentId,
      );
    }
    if (newStudentId != null) {
      SyncService.instance.schedulePush(
        'students',
        idColumn: 'id',
        idValue: newStudentId,
      );
    }
  }

  /// Look up a student by roll number.
  Future<Student?> getByRollNumber(String rollNumber) async {
    final db = await _dbHelper.database;
    final clean = rollNumber.trim();
    final rows = await db.query(
      'students',
      where: '(roll_number = ? OR roll_no = ?) AND is_deleted = 0',
      whereArgs: [clean, clean],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return Student.fromMap(rows.first);
  }

  /// All students in a class (by class UUID).
  Future<List<Student>> getByClassId(String classId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'students',
      where: 'class_id = ? AND is_deleted = 0',
      whereArgs: [classId],
      orderBy: 'name ASC',
    );
    return rows.map(Student.fromMap).toList();
  }

  Future<List<Student>> getByClassAndYear(String classId, String year) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'students',
      where: 'class_id = ? AND current_year = ? AND is_deleted = 0',
      whereArgs: [classId, year],
      orderBy: 'name ASC',
    );
    return rows.map(Student.fromMap).toList();
  }

  Future<Student> insert({
    required String name,
    required String rollNumber,
    required String classId,
    String? registrationNo,
    String fatherName = '',
    String? departmentId,
    String? academicSessionId,
    String currentYear = '1st Year',
    String status = 'ACTIVE',
    String? studentPhone,
    String? studentWhatsapp,
    String? parentPhone,
    String? parentWhatsapp,
  }) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    _requireStudentCreate(departmentId: departmentId);

    final db = await _dbHelper.database;
    final now = DateTime.now().toUtc().toIso8601String();
    final id = UuidUtils.generate();
    final rowMap = {
      'id': id,
      'name': name.trim(),
      'roll_number': rollNumber.trim(),
      'class_id': classId,
      'is_active': 1,
      'roll_no': rollNumber.trim(),
      'full_name': name.trim(),
      'registration_no': registrationNo ?? 'REG-${rollNumber.trim()}',
      'father_name': fatherName.trim(),
      'department_id': departmentId,
      'academic_session_id': academicSessionId,
      'student_phone': studentPhone,
      'student_whatsapp': studentWhatsapp,
      'parent_phone': parentPhone,
      'parent_whatsapp': parentWhatsapp,
      'current_year': currentYear,
      'status': status,
      'created_at': now,
      'updated_at': now,
      'sync_status': 'PENDING',
      'is_deleted': 0,
    };
    await db.insert('students', rowMap);
    SyncService.instance.schedulePush('students', idColumn: 'id', idValue: id);
    return Student(
      id: id,
      name: name.trim(),
      rollNumber: rollNumber.trim(),
      classId: classId,
      registrationNo: registrationNo ?? 'REG-${rollNumber.trim()}',
      fatherName: fatherName.trim(),
      departmentId: departmentId,
      academicSessionId: academicSessionId,
      studentPhone: studentPhone,
      studentWhatsapp: studentWhatsapp,
      parentPhone: parentPhone,
      parentWhatsapp: parentWhatsapp,
      currentYear: currentYear,
      status: status,
    );
  }

  Future<void> update(Student student) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    _requireStudentEdit(departmentId: student.departmentId);

    final db = await _dbHelper.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.update(
      'students',
      {
        'name': student.name.trim(),
        'roll_number': student.rollNumber.trim(),
        'class_id': student.classId,
        'is_active': student.isActive ? 1 : 0,
        'roll_no': student.rollNumber.trim(),
        'full_name': student.name.trim(),
        'registration_no': student.registrationNo,
        'father_name': student.fatherName.trim(),
        'department_id': student.departmentId,
        'academic_session_id': student.academicSessionId,
        'student_phone': student.studentPhone,
        'student_whatsapp': student.studentWhatsapp,
        'parent_phone': student.parentPhone,
        'parent_whatsapp': student.parentWhatsapp,
        'current_year': student.currentYear,
        'status': student.status,
        'photo_path': student.photoPath,
        'updated_at': now,
        'sync_status': 'PENDING',
      },
      where: 'id = ?',
      whereArgs: [student.id],
    );
    SyncService.instance.schedulePush(
      'students',
      idColumn: 'id',
      idValue: student.id,
    );
  }

  Future<void> softDelete(String id) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    final student = await getById(id);
    _requireStudentDelete(departmentId: student?.departmentId);

    final db = await _dbHelper.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.update(
      'students',
      {'is_deleted': 1, 'updated_at': now, 'sync_status': 'PENDING'},
      where: 'id = ?',
      whereArgs: [id],
    );
    SyncService.instance.schedulePush('students', idColumn: 'id', idValue: id);
  }

  Future<List<Student>> getPendingSync() async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'students',
      where: "sync_status = 'PENDING'",
    );
    return rows.map(Student.fromMap).toList();
  }
}
