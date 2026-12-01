import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import '../app_state/project_info.dart';
import 'update_manifest.dart';

/// GitHub Release 检查更新。
///
/// Release 仓库（公开）：Sxuan-Coder/open-apex-drama。
/// 仓库尚无 release 时 API 返回 404，视为无更新。
class UpdateService {
  const UpdateService._();

  static const String _latestUrl =
      'https://api.github.com/repos/$projectRepoShort/releases/latest';

  /// GitHub 匿名 API 限流：每小时每 IP 只有 60 次。启动、手动点击、
  /// 反复重试都会各自消耗一次，共享出口（公司/运营商 NAT/代理）很容易打满，
  /// 满额后一律 403。所以结果缓存 [_cacheWindow] 分钟，窗口内直接用缓存，
  /// 不再发请求。
  static const Duration _cacheWindow = Duration(minutes: 10);

  /// 官方 API 与镜像清单的请求上限：失败要尽快落到兜底路径，不能让
  /// 启动检查长时间挂着。
  static const Duration _apiTimeout = Duration(seconds: 8);
  static const Duration _manifestTimeout = Duration(seconds: 8);
  static const int _maxManifestBytes = 512 * 1024;

  static final RegExp _sha256Pattern = RegExp(r'^sha256:([a-fA-F0-9]{64})$');
  static final RegExp _versionPattern = RegExp(r'^\d+\.\d+\.\d+$');

  /// 检查最新版本。
  ///
  /// 返回 [UpdateInfo] 表示有新版本可更新；返回 null 表示已是最新
  /// （含仓库暂无 release）；仓库不可达等网络错误原样抛出 [UpdateException]，
  /// 由调用方决定提示文案。
  ///
  /// [useCache] 为 true 时，[_cacheWindow] 内重复检查直接用上次结果，
  /// 避免把匿名 API 配额浪费在连点上。
  static Future<UpdateInfo?> check(
    String currentVersion, {
    bool useCache = true,

    /// 测试注入用；默认官方 latest API。
    String? apiUrl,

    /// 测试注入用；默认 [UpdateManifest.urls]。
    List<String>? manifestUrls,

    /// 测试注入用；默认当前 Dart 进程的 ABI。
    Abi? abi,
  }) async {
    final Abi target = abi ?? Abi.current();
    if (useCache) {
      final UpdateInfo? cached = await _readCache(target);
      if (cached != null) {
        return UpdateManifest.isNewerVersion(cached.version, currentVersion)
            ? cached
            : null;
      }
    }

    // 官方 API 优先：数据最新，且能按资产名精确挑包。失败（网络不可达、
    // 403 限流、5xx）时改读国内镜像上的 updates.json，避免国内用户
    // 卡在「检查失败」。
    try {
      return await _checkViaApi(currentVersion, apiUrl ?? _latestUrl, target);
    } on UpdateException {
      final (bool reached, UpdateInfo? info) = await _checkViaManifest(
        currentVersion,
        target,
        manifestUrls: manifestUrls,
      );
      if (reached) {
        return info;
      }
      rethrow;
    } catch (_) {
      final (bool reached, UpdateInfo? info) = await _checkViaManifest(
        currentVersion,
        target,
        manifestUrls: manifestUrls,
      );
      if (reached) {
        return info;
      }
      throw const UpdateException('网络异常，请稍后重试');
    }
  }

