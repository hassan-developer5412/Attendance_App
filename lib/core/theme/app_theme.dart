import 'package:material_ui/material_ui.dart';

import 'package:attendance_app/core/utils/responsive.dart';

/// Centralized theming for the Attendance Management System.
class AppTheme {
  AppTheme._();

  static ThemeData get light {
    final colorScheme = const ColorScheme(
      brightness: Brightness.light,
      primary: Color(0xFF09090B),
      onPrimary: Color(0xFFFFFFFF),
      primaryContainer: Color(0xFFE4E4E7),
      onPrimaryContainer: Color(0xFF09090B),
      secondary: Color(0xFF3F3F46),
      onSecondary: Color(0xFFFFFFFF),
      secondaryContainer: Color(0xFFE4E4E7),
      onSecondaryContainer: Color(0xFF18181B),
      tertiary: Color(0xFF52525B),
      onTertiary: Color(0xFFFFFFFF),
      tertiaryContainer: Color(0xFFEFEFF1),
      onTertiaryContainer: Color(0xFF27272A),
      error: Color(0xFFDC2626),
      onError: Color(0xFFFFFFFF),
      errorContainer: Color(0xFFFEF2F2),
      onErrorContainer: Color(0xFF991B1B),
      surface: Color(0xFFF6F6F7),
      onSurface: Color(0xFF09090B),
      onSurfaceVariant: Color(0xFF52525B),
      outline: Color(0xFF71717A),
      outlineVariant: Color(0xFFE0E0E5),
      surfaceContainerLowest: Color(0xFFFFFFFF),
      surfaceContainerLow: Color(0xFFFFFFFF),
      surfaceContainer: Color(0xFFEFEFF1),
      surfaceContainerHigh: Color(0xFFE6E6EA),
      surfaceContainerHighest: Color(0xFFDCDEE2),
    );

    return _build(
      brightness: Brightness.light,
      colorScheme: colorScheme,
      statusColors: AppStatusColors.light,
    );
  }

  static ThemeData get dark {
    final colorScheme = const ColorScheme(
      brightness: Brightness.dark,
      primary: Color(0xFFFAFAFA),
      onPrimary: Color(0xFF09090B),
      primaryContainer: Color(0xFF27272A),
      onPrimaryContainer: Color(0xFFFAFAFA),
      secondary: Color(0xFFD4D4D8),
      onSecondary: Color(0xFF18181B),
      secondaryContainer: Color(0xFF1F1F23),
      onSecondaryContainer: Color(0xFFE4E4E7),
      tertiary: Color(0xFFA1A1AA),
      onTertiary: Color(0xFF09090B),
      tertiaryContainer: Color(0xFF18181B),
      onTertiaryContainer: Color(0xFFD4D4D8),
      error: Color(0xFFF87171),
      onError: Color(0xFF450A0A),
      errorContainer: Color(0xFF3B1114),
      onErrorContainer: Color(0xFFFCA5A5),
      surface: Color(0xFF000000),
      onSurface: Color(0xFFFAFAFA),
      onSurfaceVariant: Color(0xFFA1A1AA),
      outline: Color(0xFF52525B),
      outlineVariant: Color(0xFF27272A),
      surfaceContainerLowest: Color(0xFF000000),
      surfaceContainerLow: Color(0xFF09090B),
      surfaceContainer: Color(0xFF111114),
      surfaceContainerHigh: Color(0xFF18181B),
      surfaceContainerHighest: Color(0xFF27272A),
    );

    return _build(
      brightness: Brightness.dark,
      colorScheme: colorScheme,
      statusColors: AppStatusColors.dark,
    );
  }

  static ThemeData _build({
    required Brightness brightness,
    required ColorScheme colorScheme,
    required AppStatusColors statusColors,
  }) {
    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: colorScheme.surface,
      appBarTheme: AppBarTheme(
        backgroundColor: colorScheme.surfaceContainerLow,
        foregroundColor: colorScheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        shape: Border(bottom: BorderSide(color: colorScheme.outlineVariant)),
      ),
      cardTheme: CardThemeData(
        color: colorScheme.surfaceContainerLow,
        elevation: 0,
        margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 0),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: colorScheme.outlineVariant),
        ),
      ),
      dialogTheme: DialogThemeData(
        insetPadding: AppResponsive.dialogInsetPadding,
        backgroundColor: colorScheme.surfaceContainerLow,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colorScheme.surfaceContainerLowest,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: colorScheme.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: colorScheme.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(
            color: colorScheme.primary,
            width: 1.5,
          ),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          padding: const EdgeInsets.symmetric(vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        backgroundColor: colorScheme.surface,
        selectedItemColor: colorScheme.primary,
        unselectedItemColor: colorScheme.onSurfaceVariant,
        type: BottomNavigationBarType.fixed,
        showUnselectedLabels: true,
      ),
      dropdownMenuTheme: DropdownMenuThemeData(
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: colorScheme.surfaceContainerHigh,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(
              color: colorScheme.outlineVariant.withValues(alpha: 0.5),
            ),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(
              color: colorScheme.primary,
              width: 1.5,
            ),
          ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 14,
          ),
        ),
        menuStyle: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(
            colorScheme.surfaceContainerHigh,
          ),
          elevation: const WidgetStatePropertyAll(4),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: colorScheme.outlineVariant),
            ),
          ),
        ),
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(
            colorScheme.surfaceContainerHigh,
          ),
          elevation: const WidgetStatePropertyAll(4),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: colorScheme.outlineVariant),
            ),
          ),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: colorScheme.surfaceContainerHigh,
        elevation: 4,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: colorScheme.outlineVariant),
        ),
      ),
      extensions: <ThemeExtension<dynamic>>[statusColors],
    );
  }
}

