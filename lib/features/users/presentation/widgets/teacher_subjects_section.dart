import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/state/institute_store.dart';

/// Reusable teacher subject assignment section.
///
/// Works identically in both [UnifiedUserDialog] and [EditTeacherDialog].
/// Filters/prioritizes subjects by [selectedClassId], shows an amber warning
/// badge on subjects already owned by a different teacher, and displays a
/// "N selected" count badge.
class TeacherSubjectsSection extends StatefulWidget {
  const TeacherSubjectsSection({
    super.key,
    required this.subjects,
    required this.initialSelectedIds,
    this.selectedClassId,
    this.teacherId,
    this.teacherName,
    this.showAllClasses = false,
    this.onChanged,
    this.label = 'Assign Subjects',
    this.helperText,
    this.store,
  });

  final List<Subject> subjects;
  final Set<String> initialSelectedIds;
  final String? selectedClassId;
  final String? teacherId;
  final String? teacherName;
  final bool showAllClasses;
  final ValueChanged<Set<String>>? onChanged;
  final String label;
  final String? helperText;
  final InstituteStore? store;

  @override
  State<TeacherSubjectsSection> createState() => _TeacherSubjectsSectionState();
}

class _TeacherSubjectsSectionState extends State<TeacherSubjectsSection> {
  late final Set<String> _selectedIds;
  late bool _showAllClasses;
  InstituteStore? get _effectiveStore {
    if (widget.store != null) return widget.store;
    try {
      return context.read<InstituteStore>();
    } catch (_) {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    _selectedIds = Set<String>.from(widget.initialSelectedIds);
    _showAllClasses = widget.showAllClasses;
  }

  List<Subject> _visibleSubjects(List<Subject> subjects) {
    if (_showAllClasses) return List<Subject>.from(subjects);
    if (widget.selectedClassId != null && widget.selectedClassId!.isNotEmpty) {
      return subjects
          .where((s) => s.classId == widget.selectedClassId)
          .toList();
    }
    return List<Subject>.from(subjects);
  }

  void _toggle(String subjectId, bool? selected) {
    setState(() {
      if (selected == true) {
        _selectedIds.add(subjectId);
      } else {
        _selectedIds.remove(subjectId);
      }
    });
    widget.onChanged?.call(Set<String>.from(_selectedIds));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final store = _effectiveStore;

    final visible = _visibleSubjects(
      store?.subjectsSortedByAssignment ?? widget.subjects,
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.subject_rounded, size: 18, color: colorScheme.primary),
            const SizedBox(width: 6),
            Text(
              widget.label,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            if (_selectedIds.isNotEmpty) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: colorScheme.primaryContainer.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '${_selectedIds.length} selected',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: colorScheme.onPrimaryContainer,
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 4),
        if (widget.helperText != null && widget.helperText!.isNotEmpty) ...[
          Text(
            widget.helperText!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
        ],
        if (widget.selectedClassId != null) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: FilterChip(
              label: const Text('Show all classes'),
              selected: _showAllClasses,
              onSelected: (value) => setState(() => _showAllClasses = value),
            ),
          ),
          const SizedBox(height: 4),
        ],
        if (visible.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              widget.selectedClassId != null
                  ? 'No subjects found for the selected class.'
                  : 'No subjects available. Add subjects to classes first.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          )
        else
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 200),
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(color: colorScheme.outlineVariant),
                borderRadius: BorderRadius.circular(12),
              ),
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: visible.length,
                padding: EdgeInsets.zero,
                itemBuilder: (context, index) {
                  final subject = visible[index];
                  final isSelected = _selectedIds.contains(subject.id);
                  final isUnassigned =
                      subject.teacherName == 'Unassigned' ||
                      subject.teacherName.trim().isEmpty;
                  final ownedByOther =
                      subject.teacherId != null && subject.teacherId!.isNotEmpty
                      ? subject.teacherId != widget.teacherId
                      : subject.teacherName.trim().isNotEmpty &&
                            subject.teacherName != 'Unassigned' &&
                            subject.teacherName != widget.teacherName;

                  return CheckboxListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                    value: isSelected,
                    onChanged: (checked) => _toggle(subject.id, checked),
                    title: Text(
                      '${subject.name} (${subject.code})',
                      style: const TextStyle(fontSize: 14),
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: ownedByOther
                        ? Text(
                            'Currently assigned to ${subject.teacherName} — will reassign',
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.amber.shade800,
                              fontWeight: FontWeight.w600,
                            ),
                          )
                        : Text(
                            isUnassigned
                                ? 'Unassigned'
                                : 'Assigned to ${subject.teacherName}',
                            style: TextStyle(
                              fontSize: 12,
                              color: isUnassigned
                                  ? colorScheme.primary
                                  : colorScheme.onSurfaceVariant,
                            ),
                          ),
                  );
                },
              ),
            ),
          ),
      ],
    );
  }
}
