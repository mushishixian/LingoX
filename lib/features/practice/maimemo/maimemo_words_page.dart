import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/dictionary/dict_entry_view.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/selectable.dart';
import 'package:lingox/core/ui/speak_button.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/features/cards/maimemo_mistakes.dart';
import 'package:lingox/features/practice/shared/practice_scaffold.dart';

/// Which 墨墨 word list a [MaiMemoWordsPage] shows.
enum MaiMemoWordSource { today, sticking }

class _MmWord {
  const _MmWord({
    required this.spelling,
    required this.response,
    required this.meta,
  });

  final String spelling;

  /// 墨墨 response (today: first response, sticking: last response).
  final String? response;

  /// Short muted info shown next to the response pill; '' when none.
  final String meta;
}

/// The 墨墨单词 / 墨墨顽固词 page: a 复习 flashcard tab and a 列表 tab over one
/// word list. Reviewing here is session-only; 墨墨 keeps the real schedule.
class MaiMemoWordsPage extends StatefulWidget {
  const MaiMemoWordsPage({
    super.key,
    required this.controller,
    required this.onBack,
    required this.source,
  });

  final AppController controller;
  final VoidCallback onBack;
  final MaiMemoWordSource source;

  @override
  State<MaiMemoWordsPage> createState() => _MaiMemoWordsPageState();
}

class _MaiMemoWordsPageState extends State<MaiMemoWordsPage> {
  int _tab = 0;
  bool _loading = true;
  bool _refreshing = false;
  bool _syncing = false;
  bool _addingCard = false;
  Object? _error;
  List<_MmWord> _words = const [];
  List<_MmWord> _session = const [];
  int _index = 0;
  Set<String> _known = {};
  Set<String> _unknown = {};
  bool _revealed = false;
  OfflineDictionary? _dict;

