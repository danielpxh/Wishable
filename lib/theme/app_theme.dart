import 'package:flutter/material.dart';

/// Central Material 3 theme configuration for Wishable (design R13.4).
///
/// Material 3 is enabled via [ThemeData.useMaterial3]. The design language is
/// deliberately minimal: a calm, near-monochrome canvas with a single confident
/// violet accent, expressive tight-tracked display type, soft radii, and almost
/// no hard borders — depth comes from a tonal surface ladder ([AppSurfaces])
/// rather than outlines. Spacing and radii are centralized as design tokens
/// ([AppSpacing], [AppRadii]) so the whole UI stays on one rhythm.
///
/// Icons use the Material Symbols variable font declared in `pubspec.yaml`
/// under the `MaterialSymbolsOutlined` family; [AppIcons] exposes the glyphs
/// the UI uses so the icon set is configured in one place.
abstract final class AppTheme {
  /// Brand seed — a deep indigo/violet that reads modern and premium.
  static const Color _seed = Color(0xFF5B5BD6);

  /// Warm amber accent used for highlights and the brand gradient.
  static const Color brandAccent = Color(0xFFF5A524);

  /// A soft success green used for the "fulfilled" state.
  static const Color brandSuccess = Color(0xFF2FB170);

  /// A deeper success green for small text on light surfaces, where
  /// [brandSuccess] lacks contrast.
  static const Color brandSuccessDeep = Color(0xFF15784A);

  /// The two brand gradient stops used by the logo and splash.
  static const Color brandGradientStart = Color(0xFF6D5BF8);
  static const Color brandGradientEnd = Color(0xFF9B4DFF);

  /// The icon family bundled for the Material Symbols set.
  static const String materialSymbolsFamily = 'MaterialSymbolsOutlined';

  static ThemeData light() => _build(Brightness.light);
  static ThemeData dark() => _build(Brightness.dark);

  static ThemeData _build(Brightness brightness) {
    final bool isDark = brightness == Brightness.dark;
    final AppSurfaces surfaces = AppSurfaces.of(brightness);

    final ColorScheme scheme = ColorScheme.fromSeed(
      seedColor: _seed,
      brightness: brightness,
    ).copyWith(
      // A warm secondary gives the UI a two-tone, premium feel rather than a
      // single monochrome hue.
      secondary: brandAccent,
      // Minimal look: no M3 surface tint wash on elevated components — depth is
      // carried by the explicit surface ladder instead.
      surfaceTint: Colors.transparent,
      surface: surfaces.canvas,
      // Keep tonal container roles aligned to the ladder so cards, sheets and
      // selection fills share one calm neutral family.
      surfaceContainerLowest: surfaces.canvas,
      surfaceContainerLow: surfaces.raised,
      surfaceContainer: surfaces.raised,
      surfaceContainerHigh: surfaces.overlay,
      surfaceContainerHighest: surfaces.overlay,
    );

    final TextTheme baseText = _textTheme(
      (isDark ? Typography.whiteMountainView : Typography.blackMountainView)
          .apply(fontFamilyFallback: const <String>['Roboto']),
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: surfaces.canvas,
      visualDensity: VisualDensity.adaptivePlatformDensity,
      splashFactory: InkSparkle.splashFactory,
      textTheme: baseText,

      appBarTheme: AppBarTheme(
        backgroundColor: surfaces.canvas,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: baseText.titleLarge?.copyWith(
          color: scheme.onSurface,
        ),
      ),

      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: surfaces.raised,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.lg),
        ),
      ),

      listTileTheme: ListTileThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
        ),
        iconColor: scheme.onSurfaceVariant,
      ),

      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surfaces.raised,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.md,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
          borderSide: BorderSide(color: scheme.primary, width: 2),
        ),
      ),

      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 52),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.md),
          ),
          textStyle: baseText.labelLarge,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 52),
          side: BorderSide(color: scheme.outlineVariant),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.md),
          ),
          textStyle: baseText.labelLarge,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(textStyle: baseText.labelLarge),
      ),

      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: surfaces.raised,
        elevation: 0,
        height: 68,
        surfaceTintColor: Colors.transparent,
        indicatorColor: scheme.primary.withValues(alpha: isDark ? 0.24 : 0.14),
        labelBehavior: NavigationDestinationLabelBehavior.onlyShowSelected,
        labelTextStyle: WidgetStatePropertyAll<TextStyle>(
          (baseText.labelMedium ?? const TextStyle())
              .copyWith(fontWeight: FontWeight.w600),
        ),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: surfaces.canvas,
        elevation: 0,
        indicatorColor: scheme.primary.withValues(alpha: isDark ? 0.24 : 0.14),
        selectedLabelTextStyle: baseText.labelMedium?.copyWith(
          fontWeight: FontWeight.w700,
          color: scheme.onSurface,
        ),
        unselectedLabelTextStyle: baseText.labelMedium?.copyWith(
          color: scheme.onSurfaceVariant,
        ),
      ),

      floatingActionButtonTheme: FloatingActionButtonThemeData(
        elevation: 1,
        focusElevation: 1,
        hoverElevation: 2,
        highlightElevation: 1,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
        ),
      ),

      dialogTheme: DialogThemeData(
        backgroundColor: surfaces.overlay,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xl),
        ),
      ),

      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: surfaces.overlay,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadii.xl)),
        ),
      ),

      chipTheme: ChipThemeData(
        backgroundColor: surfaces.overlay,
        side: BorderSide.none,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.pill),
        ),
        labelStyle: baseText.labelMedium,
      ),

      progressIndicatorTheme: ProgressIndicatorThemeData(
        linearTrackColor: scheme.primary.withValues(alpha: isDark ? 0.18 : 0.12),
        linearMinHeight: 6,
        circularTrackColor: scheme.primary.withValues(alpha: isDark ? 0.18 : 0.12),
      ),

      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant.withValues(alpha: isDark ? 0.4 : 0.6),
        thickness: 1,
        space: 1,
      ),

      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: isDark ? surfaces.overlay : const Color(0xFF26263A),
        contentTextStyle: baseText.bodyMedium?.copyWith(color: Colors.white),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.sm),
        ),
      ),
    );
  }

  /// Applies Wishable's expressive, tight-tracked type scale on top of [base].
  /// Display/headline sizes are enlarged and negatively tracked for a modern,
  /// confident feel; body text keeps generous height for calm readability.
  static TextTheme _textTheme(TextTheme base) {
    return base.copyWith(
      displaySmall: base.displaySmall?.copyWith(
        fontWeight: FontWeight.w800,
        letterSpacing: -1.0,
      ),
      headlineLarge: base.headlineLarge?.copyWith(
        fontWeight: FontWeight.w800,
        letterSpacing: -0.8,
      ),
      headlineMedium: base.headlineMedium?.copyWith(
        fontWeight: FontWeight.w800,
        letterSpacing: -0.6,
      ),
      headlineSmall: base.headlineSmall?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.4,
      ),
      titleLarge: base.titleLarge?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.3,
      ),
      titleMedium: base.titleMedium?.copyWith(fontWeight: FontWeight.w600),
      bodyLarge: base.bodyLarge?.copyWith(height: 1.45),
      bodyMedium: base.bodyMedium?.copyWith(height: 1.45),
      labelLarge: base.labelLarge?.copyWith(
        fontWeight: FontWeight.w600,
        letterSpacing: 0.1,
      ),
    );
  }
}

