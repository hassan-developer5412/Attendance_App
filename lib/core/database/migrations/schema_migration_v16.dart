import 'package:sqflite/sqflite.dart';

import 'package:attendance_app/core/database/migrations/migration_helpers.dart';

/// v16 — nullable `photo_path` column on `users` and `students` for
/// admin-only profile & student photos backed by Supabase Storage.
class SchemaMigrationV16 {
  SchemaMigrationV16._();

  static Future<void> execute(DatabaseExecutor db) async {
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
  }
}
