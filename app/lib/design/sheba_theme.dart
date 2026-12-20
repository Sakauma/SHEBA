// SPDX-License-Identifier: AGPL-3.0-only

import 'package:material_ui/material_ui.dart';

/// Standardized spacing, radius, and hit-target tokens for SHEBA desktop UI.
abstract final class ShebaSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 24;
  static const double xxxl = 32;

  static const double columnGutter = 18;
  static const double columnGutterCompact = 13;

  static const double panelRadius = 12;
  static const double controlRadius = 8;
  static const double dialogRadius = 16;
  static const double focusRingWidth = 2;

  static const double tabBarHeight = 48;
  static const double minButtonHeight = 36;
  static const double primaryButtonHeight = 38;
  static const double minIconHitTarget = 32;

  static const double railWideWidth = 202;
  static const double railExtraWideWidth = 224;
  static const double railIconWidth = 68;

  static const double inspectorWideMin = 274;
  static const double inspectorWideDefault = 312;
  static const double inspectorWideMax = 348;

  static const double inspectorMediumMin = 248;
  static const double inspectorMediumDefault = 272;
  static const double inspectorMediumMax = 312;
}

/// Adaptive layout buckets derived solely from logical width and text scale.
enum WorkspaceLayoutMode {
  wide,
  medium,
  compact,
}

abstract final class ShebaBreakpoints {
  static const double extraWideMin = 1680;
  static const double wideMin = 1280;
  static const double mediumMin = 931;
  static const double compactSplitMin = 651;
  static const double shortViewportMaxHeight = 840;

  /// Adjusts logical width downward when user text scaling exceeds 100% so
  /// columns degrade cleanly instead of shrinking fonts or overflowing.
  static WorkspaceLayoutMode layoutModeFor({
    required double logicalWidth,
    required double textScale,
  }) {
    final effectiveWidth = logicalWidth / textScale.clamp(1.0, 1.5);
    if (effectiveWidth >= wideMin) {
      return WorkspaceLayoutMode.wide;
    }
    if (effectiveWidth >= mediumMin) {
      return WorkspaceLayoutMode.medium;
    }
    return WorkspaceLayoutMode.compact;
  }

  static double railWidthFor({
    required double logicalWidth,
    required WorkspaceLayoutMode mode,
  }) {
    return switch (mode) {
      WorkspaceLayoutMode.wide => logicalWidth >= extraWideMin
          ? ShebaSpacing.railExtraWideWidth
          : ShebaSpacing.railWideWidth,
      WorkspaceLayoutMode.medium => ShebaSpacing.railIconWidth,
      WorkspaceLayoutMode.compact => 0,
    };
  }

  static double canvasHorizontalPadding(double logicalWidth) {
    return (logicalWidth * 0.024).clamp(20.0, 44.0);
  }
}

/// Complete light and dark semantic color tokens for SHEBA.
///
/// Every text/accent pair meets WCAG AA (>= 4.5:1) and interactive borders
/// meet >= 3.0:1 against their surface.
final class ShebaColors extends ThemeExtension<ShebaColors> {
  const ShebaColors({
    required this.canvas,
    required this.rail,
    required this.surface,
    required this.field,
    required this.plotBg,
    required this.softAccent,
    required this.ink,
    required this.dim,
    required this.edge,
    required this.controlBorder,
    required this.accentText,
    required this.chartLine,
    required this.focusRing,
    required this.primaryFill,
    required this.primaryHover,
    required this.primaryOnFill,
    required this.apTeal,
    required this.goldApple,
    required this.silverApple,
    required this.bronzeApple,
    required this.blueApple,
    required this.materialBlue,
    required this.bondViolet,
    required this.quartzGold,
    required this.success,
    required this.warning,
    required this.danger,
    required this.panelShadow,
  });

  final Color canvas;
  final Color rail;
  final Color surface;
  final Color field;
  final Color plotBg;
  final Color softAccent;
  final Color ink;
  final Color dim;
  final Color edge;
  final Color controlBorder;
  final Color accentText;
  final Color chartLine;
  final Color focusRing;
  final Color primaryFill;
  final Color primaryHover;
  final Color primaryOnFill;

  // Resource semantic colors (always paired with shape/label, never color-only).
  final Color apTeal;
  final Color goldApple;
  final Color silverApple;
  final Color bronzeApple;
  final Color blueApple;
  final Color materialBlue;
  final Color bondViolet;
  final Color quartzGold;

  // Status semantic colors.
  final Color success;
  final Color warning;
  final Color danger;
  final Color panelShadow;

