import 'package:sqflite/sqflite.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/migrations/fresh_database_creator.dart';
import 'package:attendance_app/core/database/migrations/migration_helpers.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v8.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v9.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v10.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v11.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v12.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v13.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v14.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v15.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v16.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v17.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v18.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v19.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v20.dart';

class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._init();
  DatabaseHelper._init() : _testDatabase = null;

  /// Creates a [DatabaseHelper] backed by an existing [Database] for testing.
  /// Bypasses file-based `openDatabase` entirely.
  DatabaseHelper.forTesting(this._testDatabase);

  final Database? _testDatabase;
  static Database? _database;

  /// Sets or clears an in-memory database instance for testing.
  static void setTestDatabase(Database? db) {
    _database = db;
  }

  Future<Database> get database async {
    if (_testDatabase != null) return _testDatabase;
    if (_database != null) return _database!;
    _database = await _initDB('gilt_attendance.db');
    return _database!;
  }

  Future<Database> _initDB(String filePath) async {
    final db = await openDatabase(
      filePath,
      version: 21,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
      onDowngrade: _onDowngrade,
    );
    await db.execute('PRAGMA foreign_keys = ON;');
    await SchemaMigrationV9.execute(db);

    // Safety: ensure `users` has every column expected by User.toMap() /
    // UserRepository, even on databases created before these columns existed
    // or on fresh installs where the creator omitted them. This runs on every
    // open so existing local .db files are healed without crashing.
    await _ensureUsersColumns(db);

    return db;
  }

  /// Adds `roll_no` and `employee_id` to `users` when they are missing.
  /// Uses `PRAGMA table_info(users)` so it is safe to re-run and never fails
  /// on an existing column.
  Future<void> _ensureUsersColumns(Database db) async {
    final info = await db.rawQuery("PRAGMA table_info('users')");
    final columns = info.map((row) => row['name'] as String).toSet();
    await MigrationHelpers.addColumnIfNotExists(db, 'users', 'roll_no', 'TEXT');
    await MigrationHelpers.addColumnIfNotExists(
      db,
      'users',
      'photo_path',
      'TEXT NULL',
    );
    await MigrationHelpers.addColumnIfNotExists(
      db,
      'students',
      'photo_path',
      'TEXT NULL',
    );
    await MigrationHelpers.addColumnIfNotExists(
      db,
      'users',
      'employee_id',
      'TEXT UNIQUE',
    );
    // Ensure `updated_at` default also exists (defensive, mirrors v7/v8).
    if (!columns.contains('updated_at')) {
      await MigrationHelpers.addColumnIfNotExists(
        db,
        'users',
        'updated_at',
        "TEXT NOT NULL DEFAULT (datetime('now'))",
      );
    }
  }

  Future _onCreate(Database db, int version) async {
    await FreshDatabaseCreator.createAndSeed(db);
    await SchemaMigrationV9.execute(db);
    await SchemaMigrationV15.execute(db);
    await SchemaMigrationV16.execute(db);
    await SchemaMigrationV17.execute(db);
    await SchemaMigrationV18.execute(db);
    await SchemaMigrationV19.execute(db);
    await SchemaMigrationV20.execute(db);
  }

  Future _onUpgrade(Database db, int oldVersion, int newVersion) async {
    // Additive migrations only - never drop tables
    if (oldVersion < 7) {
      if (oldVersion < 6) {
        // Handled as needed
      }
    }
    if (oldVersion < 8) {
      await MigrationHelpers.addColumnIfNotExists(
        db,
        'users',
        'roll_no',
        'TEXT',
      );
      await MigrationHelpers.addColumnIfNotExists(
        db,
        'users',
        'employee_id',
        'TEXT UNIQUE',
      );
      await MigrationHelpers.addColumnIfNotExists(
        db,
        'users',
        'display_name',
        "TEXT NOT NULL DEFAULT ''",
      );
      await MigrationHelpers.addColumnIfNotExists(
        db,
        'users',
        'role',
        "TEXT NOT NULL DEFAULT 'admin'",
      );
      await MigrationHelpers.addColumnIfNotExists(
        db,
        'users',
        'is_deleted',
        'INTEGER NOT NULL DEFAULT 0',
      );
      await MigrationHelpers.addColumnIfNotExists(
        db,
        'users',
        'is_default_password',
        'INTEGER NOT NULL DEFAULT 0',
      );
      await MigrationHelpers.addColumnIfNotExists(
        db,
        'users',
        'suspended_reason',
        'TEXT',
      );
      await MigrationHelpers.addColumnIfNotExists(
        db,
        'users',
        'failed_login_attempts',
        'INTEGER NOT NULL DEFAULT 0',
      );
      await MigrationHelpers.addColumnIfNotExists(
        db,
        'users',
        'locked_until',
        'TEXT',
      );
      await MigrationHelpers.addColumnIfNotExists(
        db,
        'users',
        'password_changed_at',
        'TEXT',
      );
      await MigrationHelpers.addColumnIfNotExists(
        db,
        'users',
        'last_login_at',
        'TEXT',
      );
      await MigrationHelpers.addColumnIfNotExists(
        db,
        'users',
        'session_expires_at',
        'TEXT',
      );
      await MigrationHelpers.addColumnIfNotExists(
        db,
        'users',
        'auth_user_id',
        'TEXT',
      );
      await MigrationHelpers.addColumnIfNotExists(
        db,
        'users',
        'institute_id',
        "TEXT NOT NULL DEFAULT '${AppConstants.defaultInstituteId}'",
      );
      await MigrationHelpers.addColumnIfNotExists(
        db,
        'users',
        'is_synced',
        'INTEGER NOT NULL DEFAULT 0',
      );
      await MigrationHelpers.addColumnIfNotExists(
        db,
        'users',
        'sync_status',
        "TEXT NOT NULL DEFAULT 'PENDING'",
      );
      await MigrationHelpers.addColumnIfNotExists(
        db,
        'users',
        'updated_at',
        "TEXT NOT NULL DEFAULT (datetime('now'))",
      );
      await db.execute('''CREATE TABLE IF NOT EXISTS password_reset_codes (
        email TEXT PRIMARY KEY,
        code_hash TEXT NOT NULL,
        attempts INTEGER NOT NULL DEFAULT 0,
        used_at TEXT,
        expires_at TEXT NOT NULL,
        created_at TEXT NOT NULL
      )''');
    }
    if (oldVersion < 9) {
      await SchemaMigrationV9.execute(db);
    }
    if (oldVersion < 10) {
      // v8 adds sync_queue.status / next_retry_at for capped retries and the
      // quarantine dead-letter queue (applied once on upgrade).
      await SchemaMigrationV8.execute(db);
      // v10 makes students.class_id nullable and backfills deterministic IDs
      // on the composite-key join tables (user_roles, user_departments).
      await SchemaMigrationV10.execute(db);
    }
    if (oldVersion < 11) {
      // v11 adds the `notices` table and seeds notice.view / notice.manage
      // RBAC permissions with their role grants.
      await SchemaMigrationV11.execute(db);
      await MigrationHelpers.seedRolesAndPermissions(db);
    }
    if (oldVersion < 12) {
      // v12 adds the `timetable_slots` table and seeds timetable.view /
      // timetable.manage RBAC permissions with their role grants.
      await SchemaMigrationV12.execute(db);
      await MigrationHelpers.seedRolesAndPermissions(db);
    }
    if (oldVersion < 13) {
      // v13 adds Course Outline & Test Scheduling:
      // subject_chapters, subject_topics, scheduled_tests, scheduled_test_topics
      // plus syllabus.view/manage and test.view/manage RBAC permissions.
      await SchemaMigrationV13.execute(db);
      await MigrationHelpers.seedRolesAndPermissions(db);
    }
    if (oldVersion < 14) {
      // v14 adds Test Results & Topic Assessments:
      // test_results, student_test_topic_assessments tables with marks,
      // absentee flags, and per-topic readiness ratings.
      await SchemaMigrationV14.execute(db);
      await MigrationHelpers.seedRolesAndPermissions(db);
    }
    if (oldVersion < 15) {
      await SchemaMigrationV15.execute(db);
    }
    if (oldVersion < 16) {
      await SchemaMigrationV16.execute(db);
    }
    if (oldVersion < 17) {
      await SchemaMigrationV17.execute(db);
    }
    if (oldVersion < 18) {
      await SchemaMigrationV18.execute(db);
    }
    if (oldVersion < 19) {
      await SchemaMigrationV19.execute(db);
    }
    if (oldVersion < 20) {
      // v20 adds the per-user `user_permission_overrides` table (grant/revoke
      // permission overrides layered on top of the core RBAC roles).
      await SchemaMigrationV20.execute(db);
    }
    if (oldVersion < 21) {
      await SchemaMigrationV20.execute(db);
    }
    await db.execute('PRAGMA foreign_keys = ON;');
  }

  Future _onDowngrade(Database db, int oldVersion, int newVersion) async {
    await db.execute('PRAGMA foreign_keys = ON;');
  }

  Future<int> insert(String table, Map<String, dynamic> data) async {
    final db = await database;
    return await db.insert(table, data);
  }

  Future<List<Map<String, dynamic>>> query(
    String table, {
    String? where,
    List<Object?>? whereArgs,
    String? orderBy,
  }) async {
    final db = await database;
    return await db.query(
      table,
      where: where,
      whereArgs: whereArgs,
      orderBy: orderBy,
    );
  }

  Future<int> update(
    String table, {
    required Map<String, dynamic> data,
    required String where,
    List<Object?>? whereArgs,
  }) async {
    final db = await database;
    return await db.update(table, data, where: where, whereArgs: whereArgs);
  }

  Future<int> delete(
    String table, {
    required String where,
    List<Object?>? whereArgs,
  }) async {
    final db = await database;
    return await db.delete(table, where: where, whereArgs: whereArgs);
  }

  Future close() async {
    final db = await database;
    db.close();
    _database = null;
  }
}
