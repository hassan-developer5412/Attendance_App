import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/widgets/themed_dropdown.dart';

class StudentIdCardExportOptions {
  const StudentIdCardExportOptions({
    required this.students,
    required this.issueDate,
    required this.validDate,
    required this.sharePdf,
  });

  final List<Student> students;
  final DateTime issueDate;
  final DateTime validDate;
  final bool sharePdf;
}

class StudentIdCardExportDialog extends StatefulWidget {
  const StudentIdCardExportDialog({
    super.key,
    required this.students,
    this.classes = const <SchoolClass>[],
    this.isBatchMode = false,
    this.studentsMissingPhotos = const <String>{},
  });

  final List<Student> students;
  final List<SchoolClass> classes;
  final bool isBatchMode;
  final Set<String> studentsMissingPhotos;

  static Future<StudentIdCardExportOptions?> show({
    required BuildContext context,
    required List<Student> students,
    List<SchoolClass> classes = const <SchoolClass>[],
    bool isBatchMode = false,
    Set<String> studentsMissingPhotos = const <String>{},
  }) {
    if (students.isEmpty) return Future.value(null);
    return showDialog<StudentIdCardExportOptions>(
      context: context,
      builder: (context) => StudentIdCardExportDialog(
        students: students,
        classes: classes,
        isBatchMode: isBatchMode,
        studentsMissingPhotos: studentsMissingPhotos,
      ),
    );
  }

  @override
  State<StudentIdCardExportDialog> createState() =>
      _StudentIdCardExportDialogState();
}

class _StudentIdCardExportDialogState extends State<StudentIdCardExportDialog> {
  late DateTime _issueDate;
  late DateTime _validDate;
  late final Set<String> _selectedIds;
  String? _selectedClassId;

  @override
  void initState() {
    super.initState();
    final today = DateTime.now();
    _issueDate = DateTime(today.year, today.month, today.day);
    _validDate = DateTime(today.year + 1, today.month, today.day);
    _selectedIds = widget.students.map((student) => student.id).toSet();
  }

  bool get _isBatchMode => widget.isBatchMode || widget.students.length > 1;

  List<SchoolClass> get _availableClasses {
    final classesById = <String, SchoolClass>{};
    for (final schoolClass in widget.classes) {
      classesById.putIfAbsent(schoolClass.id, () => schoolClass);
    }
    return classesById.values.toList()
      ..sort((a, b) => a.displayName.compareTo(b.displayName));
  }

  List<Student> get _visibleStudents {
    final classId = _selectedClassId;
    if (classId == null) return widget.students;
    return widget.students
        .where((student) => student.classId == classId)
        .toList();
  }

  List<Student> get _selectedStudents => widget.students
      .where(
        (student) =>
            (_selectedClassId == null || student.classId == _selectedClassId) &&
            _selectedIds.contains(student.id),
      )
      .toList();

