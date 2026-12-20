import 'package:bang_bang/models/models.dart';
import 'package:bang_bang/screens/hero_detail_screen.dart';
import 'package:bang_bang/screens/heroes_screen.dart';
import 'package:bang_bang/state/app_state.dart';
import 'package:bang_bang/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _SparseCatalogState extends AppState {
  @override
  List<HeroEntry> get heroes => const [
        HeroEntry(heroInfo: HeroInfo(id: 1, name: 'Dori')),
        HeroEntry(
          heroInfo: HeroInfo(id: 2, name: 'Hirara'),
          skins: [Skin(id: 2, name: 'Quiet Night')],
        ),
        HeroEntry(heroInfo: HeroInfo(id: 3, name: 'Yin', role: 'Fighter')),
      ];

  @override
  bool get loading => false;
}

void main() {
  testWidgets('sparse heroes can be searched, filtered and opened',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final state = _SparseCatalogState();
    addTearDown(state.dispose);
    await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        theme: buildDarkTheme(),
        home: const Scaffold(body: HeroesScreen()),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Fighter'));
    await tester.pumpAndSettle();
    expect(find.text('YIN'), findsOneWidget);
    expect(find.text('HIRARA'), findsNothing);
    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();

    final search = find.byType(TextField);
    await tester.enterText(search, 'quiet night');
    await tester.pumpAndSettle();
    expect(find.text('HIRARA'), findsOneWidget);
    expect(find.text('YIN'), findsNothing);
    await tester.enterText(search, 'dori');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.tap(find.text('DORI'));
    await tester.pumpAndSettle();
    expect(find.byType(HeroDetailScreen), findsOneWidget);
    expect(find.text('No skins listed'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
