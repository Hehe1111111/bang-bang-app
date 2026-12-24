import 'package:bang_bang/models/models.dart';
import 'package:bang_bang/screens/favorites_screen.dart';
import 'package:bang_bang/state/app_state.dart';
import 'package:bang_bang/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _ActiveSavedState extends AppState {
  final _saved = const [
    Favorite(heroName: 'Alpha', heroId: 1, skinName: 'Long skin name here'),
  ];

  @override
  List<Favorite> get favorites => _saved;

  @override
  bool isActiveSkin(int heroId, String skinName) => true;
}

void main() {
  testWidgets('an active saved row fits a narrow phone with large text',
      (tester) async {
    tester.view.physicalSize = const Size(320, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final state = _ActiveSavedState();
    addTearDown(state.dispose);
    await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        theme: buildDarkTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: const Scaffold(body: FavoritesScreen()),
      ),
    ));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byTooltip('Restore'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
