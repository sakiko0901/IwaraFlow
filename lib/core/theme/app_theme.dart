import 'package:flutter/material.dart';
import 'package:iwara_flow/features/shared/widgets/sakura_page_route.dart';

class AppTheme {
  const AppTheme._();

  static ThemeData light() => _build(
    const ColorScheme.light(
      primary: Color(0xFFFB7299),
      onPrimary: Colors.white,
      secondary: Color(0xFFE05288),
      secondaryContainer: Color(0xFFFFDDE9),
      onSecondaryContainer: Color(0xFFA12F5A),
      surface: Color(0xFFFDF8FA),
      onSurface: Color(0xFF271F28),
      surfaceContainerHighest: Color(0xFFFCEEF4),
      onSurfaceVariant: Color(0xFF786B75),
      outline: Color(0xFFF4D5E2),
      outlineVariant: Color(0xFFF4D5E2),
    ),
    const Color(0xFFFFF7FA),
  );

  static ThemeData dark() => _build(
    const ColorScheme.dark(
      primary: Color(0xFFFF74A4),
      onPrimary: Color(0xFF3E1026),
      secondary: Color(0xFF67C6FF),
      secondaryContainer: Color(0xFF50273E),
      onSecondaryContainer: Color(0xFFFFB3CE),
      surface: Color(0xFF1B1522),
      onSurface: Color(0xFFF9F0F6),
      surfaceContainerHighest: Color(0xFF261E30),
      onSurfaceVariant: Color(0xFFC3B4C6),
      outline: Color(0xFF3A2D46),
      outlineVariant: Color(0xFF3A2D46),
    ),
    const Color(0xFF130F17),
  );

  static ThemeData _build(ColorScheme colors, Color canvas) {
    final dark = colors.brightness == Brightness.dark;
    final card = dark ? const Color(0xA021192A) : const Color(0xAAFFFFFF);
    final selected = colors.primary.withValues(alpha: 0.17);
    return ThemeData(
      useMaterial3: true,
      colorScheme: colors,
      scaffoldBackgroundColor: canvas,
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: <TargetPlatform, PageTransitionsBuilder>{
          TargetPlatform.android: SakuraPageTransitionsBuilder(),
          TargetPlatform.iOS: SakuraPageTransitionsBuilder(),
          TargetPlatform.windows: SakuraPageTransitionsBuilder(),
          TargetPlatform.macOS: SakuraPageTransitionsBuilder(),
          TargetPlatform.linux: SakuraPageTransitionsBuilder(),
        },
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: dark
            ? const Color(0xFF231A2D)
            : const Color(0xFFFFFBFD),
        surfaceTintColor: Colors.transparent,
        barrierColor: const Color(0x52180E1E),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(color: colors.outlineVariant),
        ),
        titleTextStyle: TextStyle(
          color: colors.onSurface,
          fontSize: 20,
          fontWeight: FontWeight.w700,
        ),
        contentTextStyle: TextStyle(
          color: colors.onSurface,
          fontSize: 14,
          height: 1.5,
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        modalBarrierColor: Color(0x52180E1E),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        elevation: 2,
        backgroundColor: dark
            ? const Color(0xFF2A2035)
            : const Color(0xFFFFF4F8),
        contentTextStyle: TextStyle(color: colors.onSurface, fontSize: 14),
        actionTextColor: colors.onSecondaryContainer,
        closeIconColor: colors.onSurfaceVariant,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
            color: dark ? const Color(0xFF4E395E) : const Color(0xFFF2C6D8),
          ),
        ),
      ),
      cardTheme: CardThemeData(
        color: card,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide.none,
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: canvas,
        foregroundColor: colors.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: Colors.transparent,
        elevation: 0,
        height: 64,
        indicatorColor: selected,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final active = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 12,
            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
            color: active ? colors.primary : colors.onSurfaceVariant,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            color: states.contains(WidgetState.selected)
                ? colors.primary
                : colors.onSurfaceVariant,
          ),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          side: const WidgetStatePropertyAll(BorderSide.none),
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? selected
                : colors.onSurface.withValues(alpha: 0.045),
          ),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: colors.onSurface.withValues(alpha: 0.045),
        selectedColor: selected,
        side: BorderSide.none,
        shape: const StadiumBorder(),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colors.surfaceContainerHighest.withValues(alpha: 0.78),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
      ),
    );
  }
}
