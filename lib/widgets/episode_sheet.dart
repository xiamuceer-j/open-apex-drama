import 'package:flutter/material.dart';

import '../data/remote/openhongguo_service.dart';
import '../models/playback.dart';
import '../models/series_detail.dart';
import '../theme/app_colors.dart';
import 'desktop_scope.dart';
import 'episode_button.dart';
import 'player_sheet_header.dart';

/// 点季切换分集列表，选中分集后才返回季和集号。
class EpisodeSheet extends StatefulWidget {
  const EpisodeSheet({
    super.key,
    required this.episodes,
    required this.current,
    this.seasons = const [],
    this.loadSeasons,
    required this.currentSeriesId,
    required this.loadEpisodes,
  });

  /// 当前播放季的分集（首屏直接复用，不重复请求）。
  final List<EpisodeInfo> episodes;
  final int current;

  /// 多季剧的季列表；不足两季时不显示季行。
  final List<SeasonInfo> seasons;
  final Future<List<SeasonInfo>> Function()? loadSeasons;
  final String currentSeriesId;

  /// 按季拉分集；点其他季时按需调用。
  final Future<List<EpisodeInfo>> Function(String seriesId) loadEpisodes;

  @override
  State<EpisodeSheet> createState() => _EpisodeSheetState();
}

class _EpisodeSheetState extends State<EpisodeSheet> {
  late String _seriesId = widget.currentSeriesId;
  late List<EpisodeInfo> _episodes = widget.episodes;
  late Future<List<SeasonInfo>>? _seasonsFuture = widget.loadSeasons == null
      ? null
      : Future.sync(widget.loadSeasons!);
  bool _loading = false;
  String? _error;

  /// 季切换请求序号：连点多个季时只认最后一次的结果。
  int _seasonToken = 0;

  @override
  void initState() {
    super.initState();
    if (_episodes.isEmpty) {
      _loading = true;
      _loadEpisodes(_seriesId, _seasonToken);
    }
  }

  Future<void> _selectSeason(SeasonInfo season) async {
    if (season.seriesId == _seriesId && (_loading || _error == null)) {
      return;
    }
    final int token = ++_seasonToken;
    if (season.seriesId == widget.currentSeriesId) {
      setState(() {
        _seriesId = widget.currentSeriesId;
        _episodes = widget.episodes;
        _error = null;
        _loading = false;
      });
      return;
    }
    final bool empty = season.episodeCount <= 0;
    setState(() {
      _seriesId = season.seriesId;
      _episodes = const <EpisodeInfo>[];
      _error = empty ? '该季暂未开播，敬请期待' : null;
      _loading = !empty;
    });
    if (empty) {
      return;
    }
    await _loadEpisodes(season.seriesId, token);
  }

