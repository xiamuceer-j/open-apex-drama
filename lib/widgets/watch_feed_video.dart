import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:media_kit_video/media_kit_video.dart';

/// Finds a wide, centered picture encoded inside a portrait video frame.
@visibleForTesting
Rect? detectFeedLetterbox(ByteData rgba, int width, int height) {
  if (width >= height) return null;

  bool hasPicture(int y) => _rowHasPicture(rgba, width, y);

  // Both bars must be substantial and nearly symmetric. Checking adjacent rows
  // avoids counting a single noisy line as the edge of the picture.
  final limit = (height * 0.15).ceil();
  int top = 0;
  while (top < height ~/ 2 && !(hasPicture(top) && hasPicture(top + 1))) {
    top++;
  }
  if (top < limit || top == height ~/ 2) return null;
  int bottom = height - 1;
  while (bottom > top && !(hasPicture(bottom) && hasPicture(bottom - 1))) {
    bottom--;
  }
  final bottomBar = height - bottom - 1;
  final pictureHeight = bottom - top + 1;
  if (bottomBar < limit ||
      (top - bottomBar).abs() > height * 0.06 ||
      width / pictureHeight < 1.15 ||
      pictureHeight < width * 0.35) {
    return null;
  }
  return Rect.fromLTWH(
    0,
    top.toDouble(),
    width.toDouble(),
    pictureHeight.toDouble(),
  );
}

bool _rowHasPicture(ByteData rgba, int width, int y, {int minimum = 3}) {
  int brightPixels = 0;
  for (var x = width ~/ 10; x < width * 0.9; x += 2) {
    final offset = (y * width + x) * 4;
    if (rgba.getUint8(offset) > 27 ||
        rgba.getUint8(offset + 1) > 27 ||
        rgba.getUint8(offset + 2) > 27) {
      if (++brightPixels >= minimum) return true;
    }
  }
  return false;
}

class WatchFeedVideo extends StatefulWidget {
  const WatchFeedVideo({
    super.key,
    required this.controller,
    this.detectLetterbox = false,
  });

  final VideoController controller;
  final bool detectLetterbox;

  @override
  State<WatchFeedVideo> createState() => _WatchFeedVideoState();
}

class _WatchFeedVideoState extends State<WatchFeedVideo> {
  StreamSubscription<Duration>? _positionSubscription;
  ({Rect picture, Size source})? _candidate;
  ({Rect picture, Size source})? _crop;
  int _samples = 0;
  bool _sampling = false;
  Duration? _lastSample;

  @override
  void initState() {
    super.initState();
    _updateSubscription();
  }

  @override
  void didUpdateWidget(covariant WatchFeedVideo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.detectLetterbox != oldWidget.detectLetterbox) {
      _updateSubscription();
    }
  }

  void _updateSubscription() {
    if (widget.detectLetterbox && (_crop != null || _samples < 3)) {
      _positionSubscription ??= widget.controller.player.stream.position.listen(
        _sampleAt,
      );
    } else {
      unawaited(_positionSubscription?.cancel());
      _positionSubscription = null;
    }
  }

  Future<void> _sampleAt(Duration position) async {
    final lastSample = _lastSample;
    final interval = _crop == null ? 950 : 3200;
    if (_sampling ||
        position.inMilliseconds < 550 ||
        (lastSample != null &&
            (position - lastSample).inMilliseconds.abs() < interval)) {
      return;
    }
    final player = widget.controller.player;
    final params = player.state.videoParams;
    final width = params.dw ?? 0;
    final height = params.dh ?? 0;
    if (width <= 0 || height <= width) return;
    _sampling = true;
    _samples++;
    _lastSample = position;
    try {
      final bytes = await player.screenshot();
      if (bytes == null || !mounted || !widget.detectLetterbox) return;
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: 96);
      try {
        final image = (await codec.getNextFrame()).image;
        try {
          final pixels = await image.toByteData();
          if (pixels == null || !mounted || !widget.detectLetterbox) return;
          final source = Size(image.width.toDouble(), image.height.toDouble());
          final crop = _crop;
          if (crop != null) {
            // A wide opening can be followed by portrait footage. Release the
            // crop when picture content extends into the previously black area.
            final top = (crop.picture.top * 0.75).round();
            final bottom = ((crop.picture.bottom + source.height) / 2).floor();
            bool hasContent(int row) => _rowHasPicture(
              pixels,
              image.width,
              row,
              minimum: image.width ~/ 10,
            );
            if (source != crop.source ||
                hasContent(top) ||
                hasContent(bottom)) {
              _candidate = null;
              _samples = 0;
              setState(() => _crop = null);
            }
            return;
          }
          final picture = detectFeedLetterbox(
            pixels,
            image.width,
            image.height,
          );
          final previous = _candidate;
          _candidate = picture == null
              ? null
              : (picture: picture, source: source);
          if (picture != null &&
              previous?.source == source &&
              (previous!.picture.top - picture.top).abs() <= 3 &&
              (previous.picture.bottom - picture.bottom).abs() <= 3) {
            setState(
              () => _crop = (
                picture: previous.picture.expandToInclude(picture),
                source: source,
              ),
            );
          }
        } finally {
          image.dispose();
        }
      } finally {
        codec.dispose();
      }
    } catch (_) {
      // Some outputs do not support frame capture. Keep the full video in view.
    } finally {
      _sampling = false;
      if (mounted) _updateSubscription();
    }
  }

  @override
  void dispose() {
    unawaited(_positionSubscription?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final video = Video(
      controller: widget.controller,
      controls: NoVideoControls,
      fit: BoxFit.contain,
    );
    final crop = _crop;
    return LayoutBuilder(
      builder: (context, bounds) {
        final visible = crop == null
            ? bounds.biggest
            : applyBoxFit(
                BoxFit.contain,
                crop.picture.size,
                bounds.biggest,
              ).destination;
        final scale = crop == null ? 1.0 : visible.width / crop.picture.width;
        final height = crop == null
            ? visible.height
            : crop.source.height * scale;
        return Center(
          child: SizedBox.fromSize(
            size: visible,
            child: ClipRect(
              child: OverflowBox(
                alignment: Alignment.topCenter,
                minHeight: height,
                maxHeight: height,
                child: Transform.translate(
                  offset: Offset(0, -(crop?.picture.top ?? 0) * scale),
                  child: video,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
