import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import 'desktop_scope.dart';

class EpisodeButton extends StatelessWidget {
  const EpisodeButton({
    super.key,
    required this.number,
    required this.selected,
    required this.enabled,
    required this.onPressed,
    this.width,
  });
  final int number;
  final bool selected;
  final bool enabled;
  final VoidCallback? onPressed;
  final double? width;
  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Tooltip(
      message: enabled ? '第 $number 集' : '第 $number 集暂不可播放',
      child: Material(
        color: selected ? colors.accentSoft : colors.surfaceMuted,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(6),
          side: BorderSide(
            color: selected
                ? colors.brand.withValues(alpha: .5)
                : colors.hairline,
          ),
        ),
        child: InkWell(
          onTap: enabled ? onPressed : null,
          borderRadius: BorderRadius.circular(6),
          child: SizedBox(
            width: width,
            height: 40,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Text(
                  isWindowsDesktop
                      ? number.toString().padLeft(2, '0')
                      : '$number',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: !enabled
                        ? colors.textTertiary
                        : selected
                        ? colors.accentText
                        : colors.textSecondary,
                  ),
                ),
                if (selected)
                  Positioned(
                    bottom: 5,
                    child: Container(
                      width: 14,
                      height: 2,
                      decoration: BoxDecoration(
                        color: colors.brand,
                        borderRadius: BorderRadius.circular(1),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