  /// 官方 GitHub API 检查。404 视为仓库暂无 release，直接返回 null。
  static Future<UpdateInfo?> _checkViaApi(
    String currentVersion,
    String apiUrl,
    Abi target,
  ) async {
    final HttpClient client = HttpClient()..connectionTimeout = _apiTimeout;
    try {
      final HttpClientRequest request = await client
          .getUrl(Uri.parse(apiUrl))
          .timeout(_apiTimeout);
      request.headers.set(
        HttpHeaders.acceptHeader,
        'application/vnd.github+json',
      );
      request.headers.set(HttpHeaders.userAgentHeader, 'ApexDrama-App');
      final HttpClientResponse response = await request.close().timeout(
        _apiTimeout,
      );
      // 404：仓库还没有任何 release——正常路径，不算错误。
      if (response.statusCode == HttpStatus.notFound) {
        return null;
      }
      if (response.statusCode == HttpStatus.forbidden) {
        // 限流是 403 的主因：把剩余等待时间翻译成人话，而不是「服务返回 403」。
        throw UpdateException(_rateLimitMessage(response));
      }
      if (response.statusCode != HttpStatus.ok) {
        throw UpdateException('服务返回 ${response.statusCode}');
      }
      final String body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(_apiTimeout);
      final Map<String, dynamic> json =
          jsonDecode(body) as Map<String, dynamic>;

      final String tag = (json['tag_name'] as String?)?.trim() ?? '';
      final String latest = tag.replaceFirst(RegExp('^v'), '');
      if (!_versionPattern.hasMatch(latest)) {
        throw const UpdateException('发布版本格式异常');
      }
      final (String url, String? sha256) = _pickAsset(
        json['assets'],
        latest,
        target,
      );
      final UpdateInfo info = UpdateInfo(
        version: latest,
        notes: (json['body'] as String?)?.trim() ?? '',
        downloadUrl: url,
        sha256: sha256,
        publishedAt: DateTime.tryParse(json['published_at'] as String? ?? ''),
      );
      await _writeCache(target, info);
      return UpdateManifest.isNewerVersion(latest, currentVersion)
          ? info
          : null;
    } finally {
      client.close(force: true);
    }
  }

  /// 国内兜底：从镜像读取 `updates.json`。
  ///
  /// 返回 `(是否读到清单, 可更新信息)`。清单可达但版本不比当前新时，
  /// 第二项为 null——这是正常结果，不应再抛错。
  static Future<(bool, UpdateInfo?)> _checkViaManifest(
    String currentVersion,
    Abi target, {
    List<String>? manifestUrls,
  }) async {
    final Map<String, dynamic>? json = await _fetchManifest(manifestUrls);
    if (json == null) {
      return (false, null);
    }
    final UpdateManifestEntry? entry = UpdateManifest.latest(json);
    if (entry == null) {
      return (true, null);
    }
    final bool newer = UpdateManifest.isNewerVersion(
      entry.version,
      currentVersion,
    );
    final UpdateInfo info = UpdateInfo(
      version: entry.version,
      notes: entry.notes,
      downloadUrl: _releasePageUrl(entry.version),
      publishedAt: entry.publishedAt,
    );
    await _writeCache(target, info);
    return (true, newer ? info : null);
  }

  /// 按顺序尝试清单镜像：xget 最新鲜且国内通常最快，失败再退到
  /// jsDelivr / raw。
  ///
  /// 不用并发抢答：jsDelivr 的 `@master` 有缓存，先返回的可能是旧清单，
  /// 会漏掉刚发布的版本。
  static Future<Map<String, dynamic>?> _fetchManifest(
    List<String>? injectedUrls,
  ) async {
    final List<String> urls =
        injectedUrls ??
        UpdateManifest.urls(owner: projectRepoOwner, repo: projectRepoName);
    for (final String url in urls) {
      final Map<String, dynamic>? json = await _fetchJson(url);
      if (json != null) {
        return json;
      }
    }
    return null;
  }

