import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:apexduanju/widgets/desktop_player_frame.dart';
import 'package:apexduanju/models/playback.dart';
import 'package:apexduanju/models/series_detail.dart';

void main() {
  testWidgets('desktop frame includes every primary navigation destination', (
    tester,
  ) async {
    int? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: DesktopPlayerFrame(
          media: const SizedBox(),
          panel: const SizedBox(),
          immersive: false,
          panelOpen: true,
          onTogglePanel: () {},
          onNavigate: (i) => selected = i,
        ),
      ),
    );
    for (final (label, index) in [
      ('首页', 0),
      ('剧库', 1),
      ('排行榜', 2),
      ('最近更新', 3),
      ('随心看', 4),
      ('我的片库', 5),
      ('设置', 6),
    ]) {
      await tester.tap(find.byTooltip(label));
      expect(selected, index);
    }
  });

  testWidgets('season and episode areas scroll independently across ranges', (
    tester,
  ) async {
    int? picked;
    await tester.pumpWidget(
      MaterialApp(
        home: Align(
          alignment: Alignment.topRight,
          child: SizedBox(
            width: 340,
            height: 600,
            child: DesktopEpisodePanel(
              title: '剧名',
              seriesId: 'one',
              current: 67,
              episodes: [
                for (var number = 1; number <= 122; number++)
                  EpisodeInfo(
                    id: '$number',
                    seriesId: 'one',
                    number: number,
                    title: '',
                    playable: true,
                  ),
              ],
              loadSeasons: () async => [
                for (var index = 1; index <= 20; index++)
                  SeasonInfo(
                    seriesId: index == 1 ? 'one' : 'season-$index',
                    title: '剧名',
                    index: index,
                    episodeCount: 122,
                  ),
              ],
              loadEpisodes: (_) async => [],
              onPick: (_, number) => picked = number,
              onClose: () {},
              autoPlay: true,
              onToggleAutoPlay: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('1–50'), findsOneWidget);
    expect(find.text('51–100'), findsOneWidget);
    expect(find.text('101–122'), findsOneWidget);
    expect(find.byTooltip('第 51 集').hitTestable(), findsOneWidget);
    expect(find.byTooltip('第 1 集'), findsNothing);

    final seasons = find.byKey(const ValueKey('desktop-season-list'));
    final episodes = find.byType(GridView);
    final seasonPosition = tester.getTopLeft(find.text('第 1 季'));
    final rangePosition = tester.getTopLeft(find.text('51–100'));
    final seasonHeight = tester.getSize(seasons).height;
    final episodeHeight = tester.getSize(episodes).height;
    await tester.drag(episodes, const Offset(0, -220));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('第 1 季')), seasonPosition);
    expect(tester.getTopLeft(find.text('51–100')), rangePosition);

    await tester.drag(seasons, const Offset(0, -280));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('51–100')), rangePosition);
    await tester.tap(find.text('101–122'));
    await tester.pumpAndSettle();
    expect(tester.getSize(seasons).height, seasonHeight);
    expect(tester.getSize(episodes).height, episodeHeight);
    expect(find.byTooltip('第 101 集').hitTestable(), findsOneWidget);
    expect(find.byTooltip('第 51 集'), findsNothing);
    await tester.tap(find.byTooltip('第 101 集'));
    expect(picked, 101);
    expect(tester.takeException(), isNull);
  });

  testWidgets('episode panel shows five compact columns and current number', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Align(
          alignment: Alignment.topRight,
          child: SizedBox(
            width: 262,
            child: DesktopEpisodePanel(
              title: '剧名',
              seriesId: 'one',
              current: 3,
              episodes: List.generate(
                12,
                (i) => EpisodeInfo(
                  id: '$i',
                  seriesId: 'one',
                  number: i + 1,
                  title: '',
                  playable: true,
                ),
              ),
              loadSeasons: () async => [],
              loadEpisodes: (_) async => [],
              onPick: (_, _) {},
              onClose: () {},
              autoPlay: true,
              onToggleAutoPlay: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.byTooltip('第 1 集')).dy,
      tester.getTopLeft(find.byTooltip('第 5 集')).dy,
    );
    expect(
      tester.getTopLeft(find.byTooltip('第 6 集')).dy,
      greaterThan(tester.getTopLeft(find.byTooltip('第 1 集')).dy),
    );
    expect(find.text('正在看 3'), findsOneWidget);
  });

  testWidgets(
    'episode viewport stays fixed while loading and changing seasons',
    (tester) async {
      final pending = Completer<List<EpisodeInfo>>();
      SeasonInfo? pickedSeason;
      int? pickedNumber;
      List<EpisodeInfo> episodes(String series, int count) => [
        for (var number = 1; number <= count; number++)
          EpisodeInfo(
            id: '$series-$number',
            seriesId: series,
            number: number,
            title: '',
            playable: number != 2,
          ),
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: Align(
            alignment: Alignment.topRight,
            child: SizedBox(
              width: 340,
              height: 600,
              child: DesktopEpisodePanel(
                title: '剧名',
                seriesId: 'one',
                current: 50,
                episodes: episodes('one', 122),
                loadSeasons: () async => [
                  const SeasonInfo(
                    seriesId: 'one',
                    title: '剧名',
                    index: 1,
                    episodeCount: 122,
                  ),
                  const SeasonInfo(
                    seriesId: 'two',
                    title: '剧名',
                    index: 2,
                    episodeCount: 12,
                  ),
                ],
                loadEpisodes: (_) => pending.future,
                onPick: (season, number) {
                  pickedSeason = season;
                  pickedNumber = number;
                },
                onClose: () {},
                autoPlay: true,
                onToggleAutoPlay: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final grid = find.byType(GridView);
      final originalBounds = tester.getRect(grid);
      final seasonBounds = tester.getRect(
        find.byKey(const ValueKey('desktop-season-list')),
      );
      await tester.tap(find.text('第 2 季'));
      await tester.pump();
      expect(
        tester.getTopLeft(find.byType(LinearProgressIndicator)).dy,
        originalBounds.top,
      );
      pending.complete(episodes('two', 12));
      await tester.pumpAndSettle();
      expect(tester.getRect(grid), originalBounds);
      expect(
        tester.getRect(find.byKey(const ValueKey('desktop-season-list'))),
        seasonBounds,
      );
      await tester.tap(find.byTooltip('第 2 集暂不可播放'));
      expect(pickedNumber, isNull);
      await tester.tap(find.byTooltip('第 3 集'));
      expect(pickedSeason?.seriesId, 'two');
      expect(pickedNumber, 3);
      expect(tester.takeException(), isNull);
    },
  );

  for (final (height, scale) in [(545.0, 1.5), (600.0, 2.0)]) {
    testWidgets('short sidebar stays usable at $scale text scale', (
      tester,
    ) async {
      await tester.pumpWidget(_panelHarness(height: height, scale: scale));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        tester.getSize(find.byType(GridView)).height,
        greaterThanOrEqualTo(80),
      );
      expect(find.byTooltip('第 1 集').hitTestable(), findsOneWidget);
      expect(find.text('自动播放下一集').hitTestable(), findsOneWidget);
      await tester.ensureVisible(find.text('第 2 季'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('第 2 季'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ChoiceChip>(
              find.ancestor(
                of: find.text('第 2 季'),
                matching: find.byType(ChoiceChip),
              ),
            )
            .selected,
        isTrue,
      );
      expect(find.byTooltip('第 1 集').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  }

  testWidgets('autoplay preserves the range being browsed in another season', (
    tester,
  ) async {
    await tester.pumpWidget(_panelHarness());
    await tester.pumpAndSettle();
    await tester.tap(find.text('第 2 季'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('101–150'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('第 101 集').hitTestable(), findsOneWidget);
    await tester.pumpWidget(_panelHarness(current: 2));
    await tester.pumpAndSettle();
    expect(find.byTooltip('第 101 集').hitTestable(), findsOneWidget);
    await tester.tap(find.text('第 1 季'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('第 1 集').hitTestable(), findsOneWidget);
    await tester.pumpWidget(_panelHarness(current: 51));
    await tester.pumpAndSettle();
    expect(find.byTooltip('第 51 集').hitTestable(), findsOneWidget);
    expect(find.byTooltip('第 1 集'), findsNothing);
  });

  testWidgets(
    'active range stays visible when resuming or advancing playback',
    (tester) async {
      await tester.pumpWidget(_panelHarness(current: 901, count: 1000));
      await tester.pumpAndSettle();
      expect(find.text('901–950').hitTestable(), findsOneWidget);
      expect(find.byTooltip('第 901 集').hitTestable(), findsOneWidget);
      await tester.pumpWidget(_panelHarness(current: 51, count: 1000));
      await tester.pumpAndSettle();
      expect(find.text('51–100').hitTestable(), findsOneWidget);
      expect(find.byTooltip('第 51 集').hitTestable(), findsOneWidget);
    },
  );
}

Widget _panelHarness({
  double height = 600,
  double scale = 1,
  int current = 1,
  int count = 150,
}) {
  List<EpisodeInfo> episodes(String id) => [
    for (var number = 1; number <= count; number++)
      EpisodeInfo(
        id: '$id-$number',
        seriesId: id,
        number: number,
        title: '',
        playable: true,
      ),
  ];
  return MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(scale)),
      child: Align(
        alignment: Alignment.topRight,
        child: SizedBox(
          width: 280,
          height: height,
          child: DesktopEpisodePanel(
            title: '剧名',
            seriesId: 'one',
            current: current,
            episodes: episodes('one'),
            loadSeasons: () async => [
              const SeasonInfo(
                seriesId: 'one',
                title: '剧名',
                index: 1,
                episodeCount: 150,
              ),
              const SeasonInfo(
                seriesId: 'two',
                title: '剧名',
                index: 2,
                episodeCount: 150,
              ),
            ],
            loadEpisodes: (id) async => episodes(id),
            onPick: (_, _) {},
            onClose: () {},
            autoPlay: true,
            onToggleAutoPlay: () {},
          ),
        ),
      ),
    ),
  );
}