@immutable
class AppStatusColors extends ThemeExtension<AppStatusColors> {
  const AppStatusColors({
    required this.presentFg,
    required this.presentBg,
    required this.presentBorder,
    required this.absentFg,
    required this.absentBg,
    required this.absentBorder,
    required this.lateFg,
    required this.lateBg,
    required this.lateBorder,
    required this.leaveFg,
    required this.leaveBg,
    required this.leaveBorder,
    required this.pendingFg,
    required this.pendingBg,
    required this.pendingBorder,
  });

  final Color presentFg, presentBg, presentBorder;
  final Color absentFg, absentBg, absentBorder;
  final Color lateFg, lateBg, lateBorder;
  final Color leaveFg, leaveBg, leaveBorder;
  final Color pendingFg, pendingBg, pendingBorder;

  static const light = AppStatusColors(
    presentFg: Color(0xFF15803D),
    presentBg: Color(0xFFDCFCE7),
    presentBorder: Color(0xFFBBF7D0),
    absentFg: Color(0xFFB91C1C),
    absentBg: Color(0xFFFEE2E2),
    absentBorder: Color(0xFFFECACA),
    lateFg: Color(0xFFB45309),
    lateBg: Color(0xFFFEF3C7),
    lateBorder: Color(0xFFFDE68A),
    leaveFg: Color(0xFF1D4ED8),
    leaveBg: Color(0xFFDBEAFE),
    leaveBorder: Color(0xFFBFDBFE),
    pendingFg: Color(0xFF52525B),
    pendingBg: Color(0xFFF4F4F5),
    pendingBorder: Color(0xFFE4E4E7),
  );

  static const dark = AppStatusColors(
    presentFg: Color(0xFF4ADE80),
    presentBg: Color(0xFF052E16),
    presentBorder: Color(0xFF14532D),
    absentFg: Color(0xFFF87171),
    absentBg: Color(0xFF3B0A0C),
    absentBorder: Color(0xFF7F1D1D),
    lateFg: Color(0xFFFBBF24),
    lateBg: Color(0xFF331B04),
    lateBorder: Color(0xFF78350F),
    leaveFg: Color(0xFF60A5FA),
    leaveBg: Color(0xFF0A1D3D),
    leaveBorder: Color(0xFF1E3A8A),
    pendingFg: Color(0xFFA1A1AA),
    pendingBg: Color(0xFF18181B),
    pendingBorder: Color(0xFF27272A),
  );

  @override
  AppStatusColors copyWith({
    Color? presentFg,
    Color? presentBg,
    Color? presentBorder,
    Color? absentFg,
    Color? absentBg,
    Color? absentBorder,
    Color? lateFg,
    Color? lateBg,
    Color? lateBorder,
    Color? leaveFg,
    Color? leaveBg,
    Color? leaveBorder,
    Color? pendingFg,
    Color? pendingBg,
    Color? pendingBorder,
  }) =>
      AppStatusColors(
        presentFg: presentFg ?? this.presentFg,
        presentBg: presentBg ?? this.presentBg,
        presentBorder: presentBorder ?? this.presentBorder,
        absentFg: absentFg ?? this.absentFg,
        absentBg: absentBg ?? this.absentBg,
        absentBorder: absentBorder ?? this.absentBorder,
        lateFg: lateFg ?? this.lateFg,
        lateBg: lateBg ?? this.lateBg,
        lateBorder: lateBorder ?? this.lateBorder,
        leaveFg: leaveFg ?? this.leaveFg,
        leaveBg: leaveBg ?? this.leaveBg,
        leaveBorder: leaveBorder ?? this.leaveBorder,
        pendingFg: pendingFg ?? this.pendingFg,
        pendingBg: pendingBg ?? this.pendingBg,
        pendingBorder: pendingBorder ?? this.pendingBorder,
      );

  @override
  AppStatusColors lerp(ThemeExtension<AppStatusColors>? other, double t) {
    if (other is! AppStatusColors) return this;
    return AppStatusColors(
      presentFg: Color.lerp(presentFg, other.presentFg, t)!,
      presentBg: Color.lerp(presentBg, other.presentBg, t)!,
      presentBorder: Color.lerp(presentBorder, other.presentBorder, t)!,
      absentFg: Color.lerp(absentFg, other.absentFg, t)!,
      absentBg: Color.lerp(absentBg, other.absentBg, t)!,
      absentBorder: Color.lerp(absentBorder, other.absentBorder, t)!,
      lateFg: Color.lerp(lateFg, other.lateFg, t)!,
      lateBg: Color.lerp(lateBg, other.lateBg, t)!,
      lateBorder: Color.lerp(lateBorder, other.lateBorder, t)!,
      leaveFg: Color.lerp(leaveFg, other.leaveFg, t)!,
      leaveBg: Color.lerp(leaveBg, other.leaveBg, t)!,
      leaveBorder: Color.lerp(leaveBorder, other.leaveBorder, t)!,
      pendingFg: Color.lerp(pendingFg, other.pendingFg, t)!,
      pendingBg: Color.lerp(pendingBg, other.pendingBg, t)!,
      pendingBorder: Color.lerp(pendingBorder, other.pendingBorder, t)!,
    );
  }
}