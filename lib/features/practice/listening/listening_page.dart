import 'dart:async';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/audio/wav_editor.dart';
import 'package:lingox/core/cards/listening_card.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/services/ai_client.dart';
import 'package:lingox/core/services/haptics.dart';
import 'package:lingox/core/services/tts_service.dart';
import 'package:lingox/core/srs/fsrs.dart';
import 'package:lingox/core/srs/review_queue.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/storage/listening_audio.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/rating_button.dart';
import 'package:lingox/core/ui/selectable.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/core/ui/word_hover_popup.dart';
import 'package:lingox/features/practice/listening/listening_audio_editor_sheet.dart';
import 'package:lingox/features/practice/listening/listening_exercises.dart';
import 'package:lingox/features/practice/listening/listening_radio_tab.dart';
import 'package:lingox/features/practice/shared/practice_scaffold.dart';

/// Hub summary line for 英语练习 → 听力练习.
class ListeningSummary extends StatefulWidget {
  const ListeningSummary({super.key, required this.controller});

  final AppController controller;

  @override
  State<ListeningSummary> createState() => _ListeningSummaryState();
}

class _ListeningSummaryState extends State<ListeningSummary> {
  String _text = 'YouTube 原声切片与句子精听';
  int _seenCardsVersion = -1;
  int _seenDataVersion = -1;

  @override
  void initState() {
    super.initState();
    _seenCardsVersion = widget.controller.cardsVersion;
    _seenDataVersion = widget.controller.dataVersion;
    widget.controller.addListener(_onControllerChanged);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    final c = widget.controller;
    if (c.cardsVersion != _seenCardsVersion ||
        c.dataVersion != _seenDataVersion) {
      _seenCardsVersion = c.cardsVersion;
      _seenDataVersion = c.dataVersion;
      unawaited(_refresh());
    }
  }

  Future<void> _refresh() async {
    try {
      final cards = await widget.controller.repository.listStudyCards();
      if (!mounted) return;
      final listening = [
        for (final c in cards)
          if (isListeningCard(c)) c,
      ];
      if (listening.isEmpty) {
        setState(() => _text = '在 YouTube 点「录听力」添加原声句子');
        return;
      }
      final queue = ReviewQueue.build(
        listening,
        widget.controller.settings,
        DateTime.now(),
        includeListening: true,
      );
      setState(
        () => _text = '今日待练 ${queue.remaining} · 共 ${listening.length} 句',
      );
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Text(
      _text,
      style: context.theme.typography.xs.copyWith(
        color: LxColors.of(context).textMuted,
      ),
    );
  }
}

class _ListeningUndoStep {
  const _ListeningUndoStep(this.cardId, this.previous, this.logId);

  final int cardId;
  final CardSchedule? previous;
  final String logId;
}

enum _IntensiveMode { blind, cloze, choice }

enum _LibrarySort { newest, oldest, due, hard }

/// Dedicated listening practice page (英语练习 → 听力练习) with 精听 (blind,
/// cloze, quick-choice, speed/A-B loop, AI breakdown), 磨耳朵 radio, and 句子库.
class ListeningPage extends StatefulWidget {
  const ListeningPage({
    super.key,
    required this.controller,
    required this.onBack,
  });

  final AppController controller;
  final VoidCallback onBack;

  @override
  State<ListeningPage> createState() => _ListeningPageState();
}

class _ListeningPageState extends State<ListeningPage> {
  static const _maxUndo = 50;
  static const _rates = <double>[1.0, 0.75, 1.2];

  final _random = math.Random();
  final _player = AudioPlayer();
  final _typeCtrl = TextEditingController();
  final _searchCtrl = TextEditingController();
  final _typeFocus = FocusNode(debugLabel: 'listening-dictation');
  final _keyFocus = FocusNode(debugLabel: 'listening-keys');
  final List<_ListeningUndoStep> _undoStack = [];
  final Map<int, String> _aiBreakdown = {};

  int _tab = 0;
  _IntensiveMode _mode = _IntensiveMode.blind;
  _LibrarySort _sort = _LibrarySort.newest;
  bool _loading = true;
  bool _busy = false;
  double _rate = 1.0;
  bool _playing = false;
  int? _playingCardId;
  bool _showZhHint = false;
  bool _revealed = false;
  String? _typedText;
  int? _selectedChoice;
  DateTime _shownAt = DateTime.now();

  ClozePrompt? _cloze;
  final List<TextEditingController> _clozeCtrls = [];
  final List<FocusNode> _clozeFocusNodes = [];
  List<String> _clozeSubmitted = const [];

  WavClip? _clip;
  int? _clipCardId;
  List<double> _bars = const [];
  double _positionSec = 0;
  double? _loopA;
  double? _loopB;
  double? _dragAnchorSec;

  bool _aiLoading = false;
  AiCancelToken? _aiCancel;

  List<StudyCard> _cards = const [];
  ReviewQueue? _queue;
  StudyCard? _current;
  int? _pinnedId;
  int? _lastId;
  int _seenCardsVersion = -1;
  int _seenDataVersion = -1;

  /// Cards version our own answer/undo/delete is about to publish: the
  /// local state is already updated then, so the listener must not
  /// answer it with a second full reload.
  int _ownCardsVersion = -1;
  StreamSubscription<PlayerState>? _playerSub;
  StreamSubscription<Duration>? _posSub;