/// The tonal surface ladder for a given brightness. Minimal, near-monochrome
/// neutrals that give depth through layering (canvas → raised → overlay)
/// instead of borders and shadows. Dark mode uses a subtle violet undertone so
/// the brand hue carries through even on neutral chrome.
///
/// - [canvas]  — the scaffold / app background (the lowest layer).
/// - [raised]  — cards, nav surfaces, inputs (one step above the canvas).
/// - [overlay] — dialogs, sheets, chips, selection fills (the top layer).
@immutable
class AppSurfaces {
  const AppSurfaces({
    required this.canvas,
    required this.raised,
    required this.overlay,
  });

  final Color canvas;
  final Color raised;
  final Color overlay;

  static const AppSurfaces _light = AppSurfaces(
    canvas: Color(0xFFF6F6FB),
    raised: Color(0xFFFFFFFF),
    overlay: Color(0xFFEFEFF6),
  );

  static const AppSurfaces _dark = AppSurfaces(
    canvas: Color(0xFF0E0E16),
    raised: Color(0xFF17171F),
    overlay: Color(0xFF1F1F2B),
  );

  /// The surface ladder for [brightness].
  static AppSurfaces of(Brightness brightness) =>
      brightness == Brightness.dark ? _dark : _light;
}

/// Spacing scale (logical pixels) used across the UI so layout stays on one
/// consistent 4/8-based rhythm.
abstract final class AppSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 16;
  static const double lg = 24;
  static const double xl = 32;
  static const double xxl = 48;
}

/// Corner-radius scale (logical pixels). Soft, generous radii are a core part
/// of the minimal, friendly look.
abstract final class AppRadii {
  static const double sm = 10;
  static const double md = 14;
  static const double lg = 20;
  static const double xl = 26;

  /// Fully rounded (pill/chip) radius.
  static const double pill = 999;
}

/// Material Symbols glyphs used across the app, keyed to the bundled
/// `MaterialSymbolsOutlined` font family. Code points follow the Material
/// Symbols set. Centralizing them keeps the icon set configuration in one spot.
abstract final class AppIcons {
  static const IconData all =
      IconData(0xe8f1, fontFamily: AppTheme.materialSymbolsFamily);
  static const IconData active =
      IconData(0xe837, fontFamily: AppTheme.materialSymbolsFamily);
  static const IconData inProgress =
      IconData(0xe922, fontFamily: AppTheme.materialSymbolsFamily);
  static const IconData completed =
      IconData(0xe86c, fontFamily: AppTheme.materialSymbolsFamily);
  static const IconData settings =
      IconData(0xe8b8, fontFamily: AppTheme.materialSymbolsFamily);

  /// Database / raw SQLite export (R11.1). Material Symbols `database`.
  static const IconData database =
      IconData(0xf20e, fontFamily: AppTheme.materialSymbolsFamily);

  /// JSON export (R11.2). Material Symbols `data_object`.
  static const IconData json =
      IconData(0xeae6, fontFamily: AppTheme.materialSymbolsFamily);

  /// CSV / tabular export (R11.3). Material Symbols `csv`.
  static const IconData csv =
      IconData(0xf838, fontFamily: AppTheme.materialSymbolsFamily);

  /// Restore / import from a backup file (R12.1). Material Symbols
  /// `restore_page`.
  static const IconData restore =
      IconData(0xf3fb, fontFamily: AppTheme.materialSymbolsFamily);

  /// Completion celebration (R7.1). Material Symbols `celebration`.
  static const IconData celebration =
      IconData(0xea65, fontFamily: AppTheme.materialSymbolsFamily);
}
