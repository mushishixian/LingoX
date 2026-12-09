import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/practice/practice_cards.dart';
import 'package:lingox/core/practice/practice_progress.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/features/practice/shared/practice_swipe.dart';
import 'package:lingox/features/practice/shared/practice_widgets.dart';

/// One choice in a filter row. [keep] decides whether an item stays (null
/// keeps everything, as the default 全部 does). [bulkAdd] says whether 全部加入
/// 卡片 applies when this choice is selected.
class PracticeFacetValue<T> {
  const PracticeFacetValue(this.label, {this.keep, this.bulkAdd = true});

  final String label;
  final bool Function(T item, PracticeProgress? progress)? keep;
  final bool bulkAdd;
}

/// A filter row: single choice. The first value is the default (全部).
class PracticeFacet<T> {
  const PracticeFacet(this.values);

  final List<PracticeFacetValue<T>> values;
}

/// Lowercase text per item id that the search matches against. Build once
/// per items list.
Map<String, String> practiceSearchIndex<T extends PracticeItem>(
  List<T> items,
  String Function(T item) textOf,
) => {for (final item in items) item.id: textOf(item).toLowerCase()};

/// Items matching [query] (case-insensitive, through [index]) and every
/// predicate in [keep]. Pass [index] to reuse a search index, otherwise it is
/// built from [searchText] when the query is not empty.
List<T> filterPracticeItems<T extends PracticeItem>(
  List<T> items,
  String query, {
  Map<String, PracticeProgress> progress = const {},
  List<bool Function(T item, PracticeProgress? progress)> keep = const [],
  Map<String, String>? index,
  String Function(T item)? searchText,
}) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty && keep.isEmpty) return items;
  final text = q.isEmpty
      ? null
      : (index ??
            practiceSearchIndex(items, searchText ?? (T item) => item.id));
  return [
    for (final item in items)
      if ((text == null || (text[item.id] ?? '').contains(q)) &&
          keep.every((k) => k(item, progress[item.id])))
        item,
  ];
}

/// Searchable list of items for memorizing, with single-choice filter rows.
/// Tap an item for its detail page ([openPage]).
class PracticeBrowseView<T extends PracticeItem> extends StatefulWidget {
  const PracticeBrowseView({
    super.key,
    required this.items,
    required this.progress,
    required this.onProgress,
    required this.save,
    required this.facets,
    required this.searchText,
    required this.searchHint,
    required this.rowContent,
    required this.openPage,
    required this.loadCardIds,
    required this.addCard,
    required this.noun,
    required this.emptyMessage,
  });

  final List<T> items;
  final Map<String, PracticeProgress> progress;
  final ValueChanged<PracticeProgress> onProgress;

  /// Stores a progress change (used by the swipe actions).
  final Future<PracticeProgress> Function(PracticeProgress) save;

  /// Each facet is one row of chips.
  final List<PracticeFacet<T>> facets;

  /// The text the search matches (lowercased on indexing).
  final String Function(T item) searchText;
  final String searchHint;

  /// The left part of a row: the item's own content.
  final Widget Function(T item) rowContent;

  /// The detail page of an item.
  final Widget Function(
    T item,
    PracticeProgress? progress,
    ValueChanged<PracticeProgress> onProgress,
    bool cardAdded,
    VoidCallback onCardAdded,
  )
  openPage;

  final Future<Set<String>> Function() loadCardIds;

  /// Adds a card for one item (null hides 全部加入卡片).
  final Future<PracticeCardResult> Function(T item)? addCard;

  /// The noun in the empty state, for example 词组 or 短语.
  final String noun;
  final String emptyMessage;

  @override
  State<PracticeBrowseView<T>> createState() => _PracticeBrowseViewState<T>();
}