  AppController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _seenCardsVersion = _controller.cardsVersion;
    _seenDataVersion = _controller.dataVersion;
    _controller.addListener(_onControllerChanged);
    HardwareKeyboard.instance.addHandler(_onGlobalKey);
    _playerSub = _player.onPlayerStateChanged.listen((state) {
      if (!mounted) return;
      final playing = state == PlayerState.playing;
      if (playing != _playing || (!playing && _playingCardId != null)) {
        setState(() {
          _playing = playing;
          if (!playing) _playingCardId = null;
        });
      }
    });
    _posSub = _player.onPositionChanged.listen((pos) {
      if (!mounted) return;
      final sec = pos.inMilliseconds / 1000.0;
      if ((sec - _positionSec).abs() >= 0.04) {
        setState(() => _positionSec = sec);
      }
    });
    unawaited(_reload());
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onGlobalKey);
    _controller.removeListener(_onControllerChanged);
    _aiCancel?.cancel();
    unawaited(_playerSub?.cancel() ?? Future.value());
    unawaited(_posSub?.cancel() ?? Future.value());
    unawaited(_player.dispose());
    unawaited(TtsService.instance.stop());
    _disposeClozeInputs();
    _typeCtrl.dispose();
    _searchCtrl.dispose();
    _typeFocus.dispose();
    _keyFocus.dispose();
    super.dispose();
  }

  void _disposeClozeInputs() {
    for (final c in _clozeCtrls) {
      c.dispose();
    }
    for (final f in _clozeFocusNodes) {
      f.dispose();
    }
    _clozeCtrls.clear();
    _clozeFocusNodes.clear();
  }

  void _prepareClozeFor(StudyCard? card) {
    _disposeClozeInputs();
    _clozeSubmitted = const [];
    if (card == null) {
      _cloze = null;
      return;
    }
    final prompt = buildListeningCloze(card.front, seed: card.id);
    _cloze = prompt;
    for (var i = 0; i < prompt.blanks.length; i++) {
      _clozeCtrls.add(TextEditingController());
      _clozeFocusNodes.add(FocusNode(debugLabel: 'listening-cloze-$i'));
    }
  }

  void _onControllerChanged() {
    final c = _controller;
    if (c.cardsVersion == _ownCardsVersion &&
        c.dataVersion == _seenDataVersion) {
      _seenCardsVersion = c.cardsVersion;
      return;
    }
    if (c.cardsVersion != _seenCardsVersion ||
        c.dataVersion != _seenDataVersion) {
      _seenCardsVersion = c.cardsVersion;
      _seenDataVersion = c.dataVersion;
      unawaited(_reload());
    }
  }

  Future<void> _reload() async {
    final all = await _controller.repository.listStudyCards();
    if (!mounted) return;
    setState(() {
      _cards = [
        for (final c in all)
          if (isListeningCard(c)) c,
      ];
      _loading = false;
      _rebuild();
    });
  }

  void _rebuild({bool advance = false}) {
    final now = DateTime.now();
    final queue = ReviewQueue.build(
      _cards,
      _controller.settings,
      now,
      includeListening: true,
    );
    final list = queue.order;
    StudyCard? pick;
    if (_pinnedId != null) {
      pick = _byId(list, _pinnedId!) ?? _byId(_cards, _pinnedId!);
    }
    if (pick == null && !advance && _current != null) {
      pick = _byId(list, _current!.id);
    }
    if (pick == null) {
      for (final c in list) {
        if (c.id != _lastId) {
          pick = c;
          break;
        }
      }
      pick ??= list.isEmpty ? null : list.first;
    }
    _pinnedId = null;
    _queue = queue;
    final changed = advance || pick?.id != _current?.id;
    _current = pick;
    if (changed) {
      _aiCancel?.cancel();
      _aiCancel = null;
      _aiLoading = false;
      _revealed = false;
      _showZhHint = false;
      _typedText = null;
      _selectedChoice = null;
      _typeCtrl.clear();
      _loopA = null;
      _loopB = null;
      _positionSec = 0;
      _clip = null;
      _clipCardId = null;
      _bars = const [];
      _shownAt = now;
      _prepareClozeFor(pick);
      if (pick != null) {
        unawaited(_loadWaveform(pick));
      }
      if (pick != null && _tab == 0) {
        unawaited(_playCard(pick));
      } else {
        unawaited(_stopAudio());
      }
    }
  }

  Future<void> _loadWaveform(StudyCard card) async {
    final path = resolveListeningAudioPath(listeningAudioFileName(card));
    if (path == null) return;
    final bytes = await readListeningAudioBytes(path);
    if (!mounted || _current?.id != card.id || bytes == null) return;
    final clip = parseWavPcm16(bytes);
    if (clip == null) return;
    setState(() {
      _clip = clip;
      _clipCardId = card.id;
      _bars = wavWaveformBars(clip, bars: 64);
    });
  }

  static StudyCard? _byId(List<StudyCard> list, int id) {
    for (final c in list) {
      if (c.id == id) return c;
    }
    return null;
  }

  Future<void> _stopAudio() async {
    if (mounted && (_playingCardId != null || _playing)) {
      setState(() {
        _playingCardId = null;
        _playing = false;
      });
    } else {
      _playingCardId = null;
    }
    try {
      await _player.stop();
    } catch (_) {}
    await TtsService.instance.stop();
  }

  Future<void> _toggleLibraryPlay(StudyCard card) async {
    if (_playingCardId == card.id && _playing) {
      await _stopAudio();
      return;
    }
    await _stopAudio();
    if (!mounted) return;
    setState(() => _playingCardId = card.id);
    final path = resolveListeningAudioPath(listeningAudioFileName(card));
    if (path != null) {
      try {
        await _player.setReleaseMode(ReleaseMode.release);
        await _player.setPlaybackRate(1.0);
        await _player.play(DeviceFileSource(path));
        return;
      } catch (_) {}
    }
    if (mounted) setState(() => _playing = true);
    await TtsService.instance.speak(card.front, id: 'listening:${card.id}');
    if (mounted && _playingCardId == card.id) {
      setState(() {
        _playing = false;
        _playingCardId = null;
      });
    }
  }

  Future<void> _playCard(StudyCard card) async {
    await _stopAudio();
    final hasLoop =
        _loopA != null &&
        _loopB != null &&
        _clip != null &&
        _clipCardId == card.id;
    if (hasLoop) {
      final sliced = trimAndFadeWav(
        _clip!,
        startSec: _loopA!,
        endSec: _loopB!,
        fadeSec: 0.04,
      );
      final previewPath = await writeTempPreviewAudio(sliced);
      if (previewPath != null) {
        try {
          await _player.setReleaseMode(ReleaseMode.loop);
          await _player.setPlaybackRate(_rate);
          await _player.play(DeviceFileSource(previewPath));
          return;
        } catch (_) {}
      }
    }
    final path = resolveListeningAudioPath(listeningAudioFileName(card));
    if (path != null) {
      try {
        await _player.setReleaseMode(ReleaseMode.release);
        await _player.setPlaybackRate(_rate);
        await _player.play(DeviceFileSource(path));
        return;
      } catch (_) {}
    }
    await TtsService.instance.speak(card.front, id: 'listening:${card.id}');
  }

  void _cycleRate() {
    final idx = _rates.indexOf(_rate);
    final next = _rates[(idx + 1) % _rates.length];
    setState(() => _rate = next);
    final card = _current;
    if (card != null) {
      unawaited(_playCard(card));
    }
  }

  void _clearLoop() {
    setState(() {
      _loopA = null;
      _loopB = null;
    });
    final card = _current;
    if (card != null) {
      unawaited(_playCard(card));
    }
  }

  void _reveal({bool haptic = false}) {
    final card = _current;
    if (card == null || _revealed) return;
    if (haptic) {
      unawaited(Haptics.reveal(enabled: _controller.settings.reviewHaptics));
    }
    setState(() {
      _typedText = _typeCtrl.text.trim().isNotEmpty
          ? _typeCtrl.text.trim()
          : null;
      _clozeSubmitted = [for (final c in _clozeCtrls) c.text.trim()];
      _revealed = true;
    });
    _keyFocus.requestFocus();
  }

  Future<void> _requestAiBreakdown(StudyCard card) async {
    if (_aiLoading) return;
    _aiCancel?.cancel();
    final token = AiCancelToken();
    _aiCancel = token;
    setState(() => _aiLoading = true);
    try {
      final result = await AiClient().askCardSupplement(
        settings: _controller.settings,
        card: card,
        question:
            '请拆解这句英文在真实口语中为什么难听懂：指出可能的连读、弱读、失爆、口语缩略以及重点短语/生词，用简洁条理的中文+英文列出来。',
        onChunk: (partial) {
          if (!mounted || token.isCancelled || _current?.id != card.id) return;
          setState(() => _aiBreakdown[card.id] = partial);
        },
        cancel: token,
      );
      if (!mounted || token.isCancelled) return;
      if (result != null && result.trim().isNotEmpty) {
        setState(() => _aiBreakdown[card.id] = result.trim());
      } else if ((_aiBreakdown[card.id] ?? '').isEmpty) {
        if (context.findAncestorStateOfType<FToasterState>() != null) {
          showFToast(
            context: context,
            title: const Text('请先在设置中配置 AI 模型，或稍后重试'),
          );
        }
      }
    } finally {
      if (mounted && _aiCancel == token) {
        setState(() => _aiLoading = false);
      }
    }
  }

  Future<void> _answer(CardRating rating, {bool haptic = false}) async {
    final card = _current;
    if (card == null || !_revealed || _busy) return;
    _busy = true;
    if (haptic) {
      unawaited(
        Haptics.answer(rating, enabled: _controller.settings.reviewHaptics),
      );
    }
    try {
      final base = _controller.settings;
      final now = DateTime.now();
      final result = FsrsScheduler(
        FsrsConfig.fromSettings(base),
      ).review(card.srs, rating, now);
      final hex = _random.nextInt(0x10000).toRadixString(16).padLeft(4, '0');
      final logId = 'rl_${now.microsecondsSinceEpoch}_$hex';
      final durationMs = capAnswerDurationMs(
        now.difference(_shownAt),
        base.srsMaxAnswerSeconds,
      );
      final saved = await _controller.repository.saveCardReview(
        card.id,
        schedule: result.schedule,
        log: CardReviewLog(
          id: logId,
          rating: rating,
          stateBefore: card.srs?.state ?? CardSrsState.newCard,
          reviewedAt: now.toUtc(),
          elapsedDays: result.elapsedDays,
          scheduledSeconds: result.interval.inSeconds,
          durationMs: durationMs,
        ),
      );
      if (!mounted) return;
      _undoStack.add(_ListeningUndoStep(card.id, card.srs, logId));
      if (_undoStack.length > _maxUndo) _undoStack.removeAt(0);
      _lastId = card.id;
      _pinnedId = null;
      if (saved != null) {
        _cards = [for (final c in _cards) c.id == card.id ? saved : c];
      }
      _ownCardsVersion = _controller.cardsVersion + 1;
      _controller.notifyCardsChanged();
      setState(() => _rebuild(advance: true));
    } finally {
      _busy = false;
    }
  }

  Future<void> _undo() async {
    if (_undoStack.isEmpty || _busy) return;
    _busy = true;
    try {
      final step = _undoStack.removeLast();
      final saved = await _controller.repository.undoCardReview(
        step.cardId,
        previous: step.previous,
        logId: step.logId,
      );
      if (!mounted) return;
      if (saved != null) {
        _cards = [for (final c in _cards) c.id == step.cardId ? saved : c];
      }
      _pinnedId = step.cardId;
      _lastId = null;
      _ownCardsVersion = _controller.cardsVersion + 1;
      _controller.notifyCardsChanged();
      setState(() => _rebuild(advance: true));
    } finally {
      _busy = false;
    }
  }

  Future<void> _confirmDeleteCard(StudyCard card) async {
    final confirmed = await showFDialog<bool>(
      context: context,
      builder: (dialogContext, style, animation) => FDialog(
        style: style,
        animation: animation,
        title: const Text('删除这条听力卡？'),
        body: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(card.front, maxLines: 2, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 6),
            const Text('删除后将同时移除本地原声音频，无法恢复。'),
          ],
        ),
        actions: [
          FButton(
            variant: FButtonVariant.outline,
            onPress: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FButton(
            variant: FButtonVariant.destructive,
            onPress: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    if (_playingCardId == card.id) {
      await _stopAudio();
    }
    await _deleteCard(card);
  }

  Future<void> _deleteCard(StudyCard card) async {
    await deleteListeningAudio(listeningAudioFileName(card));
    await _controller.repository.deleteStudyCard(card.id, deleteInAnki: false);
    if (!mounted) return;
    _undoStack.removeWhere((s) => s.cardId == card.id);
    _ownCardsVersion = _controller.cardsVersion + 1;
    _controller.notifyCardsChanged();
    await _reload();
  }

  Future<void> _editAudio(StudyCard card, {bool replayAfter = false}) async {
    final path = resolveListeningAudioPath(listeningAudioFileName(card));
    if (path == null) return;
    await _stopAudio();
    if (!mounted) return;
    final saved = await showListeningAudioEditorSheet(
      context,
      audioPath: path,
      subtitle: card.front,
    );
    if (!saved || !mounted) return;
    setState(() {
      _loopA = null;
      _loopB = null;
    });
    await _loadWaveform(card);
    if (!mounted) return;
    if (context.findAncestorStateOfType<FToasterState>() != null) {
      showFToast(context: context, title: const Text('音频已保存'));
    }
    if (replayAfter) {
      await _playCard(card);
    }
  }

  static bool _canTakeFocus(BuildContext context) {
    final tickerOn = TickerMode.valuesOf(context).enabled;
    final route = ModalRoute.of(context);
    return tickerOn && (route == null || route.isCurrent);
  }

  bool get _hasTypingFocus =>
      _typeFocus.hasFocus || _clozeFocusNodes.any((f) => f.hasFocus);

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    return _handleKey(event) ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  bool _onGlobalKey(KeyEvent event) {
    if (!mounted || event is! KeyDownEvent) return false;
    if (_tab != 0 || !_canTakeFocus(context)) return false;
    var node = FocusManager.instance.primaryFocus;
    while (node != null) {
      if (node == _keyFocus) return false;
      node = node.parent;
    }
    return _handleKey(event);
  }

  bool _handleKey(KeyDownEvent event) {
    if (_tab != 0) return false;
    final keys = HardwareKeyboard.instance;
    if ((keys.isControlPressed || keys.isMetaPressed) &&
        !keys.isShiftPressed &&
        !keys.isAltPressed &&
        event.logicalKey == LogicalKeyboardKey.keyZ) {
      if (!_hasTypingFocus && _undoStack.isNotEmpty && !_busy) {
        unawaited(_undo());
        return true;
      }
      return false;
    }
    if (_hasTypingFocus) return false;
    if (keys.isControlPressed || keys.isMetaPressed || keys.isAltPressed) {
      return false;
    }
    final card = _current;
    if (card == null) return false;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.keyR) {
      unawaited(_playCard(card));
      return true;
    }
    if (!_revealed) {
      if (key == LogicalKeyboardKey.space ||
          key == LogicalKeyboardKey.enter ||
          key == LogicalKeyboardKey.numpadEnter) {
        _reveal();
        return true;
      }
      return false;
    }
    final rating = switch (key) {
      LogicalKeyboardKey.digit1 ||
      LogicalKeyboardKey.numpad1 => CardRating.again,
      LogicalKeyboardKey.digit2 ||
      LogicalKeyboardKey.numpad2 => CardRating.hard,
      LogicalKeyboardKey.digit3 ||
      LogicalKeyboardKey.numpad3 => CardRating.good,
      LogicalKeyboardKey.digit4 ||
      LogicalKeyboardKey.numpad4 => CardRating.easy,
      _ => null,
    };
    if (rating == null) return false;
    unawaited(_answer(rating));
    return true;
  }

  static String _normalize(String s) => s
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[^\w\s]'), '')
      .replaceAll(RegExp(r'\s+'), ' ');

  @override
  Widget build(BuildContext context) {
    final dueIds = {
      for (final c in (_queue?.order ?? const <StudyCard>[])) c.id,
    };
    return PracticeModuleScaffold<int>(
      title: '听力练习',
      onBack: widget.onBack,
      backTooltip: '返回英语练习',
      segments: const [
        LxSegment(0, '精听'),
        LxSegment(1, '磨耳朵'),
        LxSegment(2, '句子库'),
      ],
      value: _tab,
      onChanged: (v) {
        setState(() => _tab = v);
        if (v != 0) unawaited(_stopAudio());
      },
      body: _loading
          ? const Center(child: FCircularProgress())
          : switch (_tab) {
              0 => _buildReview(context),
              1 => ListeningRadioTab(
                controller: _controller,
                cards: _cards,
                dueIds: dueIds,
              ),
              _ => _buildList(context),
            },
    );
  }

  Widget _buildReview(BuildContext context) {
    final compact = LxScope.of(context).compact;
    final pad = compact ? 16.0 : 28.0;
    final lx = LxColors.of(context);
    final typography = context.theme.typography;

    if (_cards.isEmpty) {
      return const LxEmptyState(
        icon: FIcons.headphones,
        title: '还没有听力卡片',
        message: '在 YouTube 播放视频时点击「录听力」（或按 Q），即可把原声句子加入这里。',
      );
    }

    final queue = _queue;
    final card = _current;
    if (queue == null || card == null) {
      return Padding(
        padding: EdgeInsets.all(pad),
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LxEmptyState(
                  icon: FIcons.circleCheckBig,
                  title: '今日听力练习完成',
                  message: '今天已练 ${queue?.answersToday ?? 0} 句。',
                ),
                if (_undoStack.isNotEmpty) ...[
                  const SizedBox(height: LxSpace.sm),
                  Center(
                    child: SizedBox(
                      width: compact ? double.infinity : 240,
                      child: FButton(
                        variant: FButtonVariant.outline,
                        prefix: const Icon(FIcons.undo2, size: 16),
                        onPress: _busy ? null : _undo,
                        child: const Text('返回上一个'),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    final hasNativeAudio =
        resolveListeningAudioPath(listeningAudioFileName(card)) != null;
    final canUndo = _undoStack.isNotEmpty && !_busy;

    return Focus(
      focusNode: _keyFocus,
      autofocus: !compact,
      onKeyEvent: _onKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(pad, 4, pad, LxSpace.md),
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 640),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '待练 ${queue.remaining} · 今日已答 ${queue.answersToday}',
                              style: typography.xs.copyWith(
                                fontSize: 11,
                                color: lx.textMuted,
                              ),
                            ),
                          ),
                          LxIconAction(
                            icon: FIcons.undo2,
                            tooltip: '返回上一个',
                            onPress: canUndo ? _undo : null,
                          ),
                          if (hasNativeAudio)
                            LxIconAction(
                              icon: FIcons.scissors,
                              tooltip: '剪辑音频',
                              onPress: () => unawaited(
                                _editAudio(card, replayAfter: true),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: LxSpace.sm),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final m in const [
                            (_IntensiveMode.blind, '盲听'),
                            (_IntensiveMode.cloze, '挖空'),
                            (_IntensiveMode.choice, '快选'),
                          ])
                            LxChip(
                              label: m.$2,
                              selected: _mode == m.$1,
                              onTap: () => setState(() {
                                _mode = m.$1;
                                _selectedChoice = null;
                              }),
                            ),
                        ],
                      ),
                      const SizedBox(height: LxSpace.sm),
                      LxCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: hasNativeAudio
                                        ? lx.accentSoft
                                        : lx.surfaceMuted,
                                    borderRadius: BorderRadius.circular(
                                      LxRadius.pill,
                                    ),
                                  ),
                                  child: Text(
                                    hasNativeAudio ? '原声' : 'TTS',
                                    style: typography.xs.copyWith(
                                      fontWeight: FontWeight.w600,
                                      color: hasNativeAudio
                                          ? lx.accent
                                          : lx.textMuted,
                                    ),
                                  ),
                                ),
                                if (card.originTitle.isNotEmpty)
                                  Text(
                                    card.originTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: typography.xs.copyWith(
                                      color: lx.textMuted,
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: LxSpace.md),
                            Wrap(
                              alignment: WrapAlignment.center,
                              spacing: 8,
                              runSpacing: 8,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                FButton(
                                  prefix: Icon(
                                    _playing ? FIcons.volume2 : FIcons.play,
                                    size: 16,
                                  ),
                                  onPress: () => unawaited(_playCard(card)),
                                  child: Text(compact ? '重播' : '重播 (R)'),
                                ),
                                LxChip(
                                  label: '${_rate}x 语速',
                                  selected: _rate != 1.0,
                                  onTap: _cycleRate,
                                ),
                                if (_loopA != null && _loopB != null)
                                  LxChip(
                                    label: 'A-B 循环 ✕',
                                    selected: true,
                                    onTap: _clearLoop,
                                  ),
                                if (!_revealed &&
                                    _mode != _IntensiveMode.choice &&
                                    card.back.trim().isNotEmpty)
                                  LxChip(
                                    label: '中文提示',
                                    selected: _showZhHint,
                                    onTap: () => setState(
                                      () => _showZhHint = !_showZhHint,
                                    ),
                                  ),
                              ],
                            ),
                            if (_clip != null &&
                                _clipCardId == card.id &&
                                _bars.isNotEmpty) ...[
                              const SizedBox(height: LxSpace.md),
                              _buildWaveformLoopBar(context, card, _clip!),
                            ],
                            if (!_revealed &&
                                _mode != _IntensiveMode.choice &&
                                _showZhHint &&
                                card.back.trim().isNotEmpty) ...[
                              const SizedBox(height: LxSpace.md),
                              Text(
                                card.back,
                                textAlign: TextAlign.center,
                                style: typography.sm.copyWith(
                                  fontSize: 15,
                                  color: lx.textMuted,
                                ),
                              ),
                            ],
                            if (!_revealed) ...[
                              const SizedBox(height: LxSpace.md),
                              switch (_mode) {
                                _IntensiveMode.blind => FTextField(
                                  key: ValueKey('listen-type-${card.id}'),
                                  control: FTextFieldControl.managed(
                                    controller: _typeCtrl,
                                  ),
                                  focusNode: _typeFocus,
                                  label: const Text('听写（可选）'),
                                  hint: '输入你听到的英文句子…',
                                  onSubmit: (_) => _reveal(),
                                ),
                                _IntensiveMode.cloze => _buildClozePrompt(
                                  context,
                                  card,
                                ),
                                _IntensiveMode.choice => _buildChoicePrompt(
                                  context,
                                  card,
                                ),
                              },
                            ],
                            if (_revealed) ...[
                              const SizedBox(height: LxSpace.md),
                              Container(height: 1, color: lx.border),
                              const SizedBox(height: LxSpace.md),
                              if (_mode == _IntensiveMode.blind &&
                                  _typedText != null) ...[
                                _buildTypeFeedback(context, card, _typedText!),
                                const SizedBox(height: LxSpace.md),
                              ],
                              if (_mode == _IntensiveMode.cloze &&
                                  _cloze != null &&
                                  _clozeSubmitted.any((s) => s.isNotEmpty)) ...[
                                _buildClozeFeedback(context, _cloze!),
                                const SizedBox(height: LxSpace.md),
                              ],
                              if (_mode == _IntensiveMode.choice) ...[
                                _buildChoicePrompt(context, card),
                                const SizedBox(height: LxSpace.md),
                              ],
                              LxSelectable(
                                child: hoverEnglishText(
                                  card.front,
                                  typography.sm.copyWith(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w600,
                                    height: 1.55,
                                    color: lx.text,
                                  ),
                                  onAddWord: (w) => addWordFromPopup(
                                    context,
                                    _controller,
                                    w,
                                    sourceLabel: '听力练习',
                                  ),
                                  inCards: (w) =>
                                      wordPopupInCards(_controller, w),
                                ),
                              ),
                              if (card.back.trim().isNotEmpty) ...[
                                const SizedBox(height: LxSpace.sm),
                                LxSelectable(
                                  child: Text(
                                    card.back,
                                    style: typography.sm.copyWith(
                                      fontSize: 15,
                                      height: 1.5,
                                      color: lx.textMuted,
                                    ),
                                  ),
                                ),
                              ],
                              if (card.originUrl.isNotEmpty) ...[
                                const SizedBox(height: LxSpace.sm),
                                Text(
                                  card.originUrl,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: typography.xs.copyWith(
                                    color: lx.textMuted,
                                  ),
                                ),
                              ],
                              const SizedBox(height: LxSpace.md),
                              _buildAiBreakdownSection(context, card),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          _buildBottomBar(context, card, compact: compact),
        ],
      ),
    );
  }

  Widget _buildWaveformLoopBar(
    BuildContext context,
    StudyCard card,
    WavClip clip,
  ) {
    final lx = LxColors.of(context);
    final dur = clip.durationSec;
    if (dur <= 0) return const SizedBox.shrink();

    double xToSec(double dx, double width) =>
        ((dx / math.max(1.0, width)).clamp(0.0, 1.0) * dur);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragStart: (d) {
                final sec = xToSec(d.localPosition.dx, width);
                _dragAnchorSec = sec;
                setState(() {
                  _loopA = sec;
                  _loopB = sec;
                });
              },
              onHorizontalDragUpdate: (d) {
                final anchor = _dragAnchorSec;
                if (anchor == null) return;
                final sec = xToSec(d.localPosition.dx, width);
                setState(() {
                  _loopA = math.min(anchor, sec);
                  _loopB = math.max(anchor, sec);
                });
              },
              onHorizontalDragEnd: (_) {
                _dragAnchorSec = null;
                final a = _loopA;
                final b = _loopB;
                if (a == null || b == null || (b - a) < 0.15) {
                  setState(() {
                    _loopA = null;
                    _loopB = null;
                  });
                  return;
                }
                unawaited(_playCard(card));
              },
              child: SizedBox(
                height: 40,
                child: CustomPaint(
                  painter: _InlineWaveformPainter(
                    bars: _bars,
                    durationSec: dur,
                    positionSec: _positionSec,
                    loopA: _loopA,
                    loopB: _loopB,
                    accent: lx.accent,
                    muted: lx.border,
                    highlightBg: lx.accentSoft,
                  ),
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 4),
        Text(
          _loopA != null && _loopB != null
              ? '循环片段 ${_loopA!.toStringAsFixed(1)}s – ${_loopB!.toStringAsFixed(1)}s（拖选波形可重设）'
              : '拖动波形可选定 A-B 片段循环',
          textAlign: TextAlign.center,
          style: context.theme.typography.xs.copyWith(color: lx.textMuted),
        ),
      ],
    );
  }

  Widget _buildClozePrompt(BuildContext context, StudyCard card) {
    final prompt = _cloze;
    if (prompt == null || prompt.blanks.isEmpty) {
      return Text(
        '该句暂无可挖空单词，请切换盲听或直接显示答案。',
        style: context.theme.typography.sm.copyWith(
          color: LxColors.of(context).textMuted,
        ),
      );
    }
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final blankIndexByToken = <int, int>{
      for (var i = 0; i < prompt.blanks.length; i++)
        prompt.blanks[i].tokenIndex: i,
    };

    return Wrap(
      spacing: 4,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (var i = 0; i < prompt.tokens.length; i++)
          if (blankIndexByToken.containsKey(i))
            SizedBox(
              width: 116,
              child: FTextField(
                key: ValueKey('cloze-${card.id}-$i'),
                control: FTextFieldControl.managed(
                  controller: _clozeCtrls[blankIndexByToken[i]!],
                ),
                focusNode: _clozeFocusNodes[blankIndexByToken[i]!],
                hint: '填空 ${blankIndexByToken[i]! + 1}',
                onSubmit: (_) {
                  final bIdx = blankIndexByToken[i]!;
                  if (bIdx + 1 < _clozeFocusNodes.length) {
                    _clozeFocusNodes[bIdx + 1].requestFocus();
                  } else {
                    _reveal();
                  }
                },
              ),
            )
          else if (prompt.tokens[i].trim().isNotEmpty)
            Text(
              prompt.tokens[i],
              style: typography.sm.copyWith(
                fontSize: 15.5,
                height: 1.5,
                color: lx.text,
              ),
            ),
      ],
    );
  }

  Widget _buildClozeFeedback(BuildContext context, ClozePrompt prompt) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: [
        for (var i = 0; i < prompt.blanks.length; i++)
          Builder(
            builder: (context) {
              final blank = prompt.blanks[i];
              final typed = i < _clozeSubmitted.length
                  ? _clozeSubmitted[i]
                  : '';
              final ok = checkClozeAnswer(typed, blank.answer);
              return Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: ok ? lx.accentSoft : lx.surfaceMuted,
                  borderRadius: BorderRadius.circular(LxRadius.pill),
                  border: Border.all(color: ok ? lx.success : lx.danger),
                ),
                child: Text(
                  ok
                      ? '✓ ${blank.answer}'
                      : '${typed.isEmpty ? "（未填）" : typed} → ${blank.answer}',
                  style: typography.xs.copyWith(
                    fontWeight: FontWeight.w600,
                    color: ok ? lx.success : lx.danger,
                  ),
                ),
              );
            },
          ),
      ],
    );
  }

  Widget _buildChoicePrompt(BuildContext context, StudyCard card) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final q = buildListeningChoices(card, _cards, seed: card.id);
    if (q == null) {
      return Text(
        '需要至少 2 张含中文释义的听力卡才能使用快选。',
        textAlign: TextAlign.center,
        style: typography.sm.copyWith(color: lx.textMuted),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < q.options.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          Builder(
            builder: (context) {
              final isCorrect = i == q.correctIndex;
              final isChosen = _selectedChoice == i;
              Color borderColor = lx.border;
              Color bgColor = lx.surface;
              if (_revealed) {
                if (isCorrect) {
                  borderColor = lx.success;
                  bgColor = lx.accentSoft;
                } else if (isChosen) {
                  borderColor = lx.danger;
                }
              }
              return LxPressable(
                onTap: _revealed
                    ? null
                    : () {
                        setState(() => _selectedChoice = i);
                        _reveal(haptic: true);
                      },
                builder: (context, pressed, hovered) => AnimatedContainer(
                  duration: const Duration(milliseconds: 100),
                  curve: Curves.easeOut,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    // Hover tints a little, pressed (before reveal) more.
                    color: pressed
                        ? Color.lerp(bgColor, lx.accent, 0.25) ?? bgColor
                        : hovered
                        ? Color.lerp(bgColor, lx.accent, 0.12) ?? bgColor
                        : bgColor,
                    borderRadius: BorderRadius.circular(LxRadius.md),
                    border: Border.all(
                      color: pressed || hovered ? lx.accent : borderColor,
                      width: _revealed && (isCorrect || isChosen) ? 1.5 : 1,
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          q.options[i],
                          style: typography.sm.copyWith(
                            fontSize: 14.5,
                            color: lx.text,
                          ),
                        ),
                      ),
                      if (_revealed && isCorrect)
                        Icon(FIcons.check, size: 16, color: lx.success)
                      else if (_revealed && isChosen && !isCorrect)
                        Icon(FIcons.x, size: 16, color: lx.danger),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ],
    );
  }

  Widget _buildAiBreakdownSection(BuildContext context, StudyCard card) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final content = _aiBreakdown[card.id];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: FButton(
            size: FButtonSizeVariant.sm,
            mainAxisSize: MainAxisSize.min,
            variant: FButtonVariant.outline,
            prefix: const Icon(FIcons.sparkles, size: 15),
            onPress: _aiLoading
                ? null
                : () => unawaited(_requestAiBreakdown(card)),
            child: Text(
              _aiLoading ? '正在拆解…' : (content == null ? 'AI 语音拆解' : '重新拆解'),
            ),
          ),
        ),
        if (content != null && content.isNotEmpty) ...[
          const SizedBox(height: LxSpace.sm),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: lx.surfaceMuted,
              borderRadius: BorderRadius.circular(LxRadius.md),
              border: Border.all(color: lx.border),
            ),
            child: LxSelectable(
              child: Text(
                content,
                style: typography.sm.copyWith(
                  fontSize: 13.5,
                  height: 1.55,
                  color: lx.text,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildTypeFeedback(
    BuildContext context,
    StudyCard card,
    String typed,
  ) {
    final lx = LxColors.of(context);
    final ok = _normalize(typed) == _normalize(card.front);
    return Text(
      ok ? '✓ 听写完全匹配' : '你的听写：$typed',
      style: context.theme.typography.sm.copyWith(
        fontSize: 13,
        color: ok ? lx.success : lx.textMuted,
      ),
    );
  }

  Widget _buildBottomBar(
    BuildContext context,
    StudyCard card, {
    required bool compact,
  }) {
    final lx = LxColors.of(context);
    final pad = compact ? 16.0 : 28.0;
    final settings = _controller.settings;
    final intervals = _revealed && settings.srsShowIntervals
        ? FsrsScheduler(
            FsrsConfig.fromSettings(settings),
          ).preview(card.srs, DateTime.now(), fuzz: false)
        : null;
    LxRatingTone toneOf(CardRating rating) => switch (rating) {
      CardRating.again => LxRatingTone.again,
      CardRating.hard => LxRatingTone.hard,
      CardRating.good => LxRatingTone.good,
      CardRating.easy => LxRatingTone.easy,
    };

    return Container(
      decoration: BoxDecoration(
        color: lx.canvas,
        border: Border(top: BorderSide(color: lx.border)),
      ),
      padding: EdgeInsets.fromLTRB(pad, 10, pad, 10),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: !_revealed
              ? SizedBox(
                  height: 48,
                  width: compact ? double.infinity : 240,
                  child: FButton(
                    onPress: () => _reveal(haptic: true),
                    child: Text(compact ? '显示答案' : '显示答案（空格）'),
                  ),
                )
              : Row(
                  children: [
                    for (final rating in CardRating.values)
                      Expanded(
                        child: Padding(
                          padding: EdgeInsets.only(
                            left: rating == CardRating.again ? 0 : 8,
                          ),
                          child: LxRatingButton(
                            label: rating.labelZh,
                            sublabel: intervals == null
                                ? null
                                : formatSrsInterval(
                                    intervals[rating]!.interval,
                                  ),
                            tone: toneOf(rating),
                            onPress: () =>
                                unawaited(_answer(rating, haptic: true)),
                          ),
                        ),
                      ),
                  ],
                ),
        ),
      ),
    );
  }

  List<StudyCard> _sortedLibraryCards(List<StudyCard> source, Set<int> dueIds) {
    final list = List<StudyCard>.of(source);
    int cmpNewest(StudyCard a, StudyCard b) {
      final c = b.createdAt.compareTo(a.createdAt);
      return c != 0 ? c : b.id.compareTo(a.id);
    }

    switch (_sort) {
      case _LibrarySort.newest:
        list.sort(cmpNewest);
      case _LibrarySort.oldest:
        list.sort((a, b) => -cmpNewest(a, b));
      case _LibrarySort.due:
        list.sort((a, b) {
          final aDue = dueIds.contains(a.id);
          final bDue = dueIds.contains(b.id);
          if (aDue != bDue) return aDue ? -1 : 1;
          final aAt = a.srs?.due;
          final bAt = b.srs?.due;
          if (aAt != null && bAt != null) {
            final c = aAt.compareTo(bAt);
            if (c != 0) return c;
          } else if (aAt != null || bAt != null) {
            return aAt != null ? -1 : 1;
          }
          return cmpNewest(a, b);
        });
      case _LibrarySort.hard:
        list.sort((a, b) {
          final c = (b.srs?.lapses ?? 0).compareTo(a.srs?.lapses ?? 0);
          if (c != 0) return c;
          final d = (b.srs?.difficulty ?? 0.0).compareTo(
            a.srs?.difficulty ?? 0.0,
          );
          return d != 0 ? d : cmpNewest(a, b);
        });
    }
    return list;
  }

  static String _shortDate(String iso) {
    final parsed = DateTime.tryParse(iso)?.toLocal();
    if (parsed == null) return '';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(parsed.month)}-${two(parsed.day)}';
  }

  Widget _buildList(BuildContext context) {
    final compact = LxScope.of(context).compact;
    final pad = compact ? 16.0 : 28.0;
    final lx = LxColors.of(context);
    final typography = context.theme.typography;

    if (_cards.isEmpty) {
      return const LxEmptyState(
        icon: FIcons.headphones,
        title: '还没有听力卡片',
        message: '在 YouTube 播放视频时点击「录听力」（或按 Q），即可收录原声句子。',
      );
    }

    final dueIds = {
      for (final c in (_queue?.order ?? const <StudyCard>[])) c.id,
    };
    final query = _searchCtrl.text.trim().toLowerCase();
    final filtered = _sortedLibraryCards(
      query.isEmpty
          ? _cards
          : [
              for (final c in _cards)
                if (c.front.toLowerCase().contains(query) ||
                    c.back.toLowerCase().contains(query) ||
                    c.originTitle.toLowerCase().contains(query))
                  c,
            ],
      dueIds,
    );

    final sortChips = [
      for (final entry in const [
        (_LibrarySort.newest, '最新'),
        (_LibrarySort.oldest, '最早'),
        (_LibrarySort.due, '待练优先'),
        (_LibrarySort.hard, '困难优先'),
      ])
        LxChip(
          label: entry.$2,
          selected: _sort == entry.$1,
          onTap: () => setState(() => _sort = entry.$1),
        ),
    ];

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(pad, 4, pad, LxSpace.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FTextField(
                    control: FTextFieldControl.managed(
                      controller: _searchCtrl,
                      onChange: (_) => setState(() {}),
                    ),
                    hint: '搜索英文句子、中文或视频标题…',
                  ),
                  const SizedBox(height: LxSpace.sm),
                  if (compact)
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (var i = 0; i < sortChips.length; i++) ...[
                            if (i > 0) const SizedBox(width: 8),
                            sortChips[i],
                          ],
                        ],
                      ),
                    )
                  else
                    Wrap(spacing: 8, runSpacing: 8, children: sortChips),
                  const SizedBox(height: LxSpace.xs),
                  Text(
                    query.isEmpty
                        ? '共 ${_cards.length} 句 · 点击卡片直接试听'
                        : '匹配 ${filtered.length} / ${_cards.length} 句',
                    style: typography.xs.copyWith(color: lx.textMuted),
                  ),
                ],
              ),
            ),
            Expanded(
              child: filtered.isEmpty
                  ? const LxEmptyState(
                      icon: FIcons.search,
                      title: '没有匹配的句子',
                      message: '换个关键词试试。',
                    )
                  : ListView.builder(
                      padding: EdgeInsets.fromLTRB(pad, 0, pad, pad),
                      itemCount: filtered.length,
                      itemBuilder: (context, i) {
                        final card = filtered[i];
                        final hasAudio =
                            resolveListeningAudioPath(
                              listeningAudioFileName(card),
                            ) !=
                            null;
                        final isPlaying = _playing && _playingCardId == card.id;
                        final isDue = dueIds.contains(card.id);
                        final lapses = card.srs?.lapses ?? 0;
                        final dateStr = _shortDate(card.createdAt);

                        return Padding(
                          padding: const EdgeInsets.only(bottom: LxSpace.sm),
                          child: Container(
                            decoration: BoxDecoration(
                              color: lx.surface,
                              borderRadius: BorderRadius.circular(LxRadius.lg),
                              border: Border.all(
                                color: isPlaying ? lx.accent : lx.border,
                                width: isPlaying ? 1.5 : 1,
                              ),
                            ),
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () =>
                                      unawaited(_toggleLibraryPlay(card)),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Container(
                                        width: 38,
                                        height: 38,
                                        decoration: BoxDecoration(
                                          color: isPlaying
                                              ? lx.accentSoft
                                              : lx.surfaceMuted,
                                          borderRadius: BorderRadius.circular(
                                            LxRadius.md,
                                          ),
                                        ),
                                        child: Icon(
                                          isPlaying
                                              ? FIcons.square
                                              : FIcons.play,
                                          size: 16,
                                          color: isPlaying
                                              ? lx.accent
                                              : lx.text,
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              card.front,
                                              maxLines: 3,
                                              overflow: TextOverflow.ellipsis,
                                              style: typography.sm.copyWith(
                                                fontSize: 14.5,
                                                fontWeight: FontWeight.w600,
                                                height: 1.45,
                                                color: lx.text,
                                              ),
                                            ),
                                            if (card.back
                                                .trim()
                                                .isNotEmpty) ...[
                                              const SizedBox(height: 4),
                                              Text(
                                                card.back,
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                                style: typography.xs.copyWith(
                                                  fontSize: 13,
                                                  height: 1.4,
                                                  color: lx.textMuted,
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Container(height: 1, color: lx.border),
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Wrap(
                                        spacing: 6,
                                        runSpacing: 4,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 7,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: hasAudio
                                                  ? lx.accentSoft
                                                  : lx.surfaceMuted,
                                              borderRadius:
                                                  BorderRadius.circular(
                                                    LxRadius.pill,
                                                  ),
                                            ),
                                            child: Text(
                                              hasAudio ? '原声' : 'TTS',
                                              style: typography.xs.copyWith(
                                                fontWeight: FontWeight.w600,
                                                color: hasAudio
                                                    ? lx.accent
                                                    : lx.textMuted,
                                              ),
                                            ),
                                          ),
                                          if (isDue)
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 7,
                                                    vertical: 2,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: lx.surfaceMuted,
                                                borderRadius:
                                                    BorderRadius.circular(
                                                      LxRadius.pill,
                                                    ),
                                              ),
                                              child: Text(
                                                '待练',
                                                style: typography.xs.copyWith(
                                                  color: lx.textMuted,
                                                ),
                                              ),
                                            ),
                                          if (lapses > 0)
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 7,
                                                    vertical: 2,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: lx.surfaceMuted,
                                                borderRadius:
                                                    BorderRadius.circular(
                                                      LxRadius.pill,
                                                    ),
                                              ),
                                              child: Text(
                                                '错 $lapses 次',
                                                style: typography.xs.copyWith(
                                                  color: lx.danger,
                                                ),
                                              ),
                                            ),
                                          if (dateStr.isNotEmpty)
                                            Text(
                                              dateStr,
                                              style: typography.xs.copyWith(
                                                color: lx.textMuted,
                                              ),
                                            ),
                                          if (card.originTitle.isNotEmpty)
                                            Text(
                                              card.originTitle,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: typography.xs.copyWith(
                                                color: lx.textMuted,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    if (hasAudio)
                                      LxIconAction(
                                        icon: FIcons.scissors,
                                        tooltip: '剪辑音频',
                                        onPress: () =>
                                            unawaited(_editAudio(card)),
                                      ),
                                    LxIconAction(
                                      icon: FIcons.trash2,
                                      tooltip: '删除',
                                      onPress: () =>
                                          unawaited(_confirmDeleteCard(card)),
                                    ),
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
}

class _InlineWaveformPainter extends CustomPainter {
  const _InlineWaveformPainter({
    required this.bars,
    required this.durationSec,
    required this.positionSec,
    required this.loopA,
    required this.loopB,
    required this.accent,
    required this.muted,
    required this.highlightBg,
  });

  final List<double> bars;
  final double durationSec;
  final double positionSec;
  final double? loopA;
  final double? loopB;
  final Color accent;
  final Color muted;
  final Color highlightBg;

  @override
  void paint(Canvas canvas, Size size) {
    if (bars.isEmpty || durationSec <= 0) return;

    if (loopA != null && loopB != null) {
      final left = (loopA! / durationSec).clamp(0.0, 1.0) * size.width;
      final right = (loopB! / durationSec).clamp(0.0, 1.0) * size.width;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(left, 0, math.max(left + 2, right), size.height),
          const Radius.circular(4),
        ),
        Paint()..color = highlightBg,
      );
    }

    final slot = size.width / bars.length;
    final barWidth = math.max(1.5, slot * 0.58);
    final midY = size.height / 2;
    for (var i = 0; i < bars.length; i++) {
      final frac = (i + 0.5) / bars.length;
      final barSec = frac * durationSec;
      final inLoop =
          loopA != null &&
          loopB != null &&
          barSec >= loopA! &&
          barSec <= loopB!;
      final h = math.max(3.0, bars[i] * (size.height - 6));
      final x = i * slot + (slot - barWidth) / 2;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, midY - h / 2, barWidth, h),
          const Radius.circular(2),
        ),
        Paint()..color = inLoop ? accent : muted,
      );
    }

    final cursorX = (positionSec / durationSec).clamp(0.0, 1.0) * size.width;
    canvas.drawLine(
      Offset(cursorX, 2),
      Offset(cursorX, size.height - 2),
      Paint()
        ..color = accent
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(covariant _InlineWaveformPainter old) =>
      old.bars != bars ||
      old.durationSec != durationSec ||
      old.positionSec != positionSec ||
      old.loopA != loopA ||
      old.loopB != loopB;
}
