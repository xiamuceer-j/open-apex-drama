import 'package:flutter/material.dart';

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:apexduanju/app.dart';
import 'package:apexduanju/data/local/watch_store.dart';
import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/models/drama.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/providers/watch_providers.dart';
import 'package:apexduanju/screens/drama_detail_screen.dart';
import 'package:apexduanju/screens/home_screen.dart';
import 'package:apexduanju/screens/rank_screen.dart';
import 'package:apexduanju/screens/following_screen.dart';
import 'package:apexduanju/screens/search_screen.dart';
import 'package:apexduanju/widgets/page_layout.dart';
import 'package:apexduanju/app_state/appearance.dart';
import 'package:apexduanju/app_state/playback_prefs.dart';
import 'package:apexduanju/widgets/desktop_scope.dart';
import 'package:apexduanju/widgets/watch_feed_page.dart';
import 'package:apexduanju/screens/watch_feed_screen.dart';
import 'package:apexduanju/screens/player_screen.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/models/series_detail.dart';
import 'package:apexduanju/models/playback.dart';
import 'package:apexduanju/screens/desktop_drama_detail.dart';
import 'package:apexduanju/screens/desktop_settings.dart';
import 'package:apexduanju/screens/webdav_sync_screen.dart';
import 'package:apexduanju/widgets/drama_card.dart';
import 'package:apexduanju/widgets/episode_button.dart';
import 'package:apexduanju/widgets/poster_artwork.dart';

