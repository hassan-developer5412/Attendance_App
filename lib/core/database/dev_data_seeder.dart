import 'dart:math';

import 'package:bcrypt/bcrypt.dart';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/models/scheduled_test.dart';
import 'package:attendance_app/core/utils/date_utils.dart';
import 'package:attendance_app/core/utils/uuid_utils.dart';

/// Debug-only dummy data seeder for the GILT attendance app.
///
/// Seeds a consistent sandbox of users and related academic / attendance
/// records so developers and QA can exercise the app without provisioning
/// real accounts:
///
/// * 1 Administrator (`admin_demo`)
/// * 2 Heads of Department
/// * 4 Teachers
/// * 15 Students across CIT 1st / 2nd / 3rd Year
/// * 2 Parents
///
/// Plus classes, subjects, timetable slots, two weeks of attendance
/// sessions & records (varying percentages), and notices.
///
/// All primary keys are deterministic v4 UUIDs ([UuidUtils.deterministic])
/// so re-seeding is idempotent and referentially stable. Canonical
/// departments, academic sessions and the RBAC catalogue (roles /
/// permissions / grants) are **never** modified or removed by this seeder.
///
/// Every member is gated behind [kDebugMode]. In profile / release builds
/// calling any static member throws [UnsupportedError], guaranteeing dummy
/// data can never be introduced into a production build.
class DevDataSeeder {
  DevDataSeeder._();

  /// Password shared by every demo account. Stored bcrypt-hashed in SQLite.
  static const String _kDemoPassword = 'Demo@1234';

  /// CIT department code all demo classes and students belong to.
  static const String _kCitCode = 'DAE-CIT';

  /// Number of weekdays of attendance to generate (2 weeks × 5 days).
  static const int _kAttendanceDays = 10;

  /// Periods per day in the generated timetable.
  static const int _kPeriodsPerDay = 3;

  /// Username of the demo administrator (also the idempotency guard).
  static const String _kAdminUsername = 'admin_demo';

  /// Current academic year used for student roll numbers.
  static int get _currentYear => DateTime.now().year;

  /// Throws [UnsupportedError] unless running in a debug build.
  static void _requireDebug() {
    if (!kDebugMode) {
      throw UnsupportedError(
        'DevDataSeeder is only available in debug builds.',
      );
    }
  }

  /// Hash [password] with bcrypt, mirroring [AuthStore.login].
  static String _hashPassword(String password) =>
      BCrypt.hashpw(password, BCrypt.gensalt());

  /// Current instant as ISO-8601 UTC used for all audit timestamps.
  static String _nowIso() => DateTime.now().toUtc().toIso8601String();

  /// Deterministic role id matching [MigrationHelpers.seedRolesAndPermissions].
  static String _roleId(String code) => UuidUtils.deterministic('roles', code);

  /// Deterministic CIT department id matching [MigrationHelpers.seedDepartments].
  static String _citDepartmentId() =>
      UuidUtils.deterministic('departments', _kCitCode);

  /// DJB2 hash of [input] used to seed deterministic per-student attendance.
  static int _stringHash(String input) {
    var hash = 5381;
    for (final unit in input.codeUnits) {
      hash = ((hash << 5) + hash) ^ unit;
      hash = hash & 0xFFFFFFFF;
    }
    return hash;
  }

  // -----------------------------------------------------------------------
  // Public API
  // -----------------------------------------------------------------------