  Future<void> _loadEpisodes(String seriesId, int token) async {
    try {
      final List<EpisodeInfo> list = await widget.loadEpisodes(seriesId);
      if (!mounted || token != _seasonToken) {
        return;
      }
      setState(() {
        _episodes = list;
        _loading = false;
        _error = list.isEmpty ? '该季暂未开播，敬请期待' : null;
      });
    } catch (error) {
      if (!mounted || token != _seasonToken) {
        return;
      }
      setState(() {
        _loading = false;
        _error = error is ApiException ? error.userMessage : '分集加载失败，请重试';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final future = _seasonsFuture;
    if (future == null) return _buildSheet(context);
    return FutureBuilder<List<SeasonInfo>>(
      future: future,
      builder: _buildSheet,
    );
  }

  Widget _buildSheet(
    BuildContext context, [
    AsyncSnapshot<List<SeasonInfo>>? snapshot,
  ]) {
    final double maxHeight = MediaQuery.sizeOf(context).height * 0.62;
    final bool sameSeason = _seriesId == widget.currentSeriesId;
    final seasons = snapshot?.data ?? widget.seasons;
    final loadingSeasons =
        snapshot != null && snapshot.connectionState != ConnectionState.done;
    final seasonsFailed = snapshot?.hasError ?? false;
    final String subtitle = loadingSeasons || _loading
        ? '加载中'
        : seasonsFailed
        ? '季列表加载失败'
        : _episodes.isEmpty
        ? '暂无分集'
        : '共${_episodes.length}集';
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            PlayerSheetHeader(title: '选集', subtitle: subtitle),
            if (!loadingSeasons && !seasonsFailed && seasons.length > 1)
              SizedBox(
                height: 40,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  itemCount: seasons.length,
                  separatorBuilder: (BuildContext _, int _) =>
                      const SizedBox(width: 8),
                  itemBuilder: (BuildContext context, int index) {
                    final SeasonInfo season = seasons[index];
                    final bool selected = season.seriesId == _seriesId;
                    return Material(
                      color: selected
                          ? AppTokens.immersiveAccent
                          : Colors.white.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(8),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        // 只切换列表，不换播放画面；选集后再一起切。
                        onTap: () => _selectSeason(season),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Center(
                            child: Text(
                              season.index > 0
                                  ? '第${season.index}季'
                                  : season.title,
                              style: TextStyle(
                                fontSize: 12.5,
                                height: 1.1,
                                fontWeight: selected
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: selected
                                    ? Colors.white
                                    : Colors.white.withValues(alpha: 0.78),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            Flexible(
              child: loadingSeasons && !_loading
                  ? _loadingIndicator('正在加载季列表')
                  : seasonsFailed
                  ? SizedBox(
                      height: 110,
                      child: Center(
                        child: TextButton(
                          onPressed: () => setState(() {
                            _seasonsFuture = Future.sync(widget.loadSeasons!);
                          }),
                          child: const Text('重试'),
                        ),
                      ),
                    )
                  : _buildBody(context, sameSeason),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context, bool sameSeason) {
    if (_loading) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [_loadingIndicator('正在加载分集'), const Text('正在加载分集…')],
      );
    }
    if (_error != null) {
      return _hint(_error!);
    }
    if (_episodes.isEmpty) {
      return _hint('分集还在加载，请稍候…');
    }
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints box) {
        // 格子尺寸随弹层宽度收紧：桌面宽弹层 10 列、
        // 中等 7 列、手机 5 列，避免百集面板被巨格撑爆。
        final double width = box.maxWidth;
        final int columns = width >= 560 ? 10 : (width >= 380 ? 7 : 5);
        return GridView.builder(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: 7,
            crossAxisSpacing: 7,
            childAspectRatio: 1.6,
          ),
          itemCount: _episodes.length,
          itemBuilder: (BuildContext context, int index) {
            final EpisodeInfo episode = _episodes[index];
            final bool selected =
                sameSeason && episode.number == widget.current;
            // 服务端禁止播放的分集不可选，避免点了才失败。
            final bool enabled = episode.playable;
            if (isWindowsDesktop) {
              return EpisodeButton(
                number: episode.number,
                selected: selected,
                enabled: enabled,
                onPressed: () => Navigator.of(context).pop(
                  EpisodePick(
                    seriesId: _seriesId,
                    number: episode.number,
                    episodes: _episodes,
                  ),
                ),
              );
            }
            return Material(
              color: !enabled
                  ? Colors.white.withValues(alpha: 0.04)
                  : selected
                  ? AppTokens.immersiveAccent
                  : Colors.white.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(7),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: enabled
                    ? () => Navigator.of(context).pop(
                        EpisodePick(
                          seriesId: _seriesId,
                          number: episode.number,
                          episodes: _episodes,
                        ),
                      )
                    : null,
                child: Center(
                  child: Text(
                    '${episode.number}',
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.1,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: !enabled
                          ? Colors.white.withValues(alpha: 0.30)
                          : selected
                          ? Colors.white
                          : Colors.white.withValues(alpha: 0.78),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _loadingIndicator(String label) => SizedBox(
    height: 110,
    child: Center(
      child: SizedBox.square(
        dimension: 24,
        child: CircularProgressIndicator(strokeWidth: 2, semanticsLabel: label),
      ),
    ),
  );

  Widget _hint(String message) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 28),
      child: Text(
        message,
        style: TextStyle(
          fontSize: 12.5,
          color: Colors.white.withValues(alpha: 0.52),
        ),
      ),
    );
  }
}

/// 分集选择，包含已加载的季列表供随心看上下集切换。
class EpisodePick {
  const EpisodePick({
    required this.seriesId,
    required this.number,
    required this.episodes,
  });

  final String seriesId;
  final int number;
  final List<EpisodeInfo> episodes;
}
