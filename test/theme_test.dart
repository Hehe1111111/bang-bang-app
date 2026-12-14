import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bang_bang/theme/app_theme.dart';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  test('themes use the right brightness', () {
    expect(buildAppTheme().brightness, Brightness.light);
    expect(buildDarkTheme().brightness, Brightness.dark);
  });

  for (final b in Brightness.values) {
    test('text colours reach 4.5:1 contrast in ${b.name}', () {
      final cs = appColorScheme(b);
      final surfaces = [
        cs.surface,
        cs.surfaceContainer,
        cs.surfaceContainerHigh,
        cs.surfaceContainerHighest,
      ];
      for (final s in surfaces) {
        expect(_contrast(cs.onSurface, s), greaterThanOrEqualTo(4.5));
        expect(_contrast(cs.onSurfaceVariant, s), greaterThanOrEqualTo(4.5));
      }
      expect(_contrast(cs.onPrimary, cs.primary), greaterThanOrEqualTo(4.5));
      expect(_contrast(cs.onPrimaryContainer, cs.primaryContainer),
          greaterThanOrEqualTo(4.5));
      expect(_contrast(cs.primary, cs.surface), greaterThanOrEqualTo(4.5));
      expect(_contrast(disabledText(b), disabledFill(b)),
          greaterThanOrEqualTo(4.5));
    });
  }

  test('poster colours reach 4.5:1 where text sits on them', () {
    for (final bg in [kInk, kPanelDark, kPanelDisabled]) {
      expect(_contrast(kPaper, bg), greaterThanOrEqualTo(4.5));
      expect(_contrast(kMutedDark, bg), greaterThanOrEqualTo(4.5));
      expect(_contrast(kWarnOnPanel, bg), greaterThanOrEqualTo(4.5));
      expect(_contrast(kNavSelected, bg), greaterThanOrEqualTo(4.5));
    }
    expect(_contrast(kInk, kAccent), greaterThanOrEqualTo(4.5));
    expect(_contrast(kAccent, kInk), greaterThanOrEqualTo(4.5));
    expect(_contrast(kInk, kPaper), greaterThanOrEqualTo(4.5));
    expect(_contrast(kMutedLight, kPaper), greaterThanOrEqualTo(4.5));
    expect(_contrast(const Color(0xFF7A4A00), kPaper), greaterThanOrEqualTo(4.5));
    expect(_contrast(kAccentOnPaper, kPaper), greaterThanOrEqualTo(3));
  });
}