import 'support/fake_platform_player.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    appearanceMode.value = ThemeMode.light;
  });
  final windows = TargetPlatformVariant.only(TargetPlatform.windows);

  Future<void> pumpApp(
    WidgetTester tester, {
    Size size = const Size(1440, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
          playbackRepositoryProvider.overrideWithValue(
            MockPlaybackRepository(),
          ),
          rankRepositoryProvider.overrideWithValue(MockRankRepository()),
        ],
        child: const ApexApp(),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
  }

  testWidgets('desktop navigation, secondary back and search shortcut', (
    tester,
  ) async {
    await pumpApp(tester);
    for (final label in ['首页', '剧库', '排行榜', '最近更新', '随心看', '我的片库', '设置']) {
      expect(find.byTooltip(label), findsOneWidget);
    }
    await tester.tap(find.byTooltip('剧库'));
    await tester.pumpAndSettle();
    expect(find.text('按题材找到下一部想追的剧'), findsOneWidget);
    await tester.tap(find.byTooltip('首页'));
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.enterText(find.byKey(const ValueKey('desktop-search')), '长安');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.byType(SearchScreen), findsOneWidget);
    await tester.tap(find.byTooltip('返回').first);
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: windows);

  testWidgets('avatar and cloud open the matching integrated settings group', (
    tester,
  ) async {
    await pumpApp(tester);
    await tester.tap(find.byTooltip('个人资料与设置'));
    await tester.pumpAndSettle();
    expect(find.text('修改'), findsOneWidget);
    await tester.tap(find.byTooltip('首页'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('WebDAV 未配置'));
    await tester.pumpAndSettle();
    expect(find.byType(DesktopSettings).hitTestable(), findsOneWidget);
    expect(
      tester.widget<WebDavSyncScreen>(find.byType(WebDavSyncScreen)).embedded,
      isTrue,
    );
  }, variant: windows);

  testWidgets('desktop search keeps one editable input and one return route', (
    tester,
  ) async {
    await pumpApp(tester);
    final input = find.byKey(const ValueKey('desktop-search'));
    await tester.enterText(input, '长安');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('首页 / 搜索'), findsOneWidget);
    await tester.enterText(input, '归来');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('归来 短剧'), findsOneWidget);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.byType(SearchScreen), findsOneWidget);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen).hitTestable(), findsOneWidget);
  }, variant: windows);

  testWidgets('appearance layout action collapses the same navigation', (
    tester,
  ) async {
    await pumpApp(tester);
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    final before = tester
        .getTopLeft(find.byKey(const ValueKey('desktop-search')))
        .dx;
    await tester.tap(find.text('切换布局'));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('desktop-search'))).dx,
      lessThan(before),
    );
    expect(find.text('应用主题'), findsOneWidget);
  }, variant: windows);

  testWidgets('desktop grid posters keep the preview three by four ratio', (
    tester,
  ) async {
    await pumpApp(tester);
    final poster = find
        .descendant(
          of: find.byType(DramaCard).first,
          matching: find.byType(PosterArtwork),
        )
        .first;
    final size = tester.getSize(poster);
    expect(size.width / size.height, closeTo(.75, .001));
  }, variant: windows);

  testWidgets('desktop content uses remaining width at narrow and large text', (
    tester,
  ) async {
    await pumpApp(tester, size: const Size(600, 900));
    final context = tester.element(find.byType(HomeScreen));
    expect(MediaQuery.sizeOf(context).width, lessThan(600));
    expect(pageContentWidth(context), greaterThan(400));
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    expect(find.text('外观'), findsWidgets);
    expect(find.text('账号与安全'), findsNothing);
    expect(tester.takeException(), isNull);
  }, variant: windows);

  testWidgets(
    'home shows real unfinished progress and detail follows light theme',
    (tester) async {
      await pumpApp(tester);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(HomeScreen)),
      );
      await container
          .read(historyProvider.notifier)
          .upsertWatchProgress(
            snapshotFromDrama(
              mockHero,
              episodeNumber: 3,
              progressSeconds: 72,
              durationSeconds: 180,
            ),
          );
      await tester.pumpAndSettle();
      expect(find.text('继续观看').hitTestable(), findsWidgets);
      expect(find.text('第 3 集 · 已观看 01:12'), findsOneWidget);
      await tester.tap(find.byTooltip('查看详情：${mockHero.title}').first);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.byType(DramaDetailScreen), findsOneWidget);
      final detailContext = tester.element(find.byType(DramaDetailScreen));
      expect(Theme.of(detailContext).brightness, Brightness.light);
      expect(find.text('继续播放 · 第 3 集'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: windows,
  );

  testWidgets('desktop filter summary can clear actual selections', (
    tester,
  ) async {
    await pumpApp(tester);
    await tester.tap(find.byTooltip('剧库'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('古装').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('古装 · 精选短剧'), findsOneWidget);
    await tester.tap(find.byTooltip('清除筛选'));
    await tester.pumpAndSettle();
    expect(find.text('全部短剧'), findsOneWidget);
    expect(find.byTooltip('清除筛选'), findsNothing);
  }, variant: windows);

  testWidgets('desktop pages support narrow window and 150 percent text', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpApp(tester, size: const Size(600, 900));
    for (final label in ['剧库', '排行榜', '最近更新', '我的片库', '设置']) {
      await tester.tap(find.byTooltip(label));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: label);
    }
    await tester.tap(find.text('播放').first);
    await tester.pumpAndSettle();
    expect(find.text('默认播放倍速'), findsOneWidget);
    await tester.tap(find.byType(DropdownButton<double>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1.5×').last);
    await tester.pumpAndSettle();
    expect(playbackRateNotifier.value, 1.5);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getDouble('playback.rate.v1'), 1.5);
    playbackRateNotifier.value = 1;
    expect(tester.takeException(), isNull);
  }, variant: windows);

  testWidgets('desktop feed has functional previous and next controls', (
    tester,
  ) async {
    int previous = 0;
    int next = 0;
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: WatchFeedPage(
              drama: mockHero,
              episodeCount: 6,
              player: null,
              controller: null,
              ready: false,
              isLast: false,
              onTogglePlay: () {},
              onOpenFull: () {},
              onPrevious: () => previous++,
              onNext: () => next++,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('上一部'));
    await tester.tap(find.byTooltip('下一部'));
    expect(previous, 1);
    expect(next, 1);
    expect(
      find.byKey(const ValueKey('desktop-feed-info')).hitTestable(),
      findsOneWidget,
    );
    tester.view.physicalSize = const Size(600, 900);
    await tester.pump();
    expect(
      find.byKey(const ValueKey('desktop-feed-info')).hitTestable(),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  }, variant: windows);

  testWidgets('desktop root playback gate preserves sleep suppression', (
    tester,
  ) async {
    await pumpApp(tester);
    final scope = DesktopScope.maybeOf(
      tester.element(find.byType(HomeScreen)),
    )!;
    scope.playbackChanged!(true, false);
    scope.openPrimary(4);
    await tester.pump();
    expect(
      tester.widget<WatchFeedScreen>(find.byType(WatchFeedScreen)).active,
      isFalse,
    );
    scope.playbackChanged!(false, true);
    await tester.pump();
    expect(
      tester.widget<WatchFeedScreen>(find.byType(WatchFeedScreen)).active,
      isFalse,
    );
    scope.openPrimary(0);
    await tester.pump();
    expect(tester.takeException(), isNull);
  }, variant: windows);

  testWidgets(
    'home continue watching opens its tab after favorites were selected',
    (tester) async {
      await pumpApp(tester);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(HomeScreen)),
      );
      await container
          .read(historyProvider.notifier)
          .upsertWatchProgress(
            snapshotFromDrama(
              mockHero,
              episodeNumber: 2,
              progressSeconds: 30,
              durationSeconds: 120,
            ),
          );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('我的片库'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('收藏').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('首页'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('我的片库'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FollowingScreen>(find.byType(FollowingScreen))
            .selectedTab,
        FollowingTab.favorites,
      );
      await tester.tap(find.byTooltip('首页'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('查看全部'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FollowingScreen>(find.byType(FollowingScreen))
            .selectedTab,
        FollowingTab.continueWatching,
      );
      expect(find.text(mockHero.title), findsWidgets);
    },
    variant: windows,
  );

  testWidgets('player navigation returns to the selected desktop destination', (
    tester,
  ) async {
    await pumpApp(tester);
    final player = FakePlatformPlayer();
    final result = openPlayer(
      tester.element(find.byType(HomeScreen)),
      mockHero,
      environment: PlayerEnvironment(platformPlayerFactory: () => player),
    );
    await tester.pump();
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    final navigation = find.descendant(
      of: find.byType(PlayerScreen),
      matching: find.byTooltip('排行榜'),
    );
    expect(navigation.hitTestable(), findsOneWidget);
    await tester.tap(navigation);
    await tester.pumpAndSettle();
    expect(await result, isFalse);
    expect(find.byType(PlayerScreen), findsNothing);
    expect(find.byType(RankScreen).hitTestable(), findsOneWidget);
    expect(player.disposed, isTrue);
    expect(tester.takeException(), isNull);
  }, variant: windows);

  testWidgets(
    'desktop player uses root bounds and keeps feed paused during exit',
    (tester) async {
      await pumpApp(tester);
      final hostContext = tester.element(find.byType(HomeScreen));
      final scope = DesktopScope.maybeOf(hostContext)!;
      final players = <FakePlatformPlayer>[];
      final result = openPlayer(
        hostContext,
        mockHero,
        environment: PlayerEnvironment(
          platformPlayerFactory: () {
            final player = FakePlatformPlayer();
            players.add(player);
            return player;
          },
        ),
      );
      await tester.pump();
      for (int i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(
        MediaQuery.sizeOf(tester.element(find.byType(PlayerScreen))).width,
        1440,
      );
      scope.openPrimary(4);
      await tester.pump();
      Navigator.of(tester.element(find.byType(PlayerScreen))).pop();
      await tester.pump(const Duration(milliseconds: 16));
      expect(
        tester
            .widget<WatchFeedScreen>(
              find.byType(WatchFeedScreen, skipOffstage: false),
            )
            .active,
        isFalse,
      );
      scope.openPrimary(0);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(await result, isFalse);
      expect(players.single.disposed, isTrue);
      expect(tester.takeException(), isNull);
    },
    variant: windows,
  );

  testWidgets(
    'desktop detail waits for seasons and episodes without waiting for recommendations',
    (tester) async {
      final detail = Completer<SeriesDetailData>();
      final seasons = Completer<List<SeasonInfo>>();
      final firstEpisodes = Completer<List<EpisodeInfo>>();
      final secondEpisodes = Completer<List<EpisodeInfo>>();
      final loads = <String>[];
      const second = SeasonInfo(
        seriesId: 'second-season',
        title: '第二季',
        index: 2,
        episodeCount: 1,
      );
      EpisodeInfo episode(String seriesId, int number) => EpisodeInfo(
        id: '$seriesId-$number',
        seriesId: seriesId,
        number: number,
        title: '',
        playable: true,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            seriesDetailProvider(mockHero.id)
                .overrideWith((_) => detail.future),
            catalogRepositoryProvider.overrideWithValue(
              _DelayedSeasonCatalog(seasons.future),
            ),
            episodesProvider(mockHero.id).overrideWith((_) {
              loads.add(mockHero.id);
              return firstEpisodes.future;
            }),
            episodesProvider(second.seriesId)
                .overrideWith((_) => secondEpisodes.future),
          ],
          child: MaterialApp(home: DesktopDramaDetail(drama: mockHero)),
        ),
      );

      expect(loads, [mockHero.id]);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(find.byType(ChoiceChip), findsNothing);
      expect(find.byType(EpisodeButton), findsNothing);

      seasons.complete([
        SeasonInfo(
          seriesId: mockHero.id,
          title: '第一季',
          index: 1,
          episodeCount: 6,
        ),
        second,
      ]);
      await tester.pump();
      expect(find.byType(ChoiceChip), findsNothing);
      expect(find.byType(EpisodeButton), findsNothing);

      firstEpisodes.complete([
        episode(mockHero.id, 4),
        episode(mockHero.id, 1),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('第 1 季'), findsOneWidget);
      expect(find.text('1–4 集 · 共 2 集'), findsOneWidget);
      expect(find.text('全 2 集'), findsOneWidget);
      expect(find.textContaining('当前第'), findsNothing);
      expect(find.byTooltip('第 1 集'), findsOneWidget);

      detail.complete(
        SeriesDetailData(
          drama: Drama(
            id: mockHero.id,
            title: mockHero.title,
            kind: '漫剧',
            category: '漫剧',
            tags: const ['全6集', '全 5 集'],
            episodes: 6,
            rating: 0,
            viewers: '',
            description: '',
            coverColors: mockHero.coverColors,
            episodeTitles: const [],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('全6集'), findsNothing);
      expect(find.text('全 5 集'), findsNothing);
      expect(find.text('全 2 集'), findsOneWidget);

      await tester.ensureVisible(find.text('第 2 季'));
      await tester.tap(find.text('第 2 季'));
      await tester.pump();
      expect(find.text('第 1 季'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(find.byType(EpisodeButton), findsNothing);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '立即播放'))
            .onPressed,
        isNull,
      );

      secondEpisodes.complete([episode(second.seriesId, 3)]);
      await tester.pumpAndSettle();
      expect(find.byTooltip('第 3 集'), findsOneWidget);
      expect(find.byTooltip('第 1 集'), findsNothing);
      expect(find.text('全 1 集'), findsOneWidget);
    },
    variant: windows,
  );

  testWidgets(
    'desktop detail keeps episodes playable if seasons fail and can retry',
    (tester) async {
      var attempts = 0;
      await tester.pumpWidget(
        ProviderScope(
          retry: (_, _) => null,
          overrides: [
            seriesDetailProvider(mockHero.id)
                .overrideWith((_) async => SeriesDetailData(drama: mockHero)),
            seriesSeasonsProvider(mockHero.id).overrideWith((_) async {
              if (attempts++ == 0) throw StateError('season request failed');
              return [];
            }),
            playbackRepositoryProvider.overrideWithValue(
              MockPlaybackRepository(),
            ),
          ],
          child: MaterialApp(home: DesktopDramaDetail(drama: mockHero)),
        ),
      );
      await tester.pumpAndSettle();
      final retry = find.text('季列表加载失败，重试');
      final play = find.widgetWithText(FilledButton, '立即播放');
      expect(tester.widget<FilledButton>(play).onPressed, isNotNull);
      await tester.ensureVisible(retry);
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(retry, findsNothing);
      expect(find.byTooltip('第 1 集'), findsOneWidget);
    },
    variant: windows,
  );

  testWidgets(
    'desktop detail resumes the recorded season and disables unreleased seasons',
    (tester) async {
      const second = SeasonInfo(
        seriesId: 'second-season',
        title: '第二季',
        index: 2,
        episodeCount: 40,
      );
      const unreleased = SeasonInfo(
        seriesId: 'unreleased',
        title: '第三季',
        index: 3,
        episodeCount: 0,
      );
      final seed = snapshotFromDrama(
        dramaForSeason(mockHero, second),
        episodeNumber: 12,
        progressSeconds: 60,
        durationSeconds: 180,
      );
      tester.view.physicalSize = const Size(600, 900);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            seriesSeasonsProvider(mockHero.id).overrideWith(
              (ref) async => [
                SeasonInfo(
                  seriesId: mockHero.id,
                  title: '第一季',
                  index: 1,
                  episodeCount: 6,
                ),
                second,
                unreleased,
              ],
            ),
            episodesProvider(second.seriesId).overrideWith(
              (ref) async => List.generate(
                40,
                (i) => EpisodeInfo(
                  id: 'second-$i',
                  seriesId: second.seriesId,
                  number: i + 1,
                  title: '',
                  playable: true,
                ),
              ),
            ),
            episodesProvider(unreleased.seriesId)
                .overrideWith((ref) async => []),
            catalogRepositoryProvider.overrideWithValue(
              MockCatalogRepository(),
            ),
            playbackRepositoryProvider.overrideWithValue(
              MockPlaybackRepository(),
            ),
          ],
          child: MaterialApp(home: DesktopDramaDetail(drama: mockHero)),
        ),
      );
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(DesktopDramaDetail)),
      );
      await container.read(historyProvider.notifier).upsertWatchProgress(seed);
      await container
          .read(historyProvider.notifier)
          .upsertWatchProgress(
            snapshotFromDrama(
              mockHero,
              episodeNumber: 6,
              progressSeconds: 180,
              durationSeconds: 180,
              lastWatchAt: seed.lastWatchAt + 1000,
            ),
          );
      await tester.pumpAndSettle();
      expect(find.text('继续播放 · 第 12 集'), findsOneWidget);
      expect(find.byTooltip('第 12 集'), findsOneWidget);
      await tester.ensureVisible(find.text('第 3 季'));
      await tester.tap(find.text('第 3 季'));
      await tester.pumpAndSettle();
      expect(find.text('该季暂未开播'), findsOneWidget);
      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, '立即播放'),
      );
      expect(button.onPressed, isNull);
      expect(tester.takeException(), isNull);
    },
    variant: windows,
  );

  testWidgets(
    'desktop detail uses episode numbers for sparse unordered lists',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            seriesDetailProvider(mockHero.id)
                .overrideWith((ref) async => SeriesDetailData(drama: mockHero)),
            seriesSeasonsProvider(mockHero.id).overrideWith((ref) async => []),
            episodesProvider(mockHero.id).overrideWith(
              (ref) async => [
                EpisodeInfo(
                  id: 'nine',
                  seriesId: mockHero.id,
                  number: 9,
                  title: '',
                  playable: false,
                ),
                EpisodeInfo(
                  id: 'three',
                  seriesId: mockHero.id,
                  number: 3,
                  title: '',
                  playable: true,
                ),
              ],
            ),
          ],
          child: MaterialApp(home: DesktopDramaDetail(drama: mockHero)),
        ),
      );
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(DesktopDramaDetail)),
      );
      await container
          .read(historyProvider.notifier)
          .upsertWatchProgress(
            snapshotFromDrama(
              mockHero,
              episodeNumber: 3,
              progressSeconds: 72,
              durationSeconds: 180,
            ),
          );
      await tester.pumpAndSettle();
      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, '继续播放 · 第 3 集'),
      );
      expect(button.onPressed, isNotNull);
      expect(tester.takeException(), isNull);
    },
    variant: windows,
  );

  testWidgets('feed delayed open cannot play after deactivation', (
    tester,
  ) async {
    final gate = Completer<void>();
    final players = <FakePlatformPlayer>[];
    final active = ValueNotifier<bool>(true);
    final environment = PlayerEnvironment(
      platformPlayerFactory: () {
        final p = FakePlatformPlayer()..openGate = gate.future;
        players.add(p);
        return p;
      },
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
          playbackRepositoryProvider.overrideWithValue(
            MockPlaybackRepository(),
          ),
        ],
        child: MaterialApp(
          home: ValueListenableBuilder<bool>(
            valueListenable: active,
            builder: (_, value, _) =>
                WatchFeedScreen(active: value, environment: environment),
          ),
        ),
      ),
    );
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(players, isNotEmpty);
    expect(players.first.calls.any((c) => c.startsWith('open:')), isTrue);
    active.value = false;
    await tester.pump();
    gate.complete();
    for (int i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(players.first.calls, isNot(contains('play')));
    expect(players.first.state.playing, isFalse);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    active.dispose();
    expect(tester.takeException(), isNull);
  }, variant: windows);

  testWidgets(
    'feed with no playable episodes never resolves or enters full playback',
    (tester) async {
      for (final empty in [true, false]) {
        final repo = _UnavailablePlaybackRepository(empty: empty);
        final players = <FakePlatformPlayer>[];
        await tester.pumpWidget(
          ProviderScope(
            key: ValueKey(empty),
            overrides: [
              catalogRepositoryProvider.overrideWithValue(
                MockCatalogRepository(),
              ),
              playbackRepositoryProvider.overrideWithValue(repo),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: WatchFeedScreen(
                  environment: PlayerEnvironment(
                    platformPlayerFactory: () {
                      final p = FakePlatformPlayer();
                      players.add(p);
                      return p;
                    },
                  ),
                ),
              ),
            ),
          ),
        );
        for (int i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
        await tester.tap(find.text('看全集').first);
        for (int i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
        expect(find.byType(PlayerScreen), findsNothing);
        expect(repo.resolved, isEmpty);
        expect(players, isEmpty);
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
      }
    },
    variant: windows,
  );
}

class _DelayedSeasonCatalog extends MockCatalogRepository {
  _DelayedSeasonCatalog(this.seasons);

  final Future<List<SeasonInfo>> seasons;

  @override
  Future<List<SeasonInfo>> seriesSeasons(String seriesId) => seasons;
}

class _UnavailablePlaybackRepository extends MockPlaybackRepository {
  _UnavailablePlaybackRepository({required this.empty});
  final bool empty;
  final resolved = <String>[];
  @override
  Future<List<EpisodeInfo>> episodes(String seriesId) async => empty
      ? []
      : [
          EpisodeInfo(
            id: 'locked',
            seriesId: seriesId,
            number: 1,
            title: '',
            playable: false,
          ),
        ];
  @override
  Future<PlaybackBundle> resolve(String episodeId) {
    resolved.add(episodeId);
    return super.resolve(episodeId);
  }
}
