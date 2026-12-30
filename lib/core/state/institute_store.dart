import 'package:flutter/foundation.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/database/migrations/migration_helpers.dart';
import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/models/parent_link.dart';
import 'package:attendance_app/core/repositories/academic_session_repository.dart';
import 'package:attendance_app/core/repositories/class_repository.dart';
import 'package:attendance_app/core/repositories/department_repository.dart';
import 'package:attendance_app/core/repositories/faculty_repository.dart';
import 'package:attendance_app/core/repositories/student_repository.dart';
import 'package:attendance_app/core/repositories/parent_link_repository.dart';
import 'package:attendance_app/core/repositories/subject_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/repositories/user_role_repository.dart';
import 'package:attendance_app/core/services/sync_service.dart';

/// Directory of departments, sessions, classes, teachers, students, and
/// subjects backed by SQLite repositories.
///
/// All primary and foreign key identifiers are UUID strings (v6 schema).
class InstituteStore extends ChangeNotifier {
  static const Object _unchangedContact = Object();
  InstituteStore({
    ClassRepository? classRepository,
    FacultyRepository? facultyRepository,
    StudentRepository? studentRepository,
    ParentLinkRepository? parentLinkRepository,
    SubjectRepository? subjectRepository,
    DepartmentRepository? departmentRepository,
    AcademicSessionRepository? academicSessionRepository,
    DatabaseHelper? databaseHelper,
  }) : _classRepository = classRepository ?? ClassRepository(),
       _facultyRepository = facultyRepository ?? FacultyRepository(),
       _studentRepository = studentRepository ?? StudentRepository(),
       _parentLinkRepository = parentLinkRepository ?? ParentLinkRepository(),
       _subjectRepository = subjectRepository ?? SubjectRepository(),
       _departmentRepository = departmentRepository ?? DepartmentRepository(),
       _academicSessionRepository =
           academicSessionRepository ?? AcademicSessionRepository(),
       _databaseHelper = databaseHelper ?? DatabaseHelper.instance;

  final ClassRepository _classRepository;
  final FacultyRepository _facultyRepository;
  final StudentRepository _studentRepository;
  final ParentLinkRepository _parentLinkRepository;
  final SubjectRepository _subjectRepository;
  final DepartmentRepository _departmentRepository;
  final AcademicSessionRepository _academicSessionRepository;
  final DatabaseHelper _databaseHelper;

  final List<Department> _departments = [];
  final List<AcademicSession> _academicSessions = [];
  final List<SchoolClass> _classes = [];
  final List<Teacher> _teachers = [];
  final List<Student> _students = [];
  final List<ParentLink> _parentLinks = [];
  final List<Subject> _subjects = [];

  bool _isLoading = false;
  String? _errorMessage;

  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;

  /// Whether the current user holds an active institute-wide role.
  /// Institute-wide users bypass department scoping and see all records.
  bool get _isInstituteWide {
    final uid = PermissionService.instance.currentUserId;
    if (uid == null) return false;
    return PermissionService.instance.roleIdsForUser(uid).any((roleId) {
      final role = PermissionService.instance.roleById(roleId);
      return role != null && !role.isDeleted && role.isInstituteWide;
    });
  }

  /// Department ids the current user is assigned to.
  /// Empty when unauthenticated, suspended, or not assigned to any department.
  List<String> get _departmentIds {
    final uid = PermissionService.instance.currentUserId;
    if (uid == null) return const <String>[];
    return PermissionService.instance.departmentIdsForUser(uid).toList();
  }

  /// Returns [items] filtered to the user's assigned [departmentId]s unless the
  /// user holds an institute-wide role. Non-institute-wide users with no
  /// assigned departments receive an empty list (fail-closed).
  List<T> _scopeByDepartment<T>(
    List<T> items,
    String? Function(T) departmentIdOf,
  ) {
    if (_isInstituteWide) return List.unmodifiable(items);
    final depts = _departmentIds;
    if (depts.isEmpty) return <T>[];
    return List.unmodifiable(
      items.where((item) {
        final d = departmentIdOf(item);
        return d != null && depts.contains(d);
      }).toList(),
    );
  }

