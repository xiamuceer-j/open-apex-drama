import 'dart:async';

import 'package:apexduanju/app_state/feed_prefs.dart';
import 'package:apexduanju/app_state/playback_prefs.dart';
import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/remote/openhongguo_service.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/data/repository/repositories.dart';
import 'package:apexduanju/models/catalog.dart';
import 'package:apexduanju/models/drama.dart';
import 'package:apexduanju/models/playback.dart';
import 'package:apexduanju/models/series_detail.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/watch_feed_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/watch_feed_page.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

import 'support/fake_platform_player.dart';

class _Catalog extends CatalogRepository {
  _Catalog(this.load, {this.loadDetail});

  final Future<DramaPage> Function(String) load;
  final Future<SeriesDetailData> Function()? loadDetail;

  @override
  Future<SeriesDetailData> seriesDetail(String id) => loadDetail!();

  @override
  Future<DramaPage> discoverFeed(String label, {String cursor = ''}) =>
      load(cursor);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Playback extends MockPlaybackRepository {
  _Playback(this.load);

  final Future<List<EpisodeInfo>> Function(String) load;
  final List<String> resolved = [];
  final List<String> invalidated = [];

  @override
  Future<List<EpisodeInfo>> episodes(String id) => load(id);

  @override
  Future<PlaybackBundle> resolve(String id) {
    resolved.add(id);
    return super.resolve(id);
  }

  @override
  void invalidate(String episodeId) => invalidated.add(episodeId);
}

class _RejectedOpenPlayer extends FakePlatformPlayer {
  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    await super.open(playable, play: play);
    emitError('403');
  }
}

