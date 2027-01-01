import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/services/sync_service.dart';

void main() {
  late Database db;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    DatabaseHelper.setTestDatabase(db);

    await db.execute('''
      CREATE TABLE permissions (
        id TEXT PRIMARY KEY,
        code TEXT NOT NULL UNIQUE,
        name TEXT NOT NULL,
        is_deleted INTEGER NOT NULL DEFAULT 0,
        sync_status TEXT NOT NULL DEFAULT 'SYNCED',
        is_synced INTEGER NOT NULL DEFAULT 1,
        institute_id TEXT NOT NULL DEFAULT 'default_institute',
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE role_permissions (
        role_id TEXT NOT NULL,
        permission_code TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        institute_id TEXT NOT NULL DEFAULT 'default_institute',
        sync_status TEXT NOT NULL DEFAULT 'PENDING',
        is_synced INTEGER NOT NULL DEFAULT 0,
        is_deleted INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (role_id, permission_code)
      )
    ''');

    await db.execute('''
      CREATE TABLE user_roles (
        id TEXT,
        user_id TEXT NOT NULL,
        role_id TEXT NOT NULL,
        institute_id TEXT NOT NULL DEFAULT 'default_institute',
        assigned_at TEXT,
        assigned_by TEXT,
        updated_at TEXT,
        sync_status TEXT NOT NULL DEFAULT 'PENDING',
        is_deleted INTEGER NOT NULL DEFAULT 0,
        is_synced INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (user_id, role_id)
      )
    ''');

    await db.execute('''
      CREATE TABLE user_departments (
        id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL,
        department_id TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT,
        institute_id TEXT NOT NULL DEFAULT 'default_institute',
        sync_status TEXT NOT NULL DEFAULT 'PENDING',
        is_deleted INTEGER NOT NULL DEFAULT 0,
        is_synced INTEGER NOT NULL DEFAULT 0,
        UNIQUE(user_id, department_id)
      )
    ''');

    await db.execute('''
      CREATE TABLE user_permission_overrides (
        user_id TEXT NOT NULL,
        permission_code TEXT NOT NULL,
        effect TEXT NOT NULL CHECK (effect IN ('grant', 'revoke')),
        institute_id TEXT NOT NULL DEFAULT 'default_institute',
        updated_by TEXT,
        updated_at TEXT NOT NULL,
        sync_status TEXT NOT NULL DEFAULT 'PENDING',
        is_deleted INTEGER NOT NULL DEFAULT 0,
        is_synced INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (user_id, permission_code)
      )
    ''');
  });

  tearDown(() async {
    DatabaseHelper.setTestDatabase(null);
    await db.close();
  });

  test(
    'reconcileRejectedRow reconciles user_roles using (user_id, role_id)',
    () async {
      await db.insert('user_roles', {
        'id': 'local-ur-1',
        'user_id': 'u-1',
        'role_id': 'r-teacher',
        'institute_id': 'default_institute',
        'assigned_at': '2026-01-01T00:00:00Z',
        'updated_at': '2026-01-01T00:00:00Z',
        'sync_status': 'PENDING',
        'is_deleted': 1,
        'is_synced': 0,
      });

      Map<String, Object?>? queriedKeys;
      var pullCompletedCalls = 0;
      Set<String>? receivedTables;
      SyncService.instance.onPullCompleted = (changedTables) async {
        pullCompletedCalls++;
        receivedTables = changedTables;
      };
      addTearDown(() => SyncService.instance.onPullCompleted = null);

      await SyncService.instance.reconcileRejectedRow(
        'user_roles',
        const {'user_id': 'u-1', 'role_id': 'r-teacher', 'is_deleted': true},
        dbExecutor: db,
        remoteFetcher: (table, matchKeys) async {
          expect(table, 'user_roles');
          queriedKeys = matchKeys;
          return {
            'user_id': 'u-1',
            'role_id': 'r-teacher',
            'institute_id': 'default_institute',
            'is_deleted': false,
            'updated_at': '2026-02-01T00:00:00Z',
          };
        },
      );

      expect(queriedKeys, {'user_id': 'u-1', 'role_id': 'r-teacher'});
      expect(pullCompletedCalls, 1);
      expect(receivedTables, {'user_roles'});

      final rows = await db.query(
        'user_roles',
        where: 'user_id = ? AND role_id = ?',
        whereArgs: ['u-1', 'r-teacher'],
      );
      expect(rows, hasLength(1));
      expect(rows.single['id'], 'local-ur-1');
      expect(rows.single['is_deleted'], 0);
      expect(rows.single['sync_status'], 'SYNCED');
      expect(rows.single['is_synced'], 1);
      expect(rows.single['updated_at'], '2026-02-01T00:00:00Z');
    },
  );

  test('reconcileRejectedRow reconciles user_departments using (user_id, department_id)', () async {
    await db.insert('user_departments', {
      'id': 'local-ud-1',
      'user_id': 'u-1',
      'department_id': 'd-cs',
      'created_at': '2026-01-01T00:00:00Z',
      'updated_at': '2026-01-01T00:00:00Z',
      'institute_id': 'default_institute',
      'sync_status': 'PENDING',
      'is_deleted': 1,
      'is_synced': 0,
    });

    Map<String, Object?>? queriedKeys;

    await SyncService.instance.reconcileRejectedRow(
      'user_departments',
      const {'user_id': 'u-1', 'department_id': 'd-cs', 'is_deleted': true},
      dbExecutor: db,
      remoteFetcher: (table, matchKeys) async {
        expect(table, 'user_departments');
        queriedKeys = matchKeys;
        return {
          'user_id': 'u-1',
          'department_id': 'd-cs',
          'institute_id': 'default_institute',
          'is_deleted': false,
          'updated_at': '2026-02-02T00:00:00Z',
        };
      },
    );

    expect(queriedKeys, {'user_id': 'u-1', 'department_id': 'd-cs'});

    final rows = await db.query(
      'user_departments',
      where: 'user_id = ? AND department_id = ?',
      whereArgs: ['u-1', 'd-cs'],
    );
    expect(rows, hasLength(1));
    expect(rows.single['id'], 'local-ud-1');
    expect(rows.single['is_deleted'], 0);
    expect(rows.single['sync_status'], 'SYNCED');
    expect(rows.single['is_synced'], 1);
    expect(rows.single['updated_at'], '2026-02-02T00:00:00Z');
  });

  test('reconcileRejectedRow reconciles role_permissions using (role_id, permission_id)', () async {
    await db.insert('permissions', {
      'id': 'perm-uuid-1',
      'code': 'attendance.mark',
      'name': 'Mark Attendance',
      'is_deleted': 0,
      'sync_status': 'SYNCED',
      'is_synced': 1,
      'institute_id': 'default_institute',
      'updated_at': '2026-01-01T00:00:00Z',
    });
    await db.insert('role_permissions', {
      'role_id': 'r-teacher',
      'permission_code': 'attendance.mark',
      'created_at': '2026-01-01T00:00:00Z',
      'updated_at': '2026-01-01T00:00:00Z',
      'institute_id': 'default_institute',
      'sync_status': 'PENDING',
      'is_synced': 0,
      'is_deleted': 1,
    });

    Map<String, Object?>? queriedKeys;

    await SyncService.instance.reconcileRejectedRow(
      'role_permissions',
      const {
        'role_id': 'r-teacher',
        'permission_id': 'perm-uuid-1',
        'is_deleted': true,
      },
      dbExecutor: db,
      remoteFetcher: (table, matchKeys) async {
        expect(table, 'role_permissions');
        queriedKeys = matchKeys;
        return {
          'role_id': 'r-teacher',
          'permission_id': 'perm-uuid-1',
          'institute_id': 'default_institute',
          'is_deleted': false,
          'created_at': '2026-01-01T00:00:00Z',
          'updated_at': '2026-02-03T00:00:00Z',
        };
      },
    );

    expect(queriedKeys, {
      'role_id': 'r-teacher',
      'permission_id': 'perm-uuid-1',
    });

    final rows = await db.query(
      'role_permissions',
      where: 'role_id = ? AND permission_code = ?',
      whereArgs: ['r-teacher', 'attendance.mark'],
    );
    expect(rows, hasLength(1));
    expect(rows.single['is_deleted'], 0);
    expect(rows.single['sync_status'], 'SYNCED');
    expect(rows.single['is_synced'], 1);
    expect(rows.single['updated_at'], '2026-02-03T00:00:00Z');
  });

  test(
    'reconcileRejectedRow reconciles overrides using composite key',
    () async {
      await db.insert('user_permission_overrides', {
        'user_id': 'u-1',
        'permission_code': 'fee.manage',
        'effect': 'revoke',
        'institute_id': 'default_institute',
        'updated_at': '2026-01-01T00:00:00Z',
        'sync_status': 'PENDING',
        'is_deleted': 1,
        'is_synced': 0,
      });

      Map<String, Object?>? queriedKeys;
      await SyncService.instance.reconcileRejectedRow(
        'user_permission_overrides',
        const {
          'user_id': 'u-1',
          'permission_code': 'fee.manage',
          'is_deleted': true,
        },
        dbExecutor: db,
        remoteFetcher: (table, matchKeys) async {
          expect(table, 'user_permission_overrides');
          queriedKeys = matchKeys;
          return {
            'user_id': 'u-1',
            'permission_code': 'fee.manage',
            'effect': 'grant',
            'institute_id': 'default_institute',
            'is_deleted': false,
            'updated_at': '2026-02-04T00:00:00Z',
          };
        },
      );

      expect(queriedKeys, {'user_id': 'u-1', 'permission_code': 'fee.manage'});
      final rows = await db.query(
        'user_permission_overrides',
        where: 'user_id = ? AND permission_code = ?',
        whereArgs: ['u-1', 'fee.manage'],
      );
      expect(rows, hasLength(1));
      expect(rows.single['effect'], 'grant');
      expect(rows.single['is_deleted'], 0);
      expect(rows.single['sync_status'], 'SYNCED');
      expect(rows.single['is_synced'], 1);
    },
  );
}
