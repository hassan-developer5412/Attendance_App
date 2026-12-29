import 'package:flutter/foundation.dart';

import 'package:attendance_app/core/models/timetable_slot.dart';
import 'package:attendance_app/core/repositories/timetable_repository.dart';

/// The result of [getCurrentOrNextSlotForClass] (and the teacher equivalent):
/// the resolved slot plus whether it is currently in progress.
class TimetableSlotOccurrence {
  const TimetableSlotOccurrence({required this.slot, required this.isNow});

  /// The resolved timetable slot.
  final TimetableSlot slot;

  /// `true` when [slot] is currently in progress (`start_time <= now <
  /// end_time`); `false` when it is upcoming.
  final bool isNow;
}

/// Weekly timetable summary for a teacher.
class WeeklyTeacherSummary {
  const WeeklyTeacherSummary({required this.totalPeriods, required this.labCount});

  /// Total periods scheduled in the week (theory + lab).
  final int totalPeriods;

  /// Number of those periods flagged as labs (`isLab == true`).
  final int labCount;
}

/// Manages class & lab timetable slots backed by [TimetableRepository].
///
/// Every mutation delegates to the repository, which queues a Supabase sync
/// record via [SyncService.schedulePush] (see `timetable_repository.dart`),
/// so changes sync to the cloud once the device is back online.
///
/// All query helpers below are synchronous, in-memory filters over the slots
/// loaded by [init]. UI widgets should use these instead of re-filtering
/// [slots] ad hoc.
class TimetableStore extends ChangeNotifier {
  TimetableStore({TimetableRepository? repository})
      : _repository = repository ?? TimetableRepository();

  final TimetableRepository _repository;

  final List<TimetableSlot> _slots = [];

  /// All non-deleted timetable slots, ordered by day then period.
  List<TimetableSlot> get slots => List.unmodifiable(_slots);

  /// Non-deleted slots scoped to [academicSessionId], ordered by day then
  /// period.
  ///
  /// When [academicSessionId] is `null` only legacy slots whose
  /// `academicSessionId` is `NULL` are returned (slots created before
  /// academic sessions existed). It does **not** return slots of every
  /// session — pass a session id to scope to a specific session.
  List<TimetableSlot> activeSlots({String? academicSessionId}) {
    return _slots.where((slot) {
      if (slot.isDeleted) return false;
      if (academicSessionId == null) return slot.academicSessionId == null;
      return slot.academicSessionId == academicSessionId;
    }).toList()
      ..sort((a, b) {
        final dayCmp = a.dayOfWeek.compareTo(b.dayOfWeek);
        if (dayCmp != 0) return dayCmp;
        return a.periodSlot.compareTo(b.periodSlot);
      });
  }

  /// Non-deleted slots for the given class, ordered by day then period.
  List<TimetableSlot> slotsForClass(String classId) {
    return _slots
        .where((slot) => !slot.isDeleted && slot.classId == classId)
        .toList()
      ..sort((a, b) {
        final dayCmp = a.dayOfWeek.compareTo(b.dayOfWeek);
        if (dayCmp != 0) return dayCmp;
        return a.periodSlot.compareTo(b.periodSlot);
      });
  }

  /// Non-deleted slots for the given teacher, ordered by day then period.
  List<TimetableSlot> slotsForTeacher(String teacherId) {
    return _slots
        .where((slot) => !slot.isDeleted && slot.teacherId == teacherId)
        .toList()
      ..sort((a, b) {
        final dayCmp = a.dayOfWeek.compareTo(b.dayOfWeek);
        if (dayCmp != 0) return dayCmp;
        return a.periodSlot.compareTo(b.periodSlot);
      });
  }

  /// Non-deleted slots whose trimmed, case-insensitive [roomName] matches,
  /// ordered by day, then period slot, then start time.
  ///
  /// When [academicSessionId] is provided only slots of that session are
  /// matched; when `null` slots of any session match (backward compatible).
  List<TimetableSlot> slotsForRoom(String roomName, {String? academicSessionId}) {
    final target = roomName.trim().toLowerCase();
    return _slots.where((slot) {
      if (slot.isDeleted) return false;
      if (academicSessionId != null && slot.academicSessionId != academicSessionId) {
        return false;
      }
      return slot.roomName.trim().toLowerCase() == target;
    }).toList()
      ..sort((a, b) {
        final dayCmp = a.dayOfWeek.compareTo(b.dayOfWeek);
        if (dayCmp != 0) return dayCmp;
        final periodCmp = a.periodSlot.compareTo(b.periodSlot);
        if (periodCmp != 0) return periodCmp;
        return a.startTime.compareTo(b.startTime);
      });
  }