  Future<void> _pickDate({required bool issueDate}) async {
    final current = issueDate ? _issueDate : _validDate;
    final firstDate = issueDate ? DateTime(2000) : _issueDate;
    final lastDate = DateTime(2100);
    final initialDate = current.isBefore(firstDate)
        ? firstDate
        : current.isAfter(lastDate)
        ? lastDate
        : current;
    final selected = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: firstDate,
      lastDate: lastDate,
    );
    if (selected == null || !mounted) return;
    setState(() {
      if (issueDate) {
        _issueDate = selected;
        if (_issueDate.isAfter(_validDate)) {
          _validDate = DateTime(
            selected.year + 1,
            selected.month,
            selected.day,
          );
        }
      } else {
        _validDate = selected;
      }
    });
  }

  void _complete({required bool sharePdf}) {
    Navigator.of(context).pop(
      StudentIdCardExportOptions(
        students: _selectedStudents,
        issueDate: _issueDate,
        validDate: _validDate,
        sharePdf: sharePdf,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dateFormat = DateFormat('dd-MM-yyyy');
    final visibleStudents = _visibleStudents;
    final selected = _selectedStudents;
    final missingPhotos = selected
        .where((student) => widget.studentsMissingPhotos.contains(student.id))
        .length;
    final missingFatherNames = selected
        .where((student) => student.fatherName.trim().isEmpty)
        .length;
    final height = MediaQuery.sizeOf(context).height;

    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      title: Text(
        !_isBatchMode ? 'Export Student ID Card' : 'Batch Print ID Cards',
      ),
      content: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 480, maxHeight: height * 0.72),
        child: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_isBatchMode) ...[
                AppDropdownButtonFormField<String?>(
                  items: <DropdownMenuItem<String?>>[
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('All Classes'),
                    ),
                    ..._availableClasses.map(
                      (schoolClass) => DropdownMenuItem<String?>(
                        value: schoolClass.id,
                        child: Text(
                          schoolClass.displayName,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                  initialValue: _selectedClassId,
                  onChanged: (classId) =>
                      setState(() => _selectedClassId = classId),
                  decoration: const InputDecoration(labelText: 'Class'),
                  isExpanded: true,
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${selected.length} of ${visibleStudents.length} students selected',
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                    ),
                    TextButton(
                      onPressed: visibleStudents.isEmpty
                          ? null
                          : () {
                              setState(() {
                                if (visibleStudents.every(
                                  (student) =>
                                      _selectedIds.contains(student.id),
                                )) {
                                  _selectedIds.removeAll(
                                    visibleStudents.map(
                                      (student) => student.id,
                                    ),
                                  );
                                } else {
                                  _selectedIds.addAll(
                                    visibleStudents.map(
                                      (student) => student.id,
                                    ),
                                  );
                                }
                              });
                            },
                      child: Text(
                        visibleStudents.isNotEmpty &&
                                visibleStudents.every(
                                  (student) =>
                                      _selectedIds.contains(student.id),
                                )
                            ? 'None'
                            : 'All',
                      ),
                    ),
                  ],
                ),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: visibleStudents.length,
                    itemBuilder: (context, index) {
                      final student = visibleStudents[index];
                      return CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: _selectedIds.contains(student.id),
                        title: Text(
                          student.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text('Roll: ${student.rollNumber}'),
                        onChanged: (value) => setState(() {
                          if (value == true) {
                            _selectedIds.add(student.id);
                          } else {
                            _selectedIds.remove(student.id);
                          }
                        }),
                      );
                    },
                  ),
                ),
                const Divider(),
              ],
              _dateButton(
                title: 'Issue Date',
                value: dateFormat.format(_issueDate),
                onPressed: () => _pickDate(issueDate: true),
              ),
              _dateButton(
                title: 'Valid Date',
                value: dateFormat.format(_validDate),
                onPressed: () => _pickDate(issueDate: false),
              ),
              if (_isBatchMode && visibleStudents.isEmpty)
                Text(
                  'No students found in this class.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              if (missingPhotos > 0 || missingFatherNames > 0)
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    [
                      if (missingPhotos > 0)
                        '$missingPhotos selected ${missingPhotos == 1 ? 'student has' : 'students have'} no profile photo.',
                      if (missingFatherNames > 0)
                        '$missingFatherNames selected ${missingFatherNames == 1 ? 'student is' : 'students are'} missing a father name.',
                    ].join(' '),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onErrorContainer,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        OutlinedButton(
          onPressed: selected.isEmpty ? null : () => _complete(sharePdf: true),
          child: const Text('Share PDF'),
        ),
        FilledButton(
          onPressed: selected.isEmpty ? null : () => _complete(sharePdf: false),
          child: Text(!_isBatchMode ? 'Print Card' : 'Print A4'),
        ),
      ],
    );
  }

  Widget _dateButton({
    required String title,
    required String value,
    required VoidCallback onPressed,
  }) {
    return OutlinedButton.icon(
      onPressed: onPressed,
      icon: const Icon(Icons.calendar_today_rounded, size: 18),
      label: Row(
        children: [
          Expanded(child: Text(title)),
          Text(value, style: const TextStyle(fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}
