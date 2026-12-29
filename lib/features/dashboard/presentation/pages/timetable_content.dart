import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/models/timetable_slot.dart';
import 'package:attendance_app/core/repositories/timetable_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/state/auth_store.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/state/rbac_store.dart';
import 'package:attendance_app/core/state/timetable_store.dart';
import 'package:attendance_app/core/utils/responsive.dart';
import 'package:attendance_app/core/widgets/online_action_guard.dart';
import 'package:attendance_app/core/widgets/themed_dropdown.dart';
import 'package:attendance_app/features/dashboard/presentation/timetable_view_config.dart';

/// Role-adaptive staff timetable screen supporting five view modes:
/// [TimetableViewMode.mySchedule], [TimetableViewMode.byClass],
/// [TimetableViewMode.byTeacher], [TimetableViewMode.room], and
/// [TimetableViewMode.live].
///
/// Permissions, department scoping, allowed modes, default mode, labs-only
/// toggle, and quick attendance affordances are driven by [TimetableViewConfig].
class TimetableContent extends StatefulWidget {
  const TimetableContent({
    super.key,
    this.onNavigateToAttendance,
  });

  /// Matches the exact callback signature used by `DashboardContent` and
  /// `DashboardShell._navigateToAttendance`.
  final void Function({
    required String classId,
    required String subjectId,
    int? periodSlot,
  })? onNavigateToAttendance;

  @override
  State<TimetableContent> createState() => _TimetableContentState();
}

