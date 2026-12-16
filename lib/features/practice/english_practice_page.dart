import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/features/practice/confusables/confusables_page.dart';
import 'package:lingox/features/practice/grammar/grammar_page.dart';
import 'package:lingox/features/practice/irregular/irregular_page.dart';
import 'package:lingox/features/practice/listening/listening_page.dart';
import 'package:lingox/features/practice/maimemo/maimemo_words_page.dart';
import 'package:lingox/features/practice/phrases/phrases_page.dart';
import 'package:lingox/features/translation/translation_page.dart';

/// One practice module shown on the 英语练习 hub. Add new modules here only.
class _PracticeModule {
  final String id;
  final String title;
  final String description;
  final IconData icon;

  /// Small status line under the description (optional).
  final Widget Function(AppController controller)? summary;

  /// The module's full page. [onBack] returns to the hub.
  final Widget Function(AppController controller, VoidCallback onBack) page;

  /// Whether the module is shown at all; null means always visible.
  final bool Function(AppController controller)? visible;

  const _PracticeModule({
    required this.id,
    required this.title,
    required this.description,
    required this.icon,
    required this.page,
    this.summary,
    this.visible,
  });
}

final _modules = <_PracticeModule>[
  _PracticeModule(
    id: 'translation',
    title: '翻译练习',
    description: '中译英 / 英译中，AI 批改',
    icon: FIcons.languages,
    summary: (controller) => _TranslationStat(controller: controller),
    page: (controller, onBack) =>
        TranslationPage(controller: controller, onBack: onBack),
  ),
  _PracticeModule(
    id: 'confusables',
    title: '易混词',
    description: '辨析、例句、填空练习，记住易混淆的词',
    icon: FIcons.gitCompare,
    summary: (controller) => ConfusablesSummary(controller: controller),
    page: (controller, onBack) =>
        ConfusablesPage(controller: controller, onBack: onBack),
  ),
  _PracticeModule(
    id: 'phrases',
    title: '短语',
    description: '短语动词与牛津核心短语：小品词填空、释义选择',
    icon: FIcons.textQuote,
    summary: (controller) => PhrasesSummary(controller: controller),
    page: (controller, onBack) =>
        PhrasesPage(controller: controller, onBack: onBack),
  ),
  _PracticeModule(
    id: 'irregular',
    title: '不规则动词',
    description: '过去式与过去分词：拼写、选择、例句填空',
    icon: FIcons.spellCheck,
    summary: (controller) => IrregularVerbsSummary(controller: controller),
    page: (controller, onBack) =>
        IrregularVerbsPage(controller: controller, onBack: onBack),
  ),
  _PracticeModule(
    id: 'grammar',
    title: '语法',
    description: '主谓一致、时态、冠词、介词等：选择、判断、改错',
    icon: FIcons.penLine,
    summary: (controller) => GrammarSummary(controller: controller),
    page: (controller, onBack) =>
        GrammarPage(controller: controller, onBack: onBack),
  ),
  _PracticeModule(
    id: 'listening',
    title: '听力练习',
    description: '原声精听、挖空、快选、磨耳朵连播',
    icon: FIcons.headphones,
    summary: (controller) => ListeningSummary(controller: controller),
    page: (controller, onBack) =>
        ListeningPage(controller: controller, onBack: onBack),
  ),
  _PracticeModule(
    id: 'maimemo-today',
    title: '墨墨单词',
    description: '练习墨墨每天要复习的单词',
    icon: FIcons.bookOpenCheck,
    summary: (controller) => _MaiMemoTodayStat(controller: controller),
    visible: (c) => c.settings.maimemoConfigured,
    page: (c, onBack) => MaiMemoWordsPage(
      controller: c,
      onBack: onBack,
      source: MaiMemoWordSource.today,
    ),
  ),
  _PracticeModule(
    id: 'maimemo-sticking',
    title: '墨墨顽固词',
    description: '复习墨墨中的顽固词',
    icon: FIcons.flame,
    visible: (c) => c.settings.maimemoConfigured,
    summary: (controller) => _MaiMemoStickingStat(controller: controller),
    page: (c, onBack) => MaiMemoWordsPage(
      controller: c,
      onBack: onBack,
      source: MaiMemoWordSource.sticking,
    ),
  ),
];

/// 英语练习: a hub of practice modules. Opening one shows its page in place
/// of the hub (the app nav bar stays). The open module is remembered while
/// the app runs, so switching tabs and back keeps it open.
class EnglishPracticePage extends StatefulWidget {
  final AppController controller;

  const EnglishPracticePage({super.key, required this.controller});

  @override
  State<EnglishPracticePage> createState() => _EnglishPracticePageState();
}

class _EnglishPracticePageState extends State<EnglishPracticePage> {
  /// Id of the open module, or null for the hub.
  String? _openId;

