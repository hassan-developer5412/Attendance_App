import 'package:material_ui/material_ui.dart';

import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/utils/responsive.dart';
import 'package:attendance_app/features/users/presentation/widgets/student_enrollment_section.dart';

class StudentAccountLinkSelection {
  const StudentAccountLinkSelection({
    required this.createStudentRecord,
    this.existingStudentId,
    this.existingStudentRollNumber,
    this.enrollment,
  });

  final bool createStudentRecord;
  final String? existingStudentId;
  final String? existingStudentRollNumber;
  final StudentEnrollmentData? enrollment;
}

class StudentAccountLinkSection extends StatefulWidget {
  const StudentAccountLinkSection({
    super.key,
    required this.classes,
    required this.unlinkedStudents,
    required this.displayNameController,
    required this.usernameController,
    this.store,
    this.initialCreateStudentRecord = true,
    this.initialExistingStudentId,
    this.initialRollNumber,
    this.initialClassId,
    this.onChanged,
    this.onUsernameAutoFill,
  });

  final List<SchoolClass> classes;
  final List<Student> unlinkedStudents;
  final TextEditingController displayNameController;
  final TextEditingController usernameController;
  final InstituteStore? store;
  final bool initialCreateStudentRecord;
  final String? initialExistingStudentId;
  final String? initialRollNumber;
  final String? initialClassId;
  final ValueChanged<StudentAccountLinkSelection>? onChanged;
  final ValueChanged<String>? onUsernameAutoFill;

  @override
  State<StudentAccountLinkSection> createState() =>
      _StudentAccountLinkSectionState();
}

class _StudentAccountLinkSectionState extends State<StudentAccountLinkSection> {
  late bool _createStudentRecord;
  late final TextEditingController _searchController;
  String? _selectedStudentId;
  StudentEnrollmentData? _enrollment;
  String _lastAutoFilledUsername = '';

  void _autoFillUsername(String value) {
    if (widget.onUsernameAutoFill != null) {
      widget.onUsernameAutoFill!(value);
      return;
    }
    if (value.isNotEmpty &&
        (widget.usernameController.text.trim().isEmpty ||
            widget.usernameController.text == _lastAutoFilledUsername)) {
      widget.usernameController.text = value;
      _lastAutoFilledUsername = value;
    }
  }

  List<Student> get _unlinkedStudents => widget.unlinkedStudents
      .where(
        (student) =>
            student.isActive && !student.isDeleted && student.userId == null,
      )
      .fold(<String, Student>{}, (items, student) {
        items.putIfAbsent(student.id, () => student);
        return items;
      })
      .values
      .toList();

  @override
  void initState() {
    super.initState();
    _createStudentRecord = widget.initialCreateStudentRecord;
    _selectedStudentId = _unlinkedStudents
        .where((student) => student.id == widget.initialExistingStudentId)
        .firstOrNull
        ?.id;
    _searchController = TextEditingController();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String _classLabel(Student student) =>
      widget.store?.classById(student.classId)?.displayName ??
      widget.store?.classLabel(student.classId) ??
      widget.classes
          .where((schoolClass) => schoolClass.id == student.classId)
          .map((schoolClass) => schoolClass.displayName)
          .firstOrNull ??
      student.classId;

  void _emit() {
    widget.onChanged?.call(
      StudentAccountLinkSelection(
        createStudentRecord: _createStudentRecord,
        existingStudentId: _createStudentRecord ? null : _selectedStudentId,
        existingStudentRollNumber: _createStudentRecord
            ? null
            : _unlinkedStudents
                  .where((student) => student.id == _selectedStudentId)
                  .firstOrNull
                  ?.rollNumber,
        enrollment: _enrollment,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final students = _unlinkedStudents;
    final selectedId =
        students.any((student) => student.id == _selectedStudentId)
        ? _selectedStudentId
        : null;
    final selectedStudent = students
        .where((student) => student.id == selectedId)
        .firstOrNull;
    final query = _searchController.text.trim().toLowerCase();
    final filteredStudents = students.where((student) {
      return query.isEmpty ||
          student.name.toLowerCase().contains(query) ||
          student.rollNumber.toLowerCase().contains(query) ||
          _classLabel(student).toLowerCase().contains(query);
    }).toList();

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Student Account Link',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 6),
            ResponsiveFormRow(
              minRowWidth: 600,
              spacing: 8,
              runSpacing: 6,
              children: [
                _choiceTile(
                  key: const ValueKey('create-student-record-choice'),
                  title: 'Create new student record',
                  icon: Icons.person_add_alt_1_rounded,
                  selected: _createStudentRecord,
                  onTap: () {
                    setState(() {
                      _createStudentRecord = true;
                      _selectedStudentId = null;
                    });
                    _emit();
                  },
                ),
                _choiceTile(
                  key: const ValueKey('link-existing-student-choice'),
                  title: 'Link existing student',
                  icon: Icons.link_rounded,
                  selected: !_createStudentRecord,
                  onTap: () {
                    setState(() => _createStudentRecord = false);
                    _emit();
                  },
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (_createStudentRecord)
              StudentEnrollmentSection(
                classes: widget.classes,
                initialRollNumber: widget.initialRollNumber,
                initialClassId: widget.initialClassId,
                store: widget.store,
                onChanged: (value) {
                  _enrollment = value;
                  _autoFillUsername(value.rollNumber);
                  _emit();
                },
              )
            else ...[
              TextField(
                controller: _searchController,
                decoration: InputDecoration(
                  labelText: 'Find unlinked student',
                  hintText: 'Search name, roll number, or class',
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
                onChanged: (_) => setState(() {}),
              ),
              if (filteredStudents.isNotEmpty)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 180),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: filteredStudents.length,
                    itemBuilder: (context, index) {
                      final student = filteredStudents[index];
                      final isSelected = student.id == selectedId;
                      return ListTile(
                        key: ValueKey('unlinked-student-${student.id}'),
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
                        trailing: isSelected
                            ? Icon(Icons.check_circle, color: colors.primary)
                            : const Icon(Icons.add_circle_outline_rounded),
                        selected: isSelected,
                        onTap: () {
                          setState(() => _selectedStudentId = student.id);
                          if (widget.displayNameController.text
                              .trim()
                              .isEmpty) {
                            widget.displayNameController.text = student.name;
                          }
                          _autoFillUsername(student.rollNumber);
                          _emit();
                        },
                      );
                    },
                  ),
                )
              else if (students.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    'No unlinked students match this search.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              if (students.isEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  'No active unlinked students are available.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
              if (selectedStudent != null) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: colors.outlineVariant),
                  ),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      Text('Class: ${_classLabel(selectedStudent)}'),
                      Text(
                        'Dept: ${widget.store?.departmentName(selectedStudent.departmentId) ?? '—'}',
                      ),
                      Text(
                        'Session: ${widget.store?.academicSessionById(selectedStudent.academicSessionId)?.name ?? '—'}',
                      ),
                      Text('Year: ${selectedStudent.currentYear}'),
                    ],
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _choiceTile({
    required Key key,
    required String title,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      color: selected ? colors.primaryContainer : colors.surface,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        key: key,
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? colors.primary : colors.outlineVariant,
            ),
          ),
          child: Row(
            children: [
              Icon(icon, size: 18, color: colors.primary),
              const SizedBox(width: 8),
              Expanded(child: Text(title, style: theme.textTheme.labelLarge)),
              const SizedBox(width: 8),
              Icon(
                selected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: 18,
                color: selected ? colors.primary : colors.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
