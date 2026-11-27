import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:apexduanju/app.dart';
import 'package:apexduanju/app_state/appearance.dart';
import 'package:apexduanju/app_state/playback_prefs.dart';
import 'package:apexduanju/data/local/watch_store.dart';
import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/models/catalog.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/providers/watch_providers.dart';
import 'package:apexduanju/screens/home_screen.dart';
import 'package:apexduanju/screens/drama_detail_screen.dart';
import 'package:apexduanju/screens/desktop_drama_detail.dart';
import 'package:apexduanju/screens/watch_feed_screen.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/widgets/drama_card.dart';
import 'package:apexduanju/widgets/page_header.dart';

import 'support/fake_platform_player.dart';

void main() {
  final windows = TargetPlatformVariant.only(TargetPlatform.windows);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    appearanceMode.value = ThemeMode.light;
    windowsAutoPlayNotifier.value = true;
  });
  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1440, 900);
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
          filterPanelProvider.overrideWith(
            (ref) async => [
              FilterGroupData(
                key: 'genre',
                name: '题材',
                options: [('全部', ''), ('古装', '古装')],
              ),
              FilterGroupData(
                key: 'status',
                name: '状态',
                options: [('全部', ''), ('连载中', 'ongoing')],
              ),
            ],
          ),
        ],
        child: const ApexApp(),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
  }

  testWidgets('desktop home uses a recent grid and compact channel selector', (
    tester,
  ) async {
    await pumpApp(tester);
    expect(find.byTooltip('推荐频道'), findsOneWidget);
    await tester.tap(find.byTooltip('推荐频道'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('电影').last);
    await tester.pumpAndSettle();
    final recommendation = tester
        .widgetList<DramaCard>(find.byType(DramaCard))
        .first;
    expect(recommendation.drama.kind, '电影');
    final scroll = find.descendant(
      of: find.byType(HomeScreen),
      matching: find.byType(CustomScrollView),
    );
    await tester.drag(scroll, const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('desktop-recent-grid')), findsOneWidget);
    expect(find.byType(DramaCard).hitTestable(), findsWidgets);
    expect(tester.takeException(), isNull);
  }, variant: windows);

  testWidgets(
    'desktop library exposes both primary filters without expansion',
    (tester) async {
      await pumpApp(tester);
      await tester.tap(find.byTooltip('剧库'));
      await tester.pumpAndSettle();
      expect(find.text('状态').hitTestable(), findsOneWidget);
      expect(find.text('连载中').hitTestable(), findsOneWidget);
      expect(
        find.byKey(const ValueKey('desktop-filter-panel')),
        findsOneWidget,
      );
    },
    variant: windows,
  );

  testWidgets(
    'following updates filter uses saved favorites and can restore all',
    (tester) async {
      await pumpApp(tester);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(HomeScreen)),
      );
      final favorite = mockDramas.last;
      await container
          .read(favoritesProvider.notifier)
          .toggleFavorite(snapshotFromDrama(favorite));
      await tester.tap(find.byTooltip('最近更新'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('正在追的'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widgetList<DramaCard>(find.byType(DramaCard))
            .map((w) => w.drama.id)
            .toList(),
        [favorite.id],
      );
      await tester.tap(find.text('全部更新'));
      await tester.pumpAndSettle();
      expect(find.byType(DramaCard), findsNWidgets(8));
    },
    variant: windows,
  );

  testWidgets(
    'desktop playback settings persist automatic next episode preference',
    (tester) async {
      await pumpApp(tester);
      await tester.tap(find.byTooltip('设置'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('播放').first);
      await tester.pumpAndSettle();
      expect(find.text('自动连播下一集'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('desktop-autoplay-setting')));
      await tester.pumpAndSettle();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('playback.windowsAutoPlay.v1'), isFalse);
    },
    variant: windows,
  );

  testWidgets('desktop detail keeps its title in the toolbar breadcrumb', (
    tester,
  ) async {
    await pumpApp(tester);
    await tester.tap(find.byTooltip('查看详情：${mockHero.title}').first);
    await tester.pumpAndSettle();
    expect(find.text('首页 / 剧集详情'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(DesktopDramaDetail),
        matching: find.byType(PageHeader),
      ),
      findsNothing,
    );
    expect(find.text('01'), findsOneWidget);
  }, variant: windows);

  testWidgets(
    'desktop feed full-series action opens detail and pauses preview',
    (tester) async {
      final players = <FakePlatformPlayer>[];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            catalogRepositoryProvider.overrideWithValue(
              MockCatalogRepository(),
            ),
            playbackRepositoryProvider.overrideWithValue(
              MockPlaybackRepository(),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: WatchFeedScreen(
                environment: PlayerEnvironment(
                  platformPlayerFactory: () {
                    final player = FakePlatformPlayer();
                    players.add(player);
                    return player;
                  },
                ),
              ),
            ),
          ),
        ),
      );
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      await tester.tap(find.text('看全集').first);
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(find.byType(DramaDetailScreen), findsOneWidget);
      expect(players.where((p) => p.state.playing), isEmpty);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
    variant: windows,
  );
}
