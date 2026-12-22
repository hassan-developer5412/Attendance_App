import 'package:material_ui/material_ui.dart';

/// Centralized responsive breakpoints, spacing tokens, and adaptive layout
/// helpers for the Attendance Management System.
class AppResponsive {
  AppResponsive._();

  /// Width below which screens use the mobile single-column / stacked layout.
  static const double mobileBreakpoint = 600;

  /// Width at or above which the desktop shell (permanent sidebar, tables) is used.
  static const double desktopBreakpoint = 768;

  /// Width at or above which role management opens a side-by-side detail panel.
  static const double sidePanelBreakpoint = 840;

  /// Width at or above which card grids switch to 3 columns.
  static const double threeColumnBreakpoint = 960;

  /// Default horizontal spacing between side-by-side form fields / controls.
  static const double fieldGap = 12;

  /// Default vertical spacing between stacked form fields.
  static const double stackedFieldGap = 12;

  /// Default outer margin around modal dialogs so they fit comfortably on
  /// narrow mobile screens (~360 dp) without excessive squishing.
  static const EdgeInsets dialogInsetPadding = EdgeInsets.symmetric(
    horizontal: 16,
    vertical: 24,
  );

  /// Whether the full app window width is in mobile range (`< 600 dp`).
  static bool isMobile(BuildContext context) =>
      MediaQuery.sizeOf(context).width < mobileBreakpoint;

  /// Whether a given layout width is in mobile range (`< 600 dp`).
  static bool isMobileWidth(double width) => width < mobileBreakpoint;

  /// Whether a given layout width is in desktop/wide range (`>= 768 dp`).
  static bool isDesktopWidth(double width) => width >= desktopBreakpoint;

  /// Standard horizontal/vertical page padding based on available width.
  static EdgeInsets pagePadding(double width, {double bottom = 16}) {
    if (isMobileWidth(width)) {
      return EdgeInsets.fromLTRB(16, 12, 16, bottom);
    }
    return EdgeInsets.fromLTRB(20, 16, 20, bottom);
  }

  /// Standard card internal padding based on available width.
  static EdgeInsets cardPadding(double width) {
    if (isMobileWidth(width)) {
      return const EdgeInsets.all(12);
    }
    return const EdgeInsets.all(16);
  }

  /// Standard vertical gap between major page sections.
  static double sectionGap(double width) =>
      isMobileWidth(width) ? 16 : 24;
}

/// Renders [children] side-by-side in a [Row] on wide viewports and stacked
/// vertically in a [Column] on mobile screens (`< 600 dp`) or when the parent
/// constraint is narrower than [minRowWidth].
class ResponsiveFormRow extends StatelessWidget {
  const ResponsiveFormRow({
    super.key,
    required this.children,
    this.flexes,
    this.spacing = AppResponsive.fieldGap,
    this.runSpacing = AppResponsive.stackedFieldGap,
    this.minRowWidth = 360,
    this.crossAxisAlignment = CrossAxisAlignment.start,
  });

  final List<Widget> children;
  final List<int>? flexes;
  final double spacing;
  final double runSpacing;
  final double minRowWidth;
  final CrossAxisAlignment crossAxisAlignment;

  @override
  Widget build(BuildContext context) {
    final screenIsMobile = AppResponsive.isMobile(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final stackVertically =
            screenIsMobile || constraints.maxWidth < minRowWidth;

        if (stackVertically) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) SizedBox(height: runSpacing),
                children[i],
              ],
            ],
          );
        }

        return Row(
          crossAxisAlignment: crossAxisAlignment,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) SizedBox(width: spacing),
              Expanded(
                flex: (flexes != null && i < flexes!.length) ? flexes![i] : 1,
                child: children[i],
              ),
            ],
          ],
        );
      },
    );
  }
}

/// Adaptive page header that places [title]/[subtitle] beside [badges] and
/// [actions] on wide widths, and stacks them vertically with a wrapping
/// action bar below `600 dp`.
class ResponsivePageHeader extends StatelessWidget {
  const ResponsivePageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.badges = const [],
    this.actions = const [],
  });

  final Widget title;
  final Widget? subtitle;
  final List<Widget> badges;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final trailingItems = <Widget>[...badges, ...actions];

    return LayoutBuilder(
      builder: (context, constraints) {
        final isMobile = AppResponsive.isMobileWidth(constraints.maxWidth);

        final titleBlock = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            title,
            if (subtitle != null) ...[
              const SizedBox(height: 2),
              subtitle!,
            ],
          ],
        );

        if (trailingItems.isEmpty) {
          return titleBlock;
        }

        final trailingWrap = Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: trailingItems,
        );

        if (isMobile) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              titleBlock,
              const SizedBox(height: 10),
              trailingWrap,
            ],
          );
        }

        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(child: titleBlock),
            const SizedBox(width: 12),
            Flexible(
              flex: 0,
              child: trailingWrap,
            ),
          ],
        );
      },
    );
  }
}
