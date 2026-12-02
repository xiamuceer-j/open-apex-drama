import 'dart:async';

import 'package:apexduanju/models/playback.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/player/windows_episode_preloader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

import 'support/fake_platform_player.dart';

void main() {
  late WindowsEpisodePreloader preloader;
  late List<FakePlatformPlayer> players;
  late DateTime now;

  WindowsPreloadTarget target({String episode = 'ep2', int expiresAt = 0}) {
    final stream = StreamInfo(
      definition: '720p',
      url: 'https://example.com/$episode.mp4',
      backupUrl: '',
    );
    return WindowsPreloadTarget(
      seriesId: 'series',
      episodeId: episode,
      bundle: PlaybackBundle(
        episodeId: episode,
        streams: [stream],
        durationSeconds: 120,
        contentKeyHex: '00112233445566778899aabbccddeeff',
        expiresAt: expiresAt,
      ),
      stream: stream,
    );
  }

  PlayerBundle createPlayer() {
    final fake = FakePlatformPlayer();
    players.add(fake);
    return (player: Player(platformPlayer: fake), controller: null, probe: null);
  }

  Future<void> flush() => Future<void>.delayed(Duration.zero);

  setUp(() {
    players = [];
    now = DateTime(2026, 11, 27);
    preloader = WindowsEpisodePreloader(
      createPlayer: createPlayer,
      now: () => now,
    );
  });
  tearDown(() async => preloader.dispose());

  test(
    'preload is muted before open, paused and carries the episode key',
    () async {
      final next = target();
      await preloader.prepare(next);
      final fake = players.single;
      expect(fake.openPlayArguments, [false]);
      expect(
        fake.calls.indexOf('volume:0.0'),
        lessThan(fake.calls.indexWhere((c) => c.startsWith('open:'))),
      );
      expect(
        fake.properties['demuxer-lavf-o'],
        'decryption_key=00112233445566778899aabbccddeeff',
      );
      expect(fake.state.playing, isFalse);
      expect(
        preloader.take(next),
        isNull,
        reason: 'open is not buffer readiness',
      );
      fake.tickBuffer(const Duration(seconds: 4));
      await flush();
      expect(preloader.take(next), isNull);
      fake.tickBuffer(const Duration(seconds: 5));
      await flush();
      final adopted = preloader.take(next);
      expect(adopted, isNotNull);
      expect(adopted!.player.platform, same(fake));
      await preloader.cancel();
      expect(fake.disposed, isFalse, reason: 'ownership transferred to caller');
      expect(fake.openPlayArguments, hasLength(1));
      await adopted.player.dispose();
    },
  );

  test(
    'expired target is not opened and expired ready target is not adopted',
    () async {
      final expiry = now.millisecondsSinceEpoch ~/ 1000 + 40;
      await preloader.prepare(target(expiresAt: expiry - 20));
      expect(players, isEmpty);
      final next = target(expiresAt: expiry);
      await preloader.prepare(next);
      players.single.tickBuffer(const Duration(seconds: 6));
      now = now.add(const Duration(seconds: 15));
      expect(preloader.take(next), isNull);
    },
  );

  test(
    'replacement awaits old disposal and cannot allocate two standby players',
    () async {
      await preloader.prepare(target());
      final gate = Completer<void>();
      players.single.disposeGate = gate.future;
      final replacement = preloader.prepare(target(episode: 'ep3'));
      await flush();
      expect(players, hasLength(1));
      gate.complete();
      await replacement;
      expect(players, hasLength(2));
      expect(players.first.disposed, isTrue);
      players.last.tickBuffer(const Duration(seconds: 5));
      expect(
        preloader.take(target()),
        isNull,
        reason: 'never hand over wrong episode',
      );
    },
  );

  test(
    'cancel while opening disposes player and rejects late completion',
    () async {
      final gate = Completer<void>();
      preloader = WindowsEpisodePreloader(
        createPlayer: () {
          final result = createPlayer();
          players.last.openGate = gate.future;
          return result;
        },
      );
      final pending = preloader.prepare(target());
      await flush();
      await preloader.cancel();
      expect(players.single.disposed, isTrue);
      gate.complete();
      await pending;
      expect(preloader.take(target()), isNull);
    },
  );

  test(
    'error disposes standby and repeated progress does not retry same target',
    () async {
      await preloader.prepare(target());
      players.single.emitError('403');
      await flush();
      await preloader.prepare(target());
      expect(players, hasLength(1));
      expect(players.single.disposed, isTrue);
      expect(preloader.take(target()), isNull);
    },
  );
}
