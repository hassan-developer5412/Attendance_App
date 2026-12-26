import 'package:material_ui/material_ui.dart';

import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/models/parent_link.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/widgets/themed_dropdown.dart';

class ParentChildrenSection extends StatefulWidget {
  const ParentChildrenSection({
    super.key,
    required this.students,
    this.initialLinks = const [],
    this.store,
    this.onChanged,
  });

  final List<Student> students;
  final List<ParentLink> initialLinks;
  final InstituteStore? store;
  final ValueChanged<List<({String studentId, String relationship})>>?
  onChanged;

  @override
  State<ParentChildrenSection> createState() => _ParentChildrenSectionState();
}

class _ParentChildrenSectionState extends State<ParentChildrenSection> {
  static const _relationships = ['Father', 'Mother', 'Guardian', 'Other'];

  late final TextEditingController _searchController;
  late final Map<String, String> _relationshipsByStudent;

  List<Student> get _activeStudents => widget.students
      .where((student) => student.isActive && !student.isDeleted)
      .fold(<String, Student>{}, (items, student) {
        items.putIfAbsent(student.id, () => student);
        return items;
      })
      .values
      .toList();

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController();
    _relationshipsByStudent = {
      for (final link in widget.initialLinks)
        if (_activeStudents.any((student) => student.id == link.studentId) &&
            link.relationship.isNotEmpty)
          link.studentId: _normalizedRelationship(link.relationship),
    };
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String _normalizedRelationship(String relationship) =>
      _relationships.contains(relationship) ? relationship : 'Other';

  String _classLabel(Student student) {
    final store = widget.store;
    if (store != null) {
      return store.classById(student.classId)?.displayName ??
          store.classLabel(student.classId);
    }
    return student.classId;
  }

  List<Student> get _selectedStudents {
    final byId = {for (final student in _activeStudents) student.id: student};
    return _relationshipsByStudent.keys
        .map((id) => byId[id])
        .whereType<Student>()
        .toList();
  }

  void _emit() {
    final activeIds = _activeStudents.map((student) => student.id).toSet();
    widget.onChanged?.call([
      for (final entry in _relationshipsByStudent.entries)
        if (activeIds.contains(entry.key))
          (studentId: entry.key, relationship: entry.value),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final selected = _selectedStudents;
    final query = _searchController.text.trim().toLowerCase();
    final results = _activeStudents.where((student) {
      if (_relationshipsByStudent.containsKey(student.id)) return false;
      if (query.isEmpty) return true;
      return student.name.toLowerCase().contains(query) ||
          student.rollNumber.toLowerCase().contains(query) ||
          _classLabel(student).toLowerCase().contains(query);
    }).toList();

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  'Linked Children',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Chip(
                  key: const ValueKey('parent-child-count'),
                  label: Text(
                    '${selected.length} ${selected.length == 1 ? 'child' : 'children'} linked',
                  ),
                  visualDensity: VisualDensity.compact,
                  labelStyle: theme.textTheme.labelSmall,
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (selected.isNotEmpty) ...[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final student in selected)
                    _buildSelectedChildCard(context, student),
                ],
              ),
              const SizedBox(height: 12),
            ],
            TextField(
              controller: _searchController,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'Search students',
                hintText: 'Name, roll number, or class',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _searchController.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        onPressed: () {
                          _searchController.clear();
                          setState(() {});
                        },
                        icon: const Icon(Icons.close_rounded),
                      ),
                isDense: true,
              ),
            ),
            const SizedBox(height: 6),
            if (results.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  _activeStudents.isEmpty
                      ? 'No active students are available.'
                      : 'No matching unlinked students.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 190),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: results.length,
                  itemBuilder: (context, index) {
                    final student = results[index];
                    return ListTile(
                      key: ValueKey('parent-child-option-${student.id}'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        student.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        '${student.rollNumber} • ${_classLabel(student)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Icon(
                        Icons.add_circle_outline_rounded,
                        color: colors.primary,
                      ),
                      onTap: () {
                        setState(() {
                          _relationshipsByStudent[student.id] = 'Guardian';
                        });
                        _emit();
                      },
                    );
                  },
                ),
              ),
            const SizedBox(height: 4),
            Text(
              'You can save this parent account now and link children later.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSelectedChildCard(BuildContext context, Student student) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final relationship = _relationshipsByStudent[student.id] ?? 'Guardian';
    final items = _relationships
        .map(
          (value) => DropdownMenuItem<String>(
            key: ValueKey('relationship-${student.id}-$value'),
            value: value,
            child: Text(value),
          ),
        )
        .toList();
    final safeRelationship = items.any((item) => item.value == relationship)
        ? relationship
        : 'Guardian';

    return Container(
      width: 290,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${student.name} • ${student.rollNumber} • ${_classLabel(student)}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: AppDropdownButtonFormField<String>(
                  key: ValueKey('parent-relationship-${student.id}'),
                  initialValue: safeRelationship,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Relationship',
                    isDense: true,
                  ),
                  items: items,
                  onChanged: (value) {
                    if (value == null || !items.any((i) => i.value == value)) {
                      return;
                    }
                    setState(() => _relationshipsByStudent[student.id] = value);
                    _emit();
                  },
                ),
              ),
              IconButton(
                key: ValueKey('remove-parent-child-${student.id}'),
                tooltip: 'Remove ${student.name}',
                visualDensity: VisualDensity.compact,
                onPressed: () {
                  setState(() => _relationshipsByStudent.remove(student.id));
                  _emit();
                },
                icon: Icon(Icons.close_rounded, color: colors.error),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
