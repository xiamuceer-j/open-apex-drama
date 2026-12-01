import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../models/drama.dart';
import '../data/local/watch_store.dart';
import '../providers/watch_providers.dart';
import '../theme/app_colors.dart';
import 'app_pill_button.dart';
import 'playback_controls.dart';
import 'poster_artwork.dart';
import 'desktop_scope.dart';
import 'watch_feed_video.dart';

/// 看剧流单页：视频（未就绪时封面兜底）+ 底部剧集信息 + 看全集。
class WatchFeedPage extends StatelessWidget {
  const WatchFeedPage({
    super.key,
    required this.drama,
    required this.episodeCount,
    required this.player,
    required this.controller,
    this.preparingController,
    required this.ready,
    required this.isLast,
    required this.onTogglePlay,
    required this.onOpenFull,
    this.onPrevious,
    this.onNext,
    this.episodeNumber,
    this.switchingEpisode = false,
    this.onChooseEpisode,
    this.onPreviousEpisode,
    this.onNextEpisode,
  });

  final Drama drama;

  /// 真实 feed 的 Drama.episodes 常为 0，用解析到的分集数展示。
  final int episodeCount;
  final Player? player;
  final VideoController? controller;
  final VideoController? preparingController;

  /// 首帧完成前继续盖封面，避免播放器黑屏。
  final bool ready;
  final bool isLast;
  final VoidCallback onTogglePlay;
  final VoidCallback onOpenFull;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final int? episodeNumber;
  final bool switchingEpisode;
  final VoidCallback? onChooseEpisode;
  final VoidCallback? onPreviousEpisode;
  final VoidCallback? onNextEpisode;

  /// 真实 feed 的 tags 常只有频道名（如「推荐」），过滤掉避免重复。
  String get _tags => drama.tags
      .where(
        (String tag) => tag.isNotEmpty && tag != '推荐' && tag != drama.category,
      )
      .join(' · ');

  @override
  Widget build(BuildContext context) {
    if (!isWindowsDesktop) return _buildMedia(context);
    return LayoutBuilder(
      builder: (context, bounds) {
        final wide = bounds.maxWidth >= 760;
        return Row(
          children: [
            Expanded(child: _buildMedia(context, showInfo: !wide)),
            Offstage(
              offstage: !wide,
              child: SizedBox(width: 280, child: _desktopInfo(context)),
            ),
          ],
        );
      },
    );
  }

