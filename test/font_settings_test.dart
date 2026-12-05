import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/ui/font_options.dart';

void main() {
  group('AppSettings.fontFamily', () {
    test('JSON round trip keeps fontFamily', () {
      const s = AppSettings(fontFamily: 'KaiTi');
      final restored = AppSettings.fromJson(s.toJson());
      expect(restored.fontFamily, 'KaiTi');
    });

    test('fromJson without the key defaults to empty string', () {
      final json = const AppSettings().toJson()..remove('fontFamily');
      expect(AppSettings.fromJson(json).fontFamily, '');
      expect(const AppSettings().fontFamily, '');
    });

    test('is not part of the synced payload', () {
      expect(const AppSettings(fontFamily: 'KaiTi').toSyncJson(),
          isNot(contains('fontFamily')));
    });

    test('mergeFromSyncJson keeps this device\'s font', () {
      final remote = const AppSettings(fontFamily: 'SimSun').toSyncJson();
      final merged =
          const AppSettings(fontFamily: 'KaiTi').mergeFromSyncJson(remote);
      expect(merged.fontFamily, 'KaiTi');
    });
  });

  group('lxFontPickerSupported', () {
    test('is false on android and iOS, true on desktop', () {
      expect(lxFontPickerSupported(TargetPlatform.android), isFalse);
      expect(lxFontPickerSupported(TargetPlatform.iOS), isFalse);
      expect(lxFontPickerSupported(TargetPlatform.windows), isTrue);
      expect(lxFontPickerSupported(TargetPlatform.macOS), isTrue);
      expect(lxFontPickerSupported(TargetPlatform.linux), isTrue);
    });
  });

  group('buildLingoTheme font family', () {
    test('uses the configured family for the typography', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        final theme = buildLingoTheme(
          const AppSettings(fontFamily: 'KaiTi'),
          Brightness.light,
          touch: false,
        );
        expect(theme.typography.sm.fontFamily, 'KaiTi');
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    test('ignores the configured family on mobile', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        const s = AppSettings(fontFamily: 'KaiTi-android-test');
        expect(lingoFontFamily(s), isNull);
        final theme = buildLingoTheme(s, Brightness.light, touch: true);
        expect(theme.typography.sm.fontFamily, FTypography.defaultFontFamily);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    test('default settings use forui default font family', () {
      final theme = buildLingoTheme(
        const AppSettings(),
        Brightness.light,
        touch: false,
      );
      expect(theme.typography.sm.fontFamily, FTypography.defaultFontFamily);
    });

    test('memoizes by inputs including fontFamily', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        const a = AppSettings(fontFamily: 'KaiTi');
        final first = buildLingoTheme(a, Brightness.light, touch: false);
        final second = buildLingoTheme(
          const AppSettings(fontFamily: 'KaiTi'),
          Brightness.light,
          touch: false,
        );
        expect(identical(first, second), isTrue);

        final other = buildLingoTheme(
          const AppSettings(fontFamily: 'SimSun'),
          Brightness.light,
          touch: false,
        );
        expect(identical(first, other), isFalse);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });
}
