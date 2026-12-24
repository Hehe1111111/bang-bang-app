import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bang_bang/models/catalog.dart';
import 'package:bang_bang/state/app_state.dart';
import 'package:bang_bang/theme/app_theme.dart';
import 'package:bang_bang/util/format.dart';
import 'package:bang_bang/widgets/app_image.dart';
import 'package:bang_bang/widgets/artwork_card.dart';
import 'package:bang_bang/widgets/common.dart';
import 'package:bang_bang/widgets/install_control.dart';
import 'package:bang_bang/widgets/poster.dart';
import 'package:bang_bang/widgets/setup_card.dart';

Widget _host(Widget child, {double textScale = 1.0}) {
  return MaterialApp(
    theme: buildDarkTheme(),
    home: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
      child: Scaffold(body: SingleChildScrollView(child: child)),
    ),
  );
}

class _Strip extends StatefulWidget {
  final List<String> labels;
  final int start;

  const _Strip({required this.labels, this.start = 0});

  @override
  State<_Strip> createState() => _StripState();
}

class _StripState extends State<_Strip> {
  late int selected = widget.start;

  @override
  Widget build(BuildContext context) => UnderlineTabs(
        labels: widget.labels,
        selected: selected,
        onSelected: (i) => setState(() => selected = i),
      );
}

