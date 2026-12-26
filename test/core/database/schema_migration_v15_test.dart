import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:attendance_app/core/database/migrations/fresh_database_creator.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v15.dart';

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

  test('fresh schema adds student user_id and the parents table', () async {
    await SchemaMigrationV15.execute(db);
    await SchemaMigrationV15.execute(db);

    final studentColumns = await db.rawQuery("PRAGMA table_info('students')");
    expect(studentColumns.any((row) => row['name'] == 'user_id'), isTrue);
    expect(
      (await db.rawQuery("PRAGMA table_info('parents')"))
          .map((row) => row['name']),
      containsAll([
        'id',
        'user_id',
        'student_id',
        'relationship',
        'institute_id',
        'created_at',
        'updated_at',
        'is_deleted',
        'sync_status',
        'is_synced',
      ]),
    );
  });

  test('upgrade keeps existing student rows and adds new schema', () async {
    await db.insert('students', {
      'id': 'student-existing',
      'name': 'Existing Student',
      'roll_number': 'R-1',
      'created_at': '2026-01-01T00:00:00Z',
      'updated_at': '2026-01-01T00:00:00Z',
      'sync_status': 'SYNCED',
    });

    await SchemaMigrationV15.execute(db);

    final student = (await db.query(
      'students',
      where: 'id = ?',
      whereArgs: ['student-existing'],
    )).single;
    expect(student['name'], 'Existing Student');
    expect(student['user_id'], isNull);
    expect(await db.rawQuery("PRAGMA table_info('parents')"), isNotEmpty);
  });

  test('student user link is unique only for active non-null links', () async {
    await SchemaMigrationV15.execute(db);
    Future<void> insertStudent(String id, String? userId) async {
      await db.insert('students', {
        'id': id,
        'name': id,
        'roll_number': id,
        'user_id': userId,
        'created_at': '2026-01-01T00:00:00Z',
        'updated_at': '2026-01-01T00:00:00Z',
        'sync_status': 'SYNCED',
      });
    }

    await insertStudent('null-1', null);
    await insertStudent('null-2', null);
    await insertStudent('linked-1', 'user-1');
    await expectLater(
      insertStudent('linked-2', 'user-1'),
      throwsA(isA<DatabaseException>()),
    );

    await db.update(
      'students',
      {'is_deleted': 1},
      where: 'id = ?',
      whereArgs: ['linked-1'],
    );
    await insertStudent('linked-2', 'user-1');
    expect(await db.query('students'), hasLength(4));
  });

  test('legacy teacher user duplicates do not prevent the migration', () async {
    for (final id in ['teacher-1', 'teacher-2']) {
      await db.insert('teachers', {
        'id': id,
        'name': id,
        'subject': 'General',
        'user_id': 'same-user',
        'created_at': '2026-01-01T00:00:00Z',
        'updated_at': '2026-01-01T00:00:00Z',
        'sync_status': 'SYNCED',
      });
    }

    await SchemaMigrationV15.execute(db);

    final indexes = await db.rawQuery("PRAGMA index_list('teachers')");
    expect(
      indexes.any((index) => index['name'] == 'idx_teachers_user_id_unique'),
      isFalse,
    );
    expect(await db.query('teachers'), hasLength(2));
  });
}
