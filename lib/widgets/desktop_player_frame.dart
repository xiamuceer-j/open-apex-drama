import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';

import '../models/playback.dart';
import '../models/series_detail.dart';
import '../theme/app_theme.dart';
import '../theme/app_colors.dart';
import 'episode_button.dart';

/// The media child always occupies the same slot, including full screen and
/// compact windows. Width changes never replace its controller or output.
class DesktopPlayerFrame extends StatelessWidget {
  const DesktopPlayerFrame({
    super.key,
    required this.media,
    required this.panel,
    required this.immersive,
    required this.panelOpen,
    required this.onTogglePanel,
    this.panelWidth = defaultPanelWidth,
    this.onPanelResize,
    this.onNavigate,
    this.onHover,
    this.header,
  });
  final Widget media;
  final Widget panel;
  final bool immersive;
  final bool panelOpen;
  final VoidCallback onTogglePanel;
  final double panelWidth;
  final ValueChanged<double>? onPanelResize;
  final ValueChanged<int>? onNavigate;
  final ValueChanged<PointerHoverEvent>? onHover;
  final Widget? header;

  static const double panelBreakpoint = 1000;
  static const double defaultPanelWidth = 340;
  static const double _minPanelWidth = 280;
  static const double _maxPanelWidth = 520;
  static const double _resizeHandleWidth = 8;
  static const double navigationWidth = 70;

  static double clampPanelWidth(double width, double windowWidth) {
    final double available =
        windowWidth - navigationWidth - _resizeHandleWidth - 500;
    return width
        .clamp(_minPanelWidth, available.clamp(_minPanelWidth, _maxPanelWidth))
        .toDouble();
  }

