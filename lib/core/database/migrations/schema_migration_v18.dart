import 'package:sqflite/sqflite.dart';

import 'package:attendance_app/core/database/migrations/migration_helpers.dart';

/// v18 — optional student and parent contact numbers.
class SchemaMigrationV18 {
  SchemaMigrationV18._();

  static Future<void> execute(DatabaseExecutor db) async {
    await MigrationHelpers.addColumnIfNotExists(
      db,
      'students',
      'student_phone',
      'TEXT',
    );
    await MigrationHelpers.addColumnIfNotExists(
      db,
      'students',
      'student_whatsapp',
      'TEXT',
    );
    await MigrationHelpers.addColumnIfNotExists(
      db,
      'students',
      'parent_phone',
      'TEXT',
    );
    await MigrationHelpers.addColumnIfNotExists(
      db,
      'students',
      'parent_whatsapp',
      'TEXT',
    );
  }
}