  Widget _desktopInfo(BuildContext context) => Consumer(
    builder: (context, ref, _) {
      final favorite = ref.watch(isFavoriteProvider(drama.id));
      return Container(
        key: const ValueKey('desktop-feed-info'),
        color: const Color(0xFF20232B),
        child: _CenteredFeedInfo(
          children: [
            Text(
              drama.title,
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              episodeCount > 0
                  ? '全 $episodeCount 集 · ${drama.category}'
                  : drama.category,
              style: const TextStyle(fontSize: 12, color: Colors.white60),
            ),
            if (_tags.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                _tags,
                style: const TextStyle(color: Colors.white60, fontSize: 12),
              ),
            ],
            const SizedBox(height: 20),
            Text(
              drama.description,
              style: const TextStyle(
                color: Colors.white70,
                height: 1.8,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 25),
            FilledButton.icon(
              onPressed: onOpenFull,
              icon: const Icon(Icons.play_arrow),
              label: const Text('看全集'),
            ),
            const SizedBox(height: 28),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: '上一部',
                  onPressed: onPrevious,
                  icon: const Icon(
                    Icons.keyboard_arrow_up,
                    color: Colors.white70,
                  ),
                ),
                IconButton(
                  tooltip: favorite ? '取消收藏' : '收藏',
                  onPressed: () => ref
                      .read(favoritesProvider.notifier)
                      .toggleFavorite(snapshotFromDrama(drama)),
                  icon: Icon(
                    favorite ? Icons.favorite : Icons.favorite_border,
                    color: favorite ? context.colors.brand : Colors.white70,
                  ),
                ),
                IconButton(
                  tooltip: '下一部',
                  onPressed: isLast ? null : onNext,
                  icon: const Icon(
                    Icons.keyboard_arrow_down,
                    color: Colors.white70,
                  ),
                ),
              ],
            ),
            const Center(
              child: Text(
                '↑ ↓ 或滚轮换剧',
                style: TextStyle(fontSize: 11, color: Colors.white54),
              ),
            ),
          ],
        ),
      );
    },
  );

  Widget _buildMedia(BuildContext context, {bool showInfo = true}) {
    Widget video(VideoController output, {required bool visible}) =>
        Positioned.fill(
          key: ObjectKey(output),
          child: IgnorePointer(
            child: Opacity(
              opacity: visible ? 1.0 : 0.0,
              child: WatchFeedVideo(
                controller: output,
                detectLetterbox:
                    visible && isWindowsDesktop && episodeNumber != null,
              ),
            ),
          ),
        );
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        Positioned.fill(
          child: controller == null
              ? PosterArtwork(drama: drama, variant: PosterVariant.full)
              : const ColoredBox(color: AppTokens.playerBackground),
        ),
        if (preparingController case final preparing?)
          video(preparing, visible: false),
        if (controller case final videoController?)
          video(videoController, visible: true),
        // 首帧未就绪时封面压在最上层，视频黑屏被遮住。
        if (controller != null && !ready)
          Positioned.fill(
            child: IgnorePointer(
              child: PosterArtwork(drama: drama, variant: PosterVariant.full),
            ),
          ),
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: <Color>[
                    Colors.black.withValues(alpha: showInfo ? 0.34 : 0.12),
                    Colors.transparent,
                    Colors.black.withValues(alpha: showInfo ? 0.90 : 0.72),
                  ],
                  stops: <double>[0, showInfo ? 0.42 : 0.73, 1],
                ),
              ),
            ),
          ),
        ),
        // 点画面播放/暂停；底部 CTA 在更上层，会优先接收点击。
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTogglePlay,
          ),
        ),
        if (player != null && ready && !switchingEpisode)
          StreamBuilder<bool>(
            key: ObjectKey(player),
            stream: player!.stream.playing,
            builder: (context, _) {
              if (player!.state.playing) {
                return const SizedBox.shrink();
              }
              return const IgnorePointer(
                child: Center(
                  child: Icon(
                    Icons.play_arrow_rounded,
                    size: 64,
                    color: Color(0x9EFFFFFF),
                    shadows: <Shadow>[
                      Shadow(color: Color(0x59000000), blurRadius: 10),
                    ],
                  ),
                ),
              );
            },
          ),
        Positioned(
          bottom: 0,
          left: 0,
          right: 0,
          child: SafeArea(
            top: false,
            minimum: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (showInfo) _mobileInfo(context),
                if (player != null && episodeNumber != null)
                  Material(
                    type: MaterialType.transparency,
                    child: _FeedControls(
                      key: ObjectKey(player),
                      player: player!,
                      episodeNumber: episodeNumber!,
                      switchingEpisode: switchingEpisode,
                      onTogglePlay: onTogglePlay,
                      onChooseEpisode: onChooseEpisode,
                      onPreviousEpisode: onPreviousEpisode,
                      onNextEpisode: onNextEpisode,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _mobileInfo(BuildContext context) => SizedBox(
    width: double.infinity,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          drama.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 24,
            height: 1.2,
            fontWeight: FontWeight.w800,
            color: Colors.white,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          episodeCount > 0
              ? '全$episodeCount集 · ${drama.category}'
              : drama.category,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12,
            height: 1.3,
            color: Colors.white.withValues(alpha: 0.72),
          ),
        ),
        if (_tags.isNotEmpty) ...<Widget>[
          const SizedBox(height: 5),
          Text(
            _tags,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              height: 1.3,
              color: Colors.white.withValues(alpha: 0.52),
            ),
          ),
        ],
        const SizedBox(height: 10),
        Text(
          drama.description,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12.5,
            height: 1.6,
            color: Colors.white.withValues(alpha: 0.72),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 14,
          children: <Widget>[
            AppPillButton(
              label: '看全集',
              icon: Icons.play_arrow_rounded,
              height: 46,
              radius: 14,
              fontSize: 14.5,
              fontWeight: FontWeight.w700,
              horizontalPadding: 22,
              onPressed: onOpenFull,
            ),
            if (!isLast)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    Icons.keyboard_arrow_up_rounded,
                    size: 16,
                    color: Colors.white.withValues(alpha: 0.50),
                  ),
                  const SizedBox(width: 3),
                  Text(
                    '上滑看下一部',
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.2,
                      color: Colors.white.withValues(alpha: 0.50),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ],
    ),
  );
}