  static double sidebarWidth(double width, double windowWidth) =>
      clampPanelWidth(width, windowWidth) + _resizeHandleWidth;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final showPanel =
          !immersive && bounds.maxWidth >= panelBreakpoint && panelOpen;
      final width = clampPanelWidth(panelWidth, bounds.maxWidth);
      return MouseRegion(
        onHover: onHover,
        child: Row(
          children: [
            SizedBox(
              width: immersive ? 0 : navigationWidth,
              child: Offstage(
                offstage: immersive,
                child: ColoredBox(
                  color: context.colors.navBar,
                  child: Column(
                    children: [
                      const SizedBox(height: 22),
                      Image.asset(
                        'assets/images/logo.png',
                        width: 28,
                        height: 28,
                      ),
                      const SizedBox(height: 22),
                      if (onNavigate != null) ...[
                        for (final item in [
                          (0, '首页', Icons.home_outlined),
                          (1, '剧库', Icons.grid_view),
                          (2, '排行榜', Icons.bar_chart_rounded),
                          (3, '最近更新', Icons.update_rounded),
                          (4, '随心看', Icons.play_circle_outline),
                          (5, '我的片库', Icons.video_library_outlined),
                        ])
                          IconButton(
                            tooltip: item.$2,
                            onPressed: () => onNavigate!(item.$1),
                            icon: Icon(
                              item.$3,
                              color: context.colors.textSecondary,
                            ),
                          ),
                      ],
                      const Spacer(),
                      if (onNavigate != null)
                        IconButton(
                          tooltip: '设置',
                          onPressed: () => onNavigate!(6),
                          icon: Icon(
                            Icons.settings_outlined,
                            color: context.colors.textSecondary,
                          ),
                        ),
                      const SizedBox(height: 18),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: Column(
                children: [
                  SizedBox(
                    height: immersive || header == null ? 0 : 55,
                    child: Offstage(offstage: immersive, child: header),
                  ),
                  Expanded(
                    child: Row(
                      children: [
                        Expanded(child: media),
                        if (showPanel && onPanelResize != null)
                          Tooltip(
                            message: '拖动调整选集栏宽度',
                            child: MouseRegion(
                              cursor: SystemMouseCursors.resizeLeftRight,
                              child: GestureDetector(
                                key: const ValueKey('desktop-panel-resize'),
                                behavior: HitTestBehavior.opaque,
                                dragStartBehavior: DragStartBehavior.down,
                                onHorizontalDragUpdate: (details) {
                                  final frame =
                                      context.findRenderObject()! as RenderBox;
                                  final pointer = frame.globalToLocal(
                                    details.globalPosition,
                                  );
                                  onPanelResize!(
                                    clampPanelWidth(
                                      bounds.maxWidth -
                                          pointer.dx -
                                          _resizeHandleWidth / 2,
                                      bounds.maxWidth,
                                    ),
                                  );
                                },
                                child: SizedBox(
                                  width: _resizeHandleWidth,
                                  height: double.infinity,
                                  child: Center(
                                    child: Container(
                                      width: 2,
                                      height: 48,
                                      color: Colors.white24,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        Offstage(
                          offstage: !showPanel,
                          child: SizedBox(width: width, child: panel),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );
}

class DesktopEpisodePanel extends StatefulWidget {
  const DesktopEpisodePanel({
    super.key,
    required this.title,
    required this.seriesId,
    required this.current,
    required this.episodes,
    required this.loadSeasons,
    required this.loadEpisodes,
    required this.onPick,
    required this.onClose,
    required this.autoPlay,
    required this.onToggleAutoPlay,
  });
  final String title;
  final String seriesId;
  final int current;
  final List<EpisodeInfo> episodes;
  final Future<List<SeasonInfo>> Function() loadSeasons;
  final Future<List<EpisodeInfo>> Function(String) loadEpisodes;
  final void Function(SeasonInfo?, int) onPick;
  final VoidCallback onClose;
  final bool autoPlay;
  final VoidCallback onToggleAutoPlay;
  @override
  State<DesktopEpisodePanel> createState() => _DesktopEpisodePanelState();
}

class _DesktopEpisodePanelState extends State<DesktopEpisodePanel> {
  static const int _rangeSize = 50;
  List<SeasonInfo> _seasons = [];
  SeasonInfo? _selected;
  List<EpisodeInfo>? _alternate;
  int? _episodeRange;
  final _activeRangeKey = GlobalKey();
  (String, int)? _lastVisibleRange;
  bool _loading = false;
  bool _failed = false;
  int _token = 0;
  @override
  void initState() {
    super.initState();
    _loadSeasons();
  }

  Future<void> _loadSeasons() async {
    final seasons = await widget.loadSeasons();
    if (mounted) setState(() => _seasons = seasons);
  }

  @override
  void didUpdateWidget(covariant DesktopEpisodePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.seriesId != widget.seriesId ||
        (oldWidget.current != widget.current &&
            (_selected == null || _selected!.seriesId == widget.seriesId))) {
      _episodeRange = null;
    }
    if (oldWidget.seriesId != widget.seriesId) {
      _token++;
      _selected = null;
      _alternate = null;
      _loading = false;
      _failed = false;
    }
  }

  Future<void> _select(SeasonInfo season) async {
    final token = ++_token;
    setState(() {
      _selected = season;
      _episodeRange = null;
      _alternate = null;
      _loading = season.seriesId != widget.seriesId;
      _failed = false;
    });
    if (!_loading) return;
    try {
      final episodes = await widget.loadEpisodes(season.seriesId);
      if (mounted && token == _token) {
        setState(() {
          _alternate = episodes;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted && token == _token) {
        setState(() {
          _failed = true;
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(12) / 12;
    final sameSeason =
        _selected == null || _selected!.seriesId == widget.seriesId;
    final episodes = sameSeason
        ? widget.episodes
        : (_alternate ?? <EpisodeInfo>[]);
    final ordered = [...episodes]
      ..sort((left, right) => left.number.compareTo(right.number));
    final ranges = <int, List<EpisodeInfo>>{};
    for (final episode in ordered) {
      (ranges[_rangeFor(episode.number)] ??= []).add(episode);
    }
    final preferredRange =
        _episodeRange ?? (sameSeason ? _rangeFor(widget.current) : null);
    final range = ranges.containsKey(preferredRange)
        ? preferredRange!
        : ranges.isEmpty
        ? 0
        : ranges.keys.first;
    final visibleEpisodes = ranges[range] ?? const <EpisodeInfo>[];
    final rangeIdentity = ranges.isEmpty
        ? null
        : (_selected?.seriesId ?? widget.seriesId, range);
    if (_lastVisibleRange != rangeIdentity) {
      _lastVisibleRange = rangeIdentity;
      // Follow resumed playback/range changes without overriding manual scrolling.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _lastVisibleRange != rangeIdentity) return;
        final rangeContext = _activeRangeKey.currentContext;
        if (rangeContext != null) {
          Scrollable.ensureVisible(rangeContext, alignment: .5);
        }
      });
    }
    return Theme(
      data: AppTheme.dark,
      child: Material(
        color: const Color(0xFF15171C),
        child: LayoutBuilder(
          builder: (context, bounds) => Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 15, 6, 4),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        '剧集',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '收起选集',
                      onPressed: widget.onClose,
                      icon: const Icon(Icons.close, size: 19),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.white60,
                        ),
                      ),
                      if (_seasons.length > 1) ...[
                        const SizedBox(height: 10),
                        const Text(
                          '选季',
                          style: TextStyle(fontSize: 12, color: Colors.white60),
                        ),
                        const SizedBox(height: 4),
                        SizedBox(
                          height: math.min(
                            120,
                            bounds.maxHeight * .22 / math.max(1, textScale),
                          ),
                          child: SingleChildScrollView(
                            key: const ValueKey('desktop-season-list'),
                            primary: false,
                            child: Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              children: [
                                for (final season in _seasons)
                                  ChoiceChip(
                                    label: Text('第 ${season.index} 季'),
                                    selected:
                                        season.seriesId ==
                                        (_selected?.seriesId ??
                                            widget.seriesId),
                                    onSelected:
                                        (_loading && _selected == season)
                                        ? null
                                        : (_) => _select(season),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        const Divider(height: 16),
                      ] else
                        const SizedBox(height: 10),
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              '选集',
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.white60,
                              ),
                            ),
                          ),
                          if (sameSeason && episodes.isNotEmpty)
                            Text(
                              '正在看 ${widget.current}',
                              style: const TextStyle(
                                fontSize: 11,
                                color: Color(0xFFEF7183),
                              ),
                            ),
                        ],
                      ),
                      SizedBox(
                        height: 80,
                        child: SingleChildScrollView(
                          key: const ValueKey('desktop-episode-ranges'),
                          primary: false,
                          child: Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              for (final index in ranges.keys)
                                ChoiceChip(
                                  key: index == range ? _activeRangeKey : null,
                                  showCheckmark: false,
                                  materialTapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  visualDensity: VisualDensity.compact,
                                  label: Text(
                                    '${index * _rangeSize + 1}–${math.min((index + 1) * _rangeSize, ordered.last.number)}',
                                  ),
                                  selected: index == range,
                                  onSelected: (_) =>
                                      setState(() => _episodeRange = index),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Expanded(
                        child: _loading
                            ? const Align(
                                alignment: Alignment.topCenter,
                                child: LinearProgressIndicator(),
                              )
                            : _failed
                            ? Align(
                                alignment: Alignment.topLeft,
                                child: TextButton(
                                  onPressed: () => _select(_selected!),
                                  child: const Text('加载失败，重试'),
                                ),
                              )
                            : visibleEpisodes.isEmpty
                            ? const Align(
                                alignment: Alignment.topLeft,
                                child: Text(
                                  '暂无可播放分集',
                                  style: TextStyle(fontSize: 12),
                                ),
                              )
                            : LayoutBuilder(
                                builder: (context, gridBounds) {
                                  final minCell =
                                      MediaQuery.textScalerOf(context)
                                              .scale(14) >
                                          20
                                      ? 62.0
                                      : 36.0;
                                  final columns =
                                      ((gridBounds.maxWidth + 8) /
                                              (minCell + 8))
                                          .floor()
                                          .clamp(1, 10);
                                  return GridView.builder(
                                    key: ValueKey((
                                      _selected?.seriesId ?? widget.seriesId,
                                      range,
                                    )),
                                    primary: false,
                                    padding: const EdgeInsets.only(bottom: 8),
                                    gridDelegate:
                                        SliverGridDelegateWithFixedCrossAxisCount(
                                          crossAxisCount: columns,
                                          mainAxisExtent: 40,
                                          crossAxisSpacing: 8,
                                          mainAxisSpacing: 8,
                                        ),
                                    itemCount: visibleEpisodes.length,
                                    itemBuilder: (context, index) {
                                      final episode = visibleEpisodes[index];
                                      return EpisodeButton(
                                        number: episode.number,
                                        selected:
                                            sameSeason &&
                                            episode.number == widget.current,
                                        enabled: episode.playable,
                                        onPressed: () => widget.onPick(
                                          sameSeason ? null : _selected,
                                          episode.number,
                                        ),
                                      );
                                    },
                                  );
                                },
                              ),
                      ),
                      const Divider(height: 1),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          '自动播放下一集',
                          style: TextStyle(fontSize: 12),
                        ),
                        value: widget.autoPlay,
                        onChanged: (_) => widget.onToggleAutoPlay(),
                      ),
                      if (bounds.maxHeight >= 510 * math.max(1, textScale))
                        const Text(
                          '空格：播放 / 暂停\n← →：快退 / 快进\nPageUp / PageDown：切换剧集',
                          style: TextStyle(
                            fontSize: 10,
                            height: 1.9,
                            color: Colors.white60,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static int _rangeFor(int episode) => math.max(0, (episode - 1) ~/ _rangeSize);
}
