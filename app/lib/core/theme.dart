import 'package:material_ui/material_ui.dart';

class AppTheme {
  static const Color seedColor = Color(0xFF5B6BFF);
  static const Color statusIdle = Color(0xFF6B7280);
  static const Color statusRunning = Color(0xFF10B981);
  static const Color statusRecording = Color(0xFFEF4444);
  static const Color statusWarning = Color(0xFFF59E0B);

  static const List<String> cjkFontFamilyFallback = <String>[
    'Microsoft YaHei UI',
    'Microsoft YaHei',
    'PingFang SC',
    'Noto Sans CJK SC',
    'Noto Sans SC',
    'Source Han Sans SC',
  ];

  static ThemeData dark({String? fontFamily}) {
    final scheme = ColorScheme.fromSeed(
      seedColor: seedColor,
      brightness: Brightness.dark,
      surface: const Color(0xFF14161F),
    );
    final baseText = Typography.material2021()
        .white
        .apply(bodyColor: scheme.onSurface, displayColor: scheme.onSurface)
        .apply(
          fontFamily: fontFamily,
          fontFamilyFallback: cjkFontFamilyFallback,
        );
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      fontFamily: fontFamily,
      fontFamilyFallback: cjkFontFamilyFallback,
      textTheme: baseText,
      scaffoldBackgroundColor: const Color(0xFF0F1118),
      cardTheme: CardThemeData(
        color: const Color(0xFF181B26),
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: Color(0xFF262A3B)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xFF11131C),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: Color(0xFF2B3044)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: Color(0xFF2B3044)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: seedColor, width: 1.5),
        ),
      ),
      dividerColor: const Color(0xFF242838),
    );
  }

  static ThemeData light({String? fontFamily}) {
    final scheme = ColorScheme.fromSeed(
      seedColor: seedColor,
      brightness: Brightness.light,
      surface: Colors.white,
    );
    final baseText = Typography.material2021()
        .black
        .apply(bodyColor: scheme.onSurface, displayColor: scheme.onSurface)
        .apply(
          fontFamily: fontFamily,
          fontFamilyFallback: cjkFontFamilyFallback,
        );
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      colorScheme: scheme,
      fontFamily: fontFamily,
      fontFamilyFallback: cjkFontFamilyFallback,
      textTheme: baseText,
      scaffoldBackgroundColor: const Color(0xFFF4F6FA),
      cardTheme: CardThemeData(
        color: Colors.white,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: Color(0xFFE2E6F0)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xFFF8F9FC),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: Color(0xFFD7DCE8)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: Color(0xFFD7DCE8)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: seedColor, width: 1.5),
        ),
      ),
      dividerColor: const Color(0xFFE3E7F0),
    );
  }
}

TextStyle monoStyle({
  double fontSize = 13,
  FontWeight fontWeight = FontWeight.w500,
  Color? color,
}) {
  return TextStyle(
    fontFamily: 'Consolas',
    fontFamilyFallback: const [
      'Courier New',
      'Microsoft YaHei UI',
      'Microsoft YaHei',
      'monospace',
    ],
    fontSize: fontSize,
    fontWeight: fontWeight,
    color: color,
  );
}
