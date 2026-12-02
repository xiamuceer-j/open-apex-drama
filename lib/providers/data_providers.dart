import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/local/watch_store.dart';
import '../data/repository/mock_repositories.dart';
import '../data/repository/repositories.dart';
import '../data/repository/sdk_repositories.dart';
import '../data/remote/openhongguo_service.dart';
import '../models/catalog.dart';
import '../models/drama.dart';
import '../models/playback.dart';
import '../models/series_detail.dart';
import 'watch_providers.dart';

/// 数据源模式：SDK 直连 / mock 演示。
enum DataMode { sdk, mock }

class DataModeNotifier extends Notifier<DataMode> {
  @override
  DataMode build() => DataMode.sdk;

  void set(DataMode mode) => state = mode;

  void toggle() => state = state == DataMode.sdk ? DataMode.mock : DataMode.sdk;
}

final NotifierProvider<DataModeNotifier, DataMode> dataModeProvider =
    NotifierProvider<DataModeNotifier, DataMode>(DataModeNotifier.new);

final Provider<CatalogRepository> catalogRepositoryProvider =
    Provider<CatalogRepository>((Ref ref) {
  switch (ref.watch(dataModeProvider)) {
    case DataMode.sdk:
      return SdkCatalogRepository(
        watchedSeriesIds: () => _watchedSeriesIds(ref),
      );
    case DataMode.mock:
      return MockCatalogRepository();
  }
});

/// 观看历史里的剧 id：详情页推荐据此把看过的排到后面。
/// 数据层不直接依赖 Riverpod，这里把读取方式注入给仓库。
Set<String> _watchedSeriesIds(Ref ref) {
  final WatchStore? store = ref.read(watchStoreProvider).value;
  if (store == null) {
    return const <String>{};
  }
  return <String>{for (final WatchSnapshot item in store.history()) item.seriesId};
}

final Provider<PlaybackRepository> playbackRepositoryProvider =
    Provider<PlaybackRepository>((Ref ref) {
  switch (ref.watch(dataModeProvider)) {
    case DataMode.sdk:
      return SdkPlaybackRepository();
    case DataMode.mock:
      return MockPlaybackRepository();
  }
});

final Provider<RankRepository> rankRepositoryProvider =
    Provider<RankRepository>((Ref ref) {
  switch (ref.watch(dataModeProvider)) {
    case DataMode.sdk:
      return SdkRankRepository();
    case DataMode.mock:
      return MockRankRepository();
  }
});

/// 榜单页（按 contentId/boardId 缓存不同 Tab）。
final rankPageProvider =
    FutureProvider.family<RankPage, ({String contentId, String boardId})>((
      Ref ref,
      ({String contentId, String boardId}) ids,
    ) {
      return ref
          .watch(rankRepositoryProvider)
          .rankPage(contentId: ids.contentId, boardId: ids.boardId);
    });

/// 搜索首页（热搜 + 猜你想搜）。
final searchHomeProvider = FutureProvider<SearchHome>((Ref ref) {
  return ref.watch(catalogRepositoryProvider).searchHome();
});

/// 搜索联想词（输入变化时 debounce 后调用）。
final suggestProvider = FutureProvider.autoDispose.family<List<String>, String>(
  (Ref ref, String prefix) {
    return ref.watch(catalogRepositoryProvider).suggest(prefix);
  },
);

/// 搜索结果。
final searchResultProvider = FutureProvider.autoDispose
    .family<SearchPage, String>((Ref ref, String query) {
      return ref.watch(catalogRepositoryProvider).searchPage(query);
    });

/// 分类筛选面板。
final filterPanelProvider = FutureProvider<List<FilterGroupData>>((Ref ref) {
  return ref.watch(catalogRepositoryProvider).filterPanel();
});

/// 把筛选缓存键还原成 selections：`key=v1,v2;key2=v3`（键与值均按字典序
/// 排列，由 CategoryScreen._selectionsKey 生成），加载更多时复用同一解析。
Map<String, List<String>> filterSelectionsFromKey(String selectionsKey) {
  final Map<String, List<String>> selections = <String, List<String>>{};
  for (final String pair in selectionsKey.split(';')) {
    if (pair.isEmpty) {
      continue;
    }
    final int split = pair.indexOf('=');
    if (split <= 0) {
      continue;
    }
    selections[pair.substring(0, split)] = pair.substring(split + 1).split(',');
  }
  return selections;
}

