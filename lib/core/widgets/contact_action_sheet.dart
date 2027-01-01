import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:attendance_app/core/utils/contact_launcher.dart';
import 'package:attendance_app/core/utils/responsive.dart';

class ContactActionGroup {
  const ContactActionGroup({
    required this.title,
    this.phone,
    this.whatsapp,
    this.whatsappMessage,
  });

  final String title;
  final String? phone;
  final String? whatsapp;
  final String? whatsappMessage;

  bool get hasNumbers => _hasNumber(phone) || _hasNumber(whatsapp);
}

bool _hasNumber(String? value) => value?.trim().isNotEmpty == true;

class ContactActionButton extends StatelessWidget {
  const ContactActionButton({
    super.key,
    required this.title,
    this.subtitle,
    required this.groups,
    this.visualDensity = VisualDensity.standard,
  });

  final String title;
  final String? subtitle;
  final List<ContactActionGroup> groups;
  final VisualDensity visualDensity;

  List<ContactActionGroup> get _populatedGroups =>
      groups.where((group) => group.hasNumbers).toList();

  @override
  Widget build(BuildContext context) {
    final populated = _populatedGroups;
    final colorScheme = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: populated.isEmpty
          ? 'No contact numbers saved'
          : 'Contact $title',
      visualDensity: visualDensity,
      icon: Icon(
        Icons.call_outlined,
        color: populated.isNotEmpty
            ? colorScheme.primary
            : colorScheme.onSurface.withValues(alpha: 0.38),
      ),
      onPressed: populated.isEmpty
          ? null
          : () => _showSheet(context, populated),
    );
  }

  Future<void> _showSheet(
    BuildContext context,
    List<ContactActionGroup> populated,
  ) async {
    if (AppResponsive.isMobile(context)) {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (sheetContext) => SafeArea(
          child: _content(sheetContext, populated, scrollable: true),
        ),
      );
      return;
    }

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: _content(dialogContext, populated),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Widget _content(
    BuildContext context,
    List<ContactActionGroup> populated, {
    bool scrollable = false,
  }) {
    final children = <Widget>[
      if (scrollable)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(title, style: Theme.of(context).textTheme.titleLarge),
        ),
      if (subtitle?.trim().isNotEmpty == true)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(subtitle!, style: Theme.of(context).textTheme.bodyMedium),
        ),
      for (var index = 0; index < populated.length; index++) ...[
        if (index > 0) const Divider(height: 24),
        _groupContent(context, populated[index]),
      ],
    ];
    final content = Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
    if (!scrollable) return content;
    return SingleChildScrollView(child: content);
  }

  Widget _groupContent(BuildContext context, ContactActionGroup group) {
    final greeting =
        group.whatsappMessage ??
        'Assalam-o-Alaikum ${subtitle?.trim().isNotEmpty == true ? subtitle : title}, '
            'regarding Government Institute of Leather Technology Gujranwala...';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(group.title, style: Theme.of(context).textTheme.titleMedium),
        if (_hasNumber(group.phone))
          _numberRow(
            context,
            label: 'Phone',
            number: group.phone!,
            actionText: 'Call',
            actionIcon: Icons.call_outlined,
            onAction: () =>
                ContactLauncher.launchPhoneCall(context, group.phone!),
          ),
        if (_hasNumber(group.whatsapp))
          _numberRow(
            context,
            label: 'WhatsApp',
            number: group.whatsapp!,
            actionText: 'WhatsApp',
            actionIcon: Icons.chat_outlined,
            onAction: () => ContactLauncher.launchWhatsApp(
              context,
              group.whatsapp!,
              message: greeting,
            ),
          ),
      ],
    );
  }

  Widget _numberRow(
    BuildContext context, {
    required String label,
    required String number,
    required String actionText,
    required IconData actionIcon,
    required VoidCallback onAction,
  }) {
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$label: $number', maxLines: 2, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            children: [
              TextButton.icon(
                onPressed: onAction,
                icon: Icon(actionIcon, size: 18),
                label: Text(actionText),
              ),
              TextButton.icon(
                onPressed: () => _copyNumber(context, number),
                icon: const Icon(Icons.copy_rounded, size: 18),
                label: const Text('Copy'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _copyNumber(BuildContext context, String number) async {
    await Clipboard.setData(ClipboardData(text: number));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Number copied'),
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: 2),
      ),
    );
  }
}
