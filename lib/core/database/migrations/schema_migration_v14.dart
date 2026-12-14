import 'package:sqflite/sqflite.dart';

/// v14 — Test Results & Topic Assessments.
///
/// Adds two tables to support publishing exam/test marks along with per-student
/// preparation ratings for each topic declared on the test:
///   • `test_results` — marks obtained, absentee flag, remarks, publish timestamp
///   • `student_test_topic_assessments` — per-topic readiness level per student
///
/// All tables follow the offline-first sync pipeline:
///   • `sync_status` / `is_synced` track replication to Supabase.
///   • `is_deleted` performs a soft-delete.
///   • `institute_id` provides tenant isolation.
///
/// All changes are purely additive — no existing tables are modified.
class SchemaMigrationV14 {
  SchemaMigrationV14._();

  static Future<void> execute(Database db) async {
    await _createTestResultsTable(db);
    await _createStudentTestTopicAssessmentsTable(db);
  }

  /// Creates the `test_results` table and its supporting indexes.
  static Future<void> _createTestResultsTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS test_results (
        id                   TEXT PRIMARY KEY,
        institute_id         TEXT NOT NULL,
        scheduled_test_id    TEXT NOT NULL,
        student_id           TEXT NOT NULL,
        marks_obtained       REAL,
        is_absent            INTEGER NOT NULL DEFAULT 0,
        remarks              TEXT,
        published_at         TEXT,
        created_at           TEXT NOT NULL,
        updated_at           TEXT NOT NULL,
        is_deleted           INTEGER NOT NULL DEFAULT 0,
        sync_status          TEXT NOT NULL DEFAULT 'PENDING',
        is_synced            INTEGER NOT NULL DEFAULT 0,
        FOREIGN KEY (scheduled_test_id) REFERENCES scheduled_tests (id) ON DELETE CASCADE,
        FOREIGN KEY (student_id) REFERENCES students (id) ON DELETE CASCADE,
        UNIQUE (scheduled_test_id, student_id)
      )
    ''');

    // Supporting indexes
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_test_results_institute_id
      ON test_results(institute_id)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_test_results_scheduled_test_id
      ON test_results(scheduled_test_id)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_test_results_student_id
      ON test_results(student_id)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_test_results_is_deleted
      ON test_results(is_deleted)
    ''');
  }

  /// Creates the `student_test_topic_assessments` table and its supporting indexes.
  static Future<void> _createStudentTestTopicAssessmentsTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS student_test_topic_assessments (
        id                   TEXT PRIMARY KEY,
        institute_id         TEXT NOT NULL,
        scheduled_test_id    TEXT NOT NULL,
        student_id           TEXT NOT NULL,
        topic_id             TEXT NOT NULL,
        readiness_level      TEXT NOT NULL,
        created_at           TEXT NOT NULL,
        updated_at           TEXT NOT NULL,
        is_deleted           INTEGER NOT NULL DEFAULT 0,
        sync_status          TEXT NOT NULL DEFAULT 'PENDING',
        is_synced            INTEGER NOT NULL DEFAULT 0,
        FOREIGN KEY (scheduled_test_id) REFERENCES scheduled_tests (id) ON DELETE CASCADE,
        FOREIGN KEY (student_id) REFERENCES students (id) ON DELETE CASCADE,
        FOREIGN KEY (topic_id) REFERENCES subject_topics (id) ON DELETE CASCADE,
        UNIQUE (scheduled_test_id, student_id, topic_id)
      )
    ''');

    // Supporting indexes
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_student_test_topic_assessments_institute_id
      ON student_test_topic_assessments(institute_id)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_student_test_topic_assessments_scheduled_test_id
      ON student_test_topic_assessments(scheduled_test_id)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_student_test_topic_assessments_student_id
      ON student_test_topic_assessments(student_id)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_student_test_topic_assessments_topic_id
      ON student_test_topic_assessments(topic_id)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_student_test_topic_assessments_is_deleted
      ON student_test_topic_assessments(is_deleted)
    ''');
  }
}