import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/errors/offline_write_exception.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/models/scheduled_test.dart';
import 'package:attendance_app/core/models/test_result_models.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/services/sync_service.dart';
import 'package:attendance_app/core/utils/uuid_utils.dart';

/// Thrown when a test operation requires Supabase connectivity but the device
/// is offline or Supabase is not ready.
class TestOfflineException extends OfflineWriteException {
  const TestOfflineException([
    super.message = OfflineWriteException.defaultMessage,
  ]);

  @override
  String toString() => 'TestOfflineException: $message';
}

/// Persists `scheduled_tests` and `scheduled_test_topics` to SQLite and queues
/// Supabase sync records.
///
/// Creating, rescheduling, or cancelling a test checks connectivity/Supabase
/// readiness before publishing (throwing [TestOfflineException] if offline).
/// Reading cached tests from SQLite works fully offline.
class ScheduledTestRepository {
  ScheduledTestRepository({
    DatabaseHelper? dbHelper,
    this._ensureOnline,
  })  : _dbHelper = dbHelper ?? DatabaseHelper.instance;

  final DatabaseHelper _dbHelper;
  final Future<void> Function()? _ensureOnline;

  Future<String?> _resolveDepartmentId(
    dynamic db, {
    String? classId,
    String? subjectId,
  }) async {
    if (classId != null && classId.isNotEmpty) {
      final rows = await db.query(
        'classes',
        columns: ['department_id'],
        where: 'id = ? AND is_deleted = 0',
        whereArgs: [classId],
        limit: 1,
      );
      if (rows.isNotEmpty) {
        final deptId = rows.first['department_id'] as String?;
        if (deptId != null && deptId.isNotEmpty) return deptId;
      }
    }
    if (subjectId != null && subjectId.isNotEmpty) {
      final rows = await db.query(
        'subjects',
        columns: ['department_id'],
        where: 'id = ? AND is_deleted = 0',
        whereArgs: [subjectId],
        limit: 1,
      );
      if (rows.isNotEmpty) {
        final deptId = rows.first['department_id'] as String?;
        if (deptId != null && deptId.isNotEmpty) return deptId;
      }
    }
    return null;
  }

  Future<bool> _isTeacherAssignedToSubject(
    dynamic db, {
    required String teacherId,
    required String subjectId,
  }) async {
    final subjectRows = await db.query(
      'subjects',
      columns: ['teacher_id'],
      where: 'id = ? AND is_deleted = 0',
      whereArgs: [subjectId],
      limit: 1,
    );
    if (subjectRows.isNotEmpty &&
        subjectRows.first['teacher_id'] == teacherId) {
      return true;
    }
    final slotRows = await db.query(
      'timetable_slots',
      columns: ['id'],
      where: 'teacher_id = ? AND subject_id = ? AND is_deleted = 0',
      whereArgs: [teacherId, subjectId],
      limit: 1,
    );
    return slotRows.isNotEmpty;
  }

  Future<bool> _authorizeDepartmentScope(
    dynamic db, {
    required String uid,
    required String? departmentId,
  }) async {
    if (departmentId == null || departmentId.isEmpty) return false;
    final userDepts = PermissionService.instance.departmentIdsForUser(uid);
    return userDepts.contains(departmentId);
  }