class _FeedControls extends StatefulWidget {
  const _FeedControls({
    super.key,
    required this.player,
    required this.episodeNumber,
    required this.switchingEpisode,
    required this.onTogglePlay,
    this.onChooseEpisode,
    this.onPreviousEpisode,
    this.onNextEpisode,
  });

  final Player player;
  final int episodeNumber;
  final bool switchingEpisode;
  final VoidCallback onTogglePlay;
  final VoidCallback? onChooseEpisode;
  final VoidCallback? onPreviousEpisode;
  final VoidCallback? onNextEpisode;

  @override
  State<_FeedControls> createState() => _FeedControlsState();
}

class _FeedControlsState extends State<_FeedControls> {
  double? _preview;

  @override
  void didUpdateWidget(covariant _FeedControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.switchingEpisode) _preview = null;
  }

  @override
  Widget build(BuildContext context) {
    final player = widget.player;
    final switching = widget.switchingEpisode;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        StreamBuilder<Duration>(
          stream: player.stream.duration,
          builder: (context, _) => StreamBuilder<Duration>(
            stream: player.stream.position,
            builder: (context, _) {
              final total = player.state.duration;
              final hasDuration = total > Duration.zero;
              final position = player.state.position;
              final value = hasDuration
                  ? position.inMilliseconds / total.inMilliseconds
                  : 0.0;
              final shown = _preview == null ? position : total * _preview!;
              return Row(
                children: [
                  Expanded(
                    child: PlaybackProgressBar(
                      player: player,
                      value: value,
                      onPreview: (value) => setState(() => _preview = value),
                      onSeek: hasDuration && !switching
                          ? (value) => unawaited(player.seek(total * value))
                          : null,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${formatPlaybackTime(shown)} / ${formatPlaybackTime(total)}',
                    style: const TextStyle(fontSize: 11, color: Colors.white70),
                  ),
                ],
              );
            },
          ),
        ),
        Row(
          children: [
            StreamBuilder<bool>(
              stream: player.stream.playing,
              builder: (context, _) {
                final playing = player.state.playing;
                return PlaybackControlButton(
                  tooltip: playing ? '暂停' : '播放',
                  onPressed: switching ? null : widget.onTogglePlay,
                  icon: playing
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded,
                );
              },
            ),
            PlaybackControlButton(
              tooltip: '上一集',
              onPressed: switching ? null : widget.onPreviousEpisode,
              icon: Icons.skip_previous_rounded,
            ),
            PlaybackControlButton(
              tooltip: '下一集',
              onPressed: switching ? null : widget.onNextEpisode,
              icon: Icons.skip_next_rounded,
            ),
            Expanded(
              child: Align(
                alignment: Alignment.centerRight,
                child: PlaybackControlButton(
                  tooltip: '选集',
                  icon: Icons.list_rounded,
                  onPressed: switching ? null : widget.onChooseEpisode,
                  label: switching ? '加载中…' : '第 ${widget.episodeNumber} 集',
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _CenteredFeedInfo extends StatelessWidget {
  const _CenteredFeedInfo({required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(26, 48, 26, 26),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: (box.maxHeight - 74).clamp(0, double.infinity),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    ),
  );
}
