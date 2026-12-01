import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/local/watch_store.dart';
import '../models/drama.dart';
import '../models/playback.dart';
import '../models/series_detail.dart';
import '../providers/data_providers.dart';
import '../providers/watch_providers.dart';
import '../services/drama_share.dart';
import '../theme/app_colors.dart';
import '../widgets/drama_card.dart';
import '../widgets/episode_button.dart';
import '../widgets/page_header.dart';
import '../widgets/desktop_scope.dart';
import '../widgets/page_layout.dart';
import '../widgets/poster_artwork.dart';
import 'drama_detail_screen.dart';
import 'player_screen.dart';

class DesktopDramaDetail extends ConsumerStatefulWidget {
  const DesktopDramaDetail({super.key, required this.drama});
  final Drama drama;
  @override
  ConsumerState<DesktopDramaDetail> createState() => _DesktopDramaDetailState();
}

class _DesktopDramaDetailState extends ConsumerState<DesktopDramaDetail> {
  static const _episodePreviewLimit = 30;
  static final _episodeCountTag = RegExp(r'^全\s*\d+\s*集$');

  String? _selectedSeason;
  bool _expandedDescription = false;
  bool _allEpisodes = false;

  Widget _tag(String label) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
    decoration: BoxDecoration(
      color: context.colors.surfaceMuted,
      border: Border.all(color: context.colors.hairline),
      borderRadius: BorderRadius.circular(4),
    ),
    child: Text(
      label,
      style: TextStyle(fontSize: 11, color: context.colors.textSecondary),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final asyncDetail = ref.watch(seriesDetailProvider(widget.drama.id));
    final detail = asyncDetail.value;
    final drama = detail?.drama ?? widget.drama;
    final seasonsAsync = ref.watch(seriesSeasonsProvider(widget.drama.id));
    final seasons = seasonsAsync.value ?? const <SeasonInfo>[];
    final history = ref.watch(historyProvider).value ?? <WatchSnapshot>[];
    final ids = {drama.id, ...seasons.map((s) => s.seriesId)};
    final matching = history.where((h) => ids.contains(h.seriesId));
    final latest =
        matching.where((h) => h.isInProgress).firstOrNull ??
        matching.firstOrNull;
    final season =
        seasons
            .where((s) => s.seriesId == (_selectedSeason ?? latest?.seriesId))
            .firstOrNull ??
        seasons.where((s) => s.seriesId == widget.drama.id).firstOrNull ??
        seasons.firstOrNull;
    final activeDrama = dramaForSeason(drama, season);
    final record = history
        .where((h) => h.seriesId == activeDrama.id)
        .firstOrNull;
    final episodesAsync = ref.watch(episodesProvider(activeDrama.id));
    final loadedEpisodes = episodesAsync.asData?.value;
    final episodes =
        !seasonsAsync.isLoading &&
            !episodesAsync.isLoading &&
            loadedEpisodes != null
        ? ([...loadedEpisodes]..sort((a, b) => a.number.compareTo(b.number)))
        : const <EpisodeInfo>[];
    final total = episodes.length;
    final visibleEpisodes = _allEpisodes
        ? episodes
        : episodes.take(_episodePreviewLimit);
    final recordedEpisode = record != null
        ? episodes
              .where((e) => e.number == record.lastEpisodeNumber && e.playable)
              .firstOrNull
        : null;
    final resumeFromHistory = record?.isInProgress == true
        ? recordedEpisode
        : null;
    final resumeEpisode =
        recordedEpisode ?? episodes.where((e) => e.playable).firstOrNull;
    final isFavorite = ref.watch(isFavoriteProvider(drama.id));
    Future<void> play(int number) async {
      if (episodes.where((e) => e.number == number).firstOrNull?.playable !=
          true) {
        return;
      }
      await openPlayer(
        context,
        activeDrama,
        episodeNumber: number,
        assumePlayable: true,
      );
    }

    final playButton = FilledButton.icon(
      onPressed: resumeEpisode == null
          ? null
          : () => play(resumeEpisode.number),
      icon: const Icon(Icons.play_arrow_rounded, size: 20),
      label: Text(
        resumeFromHistory == null
            ? '立即播放'
            : '继续播放 · 第 ${resumeFromHistory.number} 集',
      ),
    );
    final summary = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          drama.title,
          style: const TextStyle(fontSize: 29, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final tag in {...drama.tags, drama.category}.where(
              (t) => t.isNotEmpty && !_episodeCountTag.hasMatch(t.trim()),
            ))
              _tag(tag),
            if (total > 0) _tag('全 $total 集'),
          ],
        ),
        if (drama.description.isNotEmpty) ...[
          const SizedBox(height: 14),
          Text(
            drama.description,
            maxLines: _expandedDescription ? null : 3,
            overflow: _expandedDescription ? null : TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              height: 1.8,
              color: colors.textSecondary,
            ),
          ),
          if (drama.description.length > 100)
            TextButton(
              onPressed: () =>
                  setState(() => _expandedDescription = !_expandedDescription),
              child: Text(
                _expandedDescription ? '收起简介' : '展开简介',
                style: const TextStyle(fontSize: 11),
              ),
            ),
        ],
        if (record != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              '上次看到第 ${record.lastEpisodeNumber} 集 · ${record.percentLabel}',
              style: TextStyle(fontSize: 12, color: colors.textSecondary),
            ),
          ),
        const SizedBox(height: 18),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            playButton,
            OutlinedButton.icon(
              onPressed: () => ref
                  .read(favoritesProvider.notifier)
                  .toggleFavorite(snapshotFromDrama(drama)),
              icon: Icon(
                isFavorite ? Icons.favorite : Icons.favorite_border,
                size: 18,
              ),
              label: Text(isFavorite ? '已收藏' : '收藏'),
            ),
            IconButton(
              tooltip: '分享',
              onPressed: () => DramaShare.share(context, drama.title),
              icon: const Icon(Icons.ios_share_rounded, size: 19),
            ),
          ],
        ),
      ],
    );
    final related = detail?.recommend ?? <Drama>[];
    return Scaffold(
      backgroundColor: colors.page,
      body: Column(
        children: [
          if (DesktopScope.maybeOf(context) == null)
            const PageHeader(title: '剧集详情'),
          Expanded(
            child: LayoutBuilder(
              builder: (context, bounds) {
                final horizontal = horizontalPagePadding(context);
                final width = bounds.maxWidth - horizontal * 2;
                return SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(horizontal, 27, horizontal, 35),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: width >= 600 ? 190 : 100,
                            child: AspectRatio(
                              aspectRatio: 3 / 4,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: PosterArtwork(
                                  drama: drama,
                                  variant: PosterVariant.full,
                                ),
                              ),
                            ),
                          ),
                          SizedBox(width: width >= 600 ? 30 : 16),
                          Expanded(child: summary),
                        ],
                      ),
                      if (asyncDetail.hasError)
                        Padding(
                          padding: const EdgeInsets.only(top: 18),
                          child: TextButton.icon(
                            onPressed: () => ref.invalidate(
                              seriesDetailProvider(widget.drama.id),
                            ),
                            icon: const Icon(Icons.refresh),
                            label: const Text('详情加载失败，重试'),
                          ),
                        ),
                      const SizedBox(height: 26),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: colors.surface,
                          border: Border.all(color: colors.hairline),
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              '选集',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (!seasonsAsync.isLoading &&
                                seasons.length > 1 &&
                                (!episodesAsync.isLoading ||
                                    _selectedSeason != null))
                              Padding(
                                padding: const EdgeInsets.only(top: 14),
                                child: Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    for (final s in seasons)
                                      ChoiceChip(
                                        label: Text(
                                          s.index > 0
                                              ? '第 ${s.index} 季'
                                              : s.title,
                                        ),
                                        selected: s.seriesId == activeDrama.id,
                                        onSelected: (selected) {
                                          if (!selected) return;
                                          setState(() {
                                            _selectedSeason = s.seriesId;
                                            _allEpisodes = false;
                                          });
                                        },
                                      ),
                                  ],
                                ),
                              ),
                            const SizedBox(height: 16),
                            if (seasonsAsync.hasError &&
                                !seasonsAsync.isLoading)
                              TextButton(
                                onPressed: () => ref.invalidate(
                                  seriesSeasonsProvider(widget.drama.id),
                                ),
                                child: const Text('季列表加载失败，重试'),
                              ),
                            if (episodes.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: Wrap(
                                  spacing: 18,
                                  runSpacing: 6,
                                  children: [
                                    Text(
                                      '${visibleEpisodes.first.number}–${visibleEpisodes.last.number} 集 · 共 $total 集',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: colors.textSecondary,
                                      ),
                                    ),
                                    if (resumeFromHistory != null)
                                      Text(
                                        '续播第 ${resumeFromHistory.number} 集',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: colors.brand,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            if (seasonsAsync.isLoading)
                              const LinearProgressIndicator(
                                semanticsLabel: '正在加载季列表',
                              )
                            else if (episodesAsync.isLoading)
                              const LinearProgressIndicator(
                                semanticsLabel: '正在加载分集',
                              )
                            else if (episodesAsync.hasError)
                              TextButton(
                                onPressed: () => ref.invalidate(
                                  episodesProvider(activeDrama.id),
                                ),
                                child: const Text('分集加载失败，重试'),
                              )
                            else if (episodes.isEmpty)
                              Text(
                                '该季暂未开播',
                                style: TextStyle(color: colors.textSecondary),
                              )
                            else
                              LayoutBuilder(
                                builder: (context, box) {
                                  final columns = (box.maxWidth / 80)
                                      .floor()
                                      .clamp(4, 10);
                                  final buttonWidth =
                                      (box.maxWidth - (columns - 1) * 8) /
                                      columns;
                                  return Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: [
                                      for (final episode in visibleEpisodes)
                                        EpisodeButton(
                                          number: episode.number,
                                          selected:
                                              episode.number ==
                                              resumeEpisode?.number,
                                          enabled: episode.playable,
                                          width: buttonWidth,
                                          onPressed: () => play(episode.number),
                                        ),
                                    ],
                                  );
                                },
                              ),
                            if (!_allEpisodes && total > _episodePreviewLimit)
                              Center(
                                child: TextButton(
                                  onPressed: () =>
                                      setState(() => _allEpisodes = true),
                                  child: Text('展开全部 $total 集'),
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (related.isNotEmpty) ...[
                        const SizedBox(height: 28),
                        Text(
                          detail?.recommendTitle ?? '你可能也喜欢',
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 14),
                        LayoutBuilder(
                          builder: (context, box) {
                            final columns = dramaGridColumns(box.maxWidth);
                            final cardWidth =
                                (box.maxWidth - (columns - 1) * 16) / columns;
                            return Wrap(
                              spacing: 16,
                              runSpacing: 18,
                              children: [
                                for (final d in related.take(columns * 2))
                                  SizedBox(
                                    width: cardWidth,
                                    height:
                                        cardWidth * 4 / 3 +
                                        dramaCardTextHeight(context),
                                    child: DramaCard(
                                      drama: d,
                                      onTap: () => openDramaDetail(context, d),
                                    ),
                                  ),
                              ],
                            );
                          },
                        ),
                      ],
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
