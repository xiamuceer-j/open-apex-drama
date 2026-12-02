import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../app_state/playback_prefs.dart';
import '../app_state/feed_prefs.dart';
import '../data/recommend_rotation.dart';
import '../models/catalog.dart';
import '../models/drama.dart';
import '../models/playback.dart';
import '../player/player_environment.dart';
import '../player/video_output.dart';
import '../player/windows_episode_preloader.dart';
import '../player/windows_video_readiness.dart';
import '../providers/data_providers.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../widgets/episode_sheet.dart';
import '../widgets/watch_feed_page.dart';
import '../widgets/desktop_scope.dart';
import '../widgets/page_header.dart';
import '../widgets/page_layout.dart';
import '../widgets/playback_controls.dart';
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
    required this.source,
    required this.prebuffered,
    required this.probe,
    required this.episodes,
    required this.episode,
  });

  final String dramaId;
  final Player player;

  /// 没有原生视频输出时为 null（见 [PlayerEnvironment.createPlayer]）。
  final VideoController? controller;
  final WindowsPreloadTarget source;
  final bool prebuffered;
  String get seriesId => source.seriesId;
  final List<EpisodeInfo> episodes;
  final EpisodeInfo episode;
  int get episodeCount => episodes.length;

  EpisodeInfo? adjacentEpisode(int direction) {
    final index = episodes.indexOf(episode);
    if (direction < 0) {
      return episodes.take(index).where((item) => item.playable).lastOrNull;
    }
    return episodes.skip(index + 1).where((item) => item.playable).firstOrNull;
  }

  EpisodePick pick(EpisodeInfo episode) => EpisodePick(
    seriesId: seriesId,
    number: episode.number,
    episodes: episodes,
  );

  /// 这一路播放器的诊断探针（未启用诊断时为 null），随播放器释放。
  final PlayerProbe? probe;

  /// 首帧渲染完成前，页面继续盖封面，避免黑屏。
  bool ready = false;
  StreamSubscription<bool>? completionSubscription;
  StreamSubscription<Duration>? positionSubscription;
  StreamSubscription<bool>? bufferingSubscription;
  Timer? bufferingYieldTimer;
  WindowsPreloadTarget? prefetched;
  final cancelled = Completer<void>();

  Future<void> dispose() async {
    if (cancelled.isCompleted) return;
    cancelled.complete();
    unawaited(completionSubscription?.cancel());
    unawaited(positionSubscription?.cancel());
    unawaited(bufferingSubscription?.cancel());
    bufferingYieldTimer?.cancel();
    probe?.release();
    try {
      await player.stop();
    } catch (_) {}
    try {
      await player.dispose();
    } catch (_) {}
  }
}

typedef _PlaybackResumePoint = ({
  String dramaId,
  EpisodePick selection,
  Duration position,
  bool playing,
});

class _WatchFeedScreenState extends ConsumerState<WatchFeedScreen> {
  static const HomeFeedKey _feedKey = HomeFeedKey('推荐');

  final PageController _controller = PageController(keepPage: false);
  final FocusNode _feedFocus = FocusNode(debugLabel: 'Watch feed');
  late final _windowsPreloader = WindowsEpisodePreloader(
    createPlayer: () {
      final output = _createOutput();
      WidgetsBinding.instance.scheduleFrame();
      return output;
    },
    now: widget.environment.now,
  );
  List<Drama> _feed = const [];
  String _cursor = '';
  bool _hasMore = false;
  bool _initialized = false;
  bool _loadingMore = false;
  Future<void>? _pendingPage;
  bool _pageLoadFailed = false;
  int _feedGeneration = 0;
  _FeedMedia? _current;
  _FeedMedia? _episodeReplacement;
  _PlaybackResumePoint? _mobileResume;
  Future<void> _retiring = Future<void>.value();
  int _index = 0;
  int _loadToken = 0;
  bool _loading = false;
  bool _muted = false;
  bool _scheduledCurrent = false;
  bool _autoplayAllowed = false;
  bool _browsingDetails = false;
  bool _episodePickerOpen = false;
  bool _paging = false;
  Timer? _wheelCooldown;
  bool get _active => widget.active && !_browsingDetails;

  /// 解析失败的剧不再每帧重试，避免降级数据刷爆接口；用户点画面可手动重试。
  final Set<String> _failed = <String>{};

