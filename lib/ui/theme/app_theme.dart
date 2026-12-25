import 'package:material_ui/material_ui.dart';

class XiaolvshuTheme {
  static const Color brandGreen = Color(0xFF16A34A);
  static const Color deepGreen = Color(0xFF15803D);
  static const Color softGreen = Color(0xFFDCFCE7);
  static const Color surfaceBg = Color(0xFFF6F8F7);

  static ThemeData light() {
    final scheme = ColorScheme.fromSeed(
      seedColor: brandGreen,
      primary: brandGreen,
      surface: Colors.white,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: surfaceBg,
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.white,
        foregroundColor: Color(0xFF111827),
        elevation: 0,
        scrolledUnderElevation: 0.5,
        centerTitle: false,
      ),
      cardTheme: CardThemeData(
        color: Colors.white,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: Color(0xFFE5E7EB), width: 0.8),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: const Color(0xFFF3F4F6),
        selectedColor: softGreen,
        labelStyle: const TextStyle(fontSize: 12, color: Color(0xFF1F2937)),
        side: BorderSide.none,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
    );
  }
}
