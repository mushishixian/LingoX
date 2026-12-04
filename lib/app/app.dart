import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/responsive_shell.dart';
import 'package:lingox/core/state/app_controller.dart';

const _cjkFallback = [
  'Microsoft YaHei UI',
  'Microsoft YaHei',
  'PingFang SC',
  'Noto Sans CJK SC',
  'sans-serif',
];

class LingoXApp extends StatelessWidget {
  final AppController controller;

  const LingoXApp({super.key, required this.controller});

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

  FThemeData _resolveTheme(BuildContext context) {
    final settings = controller.settings;
    late final FThemeData base;
    if (settings.themeMode == 'glass') {
      base = FThemes.blue.dark.desktop;
    } else {
      final platformBrightness = MediaQuery.platformBrightnessOf(context);
      final isDark = switch (settings.themeMode) {
        'dark' => true,
        'light' => false,
        _ => platformBrightness == Brightness.dark,
      };

      final palette = switch (settings.themeColor) {
        'slate' => FThemes.slate,
        'blue' => FThemes.blue,
        _ => FThemes.zinc,
      };

      final pair = isDark ? palette.dark : palette.light;
      base = pair.desktop;
    }

    return base.copyWith(typography: _withCjkFallback(base.typography));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        return MaterialApp(
          title: 'LingoX',
          debugShowCheckedModeBanner: false,
          theme: ThemeData(fontFamilyFallback: _cjkFallback),
          darkTheme: ThemeData(
            brightness: Brightness.dark,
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
            final theme = _resolveTheme(context);
            final scale = controller.settings.uiScale.clamp(0.65, 1.35);
            return MediaQuery(
              data: mq.copyWith(textScaler: TextScaler.linear(scale)),
              child: FTheme(
                data: theme,
                child: DefaultTextStyle.merge(
                  style: const TextStyle(fontFamilyFallback: _cjkFallback),
                  child: FToaster(child: child!),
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
