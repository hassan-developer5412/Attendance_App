import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/database/migrations/fresh_database_creator.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v15.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/repositories/parent_link_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';

void main() {
  late Database db;
  late ParentLinkRepository repository;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    await FreshDatabaseCreator.createAndSeed(db);
    await SchemaMigrationV15.execute(db);
    DatabaseHelper.setTestDatabase(db);
    repository = ParentLinkRepository(dbHelper: DatabaseHelper.forTesting(db));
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
  });

  tearDown(() async {
    PermissionService.instance.reset();
    DatabaseHelper.setTestDatabase(null);
    await db.close();
  });

  test('supports multiple children and soft-delete reactivation', () async {
    final firstId = await repository.upsertLink(
      userId: 'parent-1',
      studentId: 'student-1',
      instituteId: 'institute-1',
    );
    await repository.upsertLink(
      userId: 'parent-1',
      studentId: 'student-2',
      relationship: 'Mother',
      instituteId: 'institute-1',
    );
    expect(await repository.studentIdsForParent('parent-1'), [
      'student-1',
      'student-2',
    ]);

    await repository.softDeleteLink(userId: 'parent-1', studentId: 'student-1');
    expect(await repository.studentIdsForParent('parent-1'), ['student-2']);

    final reactivatedId = await repository.upsertLink(
      userId: 'parent-1',
      studentId: 'student-1',
      relationship: 'Father',
      instituteId: 'institute-1',
    );
    expect(reactivatedId, firstId);
    final link = (await db.query(
      'parents',
      where: 'id = ?',
      whereArgs: [firstId],
    )).single;
    expect(link['relationship'], 'Father');
    expect(link['is_deleted'], 0);
    expect(link['sync_status'], 'PENDING');
    expect(link['is_synced'], 0);
  });

  test(
    'replaceLinksForParent diffs rows and leaves unchanged links alone',
    () async {
      final unchangedId = await repository.upsertLink(
        userId: 'parent-2',
        studentId: 'student-a',
        relationship: 'Guardian',
        instituteId: 'institute-1',
      );
      final removedId = await repository.upsertLink(
        userId: 'parent-2',
        studentId: 'student-b',
        instituteId: 'institute-1',
      );
      await db.update(
        'parents',
        {
          'updated_at': '2020-01-01T00:00:00Z',
          'sync_status': 'SYNCED',
          'is_synced': 1,
        },
        where: 'id = ?',
        whereArgs: [unchangedId],
      );

      final mutated = await repository.replaceLinksForParent(
        userId: 'parent-2',
        desired: const [
          (studentId: 'student-a', relationship: 'Guardian'),
          (studentId: 'student-c', relationship: 'Mother'),
        ],
        instituteId: 'institute-1',
      );

      expect(mutated, hasLength(2));
      final unchanged = (await db.query(
        'parents',
        where: 'id = ?',
        whereArgs: [unchangedId],
      )).single;
      expect(unchanged['updated_at'], '2020-01-01T00:00:00Z');
      expect(unchanged['sync_status'], 'SYNCED');
      expect(unchanged['is_synced'], 1);
      final removed = (await db.query(
        'parents',
        where: 'id = ?',
        whereArgs: [removedId],
      )).single;
      expect(removed['is_deleted'], 1);
      expect(await repository.studentIdsForParent('parent-2'), [
        'student-a',
        'student-c',
      ]);
    },
  );
}
