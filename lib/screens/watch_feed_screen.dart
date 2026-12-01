import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../models/catalog.dart';
import '../models/drama.dart';
import '../models/playback.dart';
import '../player/player_environment.dart';
import '../player/video_output.dart';
import '../providers/data_providers.dart';
import '../theme/app_colors.dart';
import '../widgets/watch_feed_page.dart';
import '../widgets/desktop_scope.dart';
import '../widgets/page_header.dart';
import '../widgets/page_layout.dart';
import 'drama_detail_screen.dart';
import 'player_screen.dart';

/// 「看剧」Tab：全屏竖向推荐流，当前剧自动播放，下一部提前预加载。
///
/// 封面只作为加载/解析失败时的兜底；正常情况直接播放第一集。
/// 「看全集」直接进入播放页，不经过作品详情页。
class WatchFeedScreen extends ConsumerStatefulWidget {
  const WatchFeedScreen({
    super.key,
    this.active = true,
    this.environment = PlayerEnvironment.live,
  });

  /// 当前 Tab 是否在前台。IndexedStack 会同时构建所有 Tab，
  /// 只有 active 时才解析/播放，避免启动即消耗解析额度。
  final bool active;

  /// 播放器依赖：时钟与播放器工厂（与播放页共用），widget 测试注入假实现。
  final PlayerEnvironment environment;

  @override
  ConsumerState<WatchFeedScreen> createState() => _WatchFeedScreenState();
}

class _FeedMedia {
  _FeedMedia({
    required this.dramaId,
    required this.player,
    required this.controller,
    required this.bundle,
    required this.stream,
    required this.episodeCount,
    required this.episodeNumber,
  });

  final String dramaId;
  final Player player;

  /// 没有原生视频输出时为 null（见 [PlayerEnvironment.createPlayer]）。
  final VideoController? controller;
  final PlaybackBundle bundle;
  final StreamInfo stream;
  final int episodeCount;
  final int episodeNumber;

  /// 首帧渲染完成前，页面继续盖封面，避免黑屏。
  bool ready = false;
  bool _disposed = false;

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    try {
      await player.stop();
    } catch (_) {}
    try {
      await player.dispose();
    } catch (_) {}
  }
}

class _WatchFeedScreenState extends ConsumerState<WatchFeedScreen> {
  static const HomeFeedKey _feedKey = HomeFeedKey('推荐');

  final PageController _controller = PageController(keepPage: false);
  List<Drama> _feed = const [];
  String _cursor = '';
  bool _hasMore = false;
  bool _initialized = false;
  bool _loadingMore = false;
  bool _pageLoadFailed = false;
  int _feedGeneration = 0;
  _FeedMedia? _current;
  _FeedMedia? _next;
  int _index = 0;
  int _loadToken = 0;
  bool _loading = false;
  bool _muted = false;
  bool _scheduledCurrent = false;
  bool _autoplayAllowed = false;
  bool _browsingDetails = false;
  bool get _active => widget.active && !_browsingDetails;

  /// 解析失败的剧不再每帧重试，避免降级数据刷爆接口；用户点画面可手动重试。
  final Set<String> _failed = <String>{};

