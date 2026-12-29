import 'dart:async';
import 'dart:typed_data';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/database/migrations/fresh_database_creator.dart';
import 'package:attendance_app/core/errors/offline_write_exception.dart';
import 'package:attendance_app/core/models/attendance_session.dart';
import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/models/lab_inventory.dart';
import 'package:attendance_app/core/models/leave_request.dart';
import 'package:attendance_app/core/models/notice.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/models/scheduled_test.dart';
import 'package:attendance_app/core/models/subject_outline_models.dart';
import 'package:attendance_app/core/models/timetable_slot.dart';
import 'package:attendance_app/core/repositories/academic_session_repository.dart';
import 'package:attendance_app/core/repositories/attendance_repository.dart';
import 'package:attendance_app/core/repositories/attendance_session_repository.dart';
import 'package:attendance_app/core/repositories/class_repository.dart';
import 'package:attendance_app/core/repositories/department_repository.dart';
import 'package:attendance_app/core/repositories/faculty_repository.dart';
import 'package:attendance_app/core/repositories/lab_inventory_repository.dart';
import 'package:attendance_app/core/repositories/leave_repository.dart';
import 'package:attendance_app/core/repositories/notice_repository.dart';
import 'package:attendance_app/core/repositories/parent_link_repository.dart';
import 'package:attendance_app/core/repositories/permission_repository.dart';
import 'package:attendance_app/core/repositories/role_repository.dart';
import 'package:attendance_app/core/repositories/scheduled_test_repository.dart';
import 'package:attendance_app/core/repositories/student_repository.dart';
import 'package:attendance_app/core/repositories/subject_repository.dart';
import 'package:attendance_app/core/repositories/syllabus_repository.dart';
import 'package:attendance_app/core/repositories/sync_queue_repository.dart';
import 'package:attendance_app/core/repositories/timetable_repository.dart';
import 'package:attendance_app/core/repositories/user_repository.dart';
import 'package:attendance_app/core/repositories/user_role_repository.dart';
import 'package:attendance_app/core/services/connectivity_service.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/services/profile_photo_service.dart';
import 'package:attendance_app/core/services/sync_service.dart';
import 'package:attendance_app/core/widgets/online_action_guard.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Database db;
  late StreamController<List<ConnectivityResult>> connectivityController;
  late ConnectivityService fakeConnectivity;

  Future<void> setOnline(bool online) async {
    connectivityController.add(
      online
          ? <ConnectivityResult>[ConnectivityResult.wifi]
          : <ConnectivityResult>[ConnectivityResult.none],
    );
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
  }

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    await FreshDatabaseCreator.createAndSeed(db);
    DatabaseHelper.setTestDatabase(db);

    connectivityController =
        StreamController<List<ConnectivityResult>>.broadcast();
    fakeConnectivity = ConnectivityService.forTesting(
      checkConnectivity: () async => <ConnectivityResult>[
        ConnectivityResult.none,
      ],
      onConnectivityChanged: connectivityController.stream,
      reachabilityProbe: () async => true,
      debounceDuration: Duration.zero,
    );
    await fakeConnectivity.start();
    SyncService.instance.setConnectivityServiceForTesting(
      fakeConnectivity,
      bypassEnabledCheck: true,
    );

    // Seed an active super_admin user in PermissionService so RBAC doesn't mask
    // OfflineWriteException.
    PermissionService.instance.reset();
    PermissionService.instance.loadRoles([
      Role(
        id: 'role-sa',
        name: 'Super Admin',
        code: 'super_admin',
        isInstituteWide: true,
      ),
    ]);
    PermissionService.instance.loadRolePermissions({
      'role-sa': {
        PermissionCodes.attendanceMark,
        PermissionCodes.attendanceEdit,
        PermissionCodes.attendanceView,
        PermissionCodes.classManage,
        PermissionCodes.settingManage,
        PermissionCodes.studentCreate,
        PermissionCodes.studentEdit,
        PermissionCodes.studentDelete,
        PermissionCodes.teacherCreate,
        PermissionCodes.teacherEdit,
        PermissionCodes.teacherDelete,
        PermissionCodes.userCreate,
        PermissionCodes.userEdit,
        PermissionCodes.userManageRoles,
        PermissionCodes.syllabusManage,
        PermissionCodes.testManage,
        PermissionCodes.noticeManage,
        PermissionCodes.timetableManage,
        PermissionCodes.labManage,
        PermissionCodes.leaveView,
        PermissionCodes.leaveApprove,
      },
    });
    PermissionService.instance.currentUserId = 'user-admin';
    PermissionService.instance.setUserRoles('user-admin', {'role-sa'});
  });

  tearDown(() async {
    await connectivityController.close();
    fakeConnectivity.dispose();
    SyncService.instance.setConnectivityServiceForTesting(
      ConnectivityService.instance,
      bypassEnabledCheck: false,
    );
    PermissionService.instance.reset();
    DatabaseHelper.setTestDatabase(null);
    await db.close();
  });

  group('OfflineWriteException policy', () {
    test('TestOfflineException extends OfflineWriteException', () {
      const ex = TestOfflineException();
      expect(ex, isA<OfflineWriteException>());
      expect(ex.message, OfflineWriteException.defaultMessage);
    });

    test('attendance writes succeed offline and enqueue in sync_queue',
        () async {
      expect(SyncService.instance.isOnline, isFalse);

      final now = DateTime.now().toUtc();
      await db.insert('classes', {
        'id': 'cls-1',
        'name': 'DAE Mech',
        'section': 'A',
        'room': '101',
        'class_name': 'DAE Mech',
        'current_year': '1st Year',
        'created_at': now.toIso8601String(),
        'updated_at': now.toIso8601String(),
        'sync_status': 'SYNCED',
        'is_deleted': 0,
      });
      await db.insert('subjects', {
        'id': 'sub-1',
        'name': 'Thermodynamics',
        'code': 'TH-101',
        'teacher_name': 'Prof A',
        'class_id': 'cls-1',
        'created_at': now.toIso8601String(),
        'updated_at': now.toIso8601String(),
        'sync_status': 'SYNCED',
        'is_deleted': 0,
      });
      await db.insert('students', {
        'id': 'stu-1',
        'name': 'Ali Khan',
        'roll_number': '01',
        'roll_no': '01',
        'class_id': 'cls-1',
        'created_at': now.toIso8601String(),
        'updated_at': now.toIso8601String(),
        'sync_status': 'SYNCED',
        'is_deleted': 0,
      });

      final sessionRepo = AttendanceSessionRepository();
      final session = AttendanceSession(
        id: 'sess-offline-1',
        subjectCode: 'TH-101',
        departmentId: 'dept-1',
        facultyId: 'fac-1',
        sessionDate: '2026-12-30',
        classId: 'cls-1',
        subjectId: 'sub-1',
        createdAt: now,
        updatedAt: now,
        syncStatus: SyncStatus.pending,
      );
      await sessionRepo.insert(session);

      final attendanceRepo = AttendanceRepository();
      await attendanceRepo.upsertAttendanceForSession(
        sessionId: 'sess-offline-1',
        studentId: 'stu-1',
        status: AttendanceStatus.present,
      );

      // Give fire-and-forget _enqueueLocalRowQuietly a chance to finish.
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final storedSession = await sessionRepo.getById('sess-offline-1');
      expect(storedSession, isNotNull);
      expect(storedSession!.syncStatus, SyncStatus.pending);

      final queue = await SyncQueueRepository().getPendingItems();
      final entityTypes = queue.map((e) => e.entityType).toSet();
      expect(entityTypes, contains('attendance_sessions'));
      expect(entityTypes, contains('attendance_records'));
    });

    test(
        'all non-attendance repositories throw OfflineWriteException offline and leave sync_queue empty',
        () async {
      expect(SyncService.instance.isOnline, isFalse);
      final now = DateTime.now().toUtc();

      final calls = <String, Future<Object?>>{
        'ClassRepository.insert': ClassRepository().insert(name: 'Test Class'),
        'SubjectRepository.insert': SubjectRepository().insert(
          name: 'Math',
          code: 'M1',
          teacherName: 'T',
          classId: 'c1',
        ),
        'DepartmentRepository.insert': DepartmentRepository().insert(
          Department(
            id: 'd1',
            name: 'Civil',
            code: 'CV',
            createdAt: now,
            updatedAt: now,
          ),
        ),
        'AcademicSessionRepository.insert': AcademicSessionRepository().insert(
          AcademicSession(
            id: 'as1',
            name: '2026-27',
            startDate: now,
            endDate: now,
            createdAt: now,
            updatedAt: now,
          ),
        ),
        'StudentRepository.insert': StudentRepository().insert(
          name: 'Sara',
          rollNumber: 'R1',
          classId: 'c1',
        ),
        'FacultyRepository.insert': FacultyRepository().insert(
          name: 'Dr B',
          subject: 'Physics',
        ),
        'UserRepository.createUser': UserRepository().createUser(
          username: 'newuser',
          displayName: 'New User',
          password: 'Password1!',
          role: UserRole.teacher,
        ),
        'RoleRepository.insert': RoleRepository().insert(
          name: 'Custom',
          code: 'custom_role',
        ),
        'UserRoleRepository.assignRoleToUser':
            UserRoleRepository().assignRoleToUser(
          userId: 'u1',
          roleId: 'r1',
        ),
        'PermissionRepository.insert': PermissionRepository().insert(
          code: 'x.y',
          module: 'x',
          description: 'desc',
        ),
        'ParentLinkRepository.upsertLink': ParentLinkRepository().upsertLink(
          userId: 'u1',
          studentId: 's1',
          instituteId: AppConstants.defaultInstituteId,
        ),
        'SyllabusRepository.insertChapter': SyllabusRepository().insertChapter(
          SubjectChapter(
            id: 'ch1',
            instituteId: AppConstants.defaultInstituteId,
            subjectId: 'sub1',
            chapterNumber: 1,
            title: 'Intro',
            createdAt: now,
            updatedAt: now,
          ),
        ),
        'ScheduledTestRepository.insert': ScheduledTestRepository().insert(
          ScheduledTest(
            id: 't1',
            instituteId: AppConstants.defaultInstituteId,
            classId: 'c1',
            subjectId: 'sub1',
            teacherId: 'tc1',
            title: 'Quiz 1',
            testType: TestType.classTest,
            testDate: '2026-12-30',
            createdAt: now,
            updatedAt: now,
          ),
          const [],
        ),
        'NoticeRepository.insert': NoticeRepository().insert(
          Notice(
            id: 'n1',
            instituteId: AppConstants.defaultInstituteId,
            title: 'Holiday',
            body: 'Tomorrow off',
            publishedBy: 'user-admin',
            createdAt: now,
            updatedAt: now,
          ),
        ),
        'TimetableRepository.insert': TimetableRepository().insert(
          TimetableSlot(
            id: 'tt1',
            instituteId: AppConstants.defaultInstituteId,
            classId: 'c1',
            subjectId: 'sub1',
            teacherId: 'tc1',
            dayOfWeek: 1,
            periodSlot: 1,
            startTime: '08:00',
            endTime: '08:45',
            roomName: '101',
            createdAt: now,
            updatedAt: now,
          ),
        ),
        'LabInventoryRepository.insert': LabInventoryRepository().insert(
          LabInventory(
            id: 'li1',
            departmentId: 'd1',
            itemName: 'Oscilloscope',
            category: InventoryCategory.hardwareEquipment,
            currentStock: 2,
            reorderLevel: 1,
            unit: 'pcs',
            createdAt: now,
            updatedAt: now,
          ),
        ),
        'LeaveRepository.insert': LeaveRepository().insert(
          LeaveRequest(
            id: 'lv1',
            requesterName: 'Ali',
            leaveType: 'Sick',
            startDate: now,
            endDate: now,
            reason: 'Fever',
          ),
        ),
        'SyncService.uploadAttachment': SyncService.instance.uploadAttachment(
          fileName: 'note.pdf',
          bytes: const [1, 2, 3],
        ),
      };

      for (final entry in calls.entries) {
        await expectLater(
          entry.value,
          throwsA(isA<OfflineWriteException>()),
          reason: '${entry.key} must throw OfflineWriteException when offline',
        );
      }

      // ProfilePhotoService returns a clean offline warning without writing.
      final photoRes = await ProfilePhotoService.instance.uploadStudentPhoto(
        studentId: 's1',
        rawBytes: Uint8List.fromList(const [1, 2, 3]),
      );
      expect(photoRes.success, isFalse);
      expect(photoRes.warning, OfflineWriteException.defaultMessage);

      // Zero rows in sync_queue.
      final pending = await SyncQueueRepository().getPendingItems();
      expect(pending, isEmpty);
    });
  });

  group('OnlineActionGuard widget', () {
    testWidgets(
      'disables and greys out wrapped button with offline tooltip when offline, then re-enables online',
      (tester) async {
        var taps = 0;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: OnlineActionGuard.builder(
                  builder: (context, isOnline) => FilledButton(
                    key: const Key('guarded_btn'),
                    onPressed: isOnline ? () => taps++ : null,
                    child: const Text('Add Item'),
                  ),
                ),
              ),
            ),
          ),
        );

        // Initially offline.
        expect(SyncService.instance.isOnline, isFalse);
        final offlineBtn = tester.widget<FilledButton>(
          find.byKey(const Key('guarded_btn')),
        );
        expect(offlineBtn.onPressed, isNull);
        expect(
          find.byWidgetPredicate(
            (w) =>
                w is Tooltip &&
                w.message == OnlineActionGuard.offlineTooltipMessage,
          ),
          findsOneWidget,
        );
        expect(
          find.byWidgetPredicate(
            (w) =>
                w is Opacity &&
                w.opacity == OnlineActionGuard.disabledOpacity,
          ),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('guarded_btn')));
        expect(taps, 0);

        // Flip back online.
        await setOnline(true);
        await tester.pumpAndSettle();

        expect(SyncService.instance.isOnline, isTrue);
        final onlineBtn = tester.widget<FilledButton>(
          find.byKey(const Key('guarded_btn')),
        );
        expect(onlineBtn.onPressed, isNotNull);
        expect(
          find.byWidgetPredicate(
            (w) =>
                w is Tooltip &&
                w.message == OnlineActionGuard.offlineTooltipMessage,
          ),
          findsNothing,
        );

        await tester.tap(find.byKey(const Key('guarded_btn')));
        expect(taps, 1);
      },
    );

    testWidgets('ensureOnline returns false and shows SnackBar when offline',
        (tester) async {
      bool? allowed;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  allowed = OnlineActionGuard.ensureOnline(context);
                },
                child: const Text('Submit'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Submit'));
      await tester.pump();

      expect(allowed, isFalse);
      expect(find.text(OfflineWriteException.defaultMessage), findsOneWidget);
    });
  });
}