void main() {
  testWidgets('tab strip: fixed label widths and a sliding underline',
      (tester) async {
    await tester.pumpWidget(_host(
      const _Strip(labels: ['All', 'Marksman', 'Fighter']),
    ));
    await tester.pumpAndSettle();
    final under = find.byKey(const ValueKey('tabs-underline'));
    final tab0 = find.byKey(const ValueKey('tab-0'));
    final tab2 = find.byKey(const ValueKey('tab-2'));
    final width0 = tester.getSize(tab0).width;

    // First label sits on the 16 px margin; underline is exactly its width.
    expect(tester.getTopLeft(tab0).dx, 16);
    expect(tester.getTopLeft(under).dx, 16);
    expect(tester.getSize(under).width, width0);
    // 24 px between labels.
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('tab-1'))).dx,
      16 + width0 + 24,
    );

    await tester.tap(find.text('Fighter'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 110));
    expect(tester.getTopLeft(under).dx, greaterThan(16)); // still sliding
    await tester.pumpAndSettle();

    expect(tester.getSize(tab0).width, width0); // no change on select
    expect(tester.getSize(under).width, tester.getSize(tab2).width);
    expect(tester.getTopLeft(under).dx, tester.getTopLeft(tab2).dx);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tab strip scrolls the selection into view at 320 px and 1.3',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_host(
      const _Strip(
        labels: ['All', 'Assassin', 'Fighter', 'Mage', 'Marksman', 'Support'],
        start: 5,
      ),
      textScale: 1.3,
    ));
    await tester.pumpAndSettle();
    final under = find.byKey(const ValueKey('tabs-underline'));
    expect(tester.getTopLeft(under).dx, greaterThanOrEqualTo(0));
    expect(tester.getTopRight(under).dx, lessThanOrEqualTo(320));
    expect(tester.takeException(), isNull);
  });

  testWidgets('artwork card shows Install and calls back', (tester) async {
    var taps = 0;
    await tester.pumpWidget(_host(
      ArtworkCard(
        title: 'Epic skin',
        subtitle: 'Epic',
        imageUrl: '',
        meta: '12 MB · Complete',
        favorite: false,
        onFavorite: () {},
        onAction: () => taps++,
      ),
    ));
    expect(find.text('EPIC SKIN'), findsOneWidget);
    expect(find.text('Install'), findsOneWidget);
    await tester.tap(find.text('Install'));
    expect(taps, 1);
  });

  testWidgets('long names fit tiles and rows at 320 px and 1.3 scale',
      (tester) async {
    await tester.pumpWidget(_host(
      Column(
        children: [
          const SizedBox(
            width: 158,
            height: 180,
            child: ArtTile(
              imageUrl: '',
              title: 'Empress of the Sands',
              tag: '12',
              active: true,
            ),
          ),
          SizedBox(
            width: 320,
            child: ArtworkCard(
              title: 'Empress of the Sands Collector Edition',
              imageUrl: '',
              meta: '14 MB, built Nov 2021',
              warning: 'Older build',
              favorite: false,
              onFavorite: () {},
              onAction: () {},
            ),
          ),
        ],
      ),
      textScale: 1.3,
    ));
    expect(find.text('Older build'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('fullImage rewrites Liquipedia thumbnails only', () {
    expect(
      fullImage(
          'https://liquipedia.net/commons/images/thumb/7/76/X.jpg/475px-X.jpg'),
      'https://liquipedia.net/commons/images/7/76/X.jpg',
    );
    const other = 'https://example.com/a/475px-a.jpg';
    expect(fullImage(other), other);
    expect(isUsableImageUrl('https://via.placeholder.com/10'), isFalse);
    expect(isUsableImageUrl('assets/x.png'), isFalse);
    expect(isUsableImageUrl(''), isFalse);
    expect(isUsableImageUrl('https://example.com/a.jpg'), isTrue);
  });

  testWidgets('artwork card states: active and unavailable', (tester) async {
    await tester.pumpWidget(_host(
      const ArtworkCard(title: 'A', imageUrl: '', active: true),
    ));
    expect(find.byTooltip('Reinstall'), findsOneWidget);
    expect(find.text('Install'), findsNothing);

    await tester.pumpWidget(_host(
      const ArtworkCard(title: 'B', imageUrl: '', unavailable: true),
    ));
    expect(find.text('Unavailable'), findsOneWidget);
  });

  testWidgets('install control: install, progress, check, split button',
      (tester) async {
    final calls = <String>[];
    Widget control(
            {bool active = false,
            bool outdated = false,
            OperationState? progress,
            bool finished = false}) =>
        _host(Row(children: [
          InstallControl(
            active: active,
            outdated: outdated,
            progress: progress,
            finished: finished,
            onInstall: () => calls.add('install'),
            onRestore: () => calls.add('restore'),
          ),
        ]));
    Size size() => tester.getSize(find.byType(InstallControl));

    await tester.pumpWidget(control());
    expect(size().height, 48); // the test font is wider than the real one
    await tester.pumpWidget(control(
        progress: const OperationState(
            running: true,
            message: 'Downloading A',
            step: InstallStep.downloading,
            part: 0.4)));
    await tester.pumpAndSettle();
    expect(find.text('40%'), findsNWidgets(2)); // one per side of the fill
    expect(size(), const Size(98, 48));

    await tester.pumpWidget(control(active: true, finished: true));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.bySemanticsLabel('Installed'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(milliseconds: 200));
    expect(find.bySemanticsLabel('Installed'), findsNothing);
    expect(size(), const Size(98, 48));
    for (final tip in ['Reinstall', 'Restore']) {
      final target = tester.getSize(find.byTooltip(tip));
      expect(target.width, greaterThanOrEqualTo(48));
      expect(target.height, greaterThanOrEqualTo(48));
    }
    await tester.tap(find.byTooltip('Reinstall'));
    await tester.tap(find.byTooltip('Restore'));
    expect(calls, ['install', 'restore']);

    await tester.pumpWidget(control(active: true, outdated: true));
    await tester.pumpAndSettle();
    expect(find.text('Update'), findsOneWidget);
    expect(find.byTooltip('Restore'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('setup card and empty state survive 1.3 text scale',
      (tester) async {
    await tester.pumpWidget(_host(
      Column(
        children: [
          SetupCard(
            step: SetupStep(
              icon: Icons.shield_outlined,
              title: 'Connect Shizuku',
              message: 'Connect to the running Shizuku service.',
              actionLabel: 'Connect',
              onAction: () {},
            ),
          ),
          const EmptyState(
            icon: Icons.favorite_border_rounded,
            title: 'No favorites yet',
            message: 'Tap the heart on a skin to keep it here.',
          ),
        ],
      ),
      textScale: 1.3,
    ));
    expect(find.text('Connect'), findsOneWidget);
    expect(find.text('No favorites yet'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('build dates read the same whether they have a day or not', () {
    expect(formatBuilt('2024-06'), 'Jun 2024');
    expect(formatBuilt('2026-12-03'), '3 Dec 2026');
    expect(formatBuilt('2024-13'), '2024-13');
    expect(formatBuilt('old'), 'old');
  });

  test('packageMeta describes links and packages', () {
    expect(packageMeta(null, '').note, isNotEmpty);
    expect(packageMeta(null, 'x').note, isEmpty);
    const pkg = PackageInfo(
      size: 5 * 1024 * 1024,
      health: PackageHealth.partial,
    );
    final meta = packageMeta(pkg, 'x');
    expect(meta.note, 'Partial package');
    expect(meta.text, contains('5.0 MB'));
  });

  testWidgets('a flick moves to the tab on that side and stops at the ends',
      (tester) async {
    var tab = 0;
    await tester.pumpWidget(MaterialApp(
      home: StatefulBuilder(
        builder: (context, setState) => FlickTabs(
          count: 2,
          selected: tab,
          onSelected: (i) => setState(() => tab = i),
          child: ListView(children: const [SizedBox(height: 2000)]),
        ),
      ),
    ));
    Future<void> flick(double dx) async {
      await tester.fling(find.byType(ListView), Offset(dx, 0), 1000);
      await tester.pumpAndSettle();
    }

    await flick(200);
    expect(tab, 0);
    await flick(-200);
    expect(tab, 1);
    await flick(-200);
    expect(tab, 1);
    await flick(200);
    expect(tab, 0);
  });

  testWidgets('tapping the art of a card shows all of it, and back',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: const SingleChildScrollView(
          child: ArtworkCard(title: 'Skin', imageUrl: '')),
    ));
    double height() => tester.getSize(find.byType(AspectRatio)).height;
    final strip = height();
    await tester.tapAt(const Offset(200, 60));
    await tester.pumpAndSettle();
    expect(height(), closeTo(800 / 1.78, 0.5));
    await tester.tapAt(const Offset(200, 60));
    await tester.pumpAndSettle();
    expect(height(), strip);
  });
}
