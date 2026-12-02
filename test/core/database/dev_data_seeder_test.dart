import 'package:flutter_test/flutter_test.dart';
import 'package:bcrypt/bcrypt.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:attendance_app/core/database/dev_data_seeder.dart';
import 'package:attendance_app/core/database/migrations/fresh_database_creator.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v9.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('DevDataSeeder', () {
    late Database db;

    setUp(() async {
      db = await databaseFactory.openDatabase(inMemoryDatabasePath);
      await db.execute('PRAGMA foreign_keys = ON;');
      await FreshDatabaseCreator.createAndSeed(db);
      await SchemaMigrationV9.execute(db);
    });

    tearDown(() async {
      await db.close();
    });

    Future<int> count(String table) async {
      final result = await db.rawQuery('SELECT COUNT(*) AS c FROM $table');
      return (result.first['c'] as int);
    }

    test('seeds the complete demo data set with correct counts', () async {
      await DevDataSeeder.seedDemoData(db);

      // Users: 1 admin + 2 HODs + 4 teachers + 15 students + 2 parents = 24
      expect(await count('users'), 24);
      expect(
        (await db.query('users', where: "role = 'admin'")).length,
        1,
      );
      expect(
        (await db.query('users', where: "role = 'hod'")).length,
        2,
      );
      expect(
        (await db.query('users', where: "role = 'teacher'")).length,
        4,
      );
      expect(
        (await db.query('users', where: "role = 'student'")).length,
        15,
      );
      expect(
        (await db.query('users', where: "role = 'parent'")).length,
        2,
      );

      // The admin username is admin_demo.
      final admin = await db.query(
        'users',
        where: 'username = ?',
        whereArgs: ['admin_demo'],
        limit: 1,
      );
      expect(admin, hasLength(1));

      // Academic data.
      expect(await count('classes'), 3); // CIT 1st / 2nd / 3rd Year
      expect(await count('teachers'), 4);
      expect(await count('students'), 15);
      expect(await count('subjects'), 9); // 3 per year
      expect(await count('timetable_slots'), 45); // 3 classes × 5 days × 3 periods

      // Attendance: 10 weekdays × 3 classes × 3 periods = 90 sessions.
      expect(await count('attendance_sessions'), 90);
      // 90 sessions × 5 students per class = 450 records.
      expect(await count('attendance_records'), 450);

      // Notices.
      expect(await count('notices'), 3);

      // RBAC links.
      expect(await count('user_roles'), 24);
      expect(await count('user_departments'), 24);
    });
    test('passwords are bcrypt-hashed and verify correctly', () async {
      await DevDataSeeder.seedDemoData(db);

      final rows = await db.query(
        'users',
        where: 'username = ?',
        whereArgs: ['admin_demo'],
        limit: 1,
      );
      expect(rows, hasLength(1));
      final hash = rows.first['password_hash'] as String;
      expect(hash.startsWith('\$2'), isTrue);
      expect(
        BCrypt.checkpw('Demo@1234', hash),
        isTrue,
        reason: 'Demo password should verify against stored hash',
      );
      expect(
        BCrypt.checkpw('WrongPassword', hash),
        isFalse,
      );
    });

    test('all IDs are v4 UUIDs', () async {
      await DevDataSeeder.seedDemoData(db);

      final uuidRegex = RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      );

      final tables = [
        'users',
        'classes',
        'teachers',
        'students',
        'subjects',
        'timetable_slots',
        'attendance_sessions',
        'attendance_records',
        'notices',
        'user_roles',
        'user_departments',
      ];
      for (final table in tables) {
        final rows = await db.query(table);
        for (final row in rows) {
          final id = row['id'] as String?;
          expect(id, isNotNull, reason: '$table row missing id');
          expect(
            uuidRegex.hasMatch(id ?? ''),
            isTrue,
            reason: '$table id $id is not a v4 UUID',
          );
        }
      }
    });

    test('seedDemoData is idempotent when run twice', () async {
      await DevDataSeeder.seedDemoData(db);
      final firstCounts = <String, int>{
        'users': await count('users'),
        'classes': await count('classes'),
        'teachers': await count('teachers'),
        'students': await count('students'),
        'subjects': await count('subjects'),
        'timetable_slots': await count('timetable_slots'),
        'attendance_sessions': await count('attendance_sessions'),
        'attendance_records': await count('attendance_records'),
        'notices': await count('notices'),
        'user_roles': await count('user_roles'),
        'user_departments': await count('user_departments'),
      };

      await DevDataSeeder.seedDemoData(db);

      for (final entry in firstCounts.entries) {
        expect(
          await count(entry.key),
          entry.value,
          reason: 'row count changed for ${entry.key} after re-seed',
        );
      }
    });

    test('clearDemoData wipes operational tables but preserves canonical data', () async {
      await DevDataSeeder.seedDemoData(db);

      final deptCountBefore = await count('departments');
      final sessionCountBefore = await count('academic_sessions');
      final roleCountBefore = await count('roles');
      final permCountBefore = await count('permissions');

      await DevDataSeeder.clearDemoData(db);

      // Operational tables wiped.
      expect(await count('users'), 0);
      expect(await count('classes'), 0);
      expect(await count('teachers'), 0);
      expect(await count('students'), 0);
      expect(await count('subjects'), 0);
      expect(await count('timetable_slots'), 0);
      expect(await count('attendance_sessions'), 0);
      expect(await count('attendance_records'), 0);
      expect(await count('notices'), 0);
      expect(await count('user_roles'), 0);
      expect(await count('user_departments'), 0);

      // Canonical data preserved.
      expect(await count('departments'), deptCountBefore);
      expect(await count('academic_sessions'), sessionCountBefore);
      expect(await count('roles'), roleCountBefore);
      expect(await count('permissions'), permCountBefore);

      // Demo users specifically removed.
      final demoAdmin = await db.query(
        'users',
        where: 'username = ?',
        whereArgs: ['admin_demo'],
      );
      expect(demoAdmin, isEmpty);
    });

    test('clearDemoData then seedDemoData restores full data set', () async {
      await DevDataSeeder.seedDemoData(db);
      await DevDataSeeder.clearDemoData(db);
      await DevDataSeeder.seedDemoData(db);

      expect(await count('users'), 24);
      expect(await count('students'), 15);
      expect(await count('attendance_records'), 450);

      final admin = await db.query(
        'users',
        where: 'username = ?',
        whereArgs: ['admin_demo'],
        limit: 1,
      );
      expect(admin, hasLength(1));
    });
  });
}