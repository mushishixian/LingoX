import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/cards/listening_card.dart';
import 'package:lingox/core/dictionary/offline_dictionary.dart';
import 'package:lingox/core/models/card_kind.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/services/anki_connect_client.dart';
import 'package:lingox/core/services/anki_sync_service.dart';
import 'package:lingox/core/services/tts_service.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/storage/listening_audio.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/selectable.dart';
import 'package:lingox/core/ui/speak_button.dart';
import 'package:lingox/core/ui/markdown_view.dart';
import 'package:lingox/core/srs/fsrs.dart';
import 'package:lingox/core/srs/card_familiarity.dart';
import 'package:lingox/features/cards/card_badges.dart';
import 'package:lingox/features/cards/card_details.dart';
import 'package:lingox/features/cards/card_editor_page.dart';
import 'package:lingox/features/cards/card_preview_page.dart';
import 'package:lingox/features/cards/maimemo_mistakes.dart';
import 'package:lingox/core/ui/tokens.dart';

const _sourceOptions = <(String, String)>[
  ('all', '全部来源'),
  ('chat', 'AI对话'),
  ('translation', '翻译练习'),
  ('query', 'AI查询'),
  ('capture', '划词翻译'),
  ('listening', '听力练习'),
  ('maimemo', '墨墨错词'),
  ('manual', '手动'),
];

const _syncOptions = <(String, String)>[
  ('all', '全部状态'),
  ('pending', '待同步'),
  ('synced', '已同步'),
  ('dirty', '待更新'),
];

const _sortOptions = <(String, String)>[
  ('created', '创建时间'),
  ('updated', '修改时间'),
  ('kind', '类型'),
];

/// Returns a copy of [cards] sorted by [sort], without mutating the input.
///
/// Ties keep the input order. Unparsable or empty times go last; times are
/// newest first. Unknown [sort] values fall back to created time.
@visibleForTesting
List<StudyCard> sortCards(List<StudyCard> cards, String sort) {
  int compareTimeDesc(String a, String b) {
    final da = DateTime.tryParse(a);
    final db = DateTime.tryParse(b);
    if (da == null && db == null) return 0;
    if (da == null) return 1;
    if (db == null) return -1;
    return db.compareTo(da);
  }

  int kindIndex(String kind) {
    final index = kCardKinds.indexOf(kind);
    return index == -1 ? kCardKinds.length : index;
  }

  final decorated = [
    for (var i = 0; i < cards.length; i++) (i, cards[i]),
  ];
  decorated.sort((x, y) {
    final int cmp;
    if (sort == 'kind') {
      cmp = kindIndex(x.$2.effectiveKind).compareTo(
        kindIndex(y.$2.effectiveKind),
      );
      if (cmp != 0) return cmp;
      final byCreated = compareTimeDesc(x.$2.createdAt, y.$2.createdAt);
      if (byCreated != 0) return byCreated;
    } else if (sort == 'updated') {
      cmp = compareTimeDesc(x.$2.updatedAt, y.$2.updatedAt);
      if (cmp != 0) return cmp;
    } else {
      cmp = compareTimeDesc(x.$2.createdAt, y.$2.createdAt);
      if (cmp != 0) return cmp;
    }
    return x.$1.compareTo(y.$1);
  });
  return [for (final entry in decorated) entry.$2];
}

class CardsPage extends StatefulWidget {
  final AppController controller;

  const CardsPage({super.key, required this.controller});

  @override
  State<CardsPage> createState() => _CardsPageState();
}

class _CardsPageState extends State<CardsPage> {
  final TextEditingController _searchCtrl = TextEditingController();

  List<StudyCard> _cards = [];
  String _sourceFilter =
      'all'; // 'all' | 'chat' | 'translation' | 'query' | 'capture' | 'manual'
  String _syncFilter = 'all'; // 'all' | 'pending' | 'synced' | 'dirty'
  String _kindFilter = 'all'; // 'all' | a kind from kCardKinds
  String _sort = 'created';
  CardFamiliarity? _familiarityFilter; // null = all (总卡片 tile)
  bool _loading = true;

  // 墨墨 batch add (only used when 墨墨 is configured).
  bool _addingToMaiMemo = false;

  // 墨墨 study-record status per word (lower-cased spelling -> record).
  Map<String, MaiMemoStudyRecord> _maimemoStatus = {};
  String _maimemoStatusKey = '';
  bool _maimemoStatusLoading = false;

  // Anki sync state (desktop only).
  int _pendingDeletions = 0;
  bool _syncing = false;
  String? _syncStage;
  int _syncDone = 0;
  int _syncTotal = 0;
  int _lastDataVersion = 0;
  int _lastCardsVersion = 0;
  int _lastTab = 0;
  bool _lastAnkiOn = false;
  bool _lastMaiMemoOn = false;

  @override
  void initState() {
    super.initState();
    _lastDataVersion = widget.controller.dataVersion;
    _lastCardsVersion = widget.controller.cardsVersion;
    _lastTab = widget.controller.currentTab;
    _lastAnkiOn = widget.controller.settings.ankiEnabled;
    _lastMaiMemoOn = widget.controller.settings.maimemoConfigured;
    widget.controller.addListener(_onControllerChanged);
    _loadCards();
  }

