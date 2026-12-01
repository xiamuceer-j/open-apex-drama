import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import '../theme/app_colors.dart';

class PlaybackControlButton extends StatelessWidget {
  const PlaybackControlButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.label,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final color = onPressed == null
        ? Colors.white38
        : Colors.white.withValues(alpha: 0.86);
    if (label case final text?) {
      return Tooltip(
        message: tooltip,
        child: TextButton.icon(
          style: TextButton.styleFrom(
            foregroundColor: color,
            disabledForegroundColor: Colors.white38,
            minimumSize: const Size(36, 36),
          ),
          onPressed: onPressed,
          icon: Icon(icon, size: 20),
          label: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      );
    }
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, size: 20, color: color),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 36, height: 36),
    );
  }
}

class PlaybackProgressBar extends StatefulWidget {
  const PlaybackProgressBar({
    super.key,
    required this.player,
    required this.value,
    required this.onSeek,
    this.onPreview,
    this.seekWhileDragging = false,
  });

  final Player player;
  final double value;
  final ValueChanged<double>? onSeek;
  final ValueChanged<double?>? onPreview;
  final bool seekWhileDragging;

  @override
  State<PlaybackProgressBar> createState() => _PlaybackProgressBarState();
}

class _PlaybackProgressBarState extends State<PlaybackProgressBar> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'Playback progress');
  double? _preview;

  @override
  void didUpdateWidget(covariant PlaybackProgressBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.player != oldWidget.player || widget.onSeek == null) {
      _preview = null;
    }
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<Duration>(
    stream: widget.player.stream.buffer,
    builder: (context, _) => _buildSlider(context),
  );

  Widget _buildSlider(BuildContext context) {
    final state = widget.player.state;
    final total = state.duration.inMilliseconds;
    final buffered = total > 0
        ? (state.buffer.inMilliseconds / total).clamp(0.0, 1.0)
        : 0.0;
    return Semantics(
      label: '播放进度',
      child: SizedBox(
        height: 22,
        child: MediaQuery(
          // Leave vertical navigation to the surrounding player or feed.
          data: MediaQuery.of(context)
              .copyWith(navigationMode: NavigationMode.directional),
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 2,
              activeTrackColor: AppTokens.immersiveAccent,
              inactiveTrackColor: Colors.white24,
              secondaryActiveTrackColor: Colors.white54,
              disabledActiveTrackColor: Colors.white54,
              disabledInactiveTrackColor: Colors.white24,
              thumbColor: AppTokens.immersiveAccent,
              disabledThumbColor: Colors.white54,
              trackShape: const RoundedRectSliderTrackShape(),
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 4),
              overlayShape: SliderComponentShape.noOverlay,
            ),
            child: Slider(
              focusNode: _focusNode,
              value: (_preview ?? widget.value).clamp(0.0, 1.0),
              secondaryTrackValue: buffered,
              onChanged: widget.onSeek == null
                  ? null
                  : (value) {
                      setState(() => _preview = value);
                      widget.onPreview?.call(value);
                      if (widget.seekWhileDragging) widget.onSeek?.call(value);
                    },
              onChangeEnd: (value) {
                setState(() => _preview = null);
                widget.onPreview?.call(null);
                if (!widget.seekWhileDragging) widget.onSeek?.call(value);
              },
            ),
          ),
        ),
      ),
    );
  }
}

String formatPlaybackTime(Duration value) {
  final minutes = value.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = value.inSeconds.remainder(60).toString().padLeft(2, '0');
  return value.inHours > 0
      ? '${value.inHours}:$minutes:$seconds'
      : '$minutes:$seconds';
}