/// 分类筛选结果（ selections 的 key 按字典序拼接作为缓存键 ）：只含第一页，
/// 下一页由 CategoryScreen 持 cursor 追加加载。
final filterResultProvider = FutureProvider.autoDispose
    .family<DramaPage, String>((Ref ref, String selectionsKey) {
      // 清空筛选会回到同一个全量列表，只保留这个固定键。
      if (selectionsKey.isEmpty) ref.keepAlive();
      return ref
          .watch(catalogRepositoryProvider)
          .filter(selections: filterSelectionsFromKey(selectionsKey));
    });

/// 某部短剧的分集列表（mock id 由 mock 仓库处理，真实 id 走 SDK）。
final episodesProvider =
    FutureProvider.family<List<EpisodeInfo>, String>((Ref ref, String seriesId) {
  return ref.watch(playbackRepositoryProvider).episodes(seriesId);
});

/// 季列表与详情推荐独立加载，网络结果由目录仓库缓存。
final seriesSeasonsProvider = FutureProvider.autoDispose
    .family<List<SeasonInfo>, String>((Ref ref, String seriesId) {
      return ref.watch(catalogRepositoryProvider).seriesSeasons(seriesId);
    });

/// 详情页聚合（完整数据 + 多季 + 相关推荐）。
final seriesDetailProvider =
    FutureProvider.family<SeriesDetailData, String>((Ref ref, String seriesId) {
  // 详情页进出频繁，保留状态避免每次重建都闪一次骨架屏；
  // 网络数据本身在仓库层还有 10 分钟 TTL 缓存。保留同样时长后自动释放。
  final link = ref.keepAlive();
  final Timer timer = Timer(const Duration(minutes: 10), link.close);
  ref.onDispose(timer.cancel);
  return ref.watch(catalogRepositoryProvider).seriesDetail(seriesId);
});

/// 上新日历（date 为 YYYYMMDD，空取今日）。
final newReleasesProvider = FutureProvider.family<List<Drama>, String>(
  (Ref ref, String date) {
    return ref
        .watch(catalogRepositoryProvider)
        .newReleases(date: date.isEmpty ? null : date);
  },
);

/// 首页推荐流的缓存键：频道 + 分页游标。
///
/// 「换一换」改变游标即可让 [homeFeedProvider] 重新取下一页；family 需要
/// 值相等语义，因此用不可变类而不是拼接字符串。
@immutable
class HomeFeedKey {
  const HomeFeedKey(this.channelLabel, [this.cursor = '']);

  final String channelLabel;

  /// 空串表示第一页。
  final String cursor;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is HomeFeedKey &&
          other.channelLabel == channelLabel &&
          other.cursor == cursor;

  @override
  int get hashCode => Object.hash(channelLabel, cursor);

  @override
  String toString() => 'HomeFeedKey($channelLabel, "$cursor")';
}

/// 首页频道数据；SDK 失败时保留错误状态，示例内容仅由显式 mock 模式提供。
@immutable
class HomeFeed {
  const HomeFeed({
    required this.items,
    this.cursor = '',
    this.hasMore = false,
    this.isFallback = false,
    this.fallbackReason = '',
  });

  final List<Drama> items;

  /// 下一页游标；空串表示没有下一页。
  final String cursor;
  final bool hasMore;
  final bool isFallback;
  final String fallbackReason;
}

final homeFeedProvider = FutureProvider.autoDispose
    .family<HomeFeed, HomeFeedKey>((Ref ref, HomeFeedKey key) async {
      final CatalogRepository repo = ref.watch(catalogRepositoryProvider);
      if (repo is MockCatalogRepository) {
        return _toFeed(
          await repo.discoverFeed(key.channelLabel, cursor: key.cursor),
        );
      }
      try {
        final DramaPage page = await repo.discoverFeed(
          key.channelLabel,
          cursor: key.cursor,
        );
        return _toFeed(page);
      } on ApiException catch (error) {
        return _failedFeed(error.userMessage);
      } on UnsupportedError {
        return _failedFeed('该频道暂未接入真实数据');
      }
    });

HomeFeed _toFeed(DramaPage page) =>
    HomeFeed(items: page.items, cursor: page.cursor, hasMore: page.hasMore);

/// 失败不补造剧目，也不沿用失效游标；页面提供重试入口。
HomeFeed _failedFeed(String reason) {
  return HomeFeed(items: const [], isFallback: true, fallbackReason: reason);
}
