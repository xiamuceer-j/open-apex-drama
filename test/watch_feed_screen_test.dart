import 'dart:async';

import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/remote/openhongguo_service.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/data/repository/repositories.dart';
import 'package:apexduanju/models/catalog.dart';
import 'package:apexduanju/models/drama.dart';
import 'package:apexduanju/models/playback.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/watch_feed_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Catalog extends CatalogRepository {
  _Catalog(this.load);

  final Future<DramaPage> Function(String) load;

  @override
  Future<DramaPage> discoverFeed(String label, {String cursor = ''}) =>
      load(cursor);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Playback extends MockPlaybackRepository {
  _Playback(this.load);

  final Future<List<EpisodeInfo>> Function(String) load;

  @override
  Future<List<EpisodeInfo>> episodes(String id) => load(id);
}

Future<void> _pumpFeed(
  WidgetTester tester,
  _Catalog catalog, {
  Future<List<EpisodeInfo>> Function(String)? episodes,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        catalogRepositoryProvider.overrideWithValue(catalog),
        playbackRepositoryProvider.overrideWithValue(
          _Playback(episodes ?? (_) async => []),
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(body: WatchFeedScreen()),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _swipeForward(WidgetTester tester) async {
  await tester.drag(find.byType(PageView), const Offset(0, -450));
  await tester.pumpAndSettle();
}

void main() {
  final Drama second = mockFeatured[1];
  final Drama third = mockFeatured[2];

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