  List<Department> get departments =>
      _scopeByDepartment(_departments, (d) => d.id);
  List<Department> get activeDepartments =>
      departments.where((d) => d.isActive && !d.isDeleted).toList();
  List<AcademicSession> get academicSessions =>
      List.unmodifiable(_academicSessions);
  AcademicSession? get currentAcademicSession =>
      _academicSessions.where((s) => s.isCurrent && !s.isDeleted).firstOrNull ??
      _academicSessions.where((s) => !s.isDeleted).firstOrNull;

  List<SchoolClass> get classes =>
      _scopeByDepartment(_classes, (c) => c.departmentId);
  List<Teacher> get teachers =>
      _scopeByDepartment(_teachers, (t) => t.departmentId);
  List<Student> get students =>
      _scopeByDepartment(_students, (s) => s.departmentId);
  List<ParentLink> get parentLinks => List.unmodifiable(_parentLinks);
  List<Subject> get subjects =>
      _scopeByDepartment(_subjects, (s) => s.departmentId);

  int get departmentCount => departments.where((d) => !d.isDeleted).length;
  int get activeDepartmentCount =>
      departments.where((d) => d.isActive && !d.isDeleted).length;
  int get teacherCount => teachers.length;
  int get studentCount => students.length;
  int get classCount => classes.length;
  int get subjectCount => subjects.length;
  int get activeTeacherCount => teachers.where((t) => t.isActive).length;
  int get activeStudentCount => students.where((s) => s.isActive).length;