  /// Distinct, trimmed, non-empty room names in use, alphabetically sorted.
  ///
  /// When [labsOnly] is `true` only slots with `isLab == true` contribute
  /// rooms. Session scoping follows [activeSlots] when a session id is
  /// given; when `null` slots of any session match (backward compatible).
  List<String> uniqueRooms({bool labsOnly = false, String? academicSessionId}) {
    final rooms = <String>{};
    for (final slot in _slots) {
      if (slot.isDeleted) continue;
      if (labsOnly && !slot.isLab) continue;
      if (academicSessionId != null && slot.academicSessionId != academicSessionId) {
        continue;
      }
      final name = slot.roomName.trim();
      if (name.isNotEmpty) rooms.add(name);
    }
    return rooms.toList()..sort();
  }

  /// Non-deleted slots whose `classId` is in [departmentClassIds], ordered by
  /// day then period slot. Session scoping follows [activeSlots] when a
  /// session id is given; when `null` slots of any session match.
  List<TimetableSlot> slotsForDepartment(
    Iterable<String> departmentClassIds, {
    String? academicSessionId,
  }) {
    final classIds = departmentClassIds.toSet();
    return _slots.where((slot) {
      if (slot.isDeleted) return false;
      if (!classIds.contains(slot.classId)) return false;
      if (academicSessionId != null && slot.academicSessionId != academicSessionId) {
        return false;
      }
      return true;
    }).toList()
      ..sort((a, b) {
        final dayCmp = a.dayOfWeek.compareTo(b.dayOfWeek);
        if (dayCmp != 0) return dayCmp;
        return a.periodSlot.compareTo(b.periodSlot);
      });
  }

  /// Non-deleted slots on the given weekday (`1` = Monday … `6` = Saturday),
  /// ordered by period slot then start time. Session scoping follows
  /// [activeSlots] when a session id is given; when `null` slots of any
  /// session match.
  List<TimetableSlot> slotsForDay(int dayOfWeek, {String? academicSessionId}) {
    return _slots.where((slot) {
      if (slot.isDeleted) return false;
      if (slot.dayOfWeek != dayOfWeek) return false;
      if (academicSessionId != null && slot.academicSessionId != academicSessionId) {
        return false;
      }
      return true;
    }).toList()
      ..sort((a, b) {
        final periodCmp = a.periodSlot.compareTo(b.periodSlot);
        if (periodCmp != 0) return periodCmp;
        return a.startTime.compareTo(b.startTime);
      });
  }

  /// Returns the slot with [id], or null when it is not loaded.
  TimetableSlot? slotById(String id) {
    if (id.isEmpty) return null;
    try {
      return _slots.where((slot) => slot.id == id).first;
    } on StateError {
      return null;
    }
  }

