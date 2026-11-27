import 'package:flutter/material.dart';

import '../models/drama.dart';
import '../theme/app_colors.dart';
import 'poster_artwork.dart';
import 'desktop_scope.dart';

class DramaCard extends StatefulWidget {
  const DramaCard({
    super.key,
    required this.drama,
    required this.onTap,
    this.showBadge = true,
  });

  final Drama drama;
  final VoidCallback onTap;
  final bool showBadge;

  @override
  State<DramaCard> createState() => _DramaCardState();
}

class _DramaCardState extends State<DramaCard> {
  bool _hovered = false;
  bool _focused = false;
  Drama get drama => widget.drama;
  bool get showBadge => widget.showBadge;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    // 真实数据可能没有评分（rating<=0）与在追数（viewers 为空），此时隐藏。
    final String metaLine = isWindowsDesktop
        ? {
            drama.category,
            ...drama.tags,
          }.where((t) => t.isNotEmpty).take(2).join(' · ')
        : drama.rating > 0
        ? '${drama.ratingLabel}分 · ${drama.category}'
        : drama.category;
    return Semantics(
      button: true,
      label:
          '${drama.title}，${drama.metaLabel}'
          '${drama.seasonCount > 1 ? '，共${drama.seasonCount}季' : ''}'
          '${drama.rating > 0 ? '，评分${drama.ratingLabel}' : ''}',
      child: Tooltip(
        message: '查看详情：${drama.title}',
        child: InkWell(
          onTap: widget.onTap,
          onHover: (value) => setState(() => _hovered = value),
          onFocusChange: (value) => setState(() => _focused = value),
          borderRadius: BorderRadius.circular(isWindowsDesktop ? 8 : 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              _PosterFrame(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  transform: Matrix4.translationValues(
                    0,
                    isWindowsDesktop && (_hovered || _focused) ? -3 : 0,
                    0,
                  ),
                  width: double.infinity,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(
                      isWindowsDesktop ? 8 : 12,
                    ),
                    border: isWindowsDesktop
                        ? null
                        : Border.all(
                            color: colors.hairline.withValues(alpha: 0.7),
                            width: 0.8,
                          ),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(
                      isWindowsDesktop ? 8 : 12,
                    ),
                    child: Stack(
                      fit: StackFit.expand,
                      children: <Widget>[
                        PosterArtwork(drama: drama),
                        if (showBadge && drama.badge != null)
                          Positioned(
                            top: 7,
                            left: 7,
                            child: _Tag(
                              label: drama.badge!,
                              background: colors.brandStrong,
                              foreground: colors.onBrand,
                            ),
                          ),
                        // 上游 episodeCount 缺失（0）时隐藏角标，避免「全0集」。
                        if (showBadge && drama.episodes > 0)
                          Positioned(
                            left: 7,
                            bottom: 7,
                            child: _Tag(
                              label: '全${drama.episodes}集',
                              background: Colors.black.withValues(alpha: 0.52),
                              foreground: Colors.white.withValues(alpha: 0.92),
                            ),
                          ),
                        // 多季剧在卡片上直接标总季数，避免用户以为只搜到一季。
                        if (showBadge && drama.seasonCount > 1)
                          Positioned(
                            right: 7,
                            bottom: 7,
                            child: _Tag(
                              label: '共${drama.seasonCount}季',
                              background: colors.brandStrong,
                              foreground: colors.onBrand,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 7),
              Text(
                drama.title,
                maxLines:
                    isWindowsDesktop &&
                        MediaQuery.textScalerOf(context).scale(13) <= 16
                    ? 1
                    : 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: isWindowsDesktop ? 13 : 13.5,
                  height: 1.32,
                  fontWeight: isWindowsDesktop
                      ? FontWeight.w400
                      : FontWeight.w600,
                  color: isWindowsDesktop && (_hovered || _focused)
                      ? colors.brand
                      : colors.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                metaLine,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  height: 1.25,
                  color: colors.textTertiary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PosterFrame extends StatelessWidget {
  const _PosterFrame({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => isWindowsDesktop
      ? AspectRatio(aspectRatio: 3 / 4, child: child)
      : Expanded(child: child);
}

class _Tag extends StatelessWidget {
  const _Tag({
    required this.label,
    required this.background,
    required this.foreground,
  });

  final String label;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 9,
          height: 1.1,
          fontWeight: FontWeight.w500,
          letterSpacing: 0.2,
          color: foreground,
        ),
      ),
    );
  }
}
