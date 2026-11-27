import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../app_state/appearance.dart';
import '../app_state/danmaku_prefs.dart';
import '../app_state/playback_prefs.dart';
import '../app_state/profile.dart';
import '../app_state/sync_settings.dart';
import '../services/update_prompt.dart';
import '../theme/app_colors.dart';
import '../widgets/danmaku_settings.dart';
import '../widgets/page_header.dart';
import '../widgets/page_layout.dart';
import '../widgets/desktop_scope.dart';
import 'about_screen.dart';
import 'sdk_debug_screen.dart';
import 'webdav_sync_screen.dart';

class DesktopSettings extends StatefulWidget {
  const DesktopSettings({super.key});
  @override
  State<DesktopSettings> createState() => _DesktopSettingsState();
}

class _DesktopSettingsState extends State<DesktopSettings> {
  static const labels = ['外观', '播放', 'WebDAV 同步', '个人资料', '更新与关于'];
  int _group = 0;
  String _version = '';
  bool _checking = false;
  ValueNotifier<DesktopSettingsSection>? _section;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final section = DesktopScope.maybeOf(context)?.settingsSection;
    if (!identical(_section, section)) {
      _section?.removeListener(_sectionChanged);
      _section = section;
      _section?.addListener(_sectionChanged);
      _group = _section?.value.index ?? _group;
    }
  }

  void _sectionChanged() => setState(() => _group = _section!.value.index);

  void _selectGroup(int index) {
    if (_section != null) {
      _section!.value = DesktopSettingsSection.values[index];
    } else {
      setState(() => _group = index);
    }
  }

  @override
  void dispose() {
    _section?.removeListener(_sectionChanged);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _loadVersion();
  }

  Future<void> _loadVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (mounted) setState(() => _version = info.version);
    } catch (_) {}
  }

  Future<void> _editNickname() async {
    final controller = TextEditingController(
      text: profileNotifier.value.nickname,
    );
    final nickname = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('修改昵称'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 24,
          onSubmitted: (text) => Navigator.of(context).pop(text),
          decoration: const InputDecoration(labelText: '昵称'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    // Dialog reverse transition still reads its controller for a frame.
    if (nickname != null && nickname.trim().isNotEmpty) {
      await rememberNickname(nickname);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
  }

  Future<void> _checkUpdate() async {
    if (_checking || _version.isEmpty) return;
    setState(() => _checking = true);
    await UpdatePrompt.check(context, currentVersion: _version);
    if (mounted) setState(() => _checking = false);
  }

  Widget _row(String title, String description, Widget action) {
    return Padding(
      padding: const EdgeInsets.all(18),
      child: LayoutBuilder(
        builder: (context, box) {
          final copy = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                description,
                style: TextStyle(
                  fontSize: 11,
                  color: context.colors.textSecondary,
                ),
              ),
            ],
          );
          if (box.maxWidth < 340 ||
              MediaQuery.textScalerOf(context).scale(14) > 20) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [copy, const SizedBox(height: 10), action],
            );
          }
          return Row(
            children: [
              Expanded(child: copy),
              const SizedBox(width: 18),
              action,
            ],
          );
        },
      ),
    );
  }

  Widget _card(List<Widget> rows) => Container(
    decoration: BoxDecoration(
      color: context.colors.surface,
      border: Border.all(color: context.colors.hairline),
      borderRadius: BorderRadius.circular(9),
    ),
    child: Column(
      children: [
        for (int i = 0; i < rows.length; i++) ...[
          if (i > 0) const Divider(height: 1),
          rows[i],
        ],
      ],
    ),
  );

  Widget _body() {
    if (_group == 2) return const WebDavSyncScreen(embedded: true);
    return ListenableBuilder(
      listenable: Listenable.merge([
        appearanceMode,
        playbackRateNotifier,
        windowsAutoPlayNotifier,
        danmakuEnabledNotifier,
        profileNotifier,
      ]),
      builder: (context, _) => ListView(
        padding: EdgeInsets.zero,
        children: [
          Text(
            labels[_group],
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 16),
          if (_group == 0)
            _card([
              _row(
                '应用主题',
                '选择浅色、深色或跟随系统。',
                DropdownButton<ThemeMode>(
                  value: appearanceMode.value,
                  underline: const SizedBox.shrink(),
                  items: [
                    for (final mode in ThemeMode.values)
                      DropdownMenuItem(
                        value: mode,
                        child: Text(switch (mode) {
                          ThemeMode.system => '跟随系统',
                          ThemeMode.light => '浅色',
                          ThemeMode.dark => '深色',
                        }, style: const TextStyle(fontSize: 12)),
                      ),
                  ],
                  onChanged: (mode) {
                    if (mode != null) saveAppearance(mode);
                  },
                ),
              ),
              _row(
                '自适应布局',
                '导航、海报列数和选集面板随可用空间调整。',
                OutlinedButton(
                  onPressed: DesktopScope.maybeOf(context)?.toggleNavigation,
                  child: const Text('切换布局'),
                ),
              ),
            ]),
          if (_group == 1) ...[
            _card([
              _row(
                '自动连播下一集',
                '本集结束后自动继续播放，并提前准备下一集。',
                Switch(
                  key: const ValueKey('desktop-autoplay-setting'),
                  value: windowsAutoPlayNotifier.value,
                  onChanged: saveWindowsAutoPlay,
                ),
              ),
              _row(
                '默认播放倍速',
                '跨剧集记忆，支持 WebDAV 同步。',
                DropdownButton<double>(
                  value: playbackRateNotifier.value,
                  underline: const SizedBox.shrink(),
                  items: [
                    for (final rate in {
                      ...[0.5, .75, 1.0, 1.25, 1.5, 1.75, 2.0, 3.0],
                      playbackRateNotifier.value,
                    }.toList()..sort())
                      DropdownMenuItem(
                        value: rate,
                        child: Text(
                          '$rate×',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                  ],
                  onChanged: (rate) {
                    if (rate != null) rememberPlaybackRate(rate);
                  },
                ),
              ),
              _row(
                '弹幕',
                '播放时显示弹幕，跨会话记忆。',
                Switch(
                  value: danmakuEnabledNotifier.value,
                  onChanged: saveDanmakuEnabled,
                ),
              ),
              _row(
                '弹幕样式',
                '调整字号、速度与显示区域。',
                OutlinedButton(
                  onPressed: () => showDanmakuSettings(context),
                  child: const Text('调整'),
                ),
              ),
            ]),
            const SizedBox(height: 18),
            _card([
              _row(
                '键盘控制',
                '空格 / K 播放暂停；← → 跳转 5 秒；J / L 跳转 10 秒；↑ ↓ 调音量；M 静音；F 全屏；Esc 退出；PageUp / PageDown 切集；数字键跳转进度。',
                const Icon(Icons.keyboard_outlined),
              ),
            ]),
          ],
          if (_group == 3)
            _card([
              _row(
                '昵称',
                profileNotifier.value.nickname,
                OutlinedButton(
                  onPressed: _editNickname,
                  child: const Text('修改'),
                ),
              ),
              _row(
                '个人资料',
                '昵称与观看记录保存在本机，可通过 WebDAV 同步。',
                const Icon(Icons.person_outline),
              ),
              if (profileNotifier.value.nickname.trim() == '上玄')
                _row(
                  'SDK 调试',
                  '查看 SDK 运行状态。',
                  OutlinedButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const SdkDebugScreen(),
                      ),
                    ),
                    child: const Text('打开'),
                  ),
                ),
            ]),
          if (_group == 4)
            _card([
              _row(
                'ApexDrama',
                _version.isEmpty ? '让好剧触手可及' : '当前版本 v$_version',
                OutlinedButton(
                  onPressed: _checking || _version.isEmpty
                      ? null
                      : _checkUpdate,
                  child: Text(_checking ? '检查中…' : '检查更新'),
                ),
              ),
              _row(
                '关于',
                '项目、许可和更多信息。',
                OutlinedButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const AboutScreen(),
                    ),
                  ),
                  child: const Text('查看'),
                ),
              ),
            ]),
          const SizedBox(height: 25),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: context.colors.page,
    body: Column(
      children: [
        const PageHeader(title: '设置', subtitle: '让 ApexDrama 更符合你的观看习惯'),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              final horizontal = horizontalPagePadding(context);
              final wide = box.maxWidth - horizontal * 2 >= 600;
              final nav = [
                for (int i = 0; i < labels.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 5),
                    child: TextButton(
                      style: TextButton.styleFrom(
                        alignment: Alignment.centerLeft,
                        backgroundColor: i == _group
                            ? context.colors.accentSoft
                            : Colors.transparent,
                        foregroundColor: i == _group
                            ? context.colors.accentText
                            : context.colors.textSecondary,
                      ),
                      onPressed: () => _selectGroup(i),
                      child: Text(
                        labels[i],
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ),
              ];
              return Padding(
                padding: EdgeInsets.fromLTRB(horizontal, 20, horizontal, 28),
                child: wide
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: 155,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: nav,
                            ),
                          ),
                          const SizedBox(width: 25),
                          Expanded(child: _body()),
                        ],
                      )
                    : Column(
                        children: [
                          Wrap(spacing: 6, children: nav),
                          const SizedBox(height: 16),
                          Expanded(child: _body()),
                        ],
                      ),
              );
            },
          ),
        ),
      ],
    ),
  );
}
