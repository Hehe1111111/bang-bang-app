import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/operation_bar.dart';
import 'cosmetics_screen.dart';
import 'favorites_screen.dart';
import 'heroes_screen.dart';
import 'settings_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;
  late final AppState _state;

  /// One per tab: keeps each tab's scroll position and lets a second tap on
  /// the current tab scroll it back to the top.
  final _scrolls = List.generate(_pages.length, (_) => ScrollController());

  static const _pages = <Widget>[
    HeroesScreen(),
    CosmeticsScreen(),
    FavoritesScreen(),
    SettingsScreen(),
  ];

  @override
  void initState() {
    super.initState();
    _state = context.read<AppState>();
    _state.confirmCloseGame = _confirmClose;
  }

  @override
  void dispose() {
    if (_state.confirmCloseGame == _confirmClose) {
      _state.confirmCloseGame = null;
    }
    for (final c in _scrolls) {
      c.dispose();
    }
    super.dispose();
  }

  void _select(int i) {
    if (i != _index) {
      buzz(HapticFeedback.selectionClick);
      setState(() => _index = i);
      return;
    }
    final c = _scrolls[i];
    if (!c.hasClients || c.offset <= 0) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      c.jumpTo(0);
    } else {
      c.animateTo(0,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic);
    }
  }

  Future<bool> _confirmClose() async {
    if (!mounted) return false;
    return confirm(
      context,
      title: 'Close Mobile Legends?',
      message: "It has to be closed while files change. If you're in a match, "
          'this counts as leaving it.',
      action: 'Close game',
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _index == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _index = 0);
      },
      child: Scaffold(
        body: OperationHost(
          child: FadeOnChange(
            value: _index,
            index: _index,
            child: IndexedStack(
              index: _index,
              children: [
                for (var i = 0; i < _pages.length; i++)
                  PrimaryScrollController(
                    controller: _scrolls[i],
                    child: _pages[i],
                  ),
              ],
            ),
          ),
        ),
        bottomNavigationBar: _NavBar(index: _index, onSelected: _select),
      ),
    );
  }
}

class _NavBar extends StatelessWidget {
  final int index;
  final ValueChanged<int> onSelected;

  const _NavBar({required this.index, required this.onSelected});

  static const _items = <(IconData, IconData, String)>[
    (Icons.grid_view_outlined, Icons.grid_view_rounded, 'Heroes'),
    (Icons.auto_awesome_outlined, Icons.auto_awesome, 'Extras'),
    (Icons.favorite_border_rounded, Icons.favorite_rounded, 'Saved'),
    (Icons.settings_outlined, Icons.settings, 'Settings'),
  ];

  @override
  Widget build(BuildContext context) {
    final duration = context.motion(220);
    return Material(
      color: kInk,
      child: Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.viewPaddingOf(context).bottom),
        child: Stack(
          children: [
            Row(
              children: [
                for (var i = 0; i < _items.length; i++)
                  Expanded(child: _item(i, duration)),
              ],
            ),
            // One marker that slides, like the one under the tab strips.
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedAlign(
                  duration: context.motion(260),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment(index / (_items.length - 1) * 2 - 1, -1),
                  child: FractionallySizedBox(
                    widthFactor: 1 / _items.length,
                    child: const Align(
                      alignment: Alignment.topCenter,
                      heightFactor: 1,
                      child: SizedBox(
                          width: 28,
                          height: 3,
                          child: ColoredBox(color: kAccent)),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _item(int i, Duration duration) {
    final (outlined, filled, label) = _items[i];
    final on = i == index;
    final color = on ? kNavSelected : kMutedDark;
    return Semantics(
      button: true,
      selected: on,
      label: label,
      onTap: () => onSelected(i),
      excludeSemantics: true,
      child: InkWell(
        onTap: () => onSelected(i),
        child: PressScale(
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Center(
              heightFactor: 1,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnimatedScale(
                      scale: on ? 1.12 : 1,
                      duration: duration,
                      curve: Curves.easeOutBack,
                      child: AnimatedSwitcher(
                        duration: duration,
                        child: Icon(on ? filled : outlined,
                            key: ValueKey(on), size: 24, color: color),
                      ),
                    ),
                    AnimatedDefaultTextStyle(
                      duration: duration,
                      style:
                          archivo(13, weight: 700, height: 1.2, color: color),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      child: Text(label),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
