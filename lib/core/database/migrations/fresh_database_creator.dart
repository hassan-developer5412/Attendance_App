import 'package:sqflite/sqflite.dart';
import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/migrations/migration_helpers.dart';

/// Creates the full v7 database schema from scratch.
///
/// Fresh installs start with an empty `users` table — no default admin
/// credentials are seeded. Canonical departments and academic sessions are
/// still seeded idempotently.
///
/// All tables use `TEXT PRIMARY KEY` holding a client-generated v4 UUID.
/// There are no more `INTEGER PRIMARY KEY AUTOINCREMENT` columns.
class FreshDatabaseCreator {
  FreshDatabaseCreator._();

  static Future<void> createAndSeed(Database db) async {
    final batch = db.batch();

    // ── departments ──────────────────────────────────────────────────────────
    batch.execute('''
      CREATE TABLE departments (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        code TEXT NOT NULL UNIQUE,
        description TEXT NOT NULL DEFAULT '',
        is_active INTEGER NOT NULL DEFAULT 1,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        sync_status TEXT NOT NULL,
        is_deleted INTEGER NOT NULL DEFAULT 0,
        institute_id TEXT NOT NULL DEFAULT '${AppConstants.defaultInstituteId}',
        is_synced INTEGER NOT NULL DEFAULT 0
      )
    ''');

    // ── academic_sessions ────────────────────────────────────────────────────
    batch.execute('''
      CREATE TABLE academic_sessions (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        start_date TEXT NOT NULL,
        end_date TEXT NOT NULL,
        is_current INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        sync_status TEXT NOT NULL,
        is_deleted INTEGER NOT NULL DEFAULT 0,
        institute_id TEXT NOT NULL DEFAULT '${AppConstants.defaultInstituteId}',
        is_synced INTEGER NOT NULL DEFAULT 0
      )
    ''');

    // ── users ────────────────────────────────────────────────────────────────
    // id is now TEXT UUID (no more INTEGER AUTOINCREMENT + uuid column).
    batch.execute('''
      CREATE TABLE users (
        id TEXT PRIMARY KEY,
        username TEXT NOT NULL UNIQUE,
        password_hash TEXT NOT NULL,
        display_name TEXT NOT NULL,
        email TEXT NOT NULL,
        role TEXT NOT NULL DEFAULT 'admin',
        roll_no TEXT,
        employee_id TEXT UNIQUE,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        sync_status TEXT NOT NULL,
        is_deleted INTEGER NOT NULL DEFAULT 0,
        institute_id TEXT NOT NULL DEFAULT '${AppConstants.defaultInstituteId}',
        is_synced INTEGER NOT NULL DEFAULT 0,
        auth_user_id TEXT,
        is_default_password INTEGER DEFAULT 0,
        is_suspended INTEGER DEFAULT 0,
        suspended_at TEXT,
        suspended_reason TEXT,
        failed_login_attempts INTEGER DEFAULT 0,
        locked_until TEXT,
        password_changed_at TEXT,
        last_login_at TEXT,
        session_expires_at TEXT,
        photo_path TEXT,
        phone TEXT,
        whatsapp TEXT
      )
    ''');

    // ── classes ──────────────────────────────────────────────────────────────
    batch.execute('''
      CREATE TABLE classes (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        section TEXT NOT NULL,
        room TEXT NOT NULL,
        class_name TEXT NOT NULL DEFAULT '',
        current_year TEXT NOT NULL DEFAULT '',
        department_id TEXT,
        academic_session_id TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        sync_status TEXT NOT NULL,
        is_deleted INTEGER NOT NULL DEFAULT 0,
        institute_id TEXT NOT NULL DEFAULT '${AppConstants.defaultInstituteId}',
        is_synced INTEGER NOT NULL DEFAULT 0
      )
    ''');

    // ── teachers ─────────────────────────────────────────────────────────────
    batch.execute('''
      CREATE TABLE teachers (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        subject TEXT NOT NULL,
        email TEXT NOT NULL DEFAULT '',
        username TEXT NOT NULL DEFAULT '',
        password TEXT NOT NULL DEFAULT '',
        class_id TEXT,
        is_active INTEGER NOT NULL DEFAULT 1,
        employee_code TEXT,
        designation TEXT NOT NULL DEFAULT 'Instructor',
        department_id TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        sync_status TEXT NOT NULL,
        is_deleted INTEGER NOT NULL DEFAULT 0,
        institute_id TEXT NOT NULL DEFAULT '${AppConstants.defaultInstituteId}',
        is_synced INTEGER NOT NULL DEFAULT 0,
        user_id TEXT REFERENCES users(id) ON DELETE SET NULL,
        phone TEXT,
        whatsapp TEXT,
        FOREIGN KEY (class_id) REFERENCES classes (id) ON DELETE SET NULL
      )
    ''');

    // ── students ─────────────────────────────────────────────────────────────
    batch.execute('''
      CREATE TABLE students (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        roll_number TEXT NOT NULL,
        class_id TEXT,
        is_active INTEGER NOT NULL DEFAULT 1,
        roll_no TEXT,
        full_name TEXT,
        registration_no TEXT,
        father_name TEXT NOT NULL DEFAULT '',
        department_id TEXT,
        academic_session_id TEXT,
        current_year TEXT NOT NULL DEFAULT '1st Year',
        status TEXT NOT NULL DEFAULT 'ACTIVE',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        sync_status TEXT NOT NULL,
        is_deleted INTEGER NOT NULL DEFAULT 0,
        institute_id TEXT NOT NULL DEFAULT '${AppConstants.defaultInstituteId}',
        is_synced INTEGER NOT NULL DEFAULT 0,
        photo_path TEXT,
        student_phone TEXT,
        student_whatsapp TEXT,
        parent_phone TEXT,
        parent_whatsapp TEXT,
        FOREIGN KEY (class_id) REFERENCES classes (id) ON DELETE CASCADE
      )
    ''');

    // ── subjects ─────────────────────────────────────────────────────────────
    batch.execute('''
      CREATE TABLE subjects (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        code TEXT NOT NULL,
        teacher_name TEXT NOT NULL,
        class_id TEXT NOT NULL,
        department_id TEXT,
        academic_session_id TEXT,
        year TEXT NOT NULL DEFAULT '',
        subject_type TEXT NOT NULL DEFAULT 'THEORY',
        contact_hours REAL NOT NULL DEFAULT 0,
        teacher_id TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        sync_status TEXT NOT NULL,
        is_deleted INTEGER NOT NULL DEFAULT 0,
        institute_id TEXT NOT NULL DEFAULT '${AppConstants.defaultInstituteId}',
        is_synced INTEGER NOT NULL DEFAULT 0,
        FOREIGN KEY (class_id) REFERENCES classes (id) ON DELETE CASCADE
      )
    ''');

    // ── attendance_sessions ───────────────────────────────────────────────────
    batch.execute('''
      CREATE TABLE attendance_sessions (
        id TEXT PRIMARY KEY,
        subject_code TEXT NOT NULL DEFAULT '',
        department_id TEXT NOT NULL DEFAULT '',
        faculty_id TEXT NOT NULL DEFAULT '',
        session_date TEXT NOT NULL,
        academic_session_id TEXT NOT NULL DEFAULT '',
        class_id TEXT,
        year TEXT NOT NULL DEFAULT '',
        subject_id TEXT,
        remarks TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        sync_status TEXT NOT NULL,
        is_deleted INTEGER NOT NULL DEFAULT 0,
        institute_id TEXT NOT NULL DEFAULT '${AppConstants.defaultInstituteId}',
        is_synced INTEGER NOT NULL DEFAULT 0
      )
    ''');

    // ── attendance_records ───────────────────────────────────────────────────
    batch.execute('''
      CREATE TABLE attendance_records (
        id TEXT PRIMARY KEY,
        session_id TEXT,
        student_id TEXT NOT NULL,
        date TEXT NOT NULL,
        status TEXT NOT NULL,
        check_in_time TEXT,
        check_out_time TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        sync_status TEXT NOT NULL,
        is_deleted INTEGER NOT NULL DEFAULT 0,
        institute_id TEXT NOT NULL DEFAULT '${AppConstants.defaultInstituteId}',
        is_synced INTEGER NOT NULL DEFAULT 0,
        FOREIGN KEY (student_id) REFERENCES students (id) ON DELETE CASCADE,
        UNIQUE (session_id, student_id)
      )
    ''');

    // ── leave_requests ───────────────────────────────────────────────────────
    batch.execute('''
      CREATE TABLE leave_requests (
        id TEXT PRIMARY KEY,
        requester_name TEXT NOT NULL,
        leave_type TEXT NOT NULL,
        start_date TEXT NOT NULL,
        end_date TEXT NOT NULL,
        reason TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'pending',
        student_id TEXT,
        remarks TEXT,
        attachment_url TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        sync_status TEXT NOT NULL,
        is_deleted INTEGER NOT NULL DEFAULT 0,
        institute_id TEXT NOT NULL DEFAULT '${AppConstants.defaultInstituteId}',
        is_synced INTEGER NOT NULL DEFAULT 0
      )
    ''');

    // ── lab_inventory ────────────────────────────────────────────────────────
    batch.execute('''
      CREATE TABLE lab_inventory (
        id TEXT PRIMARY KEY,
        item_name TEXT NOT NULL,
        department_id TEXT NOT NULL,
        category TEXT NOT NULL,
        current_stock REAL NOT NULL DEFAULT 0,
        unit TEXT NOT NULL DEFAULT 'pcs',
        reorder_level REAL NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        sync_status TEXT NOT NULL,
        is_deleted INTEGER NOT NULL DEFAULT 0,
        institute_id TEXT NOT NULL DEFAULT '${AppConstants.defaultInstituteId}',
        is_synced INTEGER NOT NULL DEFAULT 0
      )
    ''');

    // ── notices ──────────────────────────────────────────────────────────────
    batch.execute('''
      CREATE TABLE IF NOT EXISTS notices (
        id               TEXT PRIMARY KEY,
        institute_id     TEXT NOT NULL,
        title            TEXT NOT NULL,
        body             TEXT NOT NULL,
        target_role      TEXT,
        department_id    TEXT REFERENCES departments(id) ON DELETE SET NULL,
        attachment_url   TEXT,
        is_pinned        INTEGER NOT NULL DEFAULT 0,
        published_by     TEXT NOT NULL,
        published_by_name TEXT,
        created_at       TEXT NOT NULL,
        updated_at       TEXT NOT NULL,
        is_deleted       INTEGER NOT NULL DEFAULT 0,
        sync_status      TEXT NOT NULL DEFAULT 'PENDING',
        is_synced        INTEGER NOT NULL DEFAULT 0
      )
    ''');

    // ── timetable_slots ──────────────────────────────────────────────────────
    batch.execute('''
      CREATE TABLE IF NOT EXISTS timetable_slots (
        id                TEXT PRIMARY KEY,
        institute_id      TEXT NOT NULL,
        academic_session_id TEXT,
        class_id          TEXT NOT NULL,
        subject_id        TEXT NOT NULL,
        teacher_id        TEXT NOT NULL,
        room_name         TEXT NOT NULL,
        day_of_week       INTEGER NOT NULL,
        period_slot       INTEGER NOT NULL,
        start_time        TEXT NOT NULL,
        end_time          TEXT NOT NULL,
        is_lab            INTEGER NOT NULL DEFAULT 0,
        created_at        TEXT NOT NULL,
        updated_at        TEXT NOT NULL,
        is_deleted        INTEGER NOT NULL DEFAULT 0,
        sync_status       TEXT NOT NULL DEFAULT 'PENDING',
        is_synced         INTEGER NOT NULL DEFAULT 0,
        FOREIGN KEY (academic_session_id) REFERENCES academic_sessions (id) ON DELETE SET NULL
      )
    ''');

    // ── subject_chapters ───────────────────────────────────────────────────────
    batch.execute('''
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

    // ── subject_topics ─────────────────────────────────────────────────────────
    batch.execute('''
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

    // ── scheduled_tests ────────────────────────────────────────────────────────
    batch.execute('''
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

    // ── scheduled_test_topics ──────────────────────────────────────────────────
    batch.execute('''
      CREATE TABLE IF NOT EXISTS scheduled_test_topics (
        id                  TEXT PRIMARY KEY,
        scheduled_test_id   TEXT NOT NULL,
        topic_id            TEXT NOT NULL,
        created_at          TEXT NOT NULL,
        FOREIGN KEY (scheduled_test_id) REFERENCES scheduled_tests (id) ON DELETE CASCADE,
        FOREIGN KEY (topic_id) REFERENCES subject_topics (id) ON DELETE CASCADE
      )
    ''');

    // ── test_results ───────────────────────────────────────────────────────────
    batch.execute('''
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

    // ── student_test_topic_assessments ─────────────────────────────────────────
    batch.execute('''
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

    // ── sync_queue ───────────────────────────────────────────────────────────
    batch.execute('''
      CREATE TABLE sync_queue (
        id TEXT PRIMARY KEY,
        entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        operation TEXT NOT NULL,
        payload TEXT NOT NULL,
        created_at TEXT NOT NULL,
        retry_count INTEGER NOT NULL DEFAULT 0,
        last_error TEXT,
        status TEXT NOT NULL DEFAULT 'PENDING',
        next_retry_at TEXT
      )
    ''');

    await batch.commit(noResult: true);

    // ── Supporting indexes ────────────────────────────────────────────────
    await db.execute('''
      CREATE UNIQUE INDEX IF NOT EXISTS idx_users_auth_user_id
      ON users(auth_user_id)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_teachers_user_id
      ON teachers(user_id)
    ''');

    // ── Notices indexes ───────────────────────────────────────────────────
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_notices_institute_id
      ON notices(institute_id)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_notices_department_id
      ON notices(department_id)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_notices_target_role
      ON notices(target_role)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_notices_created_at
      ON notices(created_at)
    ''');

    // ── Timetable slots indexes ───────────────────────────────────────────
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_timetable_slots_institute_id
      ON timetable_slots(institute_id)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_timetable_slots_academic_session_id
      ON timetable_slots(academic_session_id)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_timetable_slots_class_id
      ON timetable_slots(class_id)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_timetable_slots_teacher_id
      ON timetable_slots(teacher_id)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_timetable_slots_day_period
      ON timetable_slots(day_of_week, period_slot)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_timetable_slots_is_deleted
      ON timetable_slots(is_deleted)
    ''');

    // ── Subject chapters indexes ──────────────────────────────────────────────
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

    // ── Subject topics indexes ────────────────────────────────────────────────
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

    // ── Scheduled tests indexes ───────────────────────────────────────────────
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

    // ── Scheduled test topics indexes ─────────────────────────────────────────
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_scheduled_test_topics_test_id
      ON scheduled_test_topics(scheduled_test_id)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_scheduled_test_topics_topic_id
      ON scheduled_test_topics(topic_id)
    ''');

    // ── Test results indexes ────────────────────────────────────────────────────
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

    // ── Student test topic assessments indexes ──────────────────────────────────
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

    await MigrationHelpers.seedDepartments(db);
    await MigrationHelpers.seedAcademicSessions(db);
  }
}
