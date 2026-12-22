import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/models/timetable_slot.dart';
import 'package:attendance_app/core/repositories/timetable_repository.dart';
import 'package:attendance_app/core/services/permission_service.dart';
import 'package:attendance_app/core/state/auth_store.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/state/rbac_store.dart';
import 'package:attendance_app/core/state/timetable_store.dart';
import 'package:attendance_app/core/utils/responsive.dart';
import 'package:attendance_app/core/widgets/permission_guard.dart';
import 'package:attendance_app/core/widgets/themed_dropdown.dart';

/// Weekly Class & Lab Timetable page.
///
/// Displays a weekly schedule (Mon–Sat) across 7 periods (P1–P7) in a compact
/// bordered table, with filter toggles by Class or Teacher. Slots are
/// colour-coded with a Lab vs Theory badge. Add/Edit is gated by
/// [PermissionCodes.timetableManage].
///
/// On wide screens the table fills the available viewport height on a single
/// screen (no vertical scrolling). On narrow screens it renders day tabs
/// with a vertical period list, so nothing overflows horizontally.
class TimetableContent extends StatefulWidget {
  const TimetableContent({super.key});

  @override
  State<TimetableContent> createState() => _TimetableContentState();
}

class _TimetableContentState extends State<TimetableContent> {
  static const _days = <int>[1, 2, 3, 4, 5, 6]; // Monday–Saturday
  static const _periods = <int>[1, 2, 3, 4, 5, 6, 7]; // P1–P7

  static const _dayNames = <String>[
    'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat',
  ];

  /// Width of the narrow period column (P1–P7 / header).
  static const double _kPeriodColumnWidth = 64;
  /// Height of the compact day header row (Mon–Sat).
  static const double _kHeaderRowHeight = 38;

  /// Breakpoint above which the single-screen desktop table is used.
  static const double _kWideBreakpoint = AppResponsive.desktopBreakpoint;

  String _filterMode = 'class'; // 'class' | 'teacher'
  String? _selectedClassId;
  String? _selectedTeacherId;
  bool _isLoading = true;

  /// Index of the currently selected day on mobile (0 = Mon … 5 = Sat).
  /// Defaults to today's weekday; Sunday falls back to Monday.
  int _selectedDayIndex = 0;

  @override
  void initState() {
    super.initState();
    final today = DateTime.now().weekday - 1; // 0 = Mon … 6 = Sun
    _selectedDayIndex = today > 5 ? 0 : today; // Sunday -> Monday
    _load();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    try {
      final store = context.read<TimetableStore>();
      await store.init();
      if (!mounted) return;
      final instituteStore = context.read<InstituteStore>();
      await instituteStore.init();
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _selectedClassId = instituteStore.classes.isNotEmpty
            ? instituteStore.classes.first.id
            : null;
        _selectedTeacherId = instituteStore.teachers.isNotEmpty
            ? instituteStore.teachers.first.id
            : null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
    }
  }

  List<TimetableSlot> _getFilteredSlots(TimetableStore store) {
    if (_filterMode == 'class' && _selectedClassId != null) {
      return store.slotsForClass(_selectedClassId!);
    }
    if (_filterMode == 'teacher' && _selectedTeacherId != null) {
      return store.slotsForTeacher(_selectedTeacherId!);
    }
    return store.slots;
  }

  TimetableSlot? _slotAtOrNull(List<TimetableSlot> slots, int dayOfWeek, int periodSlot) {
    for (final s in slots) {
      if (s.dayOfWeek == dayOfWeek && s.periodSlot == periodSlot) {
        return s;
      }
    }
    return null;
  }

