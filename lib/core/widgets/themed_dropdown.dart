import 'package:material_ui/material_ui.dart';
import 'package:attendance_app/core/utils/responsive.dart';

/// A themed, responsive dropdown that automatically adapts to screen size:
/// - **Mobile (< 600px):** Opens a Material 3 bottom sheet with ListTile items
/// - **Desktop (>= 600px):** Uses Material 3 DropdownMenu with global theme
///
/// Keeps the existing [AppDropdownButtonFormField] API so all call sites work
/// without changes. Adds optional [validator] for Form integration.
class AppDropdownButtonFormField<T> extends StatefulWidget {
  AppDropdownButtonFormField({
    super.key,
    required this.items,
    required this.onChanged,
    this.initialValue,
    this.hint,
    this.disabledHint,
    this.decoration,
    this.labelText,
    this.hintText,
    this.elevation = 2,
    this.style,
    this.icon,
    this.iconDisabledColor,
    this.iconEnabledColor,
    this.iconSize = 24.0,
    this.isDense = true,
    this.isExpanded = false,
    this.itemHeight,
    this.focusColor,
    this.focusNode,
    this.autofocus = false,
    this.dropdownColor,
    this.menuMaxHeight,
    this.enableFeedback,
    this.alignment = AlignmentDirectional.centerStart,
    this.borderRadius,
    this.padding,
    this.barrierDismissible = true,
    this.mouseCursor,
    this.dropdownMenuItemMouseCursor,
    this.validator,
  }) : assert(
         items == null ||
             items.isEmpty ||
             initialValue == null ||
             items.where((item) => item.value == initialValue).length <= 1,
       );

  final List<DropdownMenuItem<T>>? items;
  final ValueChanged<T?>? onChanged;
  final T? initialValue;
  final Widget? hint;
  final Widget? disabledHint;
  final InputDecoration? decoration;
  final String? labelText;
  final String? hintText;
  final int elevation;
  final TextStyle? style;
  final Widget? icon;
  final Color? iconDisabledColor;
  final Color? iconEnabledColor;
  final double iconSize;
  final bool isDense;
  final bool isExpanded;
  final double? itemHeight;
  final Color? focusColor;
  final FocusNode? focusNode;
  final bool autofocus;
  final Color? dropdownColor;
  final double? menuMaxHeight;
  final bool? enableFeedback;
  final AlignmentGeometry alignment;
  final BorderRadius? borderRadius;
  final EdgeInsetsGeometry? padding;
  final bool barrierDismissible;
  final MouseCursor? mouseCursor;
  final MouseCursor? dropdownMenuItemMouseCursor;
  final FormFieldValidator<T>? validator;

  @override
  State<AppDropdownButtonFormField<T>> createState() =>
      _AppDropdownButtonFormFieldState<T>();
}

