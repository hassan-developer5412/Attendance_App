import 'package:flutter_test/flutter_test.dart';
import 'package:postgrest/postgrest.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/database/migrations/fresh_database_creator.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v15.dart';
import 'package:attendance_app/core/models/attendance_session.dart';
import 'package:attendance_app/core/models/lab_inventory.dart';
import 'package:attendance_app/core/models/leave_request.dart';
import 'package:attendance_app/core/models/notice.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/models/sync_queue_item.dart';
import 'package:attendance_app/core/models/timetable_slot.dart';
import 'package:attendance_app/core/repositories/attendance_session_repository.dart';
import 'package:attendance_app/core/repositories/lab_inventory_repository.dart';
import 'package:attendance_app/core/repositories/leave_repository.dart';
import 'package:attendance_app/core/repositories/notice_repository.dart';
import 'package:attendance_app/core/repositories/sync_queue_repository.dart';
import 'package:attendance_app/core/repositories/timetable_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/services/sync_service.dart';

void main() {
  late Database db;
  late DatabaseHelper dbHelper;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    await FreshDatabaseCreator.createAndSeed(db);
    await SchemaMigrationV15.execute(db);
    DatabaseHelper.setTestDatabase(db);
    dbHelper = DatabaseHelper.forTesting(db);
  });

  tearDown(() async {
    PermissionService.instance.reset();
    DatabaseHelper.setTestDatabase(null);
    await db.close();
  });

  group('normalizeRemoteRowForSqlite - newer schema tables', () {
    test('notices: converts bools, handles missing optional columns & null timestamps', () async {
      final remoteRow = <String, dynamic>{
        'id': 'notice-1',
        'institute_id': 'inst-1',
        'title': 'Exam Schedule',
        'body': 'Finals start Monday.',
        'is_pinned': true,
        'published_by': 'user-admin',
        'is_deleted': false,
        'created_at': null,
        'updated_at': null,
        'supabase_only_col': 'ignored',
      };

      final normalized = await SyncService.instance.normalizeRemoteRowForSqlite(
        db,
        'notices',
        remoteRow,
      );

      expect(normalized, isNotNull);
      expect(normalized!.containsKey('supabase_only_col'), isFalse);
      expect(normalized['is_pinned'], 1);
      expect(normalized['is_deleted'], 0);
      expect(normalized['created_at'], isA<String>());
      expect(normalized['updated_at'], isA<String>());
      expect(normalized['sync_status'], 'SYNCED');
      expect(normalized['is_synced'], 1);

      await db.insert(
        'notices',
        normalized,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      final rows = await db.query(
        'notices',
        where: 'id = ?',
        whereArgs: ['notice-1'],
      );
      expect(rows.length, 1);
      expect(rows.first['is_pinned'], 1);
      expect(rows.first['target_role'], isNull);
    });

    test('notices: defaults null is_pinned and is_deleted to 0', () async {
      final remoteRow = <String, dynamic>{
        'id': 'notice-2',
        'title': 'Holiday',
        'body': 'Campus closed.',
        'is_pinned': null,
        'is_deleted': null,
        'published_by': 'user-admin',
        'updated_at': '2026-05-01T10:00:00Z',
      };

      final normalized = await SyncService.instance.normalizeRemoteRowForSqlite(
        db,
        'notices',
        remoteRow,
      );

      expect(normalized!['is_pinned'], 0);
      expect(normalized['is_deleted'], 0);
      expect(normalized['institute_id'], AppConstants.defaultInstituteId);
      expect(normalized['created_at'], '2026-05-01T10:00:00Z');

      await db.insert(
        'notices',
        normalized,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      final rows = await db.query(
        'notices',
        where: 'id = ?',
        whereArgs: ['notice-2'],
      );
      expect(rows.length, 1);
    });

    test('timetable_slots: converts is_lab and is_deleted bools and handles missing optional columns', () async {
      final remoteRow = <String, dynamic>{
        'id': 'slot-1',
        'institute_id': 'inst-1',
        'class_id': 'class-1',
        'subject_id': 'sub-1',
        'teacher_id': 'teacher-1',
        'room_name': 'Lab A',
        'day_of_week': 2,
        'period_slot': 3,
        'start_time': '10:30',
        'end_time': '11:30',
        'is_lab': true,
        'is_deleted': false,
        'created_at': null,
        'updated_at': '2026-05-01T08:00:00Z',
      };

      final normalized = await SyncService.instance.normalizeRemoteRowForSqlite(
        db,
        'timetable_slots',
        remoteRow,
      );

      expect(normalized!['is_lab'], 1);
      expect(normalized['is_deleted'], 0);
      expect(normalized['created_at'], '2026-05-01T08:00:00Z');
      expect(normalized['sync_status'], 'SYNCED');
      expect(normalized['is_synced'], 1);

      await db.insert(
        'timetable_slots',
        normalized,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      final rows = await db.query(
        'timetable_slots',
        where: 'id = ?',
        whereArgs: ['slot-1'],
      );
      expect(rows.length, 1);
      expect(rows.first['is_lab'], 1);
      expect(rows.first['academic_session_id'], isNull);
    });

    test('leave_requests: handles nullable columns, null status/timestamps, and bools cleanly', () async {
      final remoteRow = <String, dynamic>{
        'id': 'leave-1',
        'requester_name': 'Alice Smith',
        'leave_type': 'Sick',
        'start_date': '2026-05-10T00:00:00Z',
        'end_date': '2026-05-11T00:00:00Z',
        'reason': 'Fever',
        'status': null,
        'is_deleted': false,
        'created_at': null,
        'updated_at': null,
      };

      final normalized = await SyncService.instance.normalizeRemoteRowForSqlite(
        db,
        'leave_requests',
        remoteRow,
      );

      expect(normalized!['status'], 'pending');
      expect(normalized['is_deleted'], 0);
      expect(normalized['institute_id'], AppConstants.defaultInstituteId);
      expect(normalized['created_at'], isA<String>());
      expect(normalized['updated_at'], isA<String>());
      expect(normalized['sync_status'], 'SYNCED');
      expect(normalized['is_synced'], 1);

      await db.insert(
        'leave_requests',
        normalized,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      final rows = await db.query(
        'leave_requests',
        where: 'id = ?',
        whereArgs: ['leave-1'],
      );
      expect(rows.length, 1);
      expect(rows.first['status'], 'pending');
      expect(rows.first['student_id'], isNull);
      expect(rows.first['remarks'], isNull);
      expect(rows.first['attachment_url'], isNull);
    });

    test('attendance_sessions: converts null nullable-FKs from Supabase to SQLite defaults', () async {
      final remoteRow = <String, dynamic>{
        'id': 'sess-1',
        'subject_code': 'CS101',
        'department_id': null,
        'faculty_id': null,
        'session_date': '2026-05-10',
        'academic_session_id': null,
        'class_id': null,
        'year': null,
        'subject_id': null,
        'remarks': null,
        'is_deleted': false,
        'created_at': null,
        'updated_at': '2026-05-10T09:00:00Z',
      };

      final normalized = await SyncService.instance.normalizeRemoteRowForSqlite(
        db,
        'attendance_sessions',
        remoteRow,
      );

      expect(normalized!['department_id'], '');
      expect(normalized['faculty_id'], '');
      expect(normalized['academic_session_id'], '');
      expect(normalized['year'], '');
      expect(normalized['remarks'], '');
      expect(normalized['is_deleted'], 0);

      await db.insert(
        'attendance_sessions',
        normalized,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      final rows = await db.query(
        'attendance_sessions',
        where: 'id = ?',
        whereArgs: ['sess-1'],
      );
      expect(rows.length, 1);
    });

    test('lab_inventory: applies defaults for missing/null stock, unit, and reorder_level', () async {
      final remoteRow = <String, dynamic>{
        'id': 'lab-1',
        'item_name': 'Oscilloscope',
        'department_id': 'dept-ece',
        'category': 'equipment',
        'current_stock': null,
        'unit': null,
        'reorder_level': null,
        'is_deleted': false,
        'created_at': null,
        'updated_at': '2026-05-10T09:00:00Z',
      };

      final normalized = await SyncService.instance.normalizeRemoteRowForSqlite(
        db,
        'lab_inventory',
        remoteRow,
      );

      expect(normalized!['current_stock'], 0.0);
      expect(normalized['unit'], 'pcs');
      expect(normalized['reorder_level'], 0.0);
      expect(normalized['is_deleted'], 0);

      await db.insert(
        'lab_inventory',
        normalized,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      final rows = await db.query(
        'lab_inventory',
        where: 'id = ?',
        whereArgs: ['lab-1'],
      );
      expect(rows.length, 1);
    });
  });

  group('Pending-row conflict protection & soft-delete replication', () {
    test('notices: PENDING local row is preserved on remote upsert and remote soft-delete', () async {
      await db.insert('notices', {
        'id': 'notice-pending',
        'institute_id': AppConstants.defaultInstituteId,
        'title': 'Local Draft',
        'body': 'Local body',
        'is_pinned': 1,
        'published_by': 'u1',
        'created_at': '2026-05-01T00:00:00Z',
        'updated_at': '2026-05-01T00:00:00Z',
        'is_deleted': 0,
        'sync_status': 'PENDING',
        'is_synced': 0,
      });

      expect(
        await SyncService.instance.localRowIsPending(db, 'notices', {
          'id': 'notice-pending',
        }),
        isTrue,
      );

      // Remote upsert should NOT overwrite local PENDING row.
      await SyncService.instance.applyRemoteRow(db, 'notices', {
        'id': 'notice-pending',
        'institute_id': AppConstants.defaultInstituteId,
        'title': 'Remote Overwrite',
        'body': 'Remote body',
        'is_pinned': false,
        'published_by': 'u1',
        'created_at': '2026-05-01T00:00:00Z',
        'updated_at': '2026-05-02T00:00:00Z',
        'is_deleted': false,
      });

      var rows = await db.query(
        'notices',
        where: 'id = ?',
        whereArgs: ['notice-pending'],
      );
      expect(rows.length, 1);
      expect(rows.first['title'], 'Local Draft');
      expect(rows.first['sync_status'], 'PENDING');

      // Remote soft-delete should ALSO NOT delete local PENDING row.
      await SyncService.instance.applyRemoteRow(db, 'notices', {
        'id': 'notice-pending',
        'is_deleted': true,
      });

      rows = await db.query(
        'notices',
        where: 'id = ?',
        whereArgs: ['notice-pending'],
      );
      expect(rows.length, 1);
      expect(rows.first['title'], 'Local Draft');
    });

    test(
      'notices: SYNCED local row is deleted when remote is_deleted == true',
      () async {
        await db.insert('notices', {
          'id': 'notice-synced',
          'institute_id': AppConstants.defaultInstituteId,
          'title': 'Old Notice',
          'body': 'Old body',
          'is_pinned': 0,
          'published_by': 'u1',
          'created_at': '2026-05-01T00:00:00Z',
          'updated_at': '2026-05-01T00:00:00Z',
          'is_deleted': 0,
          'sync_status': 'SYNCED',
          'is_synced': 1,
        });

        await SyncService.instance.applyRemoteRow(db, 'notices', {
          'id': 'notice-synced',
          'is_deleted': true,
        });

        final rows = await db.query(
          'notices',
          where: 'id = ?',
          whereArgs: ['notice-synced'],
        );
        expect(rows, isEmpty);
      },
    );

    test('timetable_slots: PENDING local row is preserved on remote upsert and remote soft-delete', () async {
      await db.insert('timetable_slots', {
        'id': 'slot-pending',
        'institute_id': AppConstants.defaultInstituteId,
        'class_id': 'c1',
        'subject_id': 's1',
        'teacher_id': 't1',
        'room_name': 'Local Room',
        'day_of_week': 1,
        'period_slot': 1,
        'start_time': '09:00',
        'end_time': '10:00',
        'is_lab': 0,
        'created_at': '2026-05-01T00:00:00Z',
        'updated_at': '2026-05-01T00:00:00Z',
        'is_deleted': 0,
        'sync_status': 'PENDING',
        'is_synced': 0,
      });

      expect(
        await SyncService.instance.localRowIsPending(db, 'timetable_slots', {
          'id': 'slot-pending',
        }),
        isTrue,
      );

      await SyncService.instance.applyRemoteRow(db, 'timetable_slots', {
        'id': 'slot-pending',
        'institute_id': AppConstants.defaultInstituteId,
        'class_id': 'c1',
        'subject_id': 's1',
        'teacher_id': 't1',
        'room_name': 'Remote Room',
        'day_of_week': 1,
        'period_slot': 1,
        'start_time': '09:00',
        'end_time': '10:00',
        'is_lab': true,
        'is_deleted': false,
        'updated_at': '2026-05-02T00:00:00Z',
      });

      var rows = await db.query(
        'timetable_slots',
        where: 'id = ?',
        whereArgs: ['slot-pending'],
      );
      expect(rows.first['room_name'], 'Local Room');
      expect(rows.first['sync_status'], 'PENDING');

      await SyncService.instance.applyRemoteRow(db, 'timetable_slots', {
        'id': 'slot-pending',
        'is_deleted': true,
      });

      rows = await db.query(
        'timetable_slots',
        where: 'id = ?',
        whereArgs: ['slot-pending'],
      );
      expect(rows.length, 1);
    });

    test('leave_requests: PENDING local row is preserved on remote upsert and remote soft-delete', () async {
      await db.insert('leave_requests', {
        'id': 'leave-pending',
        'requester_name': 'Local Requester',
        'leave_type': 'Casual',
        'start_date': '2026-05-01T00:00:00Z',
        'end_date': '2026-05-02T00:00:00Z',
        'reason': 'Local reason',
        'status': 'pending',
        'created_at': '2026-05-01T00:00:00Z',
        'updated_at': '2026-05-01T00:00:00Z',
        'sync_status': 'PENDING',
        'is_deleted': 0,
        'institute_id': AppConstants.defaultInstituteId,
        'is_synced': 0,
      });

      expect(
        await SyncService.instance.localRowIsPending(db, 'leave_requests', {
          'id': 'leave-pending',
        }),
        isTrue,
      );

      await SyncService.instance.applyRemoteRow(db, 'leave_requests', {
        'id': 'leave-pending',
        'requester_name': 'Remote Requester',
        'leave_type': 'Casual',
        'start_date': '2026-05-01T00:00:00Z',
        'end_date': '2026-05-02T00:00:00Z',
        'reason': 'Remote reason',
        'status': 'approved',
        'is_deleted': false,
        'updated_at': '2026-05-02T00:00:00Z',
      });

      var rows = await db.query(
        'leave_requests',
        where: 'id = ?',
        whereArgs: ['leave-pending'],
      );
      expect(rows.first['status'], 'pending');
      expect(rows.first['reason'], 'Local reason');

      await SyncService.instance.applyRemoteRow(db, 'leave_requests', {
        'id': 'leave-pending',
        'is_deleted': true,
      });

      rows = await db.query(
        'leave_requests',
        where: 'id = ?',
        whereArgs: ['leave-pending'],
      );
      expect(rows.length, 1);
    });
  });

  group('Repository mutations enqueue valid SyncQueueItem payloads', () {
    test('insert, update, and softDelete across all 5 newer repositories enqueue valid SyncQueueItems', () async {
      final queueRepo = SyncQueueRepository(dbHelper: dbHelper);
      final noticeRepo = NoticeRepository(dbHelper: dbHelper);
      final timetableRepo = TimetableRepository(dbHelper: dbHelper);
      final sessionRepo = AttendanceSessionRepository(dbHelper: dbHelper);
      final leaveRepo = LeaveRepository(dbHelper: dbHelper);
      final labRepo = LabInventoryRepository(dbHelper: dbHelper);

      PermissionService.instance.reset();
      PermissionService.instance.loadRoles([
        Role(
          id: 'role-admin',
          code: 'admin',
          name: 'Admin',
          isInstituteWide: true,
        ),
      ]);
      PermissionService.instance.loadRolePermissions({
        'role-admin': [
          PermissionCodes.noticeManage,
          PermissionCodes.timetableManage,
          PermissionCodes.attendanceMark,
          PermissionCodes.attendanceEdit,
          PermissionCodes.attendanceDelete,
          PermissionCodes.leaveView,
          PermissionCodes.leaveApprove,
          PermissionCodes.labManage,
        ],
      });
      PermissionService.instance.setUserRoles('admin-1', ['role-admin']);
      PermissionService.instance.currentUserId = 'admin-1';

      // 1. Notices: insert -> update (from SYNCED) -> softDelete
      final notice = Notice(
        id: 'n-queue-1',
        instituteId: AppConstants.defaultInstituteId,
        title: 'Notice 1',
        body: 'Body 1',
        isPinned: true,
        publishedBy: 'u1',
      );
      await noticeRepo.insert(notice);
      await SyncService.instance.enqueueUnsyncedRows();

      var pending = await queueRepo.getPendingItems();
      final nCreate = pending.firstWhere(
        (e) => e.entityType == 'notices' && e.entityId == 'n-queue-1',
      );
      expect(nCreate.operation, SyncOperation.update);
      expect(nCreate.payload['is_pinned'], true);
      expect(nCreate.payload['is_deleted'], false);
      expect(nCreate.payload.containsKey('sync_status'), isFalse);

      await queueRepo.clear();
      await db.update(
        'notices',
        {'sync_status': 'SYNCED', 'is_synced': 1},
        where: 'id = ?',
        whereArgs: ['n-queue-1'],
      );

      await noticeRepo.update(
        notice.copyWith(
          title: 'Notice 1 Updated',
          syncStatus: SyncStatus.synced,
          isSynced: true,
        ),
      );
      await SyncService.instance.enqueueUnsyncedRows();
      pending = await queueRepo.getPendingItems();
      final nUpdate = pending.firstWhere(
        (e) => e.entityType == 'notices' && e.entityId == 'n-queue-1',
      );
      expect(nUpdate.operation, SyncOperation.update);
      expect(nUpdate.payload['title'], 'Notice 1 Updated');

      await queueRepo.clear();
      await noticeRepo.softDelete('n-queue-1');
      await SyncService.instance.enqueueUnsyncedRows();
      pending = await queueRepo.getPendingItems();
      final nDelete = pending.firstWhere(
        (e) => e.entityType == 'notices' && e.entityId == 'n-queue-1',
      );
      expect(nDelete.operation, SyncOperation.delete);
      expect(nDelete.payload['is_deleted'], true);

      // 2. Timetable slots: insert -> update -> softDelete
      await queueRepo.clear();
      final slot = TimetableSlot(
        id: 'tt-queue-1',
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's1',
        teacherId: 't1',
        roomName: 'R1',
        dayOfWeek: 1,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '10:00',
        isLab: true,
      );
      await timetableRepo.insert(slot);
      await timetableRepo.update(
        slot.copyWith(
          roomName: 'R2',
          syncStatus: SyncStatus.synced,
          isSynced: true,
        ),
      );
      await timetableRepo.softDelete('tt-queue-1');
      await SyncService.instance.enqueueUnsyncedRows();
      pending = await queueRepo.getPendingItems();
      final ttItem = pending.firstWhere(
        (e) => e.entityType == 'timetable_slots' && e.entityId == 'tt-queue-1',
      );
      expect(ttItem.operation, SyncOperation.delete);
      expect(ttItem.payload['room_name'], 'R2');
      expect(ttItem.payload['is_lab'], true);
      expect(ttItem.payload['is_deleted'], true);

      // 3. Attendance sessions: insert -> update -> softDelete
      await queueRepo.clear();
      final session = AttendanceSession(
        id: 'as-queue-1',
        subjectCode: 'CS101',
        departmentId: '',
        facultyId: '',
        sessionDate: '2026-05-10',
      );
      await sessionRepo.insert(session);
      await sessionRepo.update(
        session.copyWith(remarks: 'Updated', syncStatus: SyncStatus.synced),
      );
      await sessionRepo.softDelete('as-queue-1');
      await SyncService.instance.enqueueUnsyncedRows();
      pending = await queueRepo.getPendingItems();
      final asItem = pending.firstWhere(
        (e) =>
            e.entityType == 'attendance_sessions' && e.entityId == 'as-queue-1',
      );
      expect(asItem.operation, SyncOperation.delete);
      expect(asItem.payload['remarks'], 'Updated');
      expect(asItem.payload['is_deleted'], true);

      // 4. Leave requests: insert -> updateStatus -> softDelete
      await queueRepo.clear();
      final leave = LeaveRequest(
        id: 'lr-queue-1',
        requesterName: 'Bob',
        leaveType: 'Sick',
        startDate: DateTime.utc(2026, 5, 10),
        endDate: DateTime.utc(2026, 5, 11),
        reason: 'Cold',
        studentId: 'stu-1',
      );
      await leaveRepo.insert(leave, requestingUserId: 'stu-1');
      await leaveRepo.updateStatus(
        'lr-queue-1',
        LeaveStatus.approved,
        remarks: 'OK',
        requestingUserId: 'admin-1',
      );
      await leaveRepo.softDelete('lr-queue-1', requestingUserId: 'stu-1');
      await SyncService.instance.enqueueUnsyncedRows();
      pending = await queueRepo.getPendingItems();
      final lrItem = pending.firstWhere(
        (e) => e.entityType == 'leave_requests' && e.entityId == 'lr-queue-1',
      );
      expect(lrItem.operation, SyncOperation.delete);
      expect(lrItem.payload['status'], 'approved');
      expect(lrItem.payload['remarks'], 'OK');
      expect(lrItem.payload['is_deleted'], true);

      // 5. Lab inventory: insert -> update -> softDelete
      await queueRepo.clear();
      final lab = LabInventory(
        id: 'lab-queue-1',
        itemName: 'Multimeter',
        departmentId: 'dept-1',
        category: InventoryCategory.hardwareEquipment,
        currentStock: 5,
        unit: 'pcs',
        reorderLevel: 2,
      );
      await labRepo.insert(lab);
      await labRepo.update(
        lab.copyWith(currentStock: 4, syncStatus: SyncStatus.synced),
      );
      await labRepo.softDelete('lab-queue-1');
      await SyncService.instance.enqueueUnsyncedRows();
      pending = await queueRepo.getPendingItems();
      final labItem = pending.firstWhere(
        (e) => e.entityType == 'lab_inventory' && e.entityId == 'lab-queue-1',
      );
      expect(labItem.operation, SyncOperation.delete);
      expect(labItem.payload['current_stock'], 4.0);
      expect(labItem.payload['is_deleted'], true);
    });
  });

  group('Supabase schema parity', () {
    setUp(() async {
      await db.execute('''
        CREATE TABLE roles (
          id TEXT PRIMARY KEY,
          name TEXT NOT NULL,
          code TEXT NOT NULL UNIQUE,
          description TEXT NOT NULL DEFAULT '',
          is_custom INTEGER NOT NULL DEFAULT 0,
          is_institute_wide INTEGER NOT NULL DEFAULT 0,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          sync_status TEXT NOT NULL DEFAULT 'SYNCED',
          is_deleted INTEGER NOT NULL DEFAULT 0,
          is_synced INTEGER NOT NULL DEFAULT 0,
          institute_id TEXT NOT NULL
        )
      ''');
      await db.execute('''
        CREATE TABLE permissions (
          id TEXT PRIMARY KEY,
          code TEXT NOT NULL UNIQUE,
          module TEXT NOT NULL,
          description TEXT NOT NULL DEFAULT '',
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          sync_status TEXT NOT NULL DEFAULT 'SYNCED',
          is_deleted INTEGER NOT NULL DEFAULT 0,
          is_synced INTEGER NOT NULL DEFAULT 0,
          institute_id TEXT NOT NULL
        )
      ''');
      await db.execute('''
        CREATE TABLE role_permissions (
          role_id TEXT NOT NULL,
          permission_code TEXT NOT NULL,
          created_at TEXT NOT NULL,
          PRIMARY KEY (role_id, permission_code)
        )
      ''');
      await db.execute('''
        CREATE TABLE user_roles (
          id TEXT,
          user_id TEXT NOT NULL,
          role_id TEXT NOT NULL,
          institute_id TEXT NOT NULL,
          assigned_at TEXT,
          assigned_by TEXT,
          updated_at TEXT,
          sync_status TEXT NOT NULL DEFAULT 'PENDING',
          is_deleted INTEGER NOT NULL DEFAULT 0,
          is_synced INTEGER NOT NULL DEFAULT 0,
          PRIMARY KEY (user_id, role_id)
        )
      ''');
      await db.execute('''
        CREATE TABLE user_departments (
          id TEXT PRIMARY KEY,
          user_id TEXT NOT NULL,
          department_id TEXT NOT NULL,
          created_at TEXT NOT NULL,
          sync_status TEXT NOT NULL DEFAULT 'PENDING',
          is_deleted INTEGER NOT NULL DEFAULT 0,
          UNIQUE (user_id, department_id)
        )
      ''');
    });

    test(
      'single-key tables use id and composite tables have conflict keys',
      () {
        for (final table in <String>[
          'users',
          'classes',
          'teachers',
          'students',
          'parents',
          'subjects',
          'departments',
          'academic_sessions',
          'roles',
          'permissions',
          'attendance_sessions',
          'attendance_records',
          'timetable_slots',
        ]) {
          expect(SyncService.idColumnForTesting(table), 'id', reason: table);
        }

        expect(
          SyncService.conflictColumnsForTesting('user_roles'),
          'user_id,role_id',
        );
        expect(
          SyncService.conflictColumnsForTesting('user_departments'),
          'user_id,department_id',
        );
        expect(
          SyncService.conflictColumnsForTesting('role_permissions'),
          'role_id,permission_id',
        );
        expect(SyncService.idColumnForTesting('parents'), 'id');
        expect(
          SyncService.conflictColumnsForTesting('parents'),
          'user_id,student_id',
        );
      },
    );

    test('parents and students converters include only live columns', () async {
      final now = DateTime.utc(2026, 1, 1).toIso8601String();
      final parent = await SyncService.convertRowForTesting('parents', {
        'id': 'parent-link-1',
        'user_id': 'parent-user',
        'student_id': 'child-1',
        'relationship': 'Mother',
        'institute_id': 'inst-1',
        'created_at': now,
        'updated_at': now,
        'is_deleted': 0,
        'sync_status': 'PENDING',
        'is_synced': 0,
        'local_only': 'ignored',
      });
      expect(parent.keys.toSet(), {
        'id',
        'user_id',
        'student_id',
        'relationship',
        'institute_id',
        'created_at',
        'updated_at',
        'is_deleted',
      });
      expect(parent['is_deleted'], false);

      final student = await SyncService.convertRowForTesting('students', {
        'id': 'student-linked',
        'name': 'Student',
        'roll_number': 'R-1',
        'class_id': 'class-1',
        'user_id': null,
        'created_at': now,
        'updated_at': now,
        'is_deleted': 0,
      });
      expect(student.containsKey('user_id'), isTrue);
      expect(student['user_id'], isNull);
    });

    test(
      'parent pull updates an existing natural key without inserting duplicate',
      () async {
        await db.insert('parents', {
          'id': 'local-parent-link',
          'user_id': 'parent-user',
          'student_id': 'child-1',
          'relationship': 'Guardian',
          'institute_id': 'inst-1',
          'created_at': '2026-01-01T00:00:00Z',
          'updated_at': '2026-01-01T00:00:00Z',
          'sync_status': 'SYNCED',
          'is_deleted': 0,
          'is_synced': 1,
        });

        await SyncService.instance.applyRemoteRow(db, 'parents', {
          'id': 'remote-parent-link',
          'user_id': 'parent-user',
          'student_id': 'child-1',
          'relationship': 'Mother',
          'institute_id': 'inst-1',
          'created_at': '2026-01-01T00:00:00Z',
          'updated_at': '2026-01-02T00:00:00Z',
          'is_deleted': false,
        });

        final rows = await db.query('parents');
        expect(rows, hasLength(1));
        expect(rows.single['id'], 'local-parent-link');
        expect(rows.single['relationship'], 'Mother');
        expect(rows.single['sync_status'], 'SYNCED');
      },
    );

    test(
      'users and RBAC converters whitelist live columns and encode bools',
      () async {
        final now = DateTime.utc(2026, 1, 1).toIso8601String();
        final user = await SyncService.convertRowForTesting('users', {
          'id': 'user-schema',
          'username': 'schema-user',
          'display_name': 'Schema User',
          'email': 'schema@example.test',
          'role': 'teacher',
          'created_at': now,
          'updated_at': now,
          'is_deleted': 0,
          'institute_id': 'inst-1',
          'roll_no': 'R-1',
          'employee_id': 'E-1',
          'is_suspended': 1,
          'suspended_at': null,
          'suspended_reason': null,
          'failed_login_attempts': 2,
          'locked_until': null,
          'password_changed_at': null,
          'password_hash': 'local-only',
          'is_default_password': 1,
          'auth_user_id': 'auth-local',
          'sync_status': 'PENDING',
          'is_synced': 0,
        });
        expect(user.keys.toSet(), {
          'id',
          'username',
          'display_name',
          'email',
          'role',
          'created_at',
          'updated_at',
          'is_deleted',
          'institute_id',
          'roll_no',
          'employee_id',
          'is_suspended',
          'suspended_at',
          'suspended_reason',
          'failed_login_attempts',
          'locked_until',
          'password_changed_at',
        });
        expect(user['is_deleted'], isA<bool>());
        expect(user['is_suspended'], isA<bool>());

        final role = await SyncService.convertRowForTesting('roles', {
          'id': 'role-schema',
          'name': 'Schema role',
          'description': 'description',
          'is_custom': 1,
          'is_institute_wide': 0,
          'code': 'schema_role',
          'institute_id': 'inst-1',
          'created_at': now,
          'updated_at': now,
          'is_deleted': 0,
          'is_system': 1,
          'sync_status': 'PENDING',
          'is_synced': 0,
        });
        expect(role.keys.toSet(), {
          'id',
          'name',
          'description',
          'is_custom',
          'is_institute_wide',
          'code',
          'institute_id',
          'created_at',
          'updated_at',
          'is_deleted',
        });
        expect(role['is_custom'], true);
        expect(role['is_institute_wide'], false);

        final permission = await SyncService.convertRowForTesting(
          'permissions',
          {
            'id': 'permission-schema',
            'code': 'schema.read',
            'description': 'description',
            'module': 'schema',
            'institute_id': 'inst-1',
            'created_at': now,
            'updated_at': now,
            'is_deleted': 1,
            'sync_status': 'PENDING',
            'is_synced': 0,
          },
        );
        expect(permission.keys.toSet(), {
          'id',
          'code',
          'description',
          'module',
          'institute_id',
          'created_at',
          'updated_at',
          'is_deleted',
        });
        expect(permission['is_deleted'], true);

        await db.insert('permissions', {
          'id': 'permission-for-role-grant',
          'code': 'grant.read',
          'module': 'grant',
          'description': 'Grant test',
          'created_at': now,
          'updated_at': now,
          'institute_id': 'inst-1',
        });
        final permissionRow = (await db.query(
          'permissions',
          where: 'code = ?',
          whereArgs: ['grant.read'],
        )).single;
        final rolePermission = await SyncService.convertRowForTesting(
          'role_permissions',
          {
            'role_id': 'role-schema',
            'permission_code': permissionRow['code'],
            'institute_id': 'inst-1',
            'created_at': now,
            'updated_at': now,
            'is_deleted': 1,
          },
        );
        expect(rolePermission.keys.toSet(), {
          'role_id',
          'permission_id',
          'institute_id',
          'created_at',
          'updated_at',
          'is_deleted',
        });
        expect(rolePermission['permission_id'], permissionRow['id']);
        expect(rolePermission['is_deleted'], true);

        final userRole = await SyncService.convertRowForTesting('user_roles', {
          'id': 'local-id',
          'user_id': 'user-schema',
          'role_id': 'role-schema',
          'institute_id': 'inst-1',
          'assigned_at': now,
          'assigned_by': 'local-admin',
          'updated_at': now,
          'created_at': now,
          'is_deleted': 0,
          'sync_status': 'PENDING',
          'is_synced': 0,
        });
        expect(userRole.keys.toSet(), {
          'user_id',
          'role_id',
          'institute_id',
          'is_deleted',
          'updated_at',
        });
        expect(userRole['is_deleted'], false);

        final userDepartment = await SyncService.convertRowForTesting(
          'user_departments',
          {
            'id': 'local-id',
            'user_id': 'user-schema',
            'department_id': 'department-schema',
            'institute_id': 'inst-1',
            'created_at': now,
            'assigned_at': now,
            'assigned_by': 'local-admin',
            'is_deleted': 1,
            'sync_status': 'PENDING',
          },
        );
        expect(userDepartment.keys.toSet(), {
          'user_id',
          'department_id',
          'institute_id',
          'is_deleted',
          'updated_at',
        });
        expect(userDepartment['is_deleted'], true);
      },
    );

    test(
      'student, teacher, and class payloads provide required non-null values',
      () async {
        final student = await SyncService.convertRowForTesting('students', {
          'id': 'student-schema',
          'name': 'Student',
          'roll_number': 'S-1',
          'class_id': null,
          'registration_no': null,
          'father_name': null,
          'is_active': 1,
          'created_at': DateTime.utc(2026).toIso8601String(),
          'updated_at': DateTime.utc(2026).toIso8601String(),
          'is_deleted': 0,
        });
        expect(student['registration_no'], '');
        expect(student['father_name'], '');
        expect(student['class_id'], '');

        final teacher = await SyncService.convertRowForTesting('teachers', {
          'id': 'teacher-schema',
          'name': 'Teacher',
          'subject': 'Math',
          'email': 'teacher@example.test',
          'username': 'teacher',
          'password': 'local-only',
          'employee_code': null,
          'designation': null,
          'is_active': 1,
          'created_at': DateTime.utc(2026).toIso8601String(),
          'updated_at': DateTime.utc(2026).toIso8601String(),
          'is_deleted': 0,
        });
        expect(teacher['employee_code'], '');
        expect(teacher['designation'], 'Instructor');
        expect(teacher.containsKey('password'), isFalse);

        final schoolClass = await SyncService.convertRowForTesting('classes', {
          'id': 'class-schema',
          'name': 'Class',
          'section': null,
          'room': null,
          'class_name': null,
          'current_year': null,
          'created_at': DateTime.utc(2026).toIso8601String(),
          'updated_at': DateTime.utc(2026).toIso8601String(),
          'is_deleted': 0,
        });
        expect(schoolClass['section'], '');
        expect(schoolClass['room'], '');
        expect(schoolClass['class_name'], '');
        expect(schoolClass['current_year'], '');

        for (final field in <String>[
          'registration_no',
          'father_name',
          'employee_code',
          'designation',
          'section',
          'room',
        ]) {
          expect(
            <String, dynamic>{...student, ...teacher, ...schoolClass}[field],
            isNotNull,
            reason: field,
          );
        }
      },
    );

    test('composite mark-synced updates target natural keys', () async {
      final now = DateTime.utc(2026, 2, 1).toIso8601String();
      await db.insert('user_roles', {
        'id': 'local-role-id',
        'user_id': 'user-mark',
        'role_id': 'role-mark',
        'institute_id': 'inst-1',
        'assigned_at': now,
        'updated_at': now,
        'sync_status': 'PENDING',
        'is_deleted': 0,
        'is_synced': 0,
      });
      await SyncService.instance.markSyncedForTesting('user_roles', {
        'user_id': 'user-mark',
        'role_id': 'role-mark',
        'updated_at': now,
      });
      final roleRow = (await db.query(
        'user_roles',
        where: 'user_id = ? AND role_id = ?',
        whereArgs: ['user-mark', 'role-mark'],
      )).single;
      expect(roleRow['sync_status'], 'SYNCED');
      expect(roleRow['is_synced'], 1);

      await db.insert('user_departments', {
        'id': 'local-dept-id',
        'user_id': 'user-mark',
        'department_id': 'department-mark',
        'created_at': now,
        'sync_status': 'PENDING',
        'is_deleted': 0,
      });
      await SyncService.instance.markSyncedForTesting('user_departments', {
        'user_id': 'user-mark',
        'department_id': 'department-mark',
      });
      final departmentRow = (await db.query(
        'user_departments',
        where: 'user_id = ? AND department_id = ?',
        whereArgs: ['user-mark', 'department-mark'],
      )).single;
      expect(departmentRow['sync_status'], 'SYNCED');

      await db.insert('user_departments', {
        'id': 'local-pending-dept-id',
        'user_id': 'user-pending',
        'department_id': 'department-pending',
        'created_at': now,
        'sync_status': 'PENDING',
        'is_deleted': 0,
      });
      await SyncService.instance.enqueueUnsyncedRows();
      final queuedDepartment =
          (await SyncQueueRepository(
            dbHelper: dbHelper,
          ).getPendingItems()).firstWhere(
            (item) =>
                item.entityType == 'user_departments' &&
                item.entityId == 'user-pending:department-pending',
          );
      expect(queuedDepartment.payload.containsKey('id'), isFalse);
      expect(queuedDepartment.payload['user_id'], 'user-pending');
    });

    test('user pull preserves local password fields', () async {
      await db.insert('users', {
        'id': 'user-pull',
        'username': 'pull-user',
        'password_hash': 'local-hash',
        'display_name': 'Local Name',
        'email': 'local@example.test',
        'role': 'teacher',
        'created_at': '2026-01-01T00:00:00.000Z',
        'updated_at': '2026-01-01T00:00:00.000Z',
        'sync_status': 'SYNCED',
        'is_deleted': 0,
        'is_default_password': 1,
      });

      await SyncService.instance.applyRemoteRow(db, 'users', {
        'id': 'user-pull',
        'username': 'pull-user',
        'display_name': 'Remote Name',
        'email': 'remote@example.test',
        'role': 'teacher',
        'created_at': '2026-01-01T00:00:00.000Z',
        'updated_at': '2026-01-02T00:00:00.000Z',
        'is_deleted': false,
        'is_suspended': false,
      });

      final pulled = (await db.query(
        'users',
        where: 'id = ?',
        whereArgs: ['user-pull'],
      )).single;
      expect(pulled['password_hash'], 'local-hash');
      expect(pulled['is_default_password'], 1);
      expect(pulled['display_name'], 'Remote Name');
    });

    test('pull reactivates a soft-deleted composite user role', () async {
      await db.insert('user_roles', {
        'id': 'old-local-id',
        'user_id': 'user-reactivate',
        'role_id': 'role-reactivate',
        'institute_id': 'inst-1',
        'assigned_at': '2020-01-01T00:00:00.000Z',
        'assigned_by': 'local-admin',
        'updated_at': '2020-01-01T00:00:00.000Z',
        'sync_status': 'SYNCED',
        'is_deleted': 1,
        'is_synced': 1,
      });

      await SyncService.instance.applyRemoteRow(db, 'user_roles', {
        'user_id': 'user-reactivate',
        'role_id': 'role-reactivate',
        'institute_id': 'inst-1',
        'is_deleted': false,
        'updated_at': '2026-02-01T00:00:00.000Z',
      });

      final rows = await db.query(
        'user_roles',
        where: 'user_id = ? AND role_id = ?',
        whereArgs: ['user-reactivate', 'role-reactivate'],
      );
      expect(rows, hasLength(1));
      expect(rows.single['is_deleted'], 0);
      expect(rows.single['sync_status'], 'SYNCED');
      expect(rows.single['assigned_at'], '2020-01-01T00:00:00.000Z');
      expect(rows.single['assigned_by'], 'local-admin');
    });

    test('a 23503 user-role push failure leaves retry pending and does not stop later rows', () async {
      final queue = SyncQueueRepository(dbHelper: dbHelper);
      await queue.enqueue(
        entityType: 'user_roles',
        entityId: 'missing-user:role-1',
        operation: SyncOperation.update,
        payload: {'user_id': 'missing-user', 'role_id': 'role-1'},
      );
      await queue.enqueue(
        entityType: 'roles',
        entityId: 'role-2',
        operation: SyncOperation.update,
        payload: {'id': 'role-2'},
      );
      final sent = <String>[];

      await SyncService.instance.drainQueueForTesting((item) async {
        if (item.entityType == 'user_roles') {
          throw const PostgrestException(
            message: 'insert or update violates foreign key constraint',
            code: '23503',
          );
        }
        sent.add(item.entityId);
      });

      expect(sent, ['role-2']);
      expect(await queue.getPendingCount(), 1);
      expect(await queue.getQuarantinedCount(), 0);
    });

    test('a 23503 FK error retries up to maxForeignKeyRetries then quarantines with diagnostic message', () async {
      final queue = SyncQueueRepository(dbHelper: dbHelper);
      await queue.enqueue(
        entityType: 'user_roles',
        entityId: 'orphan-user:role-1',
        operation: SyncOperation.update,
        payload: {'user_id': 'orphan-user', 'role_id': 'role-1'},
      );
      final initialItem = (await queue.getPendingItems()).single;

      // Attempts 1 .. maxForeignKeyRetries - 1 should stay PENDING with backoff.
      for (var attempt = 1; attempt < SyncService.maxForeignKeyRetries; attempt++) {
        // Clear next_retry_at so the next drain cycle picks the item up.
        await db.update(
          'sync_queue',
          {'next_retry_at': null},
          where: 'id = ?',
          whereArgs: [initialItem.id],
        );
        await SyncService.instance.drainQueueForTesting((item) async {
          throw const PostgrestException(
            message: 'violates foreign key constraint user_roles_user_id_fkey',
            code: '23503',
          );
        });
        final after = await queue.getItem(initialItem.id);
        expect(after!.status, SyncStatus.pending, reason: 'attempt $attempt');
        expect(after.retryCount, attempt);
        expect(after.nextRetryAt, isNotNull);
        expect(after.lastError, contains('23503'));
      }

      // Final attempt hits the retry cap and quarantines cleanly.
      await db.update(
        'sync_queue',
        {'next_retry_at': null},
        where: 'id = ?',
        whereArgs: [initialItem.id],
      );
      await SyncService.instance.drainQueueForTesting((item) async {
        throw const PostgrestException(
          message: 'violates foreign key constraint user_roles_user_id_fkey',
          code: '23503',
        );
      });

      final quarantined = await queue.getItem(initialItem.id);
      expect(quarantined!.status, SyncStatus.quarantined);
      expect(quarantined.retryCount, SyncService.maxForeignKeyRetries);
      expect(quarantined.nextRetryAt, isNull);
      expect(quarantined.lastError, contains('QUARANTINED 23503 FK mismatch'));
      expect(await queue.getPendingCount(), 0);
      expect(await queue.getQuarantinedCount(), 1);
    });

    test('enqueueUnsyncedRows skips entities already quarantined in sync_queue', () async {
      final now = DateTime.utc(2026, 2, 1).toIso8601String();
      await db.insert('user_roles', {
        'id': 'local-quarantined-ur',
        'user_id': 'orphan-user-q',
        'role_id': 'role-q',
        'institute_id': 'inst-1',
        'assigned_at': now,
        'updated_at': now,
        'sync_status': 'PENDING',
        'is_deleted': 0,
        'is_synced': 0,
      });

      final queue = SyncQueueRepository(dbHelper: dbHelper);
      await queue.enqueue(
        entityType: 'user_roles',
        entityId: 'orphan-user-q:role-q',
        operation: SyncOperation.update,
        payload: {'user_id': 'orphan-user-q', 'role_id': 'role-q'},
      );
      final item = (await queue.getPendingItems()).single;
      await queue.markFailed(
        item.id,
        'QUARANTINED 23503 FK mismatch',
        permanent: true,
      );

      await SyncService.instance.enqueueUnsyncedRows();

      final pending = await queue.getPendingItems();
      expect(
        pending.any(
          (i) =>
              i.entityType == 'user_roles' &&
              i.entityId == 'orphan-user-q:role-q',
        ),
        isFalse,
      );
      expect(await queue.getQuarantinedCount(), 1);
    });

    test('drainQueue pushes parent tables before user_roles, user_departments, and parents', () async {
      final queue = SyncQueueRepository(dbHelper: dbHelper);
      // Enqueue dependents first to prove sorting enforces parent-first order.
      await queue.enqueue(
        entityType: 'parents',
        entityId: 'parent-link-order',
        operation: SyncOperation.update,
        payload: {'id': 'parent-link-order'},
      );
      await queue.enqueue(
        entityType: 'user_departments',
        entityId: 'u-order:d-order',
        operation: SyncOperation.update,
        payload: {'user_id': 'u-order', 'department_id': 'd-order'},
      );
      await queue.enqueue(
        entityType: 'user_roles',
        entityId: 'u-order:r-order',
        operation: SyncOperation.update,
        payload: {'user_id': 'u-order', 'role_id': 'r-order'},
      );
      await queue.enqueue(
        entityType: 'students',
        entityId: 's-order',
        operation: SyncOperation.update,
        payload: {'id': 's-order'},
      );
      await queue.enqueue(
        entityType: 'users',
        entityId: 'u-order',
        operation: SyncOperation.update,
        payload: {'id': 'u-order'},
      );

      final order = <String>[];
      await SyncService.instance.drainQueueForTesting((item) async {
        order.add(item.entityType);
      });

      expect(order, [
        'users',
        'user_roles',
        'user_departments',
        'students',
        'parents',
      ]);
      expect(
        SyncService.pushTableOrderForTesting.indexOf('users'),
        lessThan(SyncService.pushTableOrderForTesting.indexOf('user_roles')),
      );
      expect(
        SyncService.pushTableOrderForTesting.indexOf('users'),
        lessThan(
          SyncService.pushTableOrderForTesting.indexOf('user_departments'),
        ),
      );
      expect(
        SyncService.pushTableOrderForTesting.indexOf('students'),
        lessThan(SyncService.pushTableOrderForTesting.indexOf('parents')),
      );
    });
  });
}
