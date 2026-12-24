import 'package:attendance_app/core/theme/app_theme.dart';
import 'package:attendance_app/core/widgets/themed_dropdown.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Widget wrapWithApp({
    required Size size,
    required Widget child,
  }) {
    return MaterialApp(
      theme: AppTheme.light,
      home: MediaQuery(
        data: MediaQueryData(size: size),
        child: Scaffold(
          body: Center(
            child: SizedBox(
              width: size.width > 500 ? 400 : size.width - 32,
              child: child,
            ),
          ),
        ),
      ),
    );
  }

  group('AppDropdownButtonFormField — Desktop (>= 600px)', () {
    const desktopSize = Size(1024, 768);

    testWidgets('filled dropdown shows notched border label and selected text',
        (tester) async {
      await tester.pumpWidget(
        wrapWithApp(
          size: desktopSize,
          child: AppDropdownButtonFormField<String>(
            key: const ValueKey('dept_cs'),
            initialValue: 'cs',
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Department',
              prefixIcon: Icon(Icons.apartment_rounded),
            ),
            items: const [
              DropdownMenuItem(value: 'cs', child: Text('CS — Computer Science')),
              DropdownMenuItem(value: 'ee', child: Text('EE — Electrical')),
            ],
            onChanged: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      final menu = tester.widget<DropdownMenu<String?>>(
        find.byType(DropdownMenu<String?>),
      );
      expect(menu.enabled, isTrue);
      expect(menu.key, isNull, reason: 'must not duplicate widget.key on inner DropdownMenu');
      expect(
        menu.inputDecorationTheme?.floatingLabelBehavior,
        FloatingLabelBehavior.always,
      );
      expect(find.text('Department'), findsOneWidget);
      expect(find.text('CS — Computer Science'), findsOneWidget);
    });

    testWidgets('empty dropdown stays disabled with pinned label and fallback hint',
        (tester) async {
      await tester.pumpWidget(
        wrapWithApp(
          size: desktopSize,
          child: AppDropdownButtonFormField<String>(
            initialValue: null,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Class',
              prefixIcon: Icon(Icons.class_outlined),
            ),
            items: const [],
            onChanged: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      final menu = tester.widget<DropdownMenu<String?>>(
        find.byType(DropdownMenu<String?>),
      );
      expect(menu.enabled, isFalse);
      expect(menu.hintText, 'No options available');
      expect(
        menu.inputDecorationTheme?.floatingLabelBehavior,
        FloatingLabelBehavior.always,
      );
      expect(find.text('Class'), findsOneWidget);
      expect(find.text('No options available'), findsOneWidget);
    });

    testWidgets('empty dropdown uses custom hintText when provided',
        (tester) async {
      await tester.pumpWidget(
        wrapWithApp(
          size: desktopSize,
          child: AppDropdownButtonFormField<String>(
            initialValue: null,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Subject',
              hintText: 'Select a class first',
            ),
            items: const [],
            onChanged: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      final menu = tester.widget<DropdownMenu<String?>>(
        find.byType(DropdownMenu<String?>),
      );
      expect(menu.enabled, isFalse);
      expect(menu.hintText, 'Select a class first');
      expect(find.text('Subject'), findsOneWidget);
      expect(find.text('Select a class first'), findsOneWidget);
    });
  });

  group('AppDropdownButtonFormField — Mobile (< 600px)', () {
    const mobileSize = Size(390, 844);

    testWidgets('filled dropdown shows notched border label and selected text',
        (tester) async {
      await tester.pumpWidget(
        wrapWithApp(
          size: mobileSize,
          child: AppDropdownButtonFormField<String>(
            initialValue: 'cs',
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Department',
              prefixIcon: Icon(Icons.apartment_rounded),
            ),
            items: const [
              DropdownMenuItem(value: 'cs', child: Text('CS — Computer Science')),
            ],
            onChanged: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      final decorator = tester.widget<InputDecorator>(
        find.byType(InputDecorator),
      );
      expect(
        decorator.decoration.floatingLabelBehavior,
        FloatingLabelBehavior.always,
      );
      expect(decorator.decoration.enabled, isTrue);
      expect(find.text('Department'), findsOneWidget);
      expect(find.text('CS — Computer Science'), findsOneWidget);
    });

    testWidgets('empty dropdown disables tap and displays fallback hint and label',
        (tester) async {
      var tapped = false;
      await tester.pumpWidget(
        wrapWithApp(
          size: mobileSize,
          child: AppDropdownButtonFormField<String>(
            initialValue: null,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Academic Session',
            ),
            items: const [],
            onChanged: (_) => tapped = true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final decorator = tester.widget<InputDecorator>(
        find.byType(InputDecorator),
      );
      expect(decorator.decoration.enabled, isFalse);
      expect(
        decorator.decoration.floatingLabelBehavior,
        FloatingLabelBehavior.always,
      );
      expect(find.text('Academic Session'), findsOneWidget);
      expect(find.text('No options available'), findsOneWidget);

      await tester.tap(find.byType(InkWell));
      await tester.pumpAndSettle();
      expect(tapped, isFalse);
      expect(find.byType(DraggableScrollableSheet), findsNothing);
    });
  });
}
