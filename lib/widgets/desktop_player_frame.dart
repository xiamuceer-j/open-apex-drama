import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';

import '../models/playback.dart';
import '../models/series_detail.dart';
import '../theme/app_theme.dart';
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
    this.onNavigate,
    this.onHover,
  });
  final Widget media;
  final Widget panel;
  final bool immersive;
  final bool panelOpen;
  final VoidCallback onTogglePanel;
  final ValueChanged<int>? onNavigate;
  final ValueChanged<PointerHoverEvent>? onHover;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final showPanel = !immersive && bounds.maxWidth >= 1000 && panelOpen;
      return MouseRegion(
        onHover: onHover,
        child: Row(
          children: [
            SizedBox(
              width: immersive ? 0 : 70,
              child: Offstage(
                offstage: immersive,
                child: ColoredBox(
                  color: const Color(0xFF17191F),
                  child: Column(
                    children: [
                      const SizedBox(height: 18),
                      IconButton(
                        tooltip: '退出播放',
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(
                          Icons.arrow_back,
                          color: Colors.white70,
                        ),
                      ),
                      if (onNavigate != null) ...[
                        for (final item in [
                          (0, '首页', Icons.home_outlined),
                          (1, '剧库', Icons.grid_view),
                          (4, '随心看', Icons.play_circle_outline),
                          (5, '我的片库', Icons.video_library_outlined),
                        ])
                          IconButton(
                            tooltip: item.$2,
                            onPressed: () => onNavigate!(item.$1),
                            icon: Icon(item.$3, color: Colors.white70),
                          ),
                      ],
                      const Spacer(),
                      IconButton(
                        tooltip: panelOpen ? '关闭选集面板' : '展开选集面板',
                        onPressed: onTogglePanel,
                        icon: const Icon(
                          Icons.view_sidebar_outlined,
                          color: Colors.white70,
                        ),
                      ),
                      const SizedBox(height: 18),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(child: media),
            Offstage(
              offstage: !showPanel,
              child: SizedBox(width: 262, child: panel),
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
  List<SeasonInfo> _seasons = [];
  SeasonInfo? _selected;
  List<EpisodeInfo>? _alternate;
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
    final sameSeason =
        _selected == null || _selected!.seriesId == widget.seriesId;
    final episodes = sameSeason
        ? widget.episodes
        : (_alternate ?? <EpisodeInfo>[]);
    return Theme(
      data: AppTheme.dark,
      child: Material(
        color: const Color(0xFF20232B),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 15, 6, 4),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      '选集',
                      style: TextStyle(
                        fontSize: 18,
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
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                children: [
                  Text(
                    widget.title,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (_seasons.length > 1)
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final season in _seasons)
                          ChoiceChip(
                            label: Text('第 ${season.index} 季'),
                            selected:
                                season.seriesId ==
                                (_selected?.seriesId ?? widget.seriesId),
                            onSelected: (_) => _select(season),
                          ),
                      ],
                    ),
                  const SizedBox(height: 14),
                  if (_loading)
                    const LinearProgressIndicator()
                  else if (_failed)
                    TextButton(
                      onPressed: () => _select(_selected!),
                      child: const Text('加载失败，重试'),
                    )
                  else if (episodes.isEmpty)
                    const Text('暂无可播放分集', style: TextStyle(fontSize: 12))
                  else
                    LayoutBuilder(
                      builder: (context, bounds) {
                        final columns =
                            MediaQuery.textScalerOf(context).scale(14) > 20
                            ? 3
                            : 4;
                        final width =
                            (bounds.maxWidth - (columns - 1) * 8) / columns;
                        return Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final e in episodes)
                              EpisodeButton(
                                number: e.number,
                                selected:
                                    sameSeason && e.number == widget.current,
                                enabled: e.playable,
                                width: width,
                                onPressed: () => widget.onPick(
                                  sameSeason ? null : _selected,
                                  e.number,
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  const SizedBox(height: 18),
                ],
              ),
            ),
            SwitchListTile(
              title: const Text('自动播放下一集', style: TextStyle(fontSize: 12)),
              value: widget.autoPlay,
              onChanged: (_) => widget.onToggleAutoPlay(),
            ),
          ],
        ),
      ),
    );
  }
}
