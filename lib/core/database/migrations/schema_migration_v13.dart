import 'package:sqflite/sqflite.dart';

/// v13 — Course Outline & Test Scheduling.
///
/// Adds four tables to support the syllabus outline (chapters + topics) and
/// scheduled tests with topic linkage:
///   • `subject_chapters` — hierarchical chapters within a subject
///   • `subject_topics` — granular topics within a chapter (with coverage flag)
///   • `scheduled_tests` — class tests / exams with date, time, marks, status
///   • `scheduled_test_topics` — many-to-many link between tests and topics
///
/// All tables follow the offline-first sync pipeline:
///   • `sync_status` / `is_synced` track replication to Supabase.
///   • `is_deleted` performs a soft-delete.
///   • `institute_id` provides tenant isolation.
///
/// All changes are purely additive — no existing tables are modified.
class SchemaMigrationV13 {
  SchemaMigrationV13._();

  static Future<void> execute(Database db) async {
    await _createSubjectChaptersTable(db);
    await _createSubjectTopicsTable(db);
    await _createScheduledTestsTable(db);
    await _createScheduledTestTopicsTable(db);
  }

  /// Creates the `subject_chapters` table and its supporting indexes.
  static Future<void> _createSubjectChaptersTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS subject_chapters (
        id                TEXT PRIMARY KEY,
        institute_id      TEXT NOT NULL,
        subject_id        TEXT NOT NULL,
        title             TEXT NOT NULL,
        chapter_number    INTEGER NOT NULL,
        description       TEXT,
        created_at        TEXT NOT NULL,
        updated_at        TEXT NOT NULL,
        is_deleted        INTEGER NOT NULL DEFAULT 0,
        sync_status       TEXT NOT NULL DEFAULT 'PENDING',
        is_synced         INTEGER NOT NULL DEFAULT 0,
        FOREIGN KEY (subject_id) REFERENCES subjects (id) ON DELETE CASCADE
      )
    ''');

    // Supporting indexes
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_subject_chapters_institute_id
      ON subject_chapters(institute_id)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_subject_chapters_subject_id
      ON subject_chapters(subject_id)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_subject_chapters_is_deleted
      ON subject_chapters(is_deleted)
    ''');
  }

  /// Creates the `subject_topics` table and its supporting indexes.
  static Future<void> _createSubjectTopicsTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS subject_topics (
        id                TEXT PRIMARY KEY,
        institute_id      TEXT NOT NULL,
        subject_id        TEXT NOT NULL,
        chapter_id        TEXT NOT NULL,
        title             TEXT NOT NULL,
        topic_order       INTEGER NOT NULL,
        is_covered        INTEGER NOT NULL DEFAULT 0,
        covered_at        TEXT,
        created_at        TEXT NOT NULL,
        updated_at        TEXT NOT NULL,
        is_deleted        INTEGER NOT NULL DEFAULT 0,
        sync_status       TEXT NOT NULL DEFAULT 'PENDING',
        is_synced         INTEGER NOT NULL DEFAULT 0,
        FOREIGN KEY (subject_id) REFERENCES subjects (id) ON DELETE CASCADE,
        FOREIGN KEY (chapter_id) REFERENCES subject_chapters (id) ON DELETE CASCADE
      )
    ''');

    // Supporting indexes
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_subject_topics_institute_id
      ON subject_topics(institute_id)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_subject_topics_subject_id
      ON subject_topics(subject_id)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_subject_topics_chapter_id
      ON subject_topics(chapter_id)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_subject_topics_is_covered
      ON subject_topics(is_covered)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_subject_topics_is_deleted
      ON subject_topics(is_deleted)
    ''');
  }

  /// Creates the `scheduled_tests` table and its supporting indexes.
  static Future<void> _createScheduledTestsTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS scheduled_tests (
        id                   TEXT PRIMARY KEY,
        institute_id         TEXT NOT NULL,
        academic_session_id  TEXT,
        class_id             TEXT NOT NULL,
        subject_id           TEXT NOT NULL,
        teacher_id           TEXT NOT NULL,
        test_type            TEXT NOT NULL,
        title                TEXT NOT NULL,
        test_date            TEXT NOT NULL,
        start_time           TEXT,
        total_marks          REAL,
        passing_marks        REAL,
        instructions         TEXT,
        status               TEXT NOT NULL DEFAULT 'scheduled',
        created_at           TEXT NOT NULL,
        updated_at           TEXT NOT NULL,
        is_deleted           INTEGER NOT NULL DEFAULT 0,
        sync_status          TEXT NOT NULL DEFAULT 'PENDING',
        is_synced            INTEGER NOT NULL DEFAULT 0,
        FOREIGN KEY (academic_session_id) REFERENCES academic_sessions (id) ON DELETE SET NULL,
        FOREIGN KEY (class_id) REFERENCES classes (id) ON DELETE CASCADE,
        FOREIGN KEY (subject_id) REFERENCES subjects (id) ON DELETE CASCADE,
        FOREIGN KEY (teacher_id) REFERENCES teachers (id) ON DELETE CASCADE
      )
    ''');

    // Supporting indexes
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_scheduled_tests_institute_id
      ON scheduled_tests(institute_id)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_scheduled_tests_academic_session_id
      ON scheduled_tests(academic_session_id)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_scheduled_tests_class_id
      ON scheduled_tests(class_id)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_scheduled_tests_subject_id
      ON scheduled_tests(subject_id)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_scheduled_tests_teacher_id
      ON scheduled_tests(teacher_id)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_scheduled_tests_test_date
      ON scheduled_tests(test_date)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_scheduled_tests_status
      ON scheduled_tests(status)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_scheduled_tests_is_deleted
      ON scheduled_tests(is_deleted)
    ''');
  }

  /// Creates the `scheduled_test_topics` junction table and its indexes.
  static Future<void> _createScheduledTestTopicsTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS scheduled_test_topics (
        id                  TEXT PRIMARY KEY,
        scheduled_test_id   TEXT NOT NULL,
        topic_id            TEXT NOT NULL,
        created_at          TEXT NOT NULL,
        FOREIGN KEY (scheduled_test_id) REFERENCES scheduled_tests (id) ON DELETE CASCADE,
        FOREIGN KEY (topic_id) REFERENCES subject_topics (id) ON DELETE CASCADE
      )
    ''');

    // Supporting indexes
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_scheduled_test_topics_test_id
      ON scheduled_test_topics(scheduled_test_id)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_scheduled_test_topics_topic_id
      ON scheduled_test_topics(topic_id)
    ''');
  }
}