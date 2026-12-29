import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:attendance_app/core/theme/app_theme.dart';
import 'package:attendance_app/core/widgets/skeleton_loader.dart';

void main() {
  Future<void> pumpSkeleton(
    WidgetTester tester, {
    required Widget child,
    required ThemeData theme,
    required Size size,
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: child,
      ),
    );
    // Advance one shimmer frame without pumpAndSettle (infinite Repeat animation).
    await tester.pump(const Duration(milliseconds: 200));
  }

  group('DashboardSkeletonView', () {
    for (final entry in <String, ThemeData>{
      'light (Soft Studio)': AppTheme.light,
      'dark (Obsidian OLED)': AppTheme.dark,
    }.entries) {
      testWidgets('renders without overflow on mobile 360x800 in ${entry.key}',
          (tester) async {
        await pumpSkeleton(
          tester,
          child: const DashboardSkeletonView(),
          theme: entry.value,
          size: const Size(360, 800),
        );

        expect(tester.takeException(), isNull);
        expect(find.byType(DashboardSkeletonView), findsOneWidget);
        expect(find.byType(SkeletonShimmer), findsOneWidget);
      });

      testWidgets(
          'renders without overflow on desktop 1280x800 in ${entry.key}',
          (tester) async {
        await pumpSkeleton(
          tester,
          child: const DashboardSkeletonView(),
          theme: entry.value,
          size: const Size(1280, 800),
        );

        expect(tester.takeException(), isNull);
        expect(find.byType(DashboardSkeletonView), findsOneWidget);
        expect(find.byType(SkeletonShimmer), findsOneWidget);
      });
    }
  });

  group('PortalSkeletonView', () {
    for (final entry in <String, ThemeData>{
      'light (Soft Studio)': AppTheme.light,
      'dark (Obsidian OLED)': AppTheme.dark,
    }.entries) {
      testWidgets('renders without overflow on mobile 360x800 in ${entry.key}',
          (tester) async {
        await pumpSkeleton(
          tester,
          child: const PortalSkeletonView(),
          theme: entry.value,
          size: const Size(360, 800),
        );

        expect(tester.takeException(), isNull);
        expect(find.byType(PortalSkeletonView), findsOneWidget);
        expect(find.byType(SkeletonShimmer), findsOneWidget);
      });

      testWidgets(
          'renders without overflow on desktop 1280x800 in ${entry.key}',
          (tester) async {
        await pumpSkeleton(
          tester,
          child: const PortalSkeletonView(),
          theme: entry.value,
          size: const Size(1280, 800),
        );

        expect(tester.takeException(), isNull);
        expect(find.byType(PortalSkeletonView), findsOneWidget);
        expect(find.byType(SkeletonShimmer), findsOneWidget);
      });
    }
  });

  testWidgets('SkeletonBox renders cleanly outside SkeletonShimmer',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(
          body: Center(
            child: SkeletonBox(width: 120, height: 24),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byType(SkeletonBox), findsOneWidget);
  });
}
