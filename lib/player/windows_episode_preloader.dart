import 'dart:async';

import 'package:media_kit/media_kit.dart';

import '../models/playback.dart';
import 'player_environment.dart';
import 'video_output.dart';
import 'windows_video_readiness.dart';

class WindowsPreloadTarget {
  const WindowsPreloadTarget({
    required this.seriesId,
    required this.episodeId,
    required this.bundle,
    required this.stream,
  });
  final String seriesId;
  final String episodeId;
  final PlaybackBundle bundle;
  final StreamInfo stream;

  // Signed URL, quality and key are part of the identity, not just episode number.
  Object get identity => (
    seriesId,
    episodeId,
    stream.definition,
    stream.url,
    bundle.contentKeyHex,
    bundle.expiresAt,
  );

  bool fresh(DateTime now) =>
      bundle.expiresAt == 0 ||
      bundle.expiresAt > now.millisecondsSinceEpoch ~/ 1000 + 30;
}

/// Owns at most one silent Windows player. A successful take transfers ownership
/// to the caller; cancellation/failure releases everything still owned here.
class WindowsEpisodePreloader {
  WindowsEpisodePreloader({
    required this.createPlayer,
    this.now = DateTime.now,
  });
  final PlayerBundle Function() createPlayer;
  final DateTime Function() now;

  static const starvationDelay = Duration(milliseconds: 500);

  static bool withinPreloadWindow(PlayerState state, double rate) {
    if (state.buffering || state.duration <= Duration.zero || rate <= 0) {
      return false;
    }
    final remaining = state.duration - state.position;
    return remaining >= Duration.zero &&
        remaining.inMilliseconds / rate <= 20000;
  }

  static bool isStarved(PlayerState state) =>
      state.playing &&
      !state.completed &&
      state.buffering &&
      state.buffer - state.position < starvationDelay;

  _PreloadSlot? _slot;
  Object? _requested;
  int _generation = 0;
  bool _disposed = false;
  Future<void> _retiring = Future<void>.value();

  Future<void> prepare(WindowsPreloadTarget target) async {
    if (_disposed || _requested == target.identity) return;
    _requested = target.identity;
    final int generation = ++_generation;
    _retire();
    await _retiring;
    if (_disposed || generation != _generation || !target.fresh(now())) return;
    _PreloadSlot? slot;
    bool current() =>
        !_disposed &&
        generation == _generation &&
        slot != null &&
        identical(_slot, slot);
    try {
      slot = _PreloadSlot(target, createPlayer());
      _slot = slot;
      final owned = slot;
      final player = owned.output.player;
      void fail() {
        if (current()) _retire(); // Keep requested identity: no retry storm.
      }

      owned.timeout = Timer(const Duration(seconds: 15), fail);
      owned.error = player.stream.error.listen((_) => fail());
      owned.buffer = player.stream.buffer.listen((_) => owned.checkReady());
      await player.setVolume(0);
      if (!current()) return;
      if (!await openPlaybackStream(
        player,
        target.bundle,
        target.stream,
        play: false,
        isCurrent: current,
        clearKey: true,
        properties: const {
          'cache': 'yes',
          'cache-on-disk': 'no',
          'cache-secs': '8',
          'demuxer-readahead-secs': '8',
          'demuxer-max-bytes': '${32 * 1024 * 1024}',
          'demuxer-max-back-bytes': '0',
        },
      )) {
        return;
      }
      owned.opened = true;
      final controller = owned.output.controller;
      final ready =
          controller == null ||
          await waitForVideoTexture(
            controller.rect,
            controller.id,
            cancelled: owned.cancelled.future,
          );
      if (!current()) return;
      if (!ready) {
        fail();
        return;
      }
      owned.frameReady = ready;
      // A decoded short cache is already useful at a handoff. Do not discard it
      // merely because a slow CDN has not delivered the full five-second goal.
      owned.timeout?.cancel();
      owned.checkReady();
    } catch (_) {
      if (current()) _retire();
      // Preload is opportunistic; the visible player owns error/retry UI.
    }
  }

  PlayerBundle? take(
    WindowsPreloadTarget target, {
    bool allowPartialBuffer = false,
  }) {
    final slot = _slot;
    if (_disposed ||
        slot == null ||
        slot.target.identity != target.identity ||
        !slot.target.fresh(now()) ||
        !(slot.ready ||
            (allowPartialBuffer && slot.opened && slot.frameReady))) {
      return null;
    }
    _generation++;
    _slot = null;
    _requested = null;
    slot.detach();
    return slot.output;
  }

  void _retire() {
    final slot = _slot;
    _slot = null;
    if (slot == null) return;
    slot.detach();
    // Serialize native disposal before allocating a replacement. Do not await
    // open/first-frame: those may be stuck on a slow or unavailable CDN.
    _retiring = _retiring.then((_) async {
      try {
        await slot.output.player.dispose();
      } catch (_) {}
    });
  }

  Future<void> cancel() {
    _generation++;
    _requested = null;
    _retire();
    return _retiring;
  }

  Future<void> dispose() {
    _disposed = true;
    return cancel();
  }
}

class _PreloadSlot {
  _PreloadSlot(this.target, this.output);
  final WindowsPreloadTarget target;
  final PlayerBundle output;
  bool opened = false;
  bool frameReady = false;
  Timer? timeout;
  StreamSubscription<String>? error;
  StreamSubscription<Duration>? buffer;
  final cancelled = Completer<void>();

  bool get ready {
    final state = output.player.state;
    final duration = state.duration > Duration.zero
        ? state.duration
        : Duration(seconds: target.bundle.durationSeconds);
    final requiredBuffer = duration > Duration.zero && duration.inSeconds < 5
        ? duration
        : const Duration(seconds: 5);
    return opened && frameReady && state.buffer >= requiredBuffer;
  }

  void checkReady() {
    if (ready) timeout?.cancel();
  }

  void detach() {
    if (!cancelled.isCompleted) cancelled.complete();
    timeout?.cancel();
    unawaited(error?.cancel());
    unawaited(buffer?.cancel());
  }
}
