import 'dart:math' as math;

import 'package:shared_preferences/shared_preferences.dart';

import 'playback_prefs.dart';
import 'profile.dart';

/// 可跨设备同步的「应用设置」：播放倍速 + 昵称。
///
/// 与观看记录不同，设置项少且互相独立，云端不做逐字段合并，而是整块按
/// [SyncableSettings.updatedAt]「新者胜」——语义简单、不会出现半新半旧的
/// 组合，也省掉每个字段一个时间戳。
class SyncableSettings {
  const SyncableSettings({
    required this.playbackRate,
    required this.nickname,
    required this.updatedAt,
  });

  final double playbackRate;
  final String nickname;

  /// 本机最后一次修改设置的时间（unix 毫秒），用于整块比较新旧。
  final int updatedAt;

  Map<String, Object?> toJson() => <String, Object?>{
    'playbackRate': playbackRate,
    'nickname': nickname,
  };

  /// 解析云端 settings 字段；缺字段时回落到本机现有值，避免把设置清空。
  static SyncableSettings? fromJson(Object? raw, int updatedAt) {
    if (raw is! Map) {
      return null;
    }
    final double? rate = (raw['playbackRate'] as num?)?.toDouble();
    final String nickname = (raw['nickname'] as String?)?.trim() ?? '';
    if (rate == null && nickname.isEmpty) {
      return null;
    }
    return SyncableSettings(
      playbackRate: rate ?? playbackRateNotifier.value,
      nickname: nickname.isEmpty ? profileNotifier.value.nickname : nickname,
      updatedAt: updatedAt,
    );
  }
}

const String _kSettingsUpdatedAtKey = 'settings.updatedAt.v1';

// 设置值和版本号位于不同的偏好键，串行更新以免同步读到一半的改动。
Future<void> _settingsQueue = Future<void>.value();

Future<T> _withSettings<T>(Future<T> Function() action) {
  final Future<T> result = _settingsQueue.then((_) => action());
  _settingsQueue = result.then<void>((_) {}, onError: (Object _) {});
  return result;
}

Future<int> _readSettingsUpdatedAt() async {
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_kSettingsUpdatedAtKey) ?? 0;
  } catch (_) {
    return 0;
  }
}

/// 新时间戳必须大于上一版本，含来自时钟更快的设备的版本。
Future<void> _touchSettingsUpdatedAt() async {
  final int previous = await _readSettingsUpdatedAt();
  await _setSettingsUpdatedAt(
    math.max(DateTime.now().millisecondsSinceEpoch, previous + 1),
  );
}

Future<void> setSettingsUpdatedAt(int value) =>
    _withSettings(() => _setSettingsUpdatedAt(value));

Future<void> _setSettingsUpdatedAt(int value) async {
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kSettingsUpdatedAtKey, value);
  } catch (_) {
    // 落盘失败只影响本次同步的新旧判断，不影响本机使用。
  }
}

/// 当前本机的可同步设置。
Future<SyncableSettings> readSyncableSettings() => _withSettings(() async {
  return SyncableSettings(
    playbackRate: playbackRateNotifier.value,
    nickname: profileNotifier.value.nickname,
    updatedAt: await _readSettingsUpdatedAt(),
  );
});

/// 记住用户新选的倍速（本地 + 同步时间戳）。
Future<void> rememberPlaybackRate(double rate) => _withSettings(() async {
  await savePlaybackRate(rate);
  await _touchSettingsUpdatedAt();
});

/// 记住用户改的昵称（本地 + 同步时间戳）。
Future<void> rememberNickname(String nickname) => _withSettings(() async {
  await saveNickname(nickname);
  await _touchSettingsUpdatedAt();
});

/// 云端版本仍较新才应用，保留用户在网络请求期间写入的更新。
Future<void> applySyncedSettings(SyncableSettings settings) =>
    _withSettings(() async {
      if (settings.updatedAt <= await _readSettingsUpdatedAt()) return;
      await savePlaybackRate(settings.playbackRate);
      await saveNickname(settings.nickname);
      await _setSettingsUpdatedAt(settings.updatedAt);
    });
