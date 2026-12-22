import 'dart:async';
import 'dart:convert';
import 'dart:math' show Random;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/cards/word_card_draft.dart';
import 'package:lingox/core/dictionary/ai_enrich_existing.dart';
import 'package:lingox/core/dictionary/ai_info_sync.dart';
import 'package:lingox/core/dictionary/dict_entry_view.dart';
import 'package:lingox/core/models/ai_word_info.dart';
import 'package:lingox/core/models/card_kind.dart';
import 'package:lingox/core/models/maimemo_session_record.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/srs/fsrs.dart';
import 'package:lingox/core/srs/review_queue.dart';
import 'package:lingox/core/services/ai_stream.dart' show AiCancelToken;
import 'package:lingox/core/services/haptics.dart';
import 'package:lingox/core/services/tts_service.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/rating_button.dart';
import 'package:lingox/core/ui/selectable.dart';
import 'package:lingox/core/ui/speak_button.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/core/ui/word_hover_popup.dart';
import 'package:lingox/features/cards/card_ai_supplement_sheet.dart';
import 'package:lingox/features/cards/maimemo_mistakes.dart';
import 'package:lingox/features/practice/maimemo/maimemo_session.dart';
import 'package:lingox/features/practice/shared/practice_scaffold.dart';

/// Which 墨墨 word list a [MaiMemoWordsPage] shows.
enum MaiMemoWordSource { today, sticking }

/// Desktop content width for the review/list body and segmented tabs; compact
/// layouts keep their narrower columns (the screen is already narrower).
const _maimemoDesktopMaxWidth = 880.0;
const _maimemoCompactReviewMaxWidth = 560.0;
const _maimemoCompactListMaxWidth = 720.0;

/// The 墨墨单词 / 墨墨顽固词 page: a 复习 flashcard tab and a 列表 tab over one
/// word list. A round starts as 认记 （看词想义） by default; only after it
/// finishes can the two spelling modes （听写 / 中到英， blanked example +
/// type-then-check) be chosen as 巩固训练 for the words struggled with
/// (see [_startConsolidation]) — there is no mid-round mode switching.
/// Ratings are four-grade self ratings (忘记/模糊/认识/熟知， keys 1–4,
/// 回车/空格 to reveal) with spaced in-round
/// requeueing of weak words (see [MaiMemoReviewSession]). Each rating also
/// records into the word's study card (created on first practice, labelled
/// 墨墨背词） so MaiMemo practice shares the cards' FSRS state, and the
/// in-round session is snapshotted locally so an unfinished round resumes
/// after a restart. The daily queue itself always comes from 墨墨.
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

class _RecordedPractice {
  const _RecordedPractice(this.cardId, this.previousSchedule, this.logId);

  final int cardId;
  final CardSchedule? previousSchedule;
  final String logId;
}

class _MaiMemoUndoStep {
  const _MaiMemoUndoStep({
    required this.session,
    required this.mode,
    this.restoredAfterSpelling,
    required this.recordFuture,
  });

  final MaiMemoReviewSession session;
  final MaiMemoPracticeMode mode;
  final MaiMemoReviewSession? restoredAfterSpelling;
  final Future<_RecordedPractice?> recordFuture;
}

class _MaiMemoWordsPageState extends State<MaiMemoWordsPage> {
  static const _maxUndo = 50;

  int _tab = 0;
  bool _loading = true;
  bool _refreshing = false;
  Timer? _emptyRetryTimer;
  bool _syncing = false;
  Object? _error;
  List<MaiMemoWordEntry> _words = const [];
  MaiMemoReviewSession? _session;
  String _loadedDay = '';
  MaiMemoReviewSession? _afterSpelling;
  bool _revealed = false;
  final List<_MaiMemoUndoStep> _undoStack = [];
  bool _undoing = false;
  Future<void> _practiceQueue = Future.value();

  bool get _canUndo => _undoStack.isNotEmpty && !_undoing;

