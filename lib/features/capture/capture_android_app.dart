// The localization delegates are deprecated in the material package but are
// what lingox/app/app.dart uses too.
// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/crash/crash_data_dir.dart';
import 'package:lingox/core/crash/crash_reporter.dart';
import 'package:lingox/core/dictionary/offline_dictionary.dart';
import 'package:lingox/core/models/ai_word_info.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/services/ai_client.dart';
import 'package:lingox/core/services/tts_service.dart';
import 'package:lingox/core/storage/local_storage.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/glass.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/features/capture/capture_card.dart';
import 'package:lingox/features/capture/capture_inbox.dart';
import 'package:lingox/features/capture/capture_popup.dart';

/// Entry point of CaptureActivity's Flutter engine (`captureMain` in lib/main.dart).
///
/// This engine is separate from the main app's. It must never write the local
/// database or use the repository. It only reads settings (read-only, which
/// SQLite allows next to the main app's writes), and saves cards to the
/// capture inbox.
Future<void> runCaptureApp() async {
  final crash = CrashReporter.instance;
  crash.installErrorHandlers();
  WidgetsFlutterBinding.ensureInitialized();
  // Load the dictionary in the background so the first lookup is instant.
  unawaited(OfflineDictionary.instance());
  await initLocalStorage();
  final settings = await _readSettings();
  await crash.configure(
    enabled: settings.crashReportingEnabled,
    dataDirectory: crashDataDirectory(),
    secrets: crashSecretsFromSettings(settings),
  );
  crash.addBreadcrumb('capture', 'android capture sheet opened');
  TtsService.instance.configure(settings);

  const channel = MethodChannel('lingox/capture_android');
  var text = '';
  try {
    text = await channel.invokeMethod<String>('getText') ?? '';
  } catch (_) {}

  Future<void> finish() async {
    try {
      await channel.invokeMethod<void>('finish');
    } catch (_) {}
    try {
      await SystemNavigator.pop();
    } catch (_) {}
  }

  runApp(
    CaptureSheetApp(
      settings: settings,
      aiClient: AiClient(),
      text: text,
      onFinish: finish,
      onSaveCard: appendCaptureInbox,
      onWordInCards: (word) async =>
          await findStoredCardByFront(word.trim()) != null,
      onFindCard: findStoredCardByFront,
      onSaveAiInfo: appendCaptureAiInbox,
    ),
  );
}

Future<AppSettings> _readSettings() async {
  try {
    final raw = await readStoredSettingsJson();
    if (raw == null || raw.isEmpty) return const AppSettings();
    return AppSettings.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  } catch (_) {
    return const AppSettings();
  }
}

/// The Android 划词翻译 sheet: a transparent page with a scrim, and the popup
/// in a bottom sheet. Tapping the scrim or going back calls [onFinish].
class CaptureSheetApp extends StatelessWidget {
  const CaptureSheetApp({
    super.key,
    required this.settings,
    required this.aiClient,
    required this.text,
    required this.onFinish,
    required this.onSaveCard,
    this.onWordInCards,
    this.onFindCard,
    this.onSaveAiInfo,
  });

  final AppSettings settings;
  final AiClient aiClient;

  /// Selected text; '' opens the popup in input mode.
  final String text;
  final VoidCallback onFinish;
  final Future<void> Function(CaptureCardDraft draft) onSaveCard;
  final Future<bool> Function(String word)? onWordInCards;
  final Future<CaptureSavedCard?> Function(String front)? onFindCard;

  /// Saves one AI kind to the capture AI inbox for the main app to import.
  /// There is no loader: this engine never reads the repository, so stored
  /// AI info from the main app is not shown here.
  final Future<void> Function(AiWordInfo info, AiInfoKind kind)? onSaveAiInfo;

  @override
  Widget build(BuildContext context) {
    // Set up like the main app (lib/app/app.dart). The text selection toolbar
    // needs Material localizations. The backgrounds are transparent so the app
    // underneath shows through the scrim.
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      color: const Color(0x00000000),
      theme: _transparentTheme(),
      darkTheme: _transparentTheme(),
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
        // Phone (touch) theme, as the sheet of showLxSheet uses.
        final theme = buildLingoTheme(
          settings,
          MediaQuery.platformBrightnessOf(context),
          touch: true,
        );
        return MediaQuery(
          data: mq.copyWith(textScaler: TextScaler.linear(scale)),
          child: FTheme(
            data: theme,
            child: DefaultTextStyle.merge(
              style: TextStyle(
                fontFamily: lingoFontFamily(settings),
                fontFamilyFallback: lingoCjkFallback,
              ),
              child: FToaster(style: lingoPhoneToasterStyle, child: child!),
            ),
          ),
        );
      },
      home: Builder(builder: _buildSheet),
    );
  }

  ThemeData _transparentTheme() => ThemeData(
    fontFamily: lingoFontFamily(settings),
    fontFamilyFallback: lingoCjkFallback,
    scaffoldBackgroundColor: const Color(0x00000000),
    canvasColor: const Color(0x00000000),
  );

  Widget _buildSheet(BuildContext context) {
    final media = MediaQuery.of(context);
    return LxScope(
      glass: isGlassMode(settings),
      compact: true,
      accent: settings.themeColor,
      child: Builder(
        builder: (context) {
          final lx = LxColors.of(context);
          // The keyboard inset lifts the sheet; without it the safe-area
          // bottom keeps it off the navigation bar.
          final bottom = media.viewInsets.bottom > 0
              ? media.viewInsets.bottom
              : media.padding.bottom;
          return PopScope(
            canPop: false,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop) onFinish();
            },
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onFinish,
                    child: ColoredBox(
                      color: lx.isDark
                          ? const Color(0x99000000)
                          : const Color(0x66000000),
                    ),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.only(bottom: bottom),
                  child: SizedBox(
                    height: media.size.height * 0.68,
                    child: ClipRRect(
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(LxRadius.xl),
                      ),
                      child: ColoredBox(
                        color: lx.canvas,
                        child: CapturePopup(
                          settings: settings,
                          aiClient: aiClient,
                          initialText: text,
                          onClose: onFinish,
                          onSaveCard: onSaveCard,
                          onWordInCards: onWordInCards,
                          onFindCard: onFindCard,
                          onSaveAiInfo: onSaveAiInfo,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
