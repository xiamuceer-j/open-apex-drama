# Windows Seamless Playback Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** 修复 Windows 切集控件闪出，接入下一集真实预缓冲并产出 Windows 安装器。

**Architecture:** 控制层按播放意图区分内部停止与用户暂停；独立 Windows 预缓冲组件拥有最多一个备用 PlayerBundle，用请求代次取消旧工作，并只交接就绪且匹配目标的实例。播放页负责当前实例事件、进度与画面交接。

**Tech Stack:** Flutter 3.47.9, Dart ^3.13.7, media_kit 1.2.6, media_kit_video 2.0.1, Riverpod, Inno Setup.

**Spec:** docs/superpowers/specs/2026-11-27-windows-seamless-playback-design.md

## Global Constraints

- 全部改动在 feat/windows-seamless-playback，遵守 AGENTS.md；不推送或公开发版。
- 不使用 USE_MOCK 构建交付包；平台隔离为 Windows；移动端回归必须通过。
- 最多一个备用实例、缓存上限 32 MiB、5 秒缓冲目标、20 秒实际时间触发。

## Review Focus

- playing(false) 早于 completed(true)：自动结束不可闪控制层。
- 取消时 await open 尚未完成：新旧请求不能泄漏、串集或播放后台音频。
- 下一集尚未准备完成：及时回退普通开流，不等待后台网络。
- 退出/定时关闭/快速选集：取消旧请求并释放所有非活动实例。
- 原生 texture 首帧、暂停缓存及双实例内存表现：须运行实际 Windows 程序验证。

### Task 1: 控制层回归与修复

**Files:** test/windows_player_transition_test.dart; lib/screens/player_screen.dart; test/support/fake_platform_player.dart.

**Interfaces:** 用户主动暂停明确显示控件；内部切集不修改可见性。

- [x] 用 Windows widget 测试先覆盖 EOF playing(false)→completed(true)、手动下一集、用户暂停。
- [x] 运行测试确认回归失败，再最小修改状态处理，运行相关播放测试。

### Task 2: Windows 预缓冲管理

**Files:** lib/player/windows_episode_preloader.dart; test/windows_episode_preloader_test.dart; lib/player/player_environment.dart.

**Interfaces:** 预缓冲目标包含 seriesId/episodeId/definition；prepare/take/cancel/dispose 管理实例所有权，take 只返回就绪且匹配目标的 PlayerBundle 与媒体信息。

- [x] 先验证准备时 play:false/静音、缓冲阈值、取消、错误、过期、目标替换、单实例上限、take 不重复 open。
- [x] 运行 RED，再实现带取消代次的预缓冲组件与 GREEN 验证。

### Task 3: 播放页交接与回归

**Files:** lib/screens/player_screen.dart; test/windows_player_transition_test.dart; test/support/fake_platform_player.dart.

**Interfaces:** 接入 Task 2 的实例所有权，旧订阅解绑后接管新实例；后台实例不记录历史。

- [x] 先测试预缓冲命中、未就绪回退、倍速触发、禁用连播、定时关闭、退出清理。
- [x] 实现预解析、剩余时间触发、就绪交接、输出就绪等待、300ms 加载提示。
- [x] 运行播放器/睡眠定时/缓存测试，再 flutter analyze 与 flutter test。

### Task 4: 打包与验证

**Files:** pubspec.yaml; updates.json; docs/superpowers/plans/2026-11-27-windows-seamless-playback.md.

- [x] 用 tool/bump_version.ps1 更新本地交付版本，补 updates.json。
- [x] 运行 powershell -ExecutionPolicy Bypass -File tool/package_windows.ps1。
- [x] 校验 zip/安装器、运行 Windows 程序检查，记录实际验证限制。
- [x] 完成独立代码复核并处理重要问题，重新构建受影响产物。

## 验证记录（2026-11-27）

- 最终版本：1.5.9+159；独立功能分支 feat/windows-seamless-playback。
- `flutter analyze --no-pub`：No issues found。
- `flutter test --no-pub`：236 / 236 通过（原始基线215）。
- 独立代码复核后补齐：占位纹理不能视为首帧、初始化帧调度、切集期间暂停及缓存重试、快速跳集、退出清理、切集失败不能恢复旧音频或将旧进度写入新集。
- 实际 Windows 原生播放器验证：本地 HTTP 样片390ms准备好8.196643秒缓存；备用实例静音暂停，截图确认有解码画面；接管指令4ms完成，接管后位置推进、倍速1.5及音量33保持；服务器不返回HTTP头时取消耗时低于1ms。这些是本机样片结果，不是公网切集延迟承诺。
- `tool/package_windows.ps1` 成功生成安装器与便携ZIP；编译入口为 `lib/main.dart`，没有启用 `USE_MOCK` 或 `PERF_PROBE`。
- ZIP 的32个文件通过CRC检查，并逐字节比对Release目录；包括播放器、Flutter、SDK动态库及完整data资源。
- 安装器版本资源为1.5.9；Inno Setup编译验证通过。未执行安装以免覆盖本机已有版本。
- 解压后的正式客户端进程启动并保持响应。Computer Use原生管道不可用，未完成正式UI/真实剧源连续播放的人工验收；不将进程存活等同于界面验收。
- 本地日志、原生样片截图与产物清单位于 `build/verification/`（忽略目录）。
- 产物另存至 `D:/projects/.tooling/artifacts/ApexDrama-1.5.9-20261127-1927/`。
- 本任务不推送、合并、打tag或公开发版；后续合并遵循仓库大改动PR门禁。

| 产物 | 大小（字节） | SHA-256 |
| --- | ---: | --- |
| ApexDrama-1.5.9-windows-x64-setup.exe | 28,901,066 | 8a1fe6217bd036280045a312e91e5c7774e3ee18af8c14fe63c9fbbbdf8c4e47 |
| ApexDrama-1.5.9-windows-x64.zip | 37,253,468 | dee70b81a0006f61aca13a12ac4e24c93de1d3497b83aba92fd6986010c083e9 |
