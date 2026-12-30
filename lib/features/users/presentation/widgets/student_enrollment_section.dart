import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/utils/responsive.dart';
import 'package:attendance_app/core/widgets/phone_whatsapp_fields.dart';
import 'package:attendance_app/core/widgets/themed_dropdown.dart';

class StudentEnrollmentData {
  const StudentEnrollmentData({
    required this.rollNumber,
    required this.classId,
    required this.createLogin,
    this.fatherName = '',
    this.studentPhone,
    this.studentWhatsapp,
    this.parentPhone,
    this.parentWhatsapp,
    this.username,
  });

  final String rollNumber;
  final String? classId;
  final bool createLogin;
  final String fatherName;
  final String? studentPhone;
  final String? studentWhatsapp;
  final String? parentPhone;
  final String? parentWhatsapp;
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
  String? _studentPhone;
  String? _studentWhatsapp;
  String? _parentPhone;
  String? _parentWhatsapp;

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
        studentPhone: _studentPhone,
        studentWhatsapp: _studentWhatsapp,
        parentPhone: _parentPhone,
        parentWhatsapp: _parentWhatsapp,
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

        ResponsiveFormRow(
          minRowWidth: 600,
          children: [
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
            TextFormField(
              controller: _fatherNameController,
              decoration: const InputDecoration(
                labelText: "Father's Name",
                hintText: 'Optional',
                prefixIcon: Icon(Icons.person_outline_rounded),
              ),
              onChanged: (_) => _emit(),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ResponsiveFormRow(
          minRowWidth: 600,
          children: [
            PhoneWhatsAppFields(
              phoneLabel: 'Student Phone',
              whatsappLabel: 'Student WhatsApp',
              sameAsPhoneLabel: 'Student WhatsApp same as phone',
              onChanged: (value) {
                _studentPhone = value.phone;
                _studentWhatsapp = value.whatsapp;
                _emit();
              },
            ),
            PhoneWhatsAppFields(
              phoneLabel: 'Parent Phone',
              whatsappLabel: 'Parent WhatsApp',
              sameAsPhoneLabel: 'Parent WhatsApp same as phone',
              onChanged: (value) {
                _parentPhone = value.phone;
                _parentWhatsapp = value.whatsapp;
                _emit();
              },
            ),
          ],
        ),
        if (widget.canCreateLogin) ...[
          const SizedBox(height: 4),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text('Create login account'),
            subtitle: const Text(
              'Auto-fills username from Roll Number.',
              style: TextStyle(fontSize: 12),
            ),
            value: _createLogin,
            onChanged: (value) {
              setState(() => _createLogin = value);
              _emit();
            },
          ),
        ],
        const SizedBox(height: 8),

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
        if (cls != null) ...[
          const SizedBox(height: 4),
          Text(
            'Dept: ${store != null ? store.departmentName(cls.departmentId) : '—'}'
            '  •  Session: ${store != null ? (store.academicSessionById(cls.academicSessionId)?.name ?? '—') : '—'}'
            '  •  Year: ${cls.currentYear.isNotEmpty ? cls.currentYear : '—'}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }
}
