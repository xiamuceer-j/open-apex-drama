import 'dart:async';

import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/local/watch_store.dart';
import 'package:apexduanju/app_state/playback_prefs.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/providers/watch_providers.dart';
import 'package:apexduanju/screens/player_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_platform_player.dart';

void main() {
  late List<FakePlatformPlayer> players;
  Future<void>? nextOpenGate;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    playbackRateNotifier.value = 1;
    windowsAutoPlayNotifier.value = true;
    players = [];
    nextOpenGate = null;
  });

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  Future<void> open(WidgetTester tester, {FocusNode? inputFocus}) async {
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
          builder: inputFocus == null
              ? null
              : (context, child) => Stack(
                  children: [
                    child!,
                    Align(
                      alignment: Alignment.topCenter,
                      child: Overlay(
                        initialEntries: [
                          OverlayEntry(
                            builder: (_) => Align(
                              alignment: Alignment.topCenter,
                              child: Material(
                                child: TextField(focusNode: inputFocus),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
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
    final wrapper = find.byKey(const ValueKey('player-controls'));
    return tester.widget<AnimatedOpacity>(wrapper).opacity > 0;
  }

  for (final width in [600.0, 900.0, 1440.0]) {
    testWidgets(
      'Windows transport remains reachable at $width width and 150 percent text',
      (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 1.5;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await open(tester);
        tester.view.physicalSize = Size(width, 720);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        for (final tooltip in ['播放', '上一集', '下一集', '静音', '选集', '全屏']) {
          expect(find.byTooltip(tooltip).hitTestable(), findsOneWidget);
        }
        await tester.tap(find.byTooltip('更多播放操作'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('收藏').hitTestable());
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('更多播放操作'));
        await tester.pumpAndSettle();
        expect(find.text('取消收藏').hitTestable(), findsOneWidget);
        expect(find.text('清晰度').hitTestable(), findsOneWidget);
        expect(find.text('播放设置').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  }

  testWidgets(
    'Windows frame header and transport match preview without replacing playback',
    (tester) async {
      await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('desktop-player-header')),
          matching: find.byTooltip('关闭选集面板').hitTestable(),
        ),
        findsOneWidget,
      );
      expect(find.text('已暂停'), findsOneWidget);
      final transport = find.byKey(const ValueKey('desktop-transport'));
      expect(
        find.descendant(of: transport, matching: find.byTooltip('收藏')),
        findsOneWidget,
      );
      expect(find.textContaining('PageUp / PageDown'), findsOneWidget);
      final active = players.first;
      await tester.tap(find.byTooltip('关闭选集面板'));
      await tester.pump();
      expect(players, hasLength(1));
      expect(active.state.playing, isFalse);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Windows player honors the saved autoplay preference and persists toggles',
    (tester) async {
      windowsAutoPlayNotifier.value = false;
      await open(tester);
      final switchFinder = find.widgetWithText(SwitchListTile, '自动播放下一集');
      expect(tester.widget<SwitchListTile>(switchFinder).value, isFalse);
      await tester.tap(switchFinder);
      await tester.pump();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('playback.windowsAutoPlay.v1'), isTrue);
      expect(windowsAutoPlayNotifier.value, isTrue);
      await settle(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Windows cursor hides with controls and returns on movement or pause',
    (tester) async {
      await open(tester);
      final mouse = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        pointer: 1,
      );
      await mouse.addPointer(location: const Offset(600, 350));
      await mouse.moveTo(const Offset(610, 350));
      await tester.pump();
      expect(
        tester.binding.mouseTracker.debugDeviceActiveCursor(1),
        SystemMouseCursors.basic,
      );
      await tester.pump(const Duration(seconds: 4));
      expect(controlsVisible(tester), isFalse);
      expect(
        tester.binding.mouseTracker.debugDeviceActiveCursor(1),
        SystemMouseCursors.none,
      );
      await mouse.moveTo(const Offset(620, 350));
      await tester.pump();
      expect(controlsVisible(tester), isTrue);
      expect(
        tester.binding.mouseTracker.debugDeviceActiveCursor(1),
        SystemMouseCursors.basic,
      );
      await tester.pump(const Duration(seconds: 4));
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(
        tester.binding.mouseTracker.debugDeviceActiveCursor(1),
        SystemMouseCursors.basic,
      );
      await mouse.removePointer();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Windows conventional keyboard controls change playback volume and position',
    (tester) async {
      await open(tester);
      final active = players.first;
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.pump();
      expect(active.state.playing, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.pump();
      expect(active.state.playing, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(active.state.volume, closeTo(95, 0.001));
      expect(find.textContaining('第1集'), findsWidgets);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(active.state.volume, 100);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit5);
      await tester.pump();
      expect(active.state.position, const Duration(seconds: 60));
      await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
      await tester.pump();
      expect(active.state.position, const Duration(seconds: 50));
      await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
      await tester.pump();
      expect(active.state.position, const Duration(seconds: 60));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(active.state.position, const Duration(seconds: 65));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(active.state.position, const Duration(seconds: 60));
      await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
      await tester.pump();
      expect(active.state.volume, 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(active.state.volume, closeTo(5, 0.001));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('Windows held toggle is single action but held seek repeats', (
    tester,
  ) async {
    await open(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyK);
    await tester.pump();
    expect(players.first.state.playing, isFalse);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    expect(players.first.state.position, const Duration(seconds: 10));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets(
    'Windows space ignores modifiers and focused buttons cannot double-activate',
    (tester) async {
      await open(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(players.first.state.playing, isTrue);
      Focus.of(tester.element(find.byIcon(Icons.skip_next_rounded)))
          .requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await settle(tester);
      expect(players.first.state.playing, isFalse);
      expect(find.textContaining('第1集'), findsWidgets);
      expect(players, hasLength(1));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('Windows playback shortcuts leave editable input alone', (
    tester,
  ) async {
    final focus = FocusNode();
    await open(tester, inputFocus: focus);
    focus.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(players.first.state.playing, isTrue);
    expect(players.first.state.volume, 100);
    expect(find.textContaining('第1集'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
    focus.dispose();
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Windows modal sheet does not consume playback shortcuts', (
    tester,
  ) async {
    await open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byTooltip('定时关闭'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.pump();
    expect(players.first.state.playing, isFalse);
    expect(find.textContaining('第1集'), findsWidgets);
    expect(players, hasLength(1));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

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

  testWidgets(
    'Windows new player resets playback button and progress snapshots',
    (tester) async {
      await open(tester);
      players.first.tickPosition(const Duration(seconds: 119));
      await settle(tester);
      players.last.tickBuffer(const Duration(seconds: 6));
      await tester.pump();
      players.first.emitEpisodeEnd();
      await settle(tester);
      expect(players.last.state.playing, isTrue);
      expect(find.byTooltip('暂停'), findsOneWidget);
      expect(find.text('00:00 / 02:00'), findsOneWidget);
      expect(find.textContaining('01:59'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(find.byTooltip('播放'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(find.byTooltip('暂停'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('Windows EOF buffering pulse preserves the prepared player', (
    tester,
  ) async {
    await open(tester);
    players.first.tickPosition(const Duration(seconds: 119));
    await settle(tester);
    final standby = players.last;
    standby.tickBuffer(const Duration(seconds: 6));
    await tester.pump();
    players.first.emitBuffering(true);
    await tester.pump(const Duration(milliseconds: 50));
    players.first.emitEpisodeEnd();
    await settle(tester);
    expect(standby.disposed, isFalse);
    expect(players, hasLength(2));
    expect(standby.state.playing, isTrue);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets(
    'Windows transient buffering does not throw away next episode cache',
    (tester) async {
      await open(tester);
      players.first.tickPosition(const Duration(seconds: 101));
      await settle(tester);
      final standby = players.last;
      players.first.emitBuffering(true);
      await tester.pump(const Duration(milliseconds: 100));
      players.first.emitBuffering(false);
      await tester.pump(const Duration(seconds: 1));
      expect(standby.disposed, isFalse);
      expect(players, hasLength(2));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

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
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();
      expect(players.last.disposed, isTrue);
      players.first.emitBuffering(false);
      await settle(tester);
      expect(players, hasLength(3));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('Windows decoded short buffer is reused without reopening', (
    tester,
  ) async {
    await open(tester);
    players.first.tickPosition(const Duration(seconds: 101));
    await settle(tester);
    expect(players, hasLength(2));
    final standby = players.last;
    standby.tickBuffer(const Duration(seconds: 2));
    await tester.pump();
    players.first.emitEpisodeEnd();
    await settle(tester);
    expect(standby.disposed, isFalse);
    expect(players, hasLength(2));
    expect(standby.openPlayArguments, [false]);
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

  testWidgets('Windows lock keeps keyboard focus on the unlock button', (
    tester,
  ) async {
    await open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byTooltip('锁定控制层'));
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump(const Duration(seconds: 4));
    expect(find.byTooltip('解除锁定').hitTestable(), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(controlsVisible(tester), isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Windows mini player releases standby until the window returns', (
    tester,
  ) async {
    const channel = MethodChannel('apexduanju/mini_player');
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await open(tester);
    final active = players.first;
    active.emitVideoParams(const VideoParams(dw: 720, dh: 1280));
    active.tickPosition(const Duration(seconds: 101));
    await settle(tester);
    expect(players, hasLength(2));
    final standby = players.last;

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byTooltip('打开小窗'));
    await settle(tester);
    expect(calls, ['enter']);
    expect(standby.disposed, isTrue);
    active.tickPosition(const Duration(seconds: 102));
    await settle(tester);
    expect(players, hasLength(2));

    await tester.tap(find.byTooltip('返回播放窗口'));
    await settle(tester);
    expect(calls, ['enter', 'exit']);
    active.tickPosition(const Duration(seconds: 103));
    await settle(tester);
    expect(players, hasLength(3));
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

  testWidgets(
    'Windows failed next cannot resume or relabel the previous video',
    (tester) async {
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
      final history = store.history().firstWhere(
        (h) => h.seriesId == mockHero.id,
      );
      expect(history.lastEpisodeNumber, 1);
      expect(history.progressSeconds, 37);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('Windows mouse wheel over video does not change episodes', (
    tester,
  ) async {
    await open(tester);
    final active = players.first;
    active.tickPosition(const Duration(seconds: 37));
    await tester.pump();
    await tester.sendEventToBinding(
      const PointerScrollEvent(
        position: Offset(420, 350),
        scrollDelta: Offset(0, 180),
      ),
    );
    await settle(tester);
    expect(players, [active]);
    expect(active.state.position.inSeconds, 37);
    expect(find.textContaining('第1集'), findsWidgets);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Windows episode panel selection and resizing keep the session', (
    tester,
  ) async {
    await open(tester);
    final active = players.first;
    active.tickPosition(const Duration(seconds: 37));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('desktop-episode-panel')).hitTestable(),
      findsOneWidget,
    );
    final episode = find.descendant(
      of: find.byKey(const ValueKey('desktop-episode-panel')),
      matching: find.byTooltip('第 1 集'),
    );
    final surface = find
        .descendant(of: episode, matching: find.byType(Material))
        .first;
    expect(
      tester.widget<Material>(surface).color!.computeLuminance(),
      lessThan(0.15),
      reason: 'immersive episode panel uses a dark surface',
    );
    final panel = find.byKey(const ValueKey('desktop-episode-panel'));
    final divider = find.byKey(const ValueKey('desktop-panel-resize'));
    expect(tester.getSize(panel).width, 340);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(divider));
    await mouse.down(tester.getCenter(divider));
    await mouse.moveBy(const Offset(-800, 0));
    await mouse.up();
    await tester.pump();
    expect(tester.getSize(panel).width, 520);
    tester.view.physicalSize = const Size(1000, 720);
    await tester.pump();
    expect(tester.getSize(panel).width, lessThan(520));
    tester.view.physicalSize = const Size(1280, 720);
    await tester.pump();
    expect(tester.getSize(panel).width, 520);
    await mouse.moveTo(tester.getCenter(divider));
    await mouse.down(tester.getCenter(divider));
    await mouse.moveBy(const Offset(700, 0));
    await mouse.up();
    await tester.pump();
    expect(tester.getSize(panel).width, 280);
    tester.view.physicalSize = const Size(900, 720);
    await tester.pump();
    expect(
      find.byKey(const ValueKey('desktop-episode-panel')).hitTestable(),
      findsNothing,
    );
    tester.view.physicalSize = const Size(1440, 900);
    await tester.pump();
    expect(players, hasLength(1));
    expect(active.state.position.inSeconds, 37);
    expect(active.state.playing, isTrue);
    await mouse.moveTo(const Offset(610, 350));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('关闭选集面板'));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await settle(tester);
    expect(
      find.byKey(const ValueKey('desktop-episode-panel')).hitTestable(),
      findsNothing,
    );
    await mouse.moveTo(const Offset(620, 350));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('展开选集面板'));
    await tester.pump();
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('desktop-episode-panel')),
        matching: find.byTooltip('第 3 集'),
      ),
    );
    await settle(tester);
    expect(find.textContaining('第3集'), findsWidgets);
    expect(players.last.state.playing, isTrue);
    expect(tester.takeException(), isNull);
    await mouse.removePointer();
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  testWidgets('Windows initial playback resumes matching unfinished history', (
    tester,
  ) async {
    await open(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(PlayerScreen)),
    );
    await container
        .read(historyProvider.notifier)
        .upsertWatchProgress(
          snapshotFromDrama(
            mockHero,
            episodeNumber: 1,
            progressSeconds: 37,
            durationSeconds: 120,
          ),
        );
    // Reopen a new route while retaining the store, avoiding disposal progress writes.
    final result = openPlayer(
      tester.element(find.byType(PlayerScreen)),
      mockHero,
      environment: PlayerEnvironment(
        platformPlayerFactory: () {
          final p = FakePlatformPlayer();
          players.add(p);
          return p;
        },
      ),
    );
    await settle(tester);
    expect(players.last.state.position.inSeconds, 37);
    expect(players.last.state.playing, isTrue);
    Navigator.of(tester.element(find.byType(PlayerScreen).last)).pop();
    await settle(tester);
    await result;
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
