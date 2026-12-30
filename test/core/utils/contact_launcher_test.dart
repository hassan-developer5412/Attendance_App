import 'package:flutter_test/flutter_test.dart';

import 'package:attendance_app/core/utils/contact_launcher.dart';

void main() {
  test('normalizes phone dialer numbers while preserving a leading plus', () {
    expect(
      ContactLauncher.normalizePhoneNumber('(0300) 123-4567'),
      '03001234567',
    );
    expect(
      ContactLauncher.normalizePhoneNumber('+92 300 1234567'),
      '+923001234567',
    );
  });

  group('ContactLauncher.normalizeWhatsAppNumber', () {
    test('normalizes Pakistan local, international and country-code forms', () {
      expect(
        ContactLauncher.normalizeWhatsAppNumber('0300-1234567'),
        '923001234567',
      );
      expect(
        ContactLauncher.normalizeWhatsAppNumber('+92 300 1234567'),
        '923001234567',
      );
      expect(
        ContactLauncher.normalizeWhatsAppNumber('00923001234567'),
        '923001234567',
      );
      expect(
        ContactLauncher.normalizeWhatsAppNumber('923001234567'),
        '923001234567',
      );
    });
  });
}