class _PracticeBrowseViewState<T extends PracticeItem>
    extends State<PracticeBrowseView<T>> {
  final _search = TextEditingController();
  late final _debounce = PracticeDebounce(const Duration(milliseconds: 250));

  late Map<String, PracticeProgress> _progress = widget.progress;
  Map<String, String> _index = const {};
  List<T>? _indexedFor;
  String _query = '';

  /// The selected value index per facet (0 = 全部).
  late List<int> _selected = List.filled(widget.facets.length, 0);
  List<List<int>> _counts = const [];
  List<T> _matches = const [];
  final Set<String> _added = {};
  bool _busy = false;

  /// The swipe-open row (only one at a time).
  String? _openId;
  final Set<String> _saving = {};

  @override
  void initState() {
    super.initState();
    _search.addListener(_onSearchChanged);
    _syncAll();
    _loadAdded();
  }

  @override
  void didUpdateWidget(PracticeBrowseView<T> old) {
    super.didUpdateWidget(old);
    final progressChanged = !identical(old.progress, widget.progress);
    final itemsChanged = !identical(old.items, widget.items);
    if (progressChanged) _progress = widget.progress;
    if (progressChanged || itemsChanged) _syncAll();
  }

  @override
  void dispose() {
    _debounce.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _loadAdded() async {
    final ids = await widget.loadCardIds();
    if (!mounted) return;
    setState(() => _added.addAll(ids));
  }

  /// Recomputes the search index (when the items changed), the counts and
  /// the filtered list. Call inside setState, or before the first build.
  void _syncAll() {
    if (!identical(_indexedFor, widget.items)) {
      _indexedFor = widget.items;
      _index = practiceSearchIndex(widget.items, widget.searchText);
    }
    _counts = [
      for (final facet in widget.facets)
        [
          for (var v = 0; v < facet.values.length; v++)
            v == 0
                ? widget.items.length
                : widget.items
                      .where(
                        (item) =>
                            facet.values[v].keep?.call(
                              item,
                              _progress[item.id],
                            ) ??
                            true,
                      )
                      .length,
        ],
    ];
    _matches = filterPracticeItems(
      widget.items,
      _query,
      progress: _progress,
      keep: [
        for (var f = 0; f < widget.facets.length; f++)
          if (_selected[f] != 0 &&
              widget.facets[f].values[_selected[f]].keep != null)
            widget.facets[f].values[_selected[f]].keep!,
      ],
      index: _index,
    );
  }

  void _onSearchChanged() {
    _debounce(() {
      if (!mounted) return;
      setState(() {
        _openId = null;
        _query = _search.text;
        _syncAll();
      });
    });
  }

  void _select(int facet, int value) {
    setState(() {
      _openId = null;
      _selected = [..._selected]..[facet] = value;
      _syncAll();
    });
  }

  void _onProgress(PracticeProgress p) {
    setState(() {
      _progress = {..._progress, p.itemId: p};
      _syncAll();
    });
    widget.onProgress(p);
  }

  Future<void> _toggleMastered(T item) => _saveQuick(
    item,
    (base) => base.withManualLevel(
      base.manualLevel == 'mastered' ? null : 'mastered',
      now: DateTime.now(),
    ),
  );

  Future<void> _toggleStar(T item) =>
      _saveQuick(item, (base) => base.copyWith(starred: !base.starred));

  Future<void> _saveQuick(
    T item,
    PracticeProgress Function(PracticeProgress) change,
  ) async {
    if (_saving.contains(item.id)) return;
    _saving.add(item.id);
    setState(() => _openId = null);
    try {
      final base = _progress[item.id] ?? PracticeProgress(itemId: item.id);
      final saved = await widget.save(change(base));
      if (!mounted) return;
      _onProgress(saved);
    } catch (_) {
      if (mounted) showFToast(context: context, title: const Text('保存失败'));
    } finally {
      _saving.remove(item.id);
    }
  }

  /// Whether 全部加入卡片 applies: some filter is set, and every set filter
  /// value allows it.
  bool get _bulkAllowed {
    var any = false;
    for (var f = 0; f < widget.facets.length; f++) {
      final v = _selected[f];
      if (v == 0) continue;
      any = true;
      if (!widget.facets[f].values[v].bulkAdd) return false;
    }
    return any;
  }

  /// Adds a card for every filtered item not yet in the set, one at a time.
  Future<void> _addAll() async {
    final add = widget.addCard;
    if (_busy || add == null) return;
    final targets = [
      for (final item in _matches)
        if (!_added.contains(item.id)) item,
    ];
    if (targets.isEmpty) return;
    setState(() => _busy = true);
    var added = 0;
    var failed = false;
    try {
      for (final item in targets) {
        final result = await add(item);
        if (result == PracticeCardResult.added) added++;
        _added.add(item.id);
      }
    } catch (_) {
      failed = true;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    showFToast(
      context: context,
      title: Text(
        failed ? '加入失败' : '已加入 $added 张，跳过 ${_matches.length - added} 张已存在的',
      ),
    );
  }

  Future<void> _open(T item) async {
    await Navigator.of(context).push<void>(
      PageRouteBuilder<void>(
        pageBuilder: (routeContext, animation, secondary) => widget.openPage(
          item,
          _progress[item.id],
          _onProgress,
          _added.contains(item.id),
          () => setState(() => _added.add(item.id)),
        ),
        transitionsBuilder: (routeContext, animation, secondary, child) =>
            FadeTransition(opacity: animation, child: child),
        transitionDuration: const Duration(milliseconds: 180),
      ),
    );
    if (!mounted) return;
    setState(_syncAll);
  }

  @override
  Widget build(BuildContext context) {
    final compact = LxScope.of(context).compact;
    final pad = compact ? 16.0 : 28.0;
    final pendingAdd = widget.addCard == null || !_bulkAllowed
        ? 0
        : _matches.where((item) => !_added.contains(item.id)).length;

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(pad, 4, pad, LxSpace.sm),
              child: FTextField(
                control: FTextFieldControl.managed(controller: _search),
                hint: widget.searchHint,
              ),
            ),
            for (var f = 0; f < widget.facets.length; f++)
              Padding(
                padding: EdgeInsets.fromLTRB(pad, 0, pad, LxSpace.sm),
                child: PracticeFilterRow(
                  values: [
                    for (var v = 0; v < widget.facets[f].values.length; v++)
                      (
                        widget.facets[f].values[v].label,
                        _counts.isEmpty ? null : _counts[f][v],
                      ),
                  ],
                  selected: _selected[f],
                  onSelect: (v) => _select(f, v),
                ),
              ),
            if (pendingAdd > 0)
              Padding(
                padding: EdgeInsets.fromLTRB(pad, 0, pad, LxSpace.sm),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: FButton(
                    variant: FButtonVariant.outline,
                    size: FButtonSizeVariant.xs,
                    mainAxisSize: MainAxisSize.min,
                    onPress: _busy ? null : _addAll,
                    child: Text('全部加入卡片（$pendingAdd）'),
                  ),
                ),
              ),
            Expanded(
              child: _matches.isEmpty
                  ? LxEmptyState(
                      icon: FIcons.searchX,
                      title: '没有匹配的${widget.noun}',
                      message: widget.items.isEmpty
                          ? widget.emptyMessage
                          : null,
                    )
                  : NotificationListener<ScrollStartNotification>(
                      onNotification: (_) {
                        if (_openId != null) setState(() => _openId = null);
                        return false;
                      },
                      child: ListView.builder(
                        padding: EdgeInsets.fromLTRB(pad, 0, pad, pad),
                        itemCount: _matches.length,
                        itemBuilder: (context, i) {
                          final item = _matches[i];
                          return Padding(
                            key: ValueKey(item.id),
                            padding: const EdgeInsets.only(bottom: LxSpace.sm),
                            child: PracticeSwipeRow(
                              open: _openId == item.id,
                              onOpenChanged: (open) => setState(
                                () => _openId = open
                                    ? item.id
                                    : (_openId == item.id ? null : _openId),
                              ),
                              mastered:
                                  _progress[item.id]?.manualLevel == 'mastered',
                              starred: _progress[item.id]?.starred ?? false,
                              onMaster: () => _toggleMastered(item),
                              onStar: () => _toggleStar(item),
                              child: PracticeListRow(
                                progress: _progress[item.id],
                                added: _added.contains(item.id),
                                onTap: () => _open(item),
                                child: widget.rowContent(item),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One row of a browse list: the item's content, then its familiarity, star,
/// card mark and a chevron.
class PracticeListRow extends StatelessWidget {
  const PracticeListRow({
    super.key,
    required this.progress,
    required this.added,
    required this.onTap,
    required this.child,
  });

  final PracticeProgress? progress;
  final bool added;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final lx = LxColors.of(context);
    return LxCard(
      onTap: onTap,
      child: Row(
        children: [
          Expanded(child: child),
          Padding(
            padding: const EdgeInsets.only(left: LxSpace.sm),
            child: PracticeLevelBadge(level: familiarityLevel(progress)),
          ),
          if (progress?.starred ?? false)
            Padding(
              padding: const EdgeInsets.only(left: LxSpace.sm),
              child: Icon(FIcons.star, size: 16, color: lx.warning),
            ),
          if (added)
            Padding(
              padding: const EdgeInsets.only(left: LxSpace.sm),
              child: Icon(FIcons.layers, size: 16, color: lx.accent),
            ),
          Padding(
            padding: const EdgeInsets.only(left: LxSpace.xs),
            child: Icon(FIcons.chevronRight, size: 18, color: lx.textSubtle),
          ),
        ],
      ),
    );
  }
}
