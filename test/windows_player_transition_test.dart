import 'dart:async';

import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/app_state/playback_prefs.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/providers/watch_providers.dart';
import 'package:apexduanju/screens/player_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_platform_player.dart';

void main() {
  late List<FakePlatformPlayer> players;
  Future<void>? nextOpenGate;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    playbackRateNotifier.value = 1;
    players = [];
    nextOpenGate = null;
  });

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 720);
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
        child: MaterialApp(
          theme: AppTheme.light,
          home: PlayerScreen(
            drama: mockHero,
            environment: PlayerEnvironment(
              platformPlayerFactory: () {
                final player = FakePlatformPlayer();
                player.openGate = nextOpenGate;
                players.add(player);
                return player;
              },
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    expect(players.first.state.playing, isTrue);
    await tester.pump(const Duration(seconds: 4));
  }

  bool controlsVisible(WidgetTester tester) {
    final wrapper = find
        .ancestor(
          of: find.byTooltip('返回'),
          matching: find.byType(AnimatedOpacity),
        )
        .first;
    return tester.widget<AnimatedOpacity>(wrapper).opacity > 0;
  }

  testWidgets(
    'Windows EOF does not reveal hidden controls during next episode',
    (tester) async {
      await open(tester);
      expect(controlsVisible(tester), isFalse);
      players.first.emitEpisodeEnd();
      await tester.pump();
      expect(controlsVisible(tester), isFalse);
      await settle(tester);
      expect(find.textContaining('第2集'), findsWidgets);
      expect(controlsVisible(tester), isFalse);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('Windows keyboard next keeps controls hidden', (tester) async {
    await open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.pump();
    expect(controlsVisible(tester), isFalse);
    await settle(tester);
    expect(find.textContaining('第2集'), findsWidgets);
    expect(controlsVisible(tester), isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Windows user pause reveals controls', (tester) async {
    await open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(players.first.state.playing, isFalse);
    expect(controlsVisible(tester), isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Windows next episode adopts buffered player without reopening', (
    tester,
  ) async {
    await open(tester);
    final active = players.single;
    active.tickPosition(const Duration(seconds: 101));
    await settle(tester);
    expect(players, hasLength(2));
    final standby = players.last;
    expect(standby.state.playing, isFalse);
    standby.tickBuffer(const Duration(seconds: 6));
    await tester.pump();
    active.emitEpisodeEnd();
    await settle(tester);
    expect(active.disposed, isTrue);
    expect(standby.state.playing, isTrue);
    expect(standby.openPlayArguments, [false]);
    expect(controlsVisible(tester), isFalse);
    expect(find.textContaining('第2集'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(players.every((p) => p.disposed), isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets(
    'Windows current buffering releases standby and resumes preparation',
    (tester) async {
      await open(tester);
      players.first.tickPosition(const Duration(seconds: 101));
      await settle(tester);
      expect(players, hasLength(2));
      players.first.emitBuffering(true);
      await tester.pump();
      expect(players.last.disposed, isTrue);
      players.first.emitBuffering(false);
      await settle(tester);
      expect(players, hasLength(3));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('Windows unready preload falls back without waiting for buffer', (
    tester,
  ) async {
    await open(tester);
    players.first.tickPosition(const Duration(seconds: 101));
    await settle(tester);
    expect(players, hasLength(2));
    final standby = players.last;
    players.first.emitEpisodeEnd();
    await settle(tester);
    expect(standby.disposed, isTrue);
    expect(players.last.state.playing, isTrue);
    expect(find.textContaining('第2集'), findsWidgets);
    expect(controlsVisible(tester), isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Windows prebuffer timing accounts for playback speed', (
    tester,
  ) async {
    playbackRateNotifier.value = 2;
    await open(tester);
    players.first.tickPosition(const Duration(seconds: 79));
    await settle(tester);
    expect(players, hasLength(1));
    players.first.tickPosition(const Duration(seconds: 80));
    await settle(tester);
    expect(players, hasLength(2));
    players.last.tickBuffer(const Duration(seconds: 6));
    await tester.pump();
    players.first.emitEpisodeEnd();
    await settle(tester);
    expect(players.last.state.rate, 2);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Windows disabling autoplay cancels standby and stops at EOF', (
    tester,
  ) async {
    await open(tester);
    players.first.tickPosition(const Duration(seconds: 101));
    await settle(tester);
    expect(players, hasLength(2));
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump(const Duration(milliseconds: 300));
    tester.view.physicalSize = const Size(600, 900);
    await tester.pump();
    await tester.tap(
      find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.label == '自动播放',
      ),
    );
    await tester.pump();
    expect(players.last.disposed, isTrue);
    players.first.emitEpisodeEnd();
    await settle(tester);
    expect(players, hasLength(2));
    expect(players.first.disposed, isFalse);
    expect(controlsVisible(tester), isTrue);
    expect(find.textContaining('第1集'), findsWidgets);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Windows episode-end sleep cancels standby', (tester) async {
    await open(tester);
    players.first.tickPosition(const Duration(seconds: 101));
    await settle(tester);
    expect(players, hasLength(2));
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byTooltip('定时关闭'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('播完本集'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(players.last.disposed, isTrue);
    players.first.tickPosition(const Duration(seconds: 110));
    await settle(tester);
    expect(players, hasLength(2));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets(
    'Windows pause during cold transition applies to the new episode',
    (tester) async {
      await open(tester);
      final old = players.first;
      final gate = Completer<void>();
      nextOpenGate = gate.future;
      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(old.state.playing, isFalse, reason: 'old audio must stay paused');
      gate.complete();
      await settle(tester);
      expect(players.last.state.playing, isFalse);
      expect(find.textContaining('第2集'), findsWidgets);
      expect(controlsVisible(tester), isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('Windows cached URL retry preserves pause during loading', (
    tester,
  ) async {
    await open(tester);
    final gate = Completer<void>();
    nextOpenGate = gate.future;
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await settle(tester);
    expect(players, hasLength(2));
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    nextOpenGate = null;
    players.last.emitError('cached URL expired');
    await settle(tester);
    gate.complete();
    await settle(tester);
    expect(players, hasLength(3));
    expect(players.last.state.playing, isFalse);
    expect(find.textContaining('第2集'), findsWidgets);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Windows rapid next discards an unfinished previous open', (
    tester,
  ) async {
    await open(tester);
    final gate = Completer<void>();
    nextOpenGate = gate.future;
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await settle(tester);
    final abandoned = players.last;
    expect(players, hasLength(2));
    nextOpenGate = null;
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await settle(tester);
    expect(abandoned.disposed, isTrue);
    expect(find.textContaining('第3集'), findsWidgets);
    gate.complete();
    await settle(tester);
    expect(players, hasLength(3));
    expect(players.where((p) => !p.disposed), hasLength(1));
    expect(players.last.state.playing, isTrue);
    expect(abandoned.calls, isNot(contains('play')));
    expect(find.textContaining('第3集'), findsWidgets);
    expect(controlsVisible(tester), isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Windows exit releases an unfinished cold output', (
    tester,
  ) async {
    await open(tester);
    final gate = Completer<void>();
    nextOpenGate = gate.future;
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await settle(tester);
    expect(players, hasLength(2));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    gate.complete();
    await settle(tester);
    expect(players.every((p) => p.disposed), isTrue);
    expect(players.last.calls, isNot(contains('play')));
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Windows failed next cannot resume or relabel the previous video', (
    tester,
  ) async {
    await open(tester);
    final store = await ProviderScope.containerOf(
      tester.element(find.byType(PlayerScreen)),
    ).read(watchStoreProvider.future);
    final old = players.first;
    old.tickPosition(const Duration(seconds: 37));
    await tester.pump();
    final gate = Completer<void>();
    nextOpenGate = gate.future;
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await settle(tester);
    gate.completeError(StateError('network failure'));
    await settle(tester);
    expect(find.text('播放失败，请重试'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(old.state.playing, isFalse);
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
    final history = store.history().firstWhere((h) => h.seriesId == mockHero.id);
    expect(history.lastEpisodeNumber, 1);
    expect(history.progressSeconds, 37);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