  bool get _isToday => widget.source == MaiMemoWordSource.today;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    unawaited(_loadDict());
  }

  Future<void> _loadDict() async {
    try {
      final dict = dictionaryIfReady() ?? await OfflineDictionary.instance();
      if (!mounted) return;
      setState(() => _dict = dict);
    } catch (_) {
      // No dictionary: lookups simply miss.
    }
  }

  Future<OfflineDictionary> _ensureDict() async {
    final ready = _dict;
    if (ready != null) return ready;
    final dict = await OfflineDictionary.instance();
    if (mounted) setState(() => _dict = dict);
    return dict;
  }

  Future<void> _load({bool refresh = false}) async {
    if (!mounted) return;
    setState(() {
      if (refresh && _words.isNotEmpty) {
        _refreshing = true;
      } else {
        _loading = true;
      }
      _error = null;
    });
    try {
      final words = _isToday ? await _loadToday() : await _loadSticking();
      if (!mounted) return;
      setState(() {
        _words = words;
        _startSession(words);
        _loading = false;
        _refreshing = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _refreshing = false;
        _error = e;
      });
    }
  }

  Future<List<_MmWord>> _loadToday() async {
    final items = await widget.controller.maimemoClient.getTodayItems(
      widget.controller.settings,
      limit: 1000,
      onlyUnfinished: false,
    );
    return [
      for (final item in maimemoMistakes(items))
        _MmWord(
          spelling: item.spelling,
          response: item.firstResponse,
          meta: '',
        ),
    ];
  }

  Future<List<_MmWord>> _loadSticking() async {
    final records = await widget.controller.repository
        .listMaiMemoStickingWords();
    return [
      for (final r in records)
        _MmWord(
          spelling: r.spelling,
          response: r.lastResponse,
          meta: '学习 ${r.studyCount} 次',
        ),
    ];
  }

  void _startSession(List<_MmWord> words) {
    _session = [...words]..shuffle(math.Random());
    _index = 0;
    _known = {};
    _unknown = {};
    _revealed = false;
  }

  Future<void> _syncSticking() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      final result = await widget.controller.maimemoClient
          .fetchAllStickingWords(widget.controller.settings);
      await widget.controller.repository.replaceMaiMemoStickingWords(
        result.words,
        fetchedAt: DateTime.now(),
      );
      if (!mounted) return;
      await _load();
    } catch (e) {
      if (!mounted) return;
      showFToast(
        context: context,
        title: const Text('同步失败'),
        description: Text('$e'),
      );
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  /// Adds [word] as a card and returns the toast title for the outcome.
  Future<String> _addWordCard(String word) async {
    final dict = await _ensureDict();
    final result = await addMaiMemoMistakeCards(
      widget.controller.repository,
      dict,
      [word],
    );
    widget.controller.notifyCardsChanged();
    if (result.added > 0) return '已加入卡片';
    if (result.skipped > 0) return '卡片已存在';
    return '词典未收录';
  }

  Future<void> _addCardFromReview(String word) async {
    if (_addingCard) return;
    setState(() => _addingCard = true);
    try {
      final title = await _addWordCard(word);
      if (!mounted) return;
      showFToast(
        context: context,
        icon: title == '已加入卡片' ? const Icon(FIcons.check) : null,
        title: Text(title),
      );
    } catch (e) {
      if (!mounted) return;
      showFToast(
        context: context,
        title: const Text('加入失败'),
        description: Text('$e'),
      );
    } finally {
      if (mounted) setState(() => _addingCard = false);
    }
  }

  void _reveal() {
    if (_revealed || _index >= _session.length) return;
    setState(() => _revealed = true);
  }

  void _answer(bool known) {
    if (!_revealed || _index >= _session.length) return;
    final spelling = _session[_index].spelling;
    setState(() {
      if (known) {
        _known.add(spelling);
        _unknown.remove(spelling);
      } else {
        _unknown.add(spelling);
        _known.remove(spelling);
      }
      _index++;
      _revealed = false;
    });
  }

  void _retryUnknown() {
    final subset = [
      for (final w in _words)
        if (_unknown.contains(w.spelling)) w,
    ];
    if (subset.isEmpty) return;
    setState(() => _startSession(subset));
  }

  void _restartAll() => setState(() => _startSession(_words));

  @override
  Widget build(BuildContext context) {
    return PracticeModuleScaffold<int>(
      title: _isToday ? '墨墨单词' : '墨墨顽固词',
      onBack: widget.onBack,
      backTooltip: '返回英语练习',
      segments: const [LxSegment(0, '复习'), LxSegment(1, '列表')],
      value: _tab,
      onChanged: (v) => setState(() => _tab = v),
      body: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading && _words.isEmpty && _error == null) {
      return const Center(child: FCircularProgress());
    }
    if (_error != null) return _buildError(context);
    if (_words.isEmpty) return _buildEmpty(context);
    return _tab == 0 ? _buildReview(context) : _buildList(context);
  }

  Widget _buildError(BuildContext context) {
    final message = _isToday ? '$_error\n需在墨墨 App 开启自动同步，且今天已打开过墨墨' : '$_error';
    return LxEmptyState(
      icon: FIcons.cloudOff,
      title: '读取失败',
      message: message,
      actionLabel: '重试',
      onAction: () => unawaited(_load()),
    );
  }

  Widget _buildEmpty(BuildContext context) {
    if (_isToday) {
      return const LxEmptyState(
        icon: FIcons.bookOpenCheck,
        title: '今天还没有忘记或模糊的单词',
      );
    }
    final compact = LxScope.of(context).compact;
    final pad = compact ? 16.0 : 28.0;
    return Column(
      children: [
        const Expanded(
          child: LxEmptyState(icon: FIcons.flame, title: '还没有顽固词'),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(pad, 0, pad, 24),
          child: Align(
            alignment: Alignment.center,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 180, maxWidth: 280),
              child: SizedBox(
                height: 48,
                child: FButton(
                  onPress: _syncing ? null : () => unawaited(_syncSticking()),
                  prefix: _syncing
                      ? const FCircularProgress(
                          size: FCircularProgressSizeVariant.sm,
                        )
                      : null,
                  child: const Text('从墨墨同步'),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildReview(BuildContext context) {
    final compact = LxScope.of(context).compact;
    final pad = compact ? 16.0 : 28.0;
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final finished = _index >= _session.length;

    final Widget content;
    if (finished) {
      content = _buildSummary(context);
    } else {
      final word = _session[_index];
      final lookup = _revealed ? _dict?.lookup(word.spelling) : null;
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${_index + 1} / ${_session.length} · 认识 ${_known.length} · 不认识 ${_unknown.length}',
            style: typography.sm.copyWith(fontSize: 13, color: lx.textMuted),
          ),
          const SizedBox(height: LxSpace.md),
          LxCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          Flexible(
                            child: LxSelectable(
                              child: Text(
                                word.spelling,
                                style: typography.sm.copyWith(
                                  fontSize: 30,
                                  fontWeight: FontWeight.w700,
                                  color: lx.text,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: LxSpace.sm),
                          LxSpeakButton(
                            text: word.spelling,
                            id: 'maimemo:${word.spelling}',
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: LxSpace.sm),
                    LxIconAction(
                      icon: FIcons.plus,
                      tooltip: '加入卡片',
                      onPress: _addingCard
                          ? null
                          : () => unawaited(_addCardFromReview(word.spelling)),
                    ),
                  ],
                ),
                const SizedBox(height: LxSpace.md),
                Wrap(
                  spacing: LxSpace.sm,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (_pillFor(context, word) case final pill?) pill,
                    if (word.meta.isNotEmpty)
                      Text(
                        word.meta,
                        style: typography.sm.copyWith(
                          fontSize: 13,
                          color: lx.textMuted,
                        ),
                      ),
                  ],
                ),
                if (_revealed) ...[
                  const SizedBox(height: LxSpace.md),
                  Container(height: 1, color: lx.border),
                  const SizedBox(height: LxSpace.md),
                  if (_dict == null)
                    Text(
                      '正在加载词典…',
                      style: typography.sm.copyWith(
                        fontSize: 13,
                        color: lx.textMuted,
                      ),
                    )
                  else if (lookup == null)
                    Text(
                      '词典未收录',
                      style: typography.sm.copyWith(
                        fontSize: 13,
                        color: lx.textMuted,
                      ),
                    )
                  else
                    DictEntryView(lookup),
                ],
              ],
            ),
          ),
          const SizedBox(height: LxSpace.md),
          if (!_revealed)
            SizedBox(
              height: 48,
              width: double.infinity,
              child: FButton(
                variant: FButtonVariant.outline,
                onPress: _reveal,
                child: Text(compact ? '显示释义' : '显示释义 (空格)'),
              ),
            )
          else
            SizedBox(
              height: 48,
              child: Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: FButton(
                        variant: FButtonVariant.outline,
                        onPress: () => _answer(false),
                        child: Text(compact ? '不认识' : '不认识 (1)'),
                      ),
                    ),
                  ),
                  const SizedBox(width: LxSpace.md),
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: FButton(
                        onPress: () => _answer(true),
                        child: Text(compact ? '认识' : '认识 (2)'),
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      );
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.space): _reveal,
        const SingleActivator(LogicalKeyboardKey.digit1): () => _answer(false),
        const SingleActivator(LogicalKeyboardKey.digit2): () => _answer(true),
      },
      child: Focus(
        autofocus: true,
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(pad, 4, pad, pad + LxSpace.lg),
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: content,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSummary(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    return LxCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '本轮完成',
            textAlign: TextAlign.center,
            style: typography.sm.copyWith(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: lx.text,
            ),
          ),
          const SizedBox(height: LxSpace.sm),
          Text(
            '认识 ${_known.length} · 不认识 ${_unknown.length}',
            textAlign: TextAlign.center,
            style: typography.sm.copyWith(fontSize: 14, color: lx.textMuted),
          ),
          const SizedBox(height: LxSpace.lg),
          if (_unknown.isNotEmpty) ...[
            SizedBox(
              height: 48,
              width: double.infinity,
              child: FButton(
                onPress: _retryUnknown,
                child: Text('重练不认识的（${_unknown.length}）'),
              ),
            ),
            const SizedBox(height: LxSpace.md),
          ],
          SizedBox(
            height: 48,
            width: double.infinity,
            child: FButton(
              variant: FButtonVariant.outline,
              onPress: _restartAll,
              child: const Text('重新开始'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildList(BuildContext context) {
    final compact = LxScope.of(context).compact;
    final pad = compact ? 16.0 : 28.0;
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(pad, 4, pad, LxSpace.sm),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '共 ${_words.length} 个',
                      style: typography.sm.copyWith(
                        fontSize: 13,
                        color: lx.textMuted,
                      ),
                    ),
                  ),
                  LxIconAction(
                    icon: FIcons.refreshCw,
                    tooltip: '刷新',
                    onPress: (_loading || _refreshing)
                        ? null
                        : () => unawaited(_load(refresh: true)),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView.builder(
                padding: EdgeInsets.fromLTRB(pad, 0, pad, pad),
                itemCount: _words.length,
                itemBuilder: (context, i) {
                  final word = _words[i];
                  final lookup = _dict?.lookup(word.spelling);
                  final senses = lookup == null
                      ? ''
                      : dictSensesText(lookup.entry, max: 2);
                  final pill = _pillFor(context, word);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: LxSpace.sm),
                    child: LxCard(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      onTap: () => unawaited(_openWord(word)),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 160),
                            child: Text(
                              word.spelling,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: typography.sm.copyWith(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: lx.text,
                              ),
                            ),
                          ),
                          const SizedBox(width: LxSpace.xs),
                          LxSpeakButton(
                            text: word.spelling,
                            id: 'maimemo:${word.spelling}',
                          ),
                          const SizedBox(width: LxSpace.sm),
                          Expanded(
                            child: Text(
                              senses,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: typography.sm.copyWith(
                                fontSize: 13,
                                color: lx.textMuted,
                              ),
                            ),
                          ),
                          const SizedBox(width: LxSpace.sm),
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              if (pill case final p?) p,
                              if (word.meta.isNotEmpty) ...[
                                if (pill != null) const SizedBox(height: 2),
                                Text(
                                  word.meta,
                                  style: typography.sm.copyWith(
                                    fontSize: 12,
                                    color: lx.textMuted,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openWord(_MmWord word) async {
    try {
      await _ensureDict();
    } catch (_) {
      // The sheet shows 词典未收录 when there is no hit.
    }
    if (!mounted) return;
    var sheetOpen = true;
    await showLxSheet<void>(
      context,
      title: word.spelling,
      builder: (sheetContext) {
        var adding = false;
        return StatefulBuilder(
          builder: (ctx, setSheet) {
            final lx = LxColors.of(ctx);
            final typography = ctx.theme.typography;
            final lookup = _dict?.lookup(word.spelling);
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (lookup == null)
                  Text(
                    '词典未收录',
                    style: typography.sm.copyWith(
                      fontSize: 13,
                      color: lx.textMuted,
                    ),
                  )
                else
                  DictEntryView(lookup),
                const SizedBox(height: LxSpace.lg),
                SizedBox(
                  height: 48,
                  width: double.infinity,
                  child: FButton(
                    onPress: adding
                        ? null
                        : () async {
                            setSheet(() => adding = true);
                            try {
                              final title = await _addWordCard(word.spelling);
                              if (!mounted) return;
                              showFToast(
                                context: context,
                                icon: title == '已加入卡片'
                                    ? const Icon(FIcons.check)
                                    : null,
                                title: Text(title),
                              );
                            } catch (e) {
                              if (!mounted) return;
                              showFToast(
                                context: context,
                                title: const Text('加入失败'),
                                description: Text('$e'),
                              );
                            } finally {
                              if (sheetOpen) setSheet(() => adding = false);
                            }
                          },
                    prefix: adding
                        ? const FCircularProgress(
                            size: FCircularProgressSizeVariant.sm,
                          )
                        : null,
                    child: const Text('加入卡片'),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
    sheetOpen = false;
  }

  /// The 墨墨 response as a small soft pill, or null when there is no label.
  Widget? _pillFor(BuildContext context, _MmWord word) {
    final label = maimemoResponseLabel(word.response);
    if (label == null) return null;
    final lx = LxColors.of(context);
    final (fg, bg) = switch (word.response) {
      'FORGET' => (lx.danger, lx.dangerSoft),
      'VAGUE' => (lx.warning, lx.warningSoft),
      'FAMILIAR' || 'WELL_FAMILIAR' => (lx.success, lx.successSoft),
      _ => (lx.textMuted, lx.surfaceMuted),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(LxRadius.pill),
      ),
      child: Text(
        label,
        style: context.theme.typography.sm.copyWith(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: fg,
        ),
      ),
    );
  }
}
