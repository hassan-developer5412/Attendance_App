import 'package:material_ui/material_ui.dart';

class PhoneWhatsAppFields extends StatefulWidget {
  const PhoneWhatsAppFields({
    super.key,
    this.initialPhone,
    this.initialWhatsapp,
    this.phoneLabel = 'Phone Number',
    this.whatsappLabel = 'WhatsApp Number',
    this.sameAsPhoneLabel = 'Same as Phone',
    this.enabled = true,
    this.onChanged,
  });

  final String? initialPhone;
  final String? initialWhatsapp;
  final String phoneLabel;
  final String whatsappLabel;
  final String sameAsPhoneLabel;
  final bool enabled;
  final ValueChanged<({String? phone, String? whatsapp})>? onChanged;

  @override
  State<PhoneWhatsAppFields> createState() => _PhoneWhatsAppFieldsState();
}

class _PhoneWhatsAppFieldsState extends State<PhoneWhatsAppFields> {
  late final TextEditingController _phoneController;
  late final TextEditingController _whatsappController;
  late bool _sameAsPhone;

  @override
  void initState() {
    super.initState();
    _phoneController = TextEditingController(text: widget.initialPhone ?? '');
    _sameAsPhone =
        (widget.initialWhatsapp ?? '').trim().isEmpty ||
        widget.initialWhatsapp == widget.initialPhone;
    _whatsappController = TextEditingController(
      text: _sameAsPhone
          ? widget.initialPhone ?? ''
          : widget.initialWhatsapp ?? '',
    );
  }

  @override
  void dispose() {
    _phoneController.dispose();
    _whatsappController.dispose();
    super.dispose();
  }

  String? _optional(String value) {
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  void _emit() {
    widget.onChanged?.call((
      phone: _optional(_phoneController.text),
      whatsapp: _optional(_whatsappController.text),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextFormField(
          controller: _phoneController,
          enabled: widget.enabled,
          keyboardType: TextInputType.phone,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(
            labelText: widget.phoneLabel,
            hintText: 'Optional',
            prefixIcon: const Icon(Icons.phone_outlined),
            suffixIcon: Tooltip(
              message: widget.sameAsPhoneLabel,
              child: Padding(
                padding: const EdgeInsetsDirectional.only(end: 8),
                child: Center(
                  widthFactor: 1,
                  child: Material(
                    color: _sameAsPhone
                        ? colors.secondaryContainer
                        : colors.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(16),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: widget.enabled
                          ? () {
                              setState(() {
                                _sameAsPhone = !_sameAsPhone;
                                if (_sameAsPhone) {
                                  _whatsappController.text =
                                      _phoneController.text;
                                }
                              });
                              _emit();
                            }
                          : null,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 5,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _sameAsPhone
                                  ? Icons.check_rounded
                                  : Icons.chat_outlined,
                              size: 14,
                              color: _sameAsPhone
                                  ? colors.onSecondaryContainer
                                  : colors.onSurfaceVariant,
                            ),
                            const SizedBox(width: 3),
                            Text(
                              'WA same',
                              style: Theme.of(context).textTheme.labelSmall
                                  ?.copyWith(
                                    color: _sameAsPhone
                                        ? colors.onSecondaryContainer
                                        : colors.onSurfaceVariant,
                                  ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            isDense: true,
          ),
          onChanged: (value) {
            if (_sameAsPhone) _whatsappController.text = value;
            _emit();
          },
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeInOut,
          alignment: Alignment.topCenter,
          child: _sameAsPhone
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: TextFormField(
                    controller: _whatsappController,
                    enabled: widget.enabled,
                    keyboardType: TextInputType.phone,
                    decoration: InputDecoration(
                      labelText: widget.whatsappLabel,
                      hintText: 'Optional',
                      prefixIcon: const Icon(Icons.chat_outlined),
                      isDense: true,
                    ),
                    onChanged: (_) => _emit(),
                  ),
                ),
        ),
      ],
    );
  }
}
