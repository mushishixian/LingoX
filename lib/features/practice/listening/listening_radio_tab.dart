import 'dart:async';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:lingox/core/cards/listening_card.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/services/tts_service.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/storage/listening_audio.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/core/ui/selectable.dart';
import 'package:lingox/core/ui/tokens.dart';
import 'package:lingox/core/ui/word_hover_popup.dart';

enum _RadioPool { all, due, hard, shuffle }

enum _RadioCaption { hidden, en, bilingual }

/// Passive continuous-playback ("磨耳朵") tab for listening cards.
class ListeningRadioTab extends StatefulWidget {
  const ListeningRadioTab({
    super.key,
    required this.controller,
    required this.cards,
    required this.dueIds,
  });

  final AppController controller;
  final List<StudyCard> cards;
  final Set<int> dueIds;

  @override
  State<ListeningRadioTab> createState() => _ListeningRadioTabState();
}

class _ListeningRadioTabState extends State<ListeningRadioTab> {
  final _player = AudioPlayer();
  StreamSubscription<void>? _completeSub;

  _RadioPool _pool = _RadioPool.all;
  _RadioCaption _caption = _RadioCaption.hidden;
  int _repeats = 2;
  double _gapSec = 1.5;
  double _rate = 1.0;

  List<StudyCard> _playlist = const [];
  int _index = 0;
  int _repeatDone = 0;
  bool _playing = false;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    _completeSub = _player.onPlayerComplete.listen((_) {
      unawaited(_onTrackFinished(_gen));
    });
    _rebuildPlaylist(resetIndex: true);
  }

  @override
  void didUpdateWidget(covariant ListeningRadioTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cards != widget.cards || oldWidget.dueIds != widget.dueIds) {
      _rebuildPlaylist(resetIndex: false);
    }
  }

  @override
  void dispose() {
    _gen++;
    unawaited(_completeSub?.cancel() ?? Future.value());
    unawaited(_player.dispose());
    unawaited(TtsService.instance.stop());
    super.dispose();
  }

  void _rebuildPlaylist({required bool resetIndex}) {
    final currentId = (_playlist.isNotEmpty && _index < _playlist.length)
        ? _playlist[_index].id
        : null;
    final filtered = switch (_pool) {
      _RadioPool.all => List<StudyCard>.of(widget.cards),
      _RadioPool.due => [
        for (final c in widget.cards)
          if (widget.dueIds.contains(c.id)) c,
      ],
      _RadioPool.hard => [
        for (final c in widget.cards)
          if ((c.srs?.lapses ?? 0) > 0 ||
              c.srs?.state == CardSrsState.relearning)
            c,
      ],
      _RadioPool.shuffle => List<StudyCard>.of(
        widget.cards,
      )..shuffle(math.Random()),
    };
    _playlist = filtered;
    if (_playlist.isEmpty) {
      _index = 0;
      _stopPlayback();
      return;
    }
    if (resetIndex || _pool == _RadioPool.shuffle) {
      _index = 0;
    } else if (currentId != null) {
      final found = _playlist.indexWhere((c) => c.id == currentId);
      _index = found >= 0 ? found : 0;
    } else {
      _index = _index.clamp(0, _playlist.length - 1);
    }
  }

  Future<void> _stopPlayback() async {
    _gen++;
    if (mounted) {
      setState(() {
        _playing = false;
        _repeatDone = 0;
      });
    }
    try {
      await _player.stop();
    } catch (_) {}
    await TtsService.instance.stop();
  }

  Future<void> _startPlayback() async {
    if (_playlist.isEmpty) return;
    final myGen = ++_gen;
    setState(() {
      _playing = true;
      _repeatDone = 1;
    });
    await _playCurrent(myGen);
  }

  Future<void> _playCurrent(int myGen) async {
    if (!mounted || myGen != _gen || !_playing || _playlist.isEmpty) return;
    final card = _playlist[_index];
    final path = resolveListeningAudioPath(listeningAudioFileName(card));
    if (path != null) {
      try {
        await _player.stop();
        await _player.setReleaseMode(ReleaseMode.release);
        await _player.setPlaybackRate(_rate);
        if (!mounted || myGen != _gen || !_playing) return;
        await _player.play(DeviceFileSource(path));
        return;
      } catch (_) {}
    }
    await TtsService.instance.speak(card.front, id: 'radio:${card.id}:$myGen');
    await _onTrackFinished(myGen);
  }

  Future<void> _onTrackFinished(int myGen) async {
    if (!mounted || myGen != _gen || !_playing || _playlist.isEmpty) return;
    if (_repeatDone < _repeats) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (!mounted || myGen != _gen || !_playing) return;
      setState(() => _repeatDone++);
      await _playCurrent(myGen);
      return;
    }
    final gapMs = (_gapSec * 1000).round();
    if (gapMs > 0) {
      await Future<void>.delayed(Duration(milliseconds: gapMs));
      if (!mounted || myGen != _gen || !_playing) return;
    }
    setState(() {
      _index = (_index + 1) % _playlist.length;
      _repeatDone = 1;
    });
    await _playCurrent(myGen);
  }

  Future<void> _jump(int delta) async {
    if (_playlist.isEmpty) return;
    final wasPlaying = _playing;
    await _stopPlayback();
    if (!mounted) return;
    setState(() {
      _index = (_index + delta + _playlist.length) % _playlist.length;
    });
    if (wasPlaying) {
      await _startPlayback();
    }
  }

  @override
  Widget build(BuildContext context) {
    final compact = LxScope.of(context).compact;
    final pad = compact ? 16.0 : 28.0;
    final lx = LxColors.of(context);
    final typography = context.theme.typography;

    if (widget.cards.isEmpty) {
      return const LxEmptyState(
        icon: FIcons.headphones,
        title: '还没有听力卡片',
        message: '在 YouTube 播放视频时点击「录听力」（或按 Q），即可把原声句子加入这里。',
      );
    }

    final card = _playlist.isEmpty ? null : _playlist[_index];
    final hasAudio =
        card != null &&
        resolveListeningAudioPath(listeningAudioFileName(card)) != null;

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(pad, 4, pad, pad),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final entry in const [
                    (_RadioPool.all, '全部'),
                    (_RadioPool.due, '今日待练'),
                    (_RadioPool.hard, '困难卡'),
                    (_RadioPool.shuffle, '随机'),
                  ])
                    LxChip(
                      label: entry.$2,
                      selected: _pool == entry.$1,
                      onTap: () {
                        setState(() {
                          _pool = entry.$1;
                          _rebuildPlaylist(resetIndex: true);
                        });
                      },
                    ),
                ],
              ),
              const SizedBox(height: LxSpace.sm),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (final r in const [1, 2, 3])
                    LxChip(
                      label: '复读 ${r}x',
                      selected: _repeats == r,
                      onTap: () => setState(() => _repeats = r),
                    ),
                  for (final g in const [0.0, 1.5, 3.0])
                    LxChip(
                      label: '间隔 ${g == 0 ? '0' : g}s',
                      selected: _gapSec == g,
                      onTap: () => setState(() => _gapSec = g),
                    ),
                  for (final s in const [0.75, 1.0, 1.2])
                    LxChip(
                      label: '${s}x',
                      selected: _rate == s,
                      onTap: () => setState(() => _rate = s),
                    ),
                ],
              ),
              const SizedBox(height: LxSpace.sm),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final c in const [
                    (_RadioCaption.hidden, '字幕：盲听'),
                    (_RadioCaption.en, '字幕：英文'),
                    (_RadioCaption.bilingual, '字幕：双语'),
                  ])
                    LxChip(
                      label: c.$2,
                      selected: _caption == c.$1,
                      onTap: () => setState(() => _caption = c.$1),
                    ),
                ],
              ),
              const SizedBox(height: LxSpace.md),
              if (card == null)
                const LxEmptyState(
                  icon: FIcons.radio,
                  title: '当前筛选没有句子',
                  message: '切换上方筛选条件即可继续磨耳朵连播。',
                )
              else
                LxCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            '${_index + 1} / ${_playlist.length}',
                            style: typography.xs.copyWith(
                              fontWeight: FontWeight.w600,
                              color: lx.textMuted,
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: hasAudio ? lx.accentSoft : lx.surfaceMuted,
                              borderRadius: BorderRadius.circular(
                                LxRadius.pill,
                              ),
                            ),
                            child: Text(
                              hasAudio ? '原声' : 'TTS',
                              style: typography.xs.copyWith(
                                fontWeight: FontWeight.w600,
                                color: hasAudio ? lx.accent : lx.textMuted,
                              ),
                            ),
                          ),
                          if (_playing)
                            Text(
                              '第 $_repeatDone / $_repeats 遍',
                              style: typography.xs.copyWith(color: lx.accent),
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
                      const SizedBox(height: LxSpace.lg),
                      if (_caption == _RadioCaption.hidden)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 18),
                          child: Text(
                            _playing ? '盲听播放中…' : '点击播放开始磨耳朵连播',
                            textAlign: TextAlign.center,
                            style: typography.sm.copyWith(
                              fontSize: 15,
                              color: lx.textMuted,
                            ),
                          ),
                        )
                      else ...[
                        LxSelectable(
                          child: hoverEnglishText(
                            card.front,
                            typography.sm.copyWith(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                              height: 1.55,
                              color: lx.text,
                            ),
                            onAddWord: (w) => addWordFromPopup(
                              context,
                              widget.controller,
                              w,
                              sourceLabel: '磨耳朵',
                            ),
                            inCards: (w) =>
                                wordPopupInCards(widget.controller, w),
                          ),
                        ),
                        if (_caption == _RadioCaption.bilingual &&
                            card.back.trim().isNotEmpty) ...[
                          const SizedBox(height: LxSpace.sm),
                          LxSelectable(
                            child: Text(
                              card.back,
                              style: typography.sm.copyWith(
                                fontSize: 14.5,
                                height: 1.5,
                                color: lx.textMuted,
                              ),
                            ),
                          ),
                        ],
                      ],
                      const SizedBox(height: LxSpace.lg),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          FButton.icon(
                            variant: FButtonVariant.outline,
                            onPress: () => unawaited(_jump(-1)),
                            child: const Icon(FIcons.skipBack, size: 18),
                          ),
                          const SizedBox(width: 12),
                          FButton(
                            prefix: Icon(
                              _playing ? FIcons.pause : FIcons.play,
                              size: 16,
                            ),
                            onPress: () => unawaited(
                              _playing ? _stopPlayback() : _startPlayback(),
                            ),
                            child: Text(_playing ? '暂停' : '开始连播'),
                          ),
                          const SizedBox(width: 12),
                          FButton.icon(
                            variant: FButtonVariant.outline,
                            onPress: () => unawaited(_jump(1)),
                            child: const Icon(FIcons.skipForward, size: 18),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
