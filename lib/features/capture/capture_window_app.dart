// The localization delegates are deprecated in the material package but are
// what lingox/app/app.dart uses too.
// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/crash/crash_data_dir.dart';
import 'package:lingox/core/crash/crash_reporter.dart';
import 'package:lingox/core/dictionary/offline_dictionary.dart';
import 'package:lingox/core/models/ai_word_info.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/platform/capture_popup_channel.dart';
import 'package:lingox/core/services/tts_service.dart';
import 'package:lingox/core/services/ai_client.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/glass.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/features/capture/capture_card.dart';
import 'package:lingox/features/ai_query/query_popup.dart';
import 'package:lingox/features/capture/capture_popup.dart';

/// Entry point of the 划词翻译 popup window's Flutter engine
/// (`captureWindowMain` in lib/main.dart).
///
/// It is a separate engine and isolate: it must never touch the repository or
/// write the kv store. Settings arrive as JSON with every show.
Future<void> runCaptureWindowApp() async {
  final crash = CrashReporter.instance;
  crash.installErrorHandlers();
  WidgetsFlutterBinding.ensureInitialized();
  unawaited(
    crash.configure(
      enabled: true,
      dataDirectory: crashDataDirectory(),
    ),
  );
  // Load the dictionary in the background so the first lookup is instant.
  unawaited(OfflineDictionary.instance());
  runApp(
    CaptureWindowApp(
      shows: CapturePopupChannel.shows,
      hidden: CapturePopupChannel.hidden,
      aiClient: AiClient(),
      onReady: () => unawaited(CapturePopupChannel.ready()),
      onClose: () => unawaited(CapturePopupChannel.close()),
      onSaveCard: (draft) =>
          CapturePopupChannel.saveCard(jsonEncode(draft.toJson())),
      onWordInCards: (word) async =>
          await CapturePopupChannel.findCard(word.trim()) != null,
      onFindCard: CapturePopupChannel.findCard,
      onLoadAiInfo: CapturePopupChannel.loadAiInfo,
      onSaveAiInfo: CapturePopupChannel.saveAiInfo,
      onSaveQuery: CapturePopupChannel.saveQuery,
      onOpenInQuery: (text, recordId) =>
          unawaited(CapturePopupChannel.openInQuery(text, recordId: recordId)),
      onPinChanged: (pinned) =>
          unawaited(CapturePopupChannel.setPinned(pinned)),
      onDragStart: () => unawaited(CapturePopupChannel.startDrag()),
    ),
  );
  await CapturePopupChannel.attach();
}

/// The popup window's app: a bare MaterialApp with the [CapturePopup] (mode
/// 'translate') or the [QueryPopup] (mode 'query') as its home. Each show
/// mounts a fresh popup (new key), so no state or stale text survives from an
/// earlier show. Nothing is animated: no page transitions and no theme lerp,
/// because the theme is re-provided with each session.
class CaptureWindowApp extends StatefulWidget {
  const CaptureWindowApp({
    super.key,
    required this.shows,
    required this.hidden,
    required this.aiClient,
    required this.onReady,
    required this.onClose,
    required this.onSaveCard,
    this.onWordInCards,
    this.onFindCard,
    this.onLoadAiInfo,
    this.onSaveAiInfo,
    this.onSaveQuery,
    this.onOpenInQuery,
    this.onPinChanged,
    this.onDragStart,
    this.dictionary,
  });

  final Stream<CapturePopupShow> shows;
  final Stream<void> hidden;
  final AiClient aiClient;

  /// Called after the frame that shows the latest [shows] event was rendered.
  final VoidCallback onReady;
  final VoidCallback onClose;
  final Future<void> Function(CaptureCardDraft draft) onSaveCard;

  /// Word-popup 已加入 check (see [CapturePopup.onWordInCards]).
  final Future<bool> Function(String word)? onWordInCards;

  /// Looks up a saved card by front (see [CapturePopup.onFindCard]).
  final Future<CaptureSavedCard?> Function(String front)? onFindCard;

  /// Loads/saves stored AI info via the main engine (see [CapturePopup]).
  final Future<AiWordInfo?> Function(String word)? onLoadAiInfo;
  final Future<void> Function(AiWordInfo info, AiInfoKind kind)? onSaveAiInfo;

  /// Saves an AI query record (JSON) in the main engine; returns its id.
  final Future<int?> Function(String recordJson)? onSaveQuery;

  /// 深入查询 / 在主窗口查看. [recordId] is set only in query mode, when the
  /// record was saved. Null hides the button.
  final void Function(String text, int? recordId)? onOpenInQuery;
  final ValueChanged<bool>? onPinChanged;
  final VoidCallback? onDragStart;

  /// Offline dictionary for both popups; null uses the shared instance.
  final Future<OfflineDictionary>? dictionary;

  @override
  State<CaptureWindowApp> createState() => _CaptureWindowAppState();
}

