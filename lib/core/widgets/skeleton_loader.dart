import 'package:material_ui/material_ui.dart';

import 'package:attendance_app/core/utils/responsive.dart';

// ---------------------------------------------------------------------------
// Editable Skeleton Configuration
// ---------------------------------------------------------------------------
// Tweak shimmer timing, radii, breakpoints, and placeholder counts here.
// Updating values in this single section updates both DashboardSkeletonView
// and PortalSkeletonView everywhere in the app.

/// Duration of one full left-to-right shimmer sweep.
const Duration kSkeletonShimmerDuration = Duration(milliseconds: 1400);

/// Duration of the cross-fade from a skeleton view to the real screen.
const Duration kSkeletonFadeDuration = Duration(milliseconds: 250);

/// Default corner radius for cards and rectangular skeleton placeholders.
const double kSkeletonCardRadius = 12.0;

/// Small corner radius for text-line and subtle bar placeholders.
const double kSkeletonLineRadius = 6.0;

/// Breakpoint (in logical pixels) separating mobile and desktop layouts.
const double kSkeletonDesktopBreakpoint = AppResponsive.desktopBreakpoint;

/// Breakpoint (in logical pixels) below which compact mobile spacing is used.
const double kSkeletonMobileBreakpoint = AppResponsive.mobileBreakpoint;

/// Width of the desktop left navigation sidebar placeholder.
const double kSkeletonSidebarWidth = 270.0;

/// Height of the top app bar placeholder.
const double kSkeletonToolbarHeight = 68.0;

/// Number of navigation row placeholders in the desktop sidebar.
const int kSkeletonSidebarNavCount = 8;

/// Total number of Live Overview stat card placeholders.
const int kSkeletonStatCardCount = 10;

/// Number of horizontal tab placeholders in the Student/Parent portal.
const int kSkeletonPortalTabCount = 5;

/// Number of stat card grid columns on mobile (`< 768 px`).
const int kSkeletonMobileStatColumns = 2;

/// Number of stat card grid columns on desktop (`>= 768 px`).
const int kSkeletonDesktopStatColumns = 5;

/// Spacing between stat cards in the overview grid.
const double kSkeletonStatGridSpacing = 12.0;

// ---------------------------------------------------------------------------
// Shimmer Primitives
// ---------------------------------------------------------------------------

class _SkeletonShimmerScope extends InheritedWidget {
  const _SkeletonShimmerScope({
    required this.animation,
    required super.child,
  });

  final Animation<double> animation;

  static Animation<double>? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_SkeletonShimmerScope>()
      ?.animation;

  @override
  bool updateShouldNotify(_SkeletonShimmerScope oldWidget) =>
      oldWidget.animation != animation;
}

/// Shared shimmer animation driver so every descendant [SkeletonBox] sweeps
/// in perfect sync using a single [AnimationController].
class SkeletonShimmer extends StatefulWidget {
  const SkeletonShimmer({
    super.key,
    required this.child,
    this.duration = kSkeletonShimmerDuration,
  });

  final Widget child;
  final Duration duration;

  @override
  State<SkeletonShimmer> createState() => _SkeletonShimmerState();
}

class _SkeletonShimmerState extends State<SkeletonShimmer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.duration,
    )..repeat();
  }

  @override
  void didUpdateWidget(covariant SkeletonShimmer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.duration != widget.duration) {
      _controller
        ..duration = widget.duration
        ..repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _SkeletonShimmerScope(
      animation: _controller,
      child: widget.child,
    );
  }
}

/// A single theme-aware skeleton placeholder block.
///
/// Colors are derived strictly from `Theme.of(context).colorScheme` so both
/// Obsidian OLED (dark) and Soft Studio (light) themes adapt automatically.
class SkeletonBox extends StatelessWidget {
  const SkeletonBox({
    super.key,
    this.width,
    this.height,
    this.borderRadius = kSkeletonCardRadius,
    this.shape = BoxShape.rectangle,
    this.margin,
  });

  final double? width;
  final double? height;
  final double borderRadius;
  final BoxShape shape;
  final EdgeInsetsGeometry? margin;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = colorScheme.brightness == Brightness.dark;
    final baseColor = colorScheme.surfaceContainerHigh;
    final highlightColor = isDark
        ? colorScheme.surfaceContainerHighest
        : colorScheme.surfaceContainerLowest;

    final animation = _SkeletonShimmerScope.maybeOf(context);
    final radius =
        shape == BoxShape.circle ? null : BorderRadius.circular(borderRadius);