  AppController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    controller.addBackHandler(_handleBack);
  }

  @override
  void dispose() {
    controller.removeBackHandler(_handleBack);
    super.dispose();
  }

  /// System back (Android) asks this first; it only applies while this tab is
  /// visible, so a back on another tab never closes a hidden module.
  bool _handleBack() {
    if (_openId == null || controller.currentTab != LxTabs.translation) {
      return false;
    }
    _close();
    return true;
  }

  void _open(String id) => setState(() => _openId = id);

  void _close() => setState(() => _openId = null);

  @override
  Widget build(BuildContext context) {
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 220);

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (_openId != null) _close();
        },
      },
      child: Focus(
        autofocus: true,
        child: ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            _PracticeModule? open;
            for (final module in _modules) {
              if (module.id == _openId &&
                  (module.visible?.call(controller) ?? true)) {
                open = module;
              }
            }
            return AnimatedSwitcher(
              duration: duration,
              layoutBuilder: (current, previous) => Stack(
                fit: StackFit.expand,
                children: [...previous, if (current != null) current],
              ),
              transitionBuilder: (child, animation) {
                final slide = Tween<Offset>(
                  begin: const Offset(0, 0.016),
                  end: Offset.zero,
                ).animate(animation);
                return FadeTransition(
                  opacity: animation,
                  child: SlideTransition(position: slide, child: child),
                );
              },
              child: open == null
                  ? KeyedSubtree(
                      key: const ValueKey('english-practice-hub'),
                      child: _buildHub(context),
                    )
                  : KeyedSubtree(
                      key: ValueKey('english-practice-${open.id}'),
                      child: open.page(controller, _close),
                    ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildHub(BuildContext context) {
    final compact = LxScope.of(context).compact;
    final pad = compact ? 16.0 : 28.0;
    const gap = 12.0;

    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const LxPageHeader(title: '英语练习', subtitle: '选择一个练习模块'),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: pad),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final twoColumns = constraints.maxWidth >= 720;
                final width = twoColumns
                    ? (constraints.maxWidth - gap) / 2
                    : constraints.maxWidth;
                return Wrap(
                  spacing: gap,
                  runSpacing: gap,
                  children: [
                    for (final module in _modules)
                      if (module.visible?.call(controller) ?? true)
                        SizedBox(
                          width: width,
                          child: IntrinsicHeight(
                            child: _ModuleCard(
                              key: ValueKey('practice-module-${module.id}'),
                              module: module,
                              controller: controller,
                              onTap: () => _open(module.id),
                            ),
                          ),
                        ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _ModuleCard extends StatelessWidget {
  final _PracticeModule module;
  final AppController controller;
  final VoidCallback onTap;

  const _ModuleCard({
    super.key,
    required this.module,
    required this.controller,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final compact = LxScope.of(context).compact;
    final lx = LxColors.of(context);
    final summary = module.summary?.call(controller);

    return LxCard(
      onTap: onTap,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: lx.accentSoft,
              borderRadius: BorderRadius.circular(LxRadius.md),
            ),
            child: Icon(module.icon, size: 22, color: lx.accent),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  module.title,
                  style: TextStyle(
                    fontSize: compact ? 16 : 17,
                    fontWeight: FontWeight.w700,
                    color: lx.text,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  module.description,
                  style: TextStyle(
                    fontSize: compact ? 13 : 14,
                    color: lx.textMuted,
                  ),
                ),
                if (summary != null) ...[
                  const SizedBox(height: 8),
                  DefaultTextStyle.merge(
                    style: TextStyle(fontSize: 12, color: lx.textMuted),
                    child: summary,
                  ),
                ] else ...[
                  // Reserve the summary line's height so cards in a row
                  // stay the same height with or without a summary.
                  const SizedBox(height: 8),
                  const SizedBox(height: 17),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Muted one-liner with the number of stored 墨墨 sticking words.
class _MaiMemoStickingStat extends StatelessWidget {
  final AppController controller;

  const _MaiMemoStickingStat({required this.controller});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder(
      future: controller.repository.listMaiMemoStickingWords(),
      builder: (context, snapshot) {
        final count = snapshot.data?.length;
        return Text(
          count == null
              ? '…'
              : count == 0
              ? '还没有同步顽固词'
              : '共 $count 个顽固词',
        );
      },
    );
  }
}

/// Muted one-liner with today's 墨墨 planned quota (progress total/finished).
/// The future is created once per widget instance so hub rebuilds do not
/// re-hit the API.
class _MaiMemoTodayStat extends StatefulWidget {
  final AppController controller;

  const _MaiMemoTodayStat({required this.controller});

  @override
  State<_MaiMemoTodayStat> createState() => _MaiMemoTodayStatState();
}

class _MaiMemoTodayStatState extends State<_MaiMemoTodayStat> {
  late final _future = widget.controller.maimemoClient.getStudyProgress(
    widget.controller.settings,
  );

  @override
  Widget build(BuildContext context) {
    return FutureBuilder(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.hasError) return const Text('今日计划未获取');
        final progress = snapshot.data;
        if (progress == null) return const Text('…');
        if (progress.total <= 0) return const Text('今天没有今日计划');
        return Text(
          progress.finished > 0
              ? '今日计划 ${progress.total} 个 · 已完成 ${progress.finished}'
              : '今日计划 ${progress.total} 个',
        );
      },
    );
  }
}

/// Muted one-liner with the number of saved translation practice records.
class _TranslationStat extends StatelessWidget {
  final AppController controller;

  const _TranslationStat({required this.controller});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder(
      future: controller.repository.listTranslationRecords(),
      builder: (context, snapshot) {
        final count = snapshot.data?.length;
        return Text(
          count == null
              ? '…'
              : count == 0
              ? '还没有练习记录'
              : '已有 $count 条练习记录',
        );
      },
    );
  }
}
