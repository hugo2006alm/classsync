import 'package:material_ui/material_ui.dart';

class ClassSyncTheme {
  static const _inkTeal = Color(0xFF24534F);
  static const _coral = Color(0xFFB85439);
  static const _paper = Color(0xFFF6F2EA);
  static const _paperDark = Color(0xFF151918);

  static ThemeData light() => _theme(Brightness.light);
  static ThemeData dark() => _theme(Brightness.dark);

  static ThemeData _theme(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final generated = ColorScheme.fromSeed(
      seedColor: _inkTeal,
      brightness: brightness,
      dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
    );
    final scheme = generated.copyWith(
      primary: dark ? const Color(0xFF9CD1C9) : _inkTeal,
      onPrimary: dark ? const Color(0xFF072E2B) : Colors.white,
      primaryContainer: dark
          ? const Color(0xFF183834)
          : const Color(0xFFE0ECE7),
      onPrimaryContainer: dark
          ? const Color(0xFFC8EFE9)
          : const Color(0xFF143532),
      secondary: dark ? const Color(0xFFF2AA95) : _coral,
      onSecondary: dark ? const Color(0xFF4D1B0F) : Colors.white,
      secondaryContainer: dark
          ? const Color(0xFF4A251B)
          : const Color(0xFFF6E3DC),
      onSecondaryContainer: dark
          ? const Color(0xFFFFDCD2)
          : const Color(0xFF542013),
      tertiary: dark ? const Color(0xFFE5C172) : const Color(0xFF836119),
      onTertiary: dark ? const Color(0xFF3A2A06) : Colors.white,
      tertiaryContainer: dark
          ? const Color(0xFF3E3114)
          : const Color(0xFFF2E6C9),
      onTertiaryContainer: dark
          ? const Color(0xFFF8E1A6)
          : const Color(0xFF473309),
      surface: dark ? _paperDark : _paper,
      surfaceContainerLowest: dark
          ? const Color(0xFF101413)
          : const Color(0xFFFFFDF9),
      surfaceContainerLow: dark
          ? const Color(0xFF1B201E)
          : const Color(0xFFF1ECE1),
      surfaceContainer: dark
          ? const Color(0xFF212725)
          : const Color(0xFFEAE3D5),
      surfaceContainerHigh: dark
          ? const Color(0xFF272E2B)
          : const Color(0xFFE3DAC9),
      outline: dark ? const Color(0xFF8C9690) : const Color(0xFF72716A),
      outlineVariant: dark ? const Color(0xFF2E3633) : const Color(0xFFDDD4C6),
    );
    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: scheme.surface,
      visualDensity: VisualDensity.standard,
      fontFamily: 'Manrope',
    );
    const cardRadius = BorderRadius.all(Radius.circular(14));
    const controlRadius = BorderRadius.all(Radius.circular(10));
    const tabular = [FontFeature.tabularFigures()];
    return base.copyWith(
      textTheme: base.textTheme.copyWith(
        displaySmall: base.textTheme.displaySmall?.copyWith(
          fontFamily: 'Fraunces',
          fontWeight: FontWeight.w600,
          letterSpacing: -0.6,
          height: 1.08,
        ),
        headlineLarge: base.textTheme.headlineLarge?.copyWith(
          fontFamily: 'Fraunces',
          fontWeight: FontWeight.w600,
          letterSpacing: -0.5,
          height: 1.12,
        ),
        headlineSmall: base.textTheme.headlineSmall?.copyWith(
          fontFamily: 'Fraunces',
          fontWeight: FontWeight.w600,
          letterSpacing: -0.3,
          height: 1.18,
          fontFeatures: tabular,
        ),
        titleLarge: base.textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
          height: 1.25,
        ),
        titleMedium: base.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w600,
          height: 1.3,
        ),
        bodyLarge: base.textTheme.bodyLarge?.copyWith(height: 1.5),
        bodyMedium: base.textTheme.bodyMedium?.copyWith(
          height: 1.45,
          fontFeatures: tabular,
        ),
        bodySmall: base.textTheme.bodySmall?.copyWith(
          height: 1.4,
          fontFeatures: tabular,
        ),
        labelLarge: base.textTheme.labelLarge?.copyWith(
          fontWeight: FontWeight.w600,
          fontFeatures: tabular,
        ),
        labelMedium: base.textTheme.labelMedium?.copyWith(
          fontWeight: FontWeight.w500,
          fontFeatures: tabular,
        ),
      ),
      cardTheme: CardThemeData(
        margin: EdgeInsets.zero,
        elevation: 0,
        color: scheme.surfaceContainerLowest,
        shape: RoundedRectangleBorder(
          borderRadius: cardRadius,
          side: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerLowest,
        border: const OutlineInputBorder(borderRadius: controlRadius),
        enabledBorder: OutlineInputBorder(
          borderRadius: controlRadius,
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: controlRadius,
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(44, 44),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          textStyle: const TextStyle(
            fontFamily: 'Manrope',
            fontWeight: FontWeight.w600,
          ),
          shape: const RoundedRectangleBorder(borderRadius: controlRadius),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(44, 44),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          textStyle: const TextStyle(
            fontFamily: 'Manrope',
            fontWeight: FontWeight.w600,
          ),
          side: BorderSide(color: scheme.outlineVariant),
          shape: const RoundedRectangleBorder(borderRadius: controlRadius),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(40, 40),
          textStyle: const TextStyle(
            fontFamily: 'Manrope',
            fontWeight: FontWeight.w600,
          ),
          shape: const RoundedRectangleBorder(borderRadius: controlRadius),
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 70,
        elevation: 0,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        backgroundColor: scheme.surfaceContainerLow,
        indicatorColor: scheme.primaryContainer,
        indicatorShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
        ),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            size: 20,
            color: selected
                ? scheme.onPrimaryContainer
                : scheme.onSurfaceVariant,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return base.textTheme.labelSmall?.copyWith(
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? scheme.onSurface : scheme.onSurfaceVariant,
          );
        }),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        useIndicator: true,
        indicatorColor: scheme.primaryContainer,
        indicatorShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
        ),
        selectedIconTheme: IconThemeData(
          size: 20,
          color: scheme.onPrimaryContainer,
        ),
        unselectedIconTheme: IconThemeData(
          size: 20,
          color: scheme.onSurfaceVariant,
        ),
        selectedLabelTextStyle: TextStyle(
          fontFamily: 'Manrope',
          color: scheme.onSurface,
          fontWeight: FontWeight.w600,
        ),
        unselectedLabelTextStyle: TextStyle(
          fontFamily: 'Manrope',
          color: scheme.onSurfaceVariant,
          fontWeight: FontWeight.w500,
        ),
      ),
      dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1),
    );
  }
}
