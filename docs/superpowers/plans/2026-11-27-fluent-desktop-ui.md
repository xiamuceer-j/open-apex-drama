# Fluent Desktop UI Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 将确认的 A 方案落地到 Windows 客户端并产出可运行的安装器与便携包。
**Architecture:** 桌面外壳用单一嵌套 Navigator 与保留状态的主页面，普通二级页面仍走现有 Navigator 调用。播放路由用根 Navigator 保持独立生命周期。共享语义主题、局部宽度和卡片组件，Android 保留现有壳与触控布局。
**Tech Stack:** Flutter Material 3、Riverpod、media_kit、现有 Windows 打包脚本。
**Spec:** `docs/superpowers/specs/2026-11-27-fluent-desktop-ui-design.md`

## Global Constraints

- 只开发一条 `feat/fluent-desktop-client` 分支，包含已有播放优化；不推送/合并/发布。
- Windows texture、禁用硬件加速、一个待机播放器、现有缓存交接逻辑保持。
- Android 单播放器、五入口底部导航保持。
- 正式数据来自已有 provider，无假评分/同步状态/进度；不新增未接通功能。
- 可用空间用局部 MediaQuery/约束；播放窗口缩放不重建媒体。
- 超过 400 行必须经 PR 才能整合 master，本地构建可先验收。
- 版本仅用 bump_version.ps1；正式包不携带 mock/probe define。

## Review Focus

- 搜索/详情返回原入口，主导航切换恢复页签和滚动，不叠加返回栈。
- 播放路由与随心看没有同时播放，主入口切换正确暂停隐藏播放器。
- 多季有真实续播记录时选到对应季/集；无分集或不可播不启动。
- 窄窗与 1.5 倍字体下按钮和卡片不溢出，侧栏不影响局部宽度。
- 播放中布局/主题变更保持媒体实例；控件隐藏、键盘和小窗回归。

### Task 1: Desktop shell and layout foundation

**Files:** create `lib/screens/desktop_app_shell.dart`, `lib/widgets/desktop_scope.dart`; modify `app_shell.dart`, `page_layout.dart`, `page_header.dart`, `ambient_glow.dart`, `app_theme.dart`, `app_colors.dart`; test `test/desktop_ui_test.dart`.
**Interfaces:** `DesktopScope` exposes desktop content bounds; `DesktopAppShell` handles six primary pages and settings with a nested Navigator; `pageContentWidth(BuildContext)` keeps current signature and uses local bounds.

- [ ] Add navigation test for six entries, settings, nested back, Ctrl+K, and width 600/1440 with text scale 1.5; run red.
- [ ] Implement external desktop shell, stable main page stack and local MediaQuery. Use defaultTargetPlatform Windows check for shell so mobile tests remain meaningful.
- [ ] Apply neutral Windows palette, understated glow and left-aligned secondary headers; verify desktop tests and existing mobile shell test.
- [ ] Commit task changes.

### Task 2: Discovery and collection pages

**Files:** create `lib/widgets/continue_watching_row.dart`; modify home/category/rank/recent_updates/following/search and drama_card/page_layout; test `desktop_ui_test.dart` plus existing catalog tests.
**Interfaces:** `ContinueWatchingRow` consumes `continueWatchingProvider`, produces real resume entries with existing `openPlayer`; `SearchScreen(initialQuery: String = '', autofocus: bool = true)` retains existing suggestions and results.

- [ ] Add test for homepage with real in-progress snapshot, no history, category filters, local width grid and large text; run red.
- [ ] Add continue section, page headings, concise desktop filters/counts, unified responsive grids and desktop collection title; preserve provider semantics and existing error/empty behavior.
- [ ] Verify desktop/catalog/search/shuffle/card tests and commit.

### Task 3: Detail and functional settings

**Files:** modify `drama_detail_screen.dart`, `settings_screen.dart`, `webdav_sync_screen.dart`; create `lib/widgets/episode_button.dart`; test desktop tests and existing multi-season tests.
**Interfaces:** detail uses true history by selected seriesId; Windows settings owns five groups and embeds `WebDavSyncScreen(embedded: true)`. EpisodeButton receives number/selected/enabled/onPressed and optional width.

- [ ] Add desktop detail light-theme/no-record/large-font test and real settings appearance/rate/profile/WebDAV test; run red.
- [ ] Desktop detail split hero, resume, current-season episodes, remove desktop mock recommendation fallback; preserve mobile detail.
- [ ] Add desktop settings groups binding current notifiers; embedded WebDAV reuses full existing form and actions; hide nonfunctional desktop account/download controls.
- [ ] Verify detail/settings/sync tests and commit.

### Task 4: Playback and feed presentation

**Files:** modify player_screen/watch_feed_screen/watch_feed_page; reuse EpisodeButton; test `desktop_ui_test.dart`, playback/gesture/sleep/transition tests.
**Interfaces:** openPlayer pushes root route only in DesktopScope; desktop player panel is conditional presentation in stable Stack. Route visibility gate pauses feed until player returns.

- [ ] Add fake-player test for resize/selection continuity and feed inactive lifecycle; run red.
- [ ] Add panel/header/compact navigation in Windowed Windows mode, retain current fullscreen/small-window and control behavior; calculate video and danmaku bounds from local media area.
- [ ] Rework feed desktop wide view into central video and side info with existing callbacks, no extra native output.
- [ ] Run player/desktop tests, commit.

### Task 5: Full validation and Windows package

**Files:** README, updates.json, pubspec via bump script, validation artifacts under ignored build/dist.

- [ ] Run full Flutter tests and analyzer, resolve confirmed regressions.
- [ ] Fresh whole-branch review against spec and five Review Focus cases; fix consequential findings with reproduction and verify.
- [ ] Build native screenshot/interaction probe for real Flutter layout, inspect 1440/900/600 and dark mode; run real-player handoff regression if presentation touches video bounds.
- [ ] Bump 1.6.0 to 1.6.1 via script, add release notes, run package_windows.ps1 without mock/probe defines.
- [ ] Validate ZIP/installer, launch production portable exe, archive and hash artifacts; commit final changes and report local branch/PR-required status.