  Future<void> _requireTestManage({
    String? testId,
    String? classId,
    String? subjectId,
    String? teacherId,
    bool verifySubjectAssignmentForTeacher = false,
  }) async {
    final uid = PermissionService.instance.currentUserId;
    if (uid == null || PermissionService.instance.isUserSuspended(uid)) {
      throw PermissionDeniedException(
        PermissionCodes.testManage,
        userId: uid,
      );
    }

    // Fail fast if caller lacks test.manage globally.
    PermissionService.instance.requirePermission(
      PermissionCodes.testManage,
      userId: uid,
    );

    final db = await _dbHelper.database;

    String? resolvedClassId = classId;
    String? resolvedSubjectId = subjectId;
    String? resolvedTeacherId = teacherId;
    bool missingExistingRow = false;

    if (testId != null) {
      final existingRows = await db.query(
        'scheduled_tests',
        columns: ['class_id', 'subject_id', 'teacher_id'],
        where: 'id = ? AND is_deleted = 0',
        whereArgs: [testId],
        limit: 1,
      );
      if (existingRows.isEmpty) {
        missingExistingRow = true;
      } else {
        resolvedClassId ??= existingRows.first['class_id'] as String?;
        resolvedSubjectId ??= existingRows.first['subject_id'] as String?;
        resolvedTeacherId ??= existingRows.first['teacher_id'] as String?;
      }
    }

    if (missingExistingRow) {
      // Allow offline checks to surface TestOfflineException when the record
      // does not exist locally yet; online callers still fail closed below.
      return;
    }

    final departmentId = await _resolveDepartmentId(
      db,
      classId: resolvedClassId,
      subjectId: resolvedSubjectId,
    );

    PermissionService.instance.requirePermission(
      PermissionCodes.testManage,
      userId: uid,
      departmentId: departmentId,
    );

    final roleIds = PermissionService.instance.roleIdsForUser(uid);
    final roles = roleIds
        .map((id) =>
            PermissionService.instance.roleById(id) ??
            PermissionService.instance.roleByCode(id))
        .whereType<Role>()
        .where((r) => !r.isDeleted)
        .toList();

    // Super admin or institute-wide roles (requirePermission already verified
    // explicit test.manage grant for non-super_admin institute-wide roles).
    if (PermissionService.instance.isSuperAdmin(userId: uid) ||
        roles.any((r) => r.isInstituteWide)) {
      return;
    }

    // Department-scoped roles (HOD / custom roles): require matching departmentId
    // on both class and subject when present.
    final isDeptScoped = roles.any((r) => r.code == 'hod' || r.isCustom);
    if (isDeptScoped) {
      final classDept = await _resolveDepartmentId(db, classId: resolvedClassId);
      final subjectDept =
          await _resolveDepartmentId(db, subjectId: resolvedSubjectId);
      final effectiveDept = classDept ?? subjectDept;
      final classAllowed = classDept == null ||
          await _authorizeDepartmentScope(db, uid: uid, departmentId: classDept);
      final subjectAllowed = subjectDept == null ||
          await _authorizeDepartmentScope(
            db,
            uid: uid,
            departmentId: subjectDept,
          );
      if (effectiveDept != null && classAllowed && subjectAllowed) {
        return;
      }
    }

    // Non-manager teachers (or HOD acting without matching department scope):
    // strictly require teacher ownership (test.teacherId == currentTeacher.id).
    final teacherRows = await db.query(
      'teachers',
      columns: ['id'],
      where: 'user_id = ? AND is_deleted = 0',
      whereArgs: [uid],
      limit: 1,
    );
    if (teacherRows.isEmpty) {
      throw PermissionDeniedException(
        PermissionCodes.testManage,
        userId: uid,
        departmentId: departmentId,
      );
    }
    final currentTeacherId = teacherRows.first['id'] as String;
    if (resolvedTeacherId == null || resolvedTeacherId != currentTeacherId) {
      throw PermissionDeniedException(
        PermissionCodes.testManage,
        userId: uid,
        departmentId: departmentId,
      );
    }
    if (verifySubjectAssignmentForTeacher &&
        resolvedSubjectId != null &&
        resolvedSubjectId.isNotEmpty) {
      final assigned = await _isTeacherAssignedToSubject(
        db,
        teacherId: currentTeacherId,
        subjectId: resolvedSubjectId,
      );
      if (!assigned) {
        throw PermissionDeniedException(
          PermissionCodes.testManage,
          userId: uid,
          departmentId: departmentId,
        );
      }
    }
  }

