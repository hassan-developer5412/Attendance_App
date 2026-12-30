import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

class ContactLauncher {
  ContactLauncher._();

  static String normalizePhoneNumber(String phone) {
    final trimmed = phone.trim();
    final keepLeadingPlus = trimmed.startsWith('+');
    final digits = trimmed.replaceAll(RegExp(r'\D'), '');
    return digits.isEmpty ? '' : '${keepLeadingPlus ? '+' : ''}$digits';
  }

  static String normalizeWhatsAppNumber(String phone) {
    var digits = phone.replaceAll(RegExp(r'\D'), '');
    if (digits.startsWith('00')) {
      digits = digits.substring(2);
    }
    if (digits.startsWith('0')) {
      digits = '92${digits.substring(1)}';
    }
    return digits;
  }

  static Future<void> launchPhoneCall(
    BuildContext context,
    String phone,
  ) async {
    final normalized = normalizePhoneNumber(phone);
    if (normalized.isEmpty) {
      _showLaunchFailure(context, 'This phone number is not valid.');
      return;
    }
    await _launch(
      context,
      Uri(scheme: 'tel', path: normalized),
      'Could not open the phone app.',
    );
  }

  static Future<void> launchWhatsApp(
    BuildContext context,
    String phone, {
    String? message,
  }) async {
    final normalized = normalizeWhatsAppNumber(phone);
    if (normalized.isEmpty) {
      _showLaunchFailure(context, 'This WhatsApp number is not valid.');
      return;
    }
    final uri = Uri.https('wa.me', '/$normalized', {
      if (message != null && message.isNotEmpty) 'text': message,
    });
    await _launch(context, uri, 'Could not open WhatsApp.');
  }

  static Future<void> _launch(
    BuildContext context,
    Uri uri,
    String failureMessage,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      if (!await canLaunchUrl(uri) ||
          !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        _showLaunchFailureOnMessenger(messenger, failureMessage);
      }
    } on PlatformException {
      _showLaunchFailureOnMessenger(messenger, failureMessage);
    } on MissingPluginException {
      _showLaunchFailureOnMessenger(messenger, failureMessage);
    }
  }

  static void _showLaunchFailure(BuildContext context, String message) {
    if (!context.mounted) return;
    _showLaunchFailureOnMessenger(ScaffoldMessenger.of(context), message);
  }

  static void _showLaunchFailureOnMessenger(
    ScaffoldMessengerState messenger,
    String message,
  ) {
    messenger.showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }
}
