# Windows Fluent 客户端验收记录

> 本文件保留早期 1.6.1 本地构建的历史记录。用户随后要求版本固定在 1.5.9，当前结果以 [1.5.9 A 方案对齐验收记录](2026-11-27-fluent-preview-alignment-validation.md) 为准。

版本：1.6.1+161。开发分支：`feat/fluent-desktop-client`。
设计与范围见 [设计文档](specs/2026-11-27-fluent-desktop-ui-design.md)。

## 自动检查

- 完整 Flutter 测试：259 项通过。
- `flutter analyze --no-pub`：无问题。
- 六项独立审查发现均完成复现测试及 RED→GREEN 验证：实际续播位置、乱序/缺号分集、跨季未完成记录、随心看失活后的延迟开流、无可播分集、深色选集颜色。
- 桌面导航、返回栈、Ctrl+K、页面局部宽度、150% 字体、设置持久化、播放器缩放和随心看退出交接有回归覆盖。
- Android 单播放器、原有底部导航与触控流程的现有测试通过；本轮没有构建 Android 安装包。

日志：`build/verification/fluent-final-tests.log`、`fluent-final-analyze2.log`、`review-green2.log`。

## 原生运行检查

真实 Flutter 桌面布局探针覆盖首页、剧库、排行榜、最近更新、我的片库、设置、详情，检查 1440/900/600 宽度及深色首页，无 Flutter 布局异常。探针使用固定测试数据，仅用于可重复的布局检查。

原生 media_kit 播放器通过本地 HTTP Range 服务播放 60 秒、854×480 的视频。窗口宽度在 900 与 1440 之间变化时，Player 与 VideoController 保持同一实例，播放继续。

| 连播交接 | EOF 到新控制器挂载 | 加载指示器采样 | 播放状态/暂停操作 |
|---|---:|---:|---|
| 第一次 | 19 ms | 0 | 正确 |
| 第二次 | 7 ms | 0 | 正确 |
| 第三次 | 9 ms | 0 | 正确 |

加载指示器按 16 ms 周期采样。该结果验证本地视频和当前电脑上的预缓冲交接，不代表远程视频源或所有网络条件下零卡顿。

截图与日志：`build/verification/fluent-native/`、`fluent-player-1440.png`、`fluent-player-900.png`、`player-screen-probe.log`。所有探针均已退出，正式包重新使用默认 `lib/main.dart` 构建，不带 mock/probe define。

## 实施决定

1. 用户确认设计并要求开始，直接执行已批准计划；延续已有播放功能分支并重命名，所有改动保留在单一分支。未合并、推送或发布。代价：正式整合仍需按仓库门禁提交 PR。
2. 恢复执行时桌面外壳、详情和设置改动已交织，将任务 1–4 作为一次 UI 集成提交，并验证整个接口组合。播放器使用稳定的 Row/Offstage 媒体区域实现计划中的稳定布局。代价：提交粒度较粗；媒体生命周期由回归与原生缩放检查验证。

独立审查无未处理的 Critical/Important 问题，无延后 Minor 项目。

## 本地包

使用 `tool/bump_version.ps1` 自增版本并在 `updates.json` 添加说明。使用 `tool/package_windows.ps1` 构建默认生产入口的 Release 安装器与完整便携 ZIP。

产物命名：`ApexDrama-1.6.1-windows-x64-setup.exe` 与 `ApexDrama-1.6.1-windows-x64.zip`。本地包可用于验收，未创建 tag 或 GitHub Release。

- 便携 ZIP：38 个条目，CRC 检查通过；包含主 EXE、Flutter、libmpv、openhongguo 及 data/资源目录。
- 主 EXE 的文件与产品版本均为 `1.6.1+161`，安装器产品版本为 `1.6.1`。
- 默认入口 `lib/main.dart` 出现在最新生产构建记录中；启动日志确认媒体依赖注册成功，SDK 返回真实推荐剧目，stderr 为空。仅启动并结束本次便携包的验收进程，未执行安装器。
- 正式包的 UI 自动检查受限：Computer Use 窗口通道报告 native pipe 不存在，重试及重置仍失败，未进一步操作窗口。页面和媒体的可重复原生探针检查已通过；正式包界面交互还需人工验收。
- 产物另存于 `D:/projects/.tooling/artifacts/ApexDrama-1.6.1/`，校验文件为 `dist/ApexDrama-1.6.1-SHA256SUMS.txt`。

| 产物 | SHA-256 |
|---|---|
| 安装器 | `3c5f9c2dbfee8cded4192915e7665fe57a5d6e934b0e91c6c6b638640e0fc12b` |
| 便携 ZIP | `51a00d7b1c528342e9312ad55d1a7d9ee17edcc3f504fc65acca959e1b11d319` |
