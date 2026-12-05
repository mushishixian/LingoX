import 'package:flutter/foundation.dart';

/// A selectable UI font. [family] is the installed system font name; an empty
/// [family] means the app default (forui Inter + the CJK fallback list).
class LxFontOption {
  final String family;
  final String label;
  final String? note;

  const LxFontOption(this.family, this.label, {this.note});
}

const _defaultFontOption = LxFontOption(
  '',
  '默认',
  note: 'Inter + 系统中文字体',
);

const _windowsFonts = [
  LxFontOption('Microsoft YaHei UI', '微软雅黑'),
  LxFontOption('DengXian', '等线'),
  LxFontOption('SimHei', '黑体'),
  LxFontOption('SimSun', '宋体'),
  LxFontOption('KaiTi', '楷体'),
  LxFontOption('FangSong', '仿宋'),
  LxFontOption('Noto Sans SC', '思源黑体 (Noto Sans SC)'),
  LxFontOption('Noto Serif SC', '思源宋体 (Noto Serif SC)'),
  LxFontOption('Segoe UI', 'Segoe UI'),
];

const _appleFonts = [
  LxFontOption('PingFang SC', '苹方'),
  LxFontOption('Hiragino Sans GB', '冬青黑体'),
  LxFontOption('Songti SC', '宋体-简'),
  LxFontOption('Kaiti SC', '楷体-简'),
];

const _otherFonts = [
  LxFontOption('Noto Sans CJK SC', '思源黑体'),
  LxFontOption('Noto Serif CJK SC', '思源宋体'),
  LxFontOption('Roboto', 'Roboto'),
];

/// The font choices offered on [platform]: the default first, then the fonts
/// that are typically installed there.
List<LxFontOption> lxFontOptionsFor(TargetPlatform platform) {
  final platformFonts = switch (platform) {
    TargetPlatform.windows => _windowsFonts,
    TargetPlatform.macOS || TargetPlatform.iOS => _appleFonts,
    TargetPlatform.android ||
    TargetPlatform.linux ||
    TargetPlatform.fuchsia => _otherFonts,
  };
  return [_defaultFontOption, ...platformFonts];
}

/// Whether the UI font picker is offered on [platform]. Mobile OSes (Android,
/// iOS) can't reliably resolve installed system fonts by family name, so the
/// setting is desktop-only.
bool lxFontPickerSupported(TargetPlatform platform) =>
    platform != TargetPlatform.android && platform != TargetPlatform.iOS;
