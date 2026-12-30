import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/database/migrations/fresh_database_creator.dart';
import 'package:attendance_app/core/database/migrations/migration_helpers.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v9.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v13.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/models/scheduled_test.dart';
import 'package:attendance_app/core/models/subject_outline_models.dart';
import 'package:attendance_app/core/repositories/scheduled_test_repository.dart';
import 'package:attendance_app/core/repositories/syllabus_repository.dart';
import 'package:attendance_app/core/repositories/sync_queue_repository.dart';
import 'package:attendance_app/core/services/connectivity_service.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/services/sync_service.dart';

void main() {
  late Database db;
  late DatabaseHelper dbHelper;
  late SyllabusRepository syllabusRepo;
  late ScheduledTestRepository onlineTestRepo;
  late ScheduledTestRepository offlineTestRepo;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    final onlineConnectivity = ConnectivityService.forTesting(
      checkConnectivity: () async => <ConnectivityResult>[
        ConnectivityResult.wifi,
      ],
      onConnectivityChanged: const Stream<List<ConnectivityResult>>.empty(),
      reachabilityProbe: () async => true,
      debounceDuration: Duration.zero,
    );
    await onlineConnectivity.start();
    SyncService.instance.setConnectivityServiceForTesting(
      onlineConnectivity,
      bypassEnabledCheck: true,
    );
    addTearDown(() {
      onlineConnectivity.dispose();
      SyncService.instance.setConnectivityServiceForTesting(
        ConnectivityService.instance,
        bypassEnabledCheck: false,
      );
    });

    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    await db.execute('PRAGMA foreign_keys = ON;');
    await FreshDatabaseCreator.createAndSeed(db);
    await SchemaMigrationV9.execute(db);
    DatabaseHelper.setTestDatabase(db);
    dbHelper = DatabaseHelper.forTesting(db);
    syllabusRepo = SyllabusRepository(dbHelper: dbHelper);
    onlineTestRepo = ScheduledTestRepository(
      dbHelper: dbHelper,
      ensureOnline: () async {},
    );
    offlineTestRepo = ScheduledTestRepository(dbHelper: dbHelper);

    // Seed parent FK rows required by subject_chapters, subject_topics, and scheduled_tests.
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('classes', {
      'id': 'class_1',
      'name': 'CIT',
      'section': 'A',
      'room': '101',
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': AppConstants.defaultInstituteId,
      'is_synced': 1,
    });
    await db.insert('users', {
      'id': 'user_teacher',
      'username': 'ali',
      'password_hash': 'hash',
      'display_name': 'Mr. Ali',
      'email': 'ali@gilt.edu',
      'role': 'teacher',
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': AppConstants.defaultInstituteId,
      'is_synced': 1,
    });
    await db.insert('teachers', {
      'id': 'teacher_1',
      'user_id': 'user_teacher',
      'name': 'Mr. Ali',
      'subject': 'CS',
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': AppConstants.defaultInstituteId,
      'is_synced': 1,
    });
    await db.insert('subjects', {
      'id': 'sub_1',
      'name': 'Data Structures',
      'code': 'CS-201',
      'teacher_name': 'Mr. Ali',
      'class_id': 'class_1',
      'teacher_id': 'teacher_1',
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': AppConstants.defaultInstituteId,
      'is_synced': 1,
    });

    PermissionService.instance.reset();
    final teacherRole = Role(
      id: 'role_teacher',
      name: 'Teacher',
      code: 'teacher',
      isInstituteWide: false,
    );
    PermissionService.instance.loadRoles([teacherRole]);
    PermissionService.instance.loadRolePermissions({
      'role_teacher': [
        PermissionCodes.syllabusView,
        PermissionCodes.syllabusManage,
        PermissionCodes.testView,
        PermissionCodes.testManage,
      ],
    });
    PermissionService.instance.setUserRoles('user_teacher', ['role_teacher']);
    PermissionService.instance.currentUserId = 'user_teacher';
  });

  tearDown(() async {
    PermissionService.instance.reset();
    DatabaseHelper.setTestDatabase(null);
    await db.close();
  });

  group('Schema v13 & RBAC seeding', () {
    test('FreshDatabaseCreator seeds v13 tables and RBAC permissions', () async {
      final tables = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      );
      final tableNames = tables.map((r) => r['name'] as String).toSet();
      expect(tableNames, containsAll([
        'subject_chapters',
        'subject_topics',
        'scheduled_tests',
        'scheduled_test_topics',
      ]));

      // scheduled_tests must NOT have any room or lab column.
      final testCols = await db.rawQuery("PRAGMA table_info('scheduled_tests')");
      final testColNames = testCols.map((r) => r['name'] as String).toSet();
      expect(testColNames.contains('room'), isFalse);
      expect(testColNames.contains('room_name'), isFalse);
      expect(testColNames.contains('lab'), isFalse);
      expect(testColNames.contains('is_lab'), isFalse);

      // Verify RBAC role_permissions seeded in MigrationHelpers.
      final rpRows = await db.rawQuery('''
        SELECT r.code AS role_code, rp.permission_code
        FROM role_permissions rp
        JOIN roles r ON r.id = rp.role_id
        WHERE rp.permission_code IN (
          'syllabus.view', 'syllabus.manage', 'test.view', 'test.manage'
        )
      ''');
      final grants = <String, Set<String>>{};
      for (final row in rpRows) {
        grants
            .putIfAbsent(row['role_code'] as String, () => <String>{})
            .add(row['permission_code'] as String);
      }

      for (final role in ['admin', 'principal', 'vice_principal', 'hod', 'teacher']) {
        expect(grants[role], containsAll([
          'syllabus.view',
          'syllabus.manage',
          'test.view',
          'test.manage',
        ]));
      }
      for (final role in ['student', 'parent']) {
        expect(grants[role], containsAll(['syllabus.view', 'test.view']));
        expect(grants[role], isNot(contains('syllabus.manage')));
        expect(grants[role], isNot(contains('test.manage')));
      }
    });

    test('SchemaMigrationV13 executes idempotently', () async {
      await SchemaMigrationV13.execute(db);
      await MigrationHelpers.seedRolesAndPermissions(db);
      final rows = await db.query('subject_chapters');
      expect(rows, isEmpty);
    });
  });

  group('SyllabusRepository & Coverage', () {
    test('CRUD, coverage flag, and non-cancelled test count', () async {
      final chapter = SubjectChapter(
        id: 'chap_1',
        instituteId: AppConstants.defaultInstituteId,
        subjectId: 'sub_1',
        title: 'Trees & Graphs',
        chapterNumber: 1,
        description: 'Foundations',
      );
      await syllabusRepo.insertChapter(chapter);

      final topic1 = SubjectTopic(
        id: 'topic_1',
        instituteId: AppConstants.defaultInstituteId,
        subjectId: 'sub_1',
        chapterId: 'chap_1',
        title: 'Binary Trees',
        topicOrder: 1,
      );
      final topic2 = SubjectTopic(
        id: 'topic_2',
        instituteId: AppConstants.defaultInstituteId,
        subjectId: 'sub_1',
        chapterId: 'chap_1',
        title: 'BFS & DFS',
        topicOrder: 2,
      );
      await syllabusRepo.insertTopic(topic1);
      await syllabusRepo.insertTopic(topic2);
      await syllabusRepo.setTopicCovered('topic_1', true);

      // Schedule an active test covering topic_1 and a cancelled test covering topic_1 + topic_2.
      final activeTest = ScheduledTest(
        id: 'test_active',
        instituteId: AppConstants.defaultInstituteId,
        classId: 'class_1',
        subjectId: 'sub_1',
        teacherId: 'teacher_1',
        testType: TestType.classTest,
        title: 'Quiz 1',
        testDate: '2026-12-15',
      );
      final cancelledTest = ScheduledTest(
        id: 'test_cancelled',
        instituteId: AppConstants.defaultInstituteId,
        classId: 'class_1',
        subjectId: 'sub_1',
        teacherId: 'teacher_1',
        testType: TestType.exam,
        title: 'Midterm',
        testDate: '2026-12-20',
        status: TestStatus.cancelled,
      );
      await onlineTestRepo.insert(activeTest, ['topic_1']);
      await onlineTestRepo.insert(cancelledTest, ['topic_1', 'topic_2']);

      final coverage = await syllabusRepo.getTopicCoverageForSubject('sub_1');
      expect(coverage.length, 2);
      expect(coverage[0].topic.id, 'topic_1');
      expect(coverage[0].topic.isCovered, isTrue);
      expect(coverage[0].testCount, 1); // cancelled test excluded
      expect(coverage[1].topic.id, 'topic_2');
      expect(coverage[1].topic.isCovered, isFalse);
      expect(coverage[1].testCount, 0);

      // Soft-deleting chapter cascades soft-delete to its topics.
      await syllabusRepo.softDeleteChapter('chap_1');
      expect(await syllabusRepo.getChaptersBySubject('sub_1'), isEmpty);
      expect(await syllabusRepo.getTopicsBySubject('sub_1'), isEmpty);
    });
  });

  group('ScheduledTestRepository offline guard & CRUD', () {
    test('throws TestOfflineException on write when offline while reads work offline', () async {
      final test = ScheduledTest(
        id: 'test_1',
        instituteId: AppConstants.defaultInstituteId,
        classId: 'class_1',
        subjectId: 'sub_1',
        teacherId: 'teacher_1',
        testType: TestType.classTest,
        title: 'Offline Blocked Test',
        testDate: '2026-12-18',
      );

      await expectLater(
        () => offlineTestRepo.insert(test, const []),
        throwsA(isA<TestOfflineException>()),
      );
      await expectLater(
        () => offlineTestRepo.reschedule('test_1', '2026-12-19', '10:00'),
        throwsA(isA<TestOfflineException>()),
      );
      await expectLater(
        () => offlineTestRepo.cancel('test_1'),
        throwsA(isA<TestOfflineException>()),
      );

      // Cached reads work offline without throwing.
      expect(await offlineTestRepo.getAll(), isEmpty);
      expect(await offlineTestRepo.getAllWithTopics(), isEmpty);
    });

    test('online insert, update, reschedule, cancel, and getAllWithTopics', () async {
      await syllabusRepo.insertChapter(SubjectChapter(
        id: 'chap_1',
        instituteId: AppConstants.defaultInstituteId,
        subjectId: 'sub_1',
        title: 'Unit 1',
        chapterNumber: 1,
      ));
      await syllabusRepo.insertTopic(SubjectTopic(
        id: 't1',
        instituteId: AppConstants.defaultInstituteId,
        subjectId: 'sub_1',
        chapterId: 'chap_1',
        title: 'Arrays',
        topicOrder: 1,
      ));
      await syllabusRepo.insertTopic(SubjectTopic(
        id: 't2',
        instituteId: AppConstants.defaultInstituteId,
        subjectId: 'sub_1',
        chapterId: 'chap_1',
        title: 'Linked Lists',
        topicOrder: 2,
      ));

      final test = ScheduledTest(
        id: 'test_1',
        instituteId: AppConstants.defaultInstituteId,
        classId: 'class_1',
        subjectId: 'sub_1',
        teacherId: 'teacher_1',
        testType: TestType.classTest,
        title: 'Test 1',
        testDate: '2026-12-15',
        startTime: '09:30',
        totalMarks: 25,
        passingMarks: 10,
      );
      await onlineTestRepo.insert(test, ['t1']);

      var allWithTopics = await offlineTestRepo.getAllWithTopics();
      expect(allWithTopics.length, 1);
      expect(allWithTopics.first.topicIds, ['t1']);
      expect(allWithTopics.first.topicTitles, ['Arrays']);

      await onlineTestRepo.update(
        test.copyWith(title: 'Test 1 Revised'),
        ['t1', 't2'],
      );
      final fetched = await offlineTestRepo.getWithTopics('test_1');
      expect(fetched!.test.title, 'Test 1 Revised');
      expect(fetched.topicIds, ['t1', 't2']);

      await onlineTestRepo.reschedule('test_1', '2026-12-22', '11:00');
      var stored = await offlineTestRepo.getById('test_1');
      expect(stored!.testDate, '2026-12-22');
      expect(stored.startTime, '11:00');
      expect(stored.status, TestStatus.postponed);

      await onlineTestRepo.cancel('test_1');
      stored = await offlineTestRepo.getById('test_1');
      expect(stored!.status, TestStatus.cancelled);
    });
  });

  group('SyncService integration for v13 tables', () {
    test('enqueueUnsyncedRows handles v13 tables including scheduled_test_topics', () async {
      await syllabusRepo.insertChapter(SubjectChapter(
        id: 'chap_sync',
        instituteId: AppConstants.defaultInstituteId,
        subjectId: 'sub_1',
        title: 'Sync Chapter',
        chapterNumber: 1,
      ));
      await syllabusRepo.insertTopic(SubjectTopic(
        id: 'topic_sync',
        instituteId: AppConstants.defaultInstituteId,
        subjectId: 'sub_1',
        chapterId: 'chap_sync',
        title: 'Sync Topic',
        topicOrder: 1,
      ));
      await onlineTestRepo.insert(
        ScheduledTest(
          id: 'test_sync',
          instituteId: AppConstants.defaultInstituteId,
          classId: 'class_1',
          subjectId: 'sub_1',
          teacherId: 'teacher_1',
          testType: TestType.exam,
          title: 'Final Exam',
          testDate: '2026-12-30',
        ),
        ['topic_sync'],
      );

      await SyncService.instance.enqueueUnsyncedRows();
      final pending = await SyncQueueRepository(dbHelper: dbHelper).getPendingItems();
      final entities = pending.map((i) => '${i.entityType}:${i.entityId}').toSet();

      expect(entities, contains('subject_chapters:chap_sync'));
      expect(entities, contains('subject_topics:topic_sync'));
      expect(entities, contains('scheduled_tests:test_sync'));
    });

    test('normalizeRemoteRowForSqlite coerces subject_topics.is_covered bool', () async {
      final normalized = await SyncService.instance.normalizeRemoteRowForSqlite(
        db,
        'subject_topics',
        {
          'id': 'topic_remote',
          'institute_id': AppConstants.defaultInstituteId,
          'subject_id': 'sub_1',
          'chapter_id': 'chap_1',
          'title': 'Remote Topic',
          'topic_order': 1,
          'is_covered': true,
          'is_deleted': false,
        },
      );

      expect(normalized!['is_covered'], 1);
      expect(normalized['is_deleted'], 0);
      expect(normalized['sync_status'], 'SYNCED');
      expect(normalized['is_synced'], 1);
    });
  });
}
