import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/models/scheduled_test.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/services/sync_service.dart';
import 'package:attendance_app/core/utils/uuid_utils.dart';

/// Thrown when a test operation requires Supabase connectivity but the device
/// is offline or Supabase is not ready.
class TestOfflineException implements Exception {
  final String message;
  const TestOfflineException(this.message);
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
    this.ensureOnline,
  }) : _dbHelper = dbHelper ?? DatabaseHelper.instance;

  final DatabaseHelper _dbHelper;
  final Future<void> Function()? ensureOnline;

  void _requireTestManage() {
    if (!PermissionService.instance.hasPermission(
          PermissionCodes.testManage,
        )) {
      throw PermissionDeniedException(PermissionCodes.testManage);
    }
  }

  Future<void> _assertSupabaseReady() async {
    if (ensureOnline != null) {
      await ensureOnline!();
      return;
    }
    if (!SyncService.instance.isEnabled ||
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
    _requireTestManage();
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
    _requireTestManage();
    await _assertSupabaseReady();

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
    _requireTestManage();
    await _assertSupabaseReady();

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
    _requireTestManage();
    await _assertSupabaseReady();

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
    _requireTestManage();
    await _assertSupabaseReady();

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
}