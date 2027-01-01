import 'package:sqflite/sqflite.dart';

import 'package:attendance_app/core/constants/app_constants.dart';

/// v20 — Per-user permission overrides (`user_permission_overrides`).
///
/// Layered on top of the 4 core roles (`admin`, `hod`, `teacher`, `student`,
/// plus hidden `super_admin` / Owner). Each row is a `(user_id, permission_code)`
/// composite key with an `effect` of `grant` or `revoke`. Rows are soft-deleted
/// (`is_deleted`) and queued for sync (`sync_status`, `is_synced`).
class SchemaMigrationV20 {
  SchemaMigrationV20._();

  static Future<void> execute(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS user_permission_overrides (
        user_id TEXT NOT NULL,
        permission_code TEXT NOT NULL,
        effect TEXT NOT NULL CHECK (effect IN ('grant', 'revoke')),
        institute_id TEXT NOT NULL DEFAULT '${AppConstants.defaultInstituteId}',
        updated_by TEXT NULL,
        updated_at TEXT NOT NULL,
        sync_status TEXT NOT NULL DEFAULT 'PENDING',
        is_deleted INTEGER NOT NULL DEFAULT 0,
        is_synced INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (user_id, permission_code)
      )
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_user_permission_overrides_user_id
      ON user_permission_overrides(user_id) WHERE is_deleted = 0
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_user_permission_overrides_effect
      ON user_permission_overrides(effect)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_user_permission_overrides_is_deleted
      ON user_permission_overrides(is_deleted)
    ''');
  }
}