  /// 单个清单地址：6s 连接、8s 读超时；非 200 / 非 JSON / 过大都算失败。
  static Future<Map<String, dynamic>?> _fetchJson(String url) async {
    final HttpClient client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6);
    try {
      final HttpClientRequest request = await client
          .getUrl(Uri.parse(url))
          .timeout(_manifestTimeout);
      request.headers.set(HttpHeaders.userAgentHeader, 'ApexDrama-App');
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final HttpClientResponse response = await request.close().timeout(
        _manifestTimeout,
      );
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>().catchError((Object _) => response);
        return null;
      }
      if (response.contentLength > _maxManifestBytes) {
        await response.drain<void>().catchError((Object _) => response);
        return null;
      }
      final String body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(_manifestTimeout);
      final Object? decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
      if (decoded is Map) {
        return decoded.cast<String, dynamic>();
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// 403 的提示文案：带上 GitHub 给的配额重置时间（x-ratelimit-reset）。
  static String _rateLimitMessage(HttpClientResponse response) {
    final String? resetHeader = response.headers.value('x-ratelimit-reset');
    final int resetSeconds = int.tryParse(resetHeader ?? '') ?? 0;
    if (resetSeconds <= 0) {
      return 'GitHub 接口请求过于频繁，请稍后再试';
    }
    final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final int waitMinutes = ((resetSeconds - now) / 60).ceil();
    if (waitMinutes <= 0) {
      return 'GitHub 接口请求过于频繁，请重试';
    }
    return 'GitHub 接口限流，请 $waitMinutes 分钟后再试';
  }

  static String _cacheKey(Abi target) => 'update.release.v2.$target';

  static Future<UpdateInfo?> _readCache(Abi target) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final String? raw = prefs.getString(_cacheKey(target));
    if (raw == null) return null;
    try {
      final Map<String, dynamic> cached =
          jsonDecode(raw) as Map<String, dynamic>;
      final int checkedAt = cached['checkedAt'] as int;
      final int elapsed = DateTime.now().millisecondsSinceEpoch - checkedAt;
      if (elapsed < 0 || elapsed >= _cacheWindow.inMilliseconds) return null;
      return UpdateInfo(
        version: cached['version'] as String,
        notes: cached['notes'] as String,
        downloadUrl: cached['downloadUrl'] as String,
        sha256: cached['sha256'] as String?,
        publishedAt: DateTime.tryParse(cached['publishedAt'] as String? ?? ''),
      );
    } catch (_) {
      return null;
    }
  }

  static Future<void> _writeCache(Abi target, UpdateInfo info) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _cacheKey(target),
      jsonEncode(<String, Object?>{
        'checkedAt': DateTime.now().millisecondsSinceEpoch,
        'version': info.version,
        'notes': info.notes,
        'downloadUrl': info.downloadUrl,
        'sha256': info.sha256,
        'publishedAt': info.publishedAt?.toIso8601String(),
      }),
    );
  }

  /// 应用内安装仅使用官方 Release API 提供的文件摘要。
  static (String, String?) _pickAsset(
    Object? assets,
    String version,
    Abi target,
  ) {
    final String page = _releasePageUrl(version);
    if (assets is! List) return (page, null);
    for (final String name in UpdateManifest.assetNamesFor(version, target)) {
      final String url = '$projectRepoUrl/releases/download/v$version/$name';
      for (final Object? asset in assets) {
        if (asset is! Map ||
            asset['name'] != name ||
            asset['browser_download_url'] != url) {
          continue;
        }
        final Object? digest = asset['digest'];
        final String? hash = digest is String
            ? _sha256Pattern.firstMatch(digest)?.group(1)?.toLowerCase()
            : null;
        // 首选资产没有摘要时，交给用户在 GitHub 上选择。
        return hash == null ? (page, null) : (url, hash);
      }
    }
    return (page, null);
  }

  static String _releasePageUrl(String version) =>
      '$projectRepoUrl/releases/tag/v$version';
}

/// 可用的更新信息。
class UpdateInfo {
  const UpdateInfo({
    required this.version,
    required this.notes,
    required this.downloadUrl,
    this.sha256,
    this.publishedAt,
  });

  /// 新版本号（tag 去掉 v 前缀），如 1.0.1。
  final String version;

  /// Release 说明正文（Markdown 原文，UI 以纯文本分行展示）。
  final String notes;

  /// 下载地址（浏览器打开）：Android 为 APK，Windows 为 zip/msix/exe
  /// 安装包；没有匹配资产时回退 release 页面。
  final String downloadUrl;

  /// 官方 Release API 提供的 SHA-256 摘要，用于校验应用内下载。
  final String? sha256;
  final DateTime? publishedAt;
}

/// 检查失败（网络不可达 / 服务异常）。
class UpdateException implements Exception {
  const UpdateException(this.message);

  final String message;

  @override
  String toString() => message;
}
