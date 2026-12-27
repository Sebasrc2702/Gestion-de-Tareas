import 'package:flutter/material.dart';

abstract final class AppTokens {
  // Dark UI sobrio tipo terminal / VS Code IDE
  static const sidebarFondo = Color(0xFF090C10);
  static const canvasFondo = Color(0xFF0D1117);
  static const inspectorFondo = Color(0xFF11161D);
  static const superficie = Color(0xFF161B22);
  static const elevacion = Color(0xFF1F2630);

  // Bordes nítidos de 1px sin glows
  static const borde = Color(0xFF30363D);
  static const bordeFuerte = Color(0xFF484F58);

  // Acentos semánticos sobrios
  static const acento = Color(0xFF3FB950); // Activo / completado / CTA
  static const acentoSecundario = Color(0xFF8B949E); // Neutro técnico IDE
  static const sobreAcento = Color(0xFF090C10);

  // Texto
  static const textoPrincipal = Color(0xFFE6EDF3);
  static const textoSecundario = Color(0xFF8B949E);
  static const textoAtenuado = Color(0xFF6E7681);

  // Semántica
  static const peligro = Color(0xFFF85149); // P1 / error
  static const advertencia = Color(0xFFD29922); // P2 / aviso
  static const exito = Color(0xFF3FB950); // Completado / activo
  static const scrim = Color(0xCC010409);

  static const double breakpointDesktop = 700;
  static const double breakpointWide = 960;

  static const Duration animRapida = Duration(milliseconds: 180);
  static const Duration animMedia = Duration(milliseconds: 220);
  static const Curve curva = Curves.easeOutCubic;

  static const List<String> sansFallback = [
    'Inter',
    'Segoe UI',
    'Roboto',
    'sans-serif',
  ];

  static const List<String> monoFallback = [
    'JetBrains Mono',
    'Fira Code',
    'Cascadia Mono',
    'monospace',
  ];

  static TextStyle monoTabular({
    double fontSize = 12,
    FontWeight fontWeight = FontWeight.w600,
    Color color = textoPrincipal,
    double? letterSpacing,
  }) {
    return TextStyle(
      fontFamily: 'JetBrains Mono',
      fontFamilyFallback: monoFallback,
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      letterSpacing: letterSpacing,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
  }
}

abstract final class AppTheme {
  static ThemeData dark() {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: AppTokens.acento,
      brightness: Brightness.dark,
    ).copyWith(
      primary: AppTokens.acento,
      onPrimary: AppTokens.sobreAcento,
      secondary: AppTokens.acentoSecundario,
      onSecondary: AppTokens.textoPrincipal,
      surface: AppTokens.superficie,
      onSurface: AppTokens.textoPrincipal,
      outline: AppTokens.borde,
      error: AppTokens.peligro,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      fontFamily: 'Inter',
      fontFamilyFallback: AppTokens.sansFallback,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: AppTokens.canvasFondo,
      dividerColor: AppTokens.borde,
      appBarTheme: const AppBarTheme(
        backgroundColor: AppTokens.canvasFondo,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      drawerTheme: const DrawerThemeData(
        backgroundColor: AppTokens.sidebarFondo,
        surfaceTintColor: Colors.transparent,
        scrimColor: AppTokens.scrim,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: AppTokens.superficie,
        surfaceTintColor: Colors.transparent,
        barrierColor: AppTokens.scrim,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: AppTokens.borde),
        ),
      ),
      cardTheme: CardThemeData(
        color: AppTokens.superficie,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: const BorderSide(color: AppTokens.borde),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppTokens.acento,
          foregroundColor: AppTokens.sobreAcento,
          disabledBackgroundColor: AppTokens.elevacion,
          disabledForegroundColor: AppTokens.textoAtenuado,
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppTokens.textoPrincipal,
          side: const BorderSide(color: AppTokens.borde),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppTokens.canvasFondo,
        labelStyle: const TextStyle(color: AppTokens.textoSecundario),
        hintStyle: const TextStyle(color: AppTokens.textoAtenuado),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppTokens.borde),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppTokens.borde),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppTokens.acento, width: 1.4),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: AppTokens.elevacion,
        selectedColor: AppTokens.acento.withAlpha(32),
        side: const BorderSide(color: AppTokens.borde),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
        ),
        labelStyle: const TextStyle(color: AppTokens.textoPrincipal),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: AppTokens.elevacion,
        contentTextStyle: const TextStyle(color: AppTokens.textoPrincipal),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: const BorderSide(color: AppTokens.borde),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: AppTokens.elevacion,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: AppTokens.bordeFuerte),
        ),
        textStyle: const TextStyle(
          color: AppTokens.textoPrincipal,
          fontSize: 12,
        ),
      ),
    );
  }
}
