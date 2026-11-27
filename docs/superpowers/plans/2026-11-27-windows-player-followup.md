# Windows Player Follow-up Implementation Plan

> **For agentic workers:** Use superpowers:executing-plans; follow RED → GREEN and final independent review.

**Goal:** 修复切集状态、减少重复缓冲、同步鼠标隐藏，并提供常规桌面键盘操作，交付新版 Windows 安装器。

**Architecture:** 保留 Windows 双实例、Android 单实例。播放按钮统一由活动播放器状态驱动；按实例重建订阅型控件与 Video。仅真正持续缺数据时取消备用播放器；已开流且已解码的备用实例即使不到5秒缓存也允许接管。键盘在焦点树之前处理，避开弹层、输入框和系统组合键。

**Tech Stack:** Flutter 3.47.9 / Dart 3.13.7 / media_kit 1.2.6 / media_kit_video 2.0.1 / Inno Setup.

**Spec:** 用户本轮四项反馈，以及 docs/superpowers/specs/2026-11-27-windows-seamless-playback-design.md；本计划明确修订未满5秒缓存一律丢弃的旧策略。

## Global Constraints

- 在现有 feat/windows-seamless-playback 分支完成，不推送、合并、发布。
- Windows 最多一个备用实例，32MiB、8秒预读上限不变；保持 texture / 禁用硬解配置。
- 初次加载和真实长时间等待仍显示提示，不用无限隐藏加载动画伪装流畅。
- 暂停按钮表示“点击暂停”，播放按钮表示“点击播放”，以实际状态及加载中用户意图为准。
- 键盘：Space/K播放暂停；左右±5秒；J/L±10秒；上下音量±5%；M静音；F全屏；Esc退出全屏/小窗；PgUp/PgDn切集；0–9跳到0–90%。仅seek/音量允许按住重复。

## Review Focus

- 切集事件早于控件订阅：状态、进度、尺寸不可残留旧实例。
- EOF/core-idle及短暂buffering脉冲不能取消已有缓存；真正网络饥饿应让出带宽。
- 不足5秒但可解码的缓存可接管，未完成open或错误实例不可接管。
- 焦点位于按钮、输入框、弹层，或按住/使用组合键时不可重复或误触。
- 快速切集、退出、预加载取消及新播放器首次帧调度仍无泄漏；原生路径另测。

### Task 1: 状态与缓存交接

**Files:** lib/screens/player_screen.dart; lib/player/windows_episode_preloader.dart; test/windows_player_transition_test.dart; test/windows_episode_preloader_test.dart.

**Interfaces:** take(target) 对已open且frameReady的实例转移所有权；playing由父级统一提供给完整/小窗控件；Video和订阅型进度按实例key隔离。

- [x] 写切集后按钮/进度、短缓冲接管、EOF前buffering及短脉冲保留缓存的失败测试。
- [x] 运行 targeted tests 确认 RED。
- [x] 修复状态订阅和key；缓冲取消延后500ms并检查播放/完成/加载状态与真实剩余缓存；保留已解码短缓存。
- [x] targeted tests GREEN，再全套测试；记录原生切集测量。

### Task 2: 鼠标与键盘

**Files:** lib/screens/player_screen.dart; test/windows_player_transition_test.dart; README.md.

**Interfaces:** FocusManager early key handler只处理当前播放路由且非编辑焦点；隐藏控件时指针none，移动/暂停/报错恢复。

- [x] 写隐藏/恢复鼠标、音量、seek、K、重复按键、组合键和弹层隔离的失败测试。
- [x] 运行 targeted tests 确认 RED。
- [x] 实现统一键盘处理，移除重复CallbackShortcuts；文档写明键位。
- [x] targeted tests GREEN，运行全套测试与analyze。

### Task 3: 独立复核与交付

**Files:** pubspec.yaml; updates.json; 本计划。

- [x] 独立复核所有改动，重要问题补失败回归后修复。
- [x] 使用bump_version.ps1升级到1.6.0+160并补updates.json。
- [x] 标准main入口执行package_windows.ps1，校验安装器版本/ZIP内容并归档。
- [x] 记录验证范围与限制，提交同一功能分支，交付本地产物路径。

## 验证记录（2026-11-27）

- 版本1.6.0+160；沿用feat/windows-seamless-playback，不推送、合并、打tag或公开发布。
- 新增9项回归，全套245项通过；flutter analyze无问题。RED记录位于build/verification/followup-red*.log，GREEN及最终完整输出同目录。
- 独立只读代码复核未发现确认的新增缺陷，无延期问题或排除判断。
- 真实Windows验证使用真实PlayerScreen、media_kit及纹理输出，本地HTTP提供样片，测试目录独立入口未打入交付包。
- 3次自动切集从旧集EOF到新控制器挂载分别7/7/10ms；新播放器位置超过100ms所需总间隔156/157/139ms。每16ms采样均未检测到加载动画；每次均处于播放状态且按钮为暂停操作，纹理ID不同。切换后截图已检查，有正常解码画面。
- 初次探针仅配置3集却尝试3次切换，第三次在末集正确停止，探针超时；修正测试数据为5集后3次切换全部通过。此处是测试数据问题，未改末集行为。
- 正式包以lib/main.dart构建；未启用USE_MOCK或PERF_PROBE。ZIP全部32个文件通过CRC并逐字节匹配Release目录；安装器版本资源1.6.0。
- 解压后的正式便携版1.6.0+160启动成功并响应，测试进程已关闭；未执行安装以免覆盖现有客户端。最终flutter test再次245/245通过，flutter analyze再次无问题。
- 本地样片验证不覆盖真实CDN慢网、全部加密格式或用户电脑硬件；保留真正长等待的加载提示，不承诺任意网络下零间隔。
- 归档：D:/projects/.tooling/artifacts/ApexDrama-1.6.0-20261127-1956。

| 产物 | 字节 | SHA-256 |
| --- | ---: | --- |
| ApexDrama-1.6.0-windows-x64-setup.exe | 28,904,262 | ba204e1d8880aa2c2544ad53af1083bec0102acd845e9be40176ea97f2f1c48f |
| ApexDrama-1.6.0-windows-x64.zip | 37,260,525 | 747838cc7aa4ea325eacfd664a893a5fcc1bdcdb2d99a40303e00ab429361f80 |
