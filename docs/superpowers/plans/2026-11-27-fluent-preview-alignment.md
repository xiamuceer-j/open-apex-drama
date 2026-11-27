# Fluent Preview Alignment Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Continue the existing feature branch.

**Goal:** 按用户反馈将 Windows 客户端补齐到已选定 A 交互预览，并将本轮版本固定为 1.5.9+159。
**Architecture:** 保留 Flutter/Riverpod/media_kit，复用真实 provider。桌面导航集中管理主页面、搜索和设置组；桌面视觉组件统一间距、卡片与页头。播放器维持原媒体树和预缓冲，仅调整展示区域与操作位置。
**Tech Stack:** 现有 Flutter Material 3、Riverpod、media_kit、Windows 打包脚本。
**Spec:** `docs/superpowers/specs/2026-11-27-fluent-desktop-ui-design.md`；视觉与交互以 `docs/prototypes/fluent-desktop-v1/index.html` 为对照，用户本次要求优先于旧计划的 1.6.1 版本目标。

## Global Constraints

- 用户已要求“继续优化补齐”，直接修正原方案偏差，不重新选择设计。
- 使用 bump_version.ps1 -Version 1.5.9，保持 1.5.9+159，不再自增；1.6.x 本地草稿更新说明合并回 1.5.9。
- 保留现有 feat/fluent-desktop-client 分支，不推送、合并、移动 tag 或发布。
- 预览假海报、假同步、假评分、示意剧集不进入正式包；展示真实 provider 数据与真实状态。
- Windows 原生 texture 输出、软件解码和一个待机播放器不变，Android 导航和触控不变。
- 正式默认 lib/main.dart 构建，不携带 USE_MOCK/PERF_PROBE 或探针 target。
- 同版本旧产物先留档再重新构建；本次产物用独立归档目录和 SHA256 区分。

## Review Focus

- 头像/云同步进入正确设置组，切换主导航和二级返回恢复原页签与滚动。
- 顶部搜索可编辑结果关键词、实时建议，不出现第二个搜索栏或无限搜索返回栈。
- 600/900/1440 宽度、150% 字体及空/加载/失败数据下，面板和操作可达且不溢出。
- 播放器收起选集、缩放、全屏/小窗保持媒体实例；新底栏不干扰控件自动隐藏和快捷键。
- 收藏/正在追的筛选、跨季分集、自动连播设置来自真实状态且可复现。

### Task 1: Version, shared styling and navigation

**Files:** pubspec.yaml/updates.json; desktop_app_shell.dart, desktop_scope.dart, search_screen.dart, desktop_settings.dart; page_layout.dart, section_header.dart, underline_tabs.dart, drama_card.dart.
**Interfaces:** DesktopScope exposes settings-group and primary navigation callbacks and optional shared search controller/focus. DesktopSettings accepts controlled section selection. Existing mobile interfaces remain compatible.

- [x] Add regression tests for avatar/settings-group routing, cloud settings, single editable search input and updated breadcrumb, navigation collapse, exact poster aspect ratio.
- [x] Observe RED; fix root navigation bindings, desktop visual tokens/spacing/tab/button geometry and poster hover without changing providers.
- [x] Verify desktop/search/card tests and commit.

### Task 2: Page parity

**Files:** home/category/rank/recent_updates/following/desktop_drama_detail/desktop_settings/watch_feed screens; continue_watching_row, episode_button, watch_feed_page; playback_prefs.
**Interfaces:** Home recommendations retain channels in compact selector; recent releases reuse grid data. Updates “正在追的” filters only currently loaded real records. Resume rows and metadata use actual history. Desktop autoplay preference connects settings to the existing player option.

- [x] Add failing tests for home recent grid and compact channels, two visible filter groups, favorite-only updates, settings autoplay, detail no redundant header, feed detail route.
- [x] Match preview page headers, surfaced filter panel, rank rows, detail/season grid, compact resume/history, grouped settings and feed margins/information. Retain all actual filtering and error states.
- [x] Verify desktop/catalog/history/sync tests; render actual Flutter pages next to preview at identical content sizes; commit.

### Task 3: Player parity and final package

**Files:** player_screen.dart, desktop_player_frame.dart; Windows player tests; README/validation record; package outputs.
**Interfaces:** Stable media child keeps its identity while desktop frame draws header and control background; transport handles danmaku/favorite/share without vertical desktop action rail. Existing immersive and mini player paths remain.

- [x] Add failing regression tests for desktop header/panel toggle, complete navigation, five-column episode panel and settings autoplay state; verify resize and hidden control behavior.
- [x] Match preview dark header/transport/panel, episode ranges/current marker, keyboard hints and compact nav. Verify playback/gesture/sleep tests.
- [x] Run full tests/analyzer and one fresh whole-change review; fix consequential findings with reproduction tests.
- [x] Run native layouts and real-media continuity checks; build production 1.5.9 installer/ZIP; check CRC/dependencies/version and SDK startup; archive hashes and record final validation.
