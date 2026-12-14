import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bang_bang/theme/app_theme.dart';

class _Harness extends StatefulWidget {
  const _Harness({super.key});

  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness> {
  bool dark = true;

  void toggle() => setState(() => dark = !dark);

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      theme: buildAppTheme(),
      darkTheme: buildDarkTheme(),
      themeMode: dark ? ThemeMode.dark : ThemeMode.light,
      home: const _Probe(),
    );
  }
}

class _Probe extends StatelessWidget {
  const _Probe();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(key: const ValueKey('card'), color: context.colors.surface),
    );
  }
}

void main() {
  testWidgets('surface colour follows the theme toggle', (tester) async {
    final harness = GlobalKey<_HarnessState>();
    await tester.pumpWidget(_Harness(key: harness));
    var card = tester.widget<Container>(find.byKey(const ValueKey('card')));
    expect(card.color, appColorScheme(Brightness.dark).surface);

    harness.currentState!.toggle();
    await tester.pumpAndSettle();
    card = tester.widget<Container>(find.byKey(const ValueKey('card')));
    expect(card.color, appColorScheme(Brightness.light).surface);
  });
}