  static const light = ShebaColors(
    canvas: Color(0xFFF6F8FA),
    rail: Color(0xFFEDF1F5),
    surface: Color(0xFFFFFFFF),
    field: Color(0xFFF0F3F6),
    plotBg: Color(0xFFF1F9F7),
    softAccent: Color(0xFFDCF3EE),
    ink: Color(0xFF182C3D),
    dim: Color(0xFF516578),
    edge: Color(0xFFDCE4EA),
    controlBorder: Color(0xFF8295A6),
    accentText: Color(0xFF00796F),
    chartLine: Color(0xFF078D82),
    focusRing: Color(0xFF006E85),
    primaryFill: Color(0xFF006F68),
    primaryHover: Color(0xFF065C58),
    primaryOnFill: Color(0xFFFFFFFF),
    apTeal: Color(0xFF00796F),
    goldApple: Color(0xFF97581F),
    silverApple: Color(0xFF516578),
    bronzeApple: Color(0xFF8C5327),
    blueApple: Color(0xFF3566AA),
    materialBlue: Color(0xFF3566AA),
    bondViolet: Color(0xFF6956AE),
    quartzGold: Color(0xFF97581F),
    success: Color(0xFF00796F),
    warning: Color(0xFF97581F),
    danger: Color(0xFFB42318),
    panelShadow: Color(0x0D193B58),
  );

  static const dark = ShebaColors(
    canvas: Color(0xFF10181F),
    rail: Color(0xFF0C141B),
    surface: Color(0xFF17242E),
    field: Color(0xFF1F303E),
    plotBg: Color(0xFF152E33),
    softAccent: Color(0xFF143E3D),
    ink: Color(0xFFE0EDF6),
    dim: Color(0xFFA2B9CC),
    edge: Color(0xFF2A3C4B),
    controlBorder: Color(0xFF5C7B94),
    accentText: Color(0xFF68DFCE),
    chartLine: Color(0xFF4ACDBB),
    focusRing: Color(0xFF7ED5FF),
    primaryFill: Color(0xFF70DFCE),
    primaryHover: Color(0xFF98E9DC),
    primaryOnFill: Color(0xFF103631),
    apTeal: Color(0xFF68DFCE),
    goldApple: Color(0xFFFFBC7A),
    silverApple: Color(0xFFA2B9CC),
    bronzeApple: Color(0xFFE0A370),
    blueApple: Color(0xFF8CBCFF),
    materialBlue: Color(0xFF8CBCFF),
    bondViolet: Color(0xFFC0ACFC),
    quartzGold: Color(0xFFFFBC7A),
    success: Color(0xFF68DFCE),
    warning: Color(0xFFFFBC7A),
    danger: Color(0xFFFDA29B),
    panelShadow: Color(0x00000000),
  );

  Color resourceSlotColor(int slot) {
    return switch (slot % 3) {
      0 => materialBlue,
      1 => bondViolet,
      _ => quartzGold,
    };
  }

  @override
  ShebaColors copyWith({
    Color? canvas,
    Color? rail,
    Color? surface,
    Color? field,
    Color? plotBg,
    Color? softAccent,
    Color? ink,
    Color? dim,
    Color? edge,
    Color? controlBorder,
    Color? accentText,
    Color? chartLine,
    Color? focusRing,
    Color? primaryFill,
    Color? primaryHover,
    Color? primaryOnFill,
    Color? apTeal,
    Color? goldApple,
    Color? silverApple,
    Color? bronzeApple,
    Color? blueApple,
    Color? materialBlue,
    Color? bondViolet,
    Color? quartzGold,
    Color? success,
    Color? warning,
    Color? danger,
    Color? panelShadow,
  }) {
    return ShebaColors(
      canvas: canvas ?? this.canvas,
      rail: rail ?? this.rail,
      surface: surface ?? this.surface,
      field: field ?? this.field,
      plotBg: plotBg ?? this.plotBg,
      softAccent: softAccent ?? this.softAccent,
      ink: ink ?? this.ink,
      dim: dim ?? this.dim,
      edge: edge ?? this.edge,
      controlBorder: controlBorder ?? this.controlBorder,
      accentText: accentText ?? this.accentText,
      chartLine: chartLine ?? this.chartLine,
      focusRing: focusRing ?? this.focusRing,
      primaryFill: primaryFill ?? this.primaryFill,
      primaryHover: primaryHover ?? this.primaryHover,
      primaryOnFill: primaryOnFill ?? this.primaryOnFill,
      apTeal: apTeal ?? this.apTeal,
      goldApple: goldApple ?? this.goldApple,
      silverApple: silverApple ?? this.silverApple,
      bronzeApple: bronzeApple ?? this.bronzeApple,
      blueApple: blueApple ?? this.blueApple,
      materialBlue: materialBlue ?? this.materialBlue,
      bondViolet: bondViolet ?? this.bondViolet,
      quartzGold: quartzGold ?? this.quartzGold,
      success: success ?? this.success,
      warning: warning ?? this.warning,
      danger: danger ?? this.danger,
      panelShadow: panelShadow ?? this.panelShadow,
    );
  }

