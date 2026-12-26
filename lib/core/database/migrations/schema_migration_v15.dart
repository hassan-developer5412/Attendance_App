import 'dart:developer' as developer;

import 'package:sqflite/sqflite.dart';

/// v15 — authoritative student account links and parent-to-child links.
class SchemaMigrationV15 {
  SchemaMigrationV15._();

  static Future<void> execute(DatabaseExecutor db) async {
    final studentColumns = await db.rawQuery("PRAGMA table_info('students')");
    if (!studentColumns.any((row) => row['name'] == 'user_id')) {
      await db.execute('ALTER TABLE students ADD COLUMN user_id TEXT NULL');
    }

    await db.execute('''
      CREATE UNIQUE INDEX IF NOT EXISTS idx_students_user_id_unique
      ON students (user_id)
      WHERE user_id IS NOT NULL AND is_deleted = 0
    ''');

    final teacherColumns = await db.rawQuery("PRAGMA table_info('teachers')");
    if (teacherColumns.any((row) => row['name'] == 'user_id')) {
      final teacherDuplicates = await db.rawQuery('''
        SELECT user_id, COUNT(*) AS duplicate_count
        FROM teachers
        WHERE user_id IS NOT NULL AND is_deleted = 0
        GROUP BY user_id
        HAVING COUNT(*) > 1
      ''');
      if (teacherDuplicates.isEmpty) {
        await db.execute('''
          CREATE UNIQUE INDEX IF NOT EXISTS idx_teachers_user_id_unique
          ON teachers (user_id)
          WHERE user_id IS NOT NULL AND is_deleted = 0
        ''');
      } else {
        developer.log(
          'Skipping idx_teachers_user_id_unique: legacy active duplicate user_id values exist.',
          name: 'SchemaMigrationV15',
        );
      }
    } else {
      developer.log(
        'Skipping idx_teachers_user_id_unique: teachers.user_id does not exist.',
        name: 'SchemaMigrationV15',
      );
    }

    await db.execute('''
      CREATE TABLE IF NOT EXISTS parents (
        id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL,
        student_id TEXT NOT NULL,
        relationship TEXT NOT NULL DEFAULT 'Guardian',
        institute_id TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        is_deleted INTEGER NOT NULL DEFAULT 0,
        sync_status TEXT NOT NULL DEFAULT 'PENDING',
        is_synced INTEGER NOT NULL DEFAULT 0,
        UNIQUE (user_id, student_id)
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_parents_user_id
      ON parents (user_id) WHERE is_deleted = 0
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_parents_student_id
      ON parents (student_id) WHERE is_deleted = 0
    ''');
  }
}