  bool _listsEqual<T>(
    List<T> a,
    List<T> b,
    Map<String, dynamic> Function(T item) toMap,
  ) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!mapEquals(toMap(a[i]), toMap(b[i]))) return false;
    }
    return true;
  }

  /// Loads all data from the database. Call once during app startup.
  ///
  /// When [silent] is `true`, keeps `_isLoading` unchanged and retains existing
  /// lists in memory while loading from SQLite, and only calls
  /// [notifyListeners] if the loaded dataset actually changed.
  Future<void> init({bool silent = false}) async {
    final prevError = _errorMessage;
    if (!silent) {
      _isLoading = true;
      _errorMessage = null;
      notifyListeners();
    } else {
      _errorMessage = null;
    }

    var changed = false;
    try {
      // 1. Departments
      var depts = await _departmentRepository.getAll().timeout(
        const Duration(seconds: 10),
      );
      if (depts.isEmpty) {
        final db = await _databaseHelper.database.timeout(
          const Duration(seconds: 10),
        );
        await MigrationHelpers.seedDepartments(db)
            .timeout(const Duration(seconds: 10));
        depts = await _departmentRepository.getAll().timeout(
          const Duration(seconds: 10),
        );
      }

      // 2. Academic Sessions
      var sessions = await _academicSessionRepository.getAll().timeout(
        const Duration(seconds: 10),
      );
      if (sessions.isEmpty) {
        final db = await _databaseHelper.database.timeout(
          const Duration(seconds: 10),
        );
        await MigrationHelpers.seedAcademicSessions(db)
            .timeout(const Duration(seconds: 10));
        sessions = await _academicSessionRepository.getAll().timeout(
          const Duration(seconds: 10),
        );
      }

      // 3. Classes
      final classes = await _classRepository.getAll().timeout(
        const Duration(seconds: 10),
      );

      // 4. Teachers
      final teachers = await _facultyRepository.getAll().timeout(
        const Duration(seconds: 10),
      );

      // 5. Students
      final students = await _studentRepository.getAll().timeout(
        const Duration(seconds: 10),
      );

      // 6. Parent-child links
      final parentLinks = await _loadActiveParentLinks().timeout(
        const Duration(seconds: 10),
      );

      // 7. Subjects
      final subjects = await _subjectRepository.getAll().timeout(
        const Duration(seconds: 10),
      );

      if (silent) {
        changed =
            !_listsEqual(_departments, depts, (d) => d.toMap()) ||
            !_listsEqual(_academicSessions, sessions, (s) => s.toMap()) ||
            !_listsEqual(_classes, classes, (c) => c.toMap()) ||
            !_listsEqual(_teachers, teachers, (t) => t.toMap()) ||
            !_listsEqual(_students, students, (s) => s.toMap()) ||
            !_listsEqual(_parentLinks, parentLinks, (p) => p.toMap()) ||
            !_listsEqual(_subjects, subjects, (s) => s.toMap());
      }

      _departments
        ..clear()
        ..addAll(depts);
      _academicSessions
        ..clear()
        ..addAll(sessions);
      _classes
        ..clear()
        ..addAll(classes);
      _teachers
        ..clear()
        ..addAll(teachers);
      _students
        ..clear()
        ..addAll(students);
      _parentLinks
        ..clear()
        ..addAll(parentLinks);
      _subjects
        ..clear()
        ..addAll(subjects);
    } catch (e, stack) {
      _errorMessage = 'Failed to load institute data: $e';
      debugPrint('InstituteStore.init error: $e\n$stack');
    } finally {
      if (!silent) {
        _isLoading = false;
        notifyListeners();
      } else if (changed || _errorMessage != prevError) {
        notifyListeners();
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Lookups & Helpers
  // ---------------------------------------------------------------------------

  Department? departmentById(String? id) {
    if (id == null || id.isEmpty) return null;
    return _departments.where((d) => d.id == id).firstOrNull;
  }

  Student? studentForUser(String userId, {String? legacyRollNo}) {
    final linked = _students.where((student) => student.userId == userId);
    if (linked.isNotEmpty) return linked.first;
    final roll = legacyRollNo?.trim();
    if (roll == null || roll.isEmpty) return null;
    return _students
        .where(
          (student) =>
              student.rollNumber.trim().toLowerCase() == roll.toLowerCase(),
        )
        .firstOrNull;
  }

  bool isAuthoritativeStudentLink(Student student, String userId) =>
      student.userId == userId;

  /// Returns the active (non-deleted) [Teacher] linked to [userId], or `null`
  /// when no linked teacher record exists. Used by scope resolution so regular
  /// teachers without `user_departments` rows can still resolve their own
  /// teacher identity without exposing cross-department faculty.
  Teacher? teacherForUser(String userId) {
    if (userId.isEmpty) return null;
    return _teachers
        .where((t) => !t.isDeleted && t.isActive && t.userId == userId)
        .firstOrNull;
  }

  /// Returns the active (non-deleted) [SchoolClass] matching [id] if visible
  /// to the caller's scope or when resolving metadata by ID.
  ///
  /// Note: [teachers], [classes], [subjects], and [students] remain strictly
  /// department-scoped for non-institute-wide roles.

  List<Student> childrenForParent(String userId) {
    final studentIds = _parentLinks
        .where((link) => link.userId == userId && !link.isDeleted)
        .map((link) => link.studentId)
        .toSet();
    final children = _students
        .where(
          (student) => studentIds.contains(student.id) && !student.isDeleted,
        )
        .toList();
    children.sort((a, b) {
      final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      return byName != 0
          ? byName
          : a.rollNumber.toLowerCase().compareTo(b.rollNumber.toLowerCase());
    });
    return List.unmodifiable(children);
  }

  Future<List<ParentLink>> _loadActiveParentLinks() async {
    return _parentLinkRepository.getAllActive();
  }

  Department? departmentByCode(String? code) {
    if (code == null || code.isEmpty) return null;
    final upper = code.toUpperCase();
    return _departments.where((d) => d.code.toUpperCase() == upper).firstOrNull;
  }

  String departmentName(String? id) {
    final dept = departmentById(id);
    return dept != null ? '${dept.code} — ${dept.name}' : 'General';
  }

  AcademicSession? academicSessionById(String? id) {
    if (id == null || id.isEmpty) return null;
    return _academicSessions.where((s) => s.id == id).firstOrNull;
  }

  SchoolClass? classById(String? id) {
    if (id == null || id.isEmpty) return null;
    return _classes.where((c) => c.id == id).firstOrNull;
  }

  String classLabel(String? classId) {
    return classById(classId)?.displayName ?? 'Unassigned';
  }

  Subject? subjectById(String? id) {
    if (id == null || id.isEmpty) return null;
    return _subjects.where((s) => s.id == id).firstOrNull;
  }

  List<SchoolClass> classesForDepartment(String? departmentId) {
    if (departmentId == null || departmentId.isEmpty) return _classes;
    return _classes.where((c) => c.departmentId == departmentId).toList();
  }

  List<SchoolClass> classesForContext({
    String? departmentId,
    String? academicSessionId,
  }) {
    return _classes.where((c) {
      if (departmentId != null &&
          departmentId.isNotEmpty &&
          c.departmentId != departmentId) {
        return false;
      }
      if (academicSessionId != null &&
          academicSessionId.isNotEmpty &&
          c.academicSessionId != academicSessionId) {
        return false;
      }
      return true;
    }).toList();
  }

  List<Subject> subjectsForClass(String classId) {
    return _subjects.where((s) => s.classId == classId).toList();
  }

  List<Subject> subjectsForClassAndYear(String classId, String year) {
    final normYear = AcademicYears.normalise(year);
    return _subjects
        .where(
          (s) =>
              s.classId == classId &&
              (s.year.isEmpty || AcademicYears.normalise(s.year) == normYear),
        )
        .toList();
  }

  List<Subject> subjectsForTeacher(String teacherId) {
    return _subjects.where((s) => s.teacherId == teacherId).toList();
  }

  List<SchoolClass> classesForTeacher(String teacherId) {
    final classIds = _subjects
        .where((s) => s.teacherId == teacherId)
        .map((s) => s.classId)
        .toSet();
    return _classes.where((c) => classIds.contains(c.id)).toList();
  }

  List<Student> studentsForClass(String classId) {
    return _students.where((s) => s.classId == classId).toList();
  }

  List<Student> studentsForClassAndYear(String classId, String year) {
    final normYear = AcademicYears.normalise(year);
    return _students
        .where(
          (s) =>
              s.classId == classId &&
              (s.currentYear.isEmpty ||
                  AcademicYears.normalise(s.currentYear) == normYear),
        )
        .toList();
  }

  // ---------------------------------------------------------------------------
  // Academic Sessions
  // ---------------------------------------------------------------------------

  Future<void> setActiveAcademicSession(String id) async {
    await _academicSessionRepository.setCurrent(id);
    for (final s in _academicSessions) {
      s.isCurrent = s.id == id;
    }
    notifyListeners();
  }

  Future<void> addAcademicSession(AcademicSession session) async {
    await _academicSessionRepository.insert(session);
    _academicSessions.insert(0, session);
    if (session.isCurrent) {
      for (final s in _academicSessions) {
        if (s.id != session.id) s.isCurrent = false;
      }
    }
    notifyListeners();
  }

  Future<void> updateAcademicSession(AcademicSession updated) async {
    await _academicSessionRepository.update(updated);
    final idx = _academicSessions.indexWhere((s) => s.id == updated.id);
    if (idx >= 0) {
      _academicSessions[idx] = updated;
      if (updated.isCurrent) {
        for (final s in _academicSessions) {
          if (s.id != updated.id) s.isCurrent = false;
        }
      }
      notifyListeners();
    }
  }

  Future<void> deleteAcademicSession(String id) async {
    await _academicSessionRepository.softDelete(id);
    _academicSessions.removeWhere((s) => s.id == id);
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Departments
  // ---------------------------------------------------------------------------

  Future<void> addDepartment(Department department) async {
    await _departmentRepository.insert(department);
    _departments.add(department);
    notifyListeners();
  }

  Future<void> updateDepartment(Department updated) async {
    await _departmentRepository.update(updated);
    final idx = _departments.indexWhere((d) => d.id == updated.id);
    if (idx >= 0) {
      _departments[idx] = updated;
      notifyListeners();
    }
  }

  Future<void> deleteDepartment(String id) async {
    await _departmentRepository.softDelete(id);
    _departments.removeWhere((d) => d.id == id);
    // Unassign the deleted department from classes that reference it so no
    // class keeps a dangling foreign key.
    for (final c in _classes) {
      if (c.departmentId == id) c.departmentId = null;
    }
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Classes
  // ---------------------------------------------------------------------------

  Future<SchoolClass> addClass({
    required String name,
    String section = 'A',
    String room = 'General',
    String? departmentId,
    String? academicSessionId,
    String? className,
    String currentYear = '',
  }) async {
    final schoolClass = await _classRepository.insert(
      name: name,
      section: section,
      room: room,
      departmentId: departmentId,
      academicSessionId: academicSessionId,
      className: className,
      currentYear: currentYear,
    );
    _classes.insert(0, schoolClass);
    notifyListeners();
    return schoolClass;
  }

  Future<void> updateClass(SchoolClass updated) async {
    await _classRepository.update(updated);
    final idx = _classes.indexWhere((c) => c.id == updated.id);
    if (idx >= 0) {
      _classes[idx] = updated;
      notifyListeners();
    }
  }

  Future<void> deleteClass(String id) async {
    await _classRepository.softDelete(id);
    _classes.removeWhere((item) => item.id == id);
    for (final teacher in _teachers) {
      if (teacher.classId == id) {
        teacher.classId = null;
      }
    }
    _students.removeWhere((student) => student.classId == id);
    _subjects.removeWhere((subject) => subject.classId == id);
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Teachers
  // ---------------------------------------------------------------------------

  List<Subject> get subjectsSortedByAssignment {
    final sorted = List<Subject>.from(_subjects);
    sorted.sort((a, b) {
      final aUnassigned =
          a.teacherName == 'Unassigned' || a.teacherName.trim().isEmpty;
      final bUnassigned =
          b.teacherName == 'Unassigned' || b.teacherName.trim().isEmpty;
      if (aUnassigned && !bUnassigned) return -1;
      if (!aUnassigned && bUnassigned) return 1;
      return a.name.compareTo(b.name);
    });
    return sorted;
  }

  Future<void> addTeacher({
    required String name,
    required String email,
    required String username,
    required String password,
    required List<String> subjectIds,
    String? departmentId,
    String? employeeCode,
    String designation = 'Instructor',
    String? classId,
  }) async {
    final selected = _subjects.where((s) => subjectIds.contains(s.id)).toList();
    final subjectLabel = selected.isEmpty
        ? ''
        : selected.map((s) => '${s.name} (${s.code})').join(', ');

    final teacher = await _facultyRepository.insert(
      name: name,
      subject: subjectLabel,
      email: email,
      username: username,
      password: password,
      departmentId: departmentId,
      employeeCode: employeeCode,
      designation: designation,
      classId: classId,
    );

    // Mark selected subjects as assigned to this teacher
    for (final subject in selected) {
      subject.teacherId = teacher.id;
      subject.teacherName = name.trim();
      await _subjectRepository.update(subject);
    }

    _teachers.insert(0, teacher);
    notifyListeners();
  }

  Future<void> deleteTeacher(String id) async {
    final teacher = _teachers.where((item) => item.id == id).firstOrNull;
    final affectedSubjects = _subjects
        .where(
          (subject) =>
              subject.teacherId == id ||
              (subject.teacherId == null &&
                  teacher != null &&
                  subject.teacherName == teacher.name),
        )
        .toList();
    final db = await _databaseHelper.database;
    await db.transaction((txn) async {
      for (final subject in affectedSubjects) {
        await _subjectRepository.update(
          subject.copyWith(teacherId: null, teacherName: 'Unassigned'),
          executor: txn,
        );
      }
      await _facultyRepository.softDelete(id, executor: txn);
    });
    SyncService.instance.schedulePush('teachers', idColumn: 'id', idValue: id);
    for (final subject in affectedSubjects) {
      SyncService.instance.schedulePush(
        'subjects',
        idColumn: 'id',
        idValue: subject.id,
      );
      subject.teacherId = null;
      subject.teacherName = 'Unassigned';
    }
    _teachers.removeWhere((item) => item.id == id);
    notifyListeners();
  }

  Future<void> updateTeacher({
    required String id,
    required String name,
    required String email,
    required String username,
    required String password,
    required List<String> subjectIds,
    List<String>? departmentIds,
    String? departmentId,
    String? employeeCode,
    String designation = 'Instructor',
    String? classId,
    Object? phone = _unchangedContact,
    Object? whatsapp = _unchangedContact,
  }) async {
    final teacher = _teachers.where((t) => t.id == id).firstOrNull;
    if (teacher == null) {
      throw StateError('Teacher not found: $id');
    }
    final selectedIds = subjectIds.toSet();
    final currentSubjects = _subjects
        .where(
          (subject) =>
              subject.teacherId == id ||
              (subject.teacherId == null &&
                  subject.teacherName == teacher.name),
        )
        .toList();
    final currentById = {
      for (final subject in currentSubjects) subject.id: subject,
    };
    final changedSubjects = <Subject>[];
    for (final subject in currentSubjects) {
      if (!selectedIds.contains(subject.id)) {
        changedSubjects.add(
          subject.copyWith(teacherId: null, teacherName: 'Unassigned'),
        );
      } else if (subject.teacherId != id ||
          subject.teacherName != name.trim()) {
        changedSubjects.add(
          subject.copyWith(teacherId: id, teacherName: name.trim()),
        );
      }
    }
    for (final subject in _subjects.where(
      (item) =>
          selectedIds.contains(item.id) && !currentById.containsKey(item.id),
    )) {
      changedSubjects.add(
        subject.copyWith(teacherId: id, teacherName: name.trim()),
      );
    }

    final subjectLabel = selectedIds.isEmpty
        ? ''
        : _subjects
              .where((subject) => selectedIds.contains(subject.id))
              .map((subject) => '${subject.name} (${subject.code})')
              .join(', ');
    final updatedTeacher = teacher.copyWith(
      name: name.trim(),
      subject: subjectLabel,
      email: email.trim(),
      username: username.trim(),
      password: password.trim(),
      departmentId: departmentIds != null
          ? departmentIds.firstOrNull
          : (departmentId ?? teacher.departmentId),
      employeeCode: employeeCode ?? teacher.employeeCode,
      designation: designation,
      classId: classId,
      phone: identical(phone, _unchangedContact)
          ? teacher.phone
          : phone as String?,
      whatsapp: identical(whatsapp, _unchangedContact)
          ? teacher.whatsapp
          : whatsapp as String?,
    );
    final scopedDepartmentIds =
        departmentIds ??
        (updatedTeacher.departmentId == null
            ? <String>[]
            : <String>[updatedTeacher.departmentId!]);

    final db = await _databaseHelper.database;
    await db.transaction((txn) async {
      await _facultyRepository.update(updatedTeacher, executor: txn);
      for (final subject in changedSubjects) {
        await _subjectRepository.update(subject, executor: txn);
      }
      if (teacher.userId != null && departmentIds != null) {
        await UserRoleRepository(dbHelper: _databaseHelper).setUserDepartments(
          userId: teacher.userId!,
          departmentIds: scopedDepartmentIds,
          executor: txn,
        );
      }
    });

    teacher.name = updatedTeacher.name;
    teacher.subject = updatedTeacher.subject;
    teacher.email = updatedTeacher.email;
    teacher.username = updatedTeacher.username;
    teacher.password = updatedTeacher.password;
    teacher.departmentId = updatedTeacher.departmentId;
    teacher.employeeCode = updatedTeacher.employeeCode;
    teacher.designation = updatedTeacher.designation;
    teacher.classId = updatedTeacher.classId;
    teacher.phone = updatedTeacher.phone;
    teacher.whatsapp = updatedTeacher.whatsapp;
    SyncService.instance.schedulePush('teachers', idColumn: 'id', idValue: id);
    for (final updatedSubject in changedSubjects) {
      final current = _subjects.firstWhere(
        (subject) => subject.id == updatedSubject.id,
      );
      current.teacherId = updatedSubject.teacherId;
      current.teacherName = updatedSubject.teacherName;
      SyncService.instance.schedulePush(
        'subjects',
        idColumn: 'id',
        idValue: updatedSubject.id,
      );
    }
    if (teacher.userId != null && departmentIds != null) {
      SyncService.instance.schedulePush(
        'user_departments',
        idColumn: 'user_id',
        idValue: teacher.userId!,
      );
      PermissionService.instance.setUserDepartments(
        teacher.userId!,
        scopedDepartmentIds,
      );
    }

    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Students
  // ---------------------------------------------------------------------------

  Future<void> addStudent({
    required String name,
    required String rollNumber,
    required String classId,
    String? registrationNo,
    String fatherName = '',
    String? departmentId,
    String? academicSessionId,
    String currentYear = '1st Year',
    String status = 'ACTIVE',
  }) async {
    final student = await _studentRepository.insert(
      name: name,
      rollNumber: rollNumber,
      classId: classId,
      registrationNo: registrationNo,
      fatherName: fatherName,
      departmentId: departmentId,
      academicSessionId: academicSessionId,
      currentYear: currentYear,
      status: status,
    );
    _students.insert(0, student);
    notifyListeners();
  }

  Future<void> updateStudent(Student updated) async {
    await _studentRepository.update(updated);
    final idx = _students.indexWhere((s) => s.id == updated.id);
    if (idx >= 0) {
      _students[idx] = updated;
      notifyListeners();
    }
  }

  Future<void> promoteOrMoveStudent({
    required String studentId,
    required String newClassId,
    required String newYear,
    String? newAcademicSessionId,
    String? newDepartmentId,
  }) async {
    final student = _students.where((s) => s.id == studentId).firstOrNull;
    if (student != null) {
      final updated = student.copyWith(
        classId: newClassId,
        currentYear: newYear,
        academicSessionId: newAcademicSessionId ?? student.academicSessionId,
        departmentId: newDepartmentId ?? student.departmentId,
      );
      await updateStudent(updated);
    }
  }

  Future<void> deleteStudent(String id) async {
    await _studentRepository.softDelete(id);
    _students.removeWhere((item) => item.id == id);
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Subjects
  // ---------------------------------------------------------------------------

  Future<Subject> addSubject({
    required String name,
    required String code,
    required String teacherName,
    required String classId,
    String? departmentId,
    String? academicSessionId,
    String year = '',
    SubjectType subjectType = SubjectType.theory,
    double contactHours = 0,
    String? teacherId,
  }) async {
    final subject = await _subjectRepository.insert(
      name: name,
      code: code,
      teacherName: teacherName,
      classId: classId,
      departmentId: departmentId,
      academicSessionId: academicSessionId,
      year: year,
      subjectType: subjectType,
      contactHours: contactHours,
      teacherId: teacherId,
    );
    _subjects.insert(0, subject);
    notifyListeners();
    return subject;
  }

  Future<void> updateSubject(Subject updated) async {
    await _subjectRepository.update(updated);
    final idx = _subjects.indexWhere((s) => s.id == updated.id);
    if (idx >= 0) {
      _subjects[idx] = updated;
      notifyListeners();
    }
  }

  Future<void> deleteSubject(String id) async {
    await _subjectRepository.softDelete(id);
    _subjects.removeWhere((item) => item.id == id);
    notifyListeners();
  }
}
