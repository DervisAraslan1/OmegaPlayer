import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Omega renkleri: sinema salonu karanlığı, vurgu rengi içerikten değişir.
class OC {
  static const bg = Color(0xFF07080D);
  static const bg2 = Color(0xFF10121B);
  static const card = Color(0xFF11131C);
  static const line = Color(0x17DCE4FF);
  static const line2 = Color(0x24DCE4FF);
  static const fg = Color(0xFFEEF0F7);
  static const dim = Color(0xFFA3A8BB);
  static const faint = Color(0xFF666C82);
  static const accent = Color(0xFFFFB36B);
  static const ok = Color(0xFF3DDC97);
  static const bad = Color(0xFFFF7A7A);
}

/// Hover/odak ile değişen, arka plan ışımasını boyayan vurgu rengi.
final accentNotifier = ValueNotifier<Color>(OC.accent);

TextStyle display(double size, {FontWeight w = FontWeight.w700, Color? c, double ls = -0.03, double h = 1.0}) =>
    GoogleFonts.unbounded(fontSize: size, fontWeight: w, color: c ?? OC.fg, letterSpacing: size * ls, height: h);

TextStyle body(double size, {FontWeight w = FontWeight.w500, Color? c, double h = 1.45}) =>
    GoogleFonts.manrope(fontSize: size, fontWeight: w, color: c ?? OC.fg, height: h);

TextStyle mono(double size, {Color? c}) => GoogleFonts.jetBrainsMono(fontSize: size, color: c ?? OC.dim);

TextStyle label(double size, {Color? c}) =>
    GoogleFonts.unbounded(fontSize: size, fontWeight: FontWeight.w500, color: c ?? OC.dim, letterSpacing: size * .16);

ThemeData omegaTheme() {
  final base = ThemeData(brightness: Brightness.dark, useMaterial3: true);
  return base.copyWith(
    scaffoldBackgroundColor: OC.bg,
    colorScheme: const ColorScheme.dark(primary: OC.accent, surface: OC.bg, onSurface: OC.fg),
    textTheme: base.textTheme.apply(fontFamily: GoogleFonts.manrope().fontFamily, bodyColor: OC.fg, displayColor: OC.fg),
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    hoverColor: Colors.transparent,
    focusColor: Colors.transparent,
    textSelectionTheme: const TextSelectionThemeData(cursorColor: OC.accent, selectionColor: Color(0x55FFB36B)),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: OC.accent),
  );
}

/// Görsel yokken başlıktan türetilen renkli zemin.
Color hueColor(String s, {double l = .38}) {
  var h = 0;
  for (final c in s.codeUnits) {
    h = (h * 31 + c) % 360;
  }
  return HSLColor.fromAHSL(1, h.toDouble(), .55, l).toColor();
}

String fmtTime(double sec) {
  final s = sec.isFinite ? sec.floor() : 0;
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, x = s % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(x)}' : '$m:${two(x)}';
}

String fmtDur(double sec) {
  final h = sec ~/ 3600, m = ((sec % 3600) / 60).round();
  if (h > 0) return m > 0 ? '$h sa $m dk' : '$h sa';
  return '${m < 1 ? 1 : m} dk';
}
