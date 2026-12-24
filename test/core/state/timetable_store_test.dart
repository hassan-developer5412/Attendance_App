import 'package:flutter_test/flutter_test.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/models/timetable_slot.dart';
import 'package:attendance_app/core/repositories/timetable_repository.dart';
import 'package:attendance_app/core/state/timetable_store.dart';

class _FakeTimetableRepository extends TimetableRepository {
  _FakeTimetableRepository() : super();

  final List<TimetableSlot> _data = [];

  @override
  Future<List<TimetableSlot>> getAll() async {
    return _data.where((s) => !s.isDeleted).toList();
  }

  @override
  Future<TimetableSlot> insert(TimetableSlot slot) async {
    _data.add(slot);
    return slot;
  }

  @override
  Future<void> update(TimetableSlot slot) async {
    final idx = _data.indexWhere((s) => s.id == slot.id);
    if (idx >= 0) _data[idx] = slot;
  }

  @override
  Future<void> softDelete(String id) async {
    final idx = _data.indexWhere((s) => s.id == id);
    if (idx >= 0) _data[idx] = _data[idx].copyWith(isDeleted: true);
  }
}

void main() {
  late _FakeTimetableRepository fakeRepo;
  late TimetableStore store;

  setUp(() async {
    fakeRepo = _FakeTimetableRepository();
    store = TimetableStore(repository: fakeRepo);
    await store.init();
  });

  group('TimetableStore - getCurrentOrNextSlotForTeacher', () {
    test('returns null when teacher has no slots', () {
      final slot = store.getCurrentOrNextSlotForTeacher(
        'teacher_1',
        now: DateTime(2026, 11, 18, 10, 0), // Wednesday 10:00 AM
      );
      expect(slot, isNull);
    });

    test('returns active running slot today when end_time > current time', () async {
      // Wednesday is weekday 3. Slot from 09:00 to 09:50.
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's1',
        teacherId: 'teacher_1',
        roomName: 'Room 4',
        dayOfWeek: 3,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      );

      // Wednesday at 09:30 (class currently in progress)
      final slot = store.getCurrentOrNextSlotForTeacher(
        'teacher_1',
        now: DateTime(2026, 11, 18, 9, 30), // Wednesday 9:30 AM
      );

      expect(slot, isNotNull);
      expect(slot!.periodSlot, 1);
      expect(slot.roomName, 'Room 4');
    });

    test('returns upcoming slot today when first slot has already ended', () async {
      // Slot 1: Wednesday 09:00 to 09:50
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's1',
        teacherId: 'teacher_1',
        roomName: 'Room 4',
        dayOfWeek: 3,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      );

      // Slot 2: Wednesday 11:00 to 11:50
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c2',
        subjectId: 's2',
        teacherId: 'teacher_1',
        roomName: 'Lab 2',
        dayOfWeek: 3,
        periodSlot: 3,
        startTime: '11:00',
        endTime: '11:50',
        isLab: true,
      );

      // Wednesday at 10:15 (slot 1 ended, slot 2 upcoming)
      final slot = store.getCurrentOrNextSlotForTeacher(
        'teacher_1',
        now: DateTime(2026, 11, 18, 10, 15),
      );

      expect(slot, isNotNull);
      expect(slot!.periodSlot, 3);
      expect(slot.roomName, 'Lab 2');
      expect(slot.isLab, isTrue);
    });

    test('falls back to earliest slot on the next scheduled weekday when today classes ended', () async {
      // Slot on Wednesday 09:00-09:50
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's1',
        teacherId: 'teacher_1',
        roomName: 'Room 4',
        dayOfWeek: 3, // Wednesday
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      );

      // Slot on Friday 10:00-10:50 (Period 2)
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's2',
        teacherId: 'teacher_1',
        roomName: 'Room 10',
        dayOfWeek: 5, // Friday
        periodSlot: 2,
        startTime: '10:00',
        endTime: '10:50',
      );

      // Wednesday at 17:00 (5:00 PM) - today's classes ended. Next scheduled day is Friday!
      final slot = store.getCurrentOrNextSlotForTeacher(
        'teacher_1',
        now: DateTime(2026, 11, 18, 17, 0),
      );

      expect(slot, isNotNull);
      expect(slot!.dayOfWeek, 5); // Friday
      expect(slot.periodSlot, 2);
      expect(slot.roomName, 'Room 10');
    });

    test('wraps across weekend to Monday when now is Saturday evening', () async {
      // Slot on Monday 09:00
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's1',
        teacherId: 'teacher_1',
        roomName: 'Room 1',
        dayOfWeek: 1, // Monday
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      );

      // Saturday at 20:00 (8:00 PM) - Saturday is 2026-11-21
      final slot = store.getCurrentOrNextSlotForTeacher(
        'teacher_1',
        now: DateTime(2026, 11, 21, 20, 0),
      );

      expect(slot, isNotNull);
      expect(slot!.dayOfWeek, 1); // Monday
      expect(slot.roomName, 'Room 1');
    });

    test('getCurrentOrNextSlotForTeacher scopes to academic session', () async {
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        academicSessionId: 's1',
        classId: 'c1',
        subjectId: 's1',
        teacherId: 'teacher_1',
        roomName: 'Room 1',
        dayOfWeek: 3,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      );
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        academicSessionId: 's2',
        classId: 'c1',
        subjectId: 's2',
        teacherId: 'teacher_1',
        roomName: 'Room 2',
        dayOfWeek: 3,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      );

      final slot = store.getCurrentOrNextSlotForTeacher(
        'teacher_1',
        now: DateTime(2026, 11, 18, 9, 30),
        academicSessionId: 's2',
      );
      expect(slot, isNotNull);
      expect(slot!.roomName, 'Room 2');
    });
  });

  group('TimetableStore - CRUD and Query Filters', () {
    test('addSlot, updateSlot, deleteSlot update in-memory slots', () async {
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c_alpha',
        subjectId: 's_alpha',
        teacherId: 't_alpha',
        roomName: 'Room 101',
        dayOfWeek: 1,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      );

      expect(store.slots.length, 1);
      final first = store.slots.first;

      await store.updateSlot(first.copyWith(roomName: 'Room 102'));
      expect(store.slots.first.roomName, 'Room 102');

      await store.deleteSlot(first.id);
      expect(store.slots, isEmpty);
    });

    test('slotsForClass and slotsForTeacher filter and sort properly', () async {
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's1',
        teacherId: 't1',
        roomName: 'R1',
        dayOfWeek: 2,
        periodSlot: 2,
        startTime: '10:00',
        endTime: '10:50',
      );

      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's2',
        teacherId: 't2',
        roomName: 'R2',
        dayOfWeek: 1,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      );

      final class1Slots = store.slotsForClass('c1');
      expect(class1Slots.length, 2);
      expect(class1Slots[0].dayOfWeek, 1);
      expect(class1Slots[1].dayOfWeek, 2);

      final t1Slots = store.slotsForTeacher('t1');
      expect(t1Slots.length, 1);
      expect(t1Slots.first.roomName, 'R1');
    });
  });

  group('TimetableStore - Session-scoped Selectors', () {
    test('activeSlots scopes to a session and NULL means legacy-only', () async {
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        academicSessionId: 's1',
        classId: 'c1',
        subjectId: 's1',
        teacherId: 't1',
        roomName: 'Room 1',
        dayOfWeek: 1,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      );
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        academicSessionId: 's2',
        classId: 'c1',
        subjectId: 's1',
        teacherId: 't1',
        roomName: 'Room 2',
        dayOfWeek: 1,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      );
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's1',
        teacherId: 't1',
        roomName: 'Room 3',
        dayOfWeek: 1,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      ); // legacy NULL session

      expect(store.activeSlots().length, 1);
      expect(store.activeSlots().first.roomName, 'Room 3');
      expect(store.activeSlots(academicSessionId: 's1').length, 1);
      expect(store.activeSlots(academicSessionId: 's2').length, 1);
      expect(store.activeSlots(academicSessionId: 'missing').isEmpty, isTrue);
    });

    test('slotsForRoom matches case-insensitively and trims whitespace', () async {
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's1',
        teacherId: 't1',
        roomName: '  Lab B  ',
        dayOfWeek: 2,
        periodSlot: 2,
        startTime: '10:00',
        endTime: '10:50',
      );
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's1',
        teacherId: 't1',
        roomName: 'LAB b',
        dayOfWeek: 1,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      );
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's1',
        teacherId: 't1',
        roomName: 'Room 101',
        dayOfWeek: 1,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      );

      final rooms = store.slotsForRoom('lab b');
      expect(rooms.length, 2);
      expect(rooms[0].dayOfWeek, 1);
      expect(rooms[1].dayOfWeek, 2);
      expect(rooms.every((r) => r.roomName.trim().toLowerCase() == 'lab b'), isTrue);

      final room101 = store.slotsForRoom('Room 101');
      expect(room101.length, 1);
    });

    test('uniqueRooms returns distinct trimmed non-empty sorted names', () async {
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's1',
        teacherId: 't1',
        roomName: 'Room 101',
        dayOfWeek: 1,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
        isLab: false,
      );
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's1',
        teacherId: 't1',
        roomName: '  Lab B ',
        dayOfWeek: 1,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
        isLab: true,
      );
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's1',
        teacherId: 't1',
        roomName: 'Room 101',
        dayOfWeek: 2,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
        isLab: false,
      ); // duplicate

      final rooms = store.uniqueRooms();
      expect(rooms, ['Lab B', 'Room 101']);

      final labs = store.uniqueRooms(labsOnly: true);
      expect(labs, ['Lab B']);
    });

    test('slotsForDepartment filters by class id set', () async {
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's1',
        teacherId: 't1',
        roomName: 'R1',
        dayOfWeek: 2,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      );
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c2',
        subjectId: 's2',
        teacherId: 't2',
        roomName: 'R2',
        dayOfWeek: 1,
        periodSlot: 3,
        startTime: '11:00',
        endTime: '11:50',
      );
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c3',
        subjectId: 's3',
        teacherId: 't3',
        roomName: 'R3',
        dayOfWeek: 1,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      );

      final slots = store.slotsForDepartment({'c1', 'c3'});
      expect(slots.length, 2);
      expect(slots.map((s) => s.classId).toSet(), {'c1', 'c3'});
    });

    test('slotsForDay filters weekday and sorts by period then start time', () async {
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's1',
        teacherId: 't1',
        roomName: 'R1',
        dayOfWeek: 3,
        periodSlot: 2,
        startTime: '10:00',
        endTime: '10:50',
      );
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's2',
        teacherId: 't1',
        roomName: 'R2',
        dayOfWeek: 3,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      );
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c2',
        subjectId: 's3',
        teacherId: 't2',
        roomName: 'R3',
        dayOfWeek: 4,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      ); // different day

      final wednesday = store.slotsForDay(3);
      expect(wednesday.length, 2);
      expect(wednesday[0].periodSlot, 1);
      expect(wednesday[1].periodSlot, 2);
    });
  });

  group('TimetableStore - getCurrentOrNextSlotForClass', () {
    test('returns null when class has no slots', () {
      final occ = store.getCurrentOrNextSlotForClass(
        'c_unknown',
        now: DateTime(2026, 11, 18, 9, 30),
      );
      expect(occ, isNull);
    });

    test('returns the live NOW slot today with isNow true', () async {
      // Wednesday 2026-11-18, slot 09:00-09:50.
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's1',
        teacherId: 't1',
        roomName: 'Room 1',
        dayOfWeek: 3,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      );

      final occ = store.getCurrentOrNextSlotForClass(
        'c1',
        now: DateTime(2026, 11, 18, 9, 30), // Wednesday 09:30
      );
      expect(occ, isNotNull);
      expect(occ!.slot.periodSlot, 1);
      expect(occ.isNow, isTrue);
    });

    test('returns the upcoming slot today with isNow false before it starts', () async {
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's1',
        teacherId: 't1',
        roomName: 'Room 1',
        dayOfWeek: 3,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      );

      final occ = store.getCurrentOrNextSlotForClass(
        'c1',
        now: DateTime(2026, 11, 18, 8, 0), // Wednesday 08:00, before start
      );
      expect(occ, isNotNull);
      expect(occ!.slot.periodSlot, 1);
      expect(occ.isNow, isFalse);
    });

    test('picks the first not-yet-ended slot today sorted by start time', () async {
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's1',
        teacherId: 't1',
        roomName: 'Room 1',
        dayOfWeek: 3,
        periodSlot: 2,
        startTime: '11:00',
        endTime: '11:50',
      );
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's2',
        teacherId: 't1',
        roomName: 'Room 2',
        dayOfWeek: 3,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      );

      // 10:15: slot 1 (09:00-09:50) ended, slot 2 (11:00-11:50) is next.
      final occ = store.getCurrentOrNextSlotForClass(
        'c1',
        now: DateTime(2026, 11, 18, 10, 15),
      );
      expect(occ, isNotNull);
      expect(occ!.slot.periodSlot, 2);
      expect(occ.isNow, isFalse);
    });

    test('rolls over to the next scheduled weekday after hours', () async {
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's1',
        teacherId: 't1',
        roomName: 'Room 4',
        dayOfWeek: 3,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      );
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's2',
        teacherId: 't1',
        roomName: 'Room 10',
        dayOfWeek: 5, // Friday
        periodSlot: 2,
        startTime: '10:00',
        endTime: '10:50',
      );

      final occ = store.getCurrentOrNextSlotForClass(
        'c1',
        now: DateTime(2026, 11, 18, 17, 0), // Wednesday 17:00
      );
      expect(occ, isNotNull);
      expect(occ!.slot.dayOfWeek, 5); // Friday
      expect(occ.slot.periodSlot, 2);
      expect(occ.isNow, isFalse);
    });

    test('wraps across Sunday to Monday', () async {
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's1',
        teacherId: 't1',
        roomName: 'Room 1',
        dayOfWeek: 1, // Monday
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      );

      final occ = store.getCurrentOrNextSlotForClass(
        'c1',
        now: DateTime(2026, 11, 22, 20, 0), // Sunday 20:00
      );
      expect(occ, isNotNull);
      expect(occ!.slot.dayOfWeek, 1); // Monday
      expect(occ.isNow, isFalse);
    });

    test('scopes to the academic session', () async {
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        academicSessionId: 's1',
        classId: 'c1',
        subjectId: 's1',
        teacherId: 't1',
        roomName: 'Room 1',
        dayOfWeek: 3,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      );
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        academicSessionId: 's2',
        classId: 'c1',
        subjectId: 's2',
        teacherId: 't1',
        roomName: 'Room 2',
        dayOfWeek: 3,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      );

      // With a session specified, only that session's slots match.
      final occ = store.getCurrentOrNextSlotForClass(
        'c1',
        now: DateTime(2026, 11, 18, 9, 30),
        academicSessionId: 's2',
      );
      expect(occ, isNotNull);
      expect(occ!.slot.roomName, 'Room 2');

      // Without a session, all sessions are included (backward compatible).
      final any = store.getCurrentOrNextSlotForClass(
        'c1',
        now: DateTime(2026, 11, 18, 9, 30),
      );
      expect(any, isNotNull);
    });
  });

  group('TimetableStore - weeklySummaryForTeacher', () {
    test('returns total periods and lab count for a teacher', () async {
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's1',
        teacherId: 't1',
        roomName: 'Room 1',
        dayOfWeek: 1,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
        isLab: false,
      );
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's2',
        teacherId: 't1',
        roomName: 'Lab 2',
        dayOfWeek: 2,
        periodSlot: 2,
        startTime: '10:00',
        endTime: '10:50',
        isLab: true,
      );
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's3',
        teacherId: 't1',
        roomName: 'Lab 3',
        dayOfWeek: 3,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
        isLab: true,
      );
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's4',
        teacherId: 't2',
        roomName: 'Room 4',
        dayOfWeek: 1,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
        isLab: false,
      ); // other teacher

      final summary = store.weeklySummaryForTeacher('t1');
      expect(summary.totalPeriods, 3);
      expect(summary.labCount, 2);
    });

    test('weeklySummaryForTeacher scopes to academic session', () async {
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        academicSessionId: 's1',
        classId: 'c1',
        subjectId: 's1',
        teacherId: 't1',
        roomName: 'Room 1',
        dayOfWeek: 1,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
        isLab: false,
      );
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        academicSessionId: 's2',
        classId: 'c1',
        subjectId: 's2',
        teacherId: 't1',
        roomName: 'Room 2',
        dayOfWeek: 1,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
        isLab: false,
      );

      expect(store.weeklySummaryForTeacher('t1').totalPeriods, 2);
      expect(store.weeklySummaryForTeacher('t1', academicSessionId: 's1').totalPeriods, 1);
      expect(store.weeklySummaryForTeacher('t1', academicSessionId: 's2').totalPeriods, 1);
    });

    test('weeklySummaryForTeacher excludes soft-deleted slots', () async {
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's1',
        teacherId: 't1',
        roomName: 'Room 1',
        dayOfWeek: 1,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
        isLab: false,
      );
      final slot = store.slotsForTeacher('t1').first;
      await store.deleteSlot(slot.id);

      expect(store.weeklySummaryForTeacher('t1').totalPeriods, 0);
    });
  });

  group('TimetableStore - hasPeriodConflict', () {
    test('detects teacher conflict same day and period', () async {
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's1',
        teacherId: 't1',
        roomName: 'Room 1',
        dayOfWeek: 2,
        periodSlot: 2,
        startTime: '10:00',
        endTime: '10:50',
      );

      expect(
        store.hasPeriodConflict(
          TimetableSlot(
            id: 'x',
            instituteId: AppConstants.defaultInstituteId,
            classId: 'c2',
            subjectId: 's2',
            teacherId: 't1',
            roomName: 'Room 2',
            dayOfWeek: 2,
            periodSlot: 2,
            startTime: '10:00',
            endTime: '10:50',
          ),
        ),
        isTrue,
      );
    });

    test('detects class conflict same day and period', () async {
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's1',
        teacherId: 't1',
        roomName: 'Room 1',
        dayOfWeek: 2,
        periodSlot: 2,
        startTime: '10:00',
        endTime: '10:50',
      );

      expect(
        store.hasPeriodConflict(
          TimetableSlot(
            id: 'x',
            instituteId: AppConstants.defaultInstituteId,
            classId: 'c1',
            subjectId: 's2',
            teacherId: 't2',
            roomName: 'Room 3',
            dayOfWeek: 2,
            periodSlot: 2,
            startTime: '10:00',
            endTime: '10:50',
          ),
        ),
        isTrue,
      );
    });

    test('detects room conflict case-insensitive trimmed', () async {
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's1',
        teacherId: 't1',
        roomName: '  Lab A  ',
        dayOfWeek: 2,
        periodSlot: 2,
        startTime: '10:00',
        endTime: '10:50',
      );

      expect(
        store.hasPeriodConflict(
          TimetableSlot(
            id: 'x',
            instituteId: AppConstants.defaultInstituteId,
            classId: 'c2',
            subjectId: 's2',
            teacherId: 't2',
            roomName: 'LAB a',
            dayOfWeek: 2,
            periodSlot: 2,
            startTime: '10:00',
            endTime: '10:50',
          ),
        ),
        isTrue,
      );
    });

    test('detects overlapping times even with different periods', () async {
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's1',
        teacherId: 't1',
        roomName: 'Room 1',
        dayOfWeek: 3,
        periodSlot: 1,
        startTime: '10:00',
        endTime: '10:50',
      );

      expect(
        store.hasPeriodConflict(
          TimetableSlot(
            id: 'x',
            instituteId: AppConstants.defaultInstituteId,
            classId: 'c2',
            subjectId: 's2',
            teacherId: 't1',
            roomName: 'Room 2',
            dayOfWeek: 3,
            periodSlot: 2,
            startTime: '10:30',
            endTime: '11:20',
          ),
        ),
        isTrue,
      );
    });

    test('allows non-conflicting slot different session', () async {
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        academicSessionId: 's1',
        classId: 'c1',
        subjectId: 's1',
        teacherId: 't1',
        roomName: 'Room 1',
        dayOfWeek: 1,
        periodSlot: 1,
        startTime: '09:00',
        endTime: '09:50',
      );

      expect(
        store.hasPeriodConflict(
          TimetableSlot(
            id: 'x',
            instituteId: AppConstants.defaultInstituteId,
            academicSessionId: 's2',
            classId: 'c1',
            subjectId: 's2',
            teacherId: 't1',
            roomName: 'Room 1',
            dayOfWeek: 1,
            periodSlot: 1,
            startTime: '09:00',
            endTime: '09:50',
          ),
          academicSessionId: 's2',
        ),
        isFalse,
      );
    });

    test('ignores soft-deleted slots', () async {
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's1',
        teacherId: 't1',
        roomName: 'Room 1',
        dayOfWeek: 2,
        periodSlot: 2,
        startTime: '10:00',
        endTime: '10:50',
      );
      final slot = store.slotsForTeacher('t1').first;
      await store.deleteSlot(slot.id);

      expect(
        store.hasPeriodConflict(
          TimetableSlot(
            id: 'x',
            instituteId: AppConstants.defaultInstituteId,
            classId: 'c2',
            subjectId: 's2',
            teacherId: 't1',
            roomName: 'Room 2',
            dayOfWeek: 2,
            periodSlot: 2,
            startTime: '10:00',
            endTime: '10:50',
          ),
        ),
        isFalse,
      );
    });

    test('ignores excludeSlotId when editing an existing slot', () async {
      await store.addSlot(
        instituteId: AppConstants.defaultInstituteId,
        classId: 'c1',
        subjectId: 's1',
        teacherId: 't1',
        roomName: 'Room 1',
        dayOfWeek: 2,
        periodSlot: 2,
        startTime: '10:00',
        endTime: '10:50',
      );
      final existing = store.slotsForTeacher('t1').first;

      expect(
        store.hasPeriodConflict(
          existing.copyWith(roomName: 'Room 1-B'),
          excludeSlotId: existing.id,
        ),
        isFalse,
      );
      expect(
        store.hasPeriodConflict(existing.copyWith(roomName: 'Room 1-B')),
        isTrue,
      );
    });
  });
}
