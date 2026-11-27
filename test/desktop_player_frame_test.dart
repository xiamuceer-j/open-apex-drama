import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:apexduanju/widgets/desktop_player_frame.dart';
import 'package:apexduanju/models/playback.dart';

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
}
