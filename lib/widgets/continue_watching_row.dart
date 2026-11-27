import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/local/watch_store.dart';
import '../providers/watch_providers.dart';
import '../screens/player_screen.dart';
import '../theme/app_colors.dart';
import 'poster_artwork.dart';

/// Compact resume cards backed by saved progress, never sample progress.
class ContinueWatchingRow extends ConsumerWidget {
  const ContinueWatchingRow({super.key, this.showAll = false});
  final bool showAll;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entries = ref.watch(continueWatchingProvider);
    if (entries.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, bounds) {
        final columns = (bounds.maxWidth / 290).floor().clamp(1, 3);
        final width = (bounds.maxWidth - (columns - 1) * 14) / columns;
        return Wrap(
          spacing: 14,
          runSpacing: 14,
          children: [
            for (final entry in showAll ? entries : entries.take(columns))
              SizedBox(
                width: width,
                child: _ResumeCard(entry: entry),
              ),
          ],
        );
      },
    );
  }
}

class _ResumeCard extends StatelessWidget {
  const _ResumeCard({required this.entry});
  final WatchSnapshot entry;
  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final seconds = entry.progressSeconds;
    final time =
        '${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(9),
        side: BorderSide(color: colors.hairline),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        onTap: () => openPlayer(
          context,
          entry.toDrama(),
          episodeNumber: entry.lastEpisodeNumber,
        ),
        child: Padding(
          padding: const EdgeInsets.all(13),
          child: Row(
            children: [
              SizedBox(
                width: 60,
                height: 80,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(5),
                  child: PosterArtwork(drama: entry.toDrama()),
                ),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      '第 ${entry.lastEpisodeNumber} 集 · 已观看 $time',
                      style: TextStyle(
                        fontSize: 11,
                        color: colors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 12),
                    LinearProgressIndicator(
                      value: entry.progressFraction,
                      minHeight: 3,
                      borderRadius: BorderRadius.circular(3),
                    ),
                    const SizedBox(height: 7),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '继续观看',
                          style: TextStyle(
                            fontSize: 11,
                            color: colors.textSecondary,
                          ),
                        ),
                        Icon(
                          Icons.play_arrow_outlined,
                          size: 17,
                          color: colors.brand,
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
