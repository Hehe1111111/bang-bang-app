import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';
import '../theme/app_theme.dart';
import 'common.dart';
import 'poster.dart';
import 'setup_card.dart';

/// Columns of a tile grid of [width].
int gridColumns(double width) => width >= 900 ? 4 : (width >= 600 ? 3 : 2);

/// Page title with an optional line below it.
class PageTitle extends StatelessWidget {
  final String title;
  final String note;

  const PageTitle(this.title, {super.key, this.note = ''});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FitDisplayText(title, maxSize: 74, minSize: 36),
            if (note.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  note,
                  style: context.text.bodyMedium
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
          ],
        ),
      );
}

/// A searchable catalog page: title, banners, the pinned search field with
/// its tab strip, and the results. A sideways flick changes tab.
class BrowsePage extends StatefulWidget {
  final String title;
  final String note;
  final String hint;
  final ValueChanged<String> onSearch;
  final List<String> tabs;
  final int tab;
  final ValueChanged<int> onTab;
  final bool showUpdates;

  /// Loading and load errors take the place of [results].
  final bool empty;
  final Widget results;

  /// What [results] lists: they fade in only when this changes.
  final Object shown;

  const BrowsePage({
    super.key,
    required this.title,
    this.note = '',
    required this.hint,
    required this.onSearch,
    required this.tabs,
    required this.tab,
    required this.onTab,
    this.showUpdates = false,
    required this.empty,
    required this.results,
    required this.shown,
  });

  @override
  State<BrowsePage> createState() => _BrowsePageState();
}

class _BrowsePageState extends State<BrowsePage> {
  final _search = TextEditingController();
  final _header = GlobalKey();
  String _query = '';

  @override
  void didUpdateWidget(BrowsePage old) {
    super.didUpdateWidget(old);
    if (old.tab != widget.tab) _toTop();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _find(String text) {
    setState(() => _query = text);
    _toTop();
    widget.onSearch(text);
  }

  /// To where the header pins: the title stays away if it was scrolled away.
  void _toTop() {
    final scroll = PrimaryScrollController.maybeOf(context);
    final header = _header.currentContext?.findRenderObject();
    if (scroll != null && scroll.hasClients && header is RenderSliver) {
      final top = header.constraints.precedingScrollExtent;
      if (scroll.offset > top) scroll.jumpTo(top);
    }
  }

  Future<void> _refresh() async {
    final error = await context.read<AppState>().reloadCatalog();
    if (mounted && error != null) showSnack(context, error);
  }

  Widget _status(BuildContext context) {
    final (loading, error) =
        context.select((AppState s) => (s.loading, s.loadError));
    return SliverFillRemaining(
      hasScrollBody: false,
      child: loading
          ? const Center(child: CircularProgressIndicator())
          : EmptyState(
              icon: Icons.cloud_off_rounded,
              title: 'Could not load the catalog',
              message: error ?? 'The catalog is empty.',
              actionLabel: 'Try again',
              onAction: _refresh,
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const banner = EdgeInsets.fromLTRB(16, 12, 16, 0);
    return SafeArea(
      bottom: false,
      child: RefreshIndicator(
        onRefresh: _refresh,
        child: FlickTabs(
          count: widget.tabs.length,
          selected: widget.tab,
          onSelected: widget.onTab,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
              SliverToBoxAdapter(
                  child: PageTitle(widget.title, note: widget.note)),
              const SliverToBoxAdapter(child: SetupBanner(padding: banner)),
              if (widget.showUpdates)
                const SliverToBoxAdapter(child: UpdateBanner(padding: banner)),
              SliverPersistentHeader(
                key: _header,
                pinned: true,
                delegate: _FilterHeader(
                  search: TextField(
                    controller: _search,
                    textInputAction: TextInputAction.search,
                    autocorrect: false,
                    onChanged: _find,
                    decoration: InputDecoration(
                      hintText: widget.hint,
                      contentPadding: const EdgeInsets.symmetric(vertical: 10),
                      // Always there, so typing does not move the text.
                      suffixIcon: PopSwitcher(
                        child: _query.isEmpty
                            ? const SizedBox.square(dimension: 48)
                            : IconButton(
                                tooltip: 'Clear search',
                                icon: const Icon(Icons.close_rounded),
                                onPressed: () {
                                  _search.clear();
                                  _find('');
                                },
                              ),
                      ),
                    ),
                  ),
                  strip: UnderlineTabs(
                    labels: widget.tabs,
                    selected: widget.tab,
                    onSelected: widget.onTab,
                  ),
                ),
              ),
              if (widget.empty)
                _status(context)
              else
                FadeOnChange(
                  sliver: true,
                  value: widget.shown,
                  index: widget.tab,
                  child: widget.results,
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 8)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Search field and tab strip, pinned under the status bar. A thin divider
/// shows only while content scrolls beneath it.
class _FilterHeader extends SliverPersistentHeaderDelegate {
  final Widget search;
  final Widget strip;

  _FilterHeader({required this.search, required this.strip});

  static const _searchHeight = 56.0;
  static const _extent = 8 + _searchHeight + 48 + 1;

  @override
  double get minExtent => _extent;

  @override
  double get maxExtent => _extent;

  @override
  Widget build(
      BuildContext context, double shrinkOffset, bool overlapsContent) {
    final cs = context.colors;
    return ColoredBox(
      color: cs.surface,
      child: Column(
        children: [
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SizedBox(height: _searchHeight, child: search),
          ),
          Align(alignment: Alignment.centerLeft, child: strip),
          AnimatedContainer(
            duration: context.motion(150),
            height: 1,
            color: overlapsContent
                ? cs.outlineVariant
                : cs.outlineVariant.withValues(alpha: 0),
          ),
        ],
      ),
    );
  }

  @override
  bool shouldRebuild(_FilterHeader old) => true;
}
