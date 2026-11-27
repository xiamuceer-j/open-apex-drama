import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app_state/profile.dart';
import '../providers/sync_providers.dart';
import '../theme/app_colors.dart';
import '../widgets/desktop_scope.dart';
import 'category_screen.dart';
import 'following_screen.dart';
import 'home_screen.dart';
import 'rank_screen.dart';
import 'recent_updates_screen.dart';
import 'search_screen.dart';
import 'settings_screen.dart';
import 'watch_feed_screen.dart';

const _labels = ['首页', '剧库', '排行榜', '最近更新', '随心看', '我的片库', '设置'];
const _icons = [
  Icons.home_outlined,
  Icons.grid_view_outlined,
  Icons.bar_chart_rounded,
  Icons.update_rounded,
  Icons.play_circle_outline,
  Icons.video_library_outlined,
  Icons.settings_outlined,
];

class DesktopAppShell extends ConsumerStatefulWidget {
  const DesktopAppShell({super.key});
  @override
  ConsumerState<DesktopAppShell> createState() => _DesktopAppShellState();
}

class _DesktopAppShellState extends ConsumerState<DesktopAppShell> {
  final _navigator = GlobalKey<NavigatorState>();
  final _index = ValueNotifier<int>(0);
  final _secondary = ValueNotifier<bool>(false);
  final _playbackOpen = ValueNotifier<bool>(false);
  final _feedSuppressed = ValueNotifier<bool>(false);
  final _search = DesktopSearchSession();
  final _settingsSection = ValueNotifier(DesktopSettingsSection.appearance);
  final _followingTab = ValueNotifier(FollowingTab.continueWatching);
  Route<void>? _searchRoute;
  String? _routeLabel;
  bool? _collapsed;
  late final NavigatorObserver _observer = _DesktopObserver(_routeChanged);

