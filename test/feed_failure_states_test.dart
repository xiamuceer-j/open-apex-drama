import 'dart:async';

import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/remote/openhongguo_service.dart';
import 'package:apexduanju/data/repository/repositories.dart';
import 'package:apexduanju/models/catalog.dart';
import 'package:apexduanju/models/drama.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/home_screen.dart';
import 'package:apexduanju/screens/watch_feed_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/drama_card.dart';
import 'package:apexduanju/widgets/watch_feed_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Catalog extends CatalogRepository {
  _Catalog(this.load);
  Future<DramaPage> Function() load;
  @override
  Future<DramaPage> discoverFeed(String label, {String cursor = ''}) => load();
  @override
  Future<List<Drama>> newReleases({String? date}) async => [];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const emptyPage = DramaPage(items: [], cursor: '', hasMore: false);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final windows = TargetPlatformVariant.only(TargetPlatform.windows);
  for (final failure in <Object?>[
    null,
    const ApiException(code: 'TRANSPORT', message: 'offline', retryable: true),
    UnsupportedError('channel'),
  ]) {
    test(
      'SDK feed ${failure?.runtimeType ?? 'empty'} never supplies mock items',
      () async {
        final container = ProviderContainer(
          overrides: [
            catalogRepositoryProvider.overrideWithValue(
              _Catalog(() async {
                if (failure != null) throw failure;
                return emptyPage;
              }),
            ),
          ],
        );
        addTearDown(container.dispose);
        final result = await container.read(
          homeFeedProvider(const HomeFeedKey('推荐')).future,
        );
        expect(result.items, isEmpty);
      },
    );
  }

  for (final isFeed in [false, true]) {
    testWidgets(
      '${isFeed ? 'watch feed' : 'home'} shows loading error retry and empty without demo content',
      (tester) async {
        tester.view.physicalSize = const Size(900, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final gate = Completer<DramaPage>();
        final repository = _Catalog(() => gate.future);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              catalogRepositoryProvider.overrideWithValue(repository),
            ],
            child: MaterialApp(
              theme: AppTheme.light,
              home: Scaffold(
                body: isFeed
                    ? const WatchFeedScreen(active: false)
                    : const HomeScreen(),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.byType(WatchFeedPage), findsNothing);
        expect(find.byType(DramaCard), findsNothing);
        expect(find.text(mockHero.title), findsNothing);
        gate.completeError(
          const ApiException(
            code: 'TRANSPORT',
            message: 'offline',
            retryable: true,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('加载失败'), findsOneWidget);
        expect(find.byType(WatchFeedPage), findsNothing);
        expect(find.byType(DramaCard), findsNothing);
        repository.load = () async => emptyPage;
        await tester.tap(find.textContaining('重试').last);
        await tester.pumpAndSettle();
        expect(find.text('暂无推荐'), findsOneWidget);
        expect(find.text(mockHero.title), findsNothing);
        expect(tester.takeException(), isNull);
      },
      variant: windows,
    );
  }
}