  /// Seeds (or re-seeds idempotently) the full demo data set.
  ///
  /// Existing rows are updated in place; no duplicate rows are created.
  /// Safe to call repeatedly. Canonical departments, academic sessions and
  /// the RBAC catalogue are preserved untouched.
  static Future<void> seedDemoData(Database db) async {
    _requireDebug();

    final now = _nowIso();
    final instituteId = AppConstants.defaultInstituteId;

    // ── Resolve canonical CIT department ─────────────────────────────────
    final deptRows = await db.query(
      'departments',
      where: 'code = ? AND is_deleted = 0',
      whereArgs: [_kCitCode],
      limit: 1,
    );
    if (deptRows.isEmpty) {
      throw StateError(
        'Canonical department $_kCitCode not found. Run the database '
        'migrations (FreshDatabaseCreator / seedDepartments) before seeding.',
      );
    }
    final deptId = deptRows.first['id'] as String;

    // ── Resolve the current academic session ─────────────────────────────
    final sessionRows = await db.query(
      'academic_sessions',
      where: 'is_deleted = 0',
      orderBy: 'is_current DESC, name DESC',
      limit: 1,
    );
    if (sessionRows.isEmpty) {
      throw StateError(
        'No academic session found. Seed academic sessions first.',
      );
    }
    final sessionId = sessionRows.first['id'] as String;

    // ── 1. Users ─────────────────────────────────────────────────────────
    final userIds = <String, String>{}; // username → userId
    for (final entry in _kDemoUsers) {
      final username = entry['username']!;
      final role = entry['role']!;
      final displayName = entry['displayName']!;
      final email = entry['email']!;
      final rollNo = entry['rollNo'];
      final employeeId = entry['employeeId'];

      final userId = UuidUtils.deterministic('users', username);
      final existing = await db.query(
        'users',
        where: 'username = ? AND is_deleted = 0',
        whereArgs: [username],
        limit: 1,
      );
      final row = <String, dynamic>{
        'id': userId,
        'username': username,
        'password_hash': _hashPassword(_kDemoPassword),
        'display_name': displayName,
        'email': email,
        'role': role,
        'created_at': now,
        'updated_at': now,
        'sync_status': 'SYNCED',
        'is_deleted': 0,
        'is_synced': 1,
        'institute_id': instituteId,
        'is_default_password': 0,
        'is_suspended': 0,
        'failed_login_attempts': 0,
      };
      if (rollNo != null && rollNo.isNotEmpty) row['roll_no'] = rollNo;
      if (employeeId != null && employeeId.isNotEmpty) {
        row['employee_id'] = employeeId;
      }

      if (existing.isEmpty) {
        await db.insert('users', row);
      } else {
        await db.update(
          'users',
          row..remove('id'),
          where: 'id = ?',
          whereArgs: [userId],
        );
      }
      userIds[username] = userId;
    }

    // ── 2. user_roles ────────────────────────────────────────────────────
    for (final entry in _kDemoUsers) {
      final userId = userIds[entry['username']!]!;
      final roleCode = entry['role']!;
      final roleId = _roleId(roleCode);
      final existing = await db.query(
        'user_roles',
        where: 'user_id = ? AND role_id = ? AND is_deleted = 0',
        whereArgs: [userId, roleId],
        limit: 1,
      );
      if (existing.isEmpty) {
        await db.insert('user_roles', {
          'id': UuidUtils.generate(),
          'user_id': userId,
          'role_id': roleId,
          'institute_id': instituteId,
          'assigned_at': now,
          'sync_status': 'SYNCED',
          'is_deleted': 0,
          'is_synced': 1,
        });
      }
    }

    // ── 3. user_departments (every demo user → CIT) ──────────────────────
    for (final entry in _kDemoUsers) {
      final userId = userIds[entry['username']!]!;
      final existing = await db.query(
        'user_departments',
        where: 'user_id = ? AND department_id = ? AND is_deleted = 0',
        whereArgs: [userId, deptId],
        limit: 1,
      );
      if (existing.isEmpty) {
        await db.insert('user_departments', {
          'id': UuidUtils.deterministic(
            'user_departments',
            '$userId:$deptId',
          ),
          'user_id': userId,
          'department_id': deptId,
          'created_at': now,
          'sync_status': 'SYNCED',
          'is_deleted': 0,
        });
      }
    }

    // ── 4. Classes (CIT 1st / 2nd / 3rd Year, section A) ─────────────────
    final classIds = <String, String>{}; // year → classId
    final years = <String>[
      AcademicYears.firstYear,
      AcademicYears.secondYear,
      AcademicYears.thirdYear,
    ];
    for (var i = 0; i < years.length; i++) {
      final year = years[i];
      final classId = UuidUtils.deterministic('classes', 'CIT-$year-A');
      final existing = await db.query(
        'classes',
        where: 'id = ? AND is_deleted = 0',
        whereArgs: [classId],
        limit: 1,
      );
      final row = <String, dynamic>{
        'id': classId,
        'name': 'CIT $year',
        'section': 'A',
        'room': 'CIT-${101 + i}',
        'class_name': 'CIT',
        'current_year': year,
        'department_id': deptId,
        'academic_session_id': sessionId,
        'created_at': now,
        'updated_at': now,
        'sync_status': 'SYNCED',
        'is_deleted': 0,
        'is_synced': 1,
        'institute_id': instituteId,
      };
      if (existing.isEmpty) {
        await db.insert('classes', row);
      } else {
        await db.update(
          'classes',
          row..remove('id'),
          where: 'id = ?',
          whereArgs: [classId],
        );
      }
      classIds[year] = classId;
    }

    // ── 5. Teachers ──────────────────────────────────────────────────────
    final teacherIds = <String, String>{}; // username → teacherId
    for (var i = 0; i < _kDemoTeachers.length; i++) {
      final entry = _kDemoTeachers[i];
      final username = entry['username']!;
      final userId = userIds[username]!;
      final teacherId = UuidUtils.deterministic('teachers', username);
      final existing = await db.query(
        'teachers',
        where: 'id = ? AND is_deleted = 0',
        whereArgs: [teacherId],
        limit: 1,
      );
      // Round-robin assign each teacher to a class.
      final classId = classIds[years[i % years.length]];
      final row = <String, dynamic>{
        'id': teacherId,
        'name': entry['displayName']!,
        'subject': entry['subject']!,
        'email': entry['email']!,
        'username': username,
        'password': '', // credential lives on the users row
        'class_id': classId,
        'is_active': 1,
        'employee_code': entry['employeeId']!,
        'designation': 'Instructor',
        'department_id': deptId,
        'created_at': now,
        'updated_at': now,
        'sync_status': 'SYNCED',
        'is_deleted': 0,
        'institute_id': instituteId,
        'is_synced': 1,
        'user_id': userId,
      };
      if (existing.isEmpty) {
        await db.insert('teachers', row);
      } else {
        await db.update(
          'teachers',
          row..remove('id'),
          where: 'id = ?',
          whereArgs: [teacherId],
        );
      }
      teacherIds[username] = teacherId;
    }

    // ── 6. Students (15 across CIT 1st / 2nd / 3rd Year) ─────────────────
    final studentIds = <String, String>{}; // username → studentId
    final studentClassId = <String, String>{}; // username → classId
    var rollCounter = 1;
    for (final year in years) {
      final classId = classIds[year]!;
      for (var i = 0; i < 5; i++) {
        final entry = _kDemoStudents[rollCounter - 1];
        final username = entry['username']!;
        final rollNumber =
            'CIT-$_currentYear-${rollCounter.toString().padLeft(3, '0')}';
        final studentId = UuidUtils.deterministic('students', username);
        final existing = await db.query(
          'students',
          where: 'id = ? AND is_deleted = 0',
          whereArgs: [studentId],
          limit: 1,
        );
        final row = <String, dynamic>{
          'id': studentId,
          'name': entry['displayName']!,
          'roll_number': rollNumber,
          'class_id': classId,
          'is_active': 1,
          'roll_no': rollNumber,
          'full_name': entry['displayName']!,
          'father_name': '',
          'department_id': deptId,
          'academic_session_id': sessionId,
          'current_year': year,
          'status': 'ACTIVE',
          'created_at': now,
          'updated_at': now,
          'sync_status': 'SYNCED',
          'is_deleted': 0,
          'is_synced': 1,
          'institute_id': instituteId,
        };
        if (existing.isEmpty) {
          await db.insert('students', row);
        } else {
          await db.update(
            'students',
            row..remove('id'),
            where: 'id = ?',
            whereArgs: [studentId],
          );
        }
        studentIds[username] = studentId;
        studentClassId[username] = classId;
        rollCounter++;
      }
    }

    // ── 7. Subjects (3 per CIT year) ─────────────────────────────────────
    final subjectIds = <String, String>{}; // subjectCode → subjectId
    final subjectTeacherId = <String, String>{}; // subjectCode → teacherId
    for (final entry in _kDemoSubjects) {
      final subjectCode = entry['code']!;
      final year = entry['year']!;
      final classId = classIds[year]!;
      final teacherUsername = entry['teacher']!;
      final teacherId = teacherIds[teacherUsername]!;
      final subjectId = UuidUtils.deterministic('subjects', subjectCode);
      final existing = await db.query(
        'subjects',
        where: 'id = ? AND is_deleted = 0',
        whereArgs: [subjectId],
        limit: 1,
      );
      final row = <String, dynamic>{
        'id': subjectId,
        'name': entry['name']!,
        'code': subjectCode,
        'teacher_name': entry['teacherName']!,
        'class_id': classId,
        'department_id': deptId,
        'academic_session_id': sessionId,
        'year': year,
        'subject_type': 'THEORY',
        'contact_hours': 3.0,
        'teacher_id': teacherId,
        'created_at': now,
        'updated_at': now,
        'sync_status': 'SYNCED',
        'is_deleted': 0,
        'is_synced': 1,
        'institute_id': instituteId,
      };
      if (existing.isEmpty) {
        await db.insert('subjects', row);
      } else {
        await db.update(
          'subjects',
          row..remove('id'),
          where: 'id = ?',
          whereArgs: [subjectId],
        );
      }
      subjectIds[subjectCode] = subjectId;
      subjectTeacherId[subjectCode] = teacherId;
    }

    // ── 8. Subject Chapters & Topics (Course Outline) ─────────────────────
    final chapterIds = <String, String>{}; // '$subjectCode:$chapterNumber' → chapterId
    final topicIds = <String, String>{}; // '$subjectCode:$chapterNumber:$topicOrder' → topicId
    for (final entry in _kDemoSubjects) {
      final subjectCode = entry['code']!;
      final subjectId = subjectIds[subjectCode]!;
      final subjectName = entry['name']!;

      // 2 chapters per subject.
      for (var ch = 1; ch <= 2; ch++) {
        final chapterId = UuidUtils.deterministic(
          'subject_chapters',
          '$subjectCode:ch$ch',
        );
        final existing = await db.query(
          'subject_chapters',
          where: 'id = ? AND is_deleted = 0',
          whereArgs: [chapterId],
          limit: 1,
        );
        final row = <String, dynamic>{
          'id': chapterId,
          'institute_id': instituteId,
          'subject_id': subjectId,
          'title': 'Chapter $ch: ${_chapterTitle(subjectCode, ch)}',
          'chapter_number': ch,
          'description':
              'Core concepts of $subjectName, part $ch of the course outline.',
          'created_at': now,
          'updated_at': now,
          'sync_status': 'SYNCED',
          'is_deleted': 0,
          'is_synced': 1,
        };
        if (existing.isEmpty) {
          await db.insert('subject_chapters', row);
        } else {
          await db.update(
            'subject_chapters',
            row..remove('id'),
            where: 'id = ?',
            whereArgs: [chapterId],
          );
        }
        chapterIds['$subjectCode:$ch'] = chapterId;

        // 3 topics per chapter.
        for (var t = 1; t <= 3; t++) {
          final topicId = UuidUtils.deterministic(
            'subject_topics',
            '$subjectCode:ch$ch:t$t',
          );
          // Mark the first topic of chapter 1 covered for every subject so
          // portals show realistic taught/untested split out of the box.
          final isCovered = (ch == 1 && t == 1) ? 1 : 0;
          final topicExisting = await db.query(
            'subject_topics',
            where: 'id = ? AND is_deleted = 0',
            whereArgs: [topicId],
            limit: 1,
          );
          final topicRow = <String, dynamic>{
            'id': topicId,
            'institute_id': instituteId,
            'subject_id': subjectId,
            'chapter_id': chapterId,
            'title': _topicTitle(subjectCode, ch, t),
            'topic_order': t,
            'is_covered': isCovered,
            'covered_at': isCovered == 1 ? now : null,
            'created_at': now,
            'updated_at': now,
            'sync_status': 'SYNCED',
            'is_deleted': 0,
            'is_synced': 1,
          };
          if (topicExisting.isEmpty) {
            await db.insert('subject_topics', topicRow);
          } else {
            await db.update(
              'subject_topics',
              topicRow..remove('id'),
              where: 'id = ?',
              whereArgs: [topicId],
            );
          }
          topicIds['$subjectCode:$ch:$t'] = topicId;
        }
      }
    }

    // ── 9. Scheduled Tests & Test Topics ──────────────────────────────────
    // A realistic mix of upcoming Class Tests & Exams plus 1 past test and
    // 1 postponed test so all portals show data out of the box.
    final today = DateTime.utc(
      DateTime.now().year,
      DateTime.now().month,
      DateTime.now().day,
    );
    String isoDate(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-'
        '${d.month.toString().padLeft(2, '0')}-'
        '${d.day.toString().padLeft(2, '0')}';

    final scheduledTestData = <Map<String, Object?>>[
      {
        'subjectCode': 'PROG-101',
        'classId': classIds[AcademicYears.firstYear]!,
        'teacherId': teacherIds['teacher_cit_1']!,
        'testType': TestType.classTest.value,
        'title': 'Unit 1 Class Test — Programming Fundamentals',
        'testDate': isoDate(today.add(const Duration(days: 3))),
        'startTime': '09:30',
        'totalMarks': 25,
        'passingMarks': 10,
        'instructions': 'Bring a scientific calculator.',
        'status': TestStatus.scheduled.value,
        'topics': ['PROG-101:1:1', 'PROG-101:1:2'],
      },
      {
        'subjectCode': 'MATH-103',
        'classId': classIds[AcademicYears.firstYear]!,
        'teacherId': teacherIds['teacher_cit_3']!,
        'testType': TestType.exam.value,
        'title': 'Midterm Exam — Engineering Mathematics',
        'testDate': isoDate(today.add(const Duration(days: 7))),
        'startTime': '10:00',
        'totalMarks': 50,
        'passingMarks': 20,
        'instructions': null,
        'status': TestStatus.scheduled.value,
        'topics': ['MATH-103:1:1', 'MATH-103:1:2', 'MATH-103:1:3'],
      },
      {
        'subjectCode': 'DBS-201',
        'classId': classIds[AcademicYears.secondYear]!,
        'teacherId': teacherIds['teacher_cit_1']!,
        'testType': TestType.classTest.value,
        'title': 'SQL Fundamentals Class Test',
        'testDate': isoDate(today.add(const Duration(days: 5))),
        'startTime': '11:15',
        'totalMarks': 20,
        'passingMarks': 8,
        'instructions': null,
        'status': TestStatus.scheduled.value,
        'topics': ['DBS-201:1:1', 'DBS-201:1:2'],
      },
      {
        'subjectCode': 'CAP-102',
        'classId': classIds[AcademicYears.firstYear]!,
        'teacherId': teacherIds['teacher_cit_2']!,
        'testType': TestType.classTest.value,
        'title': 'Past Class Test — Computer Applications',
        'testDate': isoDate(today.subtract(const Duration(days: 5))),
        'startTime': '09:00',
        'totalMarks': 15,
        'passingMarks': 6,
        'instructions': null,
        'status': TestStatus.scheduled.value,
        'topics': ['CAP-102:1:1', 'CAP-102:1:2', 'CAP-102:1:3'],
      },
      {
        'subjectCode': 'SWE-301',
        'classId': classIds[AcademicYears.thirdYear]!,
        'teacherId': teacherIds['teacher_cit_4']!,
        'testType': TestType.exam.value,
        'title': 'Postponed Final Exam — Software Engineering',
        'testDate': isoDate(today.add(const Duration(days: 12))),
        'startTime': '14:00',
        'totalMarks': 100,
        'passingMarks': 40,
        'instructions': 'Open book.',
        'status': TestStatus.postponed.value,
        'topics': ['SWE-301:1:1', 'SWE-301:1:2', 'SWE-301:1:3'],
      },
    ];

    for (final entry in scheduledTestData) {
      final subjectCode = entry['subjectCode']! as String;
      final subjectId = subjectIds[subjectCode]!;
      final testId = UuidUtils.deterministic(
        'scheduled_tests',
        '$subjectCode:${entry['title']!}',
      );
      final existing = await db.query(
        'scheduled_tests',
        where: 'id = ? AND is_deleted = 0',
        whereArgs: [testId],
        limit: 1,
      );
      final row = <String, dynamic>{
        'id': testId,
        'institute_id': instituteId,
        'academic_session_id': sessionId,
        'class_id': entry['classId']! as String,
        'subject_id': subjectId,
        'teacher_id': entry['teacherId']! as String,
        'test_type': entry['testType']! as String,
        'title': entry['title']! as String,
        'test_date': entry['testDate']! as String,
        'start_time': entry['startTime']! as String,
        'total_marks': entry['totalMarks']! as num,
        'passing_marks': entry['passingMarks']! as num,
        'instructions': entry['instructions'],
        'status': entry['status']! as String,
        'created_at': now,
        'updated_at': now,
        'sync_status': 'SYNCED',
        'is_deleted': 0,
        'is_synced': 1,
      };
      if (existing.isEmpty) {
        await db.insert('scheduled_tests', row);
      } else {
        await db.update(
          'scheduled_tests',
          row..remove('id'),
          where: 'id = ?',
          whereArgs: [testId],
        );
      }
      // Link test → topics.
      final topicKeys = entry['topics']! as List<String>;
      for (final key in topicKeys) {
        final topicId = topicIds[key];
        if (topicId == null) continue;
        final linkId = UuidUtils.deterministic(
          'scheduled_test_topics',
          '$testId:$topicId',
        );
        final linkExisting = await db.query(
          'scheduled_test_topics',
          where: 'id = ?',
          whereArgs: [linkId],
          limit: 1,
        );
        if (linkExisting.isEmpty) {
          await db.insert('scheduled_test_topics', {
            'id': linkId,
            'scheduled_test_id': testId,
            'topic_id': topicId,
            'created_at': now,
          });
        }
      }
    }

    // ── 9b. Published results & topic assessments for the seeded past test ──
    final pastTestId = UuidUtils.deterministic(
      'scheduled_tests',
      'CAP-102:Past Class Test — Computer Applications',
    );
    final pastTopicKeys = ['CAP-102:1:1', 'CAP-102:1:2', 'CAP-102:1:3'];
    final firstYearClassId = classIds[AcademicYears.firstYear]!;
    final firstYearStudents = _kDemoStudents
        .where((e) => studentClassId[e['username']!] == firstYearClassId)
        .toList();
    const readinessCycle = [
      'well_prepared',
      'partly_prepared',
      'needs_attention',
    ];
    const sampleMarks = <double?>[13.0, 10.5, 5.0, 14.0, null];
    const sampleRemarks = <String?>[
      'Strong grasp of fundamentals.',
      'Good progress; review core concepts.',
      'Needs extra practice on advanced topics.',
      'Excellent performance across topics.',
      'Absent on test day.',
    ];

    for (var sIdx = 0; sIdx < firstYearStudents.length; sIdx++) {
      final username = firstYearStudents[sIdx]['username']!;
      final studentId = studentIds[username]!;
      final isAbsent = sIdx == 4;
      final marks = sampleMarks[sIdx % sampleMarks.length];
      final remarks = sampleRemarks[sIdx % sampleRemarks.length];
      final resultId = UuidUtils.deterministic(
        'test_results',
        '$pastTestId:$studentId',
      );
      final existingResult = await db.query(
        'test_results',
        where: 'id = ?',
        whereArgs: [resultId],
        limit: 1,
      );
      final resultRow = <String, dynamic>{
        'id': resultId,
        'institute_id': instituteId,
        'scheduled_test_id': pastTestId,
        'student_id': studentId,
        'marks_obtained': isAbsent ? null : marks,
        'is_absent': isAbsent ? 1 : 0,
        'remarks': remarks,
        'published_at': now,
        'created_at': now,
        'updated_at': now,
        'sync_status': 'SYNCED',
        'is_deleted': 0,
        'is_synced': 1,
      };
      if (existingResult.isEmpty) {
        await db.insert('test_results', resultRow);
      } else {
        await db.update(
          'test_results',
          resultRow..remove('id'),
          where: 'id = ?',
          whereArgs: [resultId],
        );
      }

      for (var tIdx = 0; tIdx < pastTopicKeys.length; tIdx++) {
        final topicId = topicIds[pastTopicKeys[tIdx]];
        if (topicId == null) continue;
        final readiness =
            readinessCycle[(sIdx + tIdx) % readinessCycle.length];
        final assessmentId = UuidUtils.deterministic(
          'student_test_topic_assessments',
          '$pastTestId:$studentId:$topicId',
        );
        final existingAssessment = await db.query(
          'student_test_topic_assessments',
          where: 'id = ?',
          whereArgs: [assessmentId],
          limit: 1,
        );
        final assessmentRow = <String, dynamic>{
          'id': assessmentId,
          'institute_id': instituteId,
          'scheduled_test_id': pastTestId,
          'student_id': studentId,
          'topic_id': topicId,
          'readiness_level': readiness,
          'created_at': now,
          'updated_at': now,
          'sync_status': 'SYNCED',
          'is_deleted': 0,
          'is_synced': 1,
        };
        if (existingAssessment.isEmpty) {
          await db.insert('student_test_topic_assessments', assessmentRow);
        } else {
          await db.update(
            'student_test_topic_assessments',
            assessmentRow..remove('id'),
            where: 'id = ?',
            whereArgs: [assessmentId],
          );
        }
      }
    }

    // ── 10. Timetable slots ───────────────────────────────────────────────
    // Each class: Mon–Fri, periods 1–3, subjects rotate through the year's
    // three subjects with their assigned teacher.
    for (final year in years) {
      final classId = classIds[year]!;
      final yearSubjects = _kDemoSubjects
          .where((e) => e['year'] == year)
          .toList();
      for (var dow = DateTime.monday;
          dow <= DateTime.friday;
          dow++) {
        for (var period = 1; period <= _kPeriodsPerDay; period++) {
          final subjectEntry = yearSubjects[(period - 1) % yearSubjects.length];
          final subjectCode = subjectEntry['code']!;
          final subjectId = subjectIds[subjectCode]!;
          final teacherId = subjectTeacherId[subjectCode]!;
          final slotId = UuidUtils.deterministic(
            'timetable_slots',
            '$classId:$dow:$period',
          );
          final existing = await db.query(
            'timetable_slots',
            where: 'id = ? AND is_deleted = 0',
            whereArgs: [slotId],
            limit: 1,
          );
          final startHour = 9 + (period - 1);
          final start = '${startHour.toString().padLeft(2, '0')}:00';
          final end = '${(startHour + 1).toString().padLeft(2, '0')}:00';
          final row = <String, dynamic>{
            'id': slotId,
            'institute_id': instituteId,
            'academic_session_id': sessionId,
            'class_id': classId,
            'subject_id': subjectId,
            'teacher_id': teacherId,
            'room_name': 'CIT-${100 + years.indexOf(year)}',
            'day_of_week': dow,
            'period_slot': period,
            'start_time': start,
            'end_time': end,
            'is_lab': 0,
            'created_at': now,
            'updated_at': now,
            'is_deleted': 0,
            'sync_status': 'SYNCED',
            'is_synced': 1,
          };
          if (existing.isEmpty) {
            await db.insert('timetable_slots', row);
          } else {
            await db.update(
              'timetable_slots',
              row..remove('id'),
              where: 'id = ?',
              whereArgs: [slotId],
            );
          }
        }
      }
    }

    // ── 9. Attendance sessions & records (last 10 weekdays) ──────────────
    await _seedAttendance(db, now, sessionId, classIds, studentIds,
        studentClassId, subjectIds, subjectTeacherId);

    // ── 10. Notices ──────────────────────────────────────────────────────
    final adminId = userIds[_kAdminUsername]!;
    await _seedNotices(db, adminId, userIds, deptId, now);
  }

  /// Wipes all operational demo tables while preserving canonical
  /// departments, academic sessions and the RBAC catalogue.
  ///
  /// Only rows belonging to demo users (known usernames) are removed from
  /// `users`; any other accounts (e.g. real users or dev-bypass accounts)
  /// are left untouched.
  static Future<void> clearDemoData(Database db) async {
    _requireDebug();

    await db.execute('PRAGMA foreign_keys = OFF;');
    await db.execute('BEGIN TRANSACTION;');
    try {
      // Child tables first (FK order).
      await db.delete('attendance_records');
      await db.delete('attendance_sessions');
      await db.delete('timetable_slots');
      // Course outline & test scheduling children (before their parents).
      await db.delete('student_test_topic_assessments');
      await db.delete('test_results');
      await db.delete('scheduled_test_topics');
      await db.delete('subject_topics');
      await db.delete('subject_chapters');
      await db.delete('scheduled_tests');
      await db.delete('subjects');
      await db.delete('students');
      await db.delete('teachers');
      await db.delete('classes');
      await db.delete('notices');
      await db.delete('user_departments');
      await db.delete('user_roles');

      // Demo users only — never touch real or dev-bypass accounts.
      final demoUsernames = <String>[
        ..._kDemoUsers.map((e) => e['username']!),
        ..._kDemoTeachers.map((e) => e['username']!),
        ..._kDemoStudents.map((e) => e['username']!),
      ];
      for (final username in demoUsernames) {
        await db.delete(
          'users',
          where: 'username = ?',
          whereArgs: [username],
        );
      }

      await db.execute('COMMIT;');
    } catch (e) {
      await db.execute('ROLLBACK;');
      rethrow;
    } finally {
      await db.execute('PRAGMA foreign_keys = ON;');
    }
  }

  // -----------------------------------------------------------------------
  // Private helpers
  // -----------------------------------------------------------------------

  static Future<void> _seedAttendance(
    Database db,
    String now,
    String sessionId,
    Map<String, String> classIds,
    Map<String, String> studentIds,
    Map<String, String> studentClassId,
    Map<String, String> subjectIds,
    Map<String, String> subjectTeacherId,
  ) async {
    final instituteId = AppConstants.defaultInstituteId;

    // Last 10 weekdays (Mon–Fri), most recent first → then sorted ascending.
    final weekdays = <DateTime>{};
    var cursor = DateTime.utc(
      DateTime.now().year,
      DateTime.now().month,
      DateTime.now().day,
    );
    while (weekdays.length < _kAttendanceDays) {
      if (cursor.weekday >= DateTime.monday &&
          cursor.weekday <= DateTime.friday) {
        weekdays.add(cursor);
      }
      cursor = cursor.subtract(const Duration(days: 1));
    }
    final sessionDates = weekdays.toList()..sort((a, b) => a.compareTo(b));

    // Remove any previously seeded attendance for these exact dates so the
    // seeder stays idempotent when run on the same day.
    final dateKeys = sessionDates
        .map((d) => AppDateUtils.dateKey(d))
        .toList();
    if (dateKeys.isNotEmpty) {
      await db.delete(
        'attendance_records',
        where: 'date IN (${List.filled(dateKeys.length, '?').join(', ')})',
        whereArgs: dateKeys,
      );
      await db.delete(
        'attendance_sessions',
        where: 'session_date IN (${List.filled(dateKeys.length, '?').join(', ')})',
        whereArgs: dateKeys,
      );
    }

    // Each student's deterministic base attendance rate (70% → 95%).
    final studentRate = <String, double>{};
    var studentIndex = 0;
    for (final entry in _kDemoStudents) {
      studentRate[entry['username']!] = 0.70 + (studentIndex * 0.015);
      studentIndex++;
    }

    for (final sessionDate in sessionDates) {
      final dateKey = AppDateUtils.dateKey(sessionDate);

      for (final year in <String>[
        AcademicYears.firstYear,
        AcademicYears.secondYear,
        AcademicYears.thirdYear,
      ]) {
        final classId = classIds[year]!;
        for (var period = 1; period <= _kPeriodsPerDay; period++) {
          // Resolve the subject / teacher scheduled for this (class, day, period).
          final yearSubjects = _kDemoSubjects
              .where((e) => e['year'] == year)
              .toList();
          final subjectEntry =
              yearSubjects[(period - 1) % yearSubjects.length];
          final subjectCode = subjectEntry['code']!;
          final subjectId = subjectIds[subjectCode]!;
          final teacherId = subjectTeacherId[subjectCode]!;

          final sessionIdUuid = UuidUtils.deterministic(
            'attendance_sessions',
            '$classId:$subjectCode:$dateKey',
          );
          final sessionExists = await db.query(
            'attendance_sessions',
            where: 'id = ? AND is_deleted = 0',
            whereArgs: [sessionIdUuid],
            limit: 1,
          );
          if (sessionExists.isEmpty) {
            await db.insert('attendance_sessions', {
              'id': sessionIdUuid,
              'subject_code': subjectCode,
              'department_id': _citDepartmentId(),
              'faculty_id': teacherId,
              'session_date': dateKey,
              'academic_session_id': sessionId,
              'class_id': classId,
              'year': year,
              'subject_id': subjectId,
              'remarks': 'Demo attendance session',
              'created_at': now,
              'updated_at': now,
              'sync_status': 'SYNCED',
              'is_deleted': 0,
              'institute_id': instituteId,
              'is_synced': 1,
            });
          }
          // One record per student in the class, with varying percentages.
          final studentsInClass = _kDemoStudents.where((e) {
            return studentClassId[e['username']!] == classId;
          }).toList();
          for (final studentEntry in studentsInClass) {
            final studentUsername = studentEntry['username']!;
            final studentId = studentIds[studentUsername]!;
            final recordId = UuidUtils.deterministic(
              'attendance_records',
              '$sessionIdUuid:$studentId',
            );
            final rate = studentRate[studentUsername]!;
            final rnd = Random(_stringHash('$studentId:$dateKey'));
            final roll = rnd.nextDouble();
            final absenceRate = 1 - rate;
            String status;
            DateTime? checkIn;
            if (roll < absenceRate) {
              status = AttendanceStatus.absent.value;
            } else if (roll < absenceRate + 0.05) {
              status = AttendanceStatus.late.value;
              checkIn = DateTime.utc(
                sessionDate.year,
                sessionDate.month,
                sessionDate.day,
                9 + period,
                (rnd.nextInt(30)).toDouble().toInt(),
              );
            } else {
              status = AttendanceStatus.present.value;
              checkIn = DateTime.utc(
                sessionDate.year,
                sessionDate.month,
                sessionDate.day,
                8 + period,
                (rnd.nextInt(45)).toDouble().toInt(),
              );
            }
            await db.insert(
              'attendance_records',
              {
                'id': recordId,
                'session_id': sessionIdUuid,
                'student_id': studentId,
                'date': dateKey,
                'status': status,
                'check_in_time': checkIn?.toIso8601String(),
                'check_out_time': null,
                'created_at': now,
                'updated_at': now,
                'sync_status': 'SYNCED',
                'is_deleted': 0,
                'institute_id': instituteId,
                'is_synced': 1,
              },
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
        }
      }
    }
  }

  static Future<void> _seedNotices(
    Database db,
    String adminId,
    Map<String, String> userIds,
    String deptId,
    String now,
  ) async {
    final instituteId = AppConstants.defaultInstituteId;
    final notices = <Map<String, Object?>>[
      {
        'title': 'Welcome to GILT Attendance System',
        'body': 'Demo data has been seeded. All demo accounts share the '
            'password Demo@1234.',
        'target_role': 'all',
        'department_id': null,
        'is_pinned': '1',
      },
      {
        'title': 'CIT 1st Year Timetable Published',
        'body': 'The weekly timetable for CIT 1st Year (Section A) is now '
            'available on the Timetable screen.',
        'target_role': 'student',
        'department_id': deptId,
        'is_pinned': '0',
      },
      {
        'title': 'Parent Portal Access',
        'body': 'Parents can now view their ward\'s attendance and leave '
            'requests from the Parent View.',
        'target_role': 'parent',
        'department_id': null,
        'is_pinned': '0',
      },
    ];
    for (var i = 0; i < notices.length; i++) {
      final entry = notices[i];
      final noticeId = UuidUtils.deterministic(
        'notices',
        'demo_${i + 1}_${entry['title']!}',
      );
      final existing = await db.query(
        'notices',
        where: 'id = ? AND is_deleted = 0',
        whereArgs: [noticeId],
        limit: 1,
      );
      final row = <String, dynamic>{
        'id': noticeId,
        'institute_id': instituteId,
        'title': entry['title']! as String,
        'body': entry['body']! as String,
        'target_role': entry['target_role'] as String?,
        'department_id': entry['department_id'],
        'is_pinned': int.parse(entry['is_pinned']! as String),
        'published_by': adminId,
        'published_by_name': 'Demo Administrator',
        'created_at': now,
        'updated_at': now,
        'sync_status': 'SYNCED',
        'is_deleted': 0,
        'is_synced': 1,
      };
      if (existing.isEmpty) {
        await db.insert('notices', row);
      } else {
        await db.update(
          'notices',
          row..remove('id'),
          where: 'id = ?',
          whereArgs: [noticeId],
        );
      }
    }
  }
}

// ---------------------------------------------------------------------------
// Seed data constants
// ---------------------------------------------------------------------------

/// Demo administrator.
const _kDemoAdmin = {
  'username': 'admin_demo',
  'displayName': 'Demo Administrator',
  'email': 'admin_demo@institute.edu',
  'role': 'admin',
  'employeeId': 'EMP-ADM-001',
};

/// Demo heads of department.
final List<Map<String, String>> _kDemoHods = [
  {
    'username': 'hod_cit',
    'displayName': 'Demo HOD - CIT',
    'email': 'hod_cit@institute.edu',
    'role': 'hod',
    'employeeId': 'EMP-HOD-001',
  },
  {
    'username': 'hod_lt',
    'displayName': 'Demo HOD - LT',
    'email': 'hod_lt@institute.edu',
    'role': 'hod',
    'employeeId': 'EMP-HOD-002',
  },
];

/// Demo teachers.
final List<Map<String, String>> _kDemoTeachers = [
  {
    'username': 'teacher_cit_1',
    'displayName': 'Demo Teacher - Alina',
    'email': 't1@institute.edu',
    'role': 'teacher',
    'employeeId': 'EMP-TCH-001',
    'subject': 'Programming Fundamentals',
    'teacherName': 'Demo Teacher - Alina',
  },
  {
    'username': 'teacher_cit_2',
    'displayName': 'Demo Teacher - Ben',
    'email': 't2@institute.edu',
    'role': 'teacher',
    'employeeId': 'EMP-TCH-002',
    'subject': 'Computer Applications',
    'teacherName': 'Demo Teacher - Ben',
  },
  {
    'username': 'teacher_cit_3',
    'displayName': 'Demo Teacher - Clara',
    'email': 't3@institute.edu',
    'role': 'teacher',
    'employeeId': 'EMP-TCH-003',
    'subject': 'Engineering Mathematics',
    'teacherName': 'Demo Teacher - Clara',
  },
  {
    'username': 'teacher_cit_4',
    'displayName': 'Demo Teacher - Dev',
    'email': 't4@institute.edu',
    'role': 'teacher',
    'employeeId': 'EMP-TCH-004',
    'subject': 'Software Engineering',
    'teacherName': 'Demo Teacher - Dev',
  },
];

/// Demo students (15, five per CIT year).
final List<Map<String, String>> _kDemoStudents = [
  for (var i = 1; i <= 5; i++)
    {
      'username': 'student_cit_${i.toString().padLeft(2, '0')}',
      'displayName': 'Demo Student ${_studentFirstName(i)}',
      'email': 's${i.toString().padLeft(2, '0')}@institute.edu',
      'role': 'student',
    },
  for (var i = 6; i <= 10; i++)
    {
      'username': 'student_cit_${i.toString().padLeft(2, '0')}',
      'displayName': 'Demo Student ${_studentFirstName(i)}',
      'email': 's${i.toString().padLeft(2, '0')}@institute.edu',
      'role': 'student',
    },
  for (var i = 11; i <= 15; i++)
    {
      'username': 'student_cit_${i.toString().padLeft(2, '0')}',
      'displayName': 'Demo Student ${_studentFirstName(i)}',
      'email': 's${i.toString().padLeft(2, '0')}@institute.edu',
      'role': 'student',
    },
];

/// Demo parents.
final List<Map<String, String>> _kDemoParents = [
  {
    'username': 'parent_1',
    'displayName': 'Demo Parent - One',
    'email': 'p1@institute.edu',
    'role': 'parent',
  },
  {
    'username': 'parent_2',
    'displayName': 'Demo Parent - Two',
    'email': 'p2@institute.edu',
    'role': 'parent',
  },
];

/// All demo users (admin + HODs + teachers + students + parents).
final List<Map<String, String>> _kDemoUsers = <Map<String, String>>[
  _kDemoAdmin,
  ..._kDemoHods,
  ..._kDemoTeachers,
  ..._kDemoStudents,
  ..._kDemoParents,
];

/// Demo subjects (3 per CIT year).
final List<Map<String, String>> _kDemoSubjects = [
  // 1st Year
  {
    'code': 'PROG-101',
    'name': 'Programming Fundamentals',
    'year': AcademicYears.firstYear,
    'teacher': 'teacher_cit_1',
    'teacherName': 'Demo Teacher - Alina',
  },
  {
    'code': 'CAP-102',
    'name': 'Computer Applications',
    'year': AcademicYears.firstYear,
    'teacher': 'teacher_cit_2',
    'teacherName': 'Demo Teacher - Ben',
  },
  {
    'code': 'MATH-103',
    'name': 'Engineering Mathematics',
    'year': AcademicYears.firstYear,
    'teacher': 'teacher_cit_3',
    'teacherName': 'Demo Teacher - Clara',
  },
  // 2nd Year
  {
    'code': 'DBS-201',
    'name': 'Database Systems',
    'year': AcademicYears.secondYear,
    'teacher': 'teacher_cit_1',
    'teacherName': 'Demo Teacher - Alina',
  },
  {
    'code': 'WEB-202',
    'name': 'Web Technologies',
    'year': AcademicYears.secondYear,
    'teacher': 'teacher_cit_2',
    'teacherName': 'Demo Teacher - Ben',
  },
  {
    'code': 'OOP-203',
    'name': 'Object-Oriented Programming',
    'year': AcademicYears.secondYear,
    'teacher': 'teacher_cit_3',
    'teacherName': 'Demo Teacher - Clara',
  },
  // 3rd Year
  {
    'code': 'SWE-301',
    'name': 'Software Engineering',
    'year': AcademicYears.thirdYear,
    'teacher': 'teacher_cit_4',
    'teacherName': 'Demo Teacher - Dev',
  },
  {
    'code': 'NET-302',
    'name': 'Network Administration',
    'year': AcademicYears.thirdYear,
    'teacher': 'teacher_cit_4',
    'teacherName': 'Demo Teacher - Dev',
  },
  {
    'code': 'PRJ-303',
    'name': 'Capstone Project',
    'year': AcademicYears.thirdYear,
    'teacher': 'teacher_cit_4',
    'teacherName': 'Demo Teacher - Dev',
  },
];

String _studentFirstName(int index) {
  final names = <String>[
    'Aarav', 'Bina', 'Carlos', 'Daria', 'Ethan',
    'Fatima', 'George', 'Hina', 'Ivan', 'Julia',
    'Kiran', 'Lena', 'Mohan', 'Nina', 'Omar',
  ];
  return names[index - 1];
}

/// Friendly chapter title for a given subject code and chapter number.
String _chapterTitle(String subjectCode, int chapterNumber) {
  switch (subjectCode) {
    case 'PROG-101':
      return chapterNumber == 1 ? 'Introduction to Programming' : 'Control Flow & Functions';
    case 'CAP-102':
      return chapterNumber == 1 ? 'Word Processing' : 'Spreadsheets & Presentations';
    case 'MATH-103':
      return chapterNumber == 1 ? 'Calculus Basics' : 'Linear Algebra';
    case 'DBS-201':
      return chapterNumber == 1 ? 'Relational Model' : 'SQL Queries';
    case 'WEB-202':
      return chapterNumber == 1 ? 'HTML & CSS' : 'JavaScript Fundamentals';
    case 'OOP-203':
      return chapterNumber == 1 ? 'Classes & Objects' : 'Inheritance & Polymorphism';
    case 'SWE-301':
      return chapterNumber == 1 ? 'Software Lifecycle' : 'Design Patterns';
    case 'NET-302':
      return chapterNumber == 1 ? 'OSI Model' : 'Routing & Switching';
    case 'PRJ-303':
      return chapterNumber == 1 ? 'Project Planning' : 'Implementation & Testing';
    default:
      return 'Chapter $chapterNumber';
  }
}

/// Friendly topic title for a given subject code, chapter, and topic order.
String _topicTitle(String subjectCode, int chapterNumber, int topicOrder) {
  final base = _chapterTitle(subjectCode, chapterNumber);
  switch (topicOrder) {
    case 1:
      return '$base — Fundamentals';
    case 2:
      return '$base — Core Concepts';
    case 3:
      return '$base — Advanced Topics';
    default:
      return '$base — Topic $topicOrder';
  }
}
