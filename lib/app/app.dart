import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/responsive_shell.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/font_options.dart';
import 'package:lingox/core/ui/tokens.dart';

const _cjkFallback = [
  'Microsoft YaHei UI',
  'Microsoft YaHei',
  'PingFang SC',
  'Noto Sans CJK SC',
  'sans-serif',
];

/// Public name of [_cjkFallback], for the Android capture app.
const lingoCjkFallback = _cjkFallback;

FTypography _withCjkFallback(FTypography t) {
  TextStyle patch(TextStyle s, {double? height}) => s.copyWith(
    fontFamilyFallback: _cjkFallback,
    height: height ?? s.height,
  );
  return FTypography(
    fontFamily: t.fontFamily,
    xs3: patch(t.xs3),
    xs2: patch(t.xs2),
    xs: patch(t.xs),
    sm: patch(t.sm, height: 1.5),
    md: patch(t.md, height: 1.55),
    lg: patch(t.lg),
    xl: patch(t.xl),
    xl2: patch(t.xl2),
    xl3: patch(t.xl3),
    xl4: patch(t.xl4),
    xl5: patch(t.xl5),
    xl6: patch(t.xl6),
    xl7: patch(t.xl7),
    xl8: patch(t.xl8),
  );
}

/// Toast placement for phone layouts: top-center, under the status bar (the
/// FToaster already wraps its toasts in SafeArea). The default bottom-end
/// corner sits over the bottom navigation bar on a phone.
const lingoPhoneToasterStyle = FToasterStyleDelta.delta(
  toastAlignment: FToastAlignment.topCenter,
  padding: EdgeInsetsGeometryDelta.value(EdgeInsets.symmetric(horizontal: 16, vertical: 8)),
);

/// The user's UI font family (installed system font name), or null for the
/// default (forui Inter). Shared by the theme and the root DefaultTextStyle.
String? lingoFontFamily(AppSettings s) {
  if (!lxFontPickerSupported(defaultTargetPlatform)) return null;
  final f = s.fontFamily.trim();
  return f.isEmpty ? null : f;
}

final Map<(String, String, Brightness, bool, String), FThemeData> _lingoThemeCache = {};

/// Builds the forui theme for [settings].
///
/// [touch] selects forui's touch sizing (phone layout) or desktop sizing.
/// The typography is built with [FTypography.inherit] and then patched with
/// the CJK fallback, and it is passed to [FThemeData] so that derived styles
/// (form labels, buttons, ...) carry the fallback too.
/// The result is cached per (themeMode, themeColor, brightness, touch,
/// fontFamily) so the same inputs return the identical instance, which stops
/// forui's implicitly animated FTheme from re-running its 200 ms lerp
/// (rebuilding the whole app every frame) on every unrelated controller
/// notification.
FThemeData buildLingoTheme(
  AppSettings settings,
  Brightness platformBrightness, {
  required bool touch,
}) {
  final key = (
    settings.themeMode,
    settings.themeColor,
    platformBrightness,
    touch,
    settings.fontFamily,
  );
  return _lingoThemeCache[key] ??= _buildLingoThemeUncached(settings, platformBrightness, touch: touch);
}

FThemeData _buildLingoThemeUncached(
  AppSettings settings,
  Brightness platformBrightness, {
  required bool touch,
}) {
  final glass = settings.themeMode == 'glass';
  final isDark = glass ||
      switch (settings.themeMode) {
        'dark' => true,
        'light' => false,
        _ => platformBrightness == Brightness.dark,
      };

  final FPlatformThemeData palette;
  if (glass) {
    palette = FThemes.blue.dark;
  } else {
    final family = switch (settings.themeColor) {
      'slate' => FThemes.slate,
      'blue' => FThemes.blue,
      _ => FThemes.zinc,
    };
    palette = isDark ? family.dark : family.light;
  }
  final baseColors = (touch ? palette.touch : palette.desktop).colors;

  final lx = LxColors.build(
    isDark: isDark,
    glass: glass,
    accent: settings.themeColor,
  );
  final colors = baseColors.copyWith(
    primary: lx.accentFill,
    primaryForeground: lx.onAccent,
  );

  return FThemeData(
    colors: colors,
    touch: touch,
    debugLabel: 'LingoX ${touch ? 'touch' : 'desktop'}',
    typography: _withCjkFallback(
      // Always the standard type scale: forui's touch scale adds +2px to every
      // step (body 16/18px), which is oversized on a 360dp-wide phone. Touch
      // mode still enlarges controls and hit targets.
      FTypography.inherit(
        colors: colors,
        touch: false,
        fontFamily: lingoFontFamily(settings) ?? FTypography.defaultFontFamily,
      ),
    ),
  );
}

class LingoXApp extends StatelessWidget {
  final AppController controller;

  const LingoXApp({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        return MaterialApp(
          title: 'LingoX',
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            fontFamily: lingoFontFamily(controller.settings),
            fontFamilyFallback: _cjkFallback,
          ),
          darkTheme: ThemeData(
            brightness: Brightness.dark,
            fontFamily: lingoFontFamily(controller.settings),
            fontFamilyFallback: _cjkFallback,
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
            // Desktop theme by default; the shell re-provides the touch theme
            // for the phone layout.
            final theme = buildLingoTheme(
              controller.settings,
              MediaQuery.platformBrightnessOf(context),
              touch: false,
            );
            final scale = controller.settings.uiScale.clamp(0.65, 1.35);
            // Same phone rule as ResponsiveShell. Only the toaster style
            // changes; the FToaster keeps its place in the tree, so pending
            // toasts survive a resize across the breakpoint.
            final phone =
                controller.phonePreview ||
                MediaQuery.sizeOf(context).width < ResponsiveShell.mobileBreakpoint;
            return MediaQuery(
              data: mq.copyWith(textScaler: TextScaler.linear(scale)),
              child: FTheme(
                data: theme,
                child: DefaultTextStyle.merge(
                  style: TextStyle(
                    fontFamily: lingoFontFamily(controller.settings),
                    fontFamilyFallback: _cjkFallback,
                  ),
                  child: FToaster(
                    style: phone ? lingoPhoneToasterStyle : const FToasterStyleDelta.context(),
                    child: child!,
                  ),
                ),
              ),
            );
          },
          home: ResponsiveShell(controller: controller),
        );
      },
    );
  }
}