  @override
  ShebaColors lerp(ThemeExtension<ShebaColors>? other, double t) {
    if (other is! ShebaColors) {
      return this;
    }
    return ShebaColors(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      rail: Color.lerp(rail, other.rail, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      field: Color.lerp(field, other.field, t)!,
      plotBg: Color.lerp(plotBg, other.plotBg, t)!,
      softAccent: Color.lerp(softAccent, other.softAccent, t)!,
      ink: Color.lerp(ink, other.ink, t)!,
      dim: Color.lerp(dim, other.dim, t)!,
      edge: Color.lerp(edge, other.edge, t)!,
      controlBorder: Color.lerp(controlBorder, other.controlBorder, t)!,
      accentText: Color.lerp(accentText, other.accentText, t)!,
      chartLine: Color.lerp(chartLine, other.chartLine, t)!,
      focusRing: Color.lerp(focusRing, other.focusRing, t)!,
      primaryFill: Color.lerp(primaryFill, other.primaryFill, t)!,
      primaryHover: Color.lerp(primaryHover, other.primaryHover, t)!,
      primaryOnFill: Color.lerp(primaryOnFill, other.primaryOnFill, t)!,
      apTeal: Color.lerp(apTeal, other.apTeal, t)!,
      goldApple: Color.lerp(goldApple, other.goldApple, t)!,
      silverApple: Color.lerp(silverApple, other.silverApple, t)!,
      bronzeApple: Color.lerp(bronzeApple, other.bronzeApple, t)!,
      blueApple: Color.lerp(blueApple, other.blueApple, t)!,
      materialBlue: Color.lerp(materialBlue, other.materialBlue, t)!,
      bondViolet: Color.lerp(bondViolet, other.bondViolet, t)!,
      quartzGold: Color.lerp(quartzGold, other.quartzGold, t)!,
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      panelShadow: Color.lerp(panelShadow, other.panelShadow, t)!,
    );
  }
}

/// Typography helpers enforcing tabular figures on all numeric readouts.
abstract final class ShebaTypography {
  static const String primaryFontFamily = 'Microsoft YaHei UI';
  static const List<String> fallbackFonts = [
    'Segoe UI Variable',
    'Segoe UI',
    'PingFang SC',
    'sans-serif',
  ];
  static const String numericFontFamily = 'Segoe UI Variable';
  static const List<String> numericFallbacks = [
    'Segoe UI',
    'Microsoft YaHei UI',
    'sans-serif',
  ];

  static TextStyle metricHero(ShebaColors colors) => TextStyle(
        fontFamily: numericFontFamily,
        fontFamilyFallback: numericFallbacks,
        fontSize: 32,
        height: 40 / 32,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.6,
        color: colors.ink,
        fontFeatures: const [FontFeature.tabularFigures()],
      );

  static TextStyle numeric(
    ShebaColors colors, {
    double fontSize = 14,
    FontWeight fontWeight = FontWeight.w600,
    Color? color,
  }) =>
      TextStyle(
        fontFamily: numericFontFamily,
        fontFamilyFallback: numericFallbacks,
        fontSize: fontSize,
        height: 1.45,
        fontWeight: fontWeight,
        color: color ?? colors.ink,
        fontFeatures: const [FontFeature.tabularFigures()],
      );

  static TextTheme textTheme(ShebaColors colors) => TextTheme(
        displaySmall: metricHero(colors),
        headlineMedium: TextStyle(
          fontSize: 26,
          height: 34 / 26,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.4,
          color: colors.ink,
        ),
        titleMedium: TextStyle(
          fontSize: 16,
          height: 23 / 16,
          fontWeight: FontWeight.w600,
          color: colors.ink,
        ),
        titleSmall: TextStyle(
          fontSize: 14,
          height: 20 / 14,
          fontWeight: FontWeight.w600,
          color: colors.ink,
        ),
        bodyMedium: TextStyle(
          fontSize: 14,
          height: 21 / 14,
          color: colors.ink,
        ),
        bodySmall: TextStyle(
          fontSize: 13,
          height: 19 / 13,
          color: colors.dim,
        ),
        labelMedium: TextStyle(
          fontSize: 12,
          height: 16 / 12,
          fontWeight: FontWeight.w600,
          letterSpacing: 1.0,
          color: colors.dim,
        ),
      );
}

/// Builds complete Material 3 Light and Dark themes wired to [ShebaColors].
abstract final class ShebaTheme {
  static ThemeData light() => _build(Brightness.light, ShebaColors.light);
  static ThemeData dark() => _build(Brightness.dark, ShebaColors.dark);