    if (animation == null) {
      return Container(
        width: width,
        height: height,
        margin: margin,
        decoration: BoxDecoration(
          color: baseColor,
          shape: shape,
          borderRadius: radius,
        ),
      );
    }

    return AnimatedBuilder(
      animation: animation,
      builder: (context, _) {
        final slide = -1.5 + (animation.value * 3.0);
        return Container(
          width: width,
          height: height,
          margin: margin,
          decoration: BoxDecoration(
            shape: shape,
            borderRadius: radius,
            gradient: LinearGradient(
              begin: Alignment(slide - 0.8, 0),
              end: Alignment(slide + 0.8, 0),
              colors: [baseColor, highlightColor, baseColor],
              stops: const [0.1, 0.5, 0.9],
            ),
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Staff Dashboard Skeleton View
// ---------------------------------------------------------------------------

/// Role-matched loading skeleton for staff roles mirroring `DashboardShell`
/// and the `Live Overview` dashboard layout.
///
/// Adapts between the permanent-sidebar desktop layout (`>= 768 px`) and the
/// collapsed-drawer mobile layout (`< 768 px`).
class DashboardSkeletonView extends StatelessWidget {
  const DashboardSkeletonView({super.key});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return SkeletonShimmer(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isDesktop = constraints.maxWidth >= kSkeletonDesktopBreakpoint;
          final isMobile = constraints.maxWidth < kSkeletonMobileBreakpoint;

          return Scaffold(
            backgroundColor: colorScheme.surface,
            appBar: _DashboardSkeletonAppBar(
              showMenuIcon: !isDesktop,
              isMobile: isMobile,
            ),
            body: isDesktop
                ? Row(
                    children: [
                      const _DashboardSkeletonSidebar(),
                      Expanded(
                        child: _DashboardSkeletonBody(
                          isDesktop: true,
                          isMobile: false,
                        ),
                      ),
                    ],
                  )
                : _DashboardSkeletonBody(
                    isDesktop: false,
                    isMobile: isMobile,
                  ),
          );
        },
      ),
    );
  }
}

class _DashboardSkeletonAppBar extends StatelessWidget
    implements PreferredSizeWidget {
  const _DashboardSkeletonAppBar({
    required this.showMenuIcon,
    required this.isMobile,
  });

  final bool showMenuIcon;
  final bool isMobile;

  @override
  Size get preferredSize => const Size.fromHeight(kSkeletonToolbarHeight);

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final logoHeight = isMobile ? 28.0 : 34.0;
    final logoWidth = isMobile ? 54.0 : 96.0;
    final dividerGap = isMobile ? 10.0 : 14.0;

    return Material(
      color: colorScheme.surfaceContainerLow,
      child: Container(
        height: kSkeletonToolbarHeight,
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: colorScheme.outlineVariant.withValues(alpha: 0.6),
            ),
          ),
        ),
        padding: EdgeInsets.symmetric(horizontal: isMobile ? 12 : 20),
        child: SafeArea(
          bottom: false,
          child: Row(
            children: [
              if (showMenuIcon) ...[
                const SkeletonBox(
                  width: 32,
                  height: 32,
                  borderRadius: 8,
                ),
                const SizedBox(width: 8),
              ] else
                const SizedBox(width: 72),
              Expanded(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Flexible(
                      child: SkeletonBox(
                        width: logoWidth,
                        height: logoHeight,
                        borderRadius: 8,
                      ),
                    ),
                    SizedBox(width: dividerGap),
                    Container(
                      width: 1,
                      height: logoHeight - 4,
                      color: colorScheme.outlineVariant,
                    ),
                    SizedBox(width: dividerGap),
                    Flexible(
                      child: SkeletonBox(
                        width: logoWidth + (isMobile ? 8 : 20),
                        height: logoHeight,
                        borderRadius: 8,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              SkeletonBox(
                width: isMobile ? 64 : 78,
                height: 28,
                borderRadius: 999,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DashboardSkeletonSidebar extends StatelessWidget {
  const _DashboardSkeletonSidebar();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      width: kSkeletonSidebarWidth,
      decoration: BoxDecoration(
        color: colorScheme.surface,
        border: Border(
          right: BorderSide(
            color: colorScheme.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
      ),
      child: Column(
        children: [
          // Brand header card
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 24, 20, 18),
            child: Row(
              children: [
                SkeletonBox(width: 42, height: 42, borderRadius: 12),
                SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SkeletonBox(
                        width: 110,
                        height: 15,
                        borderRadius: kSkeletonLineRadius,
                      ),
                      SizedBox(height: 6),
                      SkeletonBox(
                        width: 148,
                        height: 11,
                        borderRadius: kSkeletonLineRadius,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: colorScheme.outlineVariant),

          // User profile card
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(kSkeletonCardRadius),
              border: Border.all(
                color: colorScheme.outlineVariant.withValues(alpha: 0.6),
              ),
            ),
            child: const Row(
              children: [
                SkeletonBox(
                  width: 36,
                  height: 36,
                  shape: BoxShape.circle,
                ),
                SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SkeletonBox(
                        width: 120,
                        height: 13,
                        borderRadius: kSkeletonLineRadius,
                      ),
                      SizedBox(height: 6),
                      SkeletonBox(
                        width: 72,
                        height: 10,
                        borderRadius: kSkeletonLineRadius,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // Navigation rows
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              physics: const NeverScrollableScrollPhysics(),
              itemCount: kSkeletonSidebarNavCount,
              itemBuilder: (context, index) {
                final isActive = index == 0;
                return Container(
                  margin: const EdgeInsets.symmetric(vertical: 3),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 11,
                  ),
                  decoration: BoxDecoration(
                    color: isActive
                        ? colorScheme.surfaceContainerLow
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(kSkeletonCardRadius),
                    border: isActive
                        ? Border.all(
                            color: colorScheme.outlineVariant
                                .withValues(alpha: 0.5),
                          )
                        : null,
                  ),
                  child: Row(
                    children: [
                      const SkeletonBox(
                        width: 20,
                        height: 20,
                        borderRadius: 6,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: SkeletonBox(
                          height: 13,
                          width: index.isEven ? 116 : 94,
                          borderRadius: kSkeletonLineRadius,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),

          // Bottom logout button placeholder
          Divider(height: 1, color: colorScheme.outlineVariant),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Container(
              height: 44,
              width: double.infinity,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(kSkeletonCardRadius),
                border: Border.all(
                  color: colorScheme.outlineVariant.withValues(alpha: 0.7),
                ),
              ),
              alignment: Alignment.center,
              child: const SkeletonBox(
                width: 84,
                height: 14,
                borderRadius: kSkeletonLineRadius,
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

class _DashboardSkeletonBody extends StatelessWidget {
  const _DashboardSkeletonBody({
    required this.isDesktop,
    required this.isMobile,
  });

  final bool isDesktop;
  final bool isMobile;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final padding = isMobile
        ? const EdgeInsets.fromLTRB(16, 12, 16, 20)
        : const EdgeInsets.fromLTRB(24, 20, 24, 24);
    final columns =
        isDesktop ? kSkeletonDesktopStatColumns : kSkeletonMobileStatColumns;
    final rowCount = (kSkeletonStatCardCount / columns).ceil();

    return SingleChildScrollView(
      physics: const NeverScrollableScrollPhysics(),
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Institute banner card (circular crest + 2 text lines)
          _SkeletonCard(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                const SkeletonBox(
                  width: 48,
                  height: 48,
                  shape: BoxShape.circle,
                ),
                const SizedBox(width: 14),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SkeletonBox(
                        width: 220,
                        height: 18,
                        borderRadius: kSkeletonLineRadius,
                      ),
                      SizedBox(height: 8),
                      SkeletonBox(
                        width: 160,
                        height: 13,
                        borderRadius: kSkeletonLineRadius,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),

          // Live Overview header row
          const Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SkeletonBox(
                      width: 140,
                      height: 18,
                      borderRadius: kSkeletonLineRadius,
                    ),
                    SizedBox(height: 6),
                    SkeletonBox(
                      width: 180,
                      height: 12,
                      borderRadius: kSkeletonLineRadius,
                    ),
                  ],
                ),
              ),
              SizedBox(width: 12),
              SkeletonBox(
                width: 36,
                height: 36,
                shape: BoxShape.circle,
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Stat-card grid (5x2 on desktop, 2-col on mobile)
          for (var r = 0; r < rowCount; r++) ...[
            if (r > 0) const SizedBox(height: kSkeletonStatGridSpacing),
            Row(
              children: [
                for (var c = 0; c < columns; c++) ...[
                  if (c > 0) const SizedBox(width: kSkeletonStatGridSpacing),
                  Expanded(
                    child: (r * columns + c) < kSkeletonStatCardCount
                        ? const _StatCardSkeleton()
                        : const SizedBox.shrink(),
                  ),
                ],
              ],
            ),
          ],

          const SizedBox(height: 20),

          // Weekly Attendance & Monthly Distribution sections
          if (isDesktop)
            const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 3,
                  child: _ChartSectionSkeleton(height: 220),
                ),
                SizedBox(width: 16),
                Expanded(
                  flex: 2,
                  child: _ChartSectionSkeleton(height: 220),
                ),
              ],
            )
          else ...[
            const _ChartSectionSkeleton(height: 190),
            const SizedBox(height: 14),
            const _ChartSectionSkeleton(height: 190),
          ],
          const SizedBox(height: 12),
          Divider(
            height: 1,
            color: colorScheme.outlineVariant.withValues(alpha: 0.25),
          ),
        ],
      ),
    );
  }
}

class _StatCardSkeleton extends StatelessWidget {
  const _StatCardSkeleton();

  @override
  Widget build(BuildContext context) {
    return _SkeletonCard(
      padding: const EdgeInsets.all(14),
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: SkeletonBox(
                    width: 48,
                    height: 22,
                    borderRadius: kSkeletonLineRadius,
                  ),
                ),
              ),
              SizedBox(width: 8),
              SkeletonBox(
                width: 30,
                height: 30,
                shape: BoxShape.circle,
              ),
            ],
          ),
          SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: SkeletonBox(
                  height: 12,
                  borderRadius: kSkeletonLineRadius,
                ),
              ),
              SizedBox(width: 8),
              SkeletonBox(
                width: 14,
                height: 14,
                borderRadius: 4,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ChartSectionSkeleton extends StatelessWidget {
  const _ChartSectionSkeleton({required this.height});

  final double height;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return _SkeletonCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              SkeletonBox(
                width: 150,
                height: 16,
                borderRadius: kSkeletonLineRadius,
              ),
              Spacer(),
              SkeletonBox(
                width: 68,
                height: 22,
                borderRadius: 999,
              ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            height: height - 64,
            width: double.infinity,
            decoration: BoxDecoration(
              color: colorScheme.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: colorScheme.outlineVariant.withValues(alpha: 0.45),
              ),
            ),
            padding: const EdgeInsets.all(14),
            child: const Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(child: SkeletonBox(height: 54, borderRadius: 6)),
                SizedBox(width: 10),
                Expanded(child: SkeletonBox(height: 82, borderRadius: 6)),
                SizedBox(width: 10),
                Expanded(child: SkeletonBox(height: 66, borderRadius: 6)),
                SizedBox(width: 10),
                Expanded(child: SkeletonBox(height: 98, borderRadius: 6)),
                SizedBox(width: 10),
                Expanded(child: SkeletonBox(height: 74, borderRadius: 6)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Student / Parent Portal Skeleton View
// ---------------------------------------------------------------------------

/// Role-matched loading skeleton for `student` and `parent` roles when they
/// do not hold staff dashboard permissions.
class PortalSkeletonView extends StatelessWidget {
  const PortalSkeletonView({super.key});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return SkeletonShimmer(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isMobile = constraints.maxWidth < kSkeletonMobileBreakpoint;
          final horizontalPadding = isMobile ? 16.0 : 24.0;

          return Scaffold(
            backgroundColor: colorScheme.surface,
            appBar: _PortalSkeletonAppBar(isMobile: isMobile),
            body: Column(
              children: [
                // 5-item horizontal tab bar placeholder
                Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerLow,
                    border: Border(
                      bottom: BorderSide(
                        color: colorScheme.outlineVariant.withValues(alpha: 0.7),
                      ),
                    ),
                  ),
                  padding: EdgeInsets.symmetric(
                    horizontal: isMobile ? 8 : 20,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      for (var i = 0; i < kSkeletonPortalTabCount; i++) ...[
                        if (i > 0) SizedBox(width: isMobile ? 6 : 12),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const SkeletonBox(
                                width: 18,
                                height: 18,
                                borderRadius: 5,
                              ),
                              const SizedBox(height: 6),
                              SkeletonBox(
                                height: 10,
                                width: isMobile ? null : 74,
                                borderRadius: kSkeletonLineRadius,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),

                // Main content cards
                Expanded(
                  child: SingleChildScrollView(
                    physics: const NeverScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(
                      horizontalPadding,
                      16,
                      horizontalPadding,
                      24,
                    ),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1040),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // Student profile card
                            _SkeletonCard(
                              padding: const EdgeInsets.all(16),
                              child: const Row(
                                children: [
                                  SkeletonBox(
                                    width: 52,
                                    height: 52,
                                    shape: BoxShape.circle,
                                  ),
                                  SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        SkeletonBox(
                                          width: 180,
                                          height: 17,
                                          borderRadius: kSkeletonLineRadius,
                                        ),
                                        SizedBox(height: 8),
                                        SkeletonBox(
                                          width: 130,
                                          height: 12,
                                          borderRadius: kSkeletonLineRadius,
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 16),

                            // Upcoming Tests & Exams card
                            _SkeletonCard(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Row(
                                    children: [
                                      SkeletonBox(
                                        width: 22,
                                        height: 22,
                                        borderRadius: 6,
                                      ),
                                      SizedBox(width: 10),
                                      Expanded(
                                        child: SkeletonBox(
                                          width: 180,
                                          height: 16,
                                          borderRadius: kSkeletonLineRadius,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 14),
                                  Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.all(14),
                                    decoration: BoxDecoration(
                                      color: colorScheme.surface,
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                        color: colorScheme.outlineVariant
                                            .withValues(alpha: 0.6),
                                      ),
                                    ),
                                    child: const Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        SkeletonBox(
                                          width: 160,
                                          height: 14,
                                          borderRadius: kSkeletonLineRadius,
                                        ),
                                        SizedBox(height: 8),
                                        SkeletonBox(
                                          height: 12,
                                          borderRadius: kSkeletonLineRadius,
                                        ),
                                        SizedBox(height: 6),
                                        SkeletonBox(
                                          width: 120,
                                          height: 12,
                                          borderRadius: kSkeletonLineRadius,
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 16),

                            // Weekly Class & Lab Timetable card
                            _SkeletonCard(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Row(
                                    children: [
                                      SkeletonBox(
                                        width: 22,
                                        height: 22,
                                        borderRadius: 6,
                                      ),
                                      SizedBox(width: 10),
                                      Expanded(
                                        child: SkeletonBox(
                                          width: 220,
                                          height: 16,
                                          borderRadius: kSkeletonLineRadius,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 14),
                                  for (var i = 0; i < 4; i++) ...[
                                    if (i > 0) const SizedBox(height: 10),
                                    Container(
                                      padding: const EdgeInsets.all(12),
                                      decoration: BoxDecoration(
                                        color: colorScheme.surface,
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: colorScheme.outlineVariant
                                              .withValues(alpha: 0.5),
                                        ),
                                      ),
                                      child: const Row(
                                        children: [
                                          SkeletonBox(
                                            width: 56,
                                            height: 14,
                                            borderRadius: kSkeletonLineRadius,
                                          ),
                                          SizedBox(width: 12),
                                          Expanded(
                                            child: SkeletonBox(
                                              height: 14,
                                              borderRadius: kSkeletonLineRadius,
                                            ),
                                          ),
                                          SizedBox(width: 12),
                                          SkeletonBox(
                                            width: 48,
                                            height: 20,
                                            borderRadius: 999,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _PortalSkeletonAppBar extends StatelessWidget
    implements PreferredSizeWidget {
  const _PortalSkeletonAppBar({required this.isMobile});

  final bool isMobile;

  @override
  Size get preferredSize => const Size.fromHeight(kSkeletonToolbarHeight);

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Material(
      color: colorScheme.surfaceContainerLow,
      child: Container(
        height: kSkeletonToolbarHeight,
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: colorScheme.outlineVariant.withValues(alpha: 0.6),
            ),
          ),
        ),
        padding: EdgeInsets.symmetric(horizontal: isMobile ? 12 : 20),
        child: SafeArea(
          bottom: false,
          child: Row(
            children: [
              SizedBox(width: isMobile ? 48 : 76),
              const Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SkeletonBox(
                      width: 140,
                      height: 16,
                      borderRadius: kSkeletonLineRadius,
                    ),
                    SizedBox(height: 6),
                    SkeletonBox(
                      width: 88,
                      height: 12,
                      borderRadius: 999,
                    ),
                  ],
                ),
              ),
              const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SkeletonBox(width: 28, height: 28, borderRadius: 8),
                  SizedBox(width: 8),
                  SkeletonBox(width: 28, height: 28, borderRadius: 8),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Shared Card Wrapper
// ---------------------------------------------------------------------------

class _SkeletonCard extends StatelessWidget {
  const _SkeletonCard({
    required this.child,
    this.padding = const EdgeInsets.all(16),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(kSkeletonCardRadius),
        border: Border.all(
          color: colorScheme.outlineVariant,
        ),
      ),
      child: child,
    );
  }
}
