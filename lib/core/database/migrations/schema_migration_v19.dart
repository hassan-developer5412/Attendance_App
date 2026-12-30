import 'package:sqflite/sqflite.dart';

import 'package:attendance_app/core/database/migrations/migration_helpers.dart';

/// v19 — optional user and teacher contact numbers.
class SchemaMigrationV19 {
  SchemaMigrationV19._();

  static Future<void> execute(DatabaseExecutor db) async {
    await MigrationHelpers.addColumnIfNotExists(db, 'users', 'phone', 'TEXT');
    await MigrationHelpers.addColumnIfNotExists(
      db,
      'users',
      'whatsapp',
      'TEXT',
    );
    await MigrationHelpers.addColumnIfNotExists(
      db,
      'teachers',
      'phone',
      'TEXT',
    );
    await MigrationHelpers.addColumnIfNotExists(
      db,
      'teachers',
      'whatsapp',
      'TEXT',
    );
  }
}