  bool _slotsEqual(List<TimetableSlot> a, List<TimetableSlot> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!mapEquals(a[i].toMap(), b[i].toMap())) return false;
    }
    return true;
  }

  /// Loads all non-deleted timetable slots from the local database.
  ///
  /// When [silent] is `true`, only calls [notifyListeners] if the loaded slots
  /// actually changed.
  Future<void> init({bool silent = false}) async {
    final loaded = await _repository.getAll();
    final changed = !silent || !_slotsEqual(_slots, loaded);
    _slots
      ..clear()
      ..addAll(loaded);
    if (changed) {
      notifyListeners();
    }
  }

  /// Creates a new timetable slot.
  ///
  /// Throws [TimetableConflictException] when the teacher, class, or room is
  /// already booked for the same day+period.
  Future<void> addSlot({
    required String instituteId,
    String? academicSessionId,
    required String classId,
    required String subjectId,
    required String teacherId,
    required String roomName,
    required int dayOfWeek,
    required int periodSlot,
    required String startTime,
    required String endTime,
    bool isLab = false,
  }) async {
    final slot = TimetableSlot(
      instituteId: instituteId,
      academicSessionId: academicSessionId,
      classId: classId,
      subjectId: subjectId,
      teacherId: teacherId,
      roomName: roomName,
      dayOfWeek: dayOfWeek,
      periodSlot: periodSlot,
      startTime: startTime,
      endTime: endTime,
      isLab: isLab,
    );
    await _repository.insert(slot);
    _slots.insert(0, slot);
    notifyListeners();
  }

  /// Updates an existing timetable slot.
  ///
  /// Throws [TimetableConflictException] when the change would conflict with
  /// another booking for the same day+period.
  Future<void> updateSlot(TimetableSlot updated) async {
    await _repository.update(updated);
    final idx = _slots.indexWhere((slot) => slot.id == updated.id);
    if (idx >= 0) {
      _slots[idx] = updated;
      notifyListeners();
    }
  }

  /// Soft-deletes the slot with [id].
  Future<void> deleteSlot(String id) async {
    await _repository.softDelete(id);
    _slots.removeWhere((slot) => slot.id == id);
    notifyListeners();
  }

  /// Returns the currently running or earliest upcoming timetable slot for
  /// [teacherId] today, or the next scheduled weekday slot if today's classes
  /// have ended.
  ///
  /// Uses `dayOfWeek == now.weekday` (1 = Monday … 6 = Saturday) and compares
  /// `end_time` against the current `HH:mm`. If no slot is found today,
  /// falls back to the earliest slot on the next scheduled weekday.
  ///
  /// When [academicSessionId] is provided only slots of that session are
  /// considered; when `null` all sessions are included (backward compatible).
  TimetableSlot? getCurrentOrNextSlotForTeacher(
    String teacherId, {
    DateTime? now,
    String? academicSessionId,
  }) {
    final current = now ?? DateTime.now();
    final currentDay = current.weekday;
    final currentMinutes = _timeToMinutes('${current.hour.toString().padLeft(2, '0')}:${current.minute.toString().padLeft(2, '0')}');

    // Candidate slots for this teacher, sorted by day then period.
    // When [academicSessionId] is null all sessions are included
    // (backward compatible); otherwise only that session's slots match.
    final candidates = slotsForTeacher(teacherId).where((slot) {
      if (academicSessionId == null) return true;
      return slot.academicSessionId == academicSessionId;
    }).toList();

    // 1. Slots today that are currently running or have not yet started
    //    (end_time > current time), earliest start time first.
    final todaySlots = candidates.where((slot) {
      if (slot.dayOfWeek != currentDay) return false;
      return _timeToMinutes(slot.endTime) > currentMinutes;
    }).toList()..sort((a, b) => _timeToMinutes(a.startTime).compareTo(_timeToMinutes(b.startTime)));

    if (todaySlots.isNotEmpty) {
      return todaySlots.first;
    }

    // 2. Fallback: earliest slot on the next scheduled weekday.
    //    Search forward from tomorrow through the coming week.
    final weekdays = <int>{1, 2, 3, 4, 5, 6}; // Monday–Saturday
    for (int offset = 1; offset <= 7; offset++) {
      final weekday = ((currentDay - 1 + offset) % 7) + 1;
      if (!weekdays.contains(weekday)) continue;
      final daySlots = candidates
          .where((slot) => slot.dayOfWeek == weekday)
          .toList()
          ..sort((a, b) {
            final periodCmp = a.periodSlot.compareTo(b.periodSlot);
            if (periodCmp != 0) return periodCmp;
            return _timeToMinutes(a.startTime).compareTo(_timeToMinutes(b.startTime));
          });
      if (daySlots.isNotEmpty) {
        return daySlots.first;
      }
    }

    return null;
  }

  /// Returns the currently running or earliest upcoming timetable slot for
  /// [classId] today, mirroring [getCurrentOrNextSlotForTeacher].
  ///
  /// Picks the first slot today with `end_time` after [now] sorted by
  /// `start_time`; otherwise the earliest slot on the next scheduled weekday
  /// (Monday–Saturday, wrapping across Sunday). Returns `null` when the class
  /// has no matching slots.
  ///
  /// The returned occurrence's [TimetableSlotOccurrence.isNow] is `true` when
  /// the slot is currently in progress, otherwise it is upcoming.
  TimetableSlotOccurrence? getCurrentOrNextSlotForClass(
    String classId, {
    DateTime? now,
    String? academicSessionId,
  }) {
    final current = now ?? DateTime.now();
    final currentDay = current.weekday;
    final currentMinutes = _timeToMinutes('${current.hour.toString().padLeft(2, '0')}:${current.minute.toString().padLeft(2, '0')}');

    final candidates = _slots.where((slot) {
      if (slot.isDeleted || slot.classId != classId) return false;
      // When [academicSessionId] is null all sessions are included
      // (backward compatible); otherwise only that session's slots match.
      if (academicSessionId == null) return true;
      return slot.academicSessionId == academicSessionId;
    }).toList();

    // 1. First slot today whose end time is still ahead of now.
    final todaySlots = candidates.where((slot) {
      if (slot.dayOfWeek != currentDay) return false;
      return _timeToMinutes(slot.endTime) > currentMinutes;
    }).toList()
      ..sort((a, b) => _timeToMinutes(a.startTime).compareTo(_timeToMinutes(b.startTime)));

    if (todaySlots.isNotEmpty) {
      final slot = todaySlots.first;
      return TimetableSlotOccurrence(
        slot: slot,
        isNow: _timeToMinutes(slot.startTime) <= currentMinutes,
      );
    }

    // 2. Fallback: earliest slot on the next scheduled weekday (Mon–Sat).
    final weekdays = <int>{1, 2, 3, 4, 5, 6};
    for (int offset = 1; offset <= 7; offset++) {
      final weekday = ((currentDay - 1 + offset) % 7) + 1;
      if (!weekdays.contains(weekday)) continue;
      final daySlots = candidates
          .where((slot) => slot.dayOfWeek == weekday)
          .toList()
          ..sort((a, b) {
            final periodCmp = a.periodSlot.compareTo(b.periodSlot);
            if (periodCmp != 0) return periodCmp;
            return _timeToMinutes(a.startTime).compareTo(_timeToMinutes(b.startTime));
          });
      if (daySlots.isNotEmpty) {
        return TimetableSlotOccurrence(slot: daySlots.first, isNow: false);
      }
    }

    return null;
  }

  /// Total weekly periods and lab count for [teacherId], optionally scoped to
  /// [academicSessionId]. Soft-deleted slots are excluded.
  WeeklyTeacherSummary weeklySummaryForTeacher(
    String teacherId, {
    String? academicSessionId,
  }) {
    var totalPeriods = 0;
    var labCount = 0;
    for (final slot in _slots) {
      if (slot.isDeleted) continue;
      if (slot.teacherId != teacherId) continue;
      if (academicSessionId != null && slot.academicSessionId != academicSessionId) {
        continue;
      }
      totalPeriods++;
      if (slot.isLab) labCount++;
    }
    return WeeklyTeacherSummary(totalPeriods: totalPeriods, labCount: labCount);
  }

  /// True when [candidate] conflicts with a loaded, non-deleted slot:
  /// same institute and academic session, same weekday, same period slot or
  /// overlapping times, and the same teacher, class, or trimmed room
  /// (case-insensitive). Mirrors [TimetableRepository._assertNoConflict].
  ///
  /// Soft-deleted slots and the slot matching [excludeSlotId] (when editing an
  /// existing slot) are ignored.
  bool hasPeriodConflict(
    TimetableSlot candidate, {
    String? academicSessionId,
    String? excludeSlotId,
  }) {
    final session = academicSessionId ?? candidate.academicSessionId;
    final normalizedNewRoom = candidate.roomName.trim().toLowerCase();

    for (final existing in _slots) {
      if (existing.isDeleted) continue;
      if (excludeSlotId != null && existing.id == excludeSlotId) continue;
      if (existing.instituteId != candidate.instituteId) continue;
      if (!_sessionsMatch(existing.academicSessionId, session)) continue;
      if (existing.dayOfWeek != candidate.dayOfWeek) continue;

      final samePeriod = existing.periodSlot == candidate.periodSlot;
      final timesOverlap =
          _timeToMinutes(existing.startTime) < _timeToMinutes(candidate.endTime) &&
              _timeToMinutes(candidate.startTime) < _timeToMinutes(existing.endTime);
      if (!samePeriod && !timesOverlap) continue;

      if (existing.teacherId == candidate.teacherId ||
          existing.classId == candidate.classId ||
          (normalizedNewRoom.isNotEmpty &&
              normalizedNewRoom == existing.roomName.trim().toLowerCase())) {
        return true;
      }
    }
    return false;
  }

  /// Converts a `'HH:mm'` string to minutes since midnight for comparison.
  static int _timeToMinutes(String time) {
    final parts = time.trim().split(':');
    return int.parse(parts[0]) * 60 + int.parse(parts[1]);
  }

  /// True when two academic session ids match; a `NULL` (legacy) session only
  /// matches another `NULL`.
  static bool _sessionsMatch(String? a, String? b) => a == b;
}