class _CaptureWindowAppState extends State<CaptureWindowApp> {
  StreamSubscription<CapturePopupShow>? _showsSub;
  StreamSubscription<void>? _hiddenSub;

  AppSettings _settings = const AppSettings();
  int _session = 0;

  /// 'translate' or 'query' of the latest show.
  String _mode = 'translate';

  /// The popup's initial text; null while hidden (an empty box is shown).
  String? _text;

  /// The sentence [_text] came from ('' when it did not come from one).
  String _context = '';

  @override
  void initState() {
    super.initState();
    _showsSub = widget.shows.listen(_onShow);
    _hiddenSub = widget.hidden.listen((_) => _onHidden());
  }

  @override
  void dispose() {
    _showsSub?.cancel();
    _hiddenSub?.cancel();
    super.dispose();
  }

  void _onShow(CapturePopupShow show) {
    if (!mounted) return;
    final settings = _parseSettings(show.settingsJson);
    CrashReporter.instance.updateConfig(
      enabled: settings.crashReportingEnabled,
      secrets: crashSecretsFromSettings(settings),
    );
    CrashReporter.instance.addBreadcrumb('capture', 'popup shown');
    TtsService.instance.configure(settings);
    setState(() {
      _settings = settings;
      _session++;
      _text = show.text;
      _context = show.context;
      _mode = show.mode == 'query' ? 'query' : 'translate';
    });
    // The new popup is rendered by the next frame; only then may native
    // place the window.
    WidgetsBinding.instance.endOfFrame.then((_) {
      if (mounted) widget.onReady();
    });
  }

  void _onHidden() {
    if (!mounted) return;
    setState(() => _text = null);
  }

  static AppSettings _parseSettings(String json) {
    try {
      return AppSettings.fromJson(jsonDecode(json) as Map<String, dynamic>);
    } catch (_) {
      return const AppSettings();
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = _settings;
    final fontFamily = lingoFontFamily(settings);
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        fontFamily: fontFamily,
        fontFamilyFallback: lingoCjkFallback,
      ),
      darkTheme: ThemeData(
        brightness: Brightness.dark,
        fontFamily: fontFamily,
        fontFamilyFallback: lingoCjkFallback,
      ),
      localizationsDelegates: const [
        ...FLocalizations.localizationsDelegates,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: FLocalizations.supportedLocales,
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        final scale = settings.uiScale.clamp(0.65, 1.35);
        // Desktop theme, as in the main window. The key makes each session
        // build a new FTheme, so forui's implicit theme lerp never runs on show.
        final theme = buildLingoTheme(
          settings,
          MediaQuery.platformBrightnessOf(context),
          touch: false,
        );
        return MediaQuery(
          data: mq.copyWith(textScaler: TextScaler.linear(scale)),
          child: FTheme(
            key: ValueKey(_session),
            data: theme,
            child: DefaultTextStyle.merge(
              style: TextStyle(
                fontFamily: fontFamily,
                fontFamilyFallback: lingoCjkFallback,
              ),
              child: FToaster(
                child: LxScope(
                  glass: isGlassMode(settings),
                  compact: false,
                  accent: settings.themeColor,
                  child: child!,
                ),
              ),
            ),
          ),
        );
      },
      home: Builder(builder: _buildHome),
    );
  }

  Widget _buildHome(BuildContext context) {
    final text = _text;
    return ColoredBox(
      color: LxColors.of(context).canvas,
      child: text == null
          ? const SizedBox.expand()
          : _mode == 'query'
          ? QueryPopup(
              key: ValueKey(_session),
              settings: _settings,
              aiClient: widget.aiClient,
              initialText: text,
              autoSubmit: text.trim().isNotEmpty,
              onClose: widget.onClose,
              onSaveCard: widget.onSaveCard,
              onWordInCards: widget.onWordInCards,
              onSaveQuery: widget.onSaveQuery,
              onOpenInQuery: widget.onOpenInQuery,
              onPinChanged: widget.onPinChanged,
              onDragStart: widget.onDragStart,
              dictionary: widget.dictionary,
            )
          : CapturePopup(
              key: ValueKey(_session),
              settings: _settings,
              aiClient: widget.aiClient,
              initialText: text,
              initialContext: _context,
              onClose: widget.onClose,
              onSaveCard: widget.onSaveCard,
              onWordInCards: widget.onWordInCards,
              onFindCard: widget.onFindCard,
              onLoadAiInfo: widget.onLoadAiInfo,
              onSaveAiInfo: widget.onSaveAiInfo,
              onOpenInQuery: _translateOpenInQuery,
              onPinChanged: widget.onPinChanged,
              onDragStart: widget.onDragStart,
              dictionary: widget.dictionary,
            ),
    );
  }

  /// 深入查询 from the translate popup: text only, no record.
  void Function(String text)? get _translateOpenInQuery {
    final open = widget.onOpenInQuery;
    if (open == null) return null;
    return (text) => open(text, null);
  }
}
