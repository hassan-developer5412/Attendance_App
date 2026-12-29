import 'package:sqflite/sqflite.dart';

/// v17 — per-table server-driven sync cursors scoped by institute.
///
/// Replaces the global device-clock `last_synced_at` SharedPreferences
/// watermark so failed tables, device clock skew, and >1,000-row tables
/// never silently skip remote updates.
class SchemaMigrationV17 {
  SchemaMigrationV17._();

  static Future<void> execute(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_cursors (
        institute_id TEXT NOT NULL,
        table_name TEXT NOT NULL,
        last_server_updated_at TEXT,
        last_id TEXT,
        PRIMARY KEY (institute_id, table_name)
      )
    ''');
  }
}