  void _routeChanged(Route<dynamic>? route) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _secondary.value = _navigator.currentState?.canPop() ?? false;
        setState(() => _routeLabel = route?.settings.name);
      }
    });
  }

  void _openSettings(DesktopSettingsSection section) {
    _settingsSection.value = section;
    _select(6);
  }

  void _toggleNavigation() => setState(() {
    _collapsed = !(_collapsed ?? MediaQuery.sizeOf(context).width < 1100);
  });

  void _openSearch() {
    final navigator = _navigator.currentState;
    if (navigator == null) return;
    if (_searchRoute != null) {
      navigator.popUntil(
        (route) => identical(route, _searchRoute) || route.isFirst,
      );
      return;
    }
    _search.committedQuery = '';
    final route = MaterialPageRoute<void>(
      settings: const RouteSettings(name: '搜索'),
      builder: (_) => SearchScreen(desktopSession: _search),
    );
    _searchRoute = route;
    navigator.push(route).whenComplete(() {
      if (identical(_searchRoute, route)) _searchRoute = null;
    });
  }

  void _select(int index) {
    FocusManager.instance.primaryFocus?.unfocus();
    _navigator.currentState?.popUntil((route) => route.isFirst);
    _index.value = index;
    _secondary.value = false;
    if (index == 4) _feedSuppressed.value = false;
    setState(() {});
  }

  void _submit(String query) {
    _openSearch();
    _search.submit(query);
    FocusManager.instance.primaryFocus?.unfocus();
  }

  @override
  void dispose() {
    _index.dispose();
    _secondary.dispose();
    _playbackOpen.dispose();
    _feedSuppressed.dispose();
    _search.dispose();
    _settingsSection.dispose();
    _followingTab.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): () {
          _openSearch();
          _search.focusNode.requestFocus();
        },
      },
      child: Focus(
        autofocus: true,
        child: LayoutBuilder(
          builder: (context, bounds) {
            final compact = _collapsed ?? bounds.maxWidth < 1100;
            final navWidth = bounds.maxWidth < 600
                ? 56.0
                : (compact ? 70.0 : 196.0);
            return Row(
              children: [
                SizedBox(
                  width: navWidth,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.navBar,
                      border: Border(right: BorderSide(color: colors.hairline)),
                    ),
                    child: SafeArea(
                      child: Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(10, 22, 10, 25),
                            child: Row(
                              mainAxisAlignment: compact
                                  ? MainAxisAlignment.center
                                  : MainAxisAlignment.start,
                              children: [
                                Image.asset(
                                  'assets/images/logo.png',
                                  width: 28,
                                  height: 28,
                                ),
                                if (!compact && navWidth > 100) ...[
                                  const SizedBox(width: 10),
                                  const Flexible(
                                    child: Text(
                                      'ApexDrama',
                                      maxLines: 1,
                                      style: TextStyle(
                                        fontSize: 17,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          Expanded(
                            child: ListView(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              children: [
                                for (int i = 0; i < 6; i++) ...[
                                  if (i == 4 && !compact)
                                    Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                        12,
                                        22,
                                        0,
                                        10,
                                      ),
                                      child: Text(
                                        '我的观看',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: colors.textTertiary,
                                        ),
                                      ),
                                    ),
                                  _navItem(i, compact || navWidth < 100),
                                ],
                              ],
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            child: _navItem(6, compact || navWidth < 100),
                          ),
                          if (!compact && navWidth > 100) _syncStatus(),
                          const SizedBox(height: 12),
                        ],
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, area) => MediaQuery(
                      data: MediaQuery.of(context)
                          .copyWith(size: Size(area.maxWidth, area.maxHeight)),
                      child: DesktopScope(
                        openPrimary: _select,
                        openContinueWatching: () {
                          _followingTab.value = FollowingTab.continueWatching;
                          _select(5);
                        },
                        openSettings: _openSettings,
                        settingsSection: _settingsSection,
                        toggleNavigation: _toggleNavigation,
                        openSearch: () {
                          _openSearch();
                          _search.focusNode.requestFocus();
                        },
                        playbackChanged: (open, sleepTimer) {
                          if (!mounted) return;
                          if (sleepTimer) _feedSuppressed.value = true;
                          _playbackOpen.value = open;
                        },
                        child: Column(
                          children: [
                            _toolbar(compact),
                            Expanded(
                              child: Navigator(
                                key: _navigator,
                                observers: [_observer],
                                onGenerateRoute: (_) => MaterialPageRoute<void>(
                                  settings: const RouteSettings(name: '/'),
                                  builder: (_) => _DesktopPages(
                                    index: _index,
                                    secondary: _secondary,
                                    playbackOpen: _playbackOpen,
                                    feedSuppressed: _feedSuppressed,
                                    followingTab: _followingTab,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _navItem(int i, bool compact) {
    final colors = context.colors;
    final selected = _index.value == i;
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Tooltip(
        message: _labels[i],
        child: Material(
          color: selected ? colors.surface : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          child: InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () => _select(i),
            child: SizedBox(
              height: 42,
              child: Stack(
                alignment: Alignment.centerLeft,
                children: [
                  if (selected)
                    Container(
                      width: 3,
                      height: 18,
                      decoration: BoxDecoration(
                        color: colors.brand,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: compact ? 0 : 16),
                    child: Row(
                      mainAxisAlignment: compact
                          ? MainAxisAlignment.center
                          : MainAxisAlignment.start,
                      children: [
                        Icon(
                          _icons[i],
                          size: 20,
                          color: selected ? colors.brand : colors.textSecondary,
                        ),
                        if (!compact) ...[
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              _labels[i],
                              maxLines: 1,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: selected
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                                color: selected
                                    ? colors.textPrimary
                                    : colors.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _syncStatus() {
    final sync = ref.watch(webDavSyncProvider).value;
    final text = sync?.isConfigured == true ? 'WebDAV 已配置' : 'WebDAV 未配置';
    return InkWell(
      onTap: () => _openSettings(DesktopSettingsSection.webDav),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(15, 6, 10, 0),
        child: Text(
          text,
          style: TextStyle(fontSize: 11, color: context.colors.textTertiary),
        ),
      ),
    );
  }

  Widget _toolbar(bool compact) {
    final colors = context.colors;
    return Container(
      height: 64,
      padding: const EdgeInsets.symmetric(horizontal: 18),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: colors.hairline)),
      ),
      child: Row(
        children: [
          ValueListenableBuilder<bool>(
            valueListenable: _secondary,
            builder: (_, secondary, _) => IconButton(
              tooltip: '返回',
              onPressed: secondary
                  ? () => _navigator.currentState?.maybePop()
                  : null,
              icon: const Icon(Icons.arrow_back_rounded, size: 19),
            ),
          ),
          if (!compact)
            Padding(
              padding: const EdgeInsets.only(right: 22),
              child: Text(
                '${_labels[_index.value]}${_routeLabel != null && _routeLabel != '/' ? ' / $_routeLabel' : ''}',
                style: TextStyle(fontSize: 12, color: colors.textSecondary),
              ),
            ),
          Expanded(
            child: Align(
              alignment: Alignment.center,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: SizedBox(
                  height: 36,
                  child: TextField(
                    key: const ValueKey('desktop-search'),
                    controller: _search.controller,
                    focusNode: _search.focusNode,
                    onTap: _openSearch,
                    onChanged: (_) => _openSearch(),
                    onSubmitted: _submit,
                    textInputAction: TextInputAction.search,
                    style: const TextStyle(fontSize: 12),
                    decoration: InputDecoration(
                      hintText: '搜索短剧、题材…',
                      filled: true,
                      fillColor: colors.surface,
                      prefixIcon: const Icon(Icons.search_rounded, size: 18),
                      suffixIcon: Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: Center(
                          widthFactor: 1,
                          child: Text(
                            'Ctrl K',
                            style: TextStyle(
                              fontSize: 10,
                              color: colors.textTertiary,
                            ),
                          ),
                        ),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(7),
                        borderSide: BorderSide(color: colors.hairline),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(7),
                        borderSide: BorderSide(color: colors.hairline),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: '收起或展开导航',
            icon: const Icon(Icons.view_sidebar_outlined, size: 19),
            onPressed: _toggleNavigation,
          ),
          ValueListenableBuilder<UserProfile>(
            valueListenable: profileNotifier,
            builder: (_, profile, _) => Tooltip(
              message: '个人资料与设置',
              child: InkWell(
                onTap: () => _openSettings(DesktopSettingsSection.profile),
                borderRadius: BorderRadius.circular(18),
                child: CircleAvatar(
                  radius: 15,
                  backgroundColor: colors.accentSoft,
                  child: Text(
                    profile.nickname.isEmpty
                        ? 'A'
                        : profile.nickname.characters.first,
                    style: TextStyle(fontSize: 12, color: colors.accentText),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DesktopPages extends StatefulWidget {
  const _DesktopPages({
    required this.index,
    required this.secondary,
    required this.playbackOpen,
    required this.feedSuppressed,
    required this.followingTab,
  });
  final ValueNotifier<int> index;
  final ValueNotifier<bool> secondary;
  final ValueNotifier<bool> playbackOpen;
  final ValueNotifier<bool> feedSuppressed;
  final ValueNotifier<FollowingTab> followingTab;
  @override
  State<_DesktopPages> createState() => _DesktopPagesState();
}

class _DesktopPagesState extends State<_DesktopPages> {
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      widget.index,
      widget.secondary,
      widget.playbackOpen,
      widget.feedSuppressed,
      widget.followingTab,
    ]),
    builder: (_, _) => IndexedStack(
      index: widget.index.value,
      children: [
        const HomeScreen(key: PageStorageKey('desktop-home')),
        const CategoryScreen(key: PageStorageKey('desktop-library')),
        const RankScreen(key: PageStorageKey('desktop-rank')),
        const RecentUpdatesScreen(key: PageStorageKey('desktop-updates')),
        WatchFeedScreen(
          key: const PageStorageKey('desktop-feed'),
          active:
              widget.index.value == 4 &&
              !widget.secondary.value &&
              !widget.playbackOpen.value &&
              !widget.feedSuppressed.value,
        ),
        FollowingScreen(
          key: const PageStorageKey('desktop-collection'),
          selectedTab: widget.followingTab.value,
          onTabChanged: (value) => widget.followingTab.value = value,
        ),
        const SettingsScreen(key: PageStorageKey('desktop-settings')),
      ],
    ),
  );
}

class _DesktopObserver extends NavigatorObserver {
  _DesktopObserver(this.changed);
  final ValueChanged<Route<dynamic>?> changed;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      changed(route);
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      changed(previousRoute);
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      changed(previousRoute);
}