Future<void> _pumpFeed(
  WidgetTester tester,
  _Catalog catalog, {
  Future<List<EpisodeInfo>> Function(String)? episodes,
  _Playback? playback,
  PlayerEnvironment environment = PlayerEnvironment.live,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        catalogRepositoryProvider.overrideWithValue(catalog),
        playbackRepositoryProvider.overrideWithValue(
          playback ?? _Playback(episodes ?? (_) async => []),
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(body: WatchFeedScreen(environment: environment)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _swipeForward(WidgetTester tester) async {
  await tester.drag(find.byType(PageView), const Offset(0, -450));
  await tester.pumpAndSettle();
}

Future<void> _settlePlayback(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
}

Finder get _centerPlayIcon => find.byWidgetPredicate(
  (widget) =>
      widget is Icon &&
      widget.icon == Icons.play_arrow_rounded &&
      widget.size == 64,
);

void main() {
  final Drama second = mockFeatured[1];
  final Drama third = mockFeatured[2];
  setUp(() => feedLastSeriesId = second.id);
  tearDown(() => feedLastSeriesId = '');

  testWidgets(
    'Windows releases standby during buffering and reuses it at EOF',
    (tester) async {
      final previous = windowsPreloadEnabled;
      windowsPreloadEnabled = true;
      addTearDown(() => windowsPreloadEnabled = previous);
      final players = <FakePlatformPlayer>[];
      final playback = _Playback(
        (id) async => [
          for (final number in [1, 2])
            EpisodeInfo(
              id: '$id-$number',
              seriesId: id,
              number: number,
              title: '',
              playable: true,
            ),
        ],
      );
      await _pumpFeed(
        tester,
        _Catalog((_) async => DramaPage(items: [mockHero])),
        playback: playback,
        environment: PlayerEnvironment(
          platformPlayerFactory: () {
            final player = FakePlatformPlayer();
            players.add(player);
            return player;
          },
        ),
      );
      await _settlePlayback(tester);
      expect(playback.resolved, ['${mockHero.id}-1', '${mockHero.id}-2']);
      final current = players.single;
      current.tickBuffer(const Duration(seconds: 65));
      current.tickPosition(const Duration(seconds: 60));
      await tester.pumpAndSettle();
      expect(players, [current]);
      expect(
        tester.widget<Slider>(find.byType(Slider)).secondaryTrackValue,
        closeTo(65 / 120, 0.001),
      );

      current.tickPosition(const Duration(seconds: 101));
      await tester.pump();
      final interrupted = players.last;
      expect(interrupted, isNot(same(current)));
      expect(interrupted.state.playing, isFalse);
      expect(interrupted.properties['cache-secs'], '8');
      current.emitBuffering(true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(interrupted.disposed, isTrue);

      current.emitBuffering(false);
      await tester.pump();
      final standby = players.last;
      expect(standby, isNot(same(interrupted)));
      standby.tickBuffer(const Duration(seconds: 2));
      current.emitEpisodeEnd();
      await _settlePlayback(tester);
      expect(players, hasLength(3));
      expect(standby.openPlayArguments, [false]);
      expect(standby.state.playing, isTrue);
      expect(current.disposed, isTrue);
      expect(find.text('第 2 集'), findsOneWidget);
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets('an open error refreshes the address once', (tester) async {
    final players = <FakePlatformPlayer>[];
    final playback = _Playback(
      (id) async => [
        EpisodeInfo(
          id: '$id-1',
          seriesId: id,
          number: 1,
          title: '',
          playable: true,
        ),
      ],
    );
    await _pumpFeed(
      tester,
      _Catalog((_) async => DramaPage(items: [mockHero])),
      playback: playback,
      environment: PlayerEnvironment(
        platformPlayerFactory: () {
          final player = players.isEmpty
              ? _RejectedOpenPlayer()
              : FakePlatformPlayer();
          players.add(player);
          return player;
        },
      ),
    );
    await _settlePlayback(tester);
    final id = '${mockHero.id}-1';
    expect(playback.resolved, [id, id]);
    expect(playback.invalidated, [id]);
    expect(players.first.disposed, isTrue);
    expect(players.last.state.playing, isTrue);
  });

  testWidgets(
    'Android retires its output before switching and restores progress on failure',
    (tester) async {
      final players = <FakePlatformPlayer>[];
      final retiring = Completer<void>();
      final playback = _Playback(
        (id) async => [
          for (final number in [1, 2])
            EpisodeInfo(
              id: '$id-$number',
              seriesId: id,
              number: number,
              title: '',
              playable: true,
            ),
        ],
      );
      await _pumpFeed(
        tester,
        _Catalog((_) async => DramaPage(items: [mockHero])),
        playback: playback,
        environment: PlayerEnvironment(
          platformPlayerFactory: () {
            final player = players.length == 1 || players.length == 2
                ? _RejectedOpenPlayer()
                : FakePlatformPlayer();
            players.add(player);
            return player;
          },
        ),
      );
      await _settlePlayback(tester);
      final old = players.single;
      old.tickPosition(const Duration(seconds: 37));
      old.disposeGate = retiring.future;
      await tester.tap(find.byTooltip('下一集'));
      await tester.pump();
      expect(players, [old]);
      retiring.complete();
      await _settlePlayback(tester);

      expect(players, hasLength(4));
      expect(players.take(3).every((player) => player.disposed), isTrue);
      expect(players.last.state.position, const Duration(seconds: 37));
      expect(players.last.state.playing, isTrue);
      expect(find.text('第 1 集'), findsOneWidget);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  testWidgets('one wheel notch and arrow keys each change one drama', (
    tester,
  ) async {
    feedLastSeriesId = third.id;
    await _pumpFeed(
      tester,
      _Catalog((_) async => DramaPage(items: [mockHero, second, third])),
    );
    final center = tester.getCenter(find.byType(PageView));
    for (var event = 0; event < 2; event++) {
      await tester.sendEventToBinding(
        PointerScrollEvent(
          viewId: tester.view.viewId,
          kind: PointerDeviceKind.mouse,
          position: center,
          scrollDelta: const Offset(0, 20),
        ),
      );
    }
    await tester.pumpAndSettle();
    expect(tester.widget<PageView>(find.byType(PageView)).controller!.page, 1);
    expect(find.text(second.title), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(find.text(third.title), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(find.text(second.title), findsOneWidget);
  });

  testWidgets('down waits for an already requested page of recommendations', (
    tester,
  ) async {
    final pending = Completer<DramaPage>();
    var requests = 0;
    await _pumpFeed(
      tester,
      _Catalog((cursor) async {
        if (cursor.isEmpty) {
          return DramaPage(
            items: [mockHero, second],
            cursor: 'next',
            hasMore: true,
          );
        }
        requests++;
        return pending.future;
      }),
    );

    await _swipeForward(tester);
    expect(requests, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    pending.complete(DramaPage(items: [third]));
    await tester.pumpAndSettle();
    expect(find.text(third.title), findsOneWidget);
    expect(requests, 1);
  });

  testWidgets('a playing replacement clears the outgoing player center icon', (
    tester,
  ) async {
    final outgoing = Player(platformPlayer: FakePlatformPlayer());
    final incoming = Player(platformPlayer: FakePlatformPlayer());
    addTearDown(outgoing.dispose);
    addTearDown(incoming.dispose);

    Future<void> show(Player player) => tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: WatchFeedPage(
              drama: mockHero,
              episodeCount: 2,
              player: player,
              controller: null,
              ready: true,
              isLast: true,
              onTogglePlay: () {},
              onOpenFull: () {},
            ),
          ),
        ),
      ),
    );

    await show(outgoing);
    expect(_centerPlayIcon, findsOneWidget);
    await incoming.play();
    await show(incoming);
    await tester.pump();
    expect(_centerPlayIcon, findsNothing);
    await incoming.pause();
    await tester.pump();
    expect(_centerPlayIcon, findsOneWidget);
  });

  testWidgets(
    'a finished episode advances once to the next playable episode',
    (tester) async {
      final players = <FakePlatformPlayer>[];
      final playback = _Playback(
        (id) async => [
          for (final number in [1, 2, 3, 4])
            EpisodeInfo(
              id: '$id-$number',
              seriesId: id,
              number: number,
              title: '',
              playable: number != 2,
            ),
        ],
      );
      await _pumpFeed(
        tester,
        _Catalog((_) async => DramaPage(items: [mockHero])),
        playback: playback,
        environment: PlayerEnvironment(
          platformPlayerFactory: () {
            final player = FakePlatformPlayer();
            players.add(player);
            return player;
          },
        ),
      );
      await _settlePlayback(tester);
      expect(players.single.state.playing, isTrue);

      await tester.tap(find.byTooltip('暂停'));
      await _settlePlayback(tester);
      expect(players, hasLength(1));
      expect(playback.resolved, ['${mockHero.id}-1', '${mockHero.id}-3']);
      await tester.tap(find.byTooltip('播放'));

      players.single.emitEpisodeEnd();
      players.single.emitEpisodeEnd();
      await _settlePlayback(tester);
      expect(players, hasLength(2));
      expect(find.text('第 3 集'), findsOneWidget);
      expect(players.last.state.playing, isTrue);
      expect(_centerPlayIcon, findsNothing);

      players.last.emitEpisodeEnd();
      await _settlePlayback(tester);
      expect(playback.resolved.last, '${mockHero.id}-4');
      expect(players.last.state.playing, isTrue);

      players.last.emitEpisodeEnd();
      await _settlePlayback(tester);
      expect(playback.resolved, [
        '${mockHero.id}-1',
        '${mockHero.id}-3',
        '${mockHero.id}-4',
      ]);
      expect(find.text('第 4 集'), findsOneWidget);
      expect(players.last.state.playing, isFalse);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.windows,
    }),
  );

  testWidgets('feed can seek, skip a locked episode and pick another season', (
    tester,
  ) async {
    const seasonTwo = 'season-two';
    final firstDetailRequest = Completer<SeriesDetailData>();
    final secondDetailRequest = Completer<SeriesDetailData>();
    final secondSeasonEpisodes = Completer<void>();
    var detailRequests = 0;
    final players = <FakePlatformPlayer>[];
    final playback = _Playback((id) async {
      if (id == seasonTwo) await secondSeasonEpisodes.future;
      return [
        if (id != second.id)
          for (final number in [1, 2, 3, 4])
            EpisodeInfo(
              id: '$id-$number',
              seriesId: id,
              number: number,
              title: '',
              playable: id == seasonTwo || number != 2,
            ),
      ];
    });
    await _pumpFeed(
      tester,
      _Catalog(
        (_) async => DramaPage(items: [mockHero, second]),
        loadDetail: () => detailRequests++ == 0
            ? firstDetailRequest.future
            : secondDetailRequest.future,
      ),
      playback: playback,
      environment: PlayerEnvironment(
        platformPlayerFactory: () {
          final player = FakePlatformPlayer();
          players.add(player);
          return player;
        },
      ),
    );
    await _settlePlayback(tester);
    expect(
      players.single.state.playing,
      isTrue,
      reason: '${players.single.calls}',
    );
    players.single.tickPosition(const Duration(seconds: 12));
    await tester.pumpAndSettle();
    expect(find.text('00:12 / 02:00'), findsOneWidget);
    await tester.tap(find.byType(Slider));
    expect(
      players.single.calls.any((call) => call.startsWith('seek:')),
      isTrue,
    );

    await tester.tap(find.byTooltip('下一集'));
    await _settlePlayback(tester);
    expect(playback.resolved, [
      '${mockHero.id}-1',
      '${mockHero.id}-3',
      '${mockHero.id}-4',
    ]);
    expect(find.text('第 3 集'), findsOneWidget);

    await tester.tap(find.byTooltip('选集'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('第1季'), findsNothing);
    expect(find.text('1'), findsNothing);

    firstDetailRequest.completeError(StateError('季列表请求失败'));
    await tester.pumpAndSettle();
    expect(find.text('1'), findsNothing);
    await tester.tap(find.text('重试'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    secondDetailRequest.complete(
      SeriesDetailData(
        drama: mockHero,
        isMultiSeason: true,
        seasons: [
          SeasonInfo(
            seriesId: mockHero.id,
            title: '',
            index: 1,
            episodeCount: 4,
          ),
          const SeasonInfo(
            seriesId: seasonTwo,
            title: '',
            index: 2,
            episodeCount: 4,
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('第1季'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    players.last.emitEpisodeEnd();
    await _settlePlayback(tester);
    await tester.tap(find.text('第2季'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('1'), findsNothing);
    secondSeasonEpisodes.complete();
    await tester.pumpAndSettle();
    expect(players, hasLength(2));
    await tester.tap(find.text('2'));
    await _settlePlayback(tester);
    expect(playback.resolved, contains('$seasonTwo-2'));
    expect(find.text('第 2 集'), findsOneWidget);

    await tester.tap(find.byTooltip('上一集'));
    await _settlePlayback(tester);
    expect(playback.resolved, contains('$seasonTwo-1'));
    expect(find.text('第 1 集'), findsOneWidget);
    expect(players.where((player) => !player.disposed), [players.last]);

    await tester.tap(find.byType(Slider));
    tester.widget<Slider>(find.byType(Slider)).focusNode!.requestFocus();
    await tester.pump();
    final previousPosition = players.last.state.position;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(players.last.state.position, greaterThan(previousPosition));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(find.text(second.title), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('refresh starts the new item while the old setup is pending', (
    tester,
  ) async {
    final oldRequest = Completer<List<EpisodeInfo>>();
    final started = <String>[];
    int fetches = 0;
    await _pumpFeed(
      tester,
      _Catalog(
        (_) async => DramaPage(items: [fetches++ == 0 ? mockHero : second]),
      ),
      episodes: (id) {
        started.add(id);
        return id == mockHero.id ? oldRequest.future : Future.value([]);
      },
    );
    expect(started, [mockHero.id]);

    await tester.tap(find.byTooltip('换一批'));
    await tester.pumpAndSettle();
    expect(started, [mockHero.id, second.id]);

    oldRequest.complete([]);
    await tester.pumpAndSettle();
    expect(find.text(second.title), findsOneWidget);
    expect(started, [mockHero.id, second.id]);
  });

  testWidgets('the last page can retry a failed cursor and show new items', (
    tester,
  ) async {
    final cursors = <String>[];
    await _pumpFeed(
      tester,
      _Catalog((cursor) async {
        if (cursor.isEmpty) {
          return DramaPage(
            items: [mockHero, second],
            cursor: 'next',
            hasMore: true,
          );
        }
        cursors.add(cursor);
        if (cursors.length == 1) {
          throw const ApiException(
            code: 'TRANSPORT',
            message: 'offline',
            retryable: true,
          );
        }
        return DramaPage(items: [third]);
      }),
    );

    await _swipeForward(tester);
    expect(cursors, ['next']);
    await tester.tap(find.byTooltip('重试加载更多'));
    await tester.pumpAndSettle();
    expect(cursors, ['next', 'next']);

    await _swipeForward(tester);
    expect(find.text(third.title), findsOneWidget);
  });

  testWidgets('an old pagination response cannot append to a refreshed batch', (
    tester,
  ) async {
    final oldPage = Completer<DramaPage>();
    int batches = 0;
    await _pumpFeed(
      tester,
      _Catalog((cursor) async {
        if (cursor == 'next') return oldPage.future;
        if (batches++ != 0) return DramaPage(items: [third]);
        return DramaPage(
          items: [mockHero, second],
          cursor: 'next',
          hasMore: true,
        );
      }),
    );

    await _swipeForward(tester);
    expect(find.text(second.title), findsOneWidget);
    await tester.tap(find.byTooltip('换一批'));
    await tester.pumpAndSettle();
    oldPage.complete(DramaPage(items: [mockHero]));
    await tester.pumpAndSettle();

    expect(find.text(third.title), findsOneWidget);
    expect(
      tester
          .widget<PageView>(find.byType(PageView))
          .childrenDelegate
          .estimatedChildCount,
      1,
    );
  });
}
