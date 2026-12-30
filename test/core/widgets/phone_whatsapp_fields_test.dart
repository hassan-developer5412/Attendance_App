import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:attendance_app/core/widgets/phone_whatsapp_fields.dart';

void main() {
  testWidgets('keeps WhatsApp hidden until the compact toggle is turned off', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    String? phone;
    String? whatsapp;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: PhoneWhatsAppFields(
              onChanged: (value) {
                phone = value.phone;
                whatsapp = value.whatsapp;
              },
            ),
          ),
        ),
      ),
    );

    await tester.enterText(find.byType(TextFormField).first, '0300-1234567');
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('WA same'), findsOneWidget);
    expect(find.byType(TextFormField), findsOneWidget);
    expect(phone, '0300-1234567');
    expect(whatsapp, '0300-1234567');

    await tester.tap(find.text('WA same'));
    await tester.pumpAndSettle();
    expect(find.byType(TextFormField), findsNWidgets(2));
    expect(whatsapp, '0300-1234567');

    await tester.enterText(find.byType(TextFormField).last, '0300-7654321');
    expect(whatsapp, '0300-7654321');
  });

  testWidgets('edit values default to same only when empty or matching', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: PhoneWhatsAppFields(
            key: ValueKey('matching'),
            initialPhone: '0300-1234567',
            initialWhatsapp: '0300-1234567',
          ),
        ),
      ),
    );
    expect(find.byType(TextFormField), findsOneWidget);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: PhoneWhatsAppFields(
            key: ValueKey('different'),
            initialPhone: '0300-1234567',
            initialWhatsapp: '0300-7654321',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(TextFormField), findsNWidgets(2));
  });
}
