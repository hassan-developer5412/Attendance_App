import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:attendance_app/core/database/migrations/fresh_database_creator.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v18.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v19.dart';

void main() {
  late Database db;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    await FreshDatabaseCreator.createAndSeed(db);
    await SchemaMigrationV18.execute(db);
  });

  tearDown(() async {
    await db.close();
  });

  test('adds nullable user and teacher contacts idempotently', () async {
    await SchemaMigrationV19.execute(db);
    await SchemaMigrationV19.execute(db);

    final users = (await db.rawQuery("PRAGMA table_info('users')"))
        .map((row) => row['name'])
        .toSet();
    final teachers = (await db.rawQuery("PRAGMA table_info('teachers')"))
        .map((row) => row['name'])
        .toSet();
    final students = (await db.rawQuery("PRAGMA table_info('students')"))
        .map((row) => row['name'])
        .toSet();

    expect(users, containsAll(['phone', 'whatsapp']));
    expect(teachers, containsAll(['phone', 'whatsapp']));
    expect(
      students,
      containsAll([
        'student_phone',
        'student_whatsapp',
        'parent_phone',
        'parent_whatsapp',
      ]),
    );
  });
}
