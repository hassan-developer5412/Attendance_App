import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/database/migrations/fresh_database_creator.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v15.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v16.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v18.dart';
import 'package:attendance_app/core/models/permission.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/repositories/student_repository.dart';
import 'package:attendance_app/core/services/connectivity_service.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/services/sync_service.dart';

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
    await SchemaMigrationV18.execute(db);
    DatabaseHelper.setTestDatabase(db);
    SyncService.instance.setConnectivityServiceForTesting(
      ConnectivityService.forTesting(initialOnline: true),
    );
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
      ..grantPermissionToRole('admin-role', PermissionCodes.studentCreate)
      ..grantPermissionToRole('admin-role', PermissionCodes.studentEdit)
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
    SyncService.instance.resetStatusForTesting();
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

  test('persists optional contact numbers on insert and update', () async {
    final inserted = await repository.insert(
      name: 'Student Three',
      rollNumber: 'R-3',
      classId: 'class-1',
      studentPhone: '0300-1234567',
      studentWhatsapp: '0300-1234567',
      parentPhone: '+92 301 1234567',
    );

    expect(inserted.studentPhone, '0300-1234567');
    expect(inserted.studentWhatsapp, '0300-1234567');
    expect(inserted.parentPhone, '+92 301 1234567');

    await repository.update(
      inserted.copyWith(parentWhatsapp: '0092 301 1234567'),
    );
    final persisted = await repository.getById(inserted.id);
    expect(persisted?.studentPhone, '0300-1234567');
    expect(persisted?.studentWhatsapp, '0300-1234567');
    expect(persisted?.parentPhone, '+92 301 1234567');
    expect(persisted?.parentWhatsapp, '0092 301 1234567');
  });
}