class _AppDropdownButtonFormFieldState<T>
    extends State<AppDropdownButtonFormField<T>> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: _extractLabel(
        widget.items
            ?.where((e) => e.value == widget.initialValue)
            .firstOrNull
            ?.child,
      ),
    );
  }

  @override
  void didUpdateWidget(AppDropdownButtonFormField<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialValue != oldWidget.initialValue ||
        widget.items != oldWidget.items) {
      final selectedItem = widget.items
          ?.where((e) => e.value == widget.initialValue)
          .firstOrNull;
      _controller.text = _extractLabel(selectedItem?.child) ?? '';
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String? _extractLabel(Widget? child) {
    if (child is Text) return child.data;
    if (child is RichText) return child.text.toPlainText();
    return null;
  }

  InputDecoration _effectiveDecoration(BuildContext context) {
    final base = widget.decoration ?? const InputDecoration();
    final hasItems = widget.items != null && widget.items!.isNotEmpty;
    final resolvedHintText = hasItems
        ? (widget.hintText ?? base.hintText)
        : (widget.hintText ?? base.hintText ?? 'No options available');
    return base.copyWith(
      labelText: widget.labelText ?? base.labelText,
      hintText: resolvedHintText,
      prefixIcon: widget.icon ?? base.prefixIcon,
      floatingLabelBehavior: FloatingLabelBehavior.always,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isMobile = AppResponsive.isMobile(context);
    if (isMobile) return _buildMobile(context);
    return _buildDesktop(context);
  }

  Widget _buildMobile(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final hasItems = widget.items != null && widget.items!.isNotEmpty;
    final isEnabled = hasItems && widget.onChanged != null;
    final decoration = _effectiveDecoration(context);

    // Resolve selected label safely without throwing
    final selectedItem = widget.items
        ?.where((e) => e.value == widget.initialValue)
        .firstOrNull;
    final selectedLabel = _extractLabel(selectedItem?.child);
    final hintText = hasItems
        ? decoration.hintText
        : (decoration.hintText ?? 'No options available');

    Widget buildTrigger({String? errorText, ValueChanged<T?>? onSelected}) {
      return InkWell(
        onTap: isEnabled
            ? () => _showBottomSheet(context, onSelected: onSelected)
            : null,
        borderRadius: BorderRadius.circular(12),
        child: InputDecorator(
          decoration: decoration.copyWith(
            floatingLabelBehavior: FloatingLabelBehavior.always,
            enabled: isEnabled,
            hintText: hintText,
            errorText: errorText,
            errorMaxLines: errorText != null ? 3 : null,
            suffixIcon: Icon(
              Icons.keyboard_arrow_down_rounded,
              color: isEnabled
                  ? (widget.iconEnabledColor ?? colorScheme.primary)
                  : (widget.iconDisabledColor ??
                        colorScheme.onSurfaceVariant.withValues(alpha: 0.5)),
              size: widget.iconSize,
            ),
          ),
          isEmpty: selectedLabel == null,
          child: selectedLabel != null
              ? DefaultTextStyle.merge(
                  style: textTheme.bodyLarge?.copyWith(
                    color: isEnabled
                        ? colorScheme.onSurface
                        : colorScheme.onSurface.withValues(alpha: 0.5),
                  ),
                  child: Text(selectedLabel, overflow: TextOverflow.ellipsis),
                )
              : null,
        ),
      );
    }

    if (widget.validator != null) {
      return FormField<T>(
        initialValue: widget.initialValue,
        validator: widget.validator,
        builder: (FormFieldState<T> field) {
          return buildTrigger(
            errorText: field.errorText,
            onSelected: (value) {
              field.didChange(value);
              widget.onChanged?.call(value);
            },
          );
        },
      );
    }

    return buildTrigger();
  }

  void _showBottomSheet(BuildContext context, {ValueChanged<T?>? onSelected}) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final decoration = _effectiveDecoration(context);
    final title = decoration.labelText ?? decoration.hintText;

    showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: colorScheme.scrim.withValues(alpha: 0.5),
      builder: (context) {
        return DraggableScrollableSheet(
          initialChildSize: 0.6,
          minChildSize: 0.3,
          maxChildSize: 0.9,
          expand: false,
          builder: (context, scrollController) {
            return Container(
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainer,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(20),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Drag handle
                  Container(
                    margin: const EdgeInsets.only(top: 12, bottom: 8),
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: colorScheme.onSurfaceVariant.withValues(
                        alpha: 0.3,
                      ),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  // Title
                  if (title != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              title,
                              style: textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close_rounded),
                            onPressed: () => Navigator.of(context).pop(),
                            tooltip: 'Close',
                          ),
                        ],
                      ),
                    ),
                  // Items list
                  Expanded(
                    child: ListView.builder(
                      controller: scrollController,
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      itemCount: widget.items?.length ?? 0,
                      itemBuilder: (context, index) {
                        final item = widget.items![index];
                        final isSelected = item.value == widget.initialValue;
                        return Material(
                          type: MaterialType.transparency,
                          child: ListTile(
                            title: DefaultTextStyle.merge(
                              style: textTheme.bodyLarge?.copyWith(
                                color: colorScheme.onSurface,
                              ),
                              child: item.child,
                            ),
                            trailing: isSelected
                                ? Icon(
                                    Icons.check_rounded,
                                    color: colorScheme.primary,
                                    size: 20,
                                  )
                                : null,
                            selected: isSelected,
                            selectedColor: colorScheme.primary,
                            selectedTileColor: colorScheme.primary.withValues(
                              alpha: 0.08,
                            ),
                            onTap: () {
                              if (item.enabled) {
                                if (onSelected != null) {
                                  onSelected(item.value);
                                } else {
                                  widget.onChanged?.call(item.value);
                                }
                                Navigator.of(context).pop();
                              }
                            },
                            enabled: item.enabled,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 4,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildDesktop(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final hasItems = widget.items != null && widget.items!.isNotEmpty;
    final isEnabled = hasItems && widget.onChanged != null;
    final decoration = _effectiveDecoration(context);
    final labelWidget =
        decoration.label ??
        (decoration.labelText != null ? Text(decoration.labelText!) : null);
    final hintText = hasItems
        ? decoration.hintText
        : (decoration.hintText ?? 'No options available');

    final baseInputDecorationTheme = Theme.of(context)
        .dropdownMenuTheme
        .inputDecorationTheme;
    final effectiveInputDecorationTheme =
        (baseInputDecorationTheme ?? const InputDecorationThemeData()).copyWith(
          floatingLabelBehavior: FloatingLabelBehavior.always,
        );

    // Build DropdownMenuEntry list from DropdownMenuItem list
    final dropdownMenuEntries = (widget.items ?? const []).map((item) {
      return DropdownMenuEntry<T?>(
        value: item.value,
        label: _extractLabel(item.child) ?? '',
        enabled: item.enabled,
        style: MenuItemButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        ),
      );
    }).toList();

    Widget buildMenu({String? errorText, ValueChanged<T?>? onSelected}) {
      return LayoutBuilder(
        builder: (context, constraints) {
          return DropdownMenu<T?>(
            enabled: isEnabled,
            initialSelection: widget.initialValue,
            onSelected: isEnabled ? (onSelected ?? widget.onChanged) : null,
            dropdownMenuEntries: dropdownMenuEntries,
            expandedInsets: EdgeInsets.zero,
            requestFocusOnTap: false,
            enableFilter: false,
            enableSearch: false,
            label: labelWidget,
            hintText: hintText,
            textStyle: widget.style ?? textTheme.bodyLarge,
            inputDecorationTheme: effectiveInputDecorationTheme,
            menuStyle: Theme.of(context).dropdownMenuTheme.menuStyle,
            width: widget.isExpanded ? constraints.maxWidth : null,
            leadingIcon: widget.icon ?? decoration.prefixIcon,
            trailingIcon: Icon(
              Icons.keyboard_arrow_down_rounded,
              color: isEnabled
                  ? (widget.iconEnabledColor ?? colorScheme.primary)
                  : (widget.iconDisabledColor ??
                        colorScheme.onSurfaceVariant.withValues(alpha: 0.5)),
              size: widget.iconSize,
            ),
            controller: _controller,
            errorText: errorText,
          );
        },
      );
    }

    if (widget.validator != null) {
      return FormField<T>(
        initialValue: widget.initialValue,
        validator: widget.validator,
        builder: (FormFieldState<T> field) {
          return buildMenu(
            errorText: field.errorText,
            onSelected: (value) {
              field.didChange(value);
              widget.onChanged?.call(value);
            },
          );
        },
      );
    }

    return buildMenu();
  }
}
