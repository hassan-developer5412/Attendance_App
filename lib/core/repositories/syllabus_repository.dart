import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/errors/offline_write_exception.dart';
import 'package:attendance_app/core/models/subject_outline_models.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/services/sync_service.dart';

/// Persists `subject_chapters` and `subject_topics` to SQLite and queues
/// Supabase sync records.
class SyllabusRepository {
  SyllabusRepository({DatabaseHelper? dbHelper})
      : _dbHelper = dbHelper ?? DatabaseHelper.instance;

  final DatabaseHelper _dbHelper;

  void _requireSyllabusManage() {
    if (!PermissionService.instance.hasPermission(
          PermissionCodes.syllabusManage,
        )) {
      throw PermissionDeniedException(PermissionCodes.syllabusManage);
    }
  }

  // ---------------------------------------------------------------------------
  // CHAPTERS
  // ---------------------------------------------------------------------------

  Future<List<SubjectChapter>> getAllChapters() async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'subject_chapters',
      where: 'is_deleted = 0',
      orderBy: 'subject_id ASC, chapter_number ASC',
    );
    return rows.map(SubjectChapter.fromMap).toList();
  }

  Future<List<SubjectChapter>> getChaptersBySubject(String subjectId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'subject_chapters',
      where: 'subject_id = ? AND is_deleted = 0',
      whereArgs: [subjectId],
      orderBy: 'chapter_number ASC',
    );
    return rows.map(SubjectChapter.fromMap).toList();
  }

  Future<SubjectChapter?> getChapterById(String id) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'subject_chapters',
      where: 'id = ? AND is_deleted = 0',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return SubjectChapter.fromMap(rows.first);
  }

  Future<SubjectChapter> insertChapter(SubjectChapter chapter) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    _requireSyllabusManage();
    final db = await _dbHelper.database;
    await db.insert('subject_chapters', chapter.toMap());
    SyncService.instance.schedulePush(
      'subject_chapters',
      idColumn: 'id',
      idValue: chapter.id,
    );
    return chapter;
  }

  Future<void> updateChapter(SubjectChapter chapter) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    _requireSyllabusManage();
    final db = await _dbHelper.database;
    final now = DateTime.now().toUtc();
    final updated = chapter.copyWith(
      updatedAt: now,
      syncStatus: SyncStatus.pending,
      isSynced: false,
    );
    await db.update(
      'subject_chapters',
      updated.toMap(),
      where: 'id = ?',
      whereArgs: [chapter.id],
    );
    SyncService.instance.schedulePush(
      'subject_chapters',
      idColumn: 'id',
      idValue: chapter.id,
    );
  }

  Future<void> softDeleteChapter(String id) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    _requireSyllabusManage();
    final db = await _dbHelper.database;
    final now = DateTime.now().toUtc().toIso8601String();
    late final List<String> childTopicIds;
    await db.transaction((txn) async {
      await txn.update(
        'subject_chapters',
        {
          'is_deleted': 1,
          'updated_at': now,
          'sync_status': 'PENDING',
          'is_synced': 0,
        },
        where: 'id = ?',
        whereArgs: [id],
      );

      final topicRows = await txn.query(
        'subject_topics',
        columns: ['id'],
        where: 'chapter_id = ? AND is_deleted = 0',
        whereArgs: [id],
      );
      childTopicIds = topicRows.map((r) => r['id'] as String).toList();

      if (childTopicIds.isNotEmpty) {
        await txn.update(
          'subject_topics',
          {
            'is_deleted': 1,
            'updated_at': now,
            'sync_status': 'PENDING',
            'is_synced': 0,
          },
          where: 'chapter_id = ? AND is_deleted = 0',
          whereArgs: [id],
        );
      }
    });

    SyncService.instance.schedulePush(
      'subject_chapters',
      idColumn: 'id',
      idValue: id,
    );
    for (final topicId in childTopicIds) {
      SyncService.instance.schedulePush(
        'subject_topics',
        idColumn: 'id',
        idValue: topicId,
      );
    }
  }

  Future<List<SubjectChapter>> getChaptersPendingSync() async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'subject_chapters',
      where: "sync_status = 'PENDING'",
    );
    return rows.map(SubjectChapter.fromMap).toList();
  }

  // ---------------------------------------------------------------------------
  // TOPICS
  // ---------------------------------------------------------------------------

  Future<List<SubjectTopic>> getAllTopics() async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'subject_topics',
      where: 'is_deleted = 0',
      orderBy: 'subject_id ASC, chapter_id ASC, topic_order ASC',
    );
    return rows.map(SubjectTopic.fromMap).toList();
  }

  Future<List<SubjectTopic>> getTopicsByChapter(String chapterId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'subject_topics',
      where: 'chapter_id = ? AND is_deleted = 0',
      whereArgs: [chapterId],
      orderBy: 'topic_order ASC',
    );
    return rows.map(SubjectTopic.fromMap).toList();
  }

  Future<List<SubjectTopic>> getTopicsBySubject(String subjectId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'subject_topics',
      where: 'subject_id = ? AND is_deleted = 0',
      whereArgs: [subjectId],
      orderBy: 'chapter_id, topic_order ASC',
    );
    return rows.map(SubjectTopic.fromMap).toList();
  }

  Future<SubjectTopic?> getTopicById(String id) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'subject_topics',
      where: 'id = ? AND is_deleted = 0',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return SubjectTopic.fromMap(rows.first);
  }

  Future<List<TopicCoverageInfo>> getAllTopicCoverage() async {
    final db = await _dbHelper.database;
    final rows = await db.rawQuery('''
      SELECT
        t.id,
        t.institute_id,
        t.subject_id,
        t.chapter_id,
        t.title,
        t.topic_order,
        t.is_covered,
        t.covered_at,
        t.created_at,
        t.updated_at,
        t.sync_status,
        t.is_deleted,
        t.is_synced,
        COUNT(DISTINCT st.id) as test_count
      FROM subject_topics t
      JOIN subject_chapters c ON c.id = t.chapter_id AND c.is_deleted = 0
      LEFT JOIN scheduled_test_topics stt ON stt.topic_id = t.id
      LEFT JOIN scheduled_tests st ON st.id = stt.scheduled_test_id
        AND st.status != 'cancelled'
        AND st.is_deleted = 0
      WHERE t.is_deleted = 0
      GROUP BY t.id
      ORDER BY t.subject_id, c.chapter_number ASC, t.topic_order ASC
    ''');

    return rows.map(TopicCoverageInfo.fromMap).toList();
  }

  Future<List<TopicCoverageInfo>> getTopicCoverageForSubject(String subjectId) async {
    final db = await _dbHelper.database;
    final rows = await db.rawQuery('''
      SELECT
        t.id,
        t.institute_id,
        t.subject_id,
        t.chapter_id,
        t.title,
        t.topic_order,
        t.is_covered,
        t.covered_at,
        t.created_at,
        t.updated_at,
        t.sync_status,
        t.is_deleted,
        t.is_synced,
        COUNT(DISTINCT st.id) as test_count
      FROM subject_topics t
      JOIN subject_chapters c ON c.id = t.chapter_id AND c.is_deleted = 0
      LEFT JOIN scheduled_test_topics stt ON stt.topic_id = t.id
      LEFT JOIN scheduled_tests st ON st.id = stt.scheduled_test_id
        AND st.status != 'cancelled'
        AND st.is_deleted = 0
      WHERE t.subject_id = ? AND t.is_deleted = 0
      GROUP BY t.id
      ORDER BY c.chapter_number ASC, t.topic_order ASC
    ''', [subjectId]);

    return rows.map((row) => TopicCoverageInfo.fromMap(row)).toList();
  }

  Future<SubjectTopic> insertTopic(SubjectTopic topic) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    _requireSyllabusManage();
    final db = await _dbHelper.database;
    await db.insert('subject_topics', topic.toMap());
    SyncService.instance.schedulePush(
      'subject_topics',
      idColumn: 'id',
      idValue: topic.id,
    );
    return topic;
  }

  Future<void> updateTopic(SubjectTopic topic) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    _requireSyllabusManage();
    final db = await _dbHelper.database;
    final now = DateTime.now().toUtc();
    final updated = topic.copyWith(
      updatedAt: now,
      syncStatus: SyncStatus.pending,
      isSynced: false,
    );
    await db.update(
      'subject_topics',
      updated.toMap(),
      where: 'id = ?',
      whereArgs: [topic.id],
    );
    SyncService.instance.schedulePush(
      'subject_topics',
      idColumn: 'id',
      idValue: topic.id,
    );
  }

  Future<void> softDeleteTopic(String id) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    _requireSyllabusManage();
    final db = await _dbHelper.database;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.update(
      'subject_topics',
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
      'subject_topics',
      idColumn: 'id',
      idValue: id,
    );
  }

  Future<void> setTopicCovered(String topicId, bool covered) async {
    if (!SyncService.instance.isOnline) throw const OfflineWriteException();
    _requireSyllabusManage();
    final db = await _dbHelper.database;
    final now = DateTime.now().toUtc();
    await db.update(
      'subject_topics',
      {
        'is_covered': covered ? 1 : 0,
        'covered_at': covered ? now.toIso8601String() : null,
        'updated_at': now.toIso8601String(),
        'sync_status': 'PENDING',
        'is_synced': 0,
      },
      where: 'id = ?',
      whereArgs: [topicId],
    );
    SyncService.instance.schedulePush(
      'subject_topics',
      idColumn: 'id',
      idValue: topicId,
    );
  }

  Future<List<SubjectTopic>> getTopicsPendingSync() async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'subject_topics',
      where: "sync_status = 'PENDING'",
    );
    return rows.map(SubjectTopic.fromMap).toList();
  }
}

/// Coverage info for a topic: the topic itself plus how many non-cancelled
/// scheduled tests include it.
class TopicCoverageInfo {
  const TopicCoverageInfo({
    required this.topic,
    required this.testCount,
  });

  final SubjectTopic topic;
  final int testCount;

  factory TopicCoverageInfo.fromMap(Map<String, dynamic> map) {
    return TopicCoverageInfo(
      topic: SubjectTopic.fromMap(map),
      testCount: (map['test_count'] as num? ?? 0).toInt(),
    );
  }
}