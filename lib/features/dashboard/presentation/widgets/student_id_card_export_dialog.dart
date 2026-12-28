import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'package:attendance_app/core/models/institute_models.dart';

class StudentIdCardExportOptions {
  const StudentIdCardExportOptions({
    required this.students,
    required this.issueDate,
    required this.validDate,
    required this.includeQrCode,
    required this.sharePdf,
  });

  final List<Student> students;
  final DateTime issueDate;
  final DateTime validDate;
  final bool includeQrCode;
  final bool sharePdf;
}

class StudentIdCardExportDialog extends StatefulWidget {
  const StudentIdCardExportDialog({
    super.key,
    required this.students,
    this.initialSession,
    this.studentsMissingPhotos = const <String>{},
  });

  final List<Student> students;
  final AcademicSession? initialSession;
  final Set<String> studentsMissingPhotos;

  static Future<StudentIdCardExportOptions?> show({
    required BuildContext context,
    required List<Student> students,
    AcademicSession? initialSession,
    Set<String> studentsMissingPhotos = const <String>{},
  }) {
    if (students.isEmpty) return Future.value(null);
    return showDialog<StudentIdCardExportOptions>(
      context: context,
      builder: (context) => StudentIdCardExportDialog(
        students: students,
        initialSession: initialSession,
        studentsMissingPhotos: studentsMissingPhotos,
      ),
    );
  }

  @override
  State<StudentIdCardExportDialog> createState() =>
      _StudentIdCardExportDialogState();
}

class _StudentIdCardExportDialogState extends State<StudentIdCardExportDialog> {
  late final DateTime _initialIssueDate;
  late final DateTime _initialValidDate;
  late DateTime _issueDate;
  late DateTime _validDate;
  late final Set<String> _selectedIds;
  bool _includeQrCode = false;

  @override
  void initState() {
    super.initState();
    final today = DateTime.now();
    _initialIssueDate = widget.initialSession?.startDate ?? today;
    _initialValidDate =
        widget.initialSession?.endDate ??
        DateTime(today.year, today.month + 10, today.day);
    _issueDate = _initialIssueDate;
    _validDate = _initialValidDate;
    _selectedIds = widget.students.map((student) => student.id).toSet();
  }

  List<Student> get _selectedStudents => widget.students
      .where((student) => _selectedIds.contains(student.id))
      .toList();

  Future<void> _pickDate({required bool issueDate}) async {
    final current = issueDate ? _issueDate : _validDate;
    final firstDate = DateTime(2000);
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
        includeQrCode: _includeQrCode,
        sharePdf: sharePdf,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dateFormat = DateFormat('dd-MM-yyyy');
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
        widget.students.length == 1
            ? 'Export Student ID Card'
            : 'Batch Print ID Cards',
      ),
      content: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 480, maxHeight: height * 0.72),
        child: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.students.length > 1) ...[
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${selected.length} of ${widget.students.length} students selected',
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        setState(() {
                          if (_selectedIds.length == widget.students.length) {
                            _selectedIds.clear();
                          } else {
                            _selectedIds
                              ..clear()
                              ..addAll(
                                widget.students.map((student) => student.id),
                              );
                          }
                        });
                      },
                      child: Text(
                        _selectedIds.length == widget.students.length
                            ? 'None'
                            : 'All',
                      ),
                    ),
                  ],
                ),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: widget.students.length,
                    itemBuilder: (context, index) {
                      final student = widget.students[index];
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
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: _includeQrCode,
                title: const Text('Include QR code on back'),
                onChanged: (value) =>
                    setState(() => _includeQrCode = value ?? false),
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
          child: Text(widget.students.length == 1 ? 'Print Card' : 'Print A4'),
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
