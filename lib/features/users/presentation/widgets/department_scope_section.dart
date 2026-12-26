import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/state/institute_store.dart';

/// Multi-select department scope section for non-institute-wide roles.
///
/// Displays department chips/checkboxes. When [primaryClassId] belongs to a
/// department, that department is auto-added to the selection while existing
/// multi-department overrides are preserved.
class DepartmentScopeSection extends StatefulWidget {
  const DepartmentScopeSection({
    super.key,
    required this.departments,
    required this.initialSelectedIds,
    this.primaryClassId,
    this.onChanged,
    this.label = 'Assigned Departments',
    this.helperText,
    this.store,
  });

  final List<Department> departments;
  final Set<String> initialSelectedIds;
  final String? primaryClassId;
  final ValueChanged<Set<String>>? onChanged;
  final String label;
  final String? helperText;
  final InstituteStore? store;

  @override
  State<DepartmentScopeSection> createState() => _DepartmentScopeSectionState();
}

class _DepartmentScopeSectionState extends State<DepartmentScopeSection> {
  late final Set<String> _selectedIds;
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
  }

  @override
  void didUpdateWidget(DepartmentScopeSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextSelectedIds = Set<String>.from(widget.initialSelectedIds);
    final classId = widget.primaryClassId;
    if (classId != null && classId.isNotEmpty) {
      final departmentId = _effectiveStore?.classById(classId)?.departmentId;
      if (departmentId != null && departmentId.isNotEmpty) {
        nextSelectedIds.add(departmentId);
      }
    }

    final selectionChanged =
        nextSelectedIds.length != _selectedIds.length ||
        !nextSelectedIds.containsAll(_selectedIds);
    if (selectionChanged) {
      _selectedIds
        ..clear()
        ..addAll(nextSelectedIds);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          widget.onChanged?.call(Set<String>.from(_selectedIds));
        }
      });
    }
  }

  void _toggle(String departmentId, bool? selected) {
    setState(() {
      if (selected == true) {
        _selectedIds.add(departmentId);
      } else {
        _selectedIds.remove(departmentId);
      }
    });
    widget.onChanged?.call(Set<String>.from(_selectedIds));
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final chipLabelWidth = (MediaQuery.sizeOf(context).width - 140)
        .clamp(140.0, 300.0)
        .toDouble();

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.apartment_rounded, size: 18, color: colorScheme.primary),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                widget.label,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        if (widget.helperText != null && widget.helperText!.isNotEmpty) ...[
          Text(
            widget.helperText!,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 8),
        ],
        if (widget.departments.isEmpty)
          Text(
            'No active departments found.',
            style: TextStyle(color: colorScheme.onSurfaceVariant),
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: widget.departments.map((dept) {
              final isSelected = _selectedIds.contains(dept.id);
              final store = _effectiveStore;
              final autoSelected =
                  widget.primaryClassId != null &&
                  widget.primaryClassId!.isNotEmpty &&
                  store != null &&
                  store.classById(widget.primaryClassId)?.departmentId ==
                      dept.id;
              return FilterChip(
                key: ValueKey('dept_chip_${dept.id}'),
                label: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: chipLabelWidth),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          '${dept.code} — ${dept.name}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                selected: isSelected,
                onSelected: (selected) => _toggle(dept.id, selected),
                avatar: autoSelected
                    ? Icon(
                        Icons.auto_awesome,
                        size: 14,
                        color: colorScheme.primary,
                      )
                    : null,
              );
            }).toList(),
          ),
      ],
    );
  }
}
