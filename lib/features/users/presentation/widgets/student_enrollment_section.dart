import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/widgets/themed_dropdown.dart';

class StudentEnrollmentData {
  const StudentEnrollmentData({
    required this.rollNumber,
    required this.classId,
    required this.createLogin,
    this.fatherName = '',
    this.username,
  });

  final String rollNumber;
  final String? classId;
  final bool createLogin;
  final String fatherName;
  final String? username;
}

/// Student enrollment section with roll number + enrolled class.
///
/// Auto-displays derived Department / Session / Year as a read-only summary.
/// Includes an optional "Create login account" switch that auto-fills the
/// username from the Roll Number.
class StudentEnrollmentSection extends StatefulWidget {
  const StudentEnrollmentSection({
    super.key,
    required this.classes,
    this.initialRollNumber,
    this.initialClassId,
    this.createLogin = false,
    this.canCreateLogin = false,
    this.onChanged,
    this.store,
  });

  final List<SchoolClass> classes;
  final String? initialRollNumber;
  final String? initialClassId;
  final bool createLogin;
  final bool canCreateLogin;
  final ValueChanged<StudentEnrollmentData>? onChanged;
  final InstituteStore? store;

  @override
  State<StudentEnrollmentSection> createState() =>
      _StudentEnrollmentSectionState();
}

class _StudentEnrollmentSectionState extends State<StudentEnrollmentSection> {
  late final TextEditingController _rollController;
  late final TextEditingController _fatherNameController;
  String? _selectedClassId;
  bool _createLogin = false;

  List<SchoolClass> get _availableClasses => widget.classes
      .where((schoolClass) => schoolClass.id.isNotEmpty)
      .fold(<String, SchoolClass>{}, (items, schoolClass) {
        items.putIfAbsent(schoolClass.id, () => schoolClass);
        return items;
      })
      .values
      .toList();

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
    _rollController = TextEditingController(text: widget.initialRollNumber);
    _fatherNameController = TextEditingController();
    _selectedClassId = widget.initialClassId;
    _createLogin = widget.createLogin;
  }

  @override
  void dispose() {
    _rollController.dispose();
    _fatherNameController.dispose();
    super.dispose();
  }

  SchoolClass? _selectedClass() {
    if (_selectedClassId == null || _selectedClassId!.isEmpty) return null;
    return _availableClasses
        .where((schoolClass) => schoolClass.id == _selectedClassId)
        .firstOrNull;
  }

  void _emit() {
    widget.onChanged?.call(
      StudentEnrollmentData(
        rollNumber: _rollController.text.trim(),
        classId: _selectedClassId,
        createLogin: _createLogin,
        fatherName: _fatherNameController.text.trim(),
        username: _createLogin ? _rollController.text.trim() : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final store = _effectiveStore;
    final classes = _availableClasses;
    final cls = _selectedClass();
    final safeClassId =
        classes.any((schoolClass) => schoolClass.id == _selectedClassId)
        ? _selectedClassId
        : null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              Icons.person_add_rounded,
              size: 18,
              color: colorScheme.primary,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                'Student Enrollment',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),

        TextFormField(
          controller: _rollController,
          decoration: const InputDecoration(
            labelText: 'Roll Number *',
            hintText: 'e.g. 09A-21',
            prefixIcon: Icon(Icons.badge_outlined),
          ),
          onChanged: (_) => _emit(),
          validator: (v) => (v == null || v.trim().isEmpty)
              ? 'Roll number is required'
              : null,
        ),
        const SizedBox(height: 8),
        TextFormField(
          controller: _fatherNameController,
          decoration: const InputDecoration(
            labelText: "Father's Name",
            hintText: 'Optional',
            prefixIcon: Icon(Icons.person_outline_rounded),
          ),
          onChanged: (_) => _emit(),
        ),
        const SizedBox(height: 8),
        if (widget.canCreateLogin) ...[
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Checkbox(
              value: _createLogin,
              onChanged: (val) {
                setState(() => _createLogin = val ?? false);
                _emit();
              },
            ),
            title: const Text('Create login account'),
            subtitle: const Text(
              'Auto-fills username from Roll Number.',
              style: TextStyle(fontSize: 12),
            ),
            onTap: () {
              setState(() => _createLogin = !_createLogin);
              _emit();
            },
          ),
          const SizedBox(height: 8),
        ],
        const SizedBox(height: 12),

        AppDropdownButtonFormField<String>(
          key: ValueKey('enrollment-class-${safeClassId ?? 'none'}'),
          initialValue: safeClassId,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Enrolled Class *',
            prefixIcon: Icon(Icons.class_rounded),
          ),
          items: [
            const DropdownMenuItem<String>(
              value: '',
              child: Text('Select a class'),
            ),
            ...classes.map(
              (c) => DropdownMenuItem<String>(
                value: c.id,
                child: Text(c.displayName, overflow: TextOverflow.ellipsis),
              ),
            ),
          ],
          onChanged: (val) {
            if (val != null && val.isNotEmpty) {
              setState(() => _selectedClassId = val);
              _emit();
            }
          },
          validator: (v) =>
              (v == null || v.isEmpty) ? 'Class is required' : null,
        ),
        const SizedBox(height: 12),

        if (cls != null) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: colorScheme.outlineVariant),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Derived Academic Context',
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),
                _summaryRow(
                  'Department',
                  store != null ? store.departmentName(cls.departmentId) : '—',
                ),
                _summaryRow(
                  'Academic Session',
                  store != null
                      ? (store
                                .academicSessionById(cls.academicSessionId)
                                ?.name ??
                            '—')
                      : '—',
                ),
                _summaryRow(
                  'Current Year',
                  cls.currentYear.isNotEmpty ? cls.currentYear : '—',
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _summaryRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 100,
            child: Text(
              label,
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}
