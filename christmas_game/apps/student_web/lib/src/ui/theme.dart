import 'package:material_ui/material_ui.dart';

import '../text/fonts.dart';

/// legacy app.css 의 색 그대로
class C {
  C._();
  static const red = Color(0xFFC62828);
  static const redD = Color(0xFF8E1B1B);
  static const green = Color(0xFF1B7F4B);
  static const greenD = Color(0xFF0F5532);
  static const gold = Color(0xFFF2B632);
  static const ink = Color(0xFF1D2433);
  static const muted = Color(0xFF5D6779);
  static const bg = Color(0xFF0F2A45);
  static const line = Color(0xFFE3E7EE);
  static const ghost = Color(0xFFEEF1F6);
  static const light = Color(0xFFDFE6F0);
  static const statBg = Color(0xFFF5F7FB);
}

const kBgGradient = LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  colors: [Color(0xFF0F2A45), Color(0xFF17406B), Color(0xFF1D4F80)],
  stops: [0, .6, 1],
);

ThemeData buildTheme() {
  const base = TextStyle(
    fontFamily: kFontFamily,
    fontFamilyFallback: [kFontFamilyExt],
    color: C.ink,
    fontSize: 16,
    height: 1.35,
  );
  final tt = const TextTheme().apply(fontFamily: kFontFamily, fontFamilyFallback: const [kFontFamilyExt], bodyColor: C.ink, displayColor: C.ink);
  return ThemeData(
    useMaterial3: true,
    fontFamily: kFontFamily,
    fontFamilyFallback: const [kFontFamilyExt],
    colorScheme: ColorScheme.fromSeed(seedColor: C.green, primary: C.green, error: C.red),
    scaffoldBackgroundColor: C.bg,
    textTheme: tt.copyWith(bodyMedium: base, bodyLarge: base.copyWith(fontSize: 17), titleMedium: base.copyWith(fontWeight: FontWeight.w700)),
    splashFactory: NoSplash.splashFactory,
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: C.line, width: 2)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: C.green, width: 2)),
      hintStyle: const TextStyle(color: Color(0xFF9AA3B2), fontFamily: kFontFamily),
    ),
  );
}
