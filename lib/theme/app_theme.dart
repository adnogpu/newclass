import 'package:material_ui/material_ui.dart';

abstract final class AppTheme {
  static ThemeData light() => _build(Brightness.light);
  static ThemeData dark() => _build(Brightness.dark);

  static ThemeData _build(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    Color pair(int day, int night) => Color(dark ? night : day);
    final colors =
        ColorScheme.fromSeed(
          seedColor: const Color(0xFF2755D8),
          brightness: brightness,
        ).copyWith(
          surface: pair(0xFFFBFAF7, 0xFF11151F),
          onSurface: pair(0xFF192337, 0xFFF5F5F1),
          onSurfaceVariant: pair(0xFF5A6476, 0xFFB3BED1),
          surfaceContainerLowest: pair(0xFFFFFFFF, 0xFF1A202D),
          surfaceContainerLow: pair(0xFFF5F4EF, 0xFF1D2432),
          surfaceContainer: pair(0xFFEFEEE9, 0xFF252C3A),
          surfaceContainerHigh: pair(0xFFEAEAE6, 0xFF2E3544),
          surfaceContainerHighest: pair(0xFFE3E5E9, 0xFF353E50),
          primary: pair(0xFF2755D8, 0xFFA1BAFF),
          onPrimary: pair(0xFFFFFFFF, 0xFF0F234F),
          primaryContainer: pair(0xFFE6EDFF, 0xFF223665),
          onPrimaryContainer: pair(0xFF173EAC, 0xFFDCE6FF),
          secondary: pair(0xFF116B56, 0xFF88D8BB),
          onSecondary: pair(0xFFFFFFFF, 0xFF07392D),
          secondaryContainer: pair(0xFFDDF3E9, 0xFF183E38),
          onSecondaryContainer: pair(0xFF125740, 0xFFB8F1DC),
          tertiary: pair(0xFFAE4715, 0xFFFFAE80),
          onTertiary: pair(0xFFFFFFFF, 0xFF461A04),
          tertiaryContainer: pair(0xFFFFE8D7, 0xFF54301E),
          onTertiaryContainer: pair(0xFF8F3412, 0xFFFFD6BB),
          outlineVariant: pair(0xFFDEE1E6, 0xFF343E50),
          outline: pair(0xFF798294, 0xFF92A0B9),
        );
    final base = ThemeData(useMaterial3: true, colorScheme: colors);
    final text = base.textTheme.apply(
      bodyColor: colors.onSurface,
      displayColor: colors.onSurface,
    );
    final type = text.copyWith(
      headlineSmall: text.headlineSmall?.copyWith(
        fontSize: 28,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.8,
      ),
      titleLarge: text.titleLarge?.copyWith(
        fontSize: 21,
        fontWeight: FontWeight.w700,
      ),
      titleMedium: text.titleMedium?.copyWith(fontWeight: FontWeight.w700),
      titleSmall: text.titleSmall?.copyWith(fontWeight: FontWeight.w700),
      labelLarge: text.labelLarge?.copyWith(
        fontSize: 15,
        fontWeight: FontWeight.w700,
      ),
    );
    OutlineInputBorder field(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: color, width: width),
        );
    final rounded = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
    );
    return base.copyWith(
      textTheme: type,
      scaffoldBackgroundColor: colors.surface,
      appBarTheme: AppBarTheme(
        backgroundColor: colors.surface,
        foregroundColor: colors.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colors.surfaceContainerLowest,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 16,
        ),
        labelStyle: type.bodyLarge?.copyWith(color: colors.onSurfaceVariant),
        hintStyle: type.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
        prefixIconColor: colors.onSurfaceVariant,
        enabledBorder: field(colors.outlineVariant),
        border: field(colors.outlineVariant),
        focusedBorder: field(colors.primary, 1.5),
        errorBorder: field(colors.error),
        focusedErrorBorder: field(colors.error, 1.5),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 50),
          shape: rounded,
          textStyle: type.labelLarge,
          disabledBackgroundColor: colors.surfaceContainerHighest,
          disabledForegroundColor: colors.onSurfaceVariant,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        elevation: 0,
        height: 68,
        backgroundColor: colors.surfaceContainerLowest,
        indicatorColor: Colors.transparent,
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            size: 24,
            color: states.contains(WidgetState.selected)
                ? colors.primary
                : colors.onSurfaceVariant,
          ),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => type.labelMedium?.copyWith(
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w800
                : FontWeight.w500,
            color: states.contains(WidgetState.selected)
                ? colors.primary
                : colors.onSurfaceVariant,
          ),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: colors.outlineVariant,
        thickness: 1,
        space: 1,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        modalBackgroundColor: colors.surface,
        backgroundColor: colors.surface,
        constraints: const BoxConstraints(maxWidth: 560),
        showDragHandle: true,
        dragHandleColor: colors.outlineVariant,
        elevation: 0,
        modalElevation: 0,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: colors.surface,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: colors.onSurface,
        contentTextStyle: type.bodyMedium?.copyWith(color: colors.surface),
        actionTextColor: colors.surface,
        shape: rounded,
      ),
    );
  }
}