  @override
  void dispose() {
    _loadToken++;
    _discardEpisodeReplacement();
    unawaited(_retireMedia(_current));
    if (isWindowsDesktop) unawaited(_windowsPreloader.dispose());
    _controller.dispose();
    _feedFocus.dispose();
    _wheelCooldown?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant WatchFeedScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_active && !oldWidget.active) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _active) _feedFocus.requestFocus();
      });
      final Drama? drama = _currentDrama();
      if (drama != null) {
        _failed.remove(drama.id);
        unawaited(_ensureCurrent(drama));
      }
    } else if (!widget.active && oldWidget.active) {
      unawaited(_suspendPlayback());
    }
  }

  Drama? _currentDrama() {
    if (_feed.isEmpty) {
      return null;
    }
    return _feed[_index.clamp(0, _feed.length - 1)];
  }

  /// 把上次看过的那部之后的剧排到最前，进来就是「接着往下刷」；
  /// 记忆点不在本页（内容换过了）时按当天日期轮转，至少不会每次都从头开始。
  /// 只改顺序不改内容，分页游标仍指向真正的下一页。
  List<Drama> _rotateFeed(List<Drama> items) {
    final int at = items.indexWhere((Drama d) => d.id == feedLastSeriesId);
    final DateTime now = widget.environment.now();
    final List<Drama> ordered = resumeFrom(
      items,
      lastIndex: at,
      fallbackSeed: 'feed-${now.year}-${now.month}-${now.day}',
    );
    debugPrint(
      '[watchFeed] n=${ordered.length} resumeAt=$at '
      '${ordered.take(3).map((Drama d) => d.title).join(' / ')}',
    );
    return ordered;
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

  Future<void> _ensureCurrent(Drama drama, {bool refresh = false}) async {
    if (!_active || !_autoplayAllowed || _failed.contains(drama.id)) {
      return;
    }
    final old = _current;
    if (old?.dramaId == drama.id && old!.ready) {
      await old.player.setVolume(_muted ? 0 : 100);
      if (!mounted || !_active || !identical(_current, old)) return;
      if (!old.player.state.completed) await old.player.play();
      if (isWindowsDesktop) unawaited(_maybePrebuffer(old));
      return;
    }
    final token = ++_loadToken;
    setState(() {
      _loading = true;
      _current = null;
    });
    if (isWindowsDesktop) unawaited(_windowsPreloader.cancel());
    await _retireMedia(old);
    if (!_isCurrentLoad(token)) return;
    final resume = _mobileResume;
    final media = resume != null && resume.dramaId == drama.id
        ? await _resumeEpisode(drama, token, resume, refresh: refresh)
        : await _loadEpisode(drama, token, refresh: refresh);
    if (!_isCurrentLoad(token)) return;
    setState(() {
      _loading = false;
      if (media == null) {
        _failed.add(drama.id);
      } else {
        media.ready = true;
        _mobileResume = null;
        _failed.remove(drama.id);
      }
    });
    if (media != null) {
      _applyVolume(media);
      _observePlayback(drama, media);
    }
    if (_index == 0 && _feed.length == 1 && !_pageLoadFailed) {
      unawaited(_loadMore());
    }
  }

  bool _isCurrentLoad(int token) => mounted && _active && token == _loadToken;

  PlayerBundle _createOutput() => widget.environment.createPlayer(
    videoOutputConfiguration(defaultVideoOutputMode()),
    entry: PlayerEntry.watchFeed,
    outputMode: defaultVideoOutputMode(),
  );

  Future<void> _retireMedia(_FeedMedia? media, {bool afterFrame = false}) {
    if (media == null) return _retiring;
    final detached = afterFrame && media.controller != null && mounted
        ? WidgetsBinding.instance.endOfFrame
        : null;
    return _retiring = _retiring.then((_) async {
      if (detached != null) await detached;
      await media.dispose();
    });
  }

  void _observePlayback(
    Drama drama,
    _FeedMedia media, {
    bool advanceIfCompleted = true,
  }) {
    media.completionSubscription = media.player.stream.completed.listen((done) {
      if (done) _advanceEpisode(drama, media);
    });
    if (isWindowsDesktop) {
      media.positionSubscription = media.player.stream.position.listen((_) {
        unawaited(_maybePrebuffer(media));
      });
      media.bufferingSubscription = media.player.stream.buffering.listen((
        buffering,
      ) {
        media.bufferingYieldTimer?.cancel();
        if (!buffering) {
          unawaited(_maybePrebuffer(media));
          return;
        }
        media.bufferingYieldTimer = Timer(
          WindowsEpisodePreloader.starvationDelay,
          () {
            if (_isVisibleMedia(media) &&
                WindowsEpisodePreloader.isStarved(media.player.state)) {
              unawaited(_windowsPreloader.cancel());
            }
          },
        );
      });
    }
    unawaited(_prefetchEpisode(media));
    // Very short clips can complete before the foreground open returns.
    if (advanceIfCompleted && media.player.state.completed) {
      _advanceEpisode(drama, media);
    }
  }

  bool _isVisibleMedia(_FeedMedia media) =>
      mounted && _active && !_loading && identical(_current, media);

  Future<void> _prefetchEpisode(_FeedMedia media) async {
    final next = media.adjacentEpisode(1);
    if (next == null) return;
    try {
      final bundle = await ref
          .read(playbackRepositoryProvider)
          .resolve(next.id);
      if (!mounted || !identical(_current, media)) return;
      media.prefetched = _playbackSource(media.seriesId, next, bundle);
      if (isWindowsDesktop) unawaited(_maybePrebuffer(media));
    } catch (_) {
      // The visible episode can resolve its own address if prefetch fails.
    }
  }

  Future<void> _maybePrebuffer(_FeedMedia media) async {
    final next = media.prefetched;
    if (next == null ||
        !windowsPreloadEnabled ||
        !_isVisibleMedia(media) ||
        !WindowsEpisodePreloader.withinPreloadWindow(media.player.state, 1.0)) {
      return;
    }
    await _windowsPreloader.prepare(next);
  }

  Future<void> _loadMore() {
    final pending = _pendingPage;
    if (pending != null) return pending;
    if (!_hasMore || _cursor.isEmpty) return Future<void>.value();
    final int generation = _feedGeneration;
    return _pendingPage = _fetchNextPage().whenComplete(() {
      if (generation == _feedGeneration) _pendingPage = null;
    });
  }

  /// 自动翻页：游标来自上一页，追加去重后的新推荐。
  Future<void> _fetchNextPage() async {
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

  WindowsPreloadTarget? _playbackSource(
    String seriesId,
    EpisodeInfo episode,
    PlaybackBundle bundle,
  ) {
    final stream = bundle.decodablePreferred;
    if (stream == null) return null;
    return WindowsPreloadTarget(
      seriesId: seriesId,
      episodeId: episode.id,
      bundle: bundle,
      stream: stream,
    );
  }

  Future<_FeedMedia?> _loadEpisode(
    Drama drama,
    int token, {
    EpisodePick? selection,
    _FeedMedia? previous,
    Duration? resumeFrom,
    bool playWhenReady = true,
    bool refresh = false,
  }) async {
    final repo = ref.read(playbackRepositoryProvider);
    final seriesId = selection?.seriesId ?? drama.id;
    final List<EpisodeInfo> episodes;
    try {
      episodes = [...(selection?.episodes ?? await repo.episodes(seriesId))]
        ..sort((a, b) => a.number.compareTo(b.number));
    } catch (_) {
      return null;
    }
    if (!_isCurrentLoad(token)) return null;
    final episode = episodes
        .where(
          (item) =>
              item.playable &&
              (selection == null || item.number == selection.number),
        )
        .firstOrNull;
    if (episode == null) return null;

    if (refresh) {
      repo.invalidate(episode.id);
      if (previous?.prefetched?.episodeId == episode.id) {
        previous?.prefetched = null;
      }
    }
    final cached = previous?.prefetched;
    WindowsPreloadTarget? source =
        cached?.seriesId == seriesId &&
            cached?.episodeId == episode.id &&
            cached!.fresh(widget.environment.now())
        ? cached
        : null;
    for (var attempt = 0; attempt < 2; attempt++) {
      _FeedMedia? media;
      try {
        source ??= _playbackSource(
          seriesId,
          episode,
          await repo.resolveForPlayback(episode.id),
        );
        if (!_isCurrentLoad(token) || source == null) return null;
        final singleOutput = defaultVideoOutputMode() == VideoOutputMode.embed;
        if (singleOutput && previous != null && identical(_current, previous)) {
          // Two embedded MediaCodec surfaces can take over each other's output.
          final state = previous.player.state;
          _mobileResume = (
            dramaId: drama.id,
            selection: previous.pick(previous.episode),
            position: state.position,
            playing: state.playing,
          );
          setState(() => _current = null);
          unawaited(_retireMedia(previous, afterFrame: true));
        }
        await _retiring;
        if (!_isCurrentLoad(token)) return null;
        PlayerBundle? standby;
        if (isWindowsDesktop) {
          if (windowsPreloadEnabled) {
            standby = _windowsPreloader.take(source, allowPartialBuffer: true);
          }
          if (standby == null) {
            await _windowsPreloader.cancel();
            if (!_isCurrentLoad(token)) return null;
          }
        }
        final output = standby ?? _createOutput();
        media = _FeedMedia(
          dramaId: drama.id,
          player: output.player,
          controller: output.controller,
          probe: output.probe,
          source: source,
          episodes: episodes,
          episode: episode,
          prebuffered: standby != null,
        );
        final outgoing = singleOutput ? null : previous;
        setState(() {
          if (outgoing == null) {
            _current = media;
          } else {
            _episodeReplacement = media;
          }
        });
        if (await _openMedia(
          media,
          token,
          previous: outgoing,
          resumeFrom: resumeFrom,
          playWhenReady: playWhenReady,
        )) {
          return media;
        }
      } catch (_) {
        // Still allow the caller to recover the previous episode on failure.
      }
      if (identical(_current, media)) _current = null;
      if (identical(_episodeReplacement, media)) _episodeReplacement = null;
      await _retireMedia(media);
      if (!_isCurrentLoad(token) || media == null || attempt != 0) return null;
      repo.invalidate(episode.id);
      if (previous?.prefetched?.episodeId == episode.id) {
        previous?.prefetched = null;
      }
      source = null;
    }
    return null;
  }

  /// 看剧流开流失败的固定类别；原始错误文本不进入日志。
  void _logFeedFailure(PlayerOpenFailure failure) {
    widget.environment.diagnosticSink?.record(
      'feed_open_failure',
      <String, Object>{'failure': failure},
    );
  }

  Future<bool> _openMedia(
    _FeedMedia media,
    int token, {
    _FeedMedia? previous,
    Duration? resumeFrom,
    required bool playWhenReady,
  }) async {
    final failed = Completer<bool>();
    bool opening = true;
    bool current() =>
        opening &&
        !failed.isCompleted &&
        _isCurrentLoad(token) &&
        !media.cancelled.isCompleted;
    final player = media.player;
    final subscription = player.stream.error.listen((_) {
      if (!failed.isCompleted) failed.complete(false);
    });

    Future<bool> start() async {
      if (!media.prebuffered) {
        final controller = media.controller;
        if (controller != null) {
          if (isWindowsDesktop) {
            WidgetsBinding.instance.scheduleFrame();
            await controller.platform.future;
          } else {
            await WidgetsBinding.instance.endOfFrame;
            await Future<void>.delayed(const Duration(milliseconds: 350));
          }
        }
        if (!current()) return false;
        await player.setVolume(0);
        if (!await openPlaybackStream(
          player,
          media.source.bundle,
          media.source.stream,
          play: false,
          start: resumeFrom,
          isCurrent: current,
          clearKey: isWindowsDesktop,
        )) {
          return false;
        }
        if (controller != null) {
          if (isWindowsDesktop) {
            if (!await waitForVideoTexture(
              controller.rect,
              controller.id,
              cancelled: media.cancelled.future,
            )) {
              return false;
            }
          } else {
            await controller.waitUntilFirstFrameRendered;
          }
        }
      }
      if (!current()) return false;
      await previous?.player.pause();
      if (!current()) return false;
      if (playWhenReady) await player.play();
      return current();
    }

    try {
      return await Future.any([
        failed.future,
        media.cancelled.future.then((_) => false),
        start(),
      ]).timeout(const Duration(seconds: 15), onTimeout: () => false);
    } catch (_) {
      _logFeedFailure(PlayerOpenFailure.exception);
      return false;
    } finally {
      opening = false;
      unawaited(subscription.cancel());
    }
  }

  void _onPageChanged(int index) {
    if (index >= _feed.length) return;
    unawaited(saveFeedLastSeriesId(_feed[index].id));
    _discardEpisodeReplacement();
    setState(() => _index = index);
    if (!_active) {
      return;
    }
    // 接近列表尾部时自动取下一页推荐，形成无限刷。
    if (index >= _feed.length - 2) {
      unawaited(_loadMore());
    }
    final Drama drama = _feed[index];
    if (_mobileResume?.dramaId != drama.id) _mobileResume = null;
    _failed.remove(drama.id);
    unawaited(_ensureCurrent(drama));
  }

  Future<void> _changeDrama(int direction, {bool fromWheel = false}) async {
    if (!_active || _paging || !_controller.hasClients) return;
    final int target = _index + direction;
    if (target < 0) return;
    final int generation = _feedGeneration;
    if (target >= _feed.length && _hasMore) {
      await _loadMore();
      if (!mounted || generation != _feedGeneration || !_active) return;
      await WidgetsBinding.instance.endOfFrame;
    }
    if (!mounted ||
        generation != _feedGeneration ||
        !_active ||
        _paging ||
        !_controller.hasClients ||
        target >= _feed.length ||
        target != _index + direction) {
      return;
    }
    _paging = true;
    try {
      if (fromWheel) {
        // PageView hides its children from hit testing during an animation.
        // Jump so later signals in the same wheel burst still reach our listener.
        _controller.jumpToPage(target);
      } else {
        await _controller.animateToPage(
          target,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        );
      }
    } finally {
      if (generation == _feedGeneration) _paging = false;
    }
  }

  KeyEventResult _onFeedKey(FocusNode node, KeyEvent event) {
    if (!_active ||
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isAltPressed ||
        HardwareKeyboard.instance.isMetaPressed ||
        HardwareKeyboard.instance.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    final int direction = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowUp => -1,
      LogicalKeyboardKey.arrowDown => 1,
      _ => 0,
    };
    if (direction == 0) return KeyEventResult.ignored;
    if (event is KeyDownEvent) unawaited(_changeDrama(direction));
    return KeyEventResult.handled;
  }

  void _onFeedScroll(PointerSignalEvent event) {
    if (!_active || event is! PointerScrollEvent) return;
    final Offset delta = event.scrollDelta;
    if (delta.dy == 0 || delta.dy.abs() < delta.dx.abs()) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      if (_wheelCooldown?.isActive ?? false) return;
      _wheelCooldown = Timer(const Duration(milliseconds: 160), () {});
      unawaited(_changeDrama(delta.dy > 0 ? 1 : -1, fromWheel: true));
    });
  }

  Future<void> _showEpisodes(Drama drama, _FeedMedia media) async {
    if (!_active ||
        _loading ||
        _episodePickerOpen ||
        !identical(media, _current)) {
      return;
    }
    final repo = ref.read(playbackRepositoryProvider);
    final catalog = ref.read(catalogRepositoryProvider);
    Widget picker(BuildContext context) => EpisodeSheet(
      current: media.episode.number,
      currentSeriesId: media.seriesId,
      episodes: media.episodes,
      loadSeasons: () => catalog.seriesSeasons(drama.id),
      loadEpisodes: repo.episodes,
    );
    _episodePickerOpen = true;
    final Future<EpisodePick?> result = isWindowsDesktop
        ? showDialog<EpisodePick>(
            context: context,
            builder: (context) => Theme(
              data: AppTheme.dark,
              child: Dialog(
                backgroundColor: AppTokens.immersiveSurface,
                clipBehavior: Clip.antiAlias,
                child: SizedBox(width: 520, child: picker(context)),
              ),
            ),
          )
        : showModalBottomSheet<EpisodePick>(
            context: context,
            backgroundColor: AppTokens.immersiveSurface,
            isScrollControlled: true,
            constraints: const BoxConstraints(maxWidth: 520),
            builder: picker,
          );
    final pick = await result.whenComplete(() => _episodePickerOpen = false);
    if (!mounted || !identical(media, _current)) return;
    if (pick != null &&
        (pick.seriesId != media.seriesId ||
            pick.number != media.episode.number)) {
      await _selectEpisode(drama, media, pick);
    } else if (media.player.state.completed) {
      _advanceEpisode(drama, media);
    }
  }

  void _advanceEpisode(Drama drama, _FeedMedia media) {
    if (!mounted ||
        !_active ||
        _loading ||
        _episodePickerOpen ||
        !media.ready ||
        !identical(media, _current)) {
      return;
    }
    final next = media.adjacentEpisode(1);
    if (next != null) unawaited(_selectEpisode(drama, media, media.pick(next)));
  }

  Future<_FeedMedia?> _resumeEpisode(
    Drama drama,
    int token,
    _PlaybackResumePoint resume, {
    bool refresh = false,
  }) => _loadEpisode(
    drama,
    token,
    selection: resume.selection,
    resumeFrom: resume.position,
    playWhenReady: resume.playing,
    refresh: refresh,
  );

  Future<void> _selectEpisode(
    Drama drama,
    _FeedMedia old,
    EpisodePick pick,
  ) async {
    if (!_active ||
        _loading ||
        !identical(_current, old) ||
        (old.seriesId == pick.seriesId && old.episode.number == pick.number)) {
      return;
    }
    final token = ++_loadToken;
    final wasPlaying = old.player.state.playing;
    setState(() => _loading = true);
    var media = await _loadEpisode(
      drama,
      token,
      selection: pick,
      previous: old,
    );
    if (!_isCurrentLoad(token)) return;
    final failed = media == null;
    final resume = _mobileResume;
    if (failed && resume != null) {
      media = await _resumeEpisode(drama, token, resume);
      if (!_isCurrentLoad(token)) return;
    }
    if (media != null) {
      final ready = media;
      setState(() {
        _current = ready;
        _episodeReplacement = null;
        _mobileResume = null;
        ready.ready = true;
        _loading = false;
      });
      if (!old.cancelled.isCompleted) {
        unawaited(_retireMedia(old, afterFrame: true));
      }
      _applyVolume(ready);
      _observePlayback(drama, ready, advanceIfCompleted: !failed);
      if (!failed) return;
    } else {
      if (!old.cancelled.isCompleted &&
          wasPlaying &&
          !old.player.state.playing &&
          !old.player.state.completed) {
        unawaited(old.player.play());
      }
      setState(() {
        _loading = false;
        if (_current == null) _failed.add(drama.id);
      });
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('分集播放失败，请重试')));
  }

  void _discardEpisodeReplacement() {
    final replacement = _episodeReplacement;
    _episodeReplacement = null;
    unawaited(_retireMedia(replacement));
  }

  Future<void> _suspendPlayback() async {
    _loadToken++;
    _loading = false;
    _discardEpisodeReplacement();
    if (isWindowsDesktop) unawaited(_windowsPreloader.cancel());
    final media = _current;
    if (media == null) return;
    if (media.ready) {
      await media.player.pause();
    } else {
      _current = null;
      await _retireMedia(media);
    }
  }

  void _togglePlay() {
    if (!_active || _loading) return;
    final _FeedMedia? media = _current;
    if (media == null) {
      final Drama? drama = _currentDrama();
      if (drama != null && _autoplayAllowed) {
        // 手动点画面时允许对失败的剧再试一次。
        _failed.remove(drama.id);
        unawaited(_ensureCurrent(drama, refresh: true));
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
    if (!_active ||
        _currentDrama()?.id != drama.id ||
        (_loading && _current?.ready == true)) {
      return;
    }
    if (isWindowsDesktop) {
      _browsingDetails = true;
      await _suspendPlayback();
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
    final media = _current;
    int count = media?.episodeCount ?? 0;
    int number = media?.episode.number ?? 1;
    String seriesId = media?.seriesId ?? drama.id;
    if (media?.ready != true || media?.dramaId != drama.id) {
      seriesId = drama.id;
      try {
        final episodes = await ref
            .read(playbackRepositoryProvider)
            .episodes(drama.id);
        if (!mounted || !_active || _currentDrama()?.id != drama.id) return;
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
    _browsingDetails = true;
    final Drama target = count != drama.episodes || seriesId != drama.id
        ? _withEpisodeCount(drama, count, seriesId)
        : drama;
    await _suspendPlayback();
    if (!mounted) return;
    final bool closedBySleepTimer = await openPlayer(
      context,
      target,
      episodeNumber: number,
      assumePlayable: true,
      environment: widget.environment,
    );
    if (!mounted) return;
    _browsingDetails = false;
    // 定时关闭退出的不恢复信息流：否则「已停止播放」的提示下面还在出声。
    if (closedBySleepTimer || !_active) return;
    // 复用正常的恢复路径：已就绪就直接出声并补预加载；预览是在播放页
    // 打开期间才开完流的（或被回收了），也由它重新拉起。
    final Drama? current = _currentDrama();
    if (current == null) {
      return;
    }
    _failed.remove(current.id);
    unawaited(_ensureCurrent(current));
  }

  Drama _withEpisodeCount(Drama drama, int count, String seriesId) {
    return Drama(
      id: seriesId,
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
    final media = _current;
    if (media != null && media.ready) _applyVolume(media);
  }

  void _applyVolume(_FeedMedia media) {
    unawaited(
      media.player.setVolume(_muted ? 0 : 100).catchError((Object _) {}),
    );
  }

  void _resetFeed() {
    _loadToken++;
    _feedGeneration++;
    _discardEpisodeReplacement();
    final _FeedMedia? oldCurrent = _current;
    _current = null;
    _mobileResume = null;
    _failed.clear();
    _initialized = false;
    _autoplayAllowed = false;
    _feed = const [];
    _cursor = '';
    _hasMore = false;
    _loading = false;
    _loadingMore = false;
    _pendingPage = null;
    _pageLoadFailed = false;
    _paging = false;
    _wheelCooldown?.cancel();
    _index = 0;
    unawaited(_retireMedia(oldCurrent));
    if (isWindowsDesktop) unawaited(_windowsPreloader.cancel());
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
      _feed = first.isFallback ? first.items : _rotateFeed(first.items);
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
                final media = _current?.dramaId == drama.id ? _current : null;
                final replacement = _episodeReplacement?.dramaId == drama.id
                    ? _episodeReplacement
                    : null;
                final controls =
                    _active && page == _index && media?.ready == true
                    ? media
                    : null;
                final previous = controls?.adjacentEpisode(-1);
                final next = controls?.adjacentEpisode(1);
                return Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerSignal: _onFeedScroll,
                  onPointerDown: (_) {
                    if (_active && !_feedFocus.hasFocus) {
                      _feedFocus.requestFocus();
                    }
                  },
                  child: WatchFeedPage(
                    drama: drama,
                    episodeCount: media?.episodeCount ?? drama.episodes,
                    player: media?.player,
                    controller: media?.controller,
                    preparingController: replacement?.controller,
                    ready: media?.ready ?? false,
                    episodeNumber: controls?.episode.number,
                    switchingEpisode: _loading,
                    onChooseEpisode: controls == null
                        ? null
                        : () => _showEpisodes(drama, controls),
                    onPreviousEpisode: previous == null
                        ? null
                        : () => _selectEpisode(
                            drama,
                            controls!,
                            controls.pick(previous),
                          ),
                    onNextEpisode: next == null
                        ? null
                        : () => _selectEpisode(
                            drama,
                            controls!,
                            controls.pick(next),
                          ),
                    isLast: page == total - 1 && !_hasMore,
                    onTogglePlay: _togglePlay,
                    onOpenFull: () => _openFull(drama),
                    onPrevious: page > 0 ? () => _changeDrama(-1) : null,
                    onNext: page < total - 1 || _hasMore
                        ? () => _changeDrama(1)
                        : null,
                  ),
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
                              PlaybackControlButton(
                                tooltip: _pageLoadFailed ? '重试加载更多' : '加载更多',
                                onPressed: _loadingMore ? null : _loadMore,
                                icon: Icons.downloading_rounded,
                              ),
                            PlaybackControlButton(
                              tooltip: _muted ? '取消静音' : '静音',
                              onPressed: _toggleMute,
                              icon: _muted
                                  ? Icons.volume_off_outlined
                                  : Icons.volume_up_outlined,
                            ),
                            PlaybackControlButton(
                              tooltip: '换一批',
                              onPressed: _shuffle,
                              icon: Icons.refresh_rounded,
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
    return _frame(
      context,
      Focus(
        focusNode: _feedFocus,
        autofocus: _active,
        canRequestFocus: _active,
        descendantsAreFocusable: _active,
        onKeyEvent: _onFeedKey,
        child: content,
      ),
    );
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
