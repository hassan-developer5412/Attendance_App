import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:attendance_app/core/widgets/contact_action_sheet.dart';

void main() {
  testWidgets('contact icon uses disabled tint when no number is saved', (
    tester,
  ) async {
    const colorScheme = ColorScheme.dark(
      primary: Colors.white,
      onSurface: Color(0xffe6e1e5),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(colorScheme: colorScheme),
        home: const Scaffold(
          body: ContactActionButton(title: 'Teacher', groups: []),
        ),
      ),
    );

    final button = tester.widget<IconButton>(find.byType(IconButton));
    final icon = tester.widget<Icon>(find.byIcon(Icons.call_outlined));
    expect(button.onPressed, isNull);
    expect(icon.color, colorScheme.onSurface.withValues(alpha: 0.38));
  });

  testWidgets('contact icon uses primary tint when a number is saved', (
    tester,
  ) async {
    const colorScheme = ColorScheme.dark(
      primary: Colors.white,
      onSurface: Color(0xffe6e1e5),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(colorScheme: colorScheme),
        home: const Scaffold(
          body: ContactActionButton(
            title: 'Teacher',
            groups: [ContactActionGroup(title: 'Teacher', phone: '123456')],
          ),
        ),
      ),
    );

    final button = tester.widget<IconButton>(find.byType(IconButton));
    final icon = tester.widget<Icon>(find.byIcon(Icons.call_outlined));
    expect(button.onPressed, isNotNull);
    expect(icon.color, colorScheme.primary);
  });
}
