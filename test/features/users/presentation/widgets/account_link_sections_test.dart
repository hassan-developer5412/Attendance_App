import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/features/users/presentation/widgets/parent_children_section.dart';
import 'package:attendance_app/features/users/presentation/widgets/student_account_link_section.dart';

void main() {
  final students = [
    Student(
      id: 'student-a',
      name: 'Avery Ahmed',
      rollNumber: 'A-01',
      classId: 'Class A',
    ),
    Student(
      id: 'student-b',
      name: 'Samira Khan',
      rollNumber: 'B-02',
      classId: 'Class B',
    ),
    Student(
      id: 'student-linked',
      name: 'Already Linked',
      rollNumber: 'C-03',
      classId: 'Class C',
      userId: 'other-user',
    ),
  ];

  for (final width in [360.0, 1280.0]) {
    testWidgets(
      'Parent children picker searches and adds two links at $width dp',
      (tester) async {
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        List<({String studentId, String relationship})> changed = [];
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: ParentChildrenSection(
                  students: students,
                  onChanged: (links) => changed = links,
                ),
              ),
            ),
          ),
        );

        await tester.enterText(
          find.widgetWithText(TextField, 'Search students'),
          'A-01',
        );
        await tester.pump();
        await tester.tap(
          find.byKey(const ValueKey('parent-child-option-student-a')),
        );
        await tester.pump();

        await tester.enterText(
          find.widgetWithText(TextField, 'Search students'),
          'Class B',
        );
        await tester.pump();
        await tester.tap(
          find.byKey(const ValueKey('parent-child-option-student-b')),
        );
        await tester.pump();

        final firstRelationship = find.byKey(
          const ValueKey('parent-relationship-student-a'),
        );
        await tester.ensureVisible(firstRelationship);
        await tester.tap(firstRelationship);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Mother').last);
        await tester.pumpAndSettle();

        final secondRelationship = find.byKey(
          const ValueKey('parent-relationship-student-b'),
        );
        await tester.ensureVisible(secondRelationship);
        await tester.tap(secondRelationship);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Father').last);
        await tester.pumpAndSettle();

        expect(find.text('2 children linked'), findsOneWidget);
        expect(changed.map((link) => link.studentId), [
          'student-a',
          'student-b',
        ]);
        expect(changed.map((link) => link.relationship), ['Mother', 'Father']);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Student account picker excludes linked students and fills identity at $width dp',
      (tester) async {
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final nameController = TextEditingController();
        final usernameController = TextEditingController();
        StudentAccountLinkSelection? selection;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: StudentAccountLinkSection(
                  classes: const [],
                  unlinkedStudents: students,
                  displayNameController: nameController,
                  usernameController: usernameController,
                  onChanged: (value) => selection = value,
                ),
              ),
            ),
          ),
        );

        await tester.tap(
          find.byKey(const ValueKey('link-existing-student-choice')),
        );
        await tester.pump();
        expect(find.text('Already Linked'), findsNothing);
        expect(find.text('Avery Ahmed'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('unlinked-student-student-a')),
        );
        await tester.pump();

        expect(nameController.text, 'Avery Ahmed');
        expect(usernameController.text, 'A-01');
        expect(selection?.createStudentRecord, isFalse);
        expect(selection?.existingStudentId, 'student-a');
        expect(selection?.existingStudentRollNumber, 'A-01');
        expect(tester.takeException(), isNull);

        nameController.dispose();
        usernameController.dispose();
      },
    );
  }
}