  Future<void> _openAddEditDialog({
    TimetableSlot? existing,
    int? presetDayOfWeek,
    int? presetPeriodSlot,
  }) async {
    final instituteStore = context.read<InstituteStore>();
    final timetableStore = context.read<TimetableStore>();

    final classItems = <DropdownMenuItem<String>>[];
    for (final c in instituteStore.classes) {
      classItems.add(
        DropdownMenuItem<String>(value: c.id, child: Text(c.displayName)),
      );
    }

    final subjectItems = <DropdownMenuItem<String>>[];
    for (final s in instituteStore.subjects) {
      subjectItems.add(
        DropdownMenuItem<String>(
          value: s.id,
          child: Text('${s.name} (${s.code})'),
        ),
      );
    }

    final teacherItems = <DropdownMenuItem<String>>[];
    for (final t in instituteStore.teachers
        .where((t) => t.isActive && !t.isDeleted)) {
      teacherItems.add(
        DropdownMenuItem<String>(value: t.id, child: Text(t.name)),
      );
    }

    String newClassId = existing?.classId ??
        _selectedClassId ??
        (instituteStore.classes.isNotEmpty ? instituteStore.classes.first.id : '');
    String newSubjectId = existing?.subjectId ??
        (instituteStore.subjects.isNotEmpty ? instituteStore.subjects.first.id : '');
    String newTeacherId = existing?.teacherId ??
        _selectedTeacherId ??
        (teacherItems.isNotEmpty ? teacherItems.first.value! : '');
    String newRoomName = existing?.roomName ?? '';
    int newDayOfWeek = existing?.dayOfWeek ??
        presetDayOfWeek ??
        DateTime.now().weekday.clamp(1, 6);
    int newPeriodSlot = existing?.periodSlot ?? presetPeriodSlot ?? 1;
    String newStartTime = existing?.startTime ?? '09:00';
    String newEndTime = existing?.endTime ?? '09:50';
    bool newIsLab = existing?.isLab ?? false;
    String? dialogError;

    final startTimeController = TextEditingController(text: newStartTime);
    final endTimeController = TextEditingController(text: newEndTime);
    final roomController = TextEditingController(text: newRoomName);

    TimeOfDay parseTime(String hhMm) {
      final parts = hhMm.split(':');
      final h = parts.isNotEmpty ? int.tryParse(parts[0]) ?? 9 : 9;
      final m = parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0;
      return TimeOfDay(hour: h, minute: m);
    }

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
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
                              color: Theme.of(ctx).colorScheme.errorContainer.withValues(alpha: 0.5),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: Theme.of(ctx).colorScheme.error),
                            ),
                            child: Row(
                              children: [
                                Icon(Icons.error_outline_rounded,
                                    color: Theme.of(ctx).colorScheme.error, size: 20),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    dialogError!,
                                    style: TextStyle(
                                      color: Theme.of(ctx).colorScheme.error,
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        AppDropdownButtonFormField<String>(
                          items: classItems,
                          isExpanded: true,
                          initialValue: newClassId.isNotEmpty ? newClassId : null,
                          hint: const Text('Class'),
                          onChanged: (v) =>
                              setDialogState(() => newClassId = v ?? ''),
                          decoration: const InputDecoration(labelText: 'Class *'),
                        ),
                        const SizedBox(height: 10),
                        AppDropdownButtonFormField<String>(
                          items: subjectItems,
                          isExpanded: true,
                          initialValue: newSubjectId.isNotEmpty ? newSubjectId : null,
                          hint: const Text('Subject'),
                          onChanged: (v) =>
                              setDialogState(() => newSubjectId = v ?? ''),
                          decoration: const InputDecoration(labelText: 'Subject *'),
                        ),
                        const SizedBox(height: 10),
                        AppDropdownButtonFormField<String>(
                          items: teacherItems,
                          isExpanded: true,
                          initialValue: newTeacherId.isNotEmpty ? newTeacherId : null,
                          hint: const Text('Teacher'),
                          onChanged: (v) =>
                              setDialogState(() => newTeacherId = v ?? ''),
                          decoration: const InputDecoration(labelText: 'Teacher *'),
                        ),
                        const SizedBox(height: 10),
                        ResponsiveFormRow(
                          spacing: 10,
                          runSpacing: 10,
                          children: [
                            AppDropdownButtonFormField<int>(
                              isExpanded: true,
                              items: _days
                                  .map((d) => DropdownMenuItem<int>(
                                        value: d,
                                        child: Text(
                                          _dayNames[_days.indexOf(d)],
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ))
                                  .toList(),
                              initialValue: newDayOfWeek,
                              onChanged: (v) =>
                                  setDialogState(() => newDayOfWeek = v ?? 1),
                              decoration: const InputDecoration(labelText: 'Day *'),
                            ),
                            AppDropdownButtonFormField<int>(
                              isExpanded: true,
                              items: _periods
                                  .map((p) => DropdownMenuItem<int>(
                                        value: p,
                                        child: Text(
                                          'Period $p',
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ))
                                  .toList(),
                              initialValue: newPeriodSlot,
                              onChanged: (v) =>
                                  setDialogState(() => newPeriodSlot = v ?? 1),
                              decoration: const InputDecoration(
                                labelText: 'Period *',
                              ),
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
                                  });
                                }
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        TextFormField(
                          controller: roomController,
                          decoration: const InputDecoration(
                            labelText: 'Room / Lab Name *',
                            hintText: 'Room 4 / Comp Lab A',
                          ),
                          onChanged: (v) => newRoomName = v.trim(),
                        ),
                        const SizedBox(height: 10),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Lab Session'),
                          subtitle: const Text('Distinguish practical lab from theory'),
                          value: newIsLab,
                          onChanged: (v) => setDialogState(() => newIsLab = v),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              actions: [
                if (existing != null)
                  TextButton.icon(
                    onPressed: () async {
                      try {
                        await timetableStore.deleteSlot(existing.id);
                        if (dialogContext.mounted) {
                          Navigator.of(dialogContext).pop();
                        }
                      } on PermissionDeniedException catch (e) {
                        setDialogState(() =>
                            dialogError = 'Permission denied: ${e.permissionCode}');
                      } catch (e) {
                        setDialogState(() => dialogError = e.toString());
                      }
                    },
                    icon: Icon(Icons.delete_outline_rounded,
                        color: Theme.of(ctx).colorScheme.error),
                    label: Text(
                      'Delete',
                      style: TextStyle(color: Theme.of(ctx).colorScheme.error),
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
                        newTeacherId.isEmpty ||
                        newRoomName.isEmpty) {
                      setDialogState(() {
                        dialogError = 'Please fill all required fields.';
                      });
                      return;
                    }

                    final slot = TimetableSlot(
                      id: existing?.id,
                      instituteId: AppConstants.defaultInstituteId,
                      academicSessionId:
                          instituteStore.currentAcademicSession?.id,
                      classId: newClassId,
                      subjectId: newSubjectId,
                      teacherId: newTeacherId,
                      roomName: newRoomName,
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
                      setDialogState(() =>
                          dialogError = 'Permission denied: ${e.permissionCode}');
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
    roomController.dispose();
  }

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
    final canManage = authStore.currentUser != null &&
        rbacStore.hasPermission(PermissionCodes.timetableManage);

    final filteredSlots = _getFilteredSlots(timetableStore);

    return LayoutBuilder(
      builder: (BuildContext _, BoxConstraints constraints) {
        final isMobile = AppResponsive.isMobileWidth(constraints.maxWidth);
        final isWide = constraints.maxWidth >= _kWideBreakpoint;
        final dropdownWidget = _filterMode == 'class'
            ? AppDropdownButtonFormField<String>(
                items: instituteStore.classes
                    .map(
                      (c) => DropdownMenuItem<String>(
                        value: c.id,
                        child: Text(
                          c.displayName,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                initialValue: _selectedClassId,
                hint: const Text('Select Class'),
                onChanged: (v) => setState(() => _selectedClassId = v),
                decoration: const InputDecoration(labelText: 'Class'),
                isExpanded: true,
              )
            : AppDropdownButtonFormField<String>(
                items: instituteStore.teachers
                    .where((t) => t.isActive && !t.isDeleted)
                    .map(
                      (t) => DropdownMenuItem<String>(
                        value: t.id,
                        child: Text(
                          t.name,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                initialValue: _selectedTeacherId,
                hint: const Text('Select Teacher'),
                onChanged: (v) => setState(() => _selectedTeacherId = v),
                decoration: const InputDecoration(labelText: 'Teacher'),
                isExpanded: true,
              );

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
                  PermissionGuard(
                    permission: PermissionCodes.timetableManage,
                    child: FilledButton.icon(
                      onPressed: () => _openAddEditDialog(),
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('Add Slot'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              // ── Filter bar: mode toggle + class/teacher dropdown ────────
              if (isMobile) ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Text('Filter by:',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                    ChoiceChip(
                      label: const Text('Class'),
                      selected: _filterMode == 'class',
                      onSelected: (_) => setState(() => _filterMode = 'class'),
                    ),
                    ChoiceChip(
                      label: const Text('Teacher'),
                      selected: _filterMode == 'teacher',
                      onSelected: (_) => setState(() => _filterMode = 'teacher'),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                dropdownWidget,
              ] else
                Row(
                  children: [
                    const Text('Filter by: ',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: const Text('Class'),
                      selected: _filterMode == 'class',
                      onSelected: (_) => setState(() => _filterMode = 'class'),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: const Text('Teacher'),
                      selected: _filterMode == 'teacher',
                      onSelected: (_) => setState(() => _filterMode = 'teacher'),
                    ),
                    const SizedBox(width: 16),
                    Flexible(child: dropdownWidget),
                  ],
                ),
              const SizedBox(height: 14),
              // ── 7-period timetable table (responsive) ───────────────────
              Expanded(
                child: isWide
                    ? _buildWideTable(
                        theme,
                        colorScheme,
                        filteredSlots,
                        instituteStore,
                        canManage,
                      )
                    : _buildMobileTimetable(
                        theme,
                        colorScheme,
                        filteredSlots,
                        instituteStore,
                        canManage,
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildWideTable(
    ThemeData theme,
    ColorScheme colorScheme,
    List<TimetableSlot> slots,
    InstituteStore instituteStore,
    bool canManage,
  ) {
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
                      canManage,
                      isLast: index == _periods.length - 1,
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

  /// Mobile (maxWidth < 768): day tabs (Mon–Sat) plus a vertical P1–P7 list
  /// for the selected day, with zero horizontal scrolling.
  Widget _buildMobileTimetable(
    ThemeData theme,
    ColorScheme colorScheme,
    List<TimetableSlot> slots,
    InstituteStore instituteStore,
    bool canManage,
  ) {
    final dayOfWeek = _days[_selectedDayIndex];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        Text(
          'Day',
          style: theme.textTheme.labelSmall?.copyWith(
            fontWeight: FontWeight.w600,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 6),
        _buildDaySelector(colorScheme),
        const SizedBox(height: 14),
        Expanded(
          child: ListView.builder(
            itemCount: _periods.length,
            itemBuilder: (_, index) {
              final period = _periods[index];
              final slot = _slotAtOrNull(slots, dayOfWeek, period);
              return _buildPeriodCard(
                period: period,
                slot: slot,
                theme: theme,
                colorScheme: colorScheme,
                instituteStore: instituteStore,
                canManage: canManage,
              );
            },
          ),
        ),
      ],
    );
  }

  /// Day selector: six pill chips (Mon–Sat) with compact padding so all fit cleanly on 360 dp.
  Widget _buildDaySelector(ColorScheme colorScheme) {
    return SizedBox(
      height: 44,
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

  /// One period card (P1–P7) for the currently selected day.
  Widget _buildPeriodCard({
    required int period,
    required TimetableSlot? slot,
    required ThemeData theme,
    required ColorScheme colorScheme,
    required InstituteStore instituteStore,
    required bool canManage,
  }) {
    final dayOfWeek = _days[_selectedDayIndex];
    final isLab = slot?.isLab ?? false;
    final badgeColor = isLab ? colorScheme.tertiary : colorScheme.primary;
    final filled = slot != null;

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 5),
      color: filled ? badgeColor.withValues(alpha: 0.08) : null,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: canManage
            ? () => _openAddEditDialog(
                  existing: slot,
                  presetDayOfWeek: dayOfWeek,
                  presetPeriodSlot: period,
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
                      color: filled
                          ? badgeColor
                          : colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (filled) ...[
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              instituteStore.subjectById(slot.subjectId)?.name ??
                                  slot.subjectId,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: badgeColor.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              isLab ? 'LAB' : 'THEORY',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: badgeColor,
                                fontWeight: FontWeight.bold,
                                fontSize: 10,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 8,
                        runSpacing: 2,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            _filterMode == 'teacher'
                                ? instituteStore.classLabel(slot.classId)
                                : (_teacherName(slot.teacherId, instituteStore) ??
                                    slot.teacherId),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            '${slot.formattedStartTime}-${slot.formattedEndTime}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                              fontWeight: FontWeight.w500,
                            ),
                            softWrap: false,
                            maxLines: 1,
                          ),
                          Text(
                            slot.roomName,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ] else ...[
                      Row(
                        children: [
                          Text(
                            'Free',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const Spacer(),
                          if (canManage)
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
                    ],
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
    final baseStyle = theme.textTheme.labelLarge ??
        const TextStyle();
    final style = baseStyle.copyWith(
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
                  style: style,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// A single period row: narrow period label cell (P1–P7) followed by the
  /// six day cells, which share the remaining width equally.
  Widget _buildPeriodRow(
    int period,
    List<TimetableSlot> slots,
    ThemeData theme,
    ColorScheme colorScheme,
    InstituteStore instituteStore,
    bool canManage, {
    required bool isLast,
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
              slots: slots,
              dayOfWeek: day,
              periodSlot: period,
              theme: theme,
              colorScheme: colorScheme,
              instituteStore: instituteStore,
              canManage: canManage,
              isLastColumn: day == _days.last,
              isLastRow: isLast,
            ),
          ),
      ],
    );
  }

  /// Narrow period column cell (P1–P7), tinted like the header band.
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

  /// Table cell with hairline right/bottom dividers only. The enclosing card
  /// provides the outer frame, so adjacent cells never double up borders.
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
    required List<TimetableSlot> slots,
    required int dayOfWeek,
    required int periodSlot,
    required ThemeData theme,
    required ColorScheme colorScheme,
    required InstituteStore instituteStore,
    required bool canManage,
    required bool isLastColumn,
    required bool isLastRow,
  }) {
    final slot = _slotAtOrNull(slots, dayOfWeek, periodSlot);
    final isLab = slot?.isLab ?? false;
    final badgeColor = isLab ? colorScheme.tertiary : colorScheme.primary;

    final filled = slot != null;
    final fillColor = filled
        ? badgeColor.withValues(alpha: 0.10)
        : colorScheme.surfaceContainerLowest.withValues(alpha: 0.5);

    return _tableCell(
      drawRightBorder: !isLastColumn,
      drawBottomBorder: !isLastRow,
      borderColor: colorScheme.outlineVariant,
      fillColor: fillColor,
      child: InkWell(
        borderRadius: BorderRadius.zero,
        onTap: canManage
            ? () => _openAddEditDialog(
                  existing: slot,
                  presetDayOfWeek: dayOfWeek,
                  presetPeriodSlot: periodSlot,
                )
            : null,
        hoverColor: filled
            ? null
            : colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
        child: slot == null
            ? const Center(
                child: Text(
                  '—',
                  style: TextStyle(fontSize: 20, color: Colors.grey),
                ),
              )
            : Padding(
                padding: const EdgeInsets.all(7),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: badgeColor.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        isLab ? 'LAB' : 'THEORY',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: badgeColor,
                          fontWeight: FontWeight.bold,
                          fontSize: 9,
                        ),
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      instituteStore.subjectById(slot.subjectId)?.name ??
                          slot.subjectId,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        fontSize: 11,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _teacherName(slot.teacherId, instituteStore) ??
                          slot.teacherId,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 9,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      slot.roomName,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 9,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
      ),
    );
  }

  String? _teacherName(String teacherId, InstituteStore instituteStore) {
    if (teacherId.isEmpty) return null;
    for (final t in instituteStore.teachers) {
      if (t.id == teacherId) return t.name;
    }
    return null;
  }
}