  /// Ensures an existing test record exists and is authorized after verifying
  /// connectivity (so online mutations on missing rows fail closed for
  /// non-institute-wide users).
  Future<void> _requireExistingTestAfterOnline(String testId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'scheduled_tests',
      columns: ['id'],
      where: 'id = ? AND is_deleted = 0',
      whereArgs: [testId],
      limit: 1,
    );
    if (rows.isEmpty) {
      final uid = PermissionService.instance.currentUserId;
      final roleIds = uid == null
          ? const <String>{}
          : PermissionService.instance.roleIdsForUser(uid);
      final isInstituteWide = uid != null &&
          (PermissionService.instance.isSuperAdmin(userId: uid) ||
              roleIds.any((id) {
                final role = PermissionService.instance.roleById(id) ??
                    PermissionService.instance.roleByCode(id);
                return role != null && !role.isDeleted && role.isInstituteWide;
              }));
      if (!isInstituteWide) {
        throw PermissionDeniedException(
          PermissionCodes.testManage,
          userId: uid,
        );
      }
    }
  }

  Future<void> _assertSupabaseReady() async {
    if (_ensureOnline != null) {
      await _ensureOnline();
      return;
    }
    if (!SyncService.instance.isOnline ||
        !SyncService.instance.isEnabled ||
        SyncService.instance.syncState == SyncState.offline) {
      throw const TestOfflineException(
        'Cannot create, reschedule, or cancel tests while offline. '
        'Please connect to the internet and sign in to publish tests.',
      );
    }
    if (!SyncService.instance.isAuthenticated) {
      throw const TestOfflineException(
        'No active session. Please sign in to create or modify tests.',
      );
    }
    try {
      await Supabase.instance.client
          .from('profiles')
          .select('id')
          .limit(1)
          .timeout(const Duration(seconds: 5));
    } on PostgrestException {
      // Server responded over the network; connectivity is live.
    } catch (_) {
      throw const TestOfflineException(
        'Unable to reach the server. Please check your internet connection '
        'before publishing or modifying a test.',
      );
    }
  }

  // ---------------------------------------------------------------------------
  // READ (fully offline)
  // ---------------------------------------------------------------------------

  Future<List<ScheduledTest>> getAll({bool includeDeleted = false}) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'scheduled_tests',
      where: includeDeleted ? null : 'is_deleted = 0',
      orderBy: 'test_date DESC, created_at DESC',
    );
    return rows.map(ScheduledTest.fromMap).toList();
  }

  Future<ScheduledTest?> getById(String id) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'scheduled_tests',
      where: 'id = ? AND is_deleted = 0',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return ScheduledTest.fromMap(rows.first);
  }

  Future<List<ScheduledTest>> getByClass(String classId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'scheduled_tests',
      where: 'class_id = ? AND is_deleted = 0',
      whereArgs: [classId],
      orderBy: 'test_date ASC',
    );
    return rows.map(ScheduledTest.fromMap).toList();
  }

  Future<List<ScheduledTest>> getBySubject(String subjectId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'scheduled_tests',
      where: 'subject_id = ? AND is_deleted = 0',
      whereArgs: [subjectId],
      orderBy: 'test_date ASC',
    );
    return rows.map(ScheduledTest.fromMap).toList();
  }

  Future<List<ScheduledTest>> getByTeacher(String teacherId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'scheduled_tests',
      where: 'teacher_id = ? AND is_deleted = 0',
      whereArgs: [teacherId],
      orderBy: 'test_date ASC',
    );
    return rows.map(ScheduledTest.fromMap).toList();
  }

  Future<List<ScheduledTest>> getByAcademicSession(String sessionId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'scheduled_tests',
      where: 'academic_session_id = ? AND is_deleted = 0',
      whereArgs: [sessionId],
      orderBy: 'test_date ASC',
    );
    return rows.map(ScheduledTest.fromMap).toList();
  }

  /// Loads all non-deleted tests along with their attached topic IDs & titles.
  Future<List<ScheduledTestWithTopics>> getAllWithTopics() async {
    final db = await _dbHelper.database;
    final testRows = await db.query(
      'scheduled_tests',
      where: 'is_deleted = 0',
      orderBy: 'test_date ASC, start_time ASC, created_at DESC',
    );
    if (testRows.isEmpty) return const [];

    final linkRows = await db.rawQuery('''
      SELECT stt.scheduled_test_id, stt.topic_id, t.title
      FROM scheduled_test_topics stt
      JOIN subject_topics t ON t.id = stt.topic_id
      WHERE t.is_deleted = 0
      ORDER BY t.topic_order ASC
    ''');

    final topicIdsByTest = <String, List<String>>{};
    final topicTitlesByTest = <String, List<String>>{};
    for (final row in linkRows) {
      final testId = row['scheduled_test_id'] as String;
      topicIdsByTest.putIfAbsent(testId, () => []).add(row['topic_id'] as String);
      topicTitlesByTest.putIfAbsent(testId, () => []).add(row['title'] as String);
    }

    return testRows.map((row) {
      final test = ScheduledTest.fromMap(row);
      return ScheduledTestWithTopics(
        test: test,
        topicIds: topicIdsByTest[test.id] ?? const [],
        topicTitles: topicTitlesByTest[test.id] ?? const [],
      );
    }).toList();
  }

  Future<List<ScheduledTest>> getByDateRange(
    String startDate,
    String endDate, {
    String? classId,
    String? subjectId,
    String? teacherId,
  }) async {
    final db = await _dbHelper.database;
    final conditions = <String>['is_deleted = 0', 'test_date BETWEEN ? AND ?'];
    final args = <Object?>[startDate, endDate];

    if (classId != null) {
      conditions.add('class_id = ?');
      args.add(classId);
    }
    if (subjectId != null) {
      conditions.add('subject_id = ?');
      args.add(subjectId);
    }
    if (teacherId != null) {
      conditions.add('teacher_id = ?');
      args.add(teacherId);
    }

    final rows = await db.query(
      'scheduled_tests',
      where: conditions.join(' AND '),
      whereArgs: args,
      orderBy: 'test_date ASC, start_time ASC',
    );
    return rows.map(ScheduledTest.fromMap).toList();
  }

  Future<ScheduledTestWithTopics?> getWithTopics(String testId) async {
    final test = await getById(testId);
    if (test == null) return null;

    final db = await _dbHelper.database;
    final rows = await db.rawQuery('''
      SELECT stt.topic_id, t.title
      FROM scheduled_test_topics stt
      JOIN subject_topics t ON t.id = stt.topic_id
      WHERE stt.scheduled_test_id = ? AND t.is_deleted = 0
    ''', [testId]);

    return ScheduledTestWithTopics(
      test: test,
      topicIds: rows.map((r) => r['topic_id'] as String).toList(),
      topicTitles: rows.map((r) => r['title'] as String).toList(),
    );
  }

  Future<List<String>> getTopicIdsForTest(String testId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'scheduled_test_topics',
      columns: ['topic_id'],
      where: 'scheduled_test_id = ?',
      whereArgs: [testId],
    );
    return rows.map((r) => r['topic_id'] as String).toList();
  }

  Future<List<ScheduledTest>> getTestsForTopic(String topicId) async {
    final db = await _dbHelper.database;
    final rows = await db.rawQuery('''
      SELECT st.*
      FROM scheduled_tests st
      JOIN scheduled_test_topics stt ON stt.scheduled_test_id = st.id
      WHERE stt.topic_id = ? AND st.is_deleted = 0 AND st.status != 'cancelled'
      ORDER BY st.test_date ASC
    ''', [topicId]);
    return rows.map(ScheduledTest.fromMap).toList();
  }

  Future<List<ScheduledTest>> getPendingSync() async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'scheduled_tests',
      where: "sync_status = 'PENDING'",
    );
    return rows.map(ScheduledTest.fromMap).toList();
  }

  // ---------------------------------------------------------------------------
  // WRITE (requires Supabase connectivity)
  // ---------------------------------------------------------------------------

  Future<ScheduledTest> insert(ScheduledTest test, List<String> topicIds) async {
    await _requireTestManage(
      classId: test.classId,
      subjectId: test.subjectId,
      teacherId: test.teacherId,
      verifySubjectAssignmentForTeacher: true,
    );
    await _assertSupabaseReady();

    final db = await _dbHelper.database;
    final uniqueTopicIds = topicIds.toSet().toList();
    final createdLinks = <String>[];
    final createdAt = DateTime.now().toUtc().toIso8601String();

    await db.transaction((txn) async {
      await txn.insert('scheduled_tests', test.toMap());
      for (final topicId in uniqueTopicIds) {
        final linkId = UuidUtils.generate();
        createdLinks.add(linkId);
        await txn.insert('scheduled_test_topics', {
          'id': linkId,
          'scheduled_test_id': test.id,
          'topic_id': topicId,
          'created_at': createdAt,
        });
      }
    });

    SyncService.instance.schedulePush(
      'scheduled_tests',
      idColumn: 'id',
      idValue: test.id,
    );
    for (final linkId in createdLinks) {
      SyncService.instance.schedulePush(
        'scheduled_test_topics',
        idColumn: 'id',
        idValue: linkId,
      );
    }
    return test;
  }

  Future<void> update(ScheduledTest test, List<String> topicIds) async {
    await _requireTestManage(testId: test.id);
    await _requireTestManage(
      classId: test.classId,
      subjectId: test.subjectId,
      teacherId: test.teacherId,
      verifySubjectAssignmentForTeacher: true,
    );
    await _assertSupabaseReady();
    await _requireExistingTestAfterOnline(test.id);

    final db = await _dbHelper.database;
    final now = DateTime.now().toUtc();
    final updated = test.copyWith(
      updatedAt: now,
      syncStatus: SyncStatus.pending,
      isSynced: false,
    );
    final uniqueTopicIds = topicIds.toSet().toList();
    final createdLinks = <String>[];
    final createdAt = now.toIso8601String();

    await db.transaction((txn) async {
      await txn.update(
        'scheduled_tests',
        updated.toMap(),
        where: 'id = ?',
        whereArgs: [test.id],
      );
      // Replace topic links locally.
      await txn.delete(
        'scheduled_test_topics',
        where: 'scheduled_test_id = ?',
        whereArgs: [test.id],
      );
      for (final topicId in uniqueTopicIds) {
        final linkId = UuidUtils.generate();
        createdLinks.add(linkId);
        await txn.insert('scheduled_test_topics', {
          'id': linkId,
          'scheduled_test_id': test.id,
          'topic_id': topicId,
          'created_at': createdAt,
        });
      }
    });

    SyncService.instance.schedulePush(
      'scheduled_tests',
      idColumn: 'id',
      idValue: test.id,
    );
    await SyncService.instance.deleteRemoteByColumn(
      'scheduled_test_topics',
      column: 'scheduled_test_id',
      value: test.id,
    );
    for (final linkId in createdLinks) {
      SyncService.instance.schedulePush(
        'scheduled_test_topics',
        idColumn: 'id',
        idValue: linkId,
      );
    }
  }

  Future<void> updateStatus(String testId, TestStatus status) async {
    await _requireTestManage(testId: testId);
    await _assertSupabaseReady();
    await _requireExistingTestAfterOnline(testId);

    final db = await _dbHelper.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.update(
      'scheduled_tests',
      {
        'status': status.value,
        'updated_at': now,
        'sync_status': 'PENDING',
        'is_synced': 0,
      },
      where: 'id = ?',
      whereArgs: [testId],
    );
    SyncService.instance.schedulePush(
      'scheduled_tests',
      idColumn: 'id',
      idValue: testId,
    );
  }

  /// Marks a test as cancelled after verifying connectivity/Supabase readiness.
  Future<void> cancel(String testId) => updateStatus(testId, TestStatus.cancelled);

  /// Updates the test's date/time and status (defaults to [TestStatus.postponed]).
  Future<void> reschedule(
    String testId,
    String newDate,
    String? newStartTime, {
    TestStatus status = TestStatus.postponed,
  }) async {
    await _requireTestManage(testId: testId);
    await _assertSupabaseReady();
    await _requireExistingTestAfterOnline(testId);

    final db = await _dbHelper.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.update(
      'scheduled_tests',
      {
        'test_date': newDate,
        'start_time': newStartTime,
        'status': status.value,
        'updated_at': now,
        'sync_status': 'PENDING',
        'is_synced': 0,
      },
      where: 'id = ?',
      whereArgs: [testId],
    );
    SyncService.instance.schedulePush(
      'scheduled_tests',
      idColumn: 'id',
      idValue: testId,
    );
  }

  Future<void> softDelete(String id) async {
    await _requireTestManage(testId: id);
    await _assertSupabaseReady();
    await _requireExistingTestAfterOnline(id);

    final db = await _dbHelper.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.update(
      'scheduled_tests',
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
      'scheduled_tests',
      idColumn: 'id',
      idValue: id,
    );
  }

  // ---------------------------------------------------------------------------
  // TEST RESULTS & TOPIC ASSESSMENTS (requires Supabase connectivity)
  // ---------------------------------------------------------------------------

  /// Saves/publishes a batch of [TestResult] and [StudentTopicAssessment] rows
  /// for a [scheduledTestId] in a single transaction.
  ///
  /// This enforces the same active network/Supabase check used when publishing tests.
  /// The [publishedAt] timestamp is set to now for all test results that don't
  /// already have one.
  ///
  /// Throws [TestOfflineException] if offline or unauthenticated.
  Future<void> publishTestResults({
    required String scheduledTestId,
    required List<TestResult> results,
    required List<StudentTopicAssessment> assessments,
  }) async {
    await _requireTestManage(testId: scheduledTestId);
    await _assertSupabaseReady();
    await _requireExistingTestAfterOnline(scheduledTestId);

    final db = await _dbHelper.database;
    final now = DateTime.now().toUtc();
    final createdResultIds = <String>[];
    final createdAssessmentIds = <String>[];

    await db.transaction((txn) async {
      // Upsert test results
      for (final result in results) {
        final existing = await txn.query(
          'test_results',
          where: 'scheduled_test_id = ? AND student_id = ?',
          whereArgs: [scheduledTestId, result.studentId],
          limit: 1,
        );

        final updatedResult = result.copyWith(
          updatedAt: now,
          syncStatus: SyncStatus.pending,
          isSynced: false,
          publishedAt: result.publishedAt ?? now,
        );

        if (existing.isEmpty) {
          // Insert new
          await txn.insert('test_results', updatedResult.toMap());
          createdResultIds.add(updatedResult.id);
        } else {
          // Update existing
          final existingId = existing.first['id'] as String;
          await txn.update(
            'test_results',
            updatedResult.copyWith(id: existingId).toMap(),
            where: 'id = ?',
            whereArgs: [existingId],
          );
          createdResultIds.add(existingId);
        }
      }

      // Upsert topic assessments
      for (final assessment in assessments) {
        final existing = await txn.query(
          'student_test_topic_assessments',
          where: 'scheduled_test_id = ? AND student_id = ? AND topic_id = ?',
          whereArgs: [scheduledTestId, assessment.studentId, assessment.topicId],
          limit: 1,
        );

        final updatedAssessment = assessment.copyWith(
          updatedAt: now,
          syncStatus: SyncStatus.pending,
          isSynced: false,
        );

        if (existing.isEmpty) {
          // Insert new
          await txn.insert('student_test_topic_assessments', updatedAssessment.toMap());
          createdAssessmentIds.add(updatedAssessment.id);
        } else {
          // Update existing
          final existingId = existing.first['id'] as String;
          await txn.update(
            'student_test_topic_assessments',
            updatedAssessment.copyWith(id: existingId).toMap(),
            where: 'id = ?',
            whereArgs: [existingId],
          );
          createdAssessmentIds.add(existingId);
        }
      }
    });

    // Schedule sync pushes
    for (final id in createdResultIds) {
      SyncService.instance.schedulePush(
        'test_results',
        idColumn: 'id',
        idValue: id,
      );
    }
    for (final id in createdAssessmentIds) {
      SyncService.instance.schedulePush(
        'student_test_topic_assessments',
        idColumn: 'id',
        idValue: id,
      );
    }
  }

  /// Gets all test results for a specific scheduled test.
  Future<List<TestResult>> getResultsForTest(String scheduledTestId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'test_results',
      where: 'scheduled_test_id = ? AND is_deleted = 0',
      whereArgs: [scheduledTestId],
      orderBy: 'created_at DESC',
    );
    return rows.map(TestResult.fromMap).toList();
  }

  /// Gets a specific student's test result for a scheduled test.
  Future<TestResult?> getResultForStudent(
    String scheduledTestId,
    String studentId,
  ) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'test_results',
      where: 'scheduled_test_id = ? AND student_id = ? AND is_deleted = 0',
      whereArgs: [scheduledTestId, studentId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return TestResult.fromMap(rows.first);
  }

  /// Gets all topic assessments for a specific scheduled test.
  Future<List<StudentTopicAssessment>> getAssessmentsForTest(
    String scheduledTestId,
  ) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'student_test_topic_assessments',
      where: 'scheduled_test_id = ? AND is_deleted = 0',
      whereArgs: [scheduledTestId],
      orderBy: 'student_id, created_at',
    );
    return rows.map(StudentTopicAssessment.fromMap).toList();
  }

  /// Gets topic assessments for a specific student in a scheduled test.
  Future<List<StudentTopicAssessment>> getAssessmentsForStudentInTest(
    String scheduledTestId,
    String studentId,
  ) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'student_test_topic_assessments',
      where:
          'scheduled_test_id = ? AND student_id = ? AND is_deleted = 0',
      whereArgs: [scheduledTestId, studentId],
      orderBy: 'created_at',
    );
    return rows.map(StudentTopicAssessment.fromMap).toList();
  }

  /// Gets all test results for a specific student across all tests.
  Future<List<TestResult>> getResultsForStudent(String studentId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'test_results',
      where: 'student_id = ? AND is_deleted = 0',
      whereArgs: [studentId],
      orderBy: 'created_at DESC',
    );
    return rows.map(TestResult.fromMap).toList();
  }

  /// Gets all topic assessments for a specific student across all tests.
  Future<List<StudentTopicAssessment>> getAssessmentsForStudent(
    String studentId,
  ) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'student_test_topic_assessments',
      where: 'student_id = ? AND is_deleted = 0',
      whereArgs: [studentId],
      orderBy: 'scheduled_test_id, created_at',
    );
    return rows.map(StudentTopicAssessment.fromMap).toList();
  }

  /// Gets aggregated topic strengths/weaknesses for a student within a subject.
  ///
  /// Joins assessments with scheduled tests and topics to compute per-topic
  /// readiness counts. Used for student/parent dashboards.
  Future<List<StudentTopicAggregate>> getTopicAggregatesForStudentInSubject(
    String studentId,
    String subjectId,
  ) async {
    final db = await _dbHelper.database;
    final rows = await db.rawQuery('''
      SELECT
        sta.topic_id,
        t.title as topic_title,
        st.subject_id,
        s.name as subject_name,
        SUM(CASE WHEN sta.readiness_level = 'well_prepared' THEN 1 ELSE 0 END) as well_prepared_count,
        SUM(CASE WHEN sta.readiness_level = 'partly_prepared' THEN 1 ELSE 0 END) as partly_prepared_count,
        SUM(CASE WHEN sta.readiness_level = 'needs_attention' THEN 1 ELSE 0 END) as needs_attention_count,
        COUNT(*) as total_assessments
      FROM student_test_topic_assessments sta
      JOIN scheduled_tests st ON st.id = sta.scheduled_test_id
      JOIN subject_topics t ON t.id = sta.topic_id
      JOIN subjects s ON s.id = st.subject_id
      WHERE sta.student_id = ?
        AND sta.is_deleted = 0
        AND st.is_deleted = 0
        AND t.is_deleted = 0
        AND s.is_deleted = 0
        AND st.subject_id = ?
      GROUP BY sta.topic_id, t.title, st.subject_id, s.name
      ORDER BY t.topic_order ASC
    ''', [studentId, subjectId]);

    return rows.map((row) => StudentTopicAggregate(
          topicId: row['topic_id'] as String,
          topicTitle: row['topic_title'] as String,
          subjectId: row['subject_id'] as String,
          subjectName: row['subject_name'] as String,
          wellPreparedCount: (row['well_prepared_count'] as num?)?.toInt() ?? 0,
          partlyPreparedCount: (row['partly_prepared_count'] as num?)?.toInt() ?? 0,
          needsAttentionCount: (row['needs_attention_count'] as num?)?.toInt() ?? 0,
          totalAssessments: (row['total_assessments'] as num?)?.toInt() ?? 0,
        )).toList();
  }

  /// Gets all test results for a test with their topic assessments (for teachers).
  Future<List<TestResultWithAssessments>> getResultsWithAssessmentsForTest(
    String scheduledTestId,
  ) async {
    final results = await getResultsForTest(scheduledTestId);
    final assessments = await getAssessmentsForTest(scheduledTestId);

    final assessmentsByStudent = <String, List<StudentTopicAssessment>>{};
    for (final a in assessments) {
      assessmentsByStudent
          .putIfAbsent(a.studentId, () => [])
          .add(a);
    }

    return results
        .map((r) => TestResultWithAssessments(
              result: r,
              assessments: assessmentsByStudent[r.studentId] ?? const [],
            ))
        .toList();
  }

  /// Gets pending sync test results.
  Future<List<TestResult>> getPendingSyncResults() async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'test_results',
      where: "sync_status = 'PENDING'",
    );
    return rows.map(TestResult.fromMap).toList();
  }

  /// Gets pending sync topic assessments.
  Future<List<StudentTopicAssessment>> getPendingSyncAssessments() async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'student_test_topic_assessments',
      where: "sync_status = 'PENDING'",
    );
    return rows.map(StudentTopicAssessment.fromMap).toList();
  }
}

/// Represents a test result with its associated topic assessments for a student.
class TestResultWithAssessments {
  const TestResultWithAssessments({
    required this.result,
    required this.assessments,
  });

  final TestResult result;
  final List<StudentTopicAssessment> assessments;
}