class _TimetableContentState extends State<TimetableContent> {
  static const _days = <int>[1, 2, 3, 4, 5, 6]; // Monday–Saturday
  static const _periods = <int>[1, 2, 3, 4, 5, 6, 7]; // P1–P7
  static const _dayNames = <String>['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
  static const _fullDayNames = <String>[
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
  ];

  static const String _kAllSessions = '__all_sessions__';
  static const String _kAllDepartments = '__all_departments__';

  /// Width of the narrow period column (P1–P7 / header) in weekly grids.
  static const double _kPeriodColumnWidth = 56;

  /// Width of the row-header column in the desktop Today Live matrix.
  static const double _kLiveRowHeaderWidth = 140;

  /// Minimum width per period column in the desktop Today Live matrix.
  static const double _kLiveMinPeriodWidth = 116;

  /// Height of the compact header row.
  static const double _kHeaderRowHeight = 36;

  /// Breakpoint above which desktop tables / matrix are used.
  static const double _kWideBreakpoint = AppResponsive.desktopBreakpoint;

  TimetableViewMode _viewMode = TimetableViewMode.byClass;
  String? _selectedSessionValue;
  String? _selectedDepartmentValue;
  String? _selectedClassId;
  String? _selectedTeacherId;
  String? _selectedRoomName;
  bool _labsOnly = false;
  bool _liveShowRooms = false;
  bool _isLoading = true;
  bool _sessionInitialized = false;
  String? _configuredKey;

  /// Index of the selected day (0 = Mon … 5 = Sat); Sunday falls back to Monday.
  int _selectedDayIndex = 0;

  @override
  void initState() {
    super.initState();
    final today = DateTime.now().weekday - 1; // 0 = Mon … 6 = Sun
    _selectedDayIndex = today > 5 ? 0 : today;
    _load();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    try {
      final timetableStore = context.read<TimetableStore>();
      await timetableStore.init();
      if (!mounted) return;
      final instituteStore = context.read<InstituteStore>();
      await instituteStore.init();
      if (!mounted) return;
      setState(() {
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _isLoading = false);
    }
  }

  // ---------------------------------------------------------------------------
  // Dropdown safety & formatting helpers
  // ---------------------------------------------------------------------------

  List<DropdownMenuItem<T>> _dedupeItems<T>(
    Iterable<DropdownMenuItem<T>> items,
  ) {
    final seen = <T>{};
    final result = <DropdownMenuItem<T>>[];
    for (final item in items) {
      final value = item.value;
      if (value != null && seen.add(value)) {
        result.add(item);
      }
    }
    return result;
  }

  T? _sanitizeSelection<T>(
    T? current,
    List<DropdownMenuItem<T>> items, {
    bool fallbackToFirst = true,
  }) {
    if (current != null && items.any((item) => item.value == current)) {
      return current;
    }
    if (fallbackToFirst && items.isNotEmpty) {
      return items.first.value;
    }
    return null;
  }

  static int? _parseTimeToMinutes(String hhMm) {
    final parts = hhMm.trim().split(':');
    if (parts.length < 2) return null;
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null || h < 0 || h > 23 || m < 0 || m > 59) {
      return null;
    }
    return h * 60 + m;
  }

  static bool _isSlotNow(TimetableSlot slot, {DateTime? now}) {
    final current = now ?? DateTime.now();
    if (slot.dayOfWeek != current.weekday) return false;
    final start = _parseTimeToMinutes(slot.startTime);
    final end = _parseTimeToMinutes(slot.endTime);
    if (start == null || end == null) return false;
    final nowMins = current.hour * 60 + current.minute;
    return start <= nowMins && nowMins < end;
  }

  static bool _isTodaySelected(int dayOfWeek) =>
      dayOfWeek == DateTime.now().weekday;

  static String _timeRangeLabel(TimetableSlot slot) =>
      '${slot.formattedStartTime}–${slot.formattedEndTime}';

  static String _modeLabel(TimetableViewMode mode) {
    switch (mode) {
      case TimetableViewMode.mySchedule:
        return 'My Schedule';
      case TimetableViewMode.byClass:
        return 'Class';
      case TimetableViewMode.byTeacher:
        return 'Teacher';
      case TimetableViewMode.room:
        return 'Lab / Room';
      case TimetableViewMode.live:
        return 'Today Live';
    }
  }

  static IconData _modeIcon(TimetableViewMode mode) {
    switch (mode) {
      case TimetableViewMode.mySchedule:
        return Icons.person_outline_rounded;
      case TimetableViewMode.byClass:
        return Icons.class_outlined;
      case TimetableViewMode.byTeacher:
        return Icons.school_outlined;
      case TimetableViewMode.room:
        return Icons.science_outlined;
      case TimetableViewMode.live:
        return Icons.grid_view_rounded;
    }
  }

  // ---------------------------------------------------------------------------
  // Config & scoping helpers
  // ---------------------------------------------------------------------------

  String _buildConfigKey(
    AuthStore authStore,
    RBACStore rbacStore,
    TimetableViewConfig config,
  ) {
    final uid = authStore.currentUser?.id ?? rbacStore.currentUserId ?? '';
    final roles = rbacStore.currentUserRoles.map((r) => r.code).toList()..sort();
    final depts = List<String>.of(
      config.scopedDepartmentIds ?? const <String>[],
    )..sort();
    return '$uid|${roles.join(',')}|${depts.join(',')}|'
        '${config.linkedTeacher?.id ?? ''}|${config.defaultMode.name}|'
        '${config.defaultLabsOnly}';
  }

  void _ensureConfigState(
    String key,
    TimetableViewConfig config,
    InstituteStore instituteStore,
  ) {
    if (_configuredKey != key) {
      _configuredKey = key;
      _viewMode = config.allowedModes.contains(config.defaultMode)
          ? config.defaultMode
          : (config.allowedModes.isNotEmpty
              ? config.allowedModes.first
              : TimetableViewMode.byClass);
      _labsOnly = config.defaultLabsOnly;
      _liveShowRooms = false;
      _selectedDepartmentValue = _kAllDepartments;
      _selectedClassId = null;
      _selectedTeacherId = null;
      _selectedRoomName = null;
    }

    if (!_sessionInitialized) {
      final currentSessionId = instituteStore.currentAcademicSession?.id;
      final sessions = _uniqueSessions(instituteStore);
      if (currentSessionId != null &&
          sessions.any((s) => s.id == currentSessionId)) {
        _selectedSessionValue = currentSessionId;
      } else {
        _selectedSessionValue = _kAllSessions;
      }
      _sessionInitialized = true;
    }
  }

  String? get _effectiveSessionId =>
      (_selectedSessionValue == null || _selectedSessionValue == _kAllSessions)
          ? null
          : _selectedSessionValue;

  String? get _effectiveDepartmentId => (_selectedDepartmentValue == null ||
          _selectedDepartmentValue == _kAllDepartments)
      ? null
      : _selectedDepartmentValue;

  List<AcademicSession> _uniqueSessions(InstituteStore instituteStore) {
    final seen = <String>{};
    final result = <AcademicSession>[];
    for (final s in instituteStore.academicSessions) {
      if (s.isDeleted) continue;
      if (seen.add(s.id)) result.add(s);
    }
    return result;
  }

  List<Department> _scopedDepartments(
    InstituteStore instituteStore,
    TimetableViewConfig config,
  ) {
    final seen = <String>{};
    final result = <Department>[];
    for (final d in instituteStore.departments) {
      if (d.isDeleted || !d.isActive) continue;
      if (config.isDepartmentScoped &&
          !config.scopedDepartmentIds!.contains(d.id)) {
        continue;
      }
      if (seen.add(d.id)) result.add(d);
    }
    return result;
  }

  List<SchoolClass> _scopedClasses(
    InstituteStore instituteStore,
    TimetableViewConfig config, {
    bool applySessionFilter = true,
    bool applyDepartmentDropdown = true,
  }) {
    final deptFilter = applyDepartmentDropdown ? _effectiveDepartmentId : null;
    final sessionFilter = applySessionFilter ? _effectiveSessionId : null;
    final seen = <String>{};
    final result = <SchoolClass>[];
    for (final c in instituteStore.classes) {
      if (c.isDeleted) continue;
      if (config.isDepartmentScoped) {
        if (c.departmentId == null ||
            !config.scopedDepartmentIds!.contains(c.departmentId)) {
          continue;
        }
      }
      if (deptFilter != null && c.departmentId != deptFilter) {
        continue;
      }
      if (sessionFilter != null &&
          c.academicSessionId != null &&
          c.academicSessionId != sessionFilter) {
        continue;
      }
      if (seen.add(c.id)) result.add(c);
    }
    return result;
  }

  List<Subject> _scopedSubjects(
    InstituteStore instituteStore,
    TimetableViewConfig config, {
    String? classId,
  }) {
    final seen = <String>{};
    final result = <Subject>[];
    for (final s in instituteStore.subjects) {
      if (s.isDeleted) continue;
      if (config.isDepartmentScoped) {
        final clsDept = instituteStore.classById(s.classId)?.departmentId;
        final deptId = s.departmentId ?? clsDept;
        if (deptId == null || !config.scopedDepartmentIds!.contains(deptId)) {
          continue;
        }
      }
      if (seen.add(s.id)) result.add(s);
    }
    if (classId != null && classId.isNotEmpty) {
      // Keep subjects belonging to the selected class listed first for quick picking.
      result.sort((a, b) {
        final aMatch = a.classId == classId ? 0 : 1;
        final bMatch = b.classId == classId ? 0 : 1;
        if (aMatch != bMatch) return aMatch.compareTo(bMatch);
        return a.name.compareTo(b.name);
      });
    }
    return result;
  }

  List<({String id, String name})> _scopedTeacherOptions(
    InstituteStore instituteStore,
    TimetableStore timetableStore,
    TimetableViewConfig config, {
    bool includeExternalTeachingInDept = true,
  }) {
    final deptFilter = _effectiveDepartmentId;
    final seen = <String>{};
    final result = <({String id, String name})>[];

    for (final t in instituteStore.teachers) {
      if (t.isDeleted || !t.isActive) continue;
      if (config.isDepartmentScoped) {
        if (t.departmentId == null ||
            !config.scopedDepartmentIds!.contains(t.departmentId)) {
          continue;
        }
      }
      if (deptFilter != null && t.departmentId != deptFilter) {
        continue;
      }
      if (seen.add(t.id)) {
        result.add((id: t.id, name: t.name));
      }
    }

    // For department-scoped views, also include active teachers teaching slots
    // in classes that belong to the user's department(s).
    if (includeExternalTeachingInDept &&
        (config.isDepartmentScoped || deptFilter != null)) {
      final deptClassIds = _scopedClasses(
        instituteStore,
        config,
        applySessionFilter: true,
        applyDepartmentDropdown: true,
      ).map((c) => c.id);
      final deptSlots = timetableStore.slotsForDepartment(
        deptClassIds,
        academicSessionId: _effectiveSessionId,
      );
      for (final slot in deptSlots) {
        if (slot.teacherId.isEmpty || seen.contains(slot.teacherId)) continue;
        final name = _teacherName(slot.teacherId, instituteStore) ?? slot.teacherId;
        seen.add(slot.teacherId);
        result.add((id: slot.teacherId, name: name));
      }
    }

    result.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return result;
  }

  List<TimetableSlot> _filterBySession(List<TimetableSlot> slots) {
    final sessionId = _effectiveSessionId;
    if (sessionId == null) return slots;
    return slots.where((s) => s.academicSessionId == sessionId).toList();
  }

  List<TimetableSlot> _scopedDaySlots(
    int dayOfWeek,
    TimetableStore timetableStore,
    InstituteStore instituteStore,
    TimetableViewConfig config,
  ) {
    final daySlots = timetableStore.slotsForDay(
      dayOfWeek,
      academicSessionId: _effectiveSessionId,
    );
    final deptFilter = _effectiveDepartmentId;
    return daySlots.where((slot) {
      final cls = instituteStore.classById(slot.classId);
      if (config.isDepartmentScoped) {
        if (cls == null ||
            cls.departmentId == null ||
            !config.scopedDepartmentIds!.contains(cls.departmentId)) {
          return false;
        }
      }
      if (deptFilter != null) {
        if (cls == null || cls.departmentId != deptFilter) return false;
      }
      if (_labsOnly && !slot.isLab) return false;
      return true;
    }).toList();
  }

  List<String> _scopedRooms(
    TimetableStore timetableStore,
    InstituteStore instituteStore,
    TimetableViewConfig config,
  ) {
    final allRooms = timetableStore.uniqueRooms(
      labsOnly: _labsOnly,
      academicSessionId: _effectiveSessionId,
    );
    final deptFilter = _effectiveDepartmentId;
    if (!config.isDepartmentScoped && deptFilter == null) {
      return allRooms;
    }
    final deptClassIds = _scopedClasses(
      instituteStore,
      config,
      applySessionFilter: true,
      applyDepartmentDropdown: true,
    ).map((c) => c.id).toSet();
    return allRooms.where((room) {
      final roomSlots = timetableStore.slotsForRoom(
        room,
        academicSessionId: _effectiveSessionId,
      );
      return roomSlots.any(
        (s) => (!_labsOnly || s.isLab) && deptClassIds.contains(s.classId),
      );
    }).toList();
  }

  TimetableSlot? _slotAtOrNull(
    List<TimetableSlot> slots,
    int dayOfWeek,
    int periodSlot,
  ) {
    for (final s in slots) {
      if (s.dayOfWeek == dayOfWeek && s.periodSlot == periodSlot) {
        return s;
      }
    }
    return null;
  }

  bool _isOwnSlot(TimetableSlot slot, TimetableViewConfig config) =>
      config.linkedTeacher != null && slot.teacherId == config.linkedTeacher!.id;

  bool _canManageSlot(
    TimetableSlot? slot,
    TimetableViewConfig config,
    InstituteStore instituteStore, {
    String? classIdContext,
  }) {
    if (slot != null) {
      final cls = instituteStore.classById(slot.classId);
      if (cls == null) return false;
      return config.canManageClass(cls);
    }
    if (classIdContext != null && classIdContext.isNotEmpty) {
      final cls = instituteStore.classById(classIdContext);
      if (cls == null) return false;
      return config.canManageClass(cls);
    }
    return config.canManageAny;
  }

  bool _canQuickAttend(TimetableSlot slot, TimetableViewConfig config) =>
      config.showQuickAttendance &&
      _isOwnSlot(slot, config) &&
      widget.onNavigateToAttendance != null;

  void _triggerQuickAttendance(TimetableSlot slot) {
    widget.onNavigateToAttendance?.call(
      classId: slot.classId,
      subjectId: slot.subjectId,
      periodSlot: slot.periodSlot,
    );
  }

  String? _teacherName(String teacherId, InstituteStore instituteStore) {
    if (teacherId.isEmpty) return null;
    for (final t in instituteStore.teachers) {
      if (t.id == teacherId) return t.name;
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Slot tap handlers: Edit dialog & Read-only detail sheet
  // ---------------------------------------------------------------------------

  void _handleSlotTap({
    required TimetableSlot? slot,
    required int dayOfWeek,
    required int periodSlot,
    required TimetableViewConfig config,
    required InstituteStore instituteStore,
    String? presetClassId,
    String? presetTeacherId,
    String? presetRoomName,
  }) {
    final canManage = _canManageSlot(
      slot,
      config,
      instituteStore,
      classIdContext: presetClassId,
    );
    if (canManage) {
      _openAddEditDialog(
        existing: slot,
        presetDayOfWeek: dayOfWeek,
        presetPeriodSlot: periodSlot,
        presetClassId: presetClassId,
        presetTeacherId: presetTeacherId,
        presetRoomName: presetRoomName,
        config: config,
      );
      return;
    }
    if (slot != null) {
      _showSlotDetailsSheet(slot, config, instituteStore);
    }
  }

  Future<void> _showSlotDetailsSheet(
    TimetableSlot slot,
    TimetableViewConfig config,
    InstituteStore instituteStore,
  ) async {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final subjectName =
        instituteStore.subjectById(slot.subjectId)?.name ?? slot.subjectId;
    final classLabel = instituteStore.classLabel(slot.classId);
    final teacherLabel =
        _teacherName(slot.teacherId, instituteStore) ?? slot.teacherId;
    final isLab = slot.isLab;
    final badgeColor = isLab ? colorScheme.tertiary : colorScheme.primary;
    final showAttend = _canQuickAttend(slot, config);
    final isNow = _isSlotNow(slot);

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetCtx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _pillBadge(
                      label: isLab ? 'LAB' : 'THEORY',
                      color: badgeColor,
                      fontSize: 11,
                    ),
                    if (isNow)
                      _pillBadge(
                        label: 'NOW',
                        color: colorScheme.secondary,
                        fontSize: 11,
                      ),
                    Text(
                      '${slot.dayName} • Period ${slot.periodSlot}',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  subjectName,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 14),
                _detailRow(Icons.class_outlined, 'Class', classLabel),
                const SizedBox(height: 8),
                _detailRow(Icons.person_outline_rounded, 'Teacher', teacherLabel),
                if (slot.roomName.trim().isNotEmpty) ...[
                  const SizedBox(height: 8),
                  _detailRow(
                    isLab ? Icons.science_outlined : Icons.meeting_room_outlined,
                    isLab ? 'Lab' : 'Room',
                    slot.roomName,
                  ),
                ],
                const SizedBox(height: 8),
                _detailRow(
                  Icons.access_time_rounded,
                  'Time',
                  _timeRangeLabel(slot),
                ),
                const SizedBox(height: 18),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.of(sheetCtx).pop(),
                      child: const Text('Close'),
                    ),
                    if (showAttend) ...[
                      const SizedBox(width: 8),
                      FilledButton.icon(
                        key: const ValueKey('sheet_mark_attendance_button'),
                        onPressed: () {
                          Navigator.of(sheetCtx).pop();
                          _triggerQuickAttendance(slot);
                        },
                        icon: const Icon(Icons.fact_check_outlined, size: 18),
                        label: const Text('Mark Attendance'),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _detailRow(IconData icon, String label, String value) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: colorScheme.onSurfaceVariant),
        const SizedBox(width: 10),
        SizedBox(
          width: 72,
          child: Text(
            label,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _openAddEditDialog({
    TimetableSlot? existing,
    int? presetDayOfWeek,
    int? presetPeriodSlot,
    String? presetClassId,
    String? presetTeacherId,
    String? presetRoomName,
    required TimetableViewConfig config,
  }) async {
    final instituteStore = context.read<InstituteStore>();
    final timetableStore = context.read<TimetableStore>();

    // Preserve instituteId & academicSessionId when editing; only use defaults when creating.
    final slotInstituteId =
        existing != null ? existing.instituteId : AppConstants.defaultInstituteId;
    final slotAcademicSessionId = existing != null
        ? existing.academicSessionId
        : (_effectiveSessionId ?? instituteStore.currentAcademicSession?.id);

    final scopedClasses = _scopedClasses(
      instituteStore,
      config,
      applySessionFilter: false,
      applyDepartmentDropdown: false,
    );
    final classItems = _dedupeItems(
      scopedClasses.map(
        (c) => DropdownMenuItem<String>(
          value: c.id,
          child: Text(c.displayName, overflow: TextOverflow.ellipsis),
        ),
      ),
    );

    final teacherOptions = _scopedTeacherOptions(
      instituteStore,
      timetableStore,
      config,
      includeExternalTeachingInDept: false,
    );
    final teacherItems = _dedupeItems(
      teacherOptions.map(
        (t) => DropdownMenuItem<String>(
          value: t.id,
          child: Text(t.name, overflow: TextOverflow.ellipsis),
        ),
      ),
    );

    String newClassId = _sanitizeSelection<String>(
          existing?.classId ??
              presetClassId ??
              (_viewMode == TimetableViewMode.byClass ? _selectedClassId : null),
          classItems,
        ) ??
        '';

    List<DropdownMenuItem<String>> buildSubjectItems(String forClassId) {
      final scopedSubs = _scopedSubjects(
        instituteStore,
        config,
        classId: forClassId,
      );
      return _dedupeItems(
        scopedSubs.map(
          (s) => DropdownMenuItem<String>(
            value: s.id,
            child: Text(
              '${s.name} (${s.code})',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      );
    }

    var subjectItems = buildSubjectItems(newClassId);
    String newSubjectId = _sanitizeSelection<String>(
          existing?.subjectId,
          subjectItems,
        ) ??
        '';

    String newTeacherId = _sanitizeSelection<String>(
          existing?.teacherId ??
              presetTeacherId ??
              (_viewMode == TimetableViewMode.mySchedule
                  ? config.linkedTeacher?.id
                  : (_viewMode == TimetableViewMode.byTeacher
                      ? _selectedTeacherId
                      : null)),
          teacherItems,
        ) ??
        '';

    final String newRoomName = existing?.roomName ?? presetRoomName ?? '';

    final dayItems = _dedupeItems(
      _days.map(
        (d) => DropdownMenuItem<int>(
          value: d,
          child: Text(
            _dayNames[_days.indexOf(d)],
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    );
    final periodItems = _dedupeItems(
      _periods.map(
        (p) => DropdownMenuItem<int>(
          value: p,
          child: Text('Period $p', overflow: TextOverflow.ellipsis),
        ),
      ),
    );

    int newDayOfWeek = _sanitizeSelection<int>(
          existing?.dayOfWeek ??
              presetDayOfWeek ??
              DateTime.now().weekday.clamp(1, 6),
          dayItems,
        ) ??
        1;
    int newPeriodSlot = _sanitizeSelection<int>(
          existing?.periodSlot ?? presetPeriodSlot ?? 1,
          periodItems,
        ) ??
        1;

    String newStartTime = existing?.startTime ?? '09:00';
    String newEndTime = existing?.endTime ?? '09:50';
    bool newIsLab = existing?.isLab ??
        (_viewMode == TimetableViewMode.room && _labsOnly);
    String? dialogError;

    final startTimeController = TextEditingController(text: newStartTime);
    final endTimeController = TextEditingController(text: newEndTime);

    TimeOfDay parseTime(String hhMm) {
      final parts = hhMm.split(':');
      final h = parts.isNotEmpty ? int.tryParse(parts[0]) ?? 9 : 9;
      final m = parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0;
      return TimeOfDay(hour: h.clamp(0, 23), minute: m.clamp(0, 59));
    }

    final showMarkAttendanceInDialog =
        existing != null && _canQuickAttend(existing, config);

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            final colorScheme = Theme.of(ctx).colorScheme;
            final startMins = _parseTimeToMinutes(newStartTime);
            final endMins = _parseTimeToMinutes(newEndTime);
            final validTimes =
                startMins != null && endMins != null && endMins > startMins;

            final hasConflict = validTimes &&
                newClassId.isNotEmpty &&
                newTeacherId.isNotEmpty &&
                timetableStore.hasPeriodConflict(
                  TimetableSlot(
                    id: existing?.id,
                    instituteId: slotInstituteId,
                    academicSessionId: slotAcademicSessionId,
                    classId: newClassId,
                    subjectId: newSubjectId,
                    teacherId: newTeacherId,
                    roomName: newRoomName.trim(),
                    dayOfWeek: newDayOfWeek,
                    periodSlot: newPeriodSlot,
                    startTime: newStartTime,
                    endTime: newEndTime,
                    isLab: newIsLab,
                  ),
                  academicSessionId: slotAcademicSessionId,
                  excludeSlotId: existing?.id,
                );

            return AlertDialog(
              insetPadding: AppResponsive.dialogInsetPadding,
              title: Text(
                existing == null ? 'Add Timetable Slot' : 'Edit Timetable Slot',
              ),
              content: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: SizedBox(
                  width: double.maxFinite,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (dialogError != null) ...[
                          Container(
                            padding: const EdgeInsets.all(10),
                            margin: const EdgeInsets.only(bottom: 12),
                            decoration: BoxDecoration(
                              color: colorScheme.errorContainer
                                  .withValues(alpha: 0.5),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: colorScheme.error),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.error_outline_rounded,
                                  color: colorScheme.error,
                                  size: 20,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    dialogError!,
                                    style: TextStyle(
                                      color: colorScheme.error,
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        if (hasConflict) ...[
                          Container(
                            key: const ValueKey('dialog_conflict_warning'),
                            padding: const EdgeInsets.all(10),
                            margin: const EdgeInsets.only(bottom: 12),
                            decoration: BoxDecoration(
                              color: Colors.amber.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: Colors.amber.shade700),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.warning_amber_rounded,
                                  color: Colors.amber.shade800,
                                  size: 20,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Conflict detected: the selected class or teacher is already booked for this day/period.',
                                    style: TextStyle(
                                      color: colorScheme.onSurface,
                                      fontSize: 12.5,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        AppDropdownButtonFormField<String>(
                          key: ValueKey('dialog_class_$newClassId'),
                          items: classItems,
                          isExpanded: true,
                          initialValue: newClassId.isNotEmpty ? newClassId : null,
                          hint: const Text('Class'),
                          onChanged: (v) => setDialogState(() {
                            newClassId = v ?? '';
                            subjectItems = buildSubjectItems(newClassId);
                            newSubjectId = _sanitizeSelection<String>(
                                  newSubjectId,
                                  subjectItems,
                                ) ??
                                '';
                            dialogError = null;
                          }),
                          decoration: const InputDecoration(
                            labelText: 'Class *',
                            hintText: 'No classes available',
                          ),
                        ),
                        const SizedBox(height: 10),
                        AppDropdownButtonFormField<String>(
                          key: ValueKey('dialog_subject_$newSubjectId'),
                          items: subjectItems,
                          isExpanded: true,
                          initialValue:
                              newSubjectId.isNotEmpty ? newSubjectId : null,
                          hint: const Text('Subject'),
                          onChanged: (v) => setDialogState(() {
                            newSubjectId = v ?? '';
                            // Auto-pre-fill teacher from the subject's teacherId (override allowed).
                            if (v != null && v.isNotEmpty) {
                              final subject =
                                  instituteStore.subjectById(v);
                              if (subject != null &&
                                  subject.teacherId != null &&
                                  subject.teacherId!.isNotEmpty) {
                                newTeacherId = subject.teacherId!;
                              }
                            }
                            dialogError = null;
                          }),
                          decoration: const InputDecoration(
                            labelText: 'Subject *',
                            hintText: 'Select a class first',
                          ),
                        ),
                        const SizedBox(height: 10),
                        AppDropdownButtonFormField<String>(
                          key: ValueKey('dialog_teacher_$newTeacherId'),
                          items: teacherItems,
                          isExpanded: true,
                          initialValue:
                              newTeacherId.isNotEmpty ? newTeacherId : null,
                          hint: const Text('Teacher'),
                          onChanged: (v) => setDialogState(() {
                            newTeacherId = v ?? '';
                            dialogError = null;
                          }),
                          decoration: const InputDecoration(
                            labelText: 'Teacher *',
                            hintText: 'No teachers available',
                          ),
                        ),
                        const SizedBox(height: 10),
                        ResponsiveFormRow(
                          spacing: 10,
                          runSpacing: 10,
                          children: [
                            AppDropdownButtonFormField<int>(
                              key: ValueKey('dialog_day_$newDayOfWeek'),
                              isExpanded: true,
                              items: dayItems,
                              initialValue: newDayOfWeek,
                              onChanged: (v) => setDialogState(() {
                                newDayOfWeek = v ?? 1;
                                dialogError = null;
                              }),
                              decoration:
                                  const InputDecoration(labelText: 'Day *'),
                            ),
                            AppDropdownButtonFormField<int>(
                              key: ValueKey('dialog_period_$newPeriodSlot'),
                              isExpanded: true,
                              items: periodItems,
                              initialValue: newPeriodSlot,
                              onChanged: (v) => setDialogState(() {
                                newPeriodSlot = v ?? 1;
                                dialogError = null;
                              }),
                              decoration:
                                  const InputDecoration(labelText: 'Period *'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        ResponsiveFormRow(
                          spacing: 10,
                          runSpacing: 10,
                          children: [
                            TextFormField(
                              controller: startTimeController,
                              readOnly: true,
                              decoration: const InputDecoration(
                                labelText: 'Start Time *',
                                suffixIcon: Icon(Icons.access_time_rounded),
                              ),
                              onTap: () async {
                                final picked = await showTimePicker(
                                  context: ctx,
                                  initialTime: parseTime(newStartTime),
                                );
                                if (picked != null) {
                                  final formatted =
                                      '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
                                  setDialogState(() {
                                    newStartTime = formatted;
                                    startTimeController.text = formatted;
                                    dialogError = null;
                                  });
                                }
                              },
                            ),
                            TextFormField(
                              controller: endTimeController,
                              readOnly: true,
                              decoration: const InputDecoration(
                                labelText: 'End Time *',
                                suffixIcon: Icon(Icons.access_time_rounded),
                              ),
                              onTap: () async {
                                final picked = await showTimePicker(
                                  context: ctx,
                                  initialTime: parseTime(newEndTime),
                                );
                                if (picked != null) {
                                  final formatted =
                                      '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
                                  setDialogState(() {
                                    newEndTime = formatted;
                                    endTimeController.text = formatted;
                                    dialogError = null;
                                  });
                                }
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Lab Session'),
                          subtitle: const Text(
                            'Distinguish practical lab from theory',
                          ),
                          value: newIsLab,
                          onChanged: (v) => setDialogState(() => newIsLab = v),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              actions: [
                if (showMarkAttendanceInDialog)
                  TextButton.icon(
                    key: const ValueKey('dialog_mark_attendance_button'),
                    onPressed: () {
                      Navigator.of(dialogContext).pop();
                      _triggerQuickAttendance(existing);
                    },
                    icon: const Icon(Icons.fact_check_outlined, size: 18),
                    label: const Text('Mark Attendance'),
                  ),
                if (existing != null)
                  TextButton.icon(
                    onPressed: () async {
                      try {
                        await timetableStore.deleteSlot(existing.id);
                        if (dialogContext.mounted) {
                          Navigator.of(dialogContext).pop();
                        }
                      } on PermissionDeniedException catch (e) {
                        setDialogState(
                          () => dialogError =
                              'Permission denied: ${e.permissionCode}',
                        );
                      } catch (e) {
                        setDialogState(() => dialogError = e.toString());
                      }
                    },
                    icon: Icon(
                      Icons.delete_outline_rounded,
                      color: colorScheme.error,
                    ),
                    label: Text(
                      'Delete',
                      style: TextStyle(color: colorScheme.error),
                    ),
                  ),
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () async {
                    if (newClassId.isEmpty ||
                        newSubjectId.isEmpty ||
                        newTeacherId.isEmpty) {
                      setDialogState(() {
                        dialogError = 'Please fill all required fields.';
                      });
                      return;
                    }
                    if (!validTimes) {
                      setDialogState(() {
                        dialogError = 'End time must be after start time.';
                      });
                      return;
                    }

                    final slot = TimetableSlot(
                      id: existing?.id,
                      instituteId: slotInstituteId,
                      academicSessionId: slotAcademicSessionId,
                      classId: newClassId,
                      subjectId: newSubjectId,
                      teacherId: newTeacherId,
                      roomName: newRoomName.trim(),
                      dayOfWeek: newDayOfWeek,
                      periodSlot: newPeriodSlot,
                      startTime: newStartTime,
                      endTime: newEndTime,
                      isLab: newIsLab,
                    );

                    try {
                      if (existing == null) {
                        await timetableStore.addSlot(
                          instituteId: slot.instituteId,
                          academicSessionId: slot.academicSessionId,
                          classId: slot.classId,
                          subjectId: slot.subjectId,
                          teacherId: slot.teacherId,
                          roomName: slot.roomName,
                          dayOfWeek: slot.dayOfWeek,
                          periodSlot: slot.periodSlot,
                          startTime: slot.startTime,
                          endTime: slot.endTime,
                          isLab: slot.isLab,
                        );
                      } else {
                        await timetableStore.updateSlot(slot);
                      }
                      if (dialogContext.mounted) {
                        Navigator.of(dialogContext).pop();
                      }
                    } on TimetableConflictException catch (e) {
                      setDialogState(() {
                        dialogError = e.message;
                      });
                    } on PermissionDeniedException catch (e) {
                      setDialogState(
                        () => dialogError =
                            'Permission denied: ${e.permissionCode}',
                      );
                    } catch (e) {
                      setDialogState(() {
                        dialogError = 'Failed to save timetable slot: $e';
                      });
                    }
                  },
                  child: const Text('Save'),
                ),
              ],
            );
          },
        );
      },
    );

    startTimeController.dispose();
    endTimeController.dispose();
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final timetableStore = context.watch<TimetableStore>();
    final instituteStore = context.watch<InstituteStore>();
    final authStore = context.watch<AuthStore>();
    final rbacStore = context.watch<RBACStore>();

    final config = TimetableViewConfig.resolve(
      authStore: authStore,
      rbacStore: rbacStore,
      permissionService: PermissionService.instance,
      instituteStore: instituteStore,
    );

    final key = _buildConfigKey(authStore, rbacStore, config);
    _ensureConfigState(key, config, instituteStore);

    // Ensure active mode is allowed for the resolved config.
    final activeMode = config.allowedModes.contains(_viewMode)
        ? _viewMode
        : (config.allowedModes.isNotEmpty
            ? config.allowedModes.first
            : TimetableViewMode.byClass);
    _viewMode = activeMode;

    // Build deduplicated, sanitized dropdown items for Session & Department.
    final sessions = _uniqueSessions(instituteStore);
    final sessionItems = _dedupeItems<String>([
      if (sessions.isNotEmpty)
        const DropdownMenuItem<String>(
          value: _kAllSessions,
          child: Text('All Sessions', overflow: TextOverflow.ellipsis),
        ),
      ...sessions.map(
        (s) => DropdownMenuItem<String>(
          value: s.id,
          child: Text(s.name, overflow: TextOverflow.ellipsis),
        ),
      ),
    ]);
    final sanitizedSessionValue =
        _sanitizeSelection<String>(_selectedSessionValue, sessionItems);
    _selectedSessionValue = sanitizedSessionValue;

    final scopedDepts = _scopedDepartments(instituteStore, config);
    final deptItems = _dedupeItems<String>([
      if (!config.isDepartmentScoped)
        const DropdownMenuItem<String>(
          value: _kAllDepartments,
          child: Text('All Departments', overflow: TextOverflow.ellipsis),
        )
      else if (scopedDepts.length > 1)
        const DropdownMenuItem<String>(
          value: _kAllDepartments,
          child: Text('My Departments', overflow: TextOverflow.ellipsis),
        ),
      ...scopedDepts.map(
        (d) => DropdownMenuItem<String>(
          value: d.id,
          child: Text('${d.code} — ${d.name}', overflow: TextOverflow.ellipsis),
        ),
      ),
    ]);
    final sanitizedDeptValue =
        _sanitizeSelection<String>(_selectedDepartmentValue, deptItems);
    _selectedDepartmentValue = sanitizedDeptValue;

    // Build scoped entity lists & sanitize selections.
    final scopedClasses = _scopedClasses(instituteStore, config);
    final classItems = _dedupeItems<String>(
      scopedClasses.map(
        (c) => DropdownMenuItem<String>(
          value: c.id,
          child: Text(c.displayName, overflow: TextOverflow.ellipsis),
        ),
      ),
    );
    _selectedClassId = _sanitizeSelection<String>(_selectedClassId, classItems);

    final teacherOptions = _scopedTeacherOptions(
      instituteStore,
      timetableStore,
      config,
    );
    final teacherItems = _dedupeItems<String>(
      teacherOptions.map(
        (t) => DropdownMenuItem<String>(
          value: t.id,
          child: Text(t.name, overflow: TextOverflow.ellipsis),
        ),
      ),
    );
    _selectedTeacherId =
        _sanitizeSelection<String>(_selectedTeacherId, teacherItems);

    final scopedRooms = _scopedRooms(timetableStore, instituteStore, config);
    final roomItems = _dedupeItems<String>(
      scopedRooms.map(
        (r) => DropdownMenuItem<String>(
          value: r,
          child: Text(r, overflow: TextOverflow.ellipsis),
        ),
      ),
    );
    _selectedRoomName = _sanitizeSelection<String>(_selectedRoomName, roomItems);

    return LayoutBuilder(
      builder: (BuildContext _, BoxConstraints constraints) {
        final isMobile = AppResponsive.isMobileWidth(constraints.maxWidth);
        final isWide = constraints.maxWidth >= _kWideBreakpoint;

        return Padding(
          padding: EdgeInsets.all(isMobile ? 12 : 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── Header: title + Add Slot ────────────────────────────────
              ResponsivePageHeader(
                title: Text(
                  'Weekly Timetable',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                actions: [
                  if (config.canManageAny)
                    OnlineActionGuard.builder(
                      builder: (context, isOnline) => FilledButton.icon(
                        key: const ValueKey('add_timetable_slot_button'),
                        onPressed: isOnline
                            ? () => _openAddEditDialog(
                                  config: config,
                                  presetClassId:
                                      activeMode == TimetableViewMode.byClass
                                          ? _selectedClassId
                                          : null,
                                  presetTeacherId:
                                      activeMode == TimetableViewMode.byTeacher
                                          ? _selectedTeacherId
                                          : (activeMode ==
                                                  TimetableViewMode.mySchedule
                                              ? config.linkedTeacher?.id
                                              : null),
                                  presetRoomName:
                                      activeMode == TimetableViewMode.room
                                          ? _selectedRoomName
                                          : null,
                                  presetDayOfWeek: _days[_selectedDayIndex],
                                )
                            : null,
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label: const Text('Add Slot'),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              // ── Mode chips (only allowedModes) ──────────────────────────
              _buildModeSelector(config, activeMode, colorScheme),
              const SizedBox(height: 10),
              // ── Filter bar (Session, Department, Mode-specific) ─────────
              _buildFilterBar(
                isMobile: isMobile,
                theme: theme,
                colorScheme: colorScheme,
                config: config,
                activeMode: activeMode,
                sessionItems: sessionItems,
                deptItems: deptItems,
                scopedDepts: scopedDepts,
                classItems: classItems,
                teacherItems: teacherItems,
                roomItems: roomItems,
                timetableStore: timetableStore,
              ),
              const SizedBox(height: 10),
              // ── Body for active mode ────────────────────────────────────
              Expanded(
                child: _buildModeContent(
                  theme: theme,
                  colorScheme: colorScheme,
                  config: config,
                  activeMode: activeMode,
                  isWide: isWide,
                  isMobile: isMobile,
                  instituteStore: instituteStore,
                  timetableStore: timetableStore,
                  scopedClasses: scopedClasses,
                  scopedRooms: scopedRooms,
                  teacherOptions: teacherOptions,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildModeSelector(
    TimetableViewConfig config,
    TimetableViewMode activeMode,
    ColorScheme colorScheme,
  ) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final mode in config.allowedModes)
          ChoiceChip(
            key: ValueKey('timetable_mode_${mode.name}'),
            avatar: Icon(
              _modeIcon(mode),
              size: 16,
              color: activeMode == mode
                  ? colorScheme.onPrimaryContainer
                  : colorScheme.onSurfaceVariant,
            ),
            label: Text(
              _modeLabel(mode),
              maxLines: 1,
              softWrap: false,
            ),
            showCheckmark: false,
            selected: activeMode == mode,
            selectedColor: colorScheme.primaryContainer,
            onSelected: (_) => setState(() => _viewMode = mode),
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
      ],
    );
  }

  Widget _buildFilterBar({
    required bool isMobile,
    required ThemeData theme,
    required ColorScheme colorScheme,
    required TimetableViewConfig config,
    required TimetableViewMode activeMode,
    required List<DropdownMenuItem<String>> sessionItems,
    required List<DropdownMenuItem<String>> deptItems,
    required List<Department> scopedDepts,
    required List<DropdownMenuItem<String>> classItems,
    required List<DropdownMenuItem<String>> teacherItems,
    required List<DropdownMenuItem<String>> roomItems,
    required TimetableStore timetableStore,
  }) {
    final controls = <Widget>[];

    if (sessionItems.isNotEmpty) {
      controls.add(
        AppDropdownButtonFormField<String>(
          key: ValueKey('filter_session_$_selectedSessionValue'),
          items: sessionItems,
          initialValue: _selectedSessionValue,
          hint: const Text('Academic Session'),
          decoration: const InputDecoration(labelText: 'Academic Session'),
          isExpanded: true,
          onChanged: (v) => setState(() {
            _selectedSessionValue = v;
            _selectedClassId = null;
            _selectedRoomName = null;
          }),
        ),
      );
    }

    if (!config.isDepartmentScoped && deptItems.isNotEmpty) {
      controls.add(
        AppDropdownButtonFormField<String>(
          key: ValueKey('filter_dept_$_selectedDepartmentValue'),
          items: deptItems,
          initialValue: _selectedDepartmentValue,
          hint: const Text('Department'),
          decoration: const InputDecoration(labelText: 'Department'),
          isExpanded: true,
          onChanged: (v) => setState(() {
            _selectedDepartmentValue = v;
            _selectedClassId = null;
            _selectedTeacherId = null;
            _selectedRoomName = null;
          }),
        ),
      );
    } else if (config.isDepartmentScoped && scopedDepts.length > 1) {
      controls.add(
        AppDropdownButtonFormField<String>(
          key: ValueKey('filter_dept_$_selectedDepartmentValue'),
          items: deptItems,
          initialValue: _selectedDepartmentValue,
          hint: const Text('Department'),
          decoration: const InputDecoration(labelText: 'Department'),
          isExpanded: true,
          onChanged: (v) => setState(() {
            _selectedDepartmentValue = v;
            _selectedClassId = null;
            _selectedTeacherId = null;
            _selectedRoomName = null;
          }),
        ),
      );
    }

    // Mode-specific primary selector
    switch (activeMode) {
      case TimetableViewMode.mySchedule:
        // Locked to linkedTeacher (no teacher dropdown).
        break;
      case TimetableViewMode.byClass:
        if (classItems.isNotEmpty) {
          controls.add(
            AppDropdownButtonFormField<String>(
              key: ValueKey('filter_class_$_selectedClassId'),
              items: classItems,
              initialValue: _selectedClassId,
              hint: const Text('Select Class'),
              decoration: const InputDecoration(labelText: 'Class'),
              isExpanded: true,
              onChanged: (v) {
                final instituteStore = context.read<InstituteStore>();
                setState(() {
                  _selectedClassId = v;
                  // Auto-inherit department and session from the selected class.
                  if (v != null && v.isNotEmpty) {
                    final cls = instituteStore.classById(v);
                    if (cls != null) {
                      if (cls.departmentId != null) {
                        _selectedDepartmentValue = cls.departmentId;
                      }
                      if (cls.academicSessionId != null) {
                        _selectedSessionValue = cls.academicSessionId;
                      }
                    }
                  }
                });
              },
            ),
          );
        }
      case TimetableViewMode.byTeacher:
        if (teacherItems.isNotEmpty) {
          controls.add(
            AppDropdownButtonFormField<String>(
              key: ValueKey('filter_teacher_$_selectedTeacherId'),
              items: teacherItems,
              initialValue: _selectedTeacherId,
              hint: const Text('Select Teacher'),
              decoration: const InputDecoration(labelText: 'Teacher'),
              isExpanded: true,
              onChanged: (v) => setState(() => _selectedTeacherId = v),
            ),
          );
        }
      case TimetableViewMode.room:
        if (roomItems.isNotEmpty) {
          controls.add(
            AppDropdownButtonFormField<String>(
              key: ValueKey('filter_room_$_selectedRoomName'),
              items: roomItems,
              initialValue: _selectedRoomName,
              hint: const Text('Select Room / Lab'),
              decoration: const InputDecoration(labelText: 'Room / Lab'),
              isExpanded: true,
              onChanged: (v) => setState(() => _selectedRoomName = v),
            ),
          );
        }
      case TimetableViewMode.live:
        break;
    }

    final chips = <Widget>[];
    if (config.isDepartmentScoped && scopedDepts.length == 1) {
      chips.add(
        InputChip(
          avatar: const Icon(Icons.lock_outline_rounded, size: 15),
          label: Text(
            scopedDepts.first.code,
            maxLines: 1,
            softWrap: false,
          ),
          onPressed: null,
          isEnabled: false,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      );
    }

    if (activeMode == TimetableViewMode.room) {
      chips.add(
        FilterChip(
          key: const ValueKey('labs_only_filter_chip'),
          label: const Text('Labs Only', maxLines: 1, softWrap: false),
          selected: _labsOnly,
          selectedColor: colorScheme.tertiaryContainer,
          onSelected: (selected) => setState(() {
            _labsOnly = selected;
            _selectedRoomName = null;
          }),
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      );
      if (_selectedRoomName != null && _selectedRoomName!.isNotEmpty) {
        final occupied = timetableStore
            .slotsForRoom(
              _selectedRoomName!,
              academicSessionId: _effectiveSessionId,
            )
            .length;
        final total = _days.length * _periods.length;
        chips.add(
          _utilizationBadge(
            label: '$occupied / $total slots occupied',
            theme: theme,
            colorScheme: colorScheme,
          ),
        );
      }
    }

    if (activeMode == TimetableViewMode.live) {
      chips.add(
        FilterChip(
          key: const ValueKey('labs_only_filter_chip'),
          label: const Text('Labs Only', maxLines: 1, softWrap: false),
          selected: _labsOnly,
          selectedColor: colorScheme.tertiaryContainer,
          onSelected: (selected) => setState(() {
            _labsOnly = selected;
          }),
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      );
    }

    if (controls.isEmpty && chips.isEmpty) {
      return const SizedBox.shrink();
    }

    if (isMobile) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < controls.length; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            controls[i],
          ],
          if (chips.isNotEmpty) ...[
            if (controls.isNotEmpty) const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: chips,
            ),
          ],
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (controls.isNotEmpty)
          Row(
            children: [
              for (var i = 0; i < controls.length; i++) ...[
                if (i > 0) const SizedBox(width: 12),
                Expanded(child: controls[i]),
              ],
            ],
          ),
        if (chips.isNotEmpty) ...[
          if (controls.isNotEmpty) const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: chips,
          ),
        ],
      ],
    );
  }

  Widget _utilizationBadge({
    required String label,
    required ThemeData theme,
    required ColorScheme colorScheme,
  }) {
    return Container(
      key: const ValueKey('room_utilization_badge'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: colorScheme.secondaryContainer.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelMedium?.copyWith(
          color: colorScheme.onSecondaryContainer,
          fontWeight: FontWeight.w600,
        ),
        maxLines: 1,
        softWrap: false,
      ),
    );
  }

  Widget _buildModeContent({
    required ThemeData theme,
    required ColorScheme colorScheme,
    required TimetableViewConfig config,
    required TimetableViewMode activeMode,
    required bool isWide,
    required bool isMobile,
    required InstituteStore instituteStore,
    required TimetableStore timetableStore,
    required List<SchoolClass> scopedClasses,
    required List<String> scopedRooms,
    required List<({String id, String name})> teacherOptions,
  }) {
    switch (activeMode) {
      case TimetableViewMode.mySchedule:
        final linked = config.linkedTeacher;
        if (linked == null) {
          return _buildEmptyState(
            icon: Icons.person_off_outlined,
            title: 'No Teacher Profile Linked',
            message:
                'Your account is not linked to an active teacher record yet.',
          );
        }
        final slots = _filterBySession(timetableStore.slotsForTeacher(linked.id));
        final summary = timetableStore.weeklySummaryForTeacher(
          linked.id,
          academicSessionId: _effectiveSessionId,
        );
        final nextSlot = timetableStore.getCurrentOrNextSlotForTeacher(
          linked.id,
          academicSessionId: _effectiveSessionId,
        );
        return Column(
          children: [
            _buildMyScheduleSummaryStrip(
              theme: theme,
              colorScheme: colorScheme,
              config: config,
              instituteStore: instituteStore,
              summary: summary,
              nextSlot: nextSlot,
              isMobile: isMobile,
            ),
            const SizedBox(height: 10),
            Expanded(
              child: isWide
                  ? _buildWideTable(
                      theme: theme,
                      colorScheme: colorScheme,
                      slots: slots,
                      instituteStore: instituteStore,
                      config: config,
                      activeMode: activeMode,
                      presetTeacherId: linked.id,
                    )
                  : _buildMobileTimetable(
                      theme: theme,
                      colorScheme: colorScheme,
                      slots: slots,
                      instituteStore: instituteStore,
                      config: config,
                      activeMode: activeMode,
                      presetTeacherId: linked.id,
                    ),
            ),
          ],
        );

      case TimetableViewMode.byClass:
        if (scopedClasses.isEmpty || _selectedClassId == null) {
          return _buildEmptyState(
            icon: Icons.class_outlined,
            title: 'No Classes Available',
            message: config.isDepartmentScoped
                ? 'No classes were found in your assigned department(s).'
                : 'No classes are available for the selected filters.',
          );
        }
        final slots = _filterBySession(
          timetableStore.slotsForClass(_selectedClassId!),
        );
        return isWide
            ? _buildWideTable(
                theme: theme,
                colorScheme: colorScheme,
                slots: slots,
                instituteStore: instituteStore,
                config: config,
                activeMode: activeMode,
                presetClassId: _selectedClassId,
              )
            : _buildMobileTimetable(
                theme: theme,
                colorScheme: colorScheme,
                slots: slots,
                instituteStore: instituteStore,
                config: config,
                activeMode: activeMode,
                presetClassId: _selectedClassId,
              );

      case TimetableViewMode.byTeacher:
        if (teacherOptions.isEmpty || _selectedTeacherId == null) {
          return _buildEmptyState(
            icon: Icons.school_outlined,
            title: 'No Teachers Available',
            message: config.isDepartmentScoped
                ? 'No active teachers found in or teaching your department(s).'
                : 'No active teachers match the selected filters.',
          );
        }
        final slots = _filterBySession(
          timetableStore.slotsForTeacher(_selectedTeacherId!),
        );
        return isWide
            ? _buildWideTable(
                theme: theme,
                colorScheme: colorScheme,
                slots: slots,
                instituteStore: instituteStore,
                config: config,
                activeMode: activeMode,
                presetTeacherId: _selectedTeacherId,
              )
            : _buildMobileTimetable(
                theme: theme,
                colorScheme: colorScheme,
                slots: slots,
                instituteStore: instituteStore,
                config: config,
                activeMode: activeMode,
                presetTeacherId: _selectedTeacherId,
              );

      case TimetableViewMode.room:
        if (scopedRooms.isEmpty || _selectedRoomName == null) {
          return _buildEmptyState(
            icon: Icons.science_outlined,
            title: _labsOnly ? 'No Labs Found' : 'No Rooms Found',
            message: _labsOnly
                ? 'No lab sessions are currently scheduled. Try turning off "Labs Only".'
                : 'No rooms or labs have scheduled timetable slots for the selected filters.',
          );
        }
        final slots = timetableStore.slotsForRoom(
          _selectedRoomName!,
          academicSessionId: _effectiveSessionId,
        );
        return isWide
            ? _buildWideTable(
                theme: theme,
                colorScheme: colorScheme,
                slots: slots,
                instituteStore: instituteStore,
                config: config,
                activeMode: activeMode,
                presetRoomName: _selectedRoomName,
              )
            : _buildMobileTimetable(
                theme: theme,
                colorScheme: colorScheme,
                slots: slots,
                instituteStore: instituteStore,
                config: config,
                activeMode: activeMode,
                presetRoomName: _selectedRoomName,
              );

      case TimetableViewMode.live:
        return _buildLiveView(
          theme: theme,
          colorScheme: colorScheme,
          config: config,
          isWide: isWide,
          instituteStore: instituteStore,
          timetableStore: timetableStore,
          scopedClasses: scopedClasses,
        );
    }
  }

  Widget _buildMyScheduleSummaryStrip({
    required ThemeData theme,
    required ColorScheme colorScheme,
    required TimetableViewConfig config,
    required InstituteStore instituteStore,
    required WeeklyTeacherSummary summary,
    required TimetableSlot? nextSlot,
    required bool isMobile,
  }) {
    final isNow = nextSlot != null && _isSlotNow(nextSlot);
    final showAttend = nextSlot != null && _canQuickAttend(nextSlot, config);

    final stats = Wrap(
      spacing: 8,
      runSpacing: 6,
      children: [
        _summaryChip(
          label: '${summary.totalPeriods} periods/wk',
          icon: Icons.calendar_today_outlined,
          color: colorScheme.primary,
        ),
        _summaryChip(
          label: '${summary.labCount} labs',
          icon: Icons.science_outlined,
          color: colorScheme.tertiary,
        ),
      ],
    );

    final nextInfo = nextSlot == null
        ? Text(
            'No upcoming classes scheduled.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          )
        : Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _pillBadge(
                label: isNow ? 'NOW' : 'NEXT',
                color: isNow ? colorScheme.secondary : colorScheme.primary,
                fontSize: 10,
              ),
              Text(
                '${instituteStore.classLabel(nextSlot.classId)} • '
                '${instituteStore.subjectById(nextSlot.subjectId)?.name ?? nextSlot.subjectId}',
                style: theme.textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                _timeRangeLabel(nextSlot),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
                maxLines: 1,
                softWrap: false,
              ),
            ],
          );

    final attendButton = showAttend
        ? FilledButton.icon(
            key: const ValueKey('my_schedule_mark_attendance_button'),
            onPressed: () => _triggerQuickAttendance(nextSlot),
            icon: const Icon(Icons.fact_check_outlined, size: 16),
            label: const Text('Mark Attendance', softWrap: false),
            style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            ),
          )
        : null;

    return Container(
      key: const ValueKey('my_schedule_summary_strip'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: colorScheme.primaryContainer.withValues(alpha: 0.25),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: isMobile
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                stats,
                const SizedBox(height: 8),
                nextInfo,
                if (attendButton != null) ...[
                  const SizedBox(height: 8),
                  attendButton,
                ],
              ],
            )
          : Row(
              children: [
                stats,
                const SizedBox(width: 12),
                Expanded(child: nextInfo),
                if (attendButton != null) ...[
                  const SizedBox(width: 12),
                  attendButton,
                ],
              ],
            ),
    );
  }

  Widget _summaryChip({
    required String label,
    required IconData icon,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontWeight: FontWeight.w600,
              fontSize: 11.5,
            ),
            maxLines: 1,
            softWrap: false,
          ),
        ],
      ),
    );
  }

  Widget _pillBadge({
    required String label,
    required Color color,
    double fontSize = 8.5,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontWeight: FontWeight.bold,
          fontSize: fontSize,
          height: 1.1,
        ),
        maxLines: 1,
        softWrap: false,
      ),
    );
  }

  Widget _buildEmptyState({
    required IconData icon,
    required String title,
    required String message,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: colorScheme.outline),
            const SizedBox(height: 12),
            Text(
              title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              message,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Today Live view (Matrix on Desktop, grouped vertical cards on Mobile)
  // ---------------------------------------------------------------------------

  Widget _buildLiveView({
    required ThemeData theme,
    required ColorScheme colorScheme,
    required TimetableViewConfig config,
    required bool isWide,
    required InstituteStore instituteStore,
    required TimetableStore timetableStore,
    required List<SchoolClass> scopedClasses,
  }) {
    final dayOfWeek = _days[_selectedDayIndex];
    final daySlots = _scopedDaySlots(
      dayOfWeek,
      timetableStore,
      instituteStore,
      config,
    );

    final isToday = _isTodaySelected(dayOfWeek);
    final currentPeriod = isToday
        ? daySlots
            .where((s) => _isSlotNow(s))
            .map((s) => s.periodSlot)
            .firstOrNull
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildDaySelector(colorScheme),
        const SizedBox(height: 10),
        Expanded(
          child: daySlots.isEmpty
              ? _buildEmptyState(
                  icon: Icons.event_busy_outlined,
                  title: 'No Classes Scheduled',
                  message:
                      'No timetable slots match ${_fullDayNames[_selectedDayIndex]} for the current filters.',
                )
              : isWide
                  ? _buildLiveDesktopMatrix(
                      theme: theme,
                      colorScheme: colorScheme,
                      config: config,
                      instituteStore: instituteStore,
                      dayOfWeek: dayOfWeek,
                      daySlots: daySlots,
                      currentPeriod: currentPeriod,
                      scopedClasses: scopedClasses,
                    )
                  : _buildLiveMobileCards(
                      theme: theme,
                      colorScheme: colorScheme,
                      config: config,
                      instituteStore: instituteStore,
                      dayOfWeek: dayOfWeek,
                      daySlots: daySlots,
                    ),
        ),
      ],
    );
  }

  Widget _buildLiveDesktopMatrix({
    required ThemeData theme,
    required ColorScheme colorScheme,
    required TimetableViewConfig config,
    required InstituteStore instituteStore,
    required int dayOfWeek,
    required List<TimetableSlot> daySlots,
    required int? currentPeriod,
    required List<SchoolClass> scopedClasses,
  }) {
    final rows = _liveShowRooms
        ? _buildLiveRoomRows(daySlots)
        : _buildLiveClassRows(daySlots, scopedClasses, instituteStore);

    return LayoutBuilder(
      builder: (context, constraints) {
        final minTableWidth =
            _kLiveRowHeaderWidth + _periods.length * _kLiveMinPeriodWidth;
        final tableWidth = constraints.maxWidth > minTableWidth
            ? constraints.maxWidth
            : minTableWidth;

        return ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Container(
            decoration: BoxDecoration(
              color: colorScheme.surface,
              border: Border.all(color: colorScheme.outlineVariant),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: tableWidth,
                child: Column(
                  children: [
                    // Header Row (P1–P7)
                    Container(
                      height: _kHeaderRowHeight,
                      color: colorScheme.surfaceContainerHighest
                          .withValues(alpha: 0.6),
                      child: Row(
                        children: [
                          SizedBox(
                            width: _kLiveRowHeaderWidth,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 10),
                              child: Text(
                                _liveShowRooms ? 'Room / Lab' : 'Class',
                                style: theme.textTheme.labelMedium?.copyWith(
                                  fontWeight: FontWeight.bold,
                                  color: colorScheme.onSurfaceVariant,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                          for (final p in _periods)
                            Expanded(
                              child: Container(
                                decoration: BoxDecoration(
                                  color: p == currentPeriod
                                      ? colorScheme.primaryContainer
                                          .withValues(alpha: 0.55)
                                      : null,
                                  border: Border(
                                    left: BorderSide(
                                      color: colorScheme.outlineVariant,
                                    ),
                                  ),
                                ),
                                child: Center(
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        'P$p',
                                        style: theme.textTheme.labelMedium
                                            ?.copyWith(
                                          fontWeight: FontWeight.bold,
                                          color: p == currentPeriod
                                              ? colorScheme.onPrimaryContainer
                                              : colorScheme.onSurfaceVariant,
                                        ),
                                      ),
                                      if (p == currentPeriod) ...[
                                        const SizedBox(width: 4),
                                        _pillBadge(
                                          label: 'NOW',
                                          color: colorScheme.primary,
                                          fontSize: 8,
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    Expanded(
                      child: ListView.builder(
                        itemCount: rows.length,
                        itemBuilder: (_, rowIdx) {
                          final row = rows[rowIdx];
                          final isLastRow = rowIdx == rows.length - 1;
                          return Container(
                            constraints: const BoxConstraints(minHeight: 70),
                            decoration: BoxDecoration(
                              border: Border(
                                bottom: isLastRow
                                    ? BorderSide.none
                                    : BorderSide(
                                        color: colorScheme.outlineVariant,
                                      ),
                              ),
                            ),
                            child: IntrinsicHeight(
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Container(
                                    width: _kLiveRowHeaderWidth,
                                    color: colorScheme.surfaceContainerHighest
                                        .withValues(alpha: 0.35),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 8,
                                    ),
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      row.label,
                                      style:
                                          theme.textTheme.bodySmall?.copyWith(
                                        fontWeight: FontWeight.bold,
                                      ),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  for (final p in _periods)
                                    Expanded(
                                      child: Container(
                                        decoration: BoxDecoration(
                                          color: p == currentPeriod
                                              ? colorScheme.primaryContainer
                                                  .withValues(alpha: 0.12)
                                              : null,
                                          border: Border(
                                            left: BorderSide(
                                              color: colorScheme.outlineVariant,
                                            ),
                                          ),
                                        ),
                                        child: _slotContentCell(
                                          slot: row.slotsByPeriod[p],
                                          dayOfWeek: dayOfWeek,
                                          periodSlot: p,
                                          theme: theme,
                                          colorScheme: colorScheme,
                                          instituteStore: instituteStore,
                                          config: config,
                                          activeMode: TimetableViewMode.live,
                                          presetClassId: row.classId,
                                          presetRoomName: row.roomName,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildLiveMobileCards({
    required ThemeData theme,
    required ColorScheme colorScheme,
    required TimetableViewConfig config,
    required InstituteStore instituteStore,
    required int dayOfWeek,
    required List<TimetableSlot> daySlots,
  }) {
    final grouped = <String, List<TimetableSlot>>{};
    for (final slot in daySlots) {
      final key = _liveShowRooms
          ? slot.roomName
          : instituteStore.classLabel(slot.classId);
      grouped.putIfAbsent(key, () => []).add(slot);
    }
    final keys = grouped.keys.toList()..sort();

    return ListView.builder(
      itemCount: keys.length,
      itemBuilder: (_, index) {
        final header = keys[index];
        final items = grouped[header]!
          ..sort((a, b) => a.periodSlot.compareTo(b.periodSlot));
        return Card(
          margin: const EdgeInsets.symmetric(vertical: 6),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      _liveShowRooms
                          ? Icons.meeting_room_outlined
                          : Icons.class_outlined,
                      size: 18,
                      color: colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        header,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    _pillBadge(
                      label: '${items.length} ${items.length == 1 ? 'slot' : 'slots'}',
                      color: colorScheme.primary,
                      fontSize: 10,
                    ),
                  ],
                ),
                const Divider(height: 16),
                for (final slot in items)
                  _buildLiveMobileSlotTile(
                    slot: slot,
                    theme: theme,
                    colorScheme: colorScheme,
                    instituteStore: instituteStore,
                    config: config,
                    dayOfWeek: dayOfWeek,
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildLiveMobileSlotTile({
    required TimetableSlot slot,
    required ThemeData theme,
    required ColorScheme colorScheme,
    required InstituteStore instituteStore,
    required TimetableViewConfig config,
    required int dayOfWeek,
  }) {
    final isLab = slot.isLab;
    final badgeColor = isLab ? colorScheme.tertiary : colorScheme.primary;
    final isNow = _isSlotNow(slot);
    final subjectName =
        instituteStore.subjectById(slot.subjectId)?.name ?? slot.subjectId;
    final teacherName =
        _teacherName(slot.teacherId, instituteStore) ?? slot.teacherId;
    final classLabel = instituteStore.classLabel(slot.classId);

    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => _handleSlotTap(
        slot: slot,
        dayOfWeek: dayOfWeek,
        periodSlot: slot.periodSlot,
        config: config,
        instituteStore: instituteStore,
      ),
      child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: badgeColor.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(8),
          border: isNow
              ? Border.all(color: colorScheme.primary, width: 1.5)
              : null,
        ),
        child: Row(
          children: [
            SizedBox(
              width: 30,
              child: Text(
                'P${slot.periodSlot}',
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: badgeColor,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          subjectName,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (isLab) ...[
                        const SizedBox(width: 4),
                        _pillBadge(label: 'LAB', color: badgeColor, fontSize: 9.5),
                      ],
                      if (isNow) ...[
                        const SizedBox(width: 4),
                        _pillBadge(
                          label: 'NOW',
                          color: colorScheme.secondary,
                          fontSize: 9.5,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Wrap(
                    spacing: 8,
                    runSpacing: 2,
                    children: [
                      if (_liveShowRooms)
                        Text(
                          classLabel,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      Text(
                        teacherName,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      Text(
                        _timeRangeLabel(slot),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                        softWrap: false,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<_LiveMatrixRow> _buildLiveClassRows(
    List<TimetableSlot> daySlots,
    List<SchoolClass> scopedClasses,
    InstituteStore instituteStore,
  ) {
    final map = <String, _LiveMatrixRow>{};
    for (final c in scopedClasses) {
      map[c.id] = _LiveMatrixRow(
        label: c.displayName,
        classId: c.id,
        slotsByPeriod: {},
      );
    }
    for (final slot in daySlots) {
      final row = map.putIfAbsent(
        slot.classId,
        () => _LiveMatrixRow(
          label: instituteStore.classLabel(slot.classId),
          classId: slot.classId,
          slotsByPeriod: {},
        ),
      );
      row.slotsByPeriod[slot.periodSlot] = slot;
    }
    return map.values.toList()
      ..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
  }

  List<_LiveMatrixRow> _buildLiveRoomRows(List<TimetableSlot> daySlots) {
    final map = <String, _LiveMatrixRow>{};
    for (final slot in daySlots) {
      final room = slot.roomName.trim();
      final key = room.toLowerCase();
      final row = map.putIfAbsent(
        key,
        () => _LiveMatrixRow(
          label: room.isEmpty ? 'Unspecified' : room,
          roomName: room,
          slotsByPeriod: {},
        ),
      );
      row.slotsByPeriod[slot.periodSlot] = slot;
    }
    return map.values.toList()
      ..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
  }

  // ---------------------------------------------------------------------------
  // Weekly Table (Desktop >= 768 px) & Mobile Period Cards (< 768 px)
  // ---------------------------------------------------------------------------

  Widget _buildWideTable({
    required ThemeData theme,
    required ColorScheme colorScheme,
    required List<TimetableSlot> slots,
    required InstituteStore instituteStore,
    required TimetableViewConfig config,
    required TimetableViewMode activeMode,
    String? presetClassId,
    String? presetTeacherId,
    String? presetRoomName,
  }) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Container(
        decoration: BoxDecoration(
          color: colorScheme.surface,
          border: Border.all(color: colorScheme.outlineVariant, width: 1),
        ),
        child: Column(
          children: [
            _buildHeaderRow(theme, colorScheme),
            const Divider(height: 1),
            Expanded(
              child: Column(
                children: List.generate(
                  _periods.length,
                  (index) => Expanded(
                    child: _buildPeriodRow(
                      _periods[index],
                      slots,
                      theme,
                      colorScheme,
                      instituteStore,
                      config,
                      activeMode,
                      isLast: index == _periods.length - 1,
                      presetClassId: presetClassId,
                      presetTeacherId: presetTeacherId,
                      presetRoomName: presetRoomName,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMobileTimetable({
    required ThemeData theme,
    required ColorScheme colorScheme,
    required List<TimetableSlot> slots,
    required InstituteStore instituteStore,
    required TimetableViewConfig config,
    required TimetableViewMode activeMode,
    String? presetClassId,
    String? presetTeacherId,
    String? presetRoomName,
  }) {
    final dayOfWeek = _days[_selectedDayIndex];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildDaySelector(colorScheme),
        const SizedBox(height: 10),
        Expanded(
          child: ListView.builder(
            itemCount: _periods.length,
            itemBuilder: (_, index) {
              final period = _periods[index];
              final slot = _slotAtOrNull(slots, dayOfWeek, period);
              return _buildPeriodCard(
                dayOfWeek: dayOfWeek,
                period: period,
                slot: slot,
                theme: theme,
                colorScheme: colorScheme,
                instituteStore: instituteStore,
                config: config,
                activeMode: activeMode,
                presetClassId: presetClassId,
                presetTeacherId: presetTeacherId,
                presetRoomName: presetRoomName,
              );
            },
          ),
        ),
      ],
    );
  }

  /// Six pill chips (Mon–Sat) with compact padding so all fit cleanly on 360 dp.
  Widget _buildDaySelector(ColorScheme colorScheme) {
    return SizedBox(
      height: 40,
      child: Row(
        children: List.generate(_days.length, (index) {
          final selected = _selectedDayIndex == index;
          return Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: ChoiceChip(
                label: Center(
                  child: Text(
                    _dayNames[index],
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.visible,
                  ),
                ),
                showCheckmark: false,
                labelPadding: EdgeInsets.zero,
                padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                selected: selected,
                onSelected: (_) => setState(() => _selectedDayIndex = index),
                selectedColor: colorScheme.primaryContainer,
                labelStyle: TextStyle(
                  color: selected
                      ? colorScheme.onPrimaryContainer
                      : colorScheme.onSurfaceVariant,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  fontSize: 12,
                ),
              ),
            ),
          );
        }),
      ),
    );
  }

  /// One period card (P1–P7) for the currently selected day (mobile).
  Widget _buildPeriodCard({
    required int dayOfWeek,
    required int period,
    required TimetableSlot? slot,
    required ThemeData theme,
    required ColorScheme colorScheme,
    required InstituteStore instituteStore,
    required TimetableViewConfig config,
    required TimetableViewMode activeMode,
    String? presetClassId,
    String? presetTeacherId,
    String? presetRoomName,
  }) {
    final isLab = slot?.isLab ?? false;
    final badgeColor = isLab ? colorScheme.tertiary : colorScheme.primary;
    final filled = slot != null;
    final isNow = filled && _isSlotNow(slot);
    final canManageCell = _canManageSlot(
      slot,
      config,
      instituteStore,
      classIdContext: presetClassId,
    );

    final lines = filled
        ? _cellLinesForMode(
            slot: slot,
            mode: activeMode,
            instituteStore: instituteStore,
          )
        : null;

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      color: filled ? badgeColor.withValues(alpha: 0.08) : null,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: isNow
            ? BorderSide(color: colorScheme.primary, width: 1.5)
            : BorderSide.none,
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: (filled || canManageCell)
            ? () => _handleSlotTap(
                  slot: slot,
                  dayOfWeek: dayOfWeek,
                  periodSlot: period,
                  config: config,
                  instituteStore: instituteStore,
                  presetClassId: presetClassId,
                  presetTeacherId: presetTeacherId,
                  presetRoomName: presetRoomName,
                )
            : null,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: 12,
            vertical: filled ? 8 : 6,
          ),
          child: Row(
            children: [
              SizedBox(
                width: 34,
                child: Center(
                  child: Text(
                    'P$period',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: filled ? badgeColor : colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: filled
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  lines!.primary,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (isLab) ...[
                                const SizedBox(width: 6),
                                _pillBadge(
                                  label: 'LAB',
                                  color: badgeColor,
                                  fontSize: 10,
                                ),
                              ],
                              if (isNow) ...[
                                const SizedBox(width: 6),
                                _pillBadge(
                                  label: 'NOW',
                                  color: colorScheme.secondary,
                                  fontSize: 10,
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 8,
                            runSpacing: 2,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                lines.secondary,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              if (lines.tertiary != null)
                                Text(
                                  lines.tertiary!,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              Text(
                                lines.time,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                  fontWeight: FontWeight.w500,
                                ),
                                softWrap: false,
                                maxLines: 1,
                              ),
                            ],
                          ),
                        ],
                      )
                    : Row(
                        children: [
                          Text(
                            'Free',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const Spacer(),
                          if (canManageCell)
                            Tooltip(
                              message: 'Add slot',
                              child: Icon(
                                Icons.add_circle_outline_rounded,
                                color: colorScheme.primary,
                                size: 20,
                              ),
                            ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeaderRow(ThemeData theme, ColorScheme colorScheme) {
    final style = (theme.textTheme.labelLarge ?? const TextStyle()).copyWith(
      fontWeight: FontWeight.bold,
      color: colorScheme.onSurfaceVariant,
    );
    return Container(
      height: _kHeaderRowHeight,
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
      ),
      child: Row(
        children: [
          SizedBox(
            width: _kPeriodColumnWidth,
            child: Center(
              child: Text(
                'Period',
                style: style.copyWith(fontSize: 11),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          for (final day in _days)
            Expanded(
              child: Center(
                child: Text(
                  _dayNames[_days.indexOf(day)],
                  style: style.copyWith(
                    color: _isTodaySelected(day)
                        ? colorScheme.primary
                        : colorScheme.onSurfaceVariant,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildPeriodRow(
    int period,
    List<TimetableSlot> slots,
    ThemeData theme,
    ColorScheme colorScheme,
    InstituteStore instituteStore,
    TimetableViewConfig config,
    TimetableViewMode activeMode, {
    required bool isLast,
    String? presetClassId,
    String? presetTeacherId,
    String? presetRoomName,
  }) {
    return Row(
      children: [
        SizedBox(
          width: _kPeriodColumnWidth,
          child: _periodLabelCell(period, theme, colorScheme, isLast: isLast),
        ),
        for (final day in _days)
          Expanded(
            child: _slotCell(
              slot: _slotAtOrNull(slots, day, period),
              dayOfWeek: day,
              periodSlot: period,
              theme: theme,
              colorScheme: colorScheme,
              instituteStore: instituteStore,
              config: config,
              activeMode: activeMode,
              isLastColumn: day == _days.last,
              isLastRow: isLast,
              presetClassId: presetClassId,
              presetTeacherId: presetTeacherId,
              presetRoomName: presetRoomName,
            ),
          ),
      ],
    );
  }

  Widget _periodLabelCell(
    int period,
    ThemeData theme,
    ColorScheme colorScheme, {
    required bool isLast,
  }) {
    return _tableCell(
      drawRightBorder: true,
      drawBottomBorder: !isLast,
      borderColor: colorScheme.outlineVariant,
      fillColor: colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
      child: Center(
        child: Text(
          'P$period',
          style: theme.textTheme.labelSmall?.copyWith(
            fontWeight: FontWeight.w600,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }

  Widget _tableCell({
    required Widget child,
    required Color? fillColor,
    required Color borderColor,
    required bool drawRightBorder,
    required bool drawBottomBorder,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: fillColor,
        border: Border(
          right: drawRightBorder
              ? BorderSide(width: 1, color: borderColor)
              : BorderSide.none,
          bottom: drawBottomBorder
              ? BorderSide(width: 1, color: borderColor)
              : BorderSide.none,
        ),
      ),
      child: child,
    );
  }

  Widget _slotCell({
    required TimetableSlot? slot,
    required int dayOfWeek,
    required int periodSlot,
    required ThemeData theme,
    required ColorScheme colorScheme,
    required InstituteStore instituteStore,
    required TimetableViewConfig config,
    required TimetableViewMode activeMode,
    required bool isLastColumn,
    required bool isLastRow,
    String? presetClassId,
    String? presetTeacherId,
    String? presetRoomName,
  }) {
    final isLab = slot?.isLab ?? false;
    final badgeColor = isLab ? colorScheme.tertiary : colorScheme.primary;
    final fillColor = slot != null
        ? badgeColor.withValues(alpha: 0.10)
        : colorScheme.surfaceContainerLowest.withValues(alpha: 0.5);

    return _tableCell(
      drawRightBorder: !isLastColumn,
      drawBottomBorder: !isLastRow,
      borderColor: colorScheme.outlineVariant,
      fillColor: fillColor,
      child: _slotContentCell(
        slot: slot,
        dayOfWeek: dayOfWeek,
        periodSlot: periodSlot,
        theme: theme,
        colorScheme: colorScheme,
        instituteStore: instituteStore,
        config: config,
        activeMode: activeMode,
        presetClassId: presetClassId,
        presetTeacherId: presetTeacherId,
        presetRoomName: presetRoomName,
      ),
    );
  }

  Widget _slotContentCell({
    required TimetableSlot? slot,
    required int dayOfWeek,
    required int periodSlot,
    required ThemeData theme,
    required ColorScheme colorScheme,
    required InstituteStore instituteStore,
    required TimetableViewConfig config,
    required TimetableViewMode activeMode,
    String? presetClassId,
    String? presetTeacherId,
    String? presetRoomName,
  }) {
    final filled = slot != null;
    final isLab = slot?.isLab ?? false;
    final badgeColor = isLab ? colorScheme.tertiary : colorScheme.primary;
    final isNow = filled && _isSlotNow(slot);
    final canManageCell = _canManageSlot(
      slot,
      config,
      instituteStore,
      classIdContext: presetClassId,
    );

    final lines = filled
        ? _cellLinesForMode(
            slot: slot,
            mode: activeMode,
            instituteStore: instituteStore,
          )
        : null;

    return InkWell(
      borderRadius: BorderRadius.zero,
      onTap: (filled || canManageCell)
          ? () => _handleSlotTap(
                slot: slot,
                dayOfWeek: dayOfWeek,
                periodSlot: periodSlot,
                config: config,
                instituteStore: instituteStore,
                presetClassId: presetClassId,
                presetTeacherId: presetTeacherId,
                presetRoomName: presetRoomName,
              )
          : null,
      hoverColor: filled
          ? null
          : colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
      child: !filled
          ? const Center(
              child: Text(
                '—',
                style: TextStyle(fontSize: 18, color: Colors.grey),
              ),
            )
          : Container(
              decoration: BoxDecoration(
                color: activeMode == TimetableViewMode.live
                    ? badgeColor.withValues(alpha: 0.10)
                    : null,
                border: isNow
                    ? Border.all(color: colorScheme.primary, width: 1.5)
                    : null,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          lines!.primary,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            fontSize: 10.5,
                            height: 1.15,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (isLab) ...[
                        const SizedBox(width: 3),
                        _pillBadge(label: 'LAB', color: badgeColor, fontSize: 8),
                      ],
                      if (isNow) ...[
                        const SizedBox(width: 3),
                        _pillBadge(
                          label: 'NOW',
                          color: colorScheme.secondary,
                          fontSize: 8,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 1.5),
                  Text(
                    lines.secondary,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 9.5,
                      height: 1.15,
                      color: colorScheme.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (lines.tertiary != null) ...[
                    const SizedBox(height: 1),
                    Text(
                      lines.tertiary!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 9,
                        height: 1.15,
                        color: colorScheme.onSurfaceVariant,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                  const SizedBox(height: 1),
                  Text(
                    lines.time,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 8.5,
                      height: 1.15,
                      color: colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w500,
                    ),
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
    );
  }

  /// Resolves cell text lines so desktop and mobile views have full parity
  /// across every role and view mode.
  _SlotCellLines _cellLinesForMode({
    required TimetableSlot slot,
    required TimetableViewMode mode,
    required InstituteStore instituteStore,
  }) {
    final subjectName =
        instituteStore.subjectById(slot.subjectId)?.name ?? slot.subjectId;
    final classLabel = instituteStore.classLabel(slot.classId);
    final teacherName =
        _teacherName(slot.teacherId, instituteStore) ?? slot.teacherId;
    final time = _timeRangeLabel(slot);

    switch (mode) {
      case TimetableViewMode.mySchedule:
      case TimetableViewMode.byTeacher:
        // Never repeat the teacher's own name inside their schedule cells.
        return _SlotCellLines(
          primary: subjectName,
          secondary: classLabel,
          tertiary: null,
          time: time,
        );
      case TimetableViewMode.room:
        return _SlotCellLines(
          primary: classLabel,
          secondary: teacherName,
          tertiary: subjectName,
          time: time,
        );
      case TimetableViewMode.byClass:
        return _SlotCellLines(
          primary: subjectName,
          secondary: teacherName,
          tertiary: null,
          time: time,
        );
      case TimetableViewMode.live:
        return _SlotCellLines(
          primary: subjectName,
          secondary: teacherName,
          tertiary: null,
          time: time,
        );
    }
  }
}

class _SlotCellLines {
  const _SlotCellLines({
    required this.primary,
    required this.secondary,
    required this.tertiary,
    required this.time,
  });

  final String primary;
  final String secondary;
  final String? tertiary;
  final String time;
}

class _LiveMatrixRow {
  _LiveMatrixRow({
    required this.label,
    required this.slotsByPeriod,
    this.classId,
    this.roomName,
  });

  final String label;
  final String? classId;
  final String? roomName;
  final Map<int, TimetableSlot> slotsByPeriod;
}
