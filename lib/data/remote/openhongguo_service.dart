import 'dart:async';
import 'dart:io';

import 'package:openhongguo/openhongguo.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 水果端 SDK 客户端单例。
///
/// 首次访问时创建匿名设备（默认机型小米 14），设备档案由 SDK 持久化，
/// 后续请求复用同一台设备。所有仓库共享这一个实例。
class OpenhongguoService {
  OpenhongguoService._();

  static final OpenhongguoService instance = OpenhongguoService._();
  static const _profilePreference = 'sdk.playbackDeviceDirectory.v1';
  static const _profilePrefix = 'apex-playback-device-';
  static final _profileName = RegExp('^$_profilePrefix[a-zA-Z0-9_-]+\$');
  static const _recoveryCooldown = Duration(minutes: 1);

  OpenhongguoClient? _client;
  Directory? _profileDirectory;

  /// 上一次 create/release 的守卫，避免并发首触发生成多个客户端。
  Future<OpenhongguoClient>? _creating;
  Future<bool>? _recovering;
  final Stopwatch _sinceRecovery = Stopwatch();

  /// 拿到可用的客户端；首次调用会注册匿名设备。
  Future<OpenhongguoClient> client() {
    final OpenhongguoClient? existing = _client;
    if (existing != null) {
      return Future<OpenhongguoClient>.value(existing);
    }
    return _creating ??= _createClient().whenComplete(() => _creating = null);
  }

  File _profileFile(Directory directory) =>
      File('${directory.path}${Platform.pathSeparator}anonymous.json');

  Future<Directory> _deviceRoot() async {
    final support = Platform.isWindows
        ? await getApplicationCacheDirectory()
        : await getApplicationSupportDirectory();
    // 跟随 SDK 默认档案的位置，让匿名身份留在本机。
    final base = Platform.isAndroid ? '${support.parent.path}/no_backup' : support.path;
    return Directory('$base${Platform.pathSeparator}openhongguo');
  }

  Future<OpenhongguoClient> _createClient() async {
    Directory? selected;
    try {
      final name = await SharedPreferencesAsync().getString(_profilePreference);
      if (name != null && _profileName.hasMatch(name)) {
        final root = await _deviceRoot();
        final directory = Directory('${root.path}${Platform.pathSeparator}$name');
        if (await _profileFile(directory).exists()) selected = directory;
      }
    } catch (_) {
      // 本地设置不可读时仍可使用 SDK 默认的档案。
    }
    final client = await OpenhongguoClient.create(
      ClientOptions(profilePath: selected == null ? null : _profileFile(selected).path),
    );
    _profileDirectory = selected;
    return _client = client;
  }

  /// 用独立档案验证一次，成功后才持久化并切换客户端。
  /// 同时失败的其他分集可使用已验证的新设备，避免并行注册多台设备。
  Future<T?> tryWithFreshDevice<T>(
    Future<T?> Function(OpenhongguoClient client) verify,
  ) async {
    final pending = _recovering;
    if (pending != null) {
      return await pending ? await verify(await client()) : null;
    }
    if (_sinceRecovery.isRunning && _sinceRecovery.elapsed < _recoveryCooldown) {
      return null;
    }
    final attempt = _verifyAndAdoptDevice(verify);
    _recovering = attempt.then((result) => result != null, onError: (Object _) => false);
    try {
      return await attempt;
    } finally {
      _recovering = null;
      _sinceRecovery
        ..reset()
        ..start();
    }
  }

  Future<T?> _verifyAndAdoptDevice<T>(
    Future<T?> Function(OpenhongguoClient client) verify,
  ) async {
    final original = await client();
    final root = await _deviceRoot();
    await root.create(recursive: true);
    final directory = await root.createTemp(_profilePrefix);
    final file = _profileFile(directory);
    OpenhongguoClient? candidate;
    bool adopted = false;
    try {
      candidate = await OpenhongguoClient.create(
        ClientOptions(profilePath: file.path, deviceResets: 0),
      );
      final result = await verify(candidate);
      if (result == null || !await file.exists()) return null;

      // 验证只允许一台新设备。接管后恢复 SDK 的常规网络错误重试配置。
      await candidate.release();
      candidate = null;
      candidate = await OpenhongguoClient.create(ClientOptions(profilePath: file.path));
      final previousDirectory = _profileDirectory;
      await SharedPreferencesAsync().setString(
        _profilePreference,
        directory.uri.pathSegments.where((part) => part.isNotEmpty).last,
      );
      _profileDirectory = directory;
      _client = candidate;
      adopted = true;
      unawaited(_retireClient(original, previousDirectory));
      return result;
    } finally {
      if (!adopted) await _retireClient(candidate, directory);
    }
  }

  Future<void> _retireClient(OpenhongguoClient? client, Directory? directory) async {
    try {
      await client?.release();
      await directory?.delete(recursive: true);
    } catch (_) {
      // 清理旧客户端失败不影响已验证的播放结果。
    }
  }

  /// 丢弃当前匿名设备，下次请求时重新注册。
  Future<void> resetDevice() async {
    await _recovering;
    final OpenhongguoClient? client = _client;
    if (client == null) {
      return;
    }
    await client.resetDevice();
  }

  /// 释放原生客户端；之后的调用都会失败。
  Future<void> release() async {
    await _recovering;
    final OpenhongguoClient? client = _client;
    _client = null;
    await client?.release();
  }

  /// 把 SDK 异常翻译成带语义的 App 异常。
  static ApiException translate(Object error) {
    if (error is OpenhongguoException) {
      return ApiException(
        code: error.code.wire,
        message: error.message,
        retryable: error.retryable,
        retryAfterMs: error.retryAfterMs,
      );
    }
    return ApiException(
      code: 'UNKNOWN',
      message: error.toString(),
      retryable: false,
    );
  }
}

/// 统一的业务异常：携带 SDK 错误码、是否可重试与建议等待时长。
class ApiException implements Exception {
  const ApiException({
    required this.code,
    required this.message,
    required this.retryable,
    this.retryAfterMs,
  });

  final String code;
  final String message;
  final bool retryable;
  final int? retryAfterMs;

  /// 面向用户的提示文案。
  String get userMessage {
    switch (code) {
      case 'RATE_LIMITED':
        return '请求太频繁了，稍等一下再试';
      case 'ANONYMOUS_LIMITED':
        // 服务端匿名接口返回空结果：多数是它自己抖动（实测同时出现过 502、
        // 注册接口 transport 失败），不是设备次数用尽，所以文案保持中性。
        return '内容暂时获取失败，请稍后重试';
      case 'DEVICE_REJECTED':
        return '内容暂时获取失败，请稍后重试';
      case 'AUTHENTICATION_REQUIRED':
      case 'CHALLENGE_REQUIRED':
        return '该内容暂不支持匿名访问';
      case 'CONTENT_UNAVAILABLE':
        return '内容已下架或暂不可用';
      case 'TRANSPORT':
        return '网络异常，请检查网络后重试';
      default:
        return '加载失败，请重试';
    }
  }

  @override
  String toString() => 'ApiException($code): $message';
}