  void _onControllerChanged() {
    final tab = widget.controller.currentTab;
    final becameCards = tab == LxTabs.cards && _lastTab != LxTabs.cards;
    _lastTab = tab;
    if (becameCards) _loadCards();
    // Turning Anki on or off in settings changes what this page shows.
    final ankiOn = widget.controller.settings.ankiEnabled;
    if (ankiOn != _lastAnkiOn) {
      _lastAnkiOn = ankiOn;
      setState(() {});
    }
    // Saving a 墨墨 token in settings loads the 墨墨 tags right away.
    final maimemoOn = widget.controller.settings.maimemoConfigured;
    if (maimemoOn != _lastMaiMemoOn) {
      _lastMaiMemoOn = maimemoOn;
      if (maimemoOn) unawaited(_loadMaiMemoStatus());
    }
    final v = widget.controller.dataVersion;
    final cv = widget.controller.cardsVersion;
    if (v != _lastDataVersion || cv != _lastCardsVersion) {
      _lastDataVersion = v;
      _lastCardsVersion = cv;
      // Offstage (another tab is showing): reloading and rebuilding this
      // page now would tax that tab's frame — e.g. every 墨墨 rating, which
      // bumps the cards version. Becoming the cards tab reloads anyway.
      if (tab == LxTabs.cards) _loadCards();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadCards() async {
    final repo = widget.controller.repository;
    final list = await repo.listStudyCards();
    final tombstones = await repo.listPendingAnkiDeletions();
    if (!mounted) return;
    setState(() {
      _cards = list;
      _pendingDeletions = tombstones.length;
      _loading = false;
    });
    unawaited(_loadMaiMemoStatus());
  }

  /// Anki UI is shown only while the user has Anki turned on in settings.
  bool get _ankiOn => widget.controller.settings.ankiEnabled;

  int get _notSyncedCount =>
      _cards.where((c) => c.ankiSyncStatus != 'synced').length;

  Future<void> _syncToAnki() async {
    if (_syncing) return;
    setState(() {
      _syncing = true;
      _syncStage = null;
    });

    AnkiSyncReport? report;
    String? error;
    try {
      report = await widget.controller.ankiSync.sync(
        widget.controller.settings,
        onProgress: (stage, done, total) {
          if (!mounted) return;
          setState(() {
            _syncStage = stage;
            _syncDone = done;
            _syncTotal = total;
          });
        },
      );
    } on AnkiConnectException catch (e) {
      error = e.message;
    } catch (e) {
      error = '同步失败：$e';
    }

    if (!mounted) return;
    setState(() => _syncing = false);
    await _loadCards();
    if (!mounted) return;

    if (report == null) {
      _showSyncError(error ?? '同步失败');
    } else if (report.ok) {
      showFToast(
        context: context,
        icon: const Icon(FIcons.check),
        title: const Text('已同步到 Anki'),
        description: Text(report.summary),
      );
    } else {
      // The results sheet already shows the summary and each failure.
      _showSyncResults(report);
    }
  }

  void _showSyncError(String message) {
    showFToast(
      context: context,
      variant: FToastVariant.destructive,
      title: const Text('无法同步到 Anki'),
      description: Text(message),
      suffixBuilder: (toastContext, entry) => FButton(
        size: FButtonSizeVariant.xs,
        variant: FButtonVariant.outline,
        mainAxisSize: MainAxisSize.min,
        onPress: () {
          entry.dismiss();
          widget.controller.setTab(LxTabs.settings);
        },
        child: const Text('去设置'),
      ),
    );
  }

  Future<void> _showSyncResults(AnkiSyncReport report) {
    return showLxSheet<void>(
      context,
      title: '同步结果',
      builder: (sheetContext) {
        final lx = LxColors.of(sheetContext);
        final typography = sheetContext.theme.typography;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              report.summary,
              style: typography.sm.copyWith(fontSize: 13, color: lx.textMuted),
            ),
            const SizedBox(height: 12),
            for (final failure in report.failures) ...[
              LxCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      failure.card,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: typography.sm.copyWith(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        height: 1.4,
                        color: lx.text,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      failure.error,
                      style: typography.sm.copyWith(
                        fontSize: 13,
                        height: 1.5,
                        color: lx.danger,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
            ],
          ],
        );
      },
    );
  }

  /// Returns true to delete from Anki too, false to keep the note, null to cancel.
  Future<bool?> _confirmDelete(StudyCard card) {
    return showLxSheet<bool>(
      context,
      title: '删除卡片',
      builder: (sheetContext) {
        final lx = LxColors.of(sheetContext);
        final typography = sheetContext.theme.typography;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              card.front,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: typography.sm.copyWith(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                height: 1.4,
                color: lx.text,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Anki #${card.ankiNoteId}',
              style: typography.xs.copyWith(color: lx.textSubtle),
            ),
            const SizedBox(height: 16),
            FButton(
              onPress: () => Navigator.of(sheetContext).pop(true),
              child: const Text('同时从 Anki 删除'),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 12),
              child: Text(
                '下次同步时生效',
                textAlign: TextAlign.center,
                style: typography.xs.copyWith(color: lx.textSubtle),
              ),
            ),
            FButton(
              variant: FButtonVariant.outline,
              onPress: () => Navigator.of(sheetContext).pop(false),
              child: const Text('仅删除 LingoX 中的卡片'),
            ),
            const SizedBox(height: 8),
            FButton(
              variant: FButtonVariant.ghost,
              onPress: () => Navigator.of(sheetContext).pop(),
              child: const Text('取消'),
            ),
          ],
        );
      },
    );
  }

  static final RegExp _englishLike = RegExp(r"^[A-Za-z][A-Za-z'\- ]{0,40}$");
  static final RegExp _leadingTag = RegExp(r'^【[^】]*】\s*');

  static bool _looksEnglish(String text) {
    final t = text.trim();
    if (!_englishLike.hasMatch(t)) return false;
    return t.split(RegExp(r'\s+')).length <= 4;
  }

  String? _englishWordOf(StudyCard c) {
    final original = c.originalText.trim();
    if (_looksEnglish(original)) return original;
    final front = c.front.replaceFirst(_leadingTag, '').trim();
    return _looksEnglish(front) ? front : null;
  }

  /// English words/phrases among the filtered cards, de-duplicated
  /// case-insensitively in card order.
  List<String> get _maimemoCandidates {
    final seen = <String>{};
    final words = <String>[];
    for (final c in _filteredCards) {
      final word = _englishWordOf(c);
      if (word == null) continue;
      if (seen.add(word.toLowerCase())) words.add(word);
    }
    return words;
  }

  Future<void> _loadMaiMemoStatus() async {
    if (!widget.controller.settings.maimemoConfigured ||
        _maimemoStatusLoading) {
      return;
    }
    final seen = <String>{};
    final words = <String>[];
    for (final c in _cards) {
      final word = _englishWordOf(c);
      if (word == null) continue;
      if (seen.add(word.toLowerCase())) words.add(word);
    }
    final key = ([for (final w in words) w.toLowerCase()]..sort()).join('\n');
    if (key == _maimemoStatusKey) return;
    _maimemoStatusLoading = true;
    try {
      final result = await widget.controller.maimemoClient
          .studyRecordsBySpellings(widget.controller.settings, words);
      if (!mounted) return;
      setState(() {
        _maimemoStatus = result;
        _maimemoStatusKey = key;
      });
    } catch (e) {
      debugPrint('读取墨墨学习状态失败: $e');
    } finally {
      _maimemoStatusLoading = false;
    }
  }

  void _openMaiMemoBatchSheet() {
    final words = _maimemoCandidates;
    if (words.isEmpty) {
      showFToast(
        context: context,
        title: const Text('当前筛选的卡片中没有可加入的英文单词'),
      );
      return;
    }
    showLxSheet<void>(
      context,
      title: '加入墨墨学习计划',
      builder: (sheetContext) {
        var advance = false;
        var running = false;
        return StatefulBuilder(
          builder: (sheetBuilderContext, setSheetState) {
            final lx = LxColors.of(sheetBuilderContext);
            final typography = sheetBuilderContext.theme.typography;
            Future<void> run() async {
              setSheetState(() => running = true);
              setState(() => _addingToMaiMemo = true);
              AddWordsReport? report;
              Object? error;
              try {
                report = await widget.controller.maimemoClient
                    .addWordsBySpelling(
                      widget.controller.settings,
                      words,
                      advance: advance,
                    );
              } catch (e) {
                error = e;
              }
              if (!mounted) return;
              setState(() => _addingToMaiMemo = false);
              if (sheetContext.mounted) Navigator.of(sheetContext).pop();
              if (!mounted) return;
              if (report == null) {
                showFToast(
                  context: context,
                  variant: FToastVariant.destructive,
                  title: const Text('加入墨墨失败'),
                  description: Text('$error'),
                );
                return;
              }
              final base = report.added < report.found
                  ? '已在计划中或单词上限不足'
                  : '找到 ${report.found} 个';
              final notFound = report.notFound.isEmpty
                  ? null
                  : '未找到: ${report.notFound.take(10).join(', ')}${report.notFound.length > 10 ? '…' : ''}';
              showFToast(
                context: context,
                icon: const Icon(FIcons.check),
                title: Text('已加入 ${report.added} 个单词'),
                description: Text(
                  [base, ?notFound].join(' · '),
                ),
              );
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '将 ${words.length} 个英文单词加入墨墨学习计划',
                  style: typography.sm.copyWith(
                    fontSize: 14,
                    color: lx.textMuted,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final w in words.take(20))
                      FBadge(variant: FBadgeVariant.outline, child: Text(w)),
                    if (words.length > 20)
                      Text(
                        '… 等 ${words.length} 个',
                        style: typography.xs.copyWith(color: lx.textSubtle),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                FSwitch(
                  label: const Text('同时提前复习'),
                  value: advance,
                  onChange: (v) => setSheetState(() => advance = v),
                ),
                const SizedBox(height: 16),
                FButton(
                  onPress: running ? null : run,
                  prefix: running
                      ? const FCircularProgress(
                          size: FCircularProgressSizeVariant.sm,
                        )
                      : const Icon(FIcons.bookOpen, size: 15),
                  child: Text(running ? '加入中…' : '加入 ${words.length} 个单词'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _openMaiMemoMistakesSheet() {
    showLxSheet<void>(
      context,
      title: '墨墨今日错词',
      builder: (sheetContext) {
        var loading = true;
        var running = false;
        var fetchStarted = false;
        String? error;
        var mistakes = <MaiMemoTodayItem>[];
        var checked = <String>{};
        var existingKeys = <String>{};
        return StatefulBuilder(
          builder: (sheetBuilderContext, setSheetState) {
            final lx = LxColors.of(sheetBuilderContext);
            final typography = sheetBuilderContext.theme.typography;

            Future<void> load() async {
              try {
                final items = await widget.controller.maimemoClient
                    .getTodayItems(
                      widget.controller.settings,
                      limit: 1000,
                      onlyUnfinished: false,
                    );
                final result = maimemoMistakes(items);
                final keys = {
                  for (final c in _cards) studyCardFrontKey(c.front),
                };
                if (!sheetContext.mounted) return;
                setSheetState(() {
                  mistakes = result;
                  existingKeys = keys;
                  checked = {
                    for (final m in result)
                      if (!keys.contains(studyCardFrontKey(m.spelling)))
                        m.spelling,
                  };
                  loading = false;
                });
              } catch (e) {
                if (!sheetContext.mounted) return;
                setSheetState(() {
                  error = '$e';
                  loading = false;
                });
              }
            }

            Future<void> run() async {
              if (running || checked.isEmpty) return;
              final checkedWords = [
                for (final m in mistakes)
                  if (checked.contains(m.spelling)) m.spelling,
              ];
              setSheetState(() => running = true);
              ({int added, int skipped, List<String> notFound})? result;
              Object? addError;
              try {
                final dict = await OfflineDictionary.instance();
                result = await addMaiMemoMistakeCards(
                  widget.controller.repository,
                  dict,
                  checkedWords,
                );
              } catch (e) {
                addError = e;
              }
              if (!mounted) return;
              if (result == null) {
                if (sheetContext.mounted) Navigator.of(sheetContext).pop();
                if (!mounted) return;
                showFToast(
                  context: context,
                  variant: FToastVariant.destructive,
                  title: const Text('加入失败'),
                  description: Text('$addError'),
                );
                return;
              }
              widget.controller.notifyCardsChanged();
              if (sheetContext.mounted) Navigator.of(sheetContext).pop();
              unawaited(_loadCards());
              if (!mounted) return;
              final r = result;
              final parts = <String>[
                if (r.skipped > 0) '跳过 ${r.skipped} 张已存在',
                if (r.notFound.isNotEmpty)
                  '词典未收录：${r.notFound.take(10).join(', ')}',
              ];
              showFToast(
                context: context,
                icon: const Icon(FIcons.check),
                title: Text('已加入 ${r.added} 张卡片'),
                description: parts.isEmpty ? null : Text(parts.join('，')),
              );
            }

            if (!fetchStarted) {
              fetchStarted = true;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                unawaited(load());
              });
            }

            final forgetCount = mistakes
                .where((m) => m.firstResponse == 'FORGET')
                .length;
            final vagueCount = mistakes
                .where((m) => m.firstResponse == 'VAGUE')
                .length;

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (loading) ...[
                  const SizedBox(height: 24),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const FCircularProgress(
                        size: FCircularProgressSizeVariant.sm,
                      ),
                      const SizedBox(width: 12),
                      Text(
                        '正在读取墨墨今日学习…',
                        style: typography.sm.copyWith(
                          fontSize: 14,
                          color: lx.textMuted,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                ] else if (error != null) ...[
                  Text(
                    error ?? '',
                    style: typography.sm.copyWith(
                      fontSize: 13,
                      color: lx.danger,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '需在墨墨 App 开启自动同步，且今天已打开过墨墨',
                    style: typography.sm.copyWith(
                      fontSize: 13,
                      color: lx.textMuted,
                    ),
                  ),
                ] else if (mistakes.isEmpty) ...[
                  Text(
                    '今天还没有忘记或模糊的单词。',
                    style: typography.sm.copyWith(
                      fontSize: 14,
                      color: lx.textMuted,
                    ),
                  ),
                ] else ...[
                  Text(
                    '忘记 $forgetCount · 模糊 $vagueCount',
                    style: typography.sm.copyWith(
                      fontSize: 13,
                      color: lx.textMuted,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final m in mistakes)
                    Container(
                      constraints: const BoxConstraints(minHeight: 44),
                      child: Row(
                        children: [
                          FCheckbox(
                            value: checked.contains(m.spelling),
                            enabled:
                                !existingKeys.contains(
                                  studyCardFrontKey(m.spelling),
                                ) &&
                                !running,
                            onChange: (v) => setSheetState(
                              () => v
                                  ? checked.add(m.spelling)
                                  : checked.remove(m.spelling),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              m.spelling,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: typography.sm.copyWith(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: lx.text,
                              ),
                            ),
                          ),
                          Text(
                            maimemoResponseLabel(m.firstResponse) ?? '',
                            style: typography.xs.copyWith(
                              fontSize: 12,
                              color: m.firstResponse == 'FORGET'
                                  ? lx.danger
                                  : lx.warning,
                            ),
                          ),
                          if (existingKeys.contains(
                            studyCardFrontKey(m.spelling),
                          )) ...[
                            const SizedBox(width: 8),
                            Text(
                              '已在卡片',
                              style: typography.xs.copyWith(
                                fontSize: 12,
                                color: lx.textMuted,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  const SizedBox(height: 12),
                  FButton(
                    onPress: running || checked.isEmpty ? null : run,
                    prefix: running
                        ? const FCircularProgress(
                            size: FCircularProgressSizeVariant.sm,
                          )
                        : null,
                    child: Text(
                      running ? '加入中…' : '加入卡片（${checked.length}）',
                    ),
                  ),
                ],
              ],
            );
          },
        );
      },
    );
  }

  List<StudyCard> get _filteredCards {
    final q = _searchCtrl.text.trim().toLowerCase();
    return sortCards(_cards.where((c) {
      if (_sourceFilter != 'all' && c.source != _sourceFilter) return false;
      if (_ankiOn && _syncFilter != 'all' && c.ankiSyncStatus != _syncFilter) {
        return false;
      }
      if (_kindFilter != 'all' && c.effectiveKind != _kindFilter) return false;
      if (_familiarityFilter != null &&
          cardFamiliarity(c) != _familiarityFilter) {
        return false;
      }
      if (q.isEmpty) return true;
      return c.front.toLowerCase().contains(q) ||
          c.back.toLowerCase().contains(q) ||
          c.originalText.toLowerCase().contains(q) ||
          c.suggestionText.toLowerCase().contains(q) ||
          (_ankiOn && (c.ankiNoteId?.toString().contains(q) ?? false));
    }).toList(), _sort);
  }

  Future<void> _copyAnkiTsv() async {
    final rows = _filteredCards;
    if (rows.isEmpty) {
      showFToast(context: context, title: const Text('当前没有可导出的卡片'));
      return;
    }
    String clean(String s) =>
        markdownToAnkiHtml(s).replaceAll('\t', ' ').replaceAll('\n', '<br>');
    final tsv = rows
        .map((c) => '${clean(c.front)}\t${clean(c.back)}\t${c.tags.join(' ')}')
        .join('\n');
    await Clipboard.setData(ClipboardData(text: tsv));
    if (!mounted) return;
    showFToast(
      context: context,
      title: Text('已复制 ${rows.length} 张卡片（Anki TSV 格式）'),
      description: const Text('可直接粘贴到文件并导入 Anki'),
    );
  }

  /// Opens the full-screen Markdown card editor; the list reloads through
  /// `notifyCardsChanged`, which the editor calls after saving.
  Future<void> _showCardEditor({StudyCard? existing}) async {
    await openCardEditor(
      context,
      controller: widget.controller,
      existing: existing,
    );
  }

  Future<void> _previewCard(StudyCard card) {
    return openCardPreview(context, controller: widget.controller, card: card);
  }

  String _sourceText(String source) => switch (source) {
    'chat' => 'AI对话',
    'translation' => '翻译练习',
    'query' => 'AI查询',
    'capture' || 'doubleClick' => '划词翻译',
    'listening' => '听力练习',
    'maimemo' => '墨墨错词',
    _ => '手动',
  };

  /// Kind chips: 全部类型 plus only the kinds that some card has.
  List<(String, String)> get _kindOptions => [
    ('all', '全部类型'),
    for (final k in kCardKinds)
      if (_kindCount(k) > 0) (k, cardKindLabel(k)),
  ];

  int _kindCount(String key) => key == 'all'
      ? _cards.length
      : _cards.where((c) => c.effectiveKind == key).length;

  int get _activeFilterCount =>
      (_sourceFilter != 'all' ? 1 : 0) +
      (_kindFilter != 'all' ? 1 : 0) +
      (_ankiOn && _syncFilter != 'all' ? 1 : 0) +
      (_familiarityFilter != null ? 1 : 0);

  int _familiarityCount(CardFamiliarity g) =>
      _cards.where((c) => cardFamiliarity(c) == g).length;

  int _sourceCount(String key) => key == 'all'
      ? _cards.length
      : _cards.where((c) => c.source == key).length;

  int _syncCount(String key) => key == 'all'
      ? _cards.length
      : _cards.where((c) => c.ankiSyncStatus == key).length;

  void _clearFilters() {
    setState(() {
      _sourceFilter = 'all';
      _kindFilter = 'all';
      _syncFilter = 'all';
      _familiarityFilter = null;
      _searchCtrl.clear();
    });
  }

  /// Confirms deleting a card that is not linked to Anki.
  Future<bool?> _confirmPlainDelete(StudyCard card) {
    return showLxSheet<bool>(
      context,
      title: '删除卡片？',
      builder: (sheetContext) {
        final lx = LxColors.of(sheetContext);
        final typography = sheetContext.theme.typography;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              card.front,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: typography.sm.copyWith(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                height: 1.4,
                color: lx.text,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '删除后无法恢复（复习记录也会删除）。',
              style: typography.xs.copyWith(color: lx.textSubtle),
            ),
            const SizedBox(height: 16),
            FButton(
              variant: FButtonVariant.destructive,
              onPress: () => Navigator.of(sheetContext).pop(true),
              child: const Text('删除'),
            ),
            const SizedBox(height: 8),
            FButton(
              variant: FButtonVariant.ghost,
              onPress: () => Navigator.of(sheetContext).pop(),
              child: const Text('取消'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _deleteCard(StudyCard card) async {
    var deleteInAnki = true;
    if (_ankiOn &&
        card.ankiNoteId != null &&
        AnkiConnectClient.isSupportedPlatform) {
      final choice = await _confirmDelete(card);
      if (choice == null) return;
      deleteInAnki = choice;
    } else {
      final confirmed = await _confirmPlainDelete(card);
      if (confirmed != true) return;
    }
    if (isListeningCard(card)) {
      await deleteListeningAudio(listeningAudioFileName(card));
    }
    await widget.controller.repository.deleteStudyCard(
      card.id,
      deleteInAnki: deleteInAnki,
    );
    await _loadCards();
  }

  /// Puts a suspended card back into the review queue.
  Future<void> _unsuspendCard(StudyCard card) async {
    await widget.controller.repository.updateStudyCard(
      card.copyWith(suspended: false),
    );
    widget.controller.notifyCardsChanged();
    await _loadCards();
  }

  Future<void> _openFilterSheet() {
    return showLxSheet<void>(
      context,
      title: '筛选',
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          void update(VoidCallback change) {
            setState(change);
            setSheetState(() {});
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const LxSectionTitle('类型'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _filterChips(
                  _kindOptions,
                  selected: _kindFilter,
                  countOf: _kindCount,
                  onPick: (v) => update(() => _kindFilter = v),
                ),
              ),
              const SizedBox(height: 16),
              const LxSectionTitle('来源'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _filterChips(
                  _sourceOptions,
                  selected: _sourceFilter,
                  countOf: _sourceCount,
                  onPick: (v) => update(() => _sourceFilter = v),
                ),
              ),
              if (_ankiOn) ...[
                const SizedBox(height: 16),
                const LxSectionTitle('同步状态'),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _filterChips(
                    _syncOptions,
                    selected: _syncFilter,
                    countOf: _syncCount,
                    onPick: (v) => update(() => _syncFilter = v),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              const LxSectionTitle('排序'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (value, label) in _sortOptions)
                    LxChip(
                      label: label,
                      selected: _sort == value,
                      onTap: () => update(() => _sort = value),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: FButton(
                  variant: FButtonVariant.ghost,
                  onPress: _activeFilterCount == 0
                      ? null
                      : () => update(() {
                          _sourceFilter = 'all';
                          _kindFilter = 'all';
                          _syncFilter = 'all';
                          _familiarityFilter = null;
                        }),
                  child: const Text('重置'),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  List<Widget> _filterChips(
    List<(String, String)> options, {
    required String selected,
    required int Function(String) countOf,
    required ValueChanged<String> onPick,
  }) => [
    for (final (value, label) in options)
      LxChip(
        label: label,
        count: countOf(value),
        selected: selected == value,
        onTap: () => onPick(value),
      ),
  ];

  Widget _buildSearchField() {
    return FTextField(
      control: FTextFieldControl.managed(
        controller: _searchCtrl,
        onChange: (_) => setState(() {}),
      ),
      hint: _ankiOn ? '搜索问题、答案或 Anki ID...' : '搜索问题或答案...',
      prefixBuilder: (context, style, variants) => FTextField.prefixIconBuilder(
        context,
        style,
        variants,
        const Icon(FIcons.search),
      ),
    );
  }

  String get _syncProgressText {
    final stage = _syncStage;
    if (stage == null) return '同步中…';
    return '同步中 · $stage $_syncDone/$_syncTotal';
  }

  @override
  Widget build(BuildContext context) {
    final compact = LxScope.of(context).compact;
    final anki = _ankiOn && AnkiConnectClient.isSupportedPlatform;
    final pendingCount = _syncCount('pending');
    final tombstones = anki ? _pendingDeletions : 0;
    final syncBadge = _notSyncedCount + tombstones;

    final String subtitle;
    if (!_ankiOn) {
      subtitle = '共 ${_cards.length} 张';
    } else if (!anki) {
      subtitle = '共 ${_cards.length} 张 · 待同步 $pendingCount';
    } else if (_syncing) {
      subtitle = _syncProgressText;
    } else {
      // Same meaning as the 待同步 stat tile; edits and deletions listed apart.
      final dirtyCount = _syncCount('dirty');
      subtitle =
          '共 ${_cards.length} 张 · 待同步 $pendingCount'
          '${dirtyCount > 0 ? ' · 待更新 $dirtyCount' : ''}'
          '${tombstones > 0 ? ' · 待删除 $tombstones' : ''}';
    }

    final Widget? syncAction = !anki
        ? null
        : compact
        ? (_syncing
              ? const SizedBox(
                  width: 40,
                  height: 40,
                  child: Center(
                    child: FCircularProgress(
                      size: FCircularProgressSizeVariant.sm,
                    ),
                  ),
                )
              : LxIconAction(
                  icon: FIcons.refreshCw,
                  tooltip: '同步到 Anki',
                  badge: syncBadge > 0 ? '$syncBadge' : null,
                  onPress: _syncToAnki,
                ))
        // Outline like its neighbours (a filled button reads visually larger
        // in this row); the accent icon keeps it findable.
        : FButton(
            variant: FButtonVariant.outline,
            mainAxisSize: MainAxisSize.min,
            prefix: _syncing
                ? const FCircularProgress(size: FCircularProgressSizeVariant.sm)
                : Icon(
                    FIcons.refreshCw,
                    size: 14,
                    color: LxColors.of(context).accent,
                  ),
            onPress: _syncing ? null : _syncToAnki,
            child: const Text('同步到 Anki'),
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LxPageHeader(
          title: '卡片整理',
          subtitle: subtitle,
          actions: compact
              ? [
                  ?syncAction,
                  if (widget.controller.settings.maimemoConfigured)
                    LxIconAction(
                      icon: FIcons.bookOpen,
                      tooltip: '加入墨墨',
                      onPress: _addingToMaiMemo
                          ? null
                          : _openMaiMemoBatchSheet,
                    ),
                  if (widget.controller.settings.maimemoConfigured)
                    LxIconAction(
                      icon: FIcons.circleAlert,
                      tooltip: '墨墨今日错词',
                      onPress: _openMaiMemoMistakesSheet,
                    ),
                  if (_ankiOn)
                    LxIconAction(
                      icon: FIcons.copy,
                      tooltip: '复制 Anki TSV',
                      onPress: _copyAnkiTsv,
                    ),
                  LxIconAction(
                    icon: FIcons.plus,
                    tooltip: '新建卡片',
                    filled: true,
                    onPress: () => _showCardEditor(),
                  ),
                ]
              : [
                  if (_ankiOn)
                    FButton(
                      variant: FButtonVariant.outline,
                      mainAxisSize: MainAxisSize.min,
                      prefix: const Icon(FIcons.copy, size: 14),
                      onPress: _copyAnkiTsv,
                      child: const Text('复制 Anki TSV'),
                    ),
                  ?syncAction,
                  if (widget.controller.settings.maimemoConfigured)
                    FButton(
                      variant: FButtonVariant.outline,
                      mainAxisSize: MainAxisSize.min,
                      prefix: const Icon(FIcons.bookOpen, size: 14),
                      onPress: _addingToMaiMemo
                          ? null
                          : _openMaiMemoBatchSheet,
                      child: const Text('加入墨墨'),
                    ),
                  if (widget.controller.settings.maimemoConfigured)
                    FButton(
                      variant: FButtonVariant.outline,
                      mainAxisSize: MainAxisSize.min,
                      prefix: const Icon(FIcons.circleAlert, size: 14),
                      onPress: _openMaiMemoMistakesSheet,
                      child: const Text('墨墨今日错词'),
                    ),
                  FButton(
                    variant: anki
                        ? FButtonVariant.outline
                        : FButtonVariant.primary,
                    mainAxisSize: MainAxisSize.min,
                    prefix: const Icon(FIcons.plus, size: 14),
                    onPress: () => _showCardEditor(),
                    child: const Text('新建卡片'),
                  ),
                ],
        ),
        Expanded(
          child: _loading
              ? const Center(child: FCircularProgress())
              : LayoutBuilder(
                  builder: (context, constraints) => _buildBody(
                    context,
                    compact: compact,
                    width: constraints.maxWidth,
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildBody(
    BuildContext context, {
    required bool compact,
    required double width,
  }) {
    final pad = compact ? 16.0 : 28.0;
    final gap = compact ? 12.0 : 16.0;
    final columns = !compact && width >= 1100 ? 2 : 1;
    final visible = _filteredCards;

    final Widget list;
    if (_cards.isEmpty) {
      list = SliverFillRemaining(
        hasScrollBody: false,
        child: LxEmptyState(
          icon: FIcons.bookOpen,
          title: '还没有卡片',
          message: _ankiOn
              ? '在「AI对话」「英语练习 → 翻译练习」或「AI查询」纠错后点击「收入卡片」，即可在此统一整理并同步到 Anki。'
              : '在「AI对话」「英语练习 → 翻译练习」或「AI查询」纠错后点击「收入卡片」，即可在此统一整理。',
          actionLabel: '新建卡片',
          onAction: () => _showCardEditor(),
        ),
      );
    } else if (visible.isEmpty) {
      list = SliverFillRemaining(
        hasScrollBody: false,
        child: LxEmptyState(
          icon: FIcons.searchX,
          title: '没有匹配的卡片',
          actionLabel: '清除筛选',
          onAction: _clearFilters,
        ),
      );
    } else {
      list = SliverPadding(
        padding: EdgeInsets.fromLTRB(pad, 0, pad, pad),
        sliver: SliverList.builder(
          itemCount: (visible.length + columns - 1) ~/ columns,
          itemBuilder: (context, row) => _buildGridRow(
            context,
            visible,
            start: row * columns,
            columns: columns,
            gap: gap,
            compact: compact,
          ),
        ),
      );
    }

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1100),
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(pad, 4, pad, gap),
              sliver: SliverToBoxAdapter(
                child: _buildToolbar(context, compact: compact),
              ),
            ),
            list,
          ],
        ),
      ),
    );
  }

  Widget _buildGridRow(
    BuildContext context,
    List<StudyCard> cards, {
    required int start,
    required int columns,
    required double gap,
    required bool compact,
  }) {
    final children = <Widget>[];
    for (var c = 0; c < columns; c++) {
      final index = start + c;
      if (c > 0) children.add(SizedBox(width: gap));
      children.add(
        Expanded(
          child: index < cards.length
              ? _buildCardItem(context, cards[index], compact: compact)
              : const SizedBox.shrink(),
        ),
      );
    }
    return Padding(
      padding: EdgeInsets.only(bottom: gap),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }

  Widget _buildToolbar(BuildContext context, {required bool compact}) {
    final lx = LxColors.of(context);
    final pendingCount = _syncCount('pending');
    final syncedCount = _syncCount('synced');
    final stats = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LxStatRow(
          tiles: [
            LxStatTile(
              label: '总卡片',
              value: '${_cards.length}',
              selected: _familiarityFilter == null,
              onTap: () => setState(() => _familiarityFilter = null),
            ),
            for (final g in CardFamiliarity.values)
              LxStatTile(
                label: g.labelZh,
                value: '${_familiarityCount(g)}',
                tone: switch (g) {
                  CardFamiliarity.unfamiliar => lx.danger,
                  CardFamiliarity.learning => lx.accent,
                  CardFamiliarity.mastered => lx.success,
                },
                selected: _familiarityFilter == g,
                onTap: () => setState(
                  () => _familiarityFilter = _familiarityFilter == g ? null : g,
                ),
              ),
          ],
        ),
        if (_ankiOn) ...[
          const SizedBox(height: 8),
          LxStatRow(
            tiles: [
              LxStatTile(
                label: '待同步',
                value: '$pendingCount',
                dense: true,
                tone: pendingCount > 0 ? lx.warning : null,
                selected: _syncFilter == 'pending',
                onTap: () => setState(
                  () => _syncFilter = _syncFilter == 'pending' ? 'all' : 'pending',
                ),
              ),
              LxStatTile(
                label: '已同步',
                value: '$syncedCount',
                dense: true,
                tone: lx.success,
                selected: _syncFilter == 'synced',
                onTap: () => setState(
                  () => _syncFilter = _syncFilter == 'synced' ? 'all' : 'synced',
                ),
              ),
            ],
          ),
        ],
      ],
    );

    if (compact) {
      final count = _activeFilterCount;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          stats,
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: _buildSearchField()),
              const SizedBox(width: 8),
              LxIconAction(
                icon: FIcons.listFilter,
                tooltip: '筛选',
                active: count > 0,
                badge: count > 0 ? '$count' : null,
                onPress: _openFilterSheet,
              ),
            ],
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        stats,
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(width: 320, child: _buildSearchField()),
            LxChipBar(
              children: _filterChips(
                _kindOptions,
                selected: _kindFilter,
                countOf: _kindCount,
                onPick: (v) => setState(() => _kindFilter = v),
              ),
            ),
            LxChipBar(
              children: _filterChips(
                _sourceOptions,
                selected: _sourceFilter,
                countOf: _sourceCount,
                onPick: (v) => setState(() => _sourceFilter = v),
              ),
            ),
            Text(
              '排序',
              style: context.theme.typography.xs.copyWith(color: lx.textSubtle),
            ),
            LxChipBar(
              children: [
                for (final (value, label) in _sortOptions)
                  LxChip(
                    label: label,
                    selected: _sort == value,
                    onTap: () => setState(() => _sort = value),
                  ),
              ],
            ),
            if (_ankiOn) ...[
              Container(width: 1, height: 20, color: lx.border),
              LxChipBar(
                children: _filterChips(
                  _syncOptions,
                  selected: _syncFilter,
                  countOf: _syncCount,
                  onPick: (v) => setState(() => _syncFilter = v),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }

  Widget _buildCardItem(
    BuildContext context,
    StudyCard card, {
    required bool compact,
  }) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final createdLabel = formatCardDetailTime(card.createdAt);
    // Word/phrase cards surface their first marked example (see
    // [markedCardExamples]); the back preview alone often truncates it away.
    final kind = card.effectiveKind;
    final example =
        (kind == 'word' || kind == 'phrase')
        ? markedCardExamples(card.back).firstOrNull
        : null;

    final (
      String syncLabel,
      Color syncFg,
      Color syncBg,
    ) = !AnkiConnectClient.isSupportedPlatform
        ? ('未同步 Anki', lx.warning, lx.warningSoft)
        : switch (card.ankiSyncStatus) {
            'synced' => (
              'Anki #${card.ankiNoteId ?? '-'}',
              lx.success,
              lx.successSoft,
            ),
            'dirty' => ('待更新', lx.warning, lx.warningSoft),
            _ => ('未同步', lx.textMuted, lx.surfaceMuted),
          };

    final englishWord = _englishWordOf(card);
    final maimemoRecord = englishWord == null
        ? null
        : _maimemoStatus[englishWord.toLowerCase()];
    final maimemoResponseLabelText = maimemoRecord == null
        ? null
        : maimemoResponseLabel(maimemoRecord.lastResponse);
    final maimemoDate = maimemoRecord?.nextStudyDate == null
        ? null
        : DateTime.tryParse(maimemoRecord!.nextStudyDate!)?.toLocal();
    final maimemoTagLabel = maimemoRecord == null
        ? null
        : '墨墨'
              '${maimemoResponseLabelText == null ? '' : ' · $maimemoResponseLabelText'}'
              '${maimemoDate == null ? '' : ' · ${maimemoDate.month.toString().padLeft(2, '0')}-${maimemoDate.day.toString().padLeft(2, '0')}'}';
    final (Color maimemoFg, Color maimemoBg) = switch (
      maimemoRecord?.lastResponse
    ) {
      'FORGET' => (lx.danger, lx.dangerSoft),
      'VAGUE' => (lx.warning, lx.warningSoft),
      'FAMILIAR' || 'WELL_FAMILIAR' => (lx.success, lx.successSoft),
      _ => (lx.textMuted, lx.surfaceMuted),
    };

    return LxCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // The card text can be selected and copied; the action row below
          // stays outside the selection.
          LxSelectable(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    CardKindBadge(kind: card.effectiveKind),
                    const SizedBox(width: 6),
                    cardFamiliarityBadgeFor(card),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        card.category.labelZh,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: typography.xs.copyWith(
                          color: lx.textSubtle,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  markdownToPlainText(card.front),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: typography.sm.copyWith(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    height: 1.4,
                    color: lx.text,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  markdownToPlainText(card.back),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: typography.sm.copyWith(
                    fontSize: 13,
                    height: 1.5,
                    color: lx.textMuted,
                  ),
                ),
                if (example != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    '例：$example',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: typography.sm.copyWith(
                      fontSize: 13,
                      height: 1.5,
                      color: lx.textMuted,
                    ),
                  ),
                ],
                if (card.originalText.isNotEmpty ||
                    card.suggestionText.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  _buildCorrection(context, card),
                ],
                if (card.typingAnswer != null) ...[
                  const SizedBox(height: 8),
                  _Tag(
                    label: '拼写：${card.typingAnswer}',
                    fg: lx.textMuted,
                    bg: const Color(0x00000000),
                    border: lx.border,
                  ),
                ],
                if (createdLabel.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    '创建 $createdLabel',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: typography.xs.copyWith(color: lx.textSubtle),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    _Tag(
                      label: _sourceText(card.source),
                      fg: card.source == 'listening' ? lx.accent : lx.textMuted,
                      bg: card.source == 'listening'
                          ? lx.accentSoft
                          : lx.surfaceMuted,
                    ),
                    if (card.tags.contains(kAiSupplementTag)) ...[
                      const SizedBox(width: 6),
                      Flexible(
                        child: _Tag(
                          label: 'AI补充',
                          fg: lx.accent,
                          bg: lx.accentSoft,
                        ),
                      ),
                    ],
                    if (maimemoTagLabel != null) ...[
                      const SizedBox(width: 6),
                      Flexible(
                        child: _Tag(
                          label: maimemoTagLabel,
                          fg: maimemoFg,
                          bg: maimemoBg,
                        ),
                      ),
                    ],
                    const SizedBox(width: 6),
                    _buildSrsTag(context, card),
                    if (card.suspended) ...[
                      const SizedBox(width: 6),
                      _Tag(label: '暂停', fg: lx.warning, bg: lx.warningSoft),
                    ],
                    if (_ankiOn) ...[
                      const SizedBox(width: 6),
                      Flexible(
                        child: _Tag(label: syncLabel, fg: syncFg, bg: syncBg),
                      ),
                    ],
                  ],
                ),
              ),
              LxSpeakButton(
                text: _listSpeech(card),
                id: 'card-list:${card.id}',
              ),
              LxIconAction(
                icon: FIcons.eye,
                tooltip: '预览',
                onPress: () => _previewCard(card),
              ),
              LxIconAction(
                icon: FIcons.pencil,
                tooltip: '编辑',
                onPress: () => _showCardEditor(existing: card),
              ),
              if (card.suspended)
                LxIconAction(
                  icon: FIcons.play,
                  tooltip: '恢复',
                  onPress: () => _unsuspendCard(card),
                ),
              LxIconAction(
                icon: FIcons.trash2,
                tooltip: '删除',
                onPress: () => _deleteCard(card),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// English for the row speaker: the spelling answer, else the back's
  /// English, else the front's. Empty when the card has no English.
  static String _listSpeech(StudyCard card) {
    final typed = (card.typingAnswer ?? '').trim();
    if (typed.isNotEmpty) return typed;
    return TtsService.englishForSpeech(card.back) ??
        TtsService.englishForSpeech(card.front) ??
        '';
  }

  /// Review status pill: new / learning / due / next review date.
  Widget _buildSrsTag(BuildContext context, StudyCard card) {
    final lx = LxColors.of(context);
    final s = card.srs;
    final now = DateTime.now().toUtc();
    final (String label, Color fg, Color bg) = switch (s) {
      null => ('新卡片', lx.accent, lx.accentSoft),
      _ when s.state != CardSrsState.review => (
        CardSrsState.labelZh(s.state),
        lx.warning,
        lx.warningSoft,
      ),
      _ when !s.due.isAfter(now) => ('待复习', lx.success, lx.successSoft),
      _ => (
        '${formatSrsInterval(s.due.difference(now))}后复习',
        lx.textMuted,
        lx.surfaceMuted,
      ),
    };
    return _Tag(label: label, fg: fg, bg: bg);
  }

  Widget _buildCorrection(BuildContext context, StudyCard card) {
    final lx = LxColors.of(context);
    final typography = context.theme.typography;
    final hasBoth =
        card.originalText.isNotEmpty && card.suggestionText.isNotEmpty;
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (card.originalText.isNotEmpty)
          Text(
            card.originalText,
            style: typography.sm.copyWith(
              fontSize: 13,
              decoration: TextDecoration.lineThrough,
              color: lx.textMuted,
            ),
          ),
        if (hasBoth) Icon(FIcons.arrowRight, size: 12, color: lx.textSubtle),
        if (card.suggestionText.isNotEmpty)
          Text(
            card.suggestionText,
            style: typography.sm.copyWith(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: lx.success,
            ),
          ),
      ],
    );
  }
}

/// Small pill label used for source, sync status and spelling hints.
class _Tag extends StatelessWidget {
  final String label;
  final Color fg;
  final Color bg;
  final Color? border;

  const _Tag({
    required this.label,
    required this.fg,
    required this.bg,
    this.border,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 24,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(LxRadius.pill),
        border: border == null ? null : Border.all(color: border!),
      ),
      // Center(widthFactor: 1) keeps the tag as wide as its label.
      child: Center(
        widthFactor: 1,
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: context.theme.typography.xs.copyWith(
            fontWeight: FontWeight.w600,
            color: fg,
          ),
        ),
      ),
    );
  }
}
