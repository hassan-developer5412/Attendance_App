import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/database/migrations/fresh_database_creator.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v15.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v16.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/repositories/student_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';

void main() {
  late Database db;
  late StudentRepository repository;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    await FreshDatabaseCreator.createAndSeed(db);
    await SchemaMigrationV15.execute(db);
    await SchemaMigrationV16.execute(db);
    DatabaseHelper.setTestDatabase(db);
    repository = StudentRepository(dbHelper: DatabaseHelper.forTesting(db));
    PermissionService.instance
      ..reset()
      ..loadRoles([
        Role(
          id: 'admin-role',
          name: 'Admin',
          code: 'admin',
          isInstituteWide: true,
        ),
      ])
      ..assignRoleToUser('admin-user', 'admin-role')
      ..currentUserId = 'admin-user';
    for (final id in ['student-1', 'student-2']) {
      await db.insert('students', {
        'id': id,
        'name': id,
        'roll_number': id,
        'created_at': '2026-01-01T00:00:00Z',
        'updated_at': '2026-01-01T00:00:00Z',
        'sync_status': 'SYNCED',
      });
    }
  });

  tearDown(() async {
    PermissionService.instance.reset();
    DatabaseHelper.setTestDatabase(null);
    await db.close();
  });

  test(
    'links an unlinked active student and rejects a second active link',
    () async {
      expect(await repository.unlinkedStudents(), hasLength(2));
      await repository.linkToUser(studentId: 'student-1', userId: 'user-1');

      expect((await repository.getByUserId('user-1'))?.id, 'student-1');
      expect(await repository.unlinkedStudents(), hasLength(1));

      await expectLater(
        repository.linkToUser(studentId: 'student-2', userId: 'user-1'),
        throwsA(isA<StateError>()),
      );

      await repository.linkToUser(studentId: 'student-1', userId: null);
      final unlinked = (await db.query(
        'students',
        where: 'id = ?',
        whereArgs: ['student-1'],
      )).single;
      expect(unlinked['user_id'], isNull);
      expect(unlinked['sync_status'], 'PENDING');
      expect(unlinked['is_synced'], 0);
      expect(await repository.unlinkedStudents(), hasLength(2));
    },
  );

  test('persists student photoPath when updating a record', () async {
    final initial = await repository.getById('student-1');
    expect(initial, isNotNull);

    await repository.update(
      initial!.copyWith(photoPath: 'inst/students/student-1.jpg'),
    );

    final updated = await repository.getById('student-1');
    expect(updated?.photoPath, 'inst/students/student-1.jpg');
  });
}
