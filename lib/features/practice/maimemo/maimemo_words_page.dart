import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/dictionary/dict_entry_view.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/rating_button.dart';
import 'package:lingox/core/ui/selectable.dart';
import 'package:lingox/core/ui/speak_button.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/features/cards/maimemo_mistakes.dart';
import 'package:lingox/features/practice/maimemo/maimemo_session.dart';
import 'package:lingox/features/practice/shared/practice_scaffold.dart';

/// Which 墨墨 word list a [MaiMemoWordsPage] shows.
enum MaiMemoWordSource { today, sticking }

/// The 墨墨单词 / 墨墨顽固词 page: a 复习 flashcard tab and a 列表 tab over one
/// word list. The review tab offers 看词想义 and 听音默写 modes with
/// four-grade self rating (忘记/模糊/认识/熟知) and spaced in-round
/// requeueing of weak words (see [MaiMemoReviewSession]). Reviewing here
/// is session-only; 墨墨 keeps the real schedule.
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
  List<MaiMemoWordEntry> _words = const [];
  MaiMemoReviewSession? _session;
  bool _revealed = false;

  /// Practice mode: false = 看词想义 (spelling shown, recall the meaning),
  /// true = 听音默写 (spelling hidden, type what you hear, then rate).
  bool _dictation = false;
  final TextEditingController _spellCtrl = TextEditingController();
  bool _spellChecked = false;
  bool _spellCorrect = false;
  OfflineDictionary? _dict;

  bool get _isToday => widget.source == MaiMemoWordSource.today;

  @override
  void initState() {
    super.initState();
    _spellCtrl.addListener(_onSpellChanged);
    unawaited(_load());
    unawaited(_loadDict());
  }

  @override
  void dispose() {
    _spellCtrl.removeListener(_onSpellChanged);
    _spellCtrl.dispose();
    super.dispose();
  }

  void _onSpellChanged() {
    if (mounted) setState(() {});
  }

  /// Per-card transient state, reset whenever the current card changes.
  void _resetCardTransient() {
    _revealed = false;
    _spellChecked = false;
    _spellCorrect = false;
    _spellCtrl.clear();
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

  Future<List<MaiMemoWordEntry>> _loadToday() async {
    final items = await widget.controller.maimemoClient.getTodayItems(
      widget.controller.settings,
      limit: 1000,
      onlyUnfinished: false,
    );
    return [
      for (final item in maimemoMistakes(items))
        MaiMemoWordEntry(
          spelling: item.spelling,
          response: item.firstResponse,
          meta: '',
        ),
    ];
  }

  Future<List<MaiMemoWordEntry>> _loadSticking() async {
    final records = await widget.controller.repository
        .listMaiMemoStickingWords();
    return [
      for (final r in records)
        MaiMemoWordEntry(
          spelling: r.spelling,
          response: r.lastResponse,
          meta: '学习 ${r.studyCount} 次',
        ),
    ];
  }

  void _startSession(List<MaiMemoWordEntry> words) {
    _session = MaiMemoReviewSession(words);
    _resetCardTransient();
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
    if (_revealed || _session?.current == null) return;
    setState(() => _revealed = true);
  }

  /// Rates the current word (only once its answer is showing) and advances
  /// the round; weak ratings requeue the word a few cards later.
  void _rate(MaiMemoRating rating) {
    final session = _session;
    if (session?.current == null) return;
    if (_dictation ? !_spellChecked : !_revealed) return;
    setState(() {
      session!.rate(rating);
      _resetCardTransient();
    });
  }

  void _checkSpelling(MaiMemoWordEntry word) {
    if (_spellChecked) return;
    setState(() {
      _spellChecked = true;
      _spellCorrect =
          _spellCtrl.text.trim().toLowerCase() ==
          word.spelling.trim().toLowerCase();
    });
  }

  void _setDictation(bool value) {
    if (value == _dictation) return;
    setState(() {
      _dictation = value;
      _resetCardTransient();
    });
  }

  void _retryWeak() {
    final subset = _session?.weakWordsFrom(_words) ?? const [];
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

  /// Four-grade self rating: 忘记 / 模糊 / 认识 / 熟知 (keys 1–4), using
  /// the same rating buttons as card review.
  Widget _ratingRow() {
    LxRatingTone toneOf(MaiMemoRating rating) => switch (rating) {
      MaiMemoRating.forget => LxRatingTone.again,
      MaiMemoRating.vague => LxRatingTone.hard,
      MaiMemoRating.familiar => LxRatingTone.good,
      MaiMemoRating.wellFamiliar => LxRatingTone.easy,
    };
    return Row(
      children: [
        for (final rating in MaiMemoRating.values)
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(
                left: rating == MaiMemoRating.forget ? 0 : 8,
              ),
              child: LxRatingButton(
                label: rating.label,
                tone: toneOf(rating),
                onPress: () => _rate(rating),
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
    final session = _session;
    final word = session?.current;
    final finished = word == null;

    final Widget content;
    if (finished) {
      content = _buildSummary(context);
    } else {
      final answered = _dictation ? _spellChecked : _revealed;
      final lookup = answered ? _dict?.lookup(word.spelling) : null;
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '已完成 ${session!.completedDistinct} / ${session.total} · 还剩 ${session.remainingExposures} 次'
            '${session.repeatsOfCurrent > 0 ? ' · 第 ${session.repeatsOfCurrent + 1} 次出现' : ''}',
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
                                _dictation && !_spellChecked
                                    ? '听发音，拼出这个词'
                                    : word.spelling,
                                style: typography.sm.copyWith(
                                  fontSize:
                                      _dictation && !_spellChecked ? 18 : 30,
                                  fontWeight: FontWeight.w700,
                                  color: _dictation && !_spellChecked
                                      ? lx.textMuted
                                      : lx.text,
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
                if (_dictation && !_spellChecked) ...[
                  const SizedBox(height: LxSpace.md),
                  FTextField(
                    control: FTextFieldControl.managed(controller: _spellCtrl),
                    label: const Text('拼写'),
                    hint: '输入听到的单词',
                    autocorrect: false,
                    enableSuggestions: false,
                    textCapitalization: TextCapitalization.none,
                    onSubmit: (_) => _checkSpelling(word),
                  ),
                ],
                if (answered) ...[
                  const SizedBox(height: LxSpace.md),
                  Container(height: 1, color: lx.border),
                  const SizedBox(height: LxSpace.md),
                  if (_dictation) ...[
                    Text(
                      _spellCorrect
                          ? '拼写正确'
                          : '拼写不对，你写的是「${_spellCtrl.text.trim()}」',
                      style: typography.sm.copyWith(
                        fontSize: 13,
                        color: _spellCorrect ? lx.success : lx.danger,
                      ),
                    ),
                    const SizedBox(height: LxSpace.md),
                  ],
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
          if (!_dictation && !_revealed)
            SizedBox(
              height: 48,
              width: double.infinity,
              child: FButton(
                variant: FButtonVariant.outline,
                onPress: _reveal,
                child: Text(compact ? '显示释义' : '显示释义 (空格)'),
              ),
            )
          else if (_dictation && !_spellChecked)
            SizedBox(
              height: 48,
              width: double.infinity,
              child: FButton(
                onPress: () => _checkSpelling(word),
                child: const Text('核对拼写'),
              ),
            )
          else
            _ratingRow(),
        ],
      );
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.space): () {
          if (!_dictation) _reveal();
        },
        const SingleActivator(LogicalKeyboardKey.digit1): () =>
            _rate(MaiMemoRating.forget),
        const SingleActivator(LogicalKeyboardKey.digit2): () =>
            _rate(MaiMemoRating.vague),
        const SingleActivator(LogicalKeyboardKey.digit3): () =>
            _rate(MaiMemoRating.familiar),
        const SingleActivator(LogicalKeyboardKey.digit4): () =>
            _rate(MaiMemoRating.wellFamiliar),
      },
      child: Focus(
        autofocus: true,
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(pad, 4, pad, pad + LxSpace.lg),
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!finished) ...[
                    LxSegmented<bool>(
                      segments: const [
                        LxSegment(false, '看词想义'),
                        LxSegment(true, '听音默写'),
                      ],
                      value: _dictation,
                      onChanged: _setDictation,
                    ),
                    const SizedBox(height: LxSpace.md),
                  ],
                  content,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSummary(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final session = _session;
    final weak = session == null
        ? 0
        : session.countOf(MaiMemoRating.forget) +
              session.countOf(MaiMemoRating.vague);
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
            '忘记 ${session?.countOf(MaiMemoRating.forget) ?? 0} · '
            '模糊 ${session?.countOf(MaiMemoRating.vague) ?? 0} · '
            '认识 ${session?.countOf(MaiMemoRating.familiar) ?? 0} · '
            '熟知 ${session?.countOf(MaiMemoRating.wellFamiliar) ?? 0}',
            textAlign: TextAlign.center,
            style: typography.sm.copyWith(fontSize: 14, color: lx.textMuted),
          ),
          const SizedBox(height: LxSpace.sm),
          Text(
            weak > 0
                ? '评为忘记/模糊的词已在本轮间隔重练，仍未掌握的建议加入卡片长期复习。'
                : '本轮词都达到了认识以上，明天在卡片复习里再抽查一次即可。',
            textAlign: TextAlign.center,
            style: typography.sm.copyWith(fontSize: 13, color: lx.textMuted),
          ),
          const SizedBox(height: LxSpace.lg),
          if (weak > 0) ...[
            SizedBox(
              height: 48,
              width: double.infinity,
              child: FButton(
                onPress: _retryWeak,
                child: Text('重练没掌握的（$weak）'),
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
              child: const Text('全部重练'),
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

  Future<void> _openWord(MaiMemoWordEntry word) async {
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
  Widget? _pillFor(BuildContext context, MaiMemoWordEntry word) {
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
