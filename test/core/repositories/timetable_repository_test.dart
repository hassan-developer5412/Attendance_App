import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/database/migrations/fresh_database_creator.dart';
import 'package:attendance_app/core/models/role.dart';
import 'package:attendance_app/core/models/timetable_slot.dart';
import 'package:attendance_app/core/repositories/timetable_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/utils/uuid_utils.dart';

void main() {
  late Database db;
  late DatabaseHelper dbHelper;
  late TimetableRepository repository;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    await FreshDatabaseCreator.createAndSeed(db);
    dbHelper = DatabaseHelper.forTesting(db);
    repository = TimetableRepository(dbHelper: dbHelper);

    PermissionService.instance.reset();
    final adminRole = Role(
      id: 'r_admin',
      name: 'Administrator',
      code: 'admin',
      isInstituteWide: true,
    );
    PermissionService.instance.loadRoles([adminRole]);
    PermissionService.instance.assignRoleToUser('u_admin', adminRole.id);
    PermissionService.instance.currentUserId = 'u_admin';
  });

  tearDown(() async {
    PermissionService.instance.reset();
    await db.close();
  });

  group('TimetableRepository Conflict Detection', () {
    test('insert saves slot when there is no conflict', () async {
      final slot = TimetableSlot(
        id: 'slot_1',
        instituteId: AppConstants.defaultInstituteId,
        classId: 'class_cit_1',
        subjectId: 'sub_math',
        teacherId: 'teacher_t1',
        roomName: 'Room 101',
        dayOfWeek: 1, // Monday
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      );

      final inserted = await repository.insert(slot);
      expect(inserted.id, 'slot_1');

      final loaded = await repository.getById('slot_1');
      expect(loaded, isNotNull);
      expect(loaded!.roomName, 'Room 101');
    });

    test('insert throws TimetableConflictException when teacher is already booked', () async {
      await repository.insert(TimetableSlot(
        id: 'slot_1',
        instituteId: AppConstants.defaultInstituteId,
        classId: 'class_cit_1',
        subjectId: 'sub_math',
        teacherId: 'teacher_t1',
        roomName: 'Room 101',
        dayOfWeek: 1,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      ));

      // Attempt booking same teacher on Monday Period 1 for different class & room
      final conflictingSlot = TimetableSlot(
        id: 'slot_2',
        instituteId: AppConstants.defaultInstituteId,
        classId: 'class_cit_2',
        subjectId: 'sub_physics',
        teacherId: 'teacher_t1',
        roomName: 'Room 102',
        dayOfWeek: 1,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      );

      expect(
        () => repository.insert(conflictingSlot),
        throwsA(isA<TimetableConflictException>().having(
          (e) => e.message,
          'message',
          contains('Teacher is already booked for Monday period 1'),
        )),
      );
    });

    test('insert throws TimetableConflictException when class is already booked', () async {
      await repository.insert(TimetableSlot(
        id: 'slot_1',
        instituteId: AppConstants.defaultInstituteId,
        classId: 'class_cit_1',
        subjectId: 'sub_math',
        teacherId: 'teacher_t1',
        roomName: 'Room 101',
        dayOfWeek: 1,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      ));

      // Attempt booking same class on Monday Period 1 with different teacher & room
      final conflictingSlot = TimetableSlot(
        id: 'slot_2',
        instituteId: AppConstants.defaultInstituteId,
        classId: 'class_cit_1',
        subjectId: 'sub_chemistry',
        teacherId: 'teacher_t2',
        roomName: 'Room 105',
        dayOfWeek: 1,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      );

      expect(
        () => repository.insert(conflictingSlot),
        throwsA(isA<TimetableConflictException>().having(
          (e) => e.message,
          'message',
          contains('Class is already scheduled for Monday period 1'),
        )),
      );
    });

    test('insert throws TimetableConflictException when room is already booked (case-insensitive)', () async {
      await repository.insert(TimetableSlot(
        id: 'slot_1',
        instituteId: AppConstants.defaultInstituteId,
        classId: 'class_cit_1',
        subjectId: 'sub_math',
        teacherId: 'teacher_t1',
        roomName: 'Lab A',
        dayOfWeek: 2, // Tuesday
        periodSlot: 3,
        startTime: '11:00',
        endTime: '11:50',
      ));

      // Attempt booking same room with different casing ('lab a') on Tuesday Period 3
      final conflictingSlot = TimetableSlot(
        id: 'slot_2',
        instituteId: AppConstants.defaultInstituteId,
        classId: 'class_lt_1',
        subjectId: 'sub_leather',
        teacherId: 'teacher_t2',
        roomName: 'LAB A',
        dayOfWeek: 2,
        periodSlot: 3,
        startTime: '11:00',
        endTime: '11:50',
      );

      expect(
        () => repository.insert(conflictingSlot),
        throwsA(isA<TimetableConflictException>().having(
          (e) => e.message,
          'message',
          contains('Room "LAB A" is already booked for Tuesday period 3'),
        )),
      );
    });

    test('insert allows two slots with empty roomName on same day and period', () async {
      await repository.insert(TimetableSlot(
        id: 'slot_empty_1',
        instituteId: AppConstants.defaultInstituteId,
        classId: 'class_cit_1',
        subjectId: 'sub_math',
        teacherId: 'teacher_t1',
        roomName: '',
        dayOfWeek: 2, // Tuesday
        periodSlot: 4,
        startTime: '12:00',
        endTime: '12:50',
      ));

      final second = await repository.insert(TimetableSlot(
        id: 'slot_empty_2',
        instituteId: AppConstants.defaultInstituteId,
        classId: 'class_lt_1',
        subjectId: 'sub_leather',
        teacherId: 'teacher_t2',
        roomName: '',
        dayOfWeek: 2, // Tuesday
        periodSlot: 4,
        startTime: '12:00',
        endTime: '12:50',
      ));

      expect(second.id, 'slot_empty_2');
      final all = await repository.getAll();
      expect(all.length, 2);
    });

    test('update allows editing self without self-conflict', () async {
      final slot = await repository.insert(TimetableSlot(
        id: 'slot_1',
        instituteId: AppConstants.defaultInstituteId,
        classId: 'class_cit_1',
        subjectId: 'sub_math',
        teacherId: 'teacher_t1',
        roomName: 'Room 101',
        dayOfWeek: 3, // Wednesday
        periodSlot: 2,
        startTime: '10:00',
        endTime: '10:50',
      ));

      final updated = slot.copyWith(roomName: 'Room 101-B');
      await repository.update(updated);

      final reloaded = await repository.getById('slot_1');
      expect(reloaded?.roomName, 'Room 101-B');
    });

    test('update throws TimetableConflictException when moving to another booked slot', () async {
      await repository.insert(TimetableSlot(
        id: 'slot_1',
        instituteId: AppConstants.defaultInstituteId,
        classId: 'class_cit_1',
        subjectId: 'sub_math',
        teacherId: 'teacher_t1',
        roomName: 'Room 101',
        dayOfWeek: 4, // Thursday
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      ));

      final slot2 = await repository.insert(TimetableSlot(
        id: 'slot_2',
        instituteId: AppConstants.defaultInstituteId,
        classId: 'class_cit_2',
        subjectId: 'sub_physics',
        teacherId: 'teacher_t2',
        roomName: 'Room 102',
        dayOfWeek: 4,
        periodSlot: 2,
        startTime: '10:00',
        endTime: '10:50',
      ));

      final movingToRoomConflict = slot2.copyWith(
        periodSlot: 1,
        roomName: 'Room 101',
      );

      expect(
        () => repository.update(movingToRoomConflict),
        throwsA(isA<TimetableConflictException>()),
      );
    });

    test('softDelete frees up the time slot for future bookings', () async {
      final slot = await repository.insert(TimetableSlot(
        id: 'slot_1',
        instituteId: AppConstants.defaultInstituteId,
        classId: 'class_cit_1',
        subjectId: 'sub_math',
        teacherId: 'teacher_t1',
        roomName: 'Room 101',
        dayOfWeek: 5, // Friday
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      ));

      await repository.softDelete(slot.id);

      final newSlot = await repository.insert(TimetableSlot(
        id: 'slot_2',
        instituteId: AppConstants.defaultInstituteId,
        classId: 'class_cit_1',
        subjectId: 'sub_math',
        teacherId: 'teacher_t1',
        roomName: 'Room 101',
        dayOfWeek: 5,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      ));

      expect(newSlot.id, 'slot_2');
      final all = await repository.getAll();
      expect(all.length, 1);
      expect(all.first.id, 'slot_2');
    });
  });

  group('TimetableRepository Session-scoped Conflict Detection', () {
    // Deterministic ids mirror `MigrationHelpers.seedDepartments` /
    // `seedAcademicSessions` in the fresh database creator.
    late String deptCit;
    late String deptLt;
    late String classCit;
    late String classLt;

    setUp(() async {
      deptCit = UuidUtils.deterministic('departments', 'DAE-CIT');
      deptLt = UuidUtils.deterministic('departments', 'DAE-LT');
      classCit = 'class_cit_1';
      classLt = 'class_lt_1';
      final now = DateTime.now().toUtc().toIso8601String();
      for (final entry in <Map<String, String>>{
        {'id': classCit, 'department_id': deptCit},
        {'id': classLt, 'department_id': deptLt},
      }) {
        await db.insert('classes', {
          ...entry,
          'name': entry['id']!,
          'section': 'A',
          'room': 'R1',
          'class_name': '',
          'current_year': '1st Year',
          'academic_session_id': null,
          'created_at': now,
          'updated_at': now,
          'sync_status': 'SYNCED',
          'is_deleted': 0,
          'is_synced': 0,
          'institute_id': AppConstants.defaultInstituteId,
        });
      }
    });

    TimetableSlot slotTemplate({
      required String id,
      String? academicSessionId,
      required String classId,
      String teacherId = 'teacher_t1',
      String roomName = 'Room 101',
    }) =>
        TimetableSlot(
          id: id,
          instituteId: AppConstants.defaultInstituteId,
          academicSessionId: academicSessionId,
          classId: classId,
          subjectId: 'sub_math',
          teacherId: teacherId,
          roomName: roomName,
          dayOfWeek: 1, // Monday
          periodSlot: 1,
          startTime: '09:00',
          endTime: '09:50',
        );

    test('insert allows the same day+period in a different academic session', () async {
      final sessionA = UuidUtils.deterministic('academic_sessions', '2025-26');
      final sessionB = UuidUtils.deterministic('academic_sessions', '2026-27');

      await repository.insert(slotTemplate(id: 'slot_a', academicSessionId: sessionA, classId: classCit));
      // Same teacher/class/room/day/period but a different session: no conflict.
      await repository.insert(slotTemplate(id: 'slot_b', academicSessionId: sessionB, classId: classCit));

      final all = await repository.getAll();
      expect(all.length, 2);
    });

    test('insert conflicts two NULL-session (legacy) slots on the same day+period', () async {
      await repository.insert(slotTemplate(id: 'slot_null_1', academicSessionId: null, classId: classCit));

      expect(
        () => repository.insert(slotTemplate(
          id: 'slot_null_2',
          academicSessionId: null,
          classId: classCit,
          teacherId: 'teacher_t2',
          roomName: 'Room 102',
        )),
        throwsA(isA<TimetableConflictException>()),
      );
    });

    test('insert does not conflict a NULL-session slot with a real session slot', () async {
      final sessionA = UuidUtils.deterministic('academic_sessions', '2025-26');

      await repository.insert(slotTemplate(id: 'slot_session', academicSessionId: sessionA, classId: classCit));
      // Legacy unversioned slot on the same day+period: different session scope.
      await repository.insert(slotTemplate(id: 'slot_null', academicSessionId: null, classId: classCit));

      final all = await repository.getAll();
      expect(all.length, 2);
    });
  });

  group('TimetableRepository Overlapping Time Conflict Detection', () {
    test('insert throws when times overlap on the same day despite different periods', () async {
      await repository.insert(TimetableSlot(
        id: 'slot_1',
        instituteId: AppConstants.defaultInstituteId,
        classId: 'class_cit_1',
        subjectId: 'sub_math',
        teacherId: 'teacher_t1',
        roomName: 'Room 101',
        dayOfWeek: 1,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      ));

      // Period 2, but 09:30-10:20 overlaps 09:00-09:50 (startB < endA && startA < endB).
      expect(
        () => repository.insert(TimetableSlot(
          id: 'slot_2',
          instituteId: AppConstants.defaultInstituteId,
          classId: 'class_cit_2',
          subjectId: 'sub_physics',
          teacherId: 'teacher_t1',
          roomName: 'Room 102',
          dayOfWeek: 1,
          periodSlot: 2,
          startTime: '09:30',
          endTime: '10:20',
        )),
        throwsA(isA<TimetableConflictException>()),
      );
    });

    test('insert allows adjacent non-overlapping times in different periods', () async {
      await repository.insert(TimetableSlot(
        id: 'slot_1',
        instituteId: AppConstants.defaultInstituteId,
        classId: 'class_cit_1',
        subjectId: 'sub_math',
        teacherId: 'teacher_t1',
        roomName: 'Room 101',
        dayOfWeek: 1,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      ));

      await repository.insert(TimetableSlot(
        id: 'slot_2',
        instituteId: AppConstants.defaultInstituteId,
        classId: 'class_cit_2',
        subjectId: 'sub_physics',
        teacherId: 'teacher_t1',
        roomName: 'Room 102',
        dayOfWeek: 1,
        periodSlot: 2,
        startTime: '10:00',
        endTime: '10:50',
      ));

      expect((await repository.getAll()).length, 2);
    });

    test('update throws when retiming a slot into an overlapping booked slot', () async {
      await repository.insert(TimetableSlot(
        id: 'slot_1',
        instituteId: AppConstants.defaultInstituteId,
        classId: 'class_cit_1',
        subjectId: 'sub_math',
        teacherId: 'teacher_t1',
        roomName: 'Room 101',
        dayOfWeek: 3, // Wednesday
        periodSlot: 1,
        startTime: '10:00',
        endTime: '10:50',
      ));
      final slot2 = await repository.insert(TimetableSlot(
        id: 'slot_2',
        instituteId: AppConstants.defaultInstituteId,
        classId: 'class_cit_2',
        subjectId: 'sub_physics',
        teacherId: 'teacher_t2',
        roomName: 'Room 102',
        dayOfWeek: 3,
        periodSlot: 2,
        startTime: '10:30',
        endTime: '11:20',
      ));

      // slot_2 retimed to 09:30-10:30 overlaps slot_1 (10:00-10:50) despite a
      // different period slot, and now shares the teacher → conflict.
      expect(
        () => repository.update(slot2.copyWith(teacherId: 'teacher_t1', startTime: '09:30', endTime: '10:30')),
        throwsA(isA<TimetableConflictException>()),
      );
    });

    test('overlap alone without shared teacher/class/room is not a conflict', () async {
      await repository.insert(TimetableSlot(
        id: 'slot_1',
        instituteId: AppConstants.defaultInstituteId,
        classId: 'class_cit_1',
        subjectId: 'sub_math',
        teacherId: 'teacher_t1',
        roomName: 'Room 101',
        dayOfWeek: 4, // Thursday
        periodSlot: 1,
        startTime: '10:00',
        endTime: '10:50',
      ));

      // Different teacher, class and room: overlapping time only → allowed.
      await repository.insert(TimetableSlot(
        id: 'slot_2',
        instituteId: AppConstants.defaultInstituteId,
        classId: 'class_cit_2',
        subjectId: 'sub_physics',
        teacherId: 'teacher_t2',
        roomName: 'Room 102',
        dayOfWeek: 4,
        periodSlot: 2,
        startTime: '10:30',
        endTime: '11:20',
      ));

      expect((await repository.getAll()).length, 2);
    });
  });

  group('TimetableRepository Department-scoped Permission', () {
    late String deptCit;
    late String deptLt;
    late String classCit;
    late String classLt;

    setUp(() async {
      deptCit = UuidUtils.deterministic('departments', 'DAE-CIT');
      deptLt = UuidUtils.deterministic('departments', 'DAE-LT');
      classCit = 'class_cit_1';
      classLt = 'class_lt_1';
      final now = DateTime.now().toUtc().toIso8601String();
      for (final entry in <Map<String, String>>{
        {'id': classCit, 'department_id': deptCit},
        {'id': classLt, 'department_id': deptLt},
      }) {
        await db.insert('classes', {
          ...entry,
          'name': entry['id']!,
          'section': 'A',
          'room': 'R1',
          'class_name': '',
          'current_year': '1st Year',
          'academic_session_id': null,
          'created_at': now,
          'updated_at': now,
          'sync_status': 'SYNCED',
          'is_deleted': 0,
          'is_synced': 0,
          'institute_id': AppConstants.defaultInstituteId,
        });
      }
    });

    test('institute-wide admin can insert slots in any department', () async {
      // `u_admin` (institute-wide) is the current user from the outer setUp.
      await repository.insert(TimetableSlot(
        id: 'slot_cit',
        instituteId: AppConstants.defaultInstituteId,
        classId: 'class_cit_1',
        subjectId: 'sub_math',
        teacherId: 'teacher_t1',
        roomName: 'Room 101',
        dayOfWeek: 1,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      ));
      await repository.insert(TimetableSlot(
        id: 'slot_lt',
        instituteId: AppConstants.defaultInstituteId,
        classId: 'class_lt_1',
        subjectId: 'sub_leather',
        teacherId: 'teacher_t2',
        roomName: 'Room 102',
        dayOfWeek: 1,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      ));

      expect((await repository.getAll()).length, 2);
    });

    test('department-scoped HOD can insert only into an assigned department', () async {
      PermissionService.instance.reset();
      final hodRole = Role(
        id: 'r_hod_cit',
        name: 'Head of CIT',
        code: 'hod',
        isInstituteWide: false,
      );
      PermissionService.instance.loadRoles([hodRole]);
      PermissionService.instance.grantPermissionToRole(hodRole.id, PermissionCodes.timetableManage);
      PermissionService.instance.assignRoleToUser('u_hod', hodRole.id);
      PermissionService.instance.setUserDepartments('u_hod', [deptCit]);
      PermissionService.instance.currentUserId = 'u_hod';

      // Assigned department: allowed.
      await repository.insert(TimetableSlot(
        id: 'slot_cit',
        instituteId: AppConstants.defaultInstituteId,
        classId: 'class_cit_1',
        subjectId: 'sub_math',
        teacherId: 'teacher_t1',
        roomName: 'Room 101',
        dayOfWeek: 1,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      ));

      // Another department: denied.
      expect(
        () => repository.insert(TimetableSlot(
          id: 'slot_lt',
          instituteId: AppConstants.defaultInstituteId,
          classId: 'class_lt_1',
          subjectId: 'sub_leather',
          teacherId: 'teacher_t2',
          roomName: 'Room 102',
          dayOfWeek: 1,
          periodSlot: 1,
          startTime: '09:00',
          endTime: '09:50',
        )),
        throwsA(isA<PermissionDeniedException>()),
      );
    });

    test('HOD cannot move a slot to another department on update', () async {
      // Admin inserts a slot in CIT first.
      final slot1 = await repository.insert(TimetableSlot(
        id: 'slot_1',
        instituteId: AppConstants.defaultInstituteId,
        classId: 'class_cit_1',
        subjectId: 'sub_math',
        teacherId: 'teacher_t1',
        roomName: 'Room 101',
        dayOfWeek: 2, // Tuesday
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      ));

      PermissionService.instance.reset();
      final hodRole = Role(
        id: 'r_hod_cit',
        name: 'Head of CIT',
        code: 'hod',
        isInstituteWide: false,
      );
      PermissionService.instance.loadRoles([hodRole]);
      PermissionService.instance.grantPermissionToRole(hodRole.id, PermissionCodes.timetableManage);
      PermissionService.instance.assignRoleToUser('u_hod', hodRole.id);
      PermissionService.instance.setUserDepartments('u_hod', [deptCit]);
      PermissionService.instance.currentUserId = 'u_hod';

      // Same-department update is fine.
      await repository.update(slot1.copyWith(roomName: 'Room 101-B'));

      // Moving the slot to a class in LT is denied (both departments checked).
      expect(
        () => repository.update(slot1.copyWith(classId: 'class_lt_1')),
        throwsA(isA<PermissionDeniedException>()),
      );
      // The slot must remain untouched.
      expect((await repository.getById('slot_1'))?.roomName, 'Room 101-B');
    });

    test('department-scoped HOD cannot soft-delete another department\'s slot', () async {
      await repository.insert(TimetableSlot(
        id: 'slot_lt',
        instituteId: AppConstants.defaultInstituteId,
        classId: 'class_lt_1',
        subjectId: 'sub_leather',
        teacherId: 'teacher_t2',
        roomName: 'Room 102',
        dayOfWeek: 1,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      ));

      PermissionService.instance.reset();
      final hodRole = Role(
        id: 'r_hod_cit',
        name: 'Head of CIT',
        code: 'hod',
        isInstituteWide: false,
      );
      PermissionService.instance.loadRoles([hodRole]);
      PermissionService.instance.grantPermissionToRole(hodRole.id, PermissionCodes.timetableManage);
      PermissionService.instance.assignRoleToUser('u_hod', hodRole.id);
      PermissionService.instance.setUserDepartments('u_hod', [deptCit]);
      PermissionService.instance.currentUserId = 'u_hod';

      expect(
        () => repository.softDelete('slot_lt'),
        throwsA(isA<PermissionDeniedException>()),
      );
      expect((await repository.getById('slot_lt'))?.isDeleted, isFalse);
    });
  });
}