  /// Like [_enqueuePractice], but the action starts only after the current
  /// frame has painted, so a tap never waits on recording work: the advance
  /// is drawn first, the (serialized) write follows right after.
  Future<T> _enqueuePracticeAfterFrame<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _enqueuePractice(
        action,
      ).then(completer.complete, onError: completer.completeError);
    });
    return completer.future;
  }

  /// Serializes FSRS card writes and undos so rapid rate + undo never race.
  Future<T> _enqueuePractice<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _practiceQueue = _practiceQueue.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  /// Practice mode: 看词想义 / 听写 / 中到英 (see [MaiMemoPracticeMode]).
  MaiMemoPracticeMode _mode = MaiMemoPracticeMode.recall;

  /// Words (normalized keys) whose spelling question already triggered the
  /// silent AI完善 pre-generation for a missing example this page mount;
  /// stops rebuilds from re-calling AI for the same word.
  final Set<String> _exampleAttempts = {};

  /// Words whose forced-example auto enrich already ran this page mount
  /// (see [_maybeAutoGenerateAi]); bounded like [_exampleAttempts] so a
  /// word whose AI reply keeps omitting a usable example is not re-asked
  /// on every reveal/prefetch.
  final Set<String> _autoExampleAttempts = {};
  final TextEditingController _spellCtrl = TextEditingController();

  /// Keyboard handling: the review subtree's focus node owns 回车/空格/1–4
  /// via [_handleReviewKey]; [_onGlobalKey] mirrors it when primary focus
  /// sits outside the subtree (a tapped rating button's GestureDetector
  /// never takes focus, a removed spelling field drops focus to nowhere).
  final FocusNode _keyFocus = FocusNode(debugLabel: 'maimemo-review-keys');
  final FocusNode _spellFocus = FocusNode(debugLabel: 'maimemo-spelling');

  /// Set on every card/mode change: the spelling field takes focus once
  /// built (see [_scheduleSpellFocus]), so the next question starts typed.
  bool _spellFocusPending = false;
  bool _spellChecked = false;
  bool _spellCorrect = false;

  /// Last question/answer side auto-play was scheduled for, so rebuilds of
  /// the same side never re-play (and refreshing keeps the current speech).
  String? _autoPlayedKey;
  OfflineDictionary? _dict;
  bool _dictFailed = false;

  /// Lookup results per spelling for the loaded dictionary instance:
  /// building the review (and revealing) looked the same word up several
  /// times per frame, each time re-assembling its entry and extras.
  final Map<String, DictLookup?> _lookupCache = {};
  OfflineDictionary? _lookupCacheDict;

  DictLookup? _dictLookup(String spelling) {
    final dict = _dict;
    if (dict == null) return null;
    if (!identical(dict, _lookupCacheDict)) {
      _lookupCache.clear();
      _lookupCacheDict = dict;
    }
    if (_lookupCache.containsKey(spelling)) return _lookupCache[spelling];
    if (_lookupCache.length >= 2048) _lookupCache.clear();
    final result = dict.lookup(spelling);
    _lookupCache[spelling] = result;
    return result;
  }

  /// Stored AI info (AI完善 + AI助记） by normalized word, loaded with the
  /// page and kept in sync with the repository after each generation.
  Map<String, AiWordInfo> _aiInfoByWord = {};
  int _seenDataVersion = -1;
  int _seenAiVersion = -1;
  String _seenSettings = '';

  /// `updatedAt` of the stored session snapshot this page's round matches; a
  /// cloud-pulled snapshot with a different stamp replaces the round.
  String _sessionUpdatedAt = '';

  /// Sticking keys (vocIds + a spelling key) for the 墨墨顽固词 badge on
  /// today's words; the sticking source needs no lookup (always true).
  Set<String> _stickingKeys = {};

  /// Words currently generating AI info, tracked per kind so AI完善 and
  /// AI助记 for the same word can run side by side (each button spins and
  /// disables only itself).
  final Set<String> _aiBusyEnrichWords = {};
  final Set<String> _aiBusyMnemonicWords = {};
  final Map<String, Map<String, dynamic>> _streamingEnrichByWord = {};
  final Map<String, String> _streamingMnemonicByWord = {};
  final List<AiCancelToken> _aiCancelTokens = [];

  bool get _isToday => widget.source == MaiMemoWordSource.today;

  // 顽固词分拣 (sticking source only): parked vocIds, the triage filter
  // (0 = 全部未停放, 1 = 只练弱词 忘记/模糊, 2 = 停车场) and list sorting
  // (0 = 下次复习, 1 = 学习次数, 2 = 最近反馈).
  Set<String> _parked = {};
  int _triage = 0;
  int _sortMode = 0;

  // 今日词筛选 (today source only): 0 = 全部今日 (incl. finished),
  // 1 = 待复习 (unfinished in 墨墨 today), 2 = 今日错词 (忘记/模糊).
  int _todayFilter = 0;

  bool _isParked(MaiMemoWordEntry w) => _parked.contains(w.parkKey);

  bool _isWeakWord(MaiMemoWordEntry w) =>
      w.response == 'FORGET' || w.response == 'VAGUE';

  /// Words the current filter shows (today: _todayFilter, sticking: triage).
  List<MaiMemoWordEntry> get _visibleWords {
    if (_isToday) {
      return [
        for (final w in _words)
          if (_todayFilter == 0 ||
              (_todayFilter == 1 ? !w.isFinished : _isWeakWord(w)))
            w,
      ];
    }
    return [
      for (final w in _words)
        if (_triage == 2
            ? _isParked(w)
            : !_isParked(w) && (_triage == 0 || _isWeakWord(w)))
          w,
    ];
  }

  int get _weakCount => [
    for (final w in _words)
      if (!_isParked(w) && _isWeakWord(w)) w,
  ].length;

  int get _parkedCount => [
    for (final w in _words)
      if (_isParked(w)) w,
  ].length;

  int get _todayUnfinishedCount => _words.where((w) => !w.isFinished).length;

  int get _todayMistakeCount => _words.where(_isWeakWord).length;

  /// List-tab ordering of the visible words.
  List<MaiMemoWordEntry> get _sortedVisible {
    if (_isToday) return _visibleWords;
    final visible = [..._visibleWords];
    // Parse each next-study date once for the whole sort instead of on
    // every comparison (this getter runs on every list build).
    final dates = <String, DateTime?>{
      for (final w in visible)
        w.parkKey: (w.nextStudyDate?.isEmpty ?? true)
            ? null
            : DateTime.tryParse(w.nextStudyDate!),
    };
    int byNextDate(MaiMemoWordEntry a, MaiMemoWordEntry b) {
      final da = dates[a.parkKey];
      final db = dates[b.parkKey];
      if (da != null && db != null) return da.compareTo(db);
      if (da != null) return -1;
      if (db != null) return 1;
      return b.studyCount.compareTo(a.studyCount);
    }

    visible.sort((a, b) {
      final primary = switch (_sortMode) {
        1 => b.studyCount.compareTo(a.studyCount),
        2 => MaiMemoRating.responseRank(
          a.response,
        ).compareTo(MaiMemoRating.responseRank(b.response)),
        _ => byNextDate(a, b),
      };
      if (primary != 0) return primary;
      if (_sortMode == 1) return byNextDate(a, b);
      return b.studyCount.compareTo(a.studyCount);
    });
    return visible;
  }

  void _setTriage(int value) {
    if (value == _triage) return;
    setState(() {
      _triage = value;
      _startSession(_visibleWords);
    });
  }

  void _setTodayFilter(int value) {
    if (value == _todayFilter) return;
    setState(() {
      _todayFilter = value;
      _startSession(_visibleWords);
    });
  }

  Future<void> _toggleParked(MaiMemoWordEntry word) async {
    final parked = !_isParked(word);
    await widget.controller.repository.setMaiMemoParked(word.parkKey, parked);
    if (!mounted) return;
    setState(() {
      parked ? _parked.add(word.parkKey) : _parked.remove(word.parkKey);
      _startSession(_visibleWords);
    });
  }

  /// 全部 / 只练弱词 / 停车场 filter chips (sticking source only).
  Widget _triageBar() {
    final unparked = _words.length - _parkedCount;
    Widget chip(String label, int? count, int value) => LxChip(
      label: label,
      count: count,
      selected: _triage == value,
      onTap: () => _setTriage(value),
    );
    return LxChipBar(
      padding: EdgeInsets.zero,
      children: [
        chip('全部', unparked, 0),
        chip('只练弱词', _weakCount, 1),
        chip('停车场', _parkedCount, 2),
      ],
    );
  }

  /// 全部今日 / 待复习 / 今日错词 chips (today source only).
  Widget _todayFilterBar() {
    Widget chip(String label, int count, int value) => LxChip(
      label: label,
      count: count,
      selected: _todayFilter == value,
      onTap: () => _setTodayFilter(value),
    );
    return LxChipBar(
      padding: EdgeInsets.zero,
      children: [
        chip('全部今日', _words.length, 0),
        chip('待复习', _todayUnfinishedCount, 1),
        chip('今日错词', _todayMistakeCount, 2),
      ],
    );
  }

  @override
  void initState() {
    super.initState();
    _spellCtrl.addListener(_onSpellChanged);
    HardwareKeyboard.instance.addHandler(_onGlobalKey);
    _seenDataVersion = widget.controller.dataVersion;
    _seenAiVersion = widget.controller.repository.aiInfoVersion;
    _seenSettings = jsonEncode(widget.controller.settings.toJson());
    widget.controller.addListener(_onControllerChanged);
    unawaited(_load());
    unawaited(_loadDict());
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    for (final token in _aiCancelTokens) {
      token.cancel();
    }
    _aiCancelTokens.clear();
    HardwareKeyboard.instance.removeHandler(_onGlobalKey);
    _emptyRetryTimer?.cancel();
    _spellCtrl.removeListener(_onSpellChanged);
    _spellCtrl.dispose();
    _keyFocus.dispose();
    _spellFocus.dispose();
    // After the frame: the speaker buttons are being torn down right now.
    Future<void>.microtask(_stopMaiMemoSpeech);
    super.dispose();
  }

  /// Keeps AI info and detail-block settings fresh while this page stays
  /// mounted offstage: AI完善/AI助记/AI补充 can be changed from card review
  /// (or synced in), so reload the stored records instead of showing the
  /// snapshot loaded on first open.
  void _onControllerChanged() {
    if (!mounted) return;
    final c = widget.controller;
    final settingsKey = jsonEncode(c.settings.toJson());
    final dataChanged = c.dataVersion != _seenDataVersion;
    // AI info refreshes only when it actually changed: a rating bumps the
    // cards version (via notifyCardsChanged) but not the AI version, and
    // re-aggregating ~1500 records + rebuilding right after every tap is
    // exactly the hitch users feel on the answer path.
    final aiChanged = c.repository.aiInfoVersion != _seenAiVersion;
    final settingsChanged = settingsKey != _seenSettings;
    if (!dataChanged && !aiChanged && !settingsChanged) return;
    _seenDataVersion = c.dataVersion;
    _seenAiVersion = c.repository.aiInfoVersion;
    _seenSettings = settingsKey;
    if (aiChanged || dataChanged) unawaited(_refreshAiInfo());
    if (dataChanged) unawaited(_applySyncedSession());
    if (settingsChanged) setState(() {});
  }

  /// Applies a newer cloud-synced session snapshot (progress rated on another
  /// device) without re-fetching today's word list from 墨墨.
  Future<void> _applySyncedSession() async {
    if (!mounted || _loading || _refreshing || _words.isEmpty) return;
    try {
      final saved = await widget.controller.repository.getMaiMemoSession(
        _isToday ? 'today' : 'sticking',
      );
      if (!mounted || saved == null || saved.updatedAt == _sessionUpdatedAt) {
        return;
      }
      final restored = _restorableSession(_visibleWords, saved);
      if (restored == null) return;
      setState(() {
        _session = restored;
        _undoStack.clear();
        _afterSpelling = null;
        _mode = MaiMemoPracticeMode.fromCode(
          saved.practiceMode,
          dictation: saved.dictation,
        );
        _sessionUpdatedAt = saved.updatedAt;
        _resetCardTransient();
      });
    } catch (_) {}
  }

  Future<void> _refreshAiInfo() async {
    try {
      final aiInfos = await widget.controller.repository.listAiWordInfos();
      if (!mounted) return;
      setState(() => _aiInfoByWord = {for (final i in aiInfos) i.word: i});
    } catch (_) {}
  }

  void _onSpellChanged() {
    if (mounted) setState(() {});
  }

  /// Per-card transient state, reset whenever the current card changes.
  void _resetCardTransient() {
    _stopMaiMemoSpeech();
    _autoPlayedKey = null;
    _revealed = false;
    _spellChecked = false;
    _spellCorrect = false;
    _spellCtrl.clear();
    _spellFocusPending = true;
  }

  /// Stops speech started by this page (auto-play or a speaker button);
  /// leaves other speech alone.
  static void _stopMaiMemoSpeech() {
    final playing = TtsService.instance.speaking.value;
    if (playing != null && playing.startsWith('maimemo:')) {
      unawaited(TtsService.instance.stop());
    }
  }

  static String _speakId(MaiMemoWordEntry word, {required bool answer}) =>
      'maimemo:${word.parkKey}:${answer ? 'answer' : 'question'}';

  /// Auto-plays the visible side of [word] when 自动播放音频 is on: the word
  /// itself on the question side for 认记 and 听写; 中到英 waits until the
  /// spelling is checked so the audio does not give the answer away. After
  /// answering (or checking a spelling) the word is read again.
  void _scheduleAutoPlay(MaiMemoWordEntry word, {required bool answered}) {
    if (!widget.controller.settings.ttsAutoPlayReview) return;
    if (!answered && _mode == MaiMemoPracticeMode.zhToEn) return;
    final text = TtsService.englishForSpeech(word.spelling);
    if (text == null) return;
    final key =
        '${_mode.code}:${word.parkKey}:${answered ? 'answer' : 'question'}';
    if (_autoPlayedKey == key) return;
    _autoPlayedKey = key;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final current = _session?.current;
      if (current == null || current.parkKey != word.parkKey) return;
      final nowAnswered = _isSpelling ? _spellChecked : _revealed;
      if (nowAnswered != answered) return;
      unawaited(
        TtsService.instance.speak(text, id: _speakId(word, answer: answered)),
      );
    });
  }

  Future<void> _loadDict() async {
    try {
      final dict = dictionaryIfReady() ?? await OfflineDictionary.instance();
      if (!mounted) return;
      setState(() => _dict = dict);
    } catch (_) {
      // No dictionary: lookups miss and the AI fallback takes over.
      if (!mounted) return;
      setState(() => _dictFailed = true);
    }
  }

  Future<OfflineDictionary> _ensureDict() async {
    final ready = _dict;
    if (ready != null) return ready;
    final dict = await OfflineDictionary.instance();
    if (mounted) setState(() => _dict = dict);
    return dict;
  }

  /// Canonical AI storage key: the dictionary lemma when the word resolves
  /// to one (inflected spellings share the lemma's AI data), else the word.
  String _aiKeyFor(String word, [DictLookup? lookup]) {
    final l = lookup ?? _dict?.lookup(word);
    return normalizeAiWordKey(l?.entry.word ?? word);
  }

  AiWordInfo? _aiInfoFor(String word) => _aiInfoByWord[_aiKeyFor(word)];

  AiWordInfo? _displayAiInfoFor(String word) {
    final lookup = _dict?.lookup(word);
    final key = normalizeAiWordKey(lookup?.entry.word ?? word);
    return mergeStreamingAiWordInfo(
      key: key,
      base: _aiInfoByWord[key],
      streamingEnrich: _streamingEnrichByWord[key],
      streamingMnemonic: _streamingMnemonicByWord[key],
    );
  }

  /// Stored AI info for a spelling question: the info keyed by the reviewed
  /// spelling, else the one keyed by the dictionary lemma (an inflected
  /// spelling like "crippled" resolves to the "cripple" entry, whose AI
  /// info may be stored under the lemma).
  AiWordInfo? _aiInfoForSpelling(String word, DictLookup? lookup) =>
      _aiInfoFor(word) ??
      (lookup == null ? null : _aiInfoFor(lookup.entry.word));

  bool _isStickingWord(MaiMemoWordEntry word) =>
      !_isToday ||
      _stickingKeys.contains(word.vocId) ||
      _stickingKeys.contains('spelling:${word.spelling.trim().toLowerCase()}');

  Set<String> _busyKindsFor(String spelling) {
    final key = _aiKeyFor(spelling);
    return {
      if (_aiBusyEnrichWords.contains(key)) 'enrich',
      if (_aiBusyMnemonicWords.contains(key)) 'mnemonic',
    };
  }

  void _toastAi(String title, [String? description]) {
    showFToast(
      context: context,
      title: Text(title),
      description: description == null ? null : Text(description),
    );
  }

  /// The word's first known Chinese meaning (dictionary, else AI senses),
  /// used as the hint/meaning for AI generation.
  String _firstMeaning(String word, DictLookup? lookup) {
    if (lookup != null && lookup.entry.senses.isNotEmpty) {
      return lookup.entry.senses.first.meaning;
    }
    final senses = _aiInfoForSpelling(word, lookup)?.enrich['senses'];
    if (senses is List) {
      for (final s in senses) {
        if (s is Map && (s['meaning']?.toString().trim().isNotEmpty ?? false)) {
          return s['meaning'].toString().trim();
        }
      }
    }
    return '';
  }

  bool get _isSpelling => _mode.isSpelling;

  /// The first usable example for a spelling question on [word]: a
  /// dictionary example first (including the phrasal example the detail
  /// page shows), then stored AI完善 examples, keeping the first whose
  /// sentence actually uses [word] (so it can be blanked into a clue).
  /// Inflected forms from the entry (its lemma and forms map, e.g. `went`
  /// for `go`) count as uses of [word]. Returns the blanked English
  /// sentence and its Chinese translation, or null when no usable example
  /// exists yet.
  ({String en, String zh})? _spellingExample(String word, DictLookup? lookup) {
    final entry = lookup?.entry;
    final candidates = <({String en, String zh})>[
      for (final e in entry?.extras?.examples ?? const <DictExample>[])
        (en: e.en, zh: e.zh),
      if ((entry?.extras?.phrasalExample ?? '').isNotEmpty)
        (en: entry!.extras!.phrasalExample, zh: ''),
    ];
    final aiExamples = _aiInfoForSpelling(word, lookup)?.enrich['examples'];
    if (aiExamples is List) {
      for (final e in aiExamples) {
        if (e is Map && (e['en']?.toString().trim().isNotEmpty ?? false)) {
          candidates.add((
            en: e['en'].toString().trim(),
            zh: e['zh']?.toString().trim() ?? '',
          ));
        }
      }
    }
    final alternateForms = <String>[
      if (entry != null) entry.word,
      if (entry != null) ...entry.forms.values,
    ];
    for (final c in candidates) {
      final blanked = blankedSpellingExample(
        c.en,
        word,
        alternateForms: alternateForms,
      );
      if (blanked != null) return (en: blanked, zh: c.zh);
    }
    return null;
  }

  /// Bilingual example lines for [word] (dictionary + stored AI, deduped),
  /// shown under the front while looking at the question in recall mode
  /// when the shared show-examples setting is on (English only before the
  /// answer; the Chinese translation joins the same line after reveal).
  /// Spelling modes are excluded: their blanked clue already serves as the
  /// example there.
  List<({String en, String zh})> _frontExamples(
    String word,
    DictLookup? lookup,
  ) {
    if (!widget.controller.settings.reviewShowExamples) return const [];
    final out = <({String en, String zh})>[];
    final seen = <String>{};
    void add(String en, String zh) {
      final text = en.trim();
      if (text.isNotEmpty && seen.add(text)) {
        out.add((en: text, zh: zh.trim()));
      }
    }

    for (final e in lookup?.entry.extras?.examples ?? const <DictExample>[]) {
      add(e.en, e.zh);
    }
    final phrasal = lookup?.entry.extras?.phrasalExample ?? '';
    if (phrasal.isNotEmpty) add(phrasal, '');
    final aiExamples = _aiInfoForSpelling(word, lookup)?.enrich['examples'];
    if (aiExamples is List) {
      for (final e in aiExamples) {
        if (e is Map && (e['en']?.toString().trim().isNotEmpty ?? false)) {
          add(e['en'].toString(), e['zh']?.toString() ?? '');
        }
      }
    }
    return out;
  }

  /// The Chinese meaning shown as the 中到英 prompt: dictionary senses
  /// first, then stored AI senses; '' when neither provides one yet.
  String _zhMeaning(String word, DictLookup? lookup) {
    if (lookup != null && lookup.entry.senses.isNotEmpty) {
      return dictSensesText(lookup.entry, max: 2);
    }
    final senses = _aiInfoForSpelling(word, lookup)?.enrich['senses'];
    if (senses is List) {
      final parts = <String>[];
      for (final s in senses) {
        if (s is Map && (s['meaning']?.toString().trim().isNotEmpty ?? false)) {
          final pos = s['pos']?.toString().trim() ?? '';
          final meaning = s['meaning'].toString().trim();
          parts.add(pos.isEmpty ? meaning : '$pos $meaning');
        }
        if (parts.length == 2) break;
      }
      if (parts.isNotEmpty) return parts.join('；');
    }
    return '';
  }

  /// Whether the current spelling question still needs its AI pre-generation
  /// (a usable example, plus a Chinese meaning for 中到英） and that generation
  /// is either running or has not started yet this mount.
  bool _spellingGenerating(MaiMemoWordEntry word, DictLookup? lookup) {
    if (!_isSpelling) return false;
    if (_dict == null && !_dictFailed) return false;
    final needsExample = _spellingExample(word.spelling, lookup) == null;
    final needsMeaning =
        _mode == MaiMemoPracticeMode.zhToEn &&
        _zhMeaning(word.spelling, lookup).isEmpty;
    if (!needsExample && !needsMeaning) return false;
    final key = _aiKeyFor(word.spelling, lookup);
    if (_aiBusyEnrichWords.contains(key)) return true;
    if (_exampleAttempts.contains(key)) return false;
    // Not attempted yet: generation is pending only when AI could run;
    // without a configured AI (or with auto AI完善 off) the question just
    // proceeds without a clue.
    final settings = widget.controller.settings;
    return settings.autoAiEnrich &&
        widget.controller.aiClient.isConfigured(settings);
  }

  /// Before a spelling question is posed, makes sure its clue exists: when
  /// no usable example (or, for 中到英， no Chinese meaning) is available from
  /// the dictionary or stored AI info, runs AI完善 silently first — the
  /// question (input + 核对拼写） stays behind the generating state until it
  /// finishes, and proceeds without the clue if AI cannot provide one.
  /// Scheduled from build; a no-op once the clue exists or an attempt for
  /// the word has completed this mount.
  Future<void> _ensureSpellingExample(MaiMemoWordEntry word) async {
    if (!_isSpelling || !mounted) return;
    if (_session?.current?.parkKey != word.parkKey) return;
    if (_dict == null && !_dictFailed) return;
    final lookup = _dictLookup(word.spelling);
    final needsExample = _spellingExample(word.spelling, lookup) == null;
    final needsMeaning =
        _mode == MaiMemoPracticeMode.zhToEn &&
        _zhMeaning(word.spelling, lookup).isEmpty;
    if (!needsExample && !needsMeaning) return;
    final key = _aiKeyFor(word.spelling, lookup);
    // Do not consume the one-per-mount attempt while another AI完善 for the
    // same word is still in flight: that run may not have forced examples.
    // The next rebuild after it finishes will retry this one.
    if (_exampleAttempts.contains(key) || _aiBusyEnrichWords.contains(key)) {
      return;
    }
    final settings = widget.controller.settings;
    if (!settings.autoAiEnrich) return;
    if (!widget.controller.aiClient.isConfigured(settings)) return;
    _exampleAttempts.add(key);
    // Force the examples category: the dictionary may have examples that
    // cannot be blanked into a clue, which the missing-only request would
    // never regenerate.
    await _runAiEnrich(
      word.spelling,
      lookup,
      silent: true,
      forceExamples: needsExample,
      auto: true,
    );
  }

  /// Stamps an automatic attempt both in the repository and in the local
  /// aggregate so the cooldown also applies within this page session.
  Future<void> _recordAutoAttempt(
    String key, {
    bool enrich = false,
    bool mnemonic = false,
  }) async {
    final at = DateTime.now().toUtc();
    final ts = at.toIso8601String();
    try {
      await widget.controller.repository.recordAiAttempt(
        key,
        enrich: enrich,
        mnemonic: mnemonic,
        at: at,
      );
    } catch (_) {}
    if (!mounted) return;
    final existing = _aiInfoByWord[key];
    setState(() {
      _aiInfoByWord[key] = AiWordInfo(
        word: key,
        enrich: existing?.enrich ?? const {},
        mnemonics: existing?.mnemonics ?? const [],
        mnemonicsManual: existing?.mnemonicsManual ?? false,
        supplements: existing?.supplements ?? const [],
        updatedAt: existing?.updatedAt ?? ts,
        enrichAttemptedAt: enrich ? ts : (existing?.enrichAttemptedAt ?? ''),
        mnemonicAttemptedAt: mnemonic
            ? ts
            : (existing?.mnemonicAttemptedAt ?? ''),
      );
    });
  }

  /// Auto-generation on reveal / prefetch (settings-gated, silent): enrich
  /// words whose record is still empty and mnemonic words with no mnemonic
  /// yet, running both in parallel. Manual mnemonics are never
  /// auto-overwritten. A word whose stored enrich completed without a usable
  /// spelling example (the AI reply omitted examples, or they cannot be
  /// blanked) gets one forced-example retry per mount, so a later spelling
  /// round does not start example-less.
  Future<void> _maybeAutoGenerateAi(MaiMemoWordEntry word) async {
    final settings = widget.controller.settings;
    if (!settings.autoAiEnrich && !settings.autoAiMnemonic) return;
    if (!widget.controller.aiClient.isConfigured(settings)) return;
    if (!mounted) return;
    Future<DictLookup?>? lookupFuture;
    Future<DictLookup?> lookupOnce() {
      return lookupFuture ??= () async {
        try {
          await _ensureDict();
        } catch (_) {
          // No dictionary: lookups miss and AI works from hints alone.
        }
        final dict = _dict;
        if (dict == null) return null;
        return dict.lookupAsync(word.spelling);
      }();
    }

    final lookup = await lookupOnce();
    if (!mounted) return;
    final key = normalizeAiWordKey(lookup?.entry.word ?? word.spelling);
    final tasks = <Future<void>>[];
    if (settings.autoAiEnrich) {
      tasks.add(() async {
        final info = _aiInfoByWord[key];
        if ((info == null || info.enrich.isEmpty) &&
            !(info?.enrichAttemptedWithin(kAiAutoAttemptCooldown) ?? false)) {
          await _runAiEnrich(word.spelling, lookup, silent: true, auto: true);
        }
        final after = _aiInfoByWord[key];
        if (mounted &&
            _spellingExample(word.spelling, lookup) == null &&
            !_autoExampleAttempts.contains(key) &&
            !(after?.enrichAttemptedWithin(kAiAutoAttemptCooldown) ?? false)) {
          _autoExampleAttempts.add(key);
          await _runAiEnrich(
            word.spelling,
            lookup,
            silent: true,
            forceExamples: true,
            auto: true,
          );
        }
      }());
    }
    if (settings.autoAiMnemonic) {
      final info = _aiInfoByWord[key];
      final hasMnemonic =
          info?.mnemonics.any((m) => m.trim().isNotEmpty) ?? false;
      if (!hasMnemonic &&
          !(info?.mnemonicsManual ?? false) &&
          !(info?.mnemonicAttemptedWithin(kAiAutoAttemptCooldown) ?? false)) {
        tasks.add(() async {
          await _runAiMnemonic(word.spelling, lookup, silent: true, auto: true);
        }());
      }
    }
    if (tasks.isNotEmpty) await Future.wait(tasks);
  }

  /// Warms the current and next word in the queue while the current one is up,
  /// so revealing them does not wait on generation. Settings-gated and
  /// missing-only inside [_maybeAutoGenerateAi].
  void _prefetchNextAi() {
    final queue = _session?.queue ?? const <MaiMemoWordEntry>[];
    if (queue.isEmpty) return;
    // Warm the dictionary cache for the words about to be asked/revealed
    // (Rust-backed when ready, so the reveal frame does not re-lookup).
    final dict = _dict;
    if (dict != null) {
      unawaited(dict.lookupAsync(queue[0].spelling));
      if (queue.length >= 2) {
        unawaited(dict.lookupAsync(queue[1].spelling));
      }
    }
    unawaited(_maybeAutoGenerateAi(queue[0]));
    if (queue.length >= 2) {
      unawaited(_maybeAutoGenerateAi(queue[1]));
    }
  }

  /// AI完善： generates the detail categories for [word] in one request and
  /// persists them (cloud-synced) merged over any existing AI info. Only the
  /// categories the dictionary entry does not already provide are requested;
  /// when none are missing AI is not called at all, and whatever comes back
  /// is pruned against the entry before saving so it never duplicates the
  /// dictionary part of the detail.
  ///
  /// [forceExamples] additionally requests the examples category even when
  /// the dictionary already has examples (they may not be usable as a
  /// spelling clue — see [_spellingExample]) and requires each returned
  /// example to contain [word] itself, so it can be blanked.
  Future<void> _runAiEnrich(
    String word,
    DictLookup? lookup, {
    bool silent = false,
    bool forceExamples = false,
    bool auto = false,
    VoidCallback? onProgress,
  }) async {
    final key = _aiKeyFor(word, lookup);
    if (_aiBusyEnrichWords.contains(key)) return;
    final entry = lookup?.entry;
    final baseMissing = missingAiEnrichCategories(entry);
    final missing = forceExamples && !baseMissing.contains('examples')
        ? [
            for (final c in kAiEnrichCategories)
              if (c == 'examples' || baseMissing.contains(c)) c,
          ]
        : baseMissing;
    if (entry != null && missing.isEmpty) {
      if (auto) {
        await _recordAutoAttempt(key, enrich: true);
      }
      if (!silent) _toastAi('词典信息已完整', '该词的类别词典都有，无需 AI 完善');
      return;
    }
    final settings = widget.controller.settings;
    if (!widget.controller.aiClient.isConfigured(settings)) {
      if (!silent) _toastAi('AI 未配置', '在设置里填写 AI API Key 后可用');
      return;
    }
    final cancel = AiCancelToken();
    _aiCancelTokens.add(cancel);
    setState(() {
      _aiBusyEnrichWords.add(key);
      _streamingEnrichByWord.remove(key);
    });
    onProgress?.call();
    try {
      final raw = await widget.controller.aiClient.enrichWord(
        settings: settings,
        word: word,
        meaningZhHint: _firstMeaning(word, lookup),
        existingContext: aiEnrichExistingContext(entry),
        missingCategories: missing,
        exampleMustContainWord: forceExamples,
        cancel: cancel,
        onUpdate: (partial) {
          if (!mounted || cancel.isCancelled) return;
          final pruned = pruneAiEnrichAgainstEntry(
            partial,
            entry,
            replaceExamples: forceExamples,
          );
          if (pruned.isEmpty) return;
          setState(() => _streamingEnrichByWord[key] = pruned);
          onProgress?.call();
        },
      );
      if (!mounted || cancel.isCancelled) return;
      if (raw == null) {
        if (auto) {
          await _recordAutoAttempt(key, enrich: true);
        }
        if (!silent) _toastAi('AI 完善失败', '检查 AI 设置或网络后重试');
        return;
      }
      final enrich = pruneAiEnrichAgainstEntry(
        raw,
        entry,
        replaceExamples: forceExamples,
      );
      if (enrich.isEmpty) {
        if (auto) {
          await _recordAutoAttempt(key, enrich: true);
        }
        if (!silent) {
          if (entry != null) {
            _toastAi('AI 未发现缺失信息', '词典已有信息完整，AI 返回的都是重复内容');
          } else {
            _toastAi('AI 完善失败', '检查 AI 设置后重试');
          }
        }
        return;
      }
      final now = DateTime.now().toUtc().toIso8601String();
      try {
        // New AI完善 replaces the old AI完善 record only.
        await widget.controller.repository.saveAiEnrich(
          key,
          enrich,
          updatedAt: now,
        );
      } catch (e) {
        if (mounted && !silent) _toastAi('AI 完善失败', '$e');
        return;
      }
      if (!mounted) return;
      final existing = _aiInfoByWord[key];
      final info = AiWordInfo(
        word: key,
        enrich: enrich,
        mnemonics: existing?.mnemonics ?? const [],
        mnemonicsManual: existing?.mnemonicsManual ?? false,
        supplements: existing?.supplements ?? const [],
        updatedAt: now,
        enrichAttemptedAt: '',
        mnemonicAttemptedAt: existing?.mnemonicAttemptedAt ?? '',
      );
      setState(() => _aiInfoByWord[key] = info);
      widget.controller.notifyCardsChanged();
      unawaited(
        syncAiInfoAfterSave(
          widget.controller.repository,
          info,
          lemma: lookup?.entry.word,
        ),
      );
      if (!silent) _toastAi('AI 完善已保存', '已云同步，其他设备也能看到');
    } catch (e) {
      if (auto) {
        await _recordAutoAttempt(key, enrich: true);
      }
      if (mounted && !silent) _toastAi('AI 完善失败', '$e');
    } finally {
      _streamingEnrichByWord.remove(key);
      _aiCancelTokens.remove(cancel);
      if (mounted) {
        setState(() => _aiBusyEnrichWords.remove(key));
        onProgress?.call();
      }
    }
  }

  /// AI助记： generates one memory hook for [word] and replaces the stored
  /// mnemonics with it (synced). When the current mnemonics carry manual
  /// edits, asks first — generating overwrites them.
  Future<void> _runAiMnemonic(
    String word,
    DictLookup? lookup, {
    bool silent = false,
    bool auto = false,
    VoidCallback? onProgress,
  }) async {
    final key = _aiKeyFor(word, lookup);
    if (_aiBusyMnemonicWords.contains(key)) return;
    final settings = widget.controller.settings;
    if (!widget.controller.aiClient.isConfigured(settings)) {
      if (!silent) _toastAi('AI 未配置', '在设置里填写 AI API Key 后可用');
      return;
    }
    setState(() {
      _aiBusyMnemonicWords.add(key);
      _streamingMnemonicByWord.remove(key);
    });
    onProgress?.call();
    AiCancelToken? cancel;
    try {
      final before = _aiInfoByWord[key];
      if (before != null &&
          before.mnemonicsManual &&
          before.mnemonics.any((m) => m.trim().isNotEmpty)) {
        // Silent (auto) generation never overwrites a manual mnemonic.
        if (auto) return;
        final ok = await showMnemonicOverwriteConfirm(context);
        if (!ok || !mounted) return;
      }
      cancel = AiCancelToken();
      _aiCancelTokens.add(cancel);
      final result = await widget.controller.aiClient.generateMnemonic(
        settings: settings,
        word: word,
        meaningZh: _firstMeaning(word, lookup),
        cancel: cancel,
        onUpdate: (update) {
          if (!mounted || cancel!.isCancelled) return;
          final text = update.text.trim();
          if (text.isEmpty) return;
          setState(() => _streamingMnemonicByWord[key] = text);
          onProgress?.call();
        },
      );
      if (!mounted || cancel.isCancelled) return;
      if (result == null || result.mnemonic.trim().isEmpty) {
        if (auto) {
          await _recordAutoAttempt(key, mnemonic: true);
        }
        if (!silent) _toastAi('AI 助记失败', '检查 AI 设置或网络后重试');
        return;
      }
      final mnemonic = result.mnemonic.trim();
      final now = DateTime.now().toUtc().toIso8601String();
      try {
        // New AI助记 replaces the old hook only.
        await widget.controller.repository.saveAiMnemonic(
          key,
          [mnemonic],
          manual: false,
          updatedAt: now,
        );
      } catch (e) {
        if (mounted && !silent) _toastAi('AI 助记失败', '$e');
        return;
      }
      if (!mounted) return;
      final existing = _aiInfoByWord[key];
      final info = AiWordInfo(
        word: key,
        enrich: existing?.enrich ?? const {},
        mnemonics: [mnemonic],
        mnemonicsManual: false,
        supplements: existing?.supplements ?? const [],
        updatedAt: now,
        enrichAttemptedAt: existing?.enrichAttemptedAt ?? '',
        mnemonicAttemptedAt: '',
      );
      setState(() => _aiInfoByWord[key] = info);
      widget.controller.notifyCardsChanged();
      unawaited(
        syncAiInfoAfterSave(
          widget.controller.repository,
          info,
          toDictionary: false,
          lemma: lookup?.entry.word,
        ),
      );
      if (!silent) _toastAi('AI 助记已保存', '已云同步，其他设备也能看到');
    } catch (e) {
      if (auto) {
        await _recordAutoAttempt(key, mnemonic: true);
      }
      if (mounted && !silent) _toastAi('AI 助记失败', '$e');
    } finally {
      _streamingMnemonicByWord.remove(key);
      if (cancel != null) _aiCancelTokens.remove(cancel);
      if (mounted) {
        setState(() => _aiBusyMnemonicWords.remove(key));
        onProgress?.call();
      }
    }
  }

  /// Long-press on the AI助记 button: pick the active mnemonic prompt
  /// preset (saved to synced settings, so later manual and automatic
  /// generations — here and on other devices — use it).
  Future<void> _showAiMnemonicPromptPicker() async {
    final settings = widget.controller.settings;
    final picked = await showAiMnemonicPromptPicker(
      context,
      presets: settings.aiMnemonicPrompts,
      activePromptId: settings.aiMnemonicActivePromptId,
    );
    if (picked == null || !mounted) return;
    if (picked == widget.controller.settings.aiMnemonicActivePromptId) {
      return;
    }
    await widget.controller.updateSettings(
      widget.controller.settings.copyWith(aiMnemonicActivePromptId: picked),
    );
    if (!mounted) return;
    _toastAi(
      'AI 助记提示',
      '已切换为「${widget.controller.settings.activeAiMnemonicPrompt.name}」'
          '，点击 AI 助记将按此生成',
    );
  }

  /// Manual mnemonic edit from the pencil on a mnemonic line: saves through
  /// the repository (synced) and marks the record manually edited, so the
  /// next AI助记 asks before overwriting. Empty text deletes the line.
  Future<void> _editMnemonic(String word, int index, String current) async {
    final info = _aiInfoFor(word);
    if (info == null || index < 0 || index >= info.mnemonics.length) return;
    final saved = await showMnemonicEditor(context, current);
    if (saved == null || !mounted) return;
    final next = [...info.mnemonics];
    final trimmed = saved.trim();
    if (trimmed.isEmpty) {
      next.removeAt(index);
    } else {
      next[index] = trimmed;
    }
    final now = DateTime.now().toUtc().toIso8601String();
    final updated = AiWordInfo(
      word: info.word,
      enrich: info.enrich,
      mnemonics: next,
      mnemonicsManual: true,
      supplements: info.supplements,
      updatedAt: now,
      enrichAttemptedAt: info.enrichAttemptedAt,
      mnemonicAttemptedAt: info.mnemonicAttemptedAt,
    );
    try {
      await widget.controller.repository.saveAiMnemonic(
        info.word,
        next,
        manual: true,
        updatedAt: now,
      );
    } catch (e) {
      if (mounted) _toastAi('助记保存失败', '$e');
      return;
    }
    if (!mounted) return;
    final latest = _aiInfoByWord[info.word];
    final merged = latest == null
        ? updated
        : updated.copyWith(
            enrich: latest.enrich,
            supplements: latest.supplements,
            enrichAttemptedAt: latest.enrichAttemptedAt,
          );
    setState(() => _aiInfoByWord[info.word] = merged);
    widget.controller.notifyCardsChanged();
    unawaited(
      syncAiInfoAfterSave(
        widget.controller.repository,
        merged,
        toDictionary: false,
        lemma: _dict?.lookup(word)?.entry.word,
      ),
    );
    _toastAi('助记已保存', '已云同步，其他设备也能看到');
  }

  /// Manual AI补充 edit from the pencil on a supplement block line: saves
  /// through the repository (synced), syncs the matching study card's back,
  /// and refreshes this page. Empty text deletes the entry.
  Future<void> _editSupplement(String word, int index, String current) async {
    final info = _aiInfoFor(word);
    if (info == null || index < 0 || index >= info.supplements.length) return;
    final saved = await showAiSupplementEditor(context, current);
    if (saved == null || !mounted) return;
    final text = normalizeAiSupplementText(saved);
    final next = [...info.supplements];
    if (text.isEmpty) {
      next.removeAt(index);
    } else {
      next[index] = text;
    }
    final now = DateTime.now().toUtc().toIso8601String();
    final updated = AiWordInfo(
      word: info.word,
      enrich: info.enrich,
      mnemonics: info.mnemonics,
      mnemonicsManual: info.mnemonicsManual,
      supplements: next,
      updatedAt: now,
      enrichAttemptedAt: info.enrichAttemptedAt,
      mnemonicAttemptedAt: info.mnemonicAttemptedAt,
    );
    try {
      await widget.controller.repository.saveAiSupplements(
        info.word,
        next,
        updatedAt: now,
      );
    } catch (e) {
      if (mounted) _toastAi('补充解释保存失败', '$e');
      return;
    }
    if (!mounted) return;
    final latest = _aiInfoByWord[info.word];
    final merged = latest == null
        ? updated
        : updated.copyWith(
            enrich: latest.enrich,
            mnemonics: latest.mnemonics,
            mnemonicsManual: latest.mnemonicsManual,
            enrichAttemptedAt: latest.enrichAttemptedAt,
            mnemonicAttemptedAt: latest.mnemonicAttemptedAt,
          );
    setState(() => _aiInfoByWord[info.word] = merged);
    try {
      final lookup = _dict?.lookup(word);
      final card = await findStudyCardForAiWord(
        widget.controller.repository,
        merged,
        lemma: lookup?.entry.word,
      );
      if (card != null) {
        final newBack = appendAiInfoToCardBack(card.back, merged);
        if (newBack != card.back) {
          await widget.controller.repository.updateStudyCard(
            card.copyWith(back: newBack),
          );
        }
      }
    } catch (_) {
      // The stored supplement saved (and shows in the AI 补充解释 block);
      // only the synced card-back copy is stale.
    }
    widget.controller.notifyCardsChanged();
    _toastAi(
      text.isEmpty ? '已删除补充解释' : '补充解释已保存',
      '已云同步，其他设备也能看到',
    );
  }

  /// Temporary study-card context for the AI 补充 sheet: the sheet and
  /// `askCardSupplement` only read front/back/category, so a word not yet
  /// practised (no stored card) can still ask follow-ups and save its
  /// explanation into [AiWordInfo.supplements] like card review.
  StudyCard _supplementContextCard(MaiMemoWordEntry word, DictLookup? lookup) {
    final back = lookup != null ? dictCardBack(lookup) : '';
    return StudyCard(
      id: 0,
      source: 'maimemo',
      sourceLabel: '墨墨',
      category: WritingIssueCategory.vocabulary,
      front: lookup?.entry.word ?? word.spelling,
      back: back,
      createdAt: '',
      updatedAt: '',
    );
  }

  Future<void> _openAiSupplement(
    MaiMemoWordEntry word,
    DictLookup? lookup, {
    VoidCallback? onProgress,
  }) async {
    final added = await showCardAiSupplementSheet(
      context,
      controller: widget.controller,
      card: _supplementContextCard(word, lookup),
    );
    if (!mounted || added == null || added.trim().isEmpty) return;
    await _addSupplement(word, added);
    onProgress?.call();
  }

  /// Appends AI补充 text to [word]'s stored [AiWordInfo.supplements] (one
  /// entry per join), mirroring card review: saves the record, syncs the
  /// block into the matching study card when one exists (and tags it
  /// AI补充）, and refreshes this page so the detail shows it at once.
  Future<void> _addSupplement(MaiMemoWordEntry word, String added) async {
    final lookup = _dictLookup(word.spelling);
    final key = normalizeAiWordKey(lookup?.entry.word ?? word.spelling);
    var existing = _aiInfoByWord[key];
    if (existing == null) {
      try {
        existing = await widget.controller.repository.getAiWordInfo(key);
      } catch (_) {}
      if (!mounted) return;
    }
    final text = normalizeAiSupplementText(added);
    if (text.isEmpty) return;
    final known = existing?.supplements ?? const <String>[];
    if (known.length == 1 && known.first == text) {
      _toastAi('已在补充解释中', '这段内容已经加入过了');
      return;
    }
    final now = DateTime.now().toUtc().toIso8601String();
    final updated = AiWordInfo(
      word: key,
      enrich: existing?.enrich ?? const {},
      mnemonics: existing?.mnemonics ?? const [],
      mnemonicsManual: existing?.mnemonicsManual ?? false,
      supplements: [text],
      updatedAt: now,
      enrichAttemptedAt: existing?.enrichAttemptedAt ?? '',
      mnemonicAttemptedAt: existing?.mnemonicAttemptedAt ?? '',
    );
    try {
      // New AI补充 replaces the old one (per-kind record).
      await widget.controller.repository.saveAiSupplement(
        key,
        text,
        updatedAt: now,
      );
    } catch (e) {
      if (mounted) _toastAi('加入补充解释失败', '$e');
      return;
    }
    if (!mounted) return;
    final latest = _aiInfoByWord[key];
    final merged = latest == null
        ? updated
        : updated.copyWith(
            enrich: latest.enrich,
            mnemonics: latest.mnemonics,
            mnemonicsManual: latest.mnemonicsManual,
            enrichAttemptedAt: latest.enrichAttemptedAt,
            mnemonicAttemptedAt: latest.mnemonicAttemptedAt,
          );
    setState(() => _aiInfoByWord[key] = merged);
    try {
      final card = await findStudyCardForAiWord(
        widget.controller.repository,
        merged,
        lemma: lookup?.entry.word,
      );
      if (card != null) {
        final newBack = appendAiInfoToCardBack(card.back, merged);
        final tags = card.tags.contains(kAiSupplementTag)
            ? card.tags
            : [...card.tags, kAiSupplementTag];
        if (newBack != card.back || tags.length != card.tags.length) {
          await widget.controller.repository.updateStudyCard(
            card.copyWith(back: newBack, tags: tags),
          );
        }
      }
    } catch (_) {
      // The stored supplement saved (and shows in the AI 补充解释 block);
      // only the synced card-back copy is stale.
    }
    widget.controller.notifyCardsChanged();
    if (!mounted) return;
    _toastAi('已加入 AI 补充解释', '已云同步，其他设备也能看到');
  }

  /// Shown when the dictionary misses a word (review and word sheet): any
  /// stored AI info, plus the AI完善/AI助记 actions that can create it.
  Widget _dictMissPanel(
    BuildContext context,
    MaiMemoWordEntry word, {
    Future<void> Function()? onEnrich,
    Future<void> Function()? onMnemonic,
    bool showActions = true,
  }) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final spelling = word.spelling;
    final info = _displayAiInfoFor(spelling);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_isStickingWord(word)) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: lx.dangerSoft,
              borderRadius: BorderRadius.circular(LxRadius.pill),
            ),
            child: Text(
              '墨墨顽固词',
              style: typography.sm.copyWith(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: lx.danger,
              ),
            ),
          ),
          const SizedBox(height: LxSpace.sm),
        ],
        Text(
          '词典未收录',
          style: typography.sm.copyWith(fontSize: 13, color: lx.textMuted),
        ),
        if (info != null && !info.isEmpty) ...[
          const SizedBox(height: LxSpace.md),
          AiWordInfoSections(
            info: info,
            order: widget.controller.settings.wordDetailOrder,
            hiddenBlocks: widget.controller.settings.wordDetailHiddenBlocks,
            aiBusyKinds: _busyKindsFor(spelling),
            onEditMnemonic: (i, t) => _editMnemonic(spelling, i, t),
            onEditSupplement: (i, t) => _editSupplement(spelling, i, t),
            onAddWord: (w) => addWordFromPopup(
              context,
              widget.controller,
              w,
              sourceLabel: '墨墨背词',
            ),
            inCards: (w) => wordPopupInCards(widget.controller, w),
          ),
        ],
        if (showActions) ...[
          const SizedBox(height: LxSpace.md),
          AiWordActionRow(
            onEnrich: onEnrich ?? () => _runAiEnrich(spelling, null),
            onMnemonic: onMnemonic ?? () => _runAiMnemonic(spelling, null),
            onMnemonicLongPress: _showAiMnemonicPromptPicker,
            busyKinds: _busyKindsFor(spelling),
          ),
        ],
      ],
    );
  }

  Future<void> _load({bool refresh = false}) async {
    if (!mounted || _refreshing || (refresh && _loading)) return;
    final manual = refresh && _isToday && _words.isNotEmpty;
    setState(() {
      if (refresh) {
        _refreshing = true;
      } else {
        _loading = true;
      }
      _error = null;
    });
    try {
      final words = _isToday ? await _loadToday() : await _loadSticking();
      if (!mounted) return;
      if (manual && words.isEmpty && _loadedDay == _studyDayKey()) {
        setState(() => _refreshing = false);
        showFToast(
          context: context,
          alignment: FToastAlignment.topCenter,
          title: const Text('墨墨暂未返回单词，已保留当前词表'),
        );
        return;
      }
      final parked = _isToday
          ? const <String>{}
          : await widget.controller.repository.listMaiMemoParkedVocIds();
      var aiInfos = const <AiWordInfo>[];
      try {
        aiInfos = await widget.controller.repository.listAiWordInfos();
      } catch (_) {}
      MaiMemoSessionSnapshot? savedSession;
      if (!manual) {
        try {
          savedSession = await widget.controller.repository.getMaiMemoSession(
            _isToday ? 'today' : 'sticking',
          );
        } catch (_) {}
      }
      final localVisible = _visibleFromLoaded(words, parked);
      // One bulk fetch for the per-word card lookups below: finding each
      // card by scanning all cards would make opening a long list
      // quadratic, and the two helpers would each pay it again.
      final cardsByFront = <String, StudyCard>{};
      if (localVisible.isNotEmpty) {
        try {
          for (final card
              in await widget.controller.repository.listStudyCards()) {
            cardsByFront.putIfAbsent(studyCardFrontKey(card.front), () => card);
          }
        } catch (e) {
          debugPrint('[maimemo] bulk card fetch failed: $e');
        }
      }
      try {
        await _graduateTodayLearningCards(localVisible, cardsByFront);
      } catch (e) {
        debugPrint('[maimemo] learning-card graduation failed: $e');
      }
      var stickingKeys = const <String>{};
      if (_isToday) {
        try {
          final records = await widget.controller.repository
              .listMaiMemoStickingWords();
          stickingKeys = {
            for (final r in records) ...[
              if (r.vocId.isNotEmpty) r.vocId,
              'spelling:${r.spelling.trim().toLowerCase()}',
            ],
          };
        } catch (_) {}
      }
      if (!mounted) return;
      final day = _isToday ? _studyDayKey() : '';
      final sameDay = manual && day == _loadedDay;
      final previousKeys = <String>{
        if (sameDay)
          for (final w in _words) w.parkKey,
      };
      final added = manual
          ? words.where((w) => !previousKeys.contains(w.parkKey)).length
          : 0;
      // Read the live round after all awaits: ratings and filters can change
      // while the request is in flight.
      final visible = manual ? _visibleFromLoaded(words, parked) : localVisible;
      final current = _session?.current?.parkKey;
      final previous = sameDay && !_isSpelling ? _session : null;
      final snapshot = _restorableSession(visible, savedSession);
      final restored =
          snapshot ??
          _sessionFromCardLogs(visible, cardsByFront, previous: previous);
      final unchanged = added == 0 && words.length == _words.length;
      final keepSpelling =
          sameDay && _isSpelling && (_session?.current != null || unchanged);
      setState(() {
        _words = words;
        _loadedDay = day;
        _aiInfoByWord = {for (final i in aiInfos) i.word: i};
        if (_isToday) _stickingKeys = stickingKeys;
        if (!_isToday) _parked = Set.of(parked);
        if (keepSpelling) {
          // New words start in recall, after the current spelling round.
          if (!unchanged || _afterSpelling != null) {
            final next = restored ?? MaiMemoReviewSession(visible);
            _afterSpelling = next.isFinished ? null : next;
          }
        } else if (restored == null) {
          _startSession(visible);
        } else {
          _undoStack.clear();
          _afterSpelling = null;
          _session = restored;
          _mode = snapshot == null
              ? MaiMemoPracticeMode.recall
              : MaiMemoPracticeMode.fromCode(
                  savedSession!.practiceMode,
                  dictation: savedSession.dictation,
                );
          _sessionUpdatedAt = snapshot == null
              ? ''
              : (savedSession?.updatedAt ?? '');
          if (previous == null || current != restored.current?.parkKey) {
            _resetCardTransient();
          }
        }
        _loading = false;
        _refreshing = false;
        _error = null;
      });
      if (manual) {
        if (!keepSpelling) _saveSessionSnapshot();
        showFToast(
          context: context,
          alignment: FToastAlignment.topCenter,
          duration: const Duration(seconds: 2),
          title: Text('今日词表已更新，共 ${words.length} 个，新增 $added 个'),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _refreshing = false;
        if (!manual) _error = e;
      });
      if (manual) {
        showFToast(
          context: context,
          alignment: FToastAlignment.topCenter,
          title: const Text('刷新失败，已保留当前词表'),
          description: Text('$e'),
        );
      }
    }
    if (mounted) _prefetchNextAi();
    _syncEmptyRetry();
  }

  /// While the queue for today is still unpublished (the 墨墨 server
  /// returns an empty list until the app has initialized today),
  /// re-pull every minute so the words appear on their own once the
  /// user has opened the 墨墨 app — no manual tap needed. Runs only on
  /// a successful but empty load; failures keep the error retry.
  void _syncEmptyRetry() {
    final want = _isToday && _words.isEmpty && _error == null && !_loading;
    if (!want) {
      _emptyRetryTimer?.cancel();
      _emptyRetryTimer = null;
      return;
    }
    _emptyRetryTimer ??= Timer.periodic(const Duration(seconds: 60), (_) {
      if (mounted && _words.isEmpty && !_loading && !_refreshing) {
        unawaited(_load(refresh: true));
      }
    });
  }

  /// Today's planned 墨墨 queue (finished and unfinished), in 墨墨 order,
  /// de-duplicated by spelling. The due pool can exceed today's plan (the
  /// daily cap in 墨墨 settings, reported as progress `total`); only the
  /// first `total` words are today's plan and the overflow rolls to later
  /// days. Only an initial load falls back to the whole pool on a progress
  /// error. A refresh keeps the known list instead. The filter chips narrow
  /// the plan; 顽固词 live on the separate sticking source.
  Future<List<MaiMemoWordEntry>> _loadToday() async {
    var planTotal = 0;
    try {
      planTotal = (await widget.controller.maimemoClient.getStudyProgress(
        widget.controller.settings,
      )).total;
    } catch (_) {
      if (_words.isNotEmpty) rethrow;
      // No progress: fall back to the whole due pool below.
    }
    final items = await widget.controller.maimemoClient.getTodayItems(
      widget.controller.settings,
      limit: 1000,
      onlyUnfinished: false,
    );
    final sorted = [...items]..sort((a, b) => a.order.compareTo(b.order));
    final seen = <String>{};
    final entries = [
      for (final item in sorted)
        if (seen.add(item.spelling.trim().toLowerCase()))
          MaiMemoWordEntry(
            spelling: item.spelling,
            response: item.firstResponse,
            meta: _todayMeta(item),
            vocId: item.vocId,
            isNew: item.isNew,
            isFinished: item.isFinished,
          ),
    ];
    return (planTotal > 0 && entries.length > planTotal)
        ? entries.sublist(0, planTotal)
        : entries;
  }

  /// Muted status suffix for a today word: 新词 and/or 未完成.
  String _todayMeta(MaiMemoTodayItem item) =>
      [if (item.isNew) '新词', if (!item.isFinished) '未完成'].join(' · ');

  Future<List<MaiMemoWordEntry>> _loadSticking() async {
    final records = await widget.controller.repository
        .listMaiMemoStickingWords();
    return [
      for (final r in records)
        MaiMemoWordEntry(
          spelling: r.spelling,
          response: r.lastResponse,
          meta: '学习 ${r.studyCount} 次',
          vocId: r.vocId,
          studyCount: r.studyCount,
          nextStudyDate: r.nextStudyDate,
        ),
    ];
  }

  /// Starts a fresh round in [mode] (default 认记/recall — a new round
  /// always starts as recognition unless it is a consolidation round
  /// started from the summary via [_startConsolidation]).
  void _startSession(
    List<MaiMemoWordEntry> words, {
    MaiMemoPracticeMode mode = MaiMemoPracticeMode.recall,
    bool clearSaved = true,
  }) {
    _mode = mode;
    _undoStack.clear();
    _afterSpelling = null;
    _session = MaiMemoReviewSession(words);
    _sessionUpdatedAt = '';
    _resetCardTransient();
    if (clearSaved) {
      unawaited(
        widget.controller.repository
            .deleteMaiMemoSession(_isToday ? 'today' : 'sticking')
            .catchError((Object e) {
              debugPrint('[maimemo] session clear failed: $e');
            }),
      );
    }
  }

  MaiMemoReviewSession? _restorableSession(
    List<MaiMemoWordEntry> words,
    MaiMemoSessionSnapshot? snap,
  ) {
    if (snap == null) return null;
    if (_isToday && snap.dayKey != _studyDayKey()) return null;
    final byKey = <String, MaiMemoWordEntry>{
      for (final w in words) w.parkKey: w,
    };
    // Legacy snapshots (saved before session keys unified on parkKey) kept
    // finished/latest/repeats under lower-cased spellings; translate them.
    final parkKeyBySpelling = {
      for (final w in words) w.spelling.trim().toLowerCase(): w.parkKey,
    };
    String normKey(String k) =>
        byKey.containsKey(k) ? k : (parkKeyBySpelling[k] ?? k);
    final queueKeys = [for (final k in snap.queueKeys) normKey(k)];
    final finishedKeys = [for (final k in snap.finishedKeys) normKey(k)];
    final snapKeys = {...queueKeys, ...finishedKeys};
    // A recall snapshot covers the whole visible list exactly. A spelling
    // (consolidation) snapshot covers only its subset (the words this
    // round struggled with), so it just has to be a subset of the pulled
    // list — requiring equality made every consolidation resume as a
    // fresh recall round, i.e. 听写/中到英 restarted on every entry.
    final isSpellingSnap = MaiMemoPracticeMode.fromCode(
      snap.practiceMode,
      dictation: snap.dictation,
    ).isSpelling;
    final valid = isSpellingSnap
        ? snapKeys.isNotEmpty && snapKeys.every(byKey.containsKey)
        : snapKeys.length == byKey.length && snapKeys.containsAll(byKey.keys);
    if (!valid) {
      return null;
    }
    final queue = [
      for (final k in queueKeys)
        if (byKey[k] != null) byKey[k]!,
    ];
    final latest = <String, MaiMemoRating>{
      for (final e in snap.latestRatings.entries)
        if (byKey.containsKey(normKey(e.key)) &&
            MaiMemoRating.fromResponseCode(e.value) != null)
          normKey(e.key): MaiMemoRating.fromResponseCode(e.value)!,
    };
    final repeats = {
      for (final e in snap.repeats.entries)
        if (byKey.containsKey(normKey(e.key))) normKey(e.key): e.value,
    };
    final finished = {
      for (final k in finishedKeys)
        if (byKey.containsKey(k)) k,
    };
    return MaiMemoReviewSession.restored(
      queue,
      total: isSpellingSnap ? snapKeys.length : words.length,
      latest: latest,
      repeats: repeats,
      finished: finished,
    );
  }

  /// Visible words for a freshly loaded list + parked set (the _load-time
  /// twin of [_visibleWords], computed before state is assigned).
  List<MaiMemoWordEntry> _visibleFromLoaded(
    List<MaiMemoWordEntry> all,
    Set<String> parkedSet,
  ) {
    if (_isToday) {
      return [
        for (final w in all)
          if (_todayFilter == 0 ||
              (_todayFilter == 1 ? !w.isFinished : _isWeakWord(w)))
            w,
      ];
    }
    return [
      for (final w in all)
        if (_triage == 2
            ? parkedSet.contains(w.parkKey)
            : !parkedSet.contains(w.parkKey) &&
                  (_triage == 0 || _isWeakWord(w)))
          w,
    ];
  }

  /// Graduates visible words' cards left in a (re)learning step by a
  /// passing answer given today before [_recordPractice] graduated
  /// passing ratings directly: without this they resurface in card
  /// review minutes after the MaiMemo round that already finished them.
  /// Only today's last-logged passing answers on visible words are
  /// touched; stability/difficulty are kept, the due date becomes the
  /// plain FSRS interval from the last answer.
  Future<void> _graduateTodayLearningCards(
    List<MaiMemoWordEntry> visible,
    Map<String, StudyCard> cardsByFront,
  ) async {
    if (visible.isEmpty) return;
    final repo = widget.controller.repository;
    final settings = widget.controller.settings;
    final day = SrsDay.of(DateTime.now(), settings.srsDayStartHour);
    final scheduler = FsrsScheduler(FsrsConfig.fromSettings(settings));
    final plan = <int, CardSchedule>{};
    for (final w in visible) {
      final card = cardsByFront[studyCardFrontKey(w.spelling)];
      final s = card?.srs;
      if (card == null || s == null || s.stability == null) continue;
      if (s.state == CardSrsState.review) continue;
      if (card.reviewLogs.isEmpty) continue;
      final last = card.reviewLogs.last;
      if (last.rating != CardRating.good && last.rating != CardRating.easy) {
        continue;
      }
      if (!day.contains(last.reviewedAt.toLocal())) continue;
      final graduated = scheduler.rescheduled(
        CardSchedule(
          state: CardSrsState.review,
          step: null,
          stability: s.stability,
          difficulty: s.difficulty,
          due: s.due,
          lastReview: s.lastReview,
          reps: s.reps,
          lapses: s.lapses,
        ),
      );
      if (graduated != null) plan[card.id] = graduated;
    }
    if (plan.isEmpty) return;
    await repo.applyCardSchedules(plan);
    widget.controller.notifyCardsChanged();
  }

  /// Rebuilds today's round from card review logs when no usable snapshot
  /// exists (e.g. a legacy snapshot was discarded): words rated in LingoX
  /// today — MaiMemo practice and card review write the same shared card
  /// logs — count as already practiced today.
  MaiMemoReviewSession? _sessionFromCardLogs(
    List<MaiMemoWordEntry> visible,
    Map<String, StudyCard> cardsByFront, {
    MaiMemoReviewSession? previous,
  }) {
    if (visible.isEmpty) return null;
    final day = SrsDay.of(
      DateTime.now(),
      widget.controller.settings.srsDayStartHour,
    );
    final latest = <String, MaiMemoRating>{};
    final repeats = <String, int>{};
    final finished = <String>{};
    final queue = <MaiMemoWordEntry>[];
    final retained = <String>{};
    if (previous != null) {
      final byKey = {for (final w in visible) w.parkKey: w};
      for (final w in previous.queue) {
        final fresh = byKey[w.parkKey];
        if (fresh != null) queue.add(fresh);
      }
      finished.addAll(previous.finishedKeys.where(byKey.containsKey));
      retained.addAll(finished);
      retained.addAll(queue.map((w) => w.parkKey));
      latest.addEntries(
        previous.latestRatings.entries.where((e) => retained.contains(e.key)),
      );
      repeats.addEntries(
        previous.repeats.entries.where((e) => retained.contains(e.key)),
      );
    }
    try {
      for (final w in visible) {
        if (retained.contains(w.parkKey)) continue;
        final card = cardsByFront[studyCardFrontKey(w.spelling)];
        final logs = [
          for (final l in card?.reviewLogs ?? const <CardReviewLog>[])
            if (day.contains(l.reviewedAt)) l,
        ]..sort((a, b) => a.reviewedAt.compareTo(b.reviewedAt));
        if (logs.isEmpty) {
          queue.add(w);
          continue;
        }
        final rating = switch (logs.last.rating) {
          CardRating.again => MaiMemoRating.forget,
          CardRating.hard => MaiMemoRating.vague,
          CardRating.good => MaiMemoRating.familiar,
          CardRating.easy => MaiMemoRating.wellFamiliar,
        };
        latest[w.parkKey] = rating;
        if (rating.isWeak && logs.length <= rating.maxRepeats) {
          repeats[w.parkKey] = logs.length - 1;
          queue.add(w);
        } else {
          finished.add(w.parkKey);
          // Ever-weak marker: a word first rated again/hard today but
          // passed on a later attempt still counts as struggled-with this
          // round (its latest rating alone would hide that).
          if (logs.any(
            (l) => l.rating == CardRating.again || l.rating == CardRating.hard,
          )) {
            repeats[w.parkKey] = 1;
          }
        }
      }
    } catch (_) {
      return null;
    }
    if (latest.isEmpty && retained.isEmpty) return null;
    return MaiMemoReviewSession.restored(
      queue,
      total: visible.length,
      latest: latest,
      repeats: repeats,
      finished: finished,
    );
  }

  /// Today's study-day key (FSRS day boundary from settings).
  String _studyDayKey() => SrsDay.of(
    DateTime.now(),
    widget.controller.settings.srsDayStartHour,
  ).start.toIso8601String();

  /// Persists the current in-round session (cloud-synced) so an unfinished
  /// round resumes after an app restart or on another device.
  void _saveSessionSnapshot() {
    final session = _session;
    if (session == null) return;
    final stamp = DateTime.now().toUtc().toIso8601String();
    final snapshot = MaiMemoSessionSnapshot(
      source: _isToday ? 'today' : 'sticking',
      dayKey: _loadedDay,
      queueKeys: [for (final w in session.queue) w.parkKey],
      latestRatings: {
        for (final e in session.latestRatings.entries)
          e.key: e.value.responseCode,
      },
      repeats: session.repeats,
      finishedKeys: session.finishedKeys.toList(),
      total: session.total,
      dictation: _isSpelling,
      practiceMode: _mode.code,
      updatedAt: stamp,
    );
    _sessionUpdatedAt = stamp;
    unawaited(
      widget.controller.repository.saveMaiMemoSession(snapshot).catchError((
        Object e,
      ) {
        debugPrint('[maimemo] session save failed: $e');
      }),
    );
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

  /// Stored AI supplements for [word] (normalized for the card-back block).
  List<String> _supplementsFor(String word) => [
    for (final s in _aiInfoFor(word)?.supplements ?? const <String>[])
      if (s.trim().isNotEmpty) normalizeAiSupplementText(s),
  ];

  /// Card draft built from the stored AI info for a dictionary-miss word
  /// (first AI sense as meaning, AI examples), or null when no AI senses
  /// are stored. Shared by manual add and practice recording.
  WordCardDraft? _aiInfoDraft(
    String word, {
    String sourceLabel = '墨墨错词',
    List<String> tags = const [kMaiMemoMistakeTag],
  }) {
    final info = _aiInfoFor(word);
    final enrich = info?.enrich ?? const {};
    if (enrich.isEmpty) return null;
    String? firstMeaning;
    final senses = enrich['senses'];
    if (senses is List) {
      for (final s in senses) {
        if (s is Map && (s['meaning']?.toString().trim().isNotEmpty ?? false)) {
          firstMeaning = s['meaning'].toString().trim();
          break;
        }
      }
    }
    final examples = <WordCardExample>[];
    final rawExamples = enrich['examples'];
    if (rawExamples is List) {
      for (final e in rawExamples) {
        if (e is Map && (e['en']?.toString().trim().isNotEmpty ?? false)) {
          examples.add(
            WordCardExample(
              en: e['en'].toString().trim(),
              zh: e['zh']?.toString().trim() ?? '',
            ),
          );
        }
      }
    }
    final supplements = _supplementsFor(word);
    final draftTags = supplements.isEmpty || tags.contains(kAiSupplementTag)
        ? tags
        : [...tags, kAiSupplementTag];
    final base = buildWordCardDraft(
      front: word,
      fallbackMeaning: firstMeaning,
      examples: examples,
      source: 'maimemo',
      sourceLabel: sourceLabel,
      tags: draftTags,
    );
    if (supplements.isEmpty) return base;
    final block = ['AI 补充解释：', for (final s in supplements) '- $s'].join('\n');
    return WordCardDraft(
      front: base.front,
      back: base.back.trim().isEmpty ? block : '${base.back.trim()}\n\n$block',
      source: base.source,
      sourceLabel: base.sourceLabel,
      typingAnswer: base.typingAnswer,
      category: base.category,
      kind: base.kind,
      tags: base.tags,
      originApp: base.originApp,
      originTitle: base.originTitle,
      originUrl: base.originUrl,
      originContext: base.originContext,
      originalText: base.originalText,
      suggestionText: base.suggestionText,
    );
  }

  void _reveal() {
    if (_revealed || _session?.current == null) return;
    unawaited(
      Haptics.reveal(enabled: widget.controller.settings.reviewHaptics),
    );
    _spellFocusPending = false;
    setState(() => _revealed = true);
    // AI generation/prefetch warms up after the reveal frame paints, so
    // showing the answer never waits on their synchronous lookup/setup.
    final current = _session?.current;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (current != null) unawaited(_maybeAutoGenerateAi(current));
      _prefetchNextAi();
    });
  }

  /// The card-review rating a 墨墨 grade maps to (shared FSRS state and
  /// haptic pattern per grade).
  static CardRating _cardRatingOf(MaiMemoRating rating) => switch (rating) {
    MaiMemoRating.forget => CardRating.again,
    MaiMemoRating.vague => CardRating.hard,
    MaiMemoRating.familiar => CardRating.good,
    MaiMemoRating.wellFamiliar => CardRating.easy,
  };

  /// Rates the current word (only once its answer is showing) and advances
  /// the round; weak ratings requeue the word a few cards later. The rating
  /// also lands in the word's study card FSRS (see [_recordPractice]) and
  /// the round snapshot is persisted for resume.
  void _rate(MaiMemoRating rating) {
    if (_undoing) return;
    final session = _session;
    final rated = session?.current;
    if (rated == null) return;
    if (_isSpelling ? !_spellChecked : !_revealed) return;
    // Extra exposures already granted to this word in this round; the
    // recorded card rating drops one grade per two repeats (see
    // [_recordPractice]). Captured before [rate] advances the session.
    final repeats = session?.repeatsOfCurrent ?? 0;
    final mode = _mode;
    MaiMemoReviewSession? swappedAfterSpelling;
    unawaited(
      Haptics.answer(
        _cardRatingOf(rating),
        enabled: widget.controller.settings.reviewHaptics,
      ),
    );
    setState(() {
      session!.rate(rating);
      if (session.isFinished && _afterSpelling != null) {
        swappedAfterSpelling = _afterSpelling;
        _session = _afterSpelling;
        _afterSpelling = null;
        _mode = MaiMemoPracticeMode.recall;
      }
      _resetCardTransient();
    });
    // Recording, prefetch and the session snapshot run after the advance
    // frame paints (see [_enqueuePracticeAfterFrame]): the tap itself only
    // pays for the setState above.
    final recordFuture = _enqueuePracticeAfterFrame(
      () => _recordPractice(rated, rating, repeats: repeats),
    );
    unawaited(recordFuture);
    _undoStack.add(
      _MaiMemoUndoStep(
        session: session!,
        mode: mode,
        restoredAfterSpelling: swappedAfterSpelling,
        recordFuture: recordFuture,
      ),
    );
    if (_undoStack.length > _maxUndo) _undoStack.removeAt(0);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _prefetchNextAi();
      _saveSessionSnapshot();
    });
  }

  /// Reverts the last rating (session queue + shared card FSRS) and returns to
  /// that word unrevealed so the user can re-answer it.
  Future<void> _undo() async {
    if (_undoStack.isEmpty || _undoing) return;
    setState(() => _undoing = true);
    try {
      final step = _undoStack.removeLast();
      final recorded = await step.recordFuture;
      if (recorded != null) {
        await _enqueuePractice(() async {
          try {
            await widget.controller.repository.undoCardReview(
              recorded.cardId,
              previous: recorded.previousSchedule,
              logId: recorded.logId,
            );
            widget.controller.notifyCardsChanged();
          } catch (e) {
            debugPrint('[maimemo] practice undo failed: $e');
          }
        });
      }
      if (!mounted) return;
      setState(() {
        if (step.restoredAfterSpelling != null) {
          _afterSpelling = step.restoredAfterSpelling;
        }
        _session = step.session;
        _mode = step.mode;
        step.session.undo();
        _resetCardTransient();
        _undoing = false;
      });
      _saveSessionSnapshot();
    } finally {
      if (mounted && _undoing) {
        setState(() => _undoing = false);
      }
    }
  }

  /// Records one practice rating into the shared card FSRS: finds the
  /// word's card (front match), creating it labelled with the 墨墨背词
  /// source when missing, then advances its schedule with the mapped
  /// rating. On repeat appearances ([repeats] > 0 — the word came back
  /// because it was rated weak earlier this round) the recorded rating
  /// drops one grade per two repeats: recognising minutes later is
  /// short-term memory, not restored proficiency, so it must not fully
  /// re-earn the boost (保底忘记）. Passing ratings graduate the card straight
  /// to review (`graduatePassing`): the word was already scheduled by
  /// 墨墨 itself, so a minutes-long learning step would just resurface
  /// it in card review right after this round. The log is source-tagged
  /// so it does not count against the card-review daily budgets either.
  /// Fire-and-forget from [_rate]; failures only log.
  Future<_RecordedPractice?> _recordPractice(
    MaiMemoWordEntry word,
    MaiMemoRating rating, {
    int repeats = 0,
  }) async {
    try {
      final repo = widget.controller.repository;
      var card = await repo.findStudyCardByFront(word.spelling);
      if (card == null) {
        final dict = _dict ?? await _ensureDict();
        final lookup = dict.lookup(word.spelling);
        if (lookup != null) {
          card = await repo.findStudyCardByFront(lookup.entry.word);
        }
        if (card != null) {
          // Fall through to the schedule update below with the lemma card.
        } else {
          final supplements = _supplementsFor(word.spelling);
          final baseDraft = lookup != null
              ? buildWordCardDraft(
                  front: lookup.entry.word,
                  dict: lookup,
                  source: 'maimemo',
                  sourceLabel: kMaiMemoPracticeSourceLabel,
                  tags: [
                    kMaiMemoPracticeTag,
                    if (supplements.isNotEmpty) kAiSupplementTag,
                  ],
                )
              : _aiInfoDraft(
                  word.spelling,
                  sourceLabel: kMaiMemoPracticeSourceLabel,
                  tags: const [kMaiMemoPracticeTag],
                );
          if (baseDraft == null) return null;
          final WordCardDraft draft;
          if (lookup == null || supplements.isEmpty) {
            draft = baseDraft;
          } else {
            final block = [
              'AI 补充解释：',
              for (final s in supplements) '- $s',
            ].join('\n');
            draft = WordCardDraft(
              front: baseDraft.front,
              back: baseDraft.back.trim().isEmpty
                  ? block
                  : '${baseDraft.back.trim()}\n\n$block',
              source: baseDraft.source,
              sourceLabel: baseDraft.sourceLabel,
              typingAnswer: baseDraft.typingAnswer,
              category: baseDraft.category,
              kind: baseDraft.kind,
              tags: baseDraft.tags,
              originApp: baseDraft.originApp,
              originTitle: baseDraft.originTitle,
              originUrl: baseDraft.originUrl,
              originContext: baseDraft.originContext,
              originalText: baseDraft.originalText,
              suggestionText: baseDraft.suggestionText,
            );
          }
          await addWordCard(repo, draft);
          card = await repo.findStudyCardByFront(draft.front);
          if (card == null) return null;
        }
      }
      final previousSchedule = card.srs;
      final cardRating = CardRating.fromValue(
        (_cardRatingOf(rating).value - repeats ~/ 2).clamp(1, 4),
      );
      final now = DateTime.now();
      final logId =
          'rl_${now.microsecondsSinceEpoch}_${Random().nextInt(1 << 30)}';
      final result = FsrsScheduler(
        FsrsConfig.fromSettings(widget.controller.settings),
      ).review(previousSchedule, cardRating, now, graduatePassing: true);
      await repo.saveCardReview(
        card.id,
        schedule: result.schedule,
        log: CardReviewLog(
          id: logId,
          rating: cardRating,
          stateBefore: previousSchedule?.state ?? CardSrsState.newCard,
          reviewedAt: now.toUtc(),
          elapsedDays: result.elapsedDays,
          scheduledSeconds: result.interval.inSeconds,
          source: kCardReviewLogSourceMaiMemo,
        ),
      );
      widget.controller.notifyCardsChanged();
      return _RecordedPractice(card.id, previousSchedule, logId);
    } catch (e) {
      debugPrint('[maimemo] practice record failed: $e');
      return null;
    }
  }

  void _checkSpelling(MaiMemoWordEntry word) {
    if (_spellChecked) return;
    _spellFocusPending = false;
    final correct = spellingMatches(_spellCtrl.text, word.spelling);
    unawaited(
      Haptics.answer(
        correct ? CardRating.easy : CardRating.again,
        enabled: widget.controller.settings.reviewHaptics,
      ),
    );
    setState(() {
      _spellChecked = true;
      _spellCorrect = correct;
    });
  }

  static bool _canTakeFocus(BuildContext context) {
    final tickerOn = TickerMode.valuesOf(context).enabled;
    final route = ModalRoute.of(context);
    return tickerOn && (route == null || route.isCurrent);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    return _handleReviewKey(event)
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  /// Global fallback for review keys when primary focus is outside the
  /// review subtree (or nowhere — the spelling field was removed by
  /// checking, dropping focus): that is exactly the moment 1–4 rating
  /// keys must work. Only while this page is the visible, unobscured
  /// route (offstage tabs keep their ticker off), and only when the
  /// event would not reach [_onKey] anyway.
  bool _onGlobalKey(KeyEvent event) {
    if (!mounted || event is! KeyDownEvent) return false;
    if (_tab != 0 || !_canTakeFocus(context)) return false;
    var node = FocusManager.instance.primaryFocus;
    while (node != null) {
      if (node == _keyFocus) return false;
      node = node.parent;
    }
    return _handleReviewKey(event);
  }

  /// Shared key handling for [_onKey] and [_onGlobalKey]: 回车/空格 reveal
  /// （认记）, 回车 checks the spelling, 1–4 rate once the answer shows.
  /// Keys typed into the spelling field never reach here while it is
  /// focused (the editor handles them; Enter submits via onSubmit).
  bool _handleReviewKey(KeyDownEvent event) {
    if (_tab != 0) return false;
    final keys = HardwareKeyboard.instance;
    if ((keys.isControlPressed || keys.isMetaPressed) &&
        !keys.isShiftPressed &&
        !keys.isAltPressed &&
        event.logicalKey == LogicalKeyboardKey.keyZ) {
      if (!_spellFocus.hasFocus && _canUndo) {
        unawaited(_undo());
        return true;
      }
      return false;
    }
    if (keys.isControlPressed || keys.isMetaPressed || keys.isAltPressed) {
      return false;
    }
    final word = _session?.current;
    if (word == null) return false;
    final key = event.logicalKey;
    final isEnter =
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter;
    if (!_isSpelling) {
      if (!_revealed) {
        if (key == LogicalKeyboardKey.space || isEnter) {
          _reveal();
          return true;
        }
        return false;
      }
    } else if (!_spellChecked) {
      if (isEnter) {
        _checkSpelling(word);
        return true;
      }
      return false;
    }
    final rating = switch (key) {
      LogicalKeyboardKey.digit1 ||
      LogicalKeyboardKey.numpad1 => MaiMemoRating.forget,
      LogicalKeyboardKey.digit2 ||
      LogicalKeyboardKey.numpad2 => MaiMemoRating.vague,
      LogicalKeyboardKey.digit3 ||
      LogicalKeyboardKey.numpad3 => MaiMemoRating.familiar,
      LogicalKeyboardKey.digit4 ||
      LogicalKeyboardKey.numpad4 => MaiMemoRating.wellFamiliar,
      _ => null,
    };
    if (rating == null) return false;
    _rate(rating);
    return true;
  }

  /// Gives the spelling field focus once it is built, so every spelling
  /// question starts ready to type. Spelling is the whole task in this
  /// mode (unlike card review's optional typing), so this applies on
  /// touch layouts too; while the AI example is still generating the
  /// field is not built yet and the pending flag carries over.
  void _scheduleSpellFocus(BuildContext context) {
    if (!_spellFocusPending ||
        !_isSpelling ||
        _spellChecked ||
        _tab != 0 ||
        _session?.current == null) {
      return;
    }
    if (!_canTakeFocus(context)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_spellFocusPending ||
          !_isSpelling ||
          _spellChecked ||
          _tab != 0 ||
          _session?.current == null) {
        return;
      }
      if (!_canTakeFocus(context)) return;
      // Field not built yet (AI example still generating): keep pending.
      if (_spellFocus.context == null) return;
      _spellFocusPending = false;
      _spellFocus.requestFocus();
    });
  }

  /// 巩固训练： after a recognition round finishes, the two spelling modes
  /// become available on the words this round struggled with (ever-weak;
  /// the whole round when nothing was weak). Starting one locks the round
  /// to that mode — there is no mid-round mode switching.
  void _startConsolidation(MaiMemoPracticeMode mode) {
    final subset = _session?.everWeakWordsFrom(_visibleWords) ?? const [];
    final words = subset.isEmpty ? _visibleWords : subset;
    if (words.isEmpty) return;
    // No clearSaved: the snapshot save right below overwrites the recall
    // round's snapshot; deleting first would race the save.
    setState(() => _startSession(words, mode: mode, clearSaved: false));
    _saveSessionSnapshot();
  }

  void _restartAll() => setState(() => _startSession(_visibleWords));

  /// 练习设置弹层： currently the shared show-examples switch, also offered
  /// in the other practice modules' settings.
  Future<void> _openPracticeSettings() {
    return showLxSheet<void>(
      context,
      title: '练习设置',
      builder: (sheetContext) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final settings = widget.controller.settings;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FSwitch(
                label: const Text('单词/词组显示例句'),
                description: const Text('复习看题时展示全部例句（仅英文，不含翻译）'),
                value: settings.reviewShowExamples,
                onChange: (v) async {
                  await widget.controller.updateSettings(
                    settings.copyWith(reviewShowExamples: v),
                  );
                  if (ctx.mounted) setSheet(() {});
                  if (mounted) setState(() {});
                },
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final compact = LxScope.of(context).compact;
    final refreshButton = FButton(
      mainAxisSize: MainAxisSize.min,
      size: compact ? FButtonSizeVariant.sm : FButtonSizeVariant.md,
      variant: FButtonVariant.ghost,
      prefix: _refreshing
          ? const FCircularProgress(size: FCircularProgressSizeVariant.sm)
          : const Icon(FIcons.refreshCw, size: 16),
      onPress: _refreshing ? null : () => _load(refresh: true),
      child: Text(_refreshing ? '拉取中…' : '刷新词表'),
    );
    return PracticeModuleScaffold<int>(
      title: _isToday ? '墨墨单词' : '墨墨顽固词',
      onBack: widget.onBack,
      backTooltip: '返回英语练习',
      actions: [
        LxIconAction(
          icon: FIcons.slidersHorizontal,
          tooltip: '练习设置',
          onPress: _openPracticeSettings,
        ),
        if (_isToday && _words.isNotEmpty)
          // Compact uses the button's own height; a tight fixed height clips
          // the label (touch buttons are taller than desktop ones).
          compact ? refreshButton : SizedBox(height: 40, child: refreshButton),
      ],
      segments: const [LxSegment(0, '复习'), LxSegment(1, '列表')],
      value: _tab,
      onChanged: (v) => setState(() => _tab = v),
      maxWidth: compact
          ? _maimemoCompactListMaxWidth
          : _maimemoDesktopMaxWidth,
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
      // The 墨墨 server only publishes today's queue after the app has
      // synced today, so an empty list usually means "not opened yet"
      // rather than "nothing due" — offer a re-pull instead of a dead end.
      return LxEmptyState(
        icon: FIcons.bookOpenCheck,
        title: '今天没有要复习的词',
        message:
            '墨墨的今日计划在打开墨墨 App 同步后才会下发；若刚同步过，请重新拉取。'
            '需在墨墨 App 开启自动同步，且今天已打开过墨墨。',
        actionLabel: '重新拉取',
        onAction: (_loading || _refreshing) ? null : () => unawaited(_load()),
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
    final showKeys = !LxScope.of(context).compact;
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
                sublabel: showKeys ? '${rating.index + 1}' : null,
                tone: toneOf(rating),
                onPress: () => _rate(rating),
              ),
            ),
          ),
      ],
    );
  }

  /// Pinned bottom controls for the review tab: the reveal/check button
  /// before answering, then the compact AI actions above the rating row
  /// once the word is revealed. Fixed while the detail scrolls above it.
  Widget _reviewBottomBar(
    BuildContext context, {
    required MaiMemoWordEntry word,
    required DictLookup? lookup,
  }) {
    final compact = LxScope.of(context).compact;
    final lx = LxColors.of(context);
    final pad = compact ? 16.0 : 28.0;
    // While a spelling question's example is still being generated, the
    // check button waits with it (the question is posed only afterwards).
    final generating =
        _isSpelling &&
        !_spellChecked &&
        _spellingGenerating(word, _dictLookup(word.spelling));
    return Container(
      decoration: BoxDecoration(
        color: lx.canvas,
        border: Border(top: BorderSide(color: lx.border)),
      ),
      padding: EdgeInsets.fromLTRB(pad, 8, pad, 8),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: compact
                ? _maimemoCompactReviewMaxWidth
                : _maimemoDesktopMaxWidth,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!_isSpelling && !_revealed)
                SizedBox(
                  height: 48,
                  width: double.infinity,
                  child: FButton(
                    variant: FButtonVariant.outline,
                    onPress: _reveal,
                    child: Text(compact ? '显示释义' : '显示释义 (回车)'),
                  ),
                )
              else if (_isSpelling && !_spellChecked)
                SizedBox(
                  height: 48,
                  width: double.infinity,
                  child: FButton(
                    onPress: generating ? null : () => _checkSpelling(word),
                    child: Text(generating ? '正在生成例句…' : '核对拼写'),
                  ),
                )
              else ...[
                if (_dict != null || _dictFailed) ...[
                  AiWordActionRow(
                    compact: true,
                    busyKinds: _busyKindsFor(word.spelling),
                    onEnrich: () => _runAiEnrich(word.spelling, lookup),
                    onMnemonic: () => _runAiMnemonic(word.spelling, lookup),
                    onMnemonicLongPress: _showAiMnemonicPromptPicker,
                  ),
                  const SizedBox(height: 8),
                ],
                _ratingRow(),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// The blanked example clue under a spelling question: the English
  /// sentence with the target word replaced by blanks, plus its Chinese
  /// translation. Also shown (unblanked, inside the full detail) after
  /// answering; here it only clues, never reveals, the spelling.
  Widget _spellingExampleBlock(
    BuildContext context,
    ({String en, String zh}) example,
  ) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: lx.surfaceMuted,
        borderRadius: BorderRadius.circular(LxRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '例句',
            style: typography.sm.copyWith(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: lx.textMuted,
            ),
          ),
          const SizedBox(height: 4),
          LxSelectable(
            child: Text(
              example.en,
              style: typography.sm.copyWith(fontSize: 15, color: lx.text),
            ),
          ),
          if (example.zh.isNotEmpty) ...[
            const SizedBox(height: 4),
            LxSelectable(
              child: Text(
                example.zh,
                style: typography.sm.copyWith(
                  fontSize: 13,
                  color: lx.textMuted,
                ),
              ),
            ),
          ],
        ],
      ),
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

    Widget? bottomBar;
    final Widget content;
    if (finished && (session == null || session.total == 0)) {
      // A triage filter with nothing in it (e.g. no weak words left).
      content = LxCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '这个筛选下没有单词',
              textAlign: TextAlign.center,
              style: typography.sm.copyWith(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: lx.text,
              ),
            ),
            const SizedBox(height: LxSpace.md),
            SizedBox(
              height: 48,
              width: double.infinity,
              child: FButton(
                variant: FButtonVariant.outline,
                onPress: () => setState(() => _tab = 1),
                child: const Text('去列表看看'),
              ),
            ),
          ],
        ),
      );
    } else if (finished) {
      content = _buildSummary(context);
    } else {
      final answered = _isSpelling ? _spellChecked : _revealed;
      _scheduleAutoPlay(word, answered: answered);
      final lookup = answered ? _dictLookup(word.spelling) : null;
      // Spelling pre-check state: the clue lookup, the 中到英 prompt, and the
      // AI pre-generation gate (例句缺失时先 AI 完善再出题）. The ensure call is
      // scheduled post-frame — it is a no-op while the clue exists.
      final spellLookup = _isSpelling && !_spellChecked
          ? _dictLookup(word.spelling)
          : null;
      final generating =
          _isSpelling &&
          !_spellChecked &&
          _spellingGenerating(word, spellLookup);
      if (_isSpelling && !_spellChecked) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => unawaited(_ensureSpellingExample(word)),
        );
      }
      final example = _isSpelling && !_spellChecked
          ? _spellingExample(word.spelling, spellLookup)
          : null;
      final zhMeaning = _mode == MaiMemoPracticeMode.zhToEn && !_spellChecked
          ? _zhMeaning(word.spelling, spellLookup)
          : '';
      final promptText = !_isSpelling || _spellChecked
          ? word.spelling
          : _mode == MaiMemoPracticeMode.zhToEn
          ? (zhMeaning.isNotEmpty ? zhMeaning : '看中文，拼出这个词')
          : '听发音，拼出这个词';
      final promptIsInstruction =
          _isSpelling &&
          !_spellChecked &&
          (_mode == MaiMemoPracticeMode.dictation || zhMeaning.isEmpty);
      // Recall mode only: under the front while looking at the question,
      // every stored example (English only until the answer is shown; the
      // Chinese translation joins the same line after reveal), left-aligned,
      // with the word (and its inflected forms) highlighted inside each
      // sentence.
      final frontLookup = _isSpelling ? null : _dictLookup(word.spelling);
      final frontExamples = _isSpelling
          ? const <({String en, String zh})>[]
          : _frontExamples(word.spelling, frontLookup);
      final frontHighlightWords = exampleHighlightWords(word.spelling, [
        if (frontLookup != null) frontLookup.entry.word,
        ...?frontLookup?.entry.forms.values,
      ]);
      final frontExampleStyle = typography.sm.copyWith(
        fontSize: 14,
        height: 1.6,
        color: lx.textMuted,
      );
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '已完成 ${session!.completedDistinct} / ${session.total} · 还剩 ${session.remainingExposures} 次'
                  '${session.repeatsOfCurrent > 0 ? ' · 第 ${session.repeatsOfCurrent + 1} 次出现' : ''}',
                  style: typography.xs.copyWith(
                    fontSize: 11,
                    color: lx.textMuted,
                  ),
                ),
              ),
              LxIconAction(
                icon: FIcons.undo2,
                tooltip: '返回上一个',
                onPress: _canUndo ? () => unawaited(_undo()) : null,
              ),
            ],
          ),
          const SizedBox(height: LxSpace.sm),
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
                                promptText,
                                style: typography.sm.copyWith(
                                  fontSize: promptIsInstruction
                                      ? 18
                                      : (_mode == MaiMemoPracticeMode.zhToEn &&
                                                !_spellChecked
                                            ? 24
                                            : 30),
                                  fontWeight: FontWeight.w700,
                                  color: promptIsInstruction
                                      ? lx.textMuted
                                      : lx.text,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: LxSpace.sm),
                          LxSpeakButton(
                            text: word.spelling,
                            id: _speakId(word, answer: answered),
                          ),
                        ],
                      ),
                    ),
                    if (answered)
                      LxIconAction(
                        icon: FIcons.sparkles,
                        tooltip: 'AI 补充',
                        onPress: () => _openAiSupplement(word, lookup),
                      ),
                  ],
                ),
                const SizedBox(height: LxSpace.sm),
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
                if (frontExamples.isNotEmpty) ...[
                  const SizedBox(height: LxSpace.sm),
                  LxSelectable(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          '例句',
                          textAlign: TextAlign.left,
                          style: typography.sm.copyWith(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: lx.textMuted,
                          ),
                        ),
                        const SizedBox(height: 6),
                        for (final ex in frontExamples)
                          hoverEnglishText(
                            answered && ex.zh.isNotEmpty
                                ? '${ex.en} — ${ex.zh}'
                                : ex.en,
                            frontExampleStyle,
                            onAddWord: (w) => addWordFromPopup(
                              context,
                              widget.controller,
                              w,
                              sourceLabel: '墨墨背词',
                            ),
                            inCards: (w) =>
                                wordPopupInCards(widget.controller, w),
                            highlightedWords: frontHighlightWords,
                            highlightStyle: frontExampleStyle.copyWith(
                              color: lx.accent,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                if (_isSpelling && !_spellChecked) ...[
                  const SizedBox(height: LxSpace.sm),
                  if (generating)
                    Row(
                      children: [
                        const FCircularProgress(
                          size: FCircularProgressSizeVariant.sm,
                        ),
                        const SizedBox(width: LxSpace.sm),
                        Text(
                          '正在生成例句…',
                          style: typography.sm.copyWith(
                            fontSize: 13,
                            color: lx.textMuted,
                          ),
                        ),
                      ],
                    )
                  else if (example != null)
                    _spellingExampleBlock(context, example)
                  else if (_dict != null || _dictFailed)
                    Text(
                      '暂无例句',
                      style: typography.sm.copyWith(
                        fontSize: 13,
                        color: lx.textMuted,
                      ),
                    ),
                  if (!generating) ...[
                    const SizedBox(height: LxSpace.sm),
                    FTextField(
                      control: FTextFieldControl.managed(
                        controller: _spellCtrl,
                      ),
                      focusNode: _spellFocus,
                      label: const Text('拼写'),
                      hint: _mode == MaiMemoPracticeMode.zhToEn
                          ? '输入这个词的英文拼写'
                          : '输入听到的单词',
                      autocorrect: false,
                      enableSuggestions: false,
                      textCapitalization: TextCapitalization.none,
                      onSubmit: (_) => _checkSpelling(word),
                    ),
                  ],
                ],
                if (answered) ...[
                  const SizedBox(height: LxSpace.sm),
                  Container(height: 1, color: lx.border),
                  const SizedBox(height: LxSpace.sm),
                  if (_isSpelling) ...[
                    Text(
                      _spellCorrect
                          ? '拼写正确'
                          : '拼写不对，你写的是「${_spellCtrl.text.trim()}」',
                      style: typography.sm.copyWith(
                        fontSize: 13,
                        color: _spellCorrect ? lx.success : lx.danger,
                      ),
                    ),
                    const SizedBox(height: LxSpace.sm),
                  ],
                  if (_dict == null && !_dictFailed)
                    Text(
                      '正在加载词典…',
                      style: typography.sm.copyWith(
                        fontSize: 13,
                        color: lx.textMuted,
                      ),
                    )
                  else if (lookup == null)
                    _dictMissPanel(context, word, showActions: false)
                  else
                    DictEntryView(
                      lookup,
                      aiInfo: _displayAiInfoFor(word.spelling),
                      isSticking: _isStickingWord(word),
                      aiBusyKinds: _busyKindsFor(word.spelling),
                      showAiActions: false,
                      detailOrder: widget.controller.settings.wordDetailOrder,
                      hiddenBlocks:
                          widget.controller.settings.wordDetailHiddenBlocks,
                      onAiEnrich: () => _runAiEnrich(word.spelling, lookup),
                      onAiMnemonic: () => _runAiMnemonic(word.spelling, lookup),
                      onEditMnemonic: (i, t) =>
                          _editMnemonic(word.spelling, i, t),
                      onEditSupplement: (i, t) =>
                          _editSupplement(word.spelling, i, t),
                      onAddWord: (w) => addWordFromPopup(
                        context,
                        widget.controller,
                        w,
                        sourceLabel: '墨墨背词',
                      ),
                      inCards: (w) => wordPopupInCards(widget.controller, w),
                    ),
                ],
              ],
            ),
          ),
        ],
      );
      bottomBar = _reviewBottomBar(context, word: word, lookup: lookup);
    }

    _scheduleSpellFocus(context);
    return Focus(
      focusNode: _keyFocus,
      autofocus: true,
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
                  constraints: BoxConstraints(
                    maxWidth: compact
                        ? _maimemoCompactReviewMaxWidth
                        : _maimemoDesktopMaxWidth,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_isToday && (!finished || _todayFilter != 0)) ...[
                        _todayFilterBar(),
                        const SizedBox(height: LxSpace.sm),
                      ],
                      if (!finished && !_isToday) ...[
                        _triageBar(),
                        const SizedBox(height: LxSpace.sm),
                      ],
                      content,
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (bottomBar != null) bottomBar,
        ],
      ),
    );
  }

  Widget _buildSummary(BuildContext context) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final session = _session;
    // The counts above are by latest rating; consolidation uses the
    // ever-weak count so words first rated 忘记/模糊 (then passed minutes
    // later in the round) are not silently dropped from the result.
    final weak = session?.everWeakCount ?? 0;
    final consolidationCount = weak > 0 ? weak : _visibleWords.length;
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
                ? '本轮曾评为忘记/模糊的词共 $weak 个（即使后来改评认识也计入）。'
                : '本轮词都达到了认识以上，明天在卡片复习里再抽查一次即可。',
            textAlign: TextAlign.center,
            style: typography.sm.copyWith(fontSize: 13, color: lx.textMuted),
          ),
          const SizedBox(height: LxSpace.lg),
          // 巩固训练： spelling consolidation is offered only now that the
          // recognition round is done (it is not switchable mid-round).
          Text(
            '巩固训练',
            style: typography.sm.copyWith(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: lx.text,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            weak > 0
                ? '用拼写确认这 $consolidationCount 个词真的记住了'
                : '用拼写巩固本轮全部 $consolidationCount 个词',
            style: typography.sm.copyWith(fontSize: 13, color: lx.textMuted),
          ),
          const SizedBox(height: LxSpace.md),
          SizedBox(
            height: 48,
            width: double.infinity,
            child: FButton(
              onPress: () => _startConsolidation(MaiMemoPracticeMode.dictation),
              child: Text('听写巩固（$consolidationCount）'),
            ),
          ),
          const SizedBox(height: LxSpace.md),
          SizedBox(
            height: 48,
            width: double.infinity,
            child: FButton(
              variant: FButtonVariant.outline,
              onPress: () => _startConsolidation(MaiMemoPracticeMode.zhToEn),
              child: Text('中到英巩固（$consolidationCount）'),
            ),
          ),
          const SizedBox(height: LxSpace.md),
          SizedBox(
            height: 48,
            width: double.infinity,
            child: FButton(
              variant: FButtonVariant.outline,
              onPress: _restartAll,
              child: Text('重新认记全部（${_visibleWords.length}）'),
            ),
          ),
          if (_undoStack.isNotEmpty) ...[
            const SizedBox(height: LxSpace.md),
            SizedBox(
              height: 48,
              width: double.infinity,
              child: FButton(
                variant: FButtonVariant.outline,
                prefix: const Icon(FIcons.undo2, size: 16),
                onPress: _undoing ? null : () => unawaited(_undo()),
                child: const Text('返回上一个'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildList(BuildContext context) {
    final compact = LxScope.of(context).compact;
    final pad = compact ? 16.0 : 28.0;
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final visible = _sortedVisible;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: compact
              ? _maimemoCompactListMaxWidth
              : _maimemoDesktopMaxWidth,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(pad, 4, pad, LxSpace.sm),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '共 ${visible.length} 个',
                      style: typography.sm.copyWith(
                        fontSize: 13,
                        color: lx.textMuted,
                      ),
                    ),
                  ),
                  if (!_isToday)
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
            if (_isToday)
              Padding(
                padding: EdgeInsets.fromLTRB(pad, 0, pad, LxSpace.sm),
                child: _todayFilterBar(),
              ),
            if (!_isToday) ...[
              Padding(
                padding: EdgeInsets.fromLTRB(pad, 0, pad, LxSpace.sm),
                child: _triageBar(),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(pad, 0, pad, LxSpace.sm),
                child: LxChipBar(
                  children: [
                    LxChip(
                      label: '下次复习',
                      selected: _sortMode == 0,
                      onTap: () => setState(() => _sortMode = 0),
                    ),
                    LxChip(
                      label: '学习次数',
                      selected: _sortMode == 1,
                      onTap: () => setState(() => _sortMode = 1),
                    ),
                    LxChip(
                      label: '最近反馈',
                      selected: _sortMode == 2,
                      onTap: () => setState(() => _sortMode = 2),
                    ),
                  ],
                ),
              ),
            ],
            if (visible.isEmpty)
              Padding(
                padding: EdgeInsets.fromLTRB(pad, 24, pad, pad),
                child: Text(
                  _triage == 2 ? '停车场是空的。在列表里打开单词可以停放。' : '没有符合筛选的单词。',
                  textAlign: TextAlign.center,
                  style: typography.sm.copyWith(
                    fontSize: 13,
                    color: lx.textMuted,
                  ),
                ),
              )
            else
              Expanded(
                child: ListView.builder(
                  padding: EdgeInsets.fromLTRB(pad, 0, pad, pad),
                  itemCount: visible.length,
                  itemBuilder: (context, i) {
                    final word = visible[i];
                    final lookup = _dictLookup(word.spelling);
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
                                  color: _isParked(word)
                                      ? lx.textMuted
                                      : lx.text,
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
                                if (_isParked(word)) ...[
                                  Text(
                                    '停车场',
                                    style: typography.xs.copyWith(
                                      fontSize: 12,
                                      color: lx.textMuted,
                                    ),
                                  ),
                                  if (pill != null || word.meta.isNotEmpty)
                                    const SizedBox(height: 2),
                                ],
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
    VoidCallback? refreshSheet;
    await showLxSheet<void>(
      context,
      title: word.spelling,
      headerActions: [
        LxIconAction(
          icon: FIcons.sparkles,
          tooltip: 'AI 补充',
          onPress: () => _openAiSupplement(
            word,
            _dictLookup(word.spelling),
            onProgress: () {
              if (sheetOpen) refreshSheet?.call();
            },
          ),
        ),
      ],
      builder: (sheetContext) {
        var parking = false;
        return StatefulBuilder(
          builder: (ctx, setSheet) {
            refreshSheet = () => setSheet(() {});
            final lookup = _dictLookup(word.spelling);
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (lookup == null)
                  _dictMissPanel(
                    ctx,
                    word,
                    onEnrich: () => _runAiEnrich(
                      word.spelling,
                      null,
                      onProgress: () {
                        if (sheetOpen) setSheet(() {});
                      },
                    ),
                    onMnemonic: () => _runAiMnemonic(
                      word.spelling,
                      null,
                      onProgress: () {
                        if (sheetOpen) setSheet(() {});
                      },
                    ),
                  )
                else
                  DictEntryView(
                    lookup,
                    aiInfo: _displayAiInfoFor(word.spelling),
                    isSticking: _isStickingWord(word),
                    aiBusyKinds: _busyKindsFor(word.spelling),
                    detailOrder: widget.controller.settings.wordDetailOrder,
                    hiddenBlocks:
                        widget.controller.settings.wordDetailHiddenBlocks,
                    onEditMnemonic: (i, t) async {
                      await _editMnemonic(word.spelling, i, t);
                      if (sheetOpen) setSheet(() {});
                    },
                    onEditSupplement: (i, t) async {
                      await _editSupplement(word.spelling, i, t);
                      if (sheetOpen) setSheet(() {});
                    },
                    onAiEnrich: () => _runAiEnrich(
                      word.spelling,
                      lookup,
                      onProgress: () {
                        if (sheetOpen) setSheet(() {});
                      },
                    ),
                    onAiMnemonic: () => _runAiMnemonic(
                      word.spelling,
                      lookup,
                      onProgress: () {
                        if (sheetOpen) setSheet(() {});
                      },
                    ),
                    onAiMnemonicLongPress: _showAiMnemonicPromptPicker,
                    onAddWord: (w) => addWordFromPopup(
                      context,
                      widget.controller,
                      w,
                      sourceLabel: '墨墨背词',
                    ),
                    inCards: (w) => wordPopupInCards(widget.controller, w),
                  ),
                if (!_isToday) ...[
                  const SizedBox(height: LxSpace.md),
                  SizedBox(
                    height: 48,
                    width: double.infinity,
                    child: FButton(
                      variant: FButtonVariant.outline,
                      onPress: parking
                          ? null
                          : () async {
                              setSheet(() => parking = true);
                              final parked = !_isParked(word);
                              await _toggleParked(word);
                              if (!mounted || !sheetContext.mounted) return;
                              Navigator.of(sheetContext).pop();
                              showFToast(
                                context: context,
                                title: Text(parked ? '已停放这个词' : '已取消停放'),
                                description: Text(
                                  parked ? '已移入停车场，不再参与练习' : '已恢复参与练习',
                                ),
                              );
                            },
                      prefix: parking
                          ? const FCircularProgress(
                              size: FCircularProgressSizeVariant.sm,
                            )
                          : null,
                      child: Text(_isParked(word) ? '取消停放' : '停放这个词'),
                    ),
                  ),
                ],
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
