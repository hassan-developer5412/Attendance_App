import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/database/migrations/fresh_database_creator.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/models/scheduled_test.dart';
import 'package:attendance_app/core/repositories/scheduled_test_repository.dart';
import 'package:attendance_app/core/repositories/syllabus_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/state/scheduled_test_store.dart';
import 'package:attendance_app/core/state/syllabus_store.dart';

void main() {
  late Database db;
  late DatabaseHelper dbHelper;
  late SyllabusStore syllabusStore;
  late ScheduledTestStore onlineTestStore;
  late ScheduledTestStore offlineTestStore;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    await db.execute('PRAGMA foreign_keys = ON;');
    await FreshDatabaseCreator.createAndSeed(db);
    dbHelper = DatabaseHelper.forTesting(db);

    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('classes', {
      'id': 'c1',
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
    await db.insert('teachers', {
      'id': 't1',
      'name': 'Teacher',
      'subject': 'Math',
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': AppConstants.defaultInstituteId,
      'is_synced': 1,
    });
    await db.insert('subjects', {
      'id': 's1',
      'name': 'Calculus',
      'code': 'MTH-101',
      'teacher_name': 'Teacher',
      'class_id': 'c1',
      'teacher_id': 't1',
      'created_at': now,
      'updated_at': now,
      'sync_status': 'SYNCED',
      'is_deleted': 0,
      'institute_id': AppConstants.defaultInstituteId,
      'is_synced': 1,
    });

    PermissionService.instance.reset();
    final adminRole = Role(
      id: 'role_admin',
      name: 'Admin',
      code: 'admin',
      isInstituteWide: true,
    );
    PermissionService.instance.loadRoles([adminRole]);
    PermissionService.instance.assignRoleToUser('u_admin', 'role_admin');
    PermissionService.instance.currentUserId = 'u_admin';

    syllabusStore = SyllabusStore(
      repository: SyllabusRepository(dbHelper: dbHelper),
    );
    onlineTestStore = ScheduledTestStore(
      repository: ScheduledTestRepository(
        dbHelper: dbHelper,
        ensureOnline: () async {},
      ),
    );
    offlineTestStore = ScheduledTestStore(
      repository: ScheduledTestRepository(dbHelper: dbHelper),
    );

    await syllabusStore.init();
    await onlineTestStore.init();
    await offlineTestStore.init();
  });

  tearDown(() async {
    PermissionService.instance.reset();
    await db.close();
  });

  test('SyllabusStore manages chapters, topics, coverage, and completion ratio', () async {
    final chapter = await syllabusStore.addChapter(
      instituteId: AppConstants.defaultInstituteId,
      subjectId: 's1',
      title: 'Limits',
      chapterNumber: 1,
    );
    final topic1 = await syllabusStore.addTopic(
      instituteId: AppConstants.defaultInstituteId,
      subjectId: 's1',
      chapterId: chapter.id,
      title: 'Continuity',
      topicOrder: 1,
    );
    final topic2 = await syllabusStore.addTopic(
      instituteId: AppConstants.defaultInstituteId,
      subjectId: 's1',
      chapterId: chapter.id,
      title: 'L-Hopital',
      topicOrder: 2,
    );

    expect(syllabusStore.chaptersForSubject('s1').length, 1);
    expect(syllabusStore.topicsForChapter(chapter.id).length, 2);
    expect(syllabusStore.completionRatioForSubject('s1'), 0.0);

    await syllabusStore.setTopicCovered(topic1.id, true);
    expect(syllabusStore.completionRatioForSubject('s1'), 0.5);

    await onlineTestStore.createTest(
      instituteId: AppConstants.defaultInstituteId,
      classId: 'c1',
      subjectId: 's1',
      teacherId: 't1',
      testType: TestType.classTest,
      title: 'Limits Quiz',
      testDate: '2026-12-20',
      topicIds: [topic1.id, topic2.id],
    );
    await syllabusStore.refreshSubjectCoverage('s1');

    final coverage = syllabusStore.coverageForSubject('s1');
    expect(coverage.length, 2);
    expect(coverage[0].testCount, 1);
    expect(coverage[1].testCount, 1);
  });

  test('ScheduledTestStore supports upcoming filters and rejects offline writes', () async {
    final chapter = await syllabusStore.addChapter(
      instituteId: AppConstants.defaultInstituteId,
      subjectId: 's1',
      title: 'Derivatives',
      chapterNumber: 1,
    );
    final topic = await syllabusStore.addTopic(
      instituteId: AppConstants.defaultInstituteId,
      subjectId: 's1',
      chapterId: chapter.id,
      title: 'Chain Rule',
      topicOrder: 1,
    );

    await onlineTestStore.createTest(
      instituteId: AppConstants.defaultInstituteId,
      classId: 'c1',
      subjectId: 's1',
      teacherId: 't1',
      testType: TestType.exam,
      title: 'Midterm',
      testDate: '2026-12-25',
      topicIds: [topic.id],
    );

    await offlineTestStore.init();
    expect(offlineTestStore.testsForClass('c1').length, 1);
    expect(offlineTestStore.testsForClass('c1').first.topicTitles, ['Chain Rule']);
    expect(
      offlineTestStore.upcomingTests(now: DateTime(2026, 12, 8)).length,
      1,
    );

    await expectLater(
      () => offlineTestStore.createTest(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's1',
        teacherId: 't1',
        testType: TestType.classTest,
        title: 'Offline Test',
        testDate: '2026-12-26',
      ),
      throwsA(isA<TestOfflineException>()),
    );

    await onlineTestStore.cancelTest(onlineTestStore.tests.first.id);
    expect(
      onlineTestStore.upcomingTests(now: DateTime(2026, 12, 8)),
      isEmpty,
    );
  });
}
