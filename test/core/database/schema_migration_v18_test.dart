import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:attendance_app/core/database/migrations/fresh_database_creator.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v18.dart';

void main() {
  late Database db;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    await FreshDatabaseCreator.createAndSeed(db);
  });

  tearDown(() async {
    await db.close();
  });

  test(
    'adds nullable contact columns idempotently and keeps student rows',
    () async {
      await db.insert('students', {
        'id': 'student-1',
        'name': 'Ali Khan',
        'roll_number': 'R-1',
        'created_at': '2026-01-01T00:00:00Z',
        'updated_at': '2026-01-01T00:00:00Z',
        'sync_status': 'SYNCED',
      });

      await SchemaMigrationV18.execute(db);
      await SchemaMigrationV18.execute(db);

      final columns = (await db.rawQuery("PRAGMA table_info('students')"))
          .map((row) => row['name'])
          .toSet();
      expect(
        columns,
        containsAll([
          'student_phone',
          'student_whatsapp',
          'parent_phone',
          'parent_whatsapp',
        ]),
      );
      final student = (await db.query('students')).single;
      expect(student['name'], 'Ali Khan');
      expect(student['student_phone'], isNull);
      expect(student['student_whatsapp'], isNull);
      expect(student['parent_phone'], isNull);
      expect(student['parent_whatsapp'], isNull);
    },
  );
}