  static ThemeData _build(Brightness brightness, ShebaColors colors) {
    final isDark = brightness == Brightness.dark;
    final scheme = ColorScheme(
      brightness: brightness,
      primary: colors.primaryFill,
      onPrimary: colors.primaryOnFill,
      secondary: colors.accentText,
      onSecondary: colors.primaryOnFill,
      error: colors.danger,
      onError: isDark ? const Color(0xFF10181F) : const Color(0xFFFFFFFF),
      surface: colors.surface,
      onSurface: colors.ink,
      surfaceContainerHighest: colors.field,
      outline: colors.controlBorder,
      outlineVariant: colors.edge,
    );

    RoundedRectangleBorder focusableShape({
      required bool focused,
      BorderSide? restingSide,
      double radius = ShebaSpacing.controlRadius,
    }) {
      return RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: focused
            ? BorderSide(
                color: colors.focusRing,
                width: ShebaSpacing.focusRingWidth,
              )
            : (restingSide ?? BorderSide.none),
      );
    }

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: colors.canvas,
      fontFamily: ShebaTypography.primaryFontFamily,
      fontFamilyFallback: ShebaTypography.fallbackFonts,
      dividerColor: colors.edge,
      focusColor: colors.focusRing.withValues(alpha: 0.16),
      hoverColor: colors.field,
      extensions: [colors],
      textTheme: ShebaTypography.textTheme(colors),
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(
            Size(84, ShebaSpacing.primaryButtonHeight),
          ),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          ),
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.disabled)) {
              return colors.primaryFill.withValues(alpha: 0.45);
            }
            if (states.contains(WidgetState.hovered)) {
              return colors.primaryHover;
            }
            return colors.primaryFill;
          }),
          foregroundColor: WidgetStatePropertyAll(colors.primaryOnFill),
          shape: WidgetStateProperty.resolveWith(
            (states) => focusableShape(
              focused: states.contains(WidgetState.focused),
            ),
          ),
          textStyle: const WidgetStatePropertyAll(
            TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(
            Size(76, ShebaSpacing.minButtonHeight),
          ),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          ),
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.hovered)) {
              return colors.field;
            }
            return colors.surface;
          }),
          foregroundColor: WidgetStatePropertyAll(colors.ink),
          shape: WidgetStateProperty.resolveWith(
            (states) => focusableShape(
              focused: states.contains(WidgetState.focused),
              restingSide: BorderSide(color: colors.controlBorder),
            ),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(
            Size(40, ShebaSpacing.minButtonHeight),
          ),
          foregroundColor: WidgetStatePropertyAll(colors.accentText),
          shape: WidgetStateProperty.resolveWith(
            (states) => focusableShape(
              focused: states.contains(WidgetState.focused),
            ),
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(
            Size(ShebaSpacing.minIconHitTarget, ShebaSpacing.minIconHitTarget),
          ),
          foregroundColor: WidgetStatePropertyAll(colors.dim),
          shape: WidgetStateProperty.resolveWith(
            (states) => focusableShape(
              focused: states.contains(WidgetState.focused),
            ),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colors.surface,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(ShebaSpacing.controlRadius),
          borderSide: BorderSide(color: colors.controlBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(ShebaSpacing.controlRadius),
          borderSide: BorderSide(color: colors.controlBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(ShebaSpacing.controlRadius),
          borderSide: BorderSide(
            color: colors.focusRing,
            width: ShebaSpacing.focusRingWidth,
          ),
        ),
      ),
      checkboxTheme: CheckboxThemeData(
        side: BorderSide(color: colors.controlBorder, width: 1.5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return colors.primaryFill;
          }
          return colors.surface;
        }),
        checkColor: WidgetStatePropertyAll(colors.primaryOnFill),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: colors.chartLine,
        inactiveTrackColor: colors.field,
        thumbColor: colors.primaryFill,
        overlayColor: colors.focusRing.withValues(alpha: 0.14),
        trackHeight: 4,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: colors.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(ShebaSpacing.dialogRadius),
          side: BorderSide(color: colors.edge),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 350),
        decoration: BoxDecoration(
          color: colors.ink,
          borderRadius: BorderRadius.circular(6),
        ),
        textStyle: TextStyle(fontSize: 12, color: colors.surface),
      ),
    );
  }
}

extension ShebaThemeContext on BuildContext {
  ShebaColors get shebaColors =>
      Theme.of(this).extension<ShebaColors>() ?? ShebaColors.light;
}