  @override
  void dispose() {
    _loadToken++;
    unawaited(_current?.dispose());
    unawaited(_next?.dispose());
    _controller.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant WatchFeedScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_active && !oldWidget.active) {
      final Drama? drama = _currentDrama();
      if (drama != null) {
        _failed.remove(drama.id);
        unawaited(_ensureCurrent(drama));
      }
    } else if (!widget.active && oldWidget.active) {
      _loadToken++;
      _loading = false;
      _current?.player.pause();
      final _FeedMedia? preload = _next;
      _next = null;
      unawaited(preload?.dispose());
      if (mounted) {
        setState(() {});
      }
    }
  }

  Drama? _currentDrama() {
    if (_feed.isEmpty) {
      return null;
    }
    return _feed[_index.clamp(0, _feed.length - 1)];
  }

  void _scheduleEnsureCurrent() {
    if (!_active ||
        !_autoplayAllowed ||
        _feed.isEmpty ||
        _loading ||
        _scheduledCurrent) {
      return;
    }
    final Drama drama = _currentDrama()!;
    if (_current?.dramaId == drama.id || _failed.contains(drama.id)) {
      return;
    }
    _scheduledCurrent = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduledCurrent = false;
      if (!mounted || !_active || _loading) {
        return;
      }
      final Drama? current = _currentDrama();
      if (current != null) unawaited(_ensureCurrent(current));
    });
  }

  Future<void> _ensureCurrent(Drama drama) async {
    if (!_active || !_autoplayAllowed || _failed.contains(drama.id)) {
      return;
    }
    if (_current?.dramaId == drama.id && _current!.ready) {
      _current!.player.setVolume(_muted ? 0 : 100);
      _current!.player.play();
      if (_next == null) {
        unawaited(_preloadNext());
      }
      return;
    }
    final int token = ++_loadToken;
    _loading = true;
    final _FeedMedia? oldCurrent = _current;
    final _FeedMedia? oldNext = _next;
    _current = null;
    _next = null;
    if (mounted) {
      setState(() {});
    }
    await oldCurrent?.dispose();
    await oldNext?.dispose();
    if (!mounted || token != _loadToken || !_active) return;

    final _FeedMedia? media = await _prepareMedia(drama, token);
    if (!mounted || token != _loadToken || !_active) {
      await media?.dispose();
      return;
    }
    if (media == null) {
      _loading = false;
      _failed.add(drama.id);
      if (mounted) {
        setState(() {});
      }
      return;
    }
    // 先把 controller 挂到页面，让 Video 进树并建立 Surface；
    // 首帧完成前页面仍盖着封面。
    _current = media;
    _failed.remove(drama.id);
    if (mounted) {
      setState(() {});
    }
    final bool ok = await _openMedia(media, autoplay: true, token: token);
    if (!mounted || token != _loadToken || !_active) {
      if (identical(_current, media)) _current = null;
      await media.dispose();
      return;
    }
    _loading = false;
    if (!ok) {
      _current = null;
      _failed.add(drama.id);
      await media.dispose();
      if (mounted) {
        setState(() {});
      }
      return;
    }
    media.ready = true;
    if (mounted) {
      setState(() {});
    }
    unawaited(_preloadNext());
  }

  Future<void> _preloadNext() async {
    if (!_active || !_autoplayAllowed || _loading) {
      return;
    }
    final int nextIndex = _index + 1;
    if (nextIndex < 0 || nextIndex >= _feed.length) {
      if (nextIndex >= _feed.length) {
        unawaited(_loadMore());
      }
      return;
    }
    final Drama next = _feed[nextIndex];
    if (_next?.dramaId == next.id ||
        _current?.dramaId == next.id ||
        _failed.contains(next.id)) {
      return;
    }
    final int token = _loadToken;
    final _FeedMedia? media = await _prepareMedia(next, token);
    if (!mounted || token != _loadToken || !_active) {
      await media?.dispose();
      return;
    }
    if (media == null) {
      _failed.add(next.id);
      return;
    }
    final _FeedMedia? old = _next;
    _next = media;
    if (mounted) {
      setState(() {});
    }
    final bool ok = await _openMedia(media, autoplay: false, token: token);
    if (!mounted || token != _loadToken || !_active) {
      if (identical(_next, media)) _next = null;
      await media.dispose();
      return;
    }
    if (!ok) {
      _next = null;
      _failed.add(next.id);
      await media.dispose();
      if (mounted) {
        setState(() {});
      }
      return;
    }
    media.ready = true;
    await old?.dispose();
    if (mounted) {
      setState(() {});
    }
  }

  /// 自动翻页：游标来自上一页，追加去重后的新推荐。
  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore || _cursor.isEmpty) {
      return;
    }
    final int generation = _feedGeneration;
    final String cursor = _cursor;
    setState(() => _loadingMore = true);
    try {
      final DramaPage next = await ref
          .read(catalogRepositoryProvider)
          .discoverFeed(_feedKey.channelLabel, cursor: cursor);
      if (!mounted || generation != _feedGeneration) {
        return;
      }
      final Set<String> known = _feed.map((Drama d) => d.id).toSet();
      final List<Drama> more = next.items
          .where((Drama d) => known.add(d.id))
          .toList(growable: false);
      setState(() {
        _feed = <Drama>[..._feed, ...more];
        _cursor = next.cursor;
        _hasMore = next.hasMore && _cursor.isNotEmpty && _cursor != cursor;
        _pageLoadFailed = false;
      });
    } catch (_) {
      if (mounted && generation == _feedGeneration) {
        setState(() => _pageLoadFailed = true);
      }
    } finally {
      if (mounted && generation == _feedGeneration) {
        setState(() => _loadingMore = false);
      }
    }
  }

  Future<_FeedMedia?> _prepareMedia(Drama drama, int token) async {
    bool cancelled() => !mounted || token != _loadToken || !_active;
    Player? player;
    try {
      final repo = ref.read(playbackRepositoryProvider);
      final List<EpisodeInfo> episodes = await repo.episodes(drama.id);
      if (cancelled() || episodes.isEmpty) {
        return null;
      }
      final EpisodeInfo? first = episodes
          .where((item) => item.playable)
          .firstOrNull;
      if (first == null) return null;
      final PlaybackBundle bundle = await repo.resolve(first.id);
      if (cancelled()) return null;
      final StreamInfo? stream =
          bundle.preferred ??
          (bundle.streams.isEmpty ? null : bundle.streams.first);
      if (stream == null || stream.url.isEmpty) {
        return null;
      }
      final PlayerBundle created = widget.environment.createPlayer(
        videoOutputConfiguration(defaultVideoOutputMode()),
      );
      player = created.player;
      return _FeedMedia(
        dramaId: drama.id,
        player: created.player,
        controller: created.controller,
        bundle: bundle,
        stream: stream,
        episodeCount: episodes.length,
        episodeNumber: first.number,
      );
    } catch (_) {
      try {
        await player?.dispose();
      } catch (_) {}
      return null;
    }
  }

  Future<bool> _openMedia(
    _FeedMedia media, {
    required bool autoplay,
    required int token,
  }) async {
    bool current() =>
        mounted &&
        _active &&
        token == _loadToken &&
        identical(autoplay ? _current : _next, media);
    try {
      // 页面已先挂上 Video/Surface，再 open。
      await WidgetsBinding.instance.endOfFrame;
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (!current()) return false;
      if (media.bundle.hasKey) {
        await (media.player.platform as dynamic).setProperty(
          'demuxer-lavf-o',
          'decryption_key=${media.bundle.contentKeyHex}',
        );
      }
      await (media.player.platform as dynamic).setProperty(
        'user-agent',
        kCdnUserAgent,
      );
      await media.player.setVolume(0);
      await media.player.open(Media(media.stream.url), play: false);
      if (!current()) return false;
      bool rendered = true;
      await media.controller?.waitUntilFirstFrameRendered.timeout(
        const Duration(seconds: 6),
        onTimeout: () {
          rendered = false;
        },
      );
      if (!rendered || !current()) {
        return false;
      }
      if (autoplay) {
        await media.player.setVolume(_muted ? 0 : 100);
        if (!current()) return false;
        await media.player.play();
      } else {
        await media.player.pause();
        await media.player.setVolume(0);
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  void _onPageChanged(int index) {
    if (index >= _feed.length) return;
    setState(() => _index = index);
    if (!_active) {
      return;
    }
    // 接近列表尾部时自动取下一页推荐，形成无限刷。
    if (index >= _feed.length - 2) {
      unawaited(_loadMore());
    }
    final Drama drama = _feed[index];
    final _FeedMedia? promoted = _next;
    if (promoted != null && promoted.dramaId == drama.id && promoted.ready) {
      final _FeedMedia? old = _current;
      _current = promoted;
      _next = null;
      _loadToken++;
      if (mounted) {
        setState(() {});
      }
      unawaited(old?.dispose());
      promoted.player.setVolume(_muted ? 0 : 100);
      promoted.player.play();
      unawaited(_preloadNext());
      return;
    }
    // 预加载失败过的剧，用户切到这一页时再试一次。
    _failed.remove(drama.id);
    unawaited(_ensureCurrent(drama));
  }

  void _togglePlay() {
    final _FeedMedia? media = _current;
    if (media == null) {
      final Drama? drama = _currentDrama();
      if (drama != null && _autoplayAllowed) {
        // 手动点画面时允许对失败的剧再试一次。
        _failed.remove(drama.id);
        unawaited(_ensureCurrent(drama));
      }
      return;
    }
    if (media.player.state.playing) {
      unawaited(media.player.pause());
    } else {
      unawaited(media.player.play());
    }
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _openFull(Drama drama) async {
    if (isWindowsDesktop) {
      if (_browsingDetails) return;
      _browsingDetails = true;
      _loadToken++;
      _loading = false;
      await _current?.player.pause();
      final preload = _next;
      _next = null;
      unawaited(preload?.dispose());
      if (!mounted) return;
      await openDramaDetail(context, drama);
      if (!mounted) return;
      _browsingDetails = false;
      if (_active) {
        final current = _currentDrama();
        if (current != null) unawaited(_ensureCurrent(current));
      }
      return;
    }
    // 真实 feed 的 Drama.episodes 常为 0；用已解析到的分集数补齐，
    // 否则 openPlayer 会把它当成未开播直接拦截。
    int count = _current?.episodeCount ?? 0;
    int number = _current?.episodeNumber ?? 1;
    if (_current?.ready != true || _current?.dramaId != drama.id) {
      try {
        final episodes = await ref
            .read(playbackRepositoryProvider)
            .episodes(drama.id);
        if (!mounted || !_active) return;
        final first = episodes.where((e) => e.playable).firstOrNull;
        if (first == null) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('暂无可播放分集')));
          return;
        }
        count = episodes.length;
        number = first.number;
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('分集加载失败，请重试')));
        }
        return;
      }
    }
    // Cancel any pending feed start before handing playback to the full route.
    _loadToken++;
    _loading = false;
    final Drama target = count > 0 && count != drama.episodes
        ? _withEpisodeCount(drama, count)
        : drama;
    await _current?.player.pause();
    if (!mounted) return;
    final bool closedBySleepTimer = await openPlayer(
      context,
      target,
      episodeNumber: number,
      assumePlayable: true,
      environment: widget.environment,
    );
    // 定时关闭退出的不恢复信息流：否则「已停止播放」的提示下面还在出声。
    if (!closedBySleepTimer && mounted && _active && _current?.ready == true) {
      unawaited(_current?.player.play());
    }
  }

  Drama _withEpisodeCount(Drama drama, int count) {
    return Drama(
      id: drama.id,
      title: drama.title,
      kind: drama.kind,
      category: drama.category,
      tags: drama.tags,
      episodes: count,
      rating: drama.rating,
      viewers: drama.viewers,
      description: drama.description,
      coverColors: drama.coverColors,
      coverUrl: drama.coverUrl,
      episodeTitles: drama.episodeTitles,
      badge: drama.badge,
    );
  }

  void _toggleMute() {
    setState(() => _muted = !_muted);
    unawaited(_current?.player.setVolume(_muted ? 0 : 100));
  }

  void _resetFeed() {
    _loadToken++;
    _feedGeneration++;
    final _FeedMedia? oldCurrent = _current;
    final _FeedMedia? oldNext = _next;
    _current = null;
    _next = null;
    _failed.clear();
    _initialized = false;
    _autoplayAllowed = false;
    _feed = const [];
    _cursor = '';
    _hasMore = false;
    _loading = false;
    _loadingMore = false;
    _pageLoadFailed = false;
    _index = 0;
    unawaited(oldCurrent?.dispose());
    unawaited(oldNext?.dispose());
  }

  void _shuffle() {
    setState(_resetFeed);
    ref.invalidate(homeFeedProvider(_feedKey));
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<HomeFeed>>(homeFeedProvider(_feedKey), (
      AsyncValue<HomeFeed>? previous,
      AsyncValue<HomeFeed> next,
    ) {
      if (_initialized && (next.isLoading || previous?.value != next.value)) {
        _resetFeed();
      }
    });

    final AsyncValue<HomeFeed> feedAsync = ref.watch(
      homeFeedProvider(_feedKey),
    );
    final HomeFeed? first = feedAsync.isLoading
        ? null
        : feedAsync.asData?.value;
    if (!_initialized && first != null) {
      _initialized = true;
      _feed = first.items;
      _cursor = first.cursor;
      _hasMore = first.hasMore;
    }
    // 只有成功取到内容后才允许解析和自动播放。
    _autoplayAllowed = first != null && !first.isFallback;
    final List<Drama> feed = _feed;
    final int total = feed.length;
    if (total == 0) {
      final failed = feedAsync.hasError || first?.isFallback == true;
      return _frame(
        context,
        ColoredBox(
          color: isWindowsDesktop
              ? context.colors.surface
              : AppTokens.playerBackground,
          child: Center(
            child: feedAsync.isLoading
                ? const CircularProgressIndicator()
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        failed ? '加载失败' : '暂无推荐',
                        style: TextStyle(
                          color: isWindowsDesktop
                              ? context.colors.textSecondary
                              : Colors.white70,
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextButton.icon(
                        onPressed: _shuffle,
                        icon: const Icon(Icons.refresh),
                        label: Text(failed ? '重试' : '刷新'),
                      ),
                    ],
                  ),
          ),
        ),
      );
    }
    _scheduleEnsureCurrent();
    final int generation = _feedGeneration;

    final content = AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: AppTokens.playerBackground,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
      child: ColoredBox(
        color: AppTokens.playerBackground,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            PageView.builder(
              key: ValueKey<int>(generation),
              controller: _controller,
              scrollDirection: Axis.vertical,
              itemCount: total,
              onPageChanged: (int index) {
                if (generation == _feedGeneration) _onPageChanged(index);
              },
              itemBuilder: (BuildContext context, int page) {
                final Drama drama = feed[page];
                // 只有当前剧在这一页挂 Video；下一部在屏幕外预热，
                // 避免 PageView 未构建相邻页时首帧等待超时。
                final _FeedMedia? media = _current?.dramaId == drama.id
                    ? _current
                    : (_next?.dramaId == drama.id ? _next : null);
                return WatchFeedPage(
                  drama: drama,
                  episodeCount: media?.episodeCount ?? drama.episodes,
                  player: media?.player,
                  controller: media?.controller,
                  ready: media?.ready ?? false,
                  isLast: page == total - 1,
                  onTogglePlay: _togglePlay,
                  onOpenFull: () => _openFull(drama),
                  onPrevious: page > 0
                      ? () => _controller.previousPage(
                          duration: const Duration(milliseconds: 180),
                          curve: Curves.easeOut,
                        )
                      : null,
                  onNext: page < total - 1
                      ? () => _controller.nextPage(
                          duration: const Duration(milliseconds: 180),
                          curve: Curves.easeOut,
                        )
                      : null,
                );
              },
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                bottom: false,
                child: SizedBox(
                  height: 44,
                  child: Stack(
                    children: <Widget>[
                      if (!isWindowsDesktop)
                        const Center(
                          child: Text(
                            '推荐',
                            style: TextStyle(
                              fontSize: 18,
                              height: 1.2,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      Positioned(
                        right: 4,
                        top: 0,
                        bottom: 0,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            if (_hasMore && _index == total - 1)
                              IconButton(
                                tooltip: _pageLoadFailed ? '重试加载更多' : '加载更多',
                                onPressed: _loadingMore ? null : _loadMore,
                                icon: const Icon(
                                  Icons.downloading_rounded,
                                  size: 21,
                                  color: Colors.white,
                                ),
                              ),
                            IconButton(
                              tooltip: _muted ? '取消静音' : '静音',
                              onPressed: _toggleMute,
                              icon: Icon(
                                _muted
                                    ? Icons.volume_off_rounded
                                    : Icons.volume_up_rounded,
                                size: 21,
                                color: Colors.white,
                              ),
                            ),
                            IconButton(
                              tooltip: '换一批',
                              onPressed: _shuffle,
                              icon: const Icon(
                                Icons.refresh_rounded,
                                size: 22,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    return _frame(context, content);
  }

  Widget _frame(BuildContext context, Widget content) {
    if (!isWindowsDesktop) return content;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const PageHeader(title: '随心看', subtitle: '随手发现一部好剧，喜欢就加入片库'),
        Expanded(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              horizontalPagePadding(context),
              18,
              horizontalPagePadding(context),
              30,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: content,
            ),
          ),
        ),
      ],
    );
  }
}
