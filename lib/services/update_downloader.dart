import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:path_provider/path_provider.dart';

import 'update_mirror_probe.dart';
import 'update_mirrors.dart';

/// 应用内下载更新包。
///
/// 启动后 [UpdateMirrorProbe] 会在后台测速三个镜像；下载时所有候选地址
/// （镜像 + 官方直链）同时发起，谁先下完用谁，其余立即取消。安装包只有
/// 二十兆左右，瓶颈在中转站带宽而非用户带宽，并发比逐个重试快得多。
/// 全部失败返回 null，由调用方降级为打开网页下载。
///
/// 镜像格式见 [UpdateMirrors]。
class UpdateDownloader {
  const UpdateDownloader._();

  static final RegExp _sha256Pattern = RegExp(r'^[a-fA-F0-9]{64}$');
  static final RegExp _fileNamePattern = RegExp(
    r'^[a-zA-Z0-9][a-zA-Z0-9._-]*$',
  );

  static List<String> candidateUrls(String assetUrl, {List<String>? order}) {
    return UpdateMirrors.candidates(assetUrl, order: order);
  }

  /// 文件匹配官方 Release 资产摘要后才返回路径。
  /// 服务端未返回文件大小时，进度为 -1。
  static Future<String?> download(
    String assetUrl, {
    required String sha256,
    String? fileName,
    void Function(double progress)? onProgress,
    Directory? directory,
    List<String>? urls,
    Duration idleTimeout = const Duration(seconds: 30),
  }) async {
    if (!_sha256Pattern.hasMatch(sha256)) return null;
    try {
      final String expectedHash = sha256.toLowerCase();
      final String? name =
          fileName ?? Uri.parse(assetUrl).pathSegments.lastOrNull;
      if (name == null || !_fileNamePattern.hasMatch(name)) return null;
      final Directory dir = directory ?? await getTemporaryDirectory();
      final File target = File(
        '${dir.path}${Platform.pathSeparator}apexduanju-update-$name',
      );
      if (await _matchesDigest(target, expectedHash)) {
        onProgress?.call(1);
        return target.path;
      }

      final List<String> candidates =
          urls ??
          candidateUrls(
            assetUrl,
            order: await UpdateMirrorProbe.preferredOrder(),
          );
      if (candidates.isEmpty) return null;
      final Directory staging = await dir.createTemp('apexduanju-update-');
      try {
        final File? verified = await _raceDownload(
          candidates,
          staging,
          expectedHash,
          idleTimeout,
          onProgress,
        );
        if (verified == null) return null;
        await verified.rename(target.path);
        onProgress?.call(1);
        return target.path;
      } finally {
        try {
          await staging.delete(recursive: true);
        } on FileSystemException {
          // 清理临时目录失败时仍可打开已校验的安装包。
        }
      }
    } catch (_) {
      return null;
    }
  }

  static Future<File?> _raceDownload(
    List<String> urls,
    Directory staging,
    String expectedHash,
    Duration idleTimeout,
    void Function(double progress)? onProgress,
  ) async {
    final Completer<File?> winner = Completer<File?>();
    final List<HttpClient> clients = <HttpClient>[];
    final List<Future<void>> transfers = <Future<void>>[];
    double bestProgress = 0;
    void report(double progress) {
      if (winner.isCompleted) return;
      if (progress < 0 && bestProgress == 0) {
        onProgress?.call(progress);
      } else if (progress > bestProgress) {
        bestProgress = progress;
        onProgress?.call(progress);
      }
    }

    for (final (int index, String url) in urls.indexed) {
      final HttpClient client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 15);
      clients.add(client);
      final File partial = File(
        '${staging.path}${Platform.pathSeparator}$index.part',
      );
      transfers.add(
        _tryDownload(
          client,
          url,
          partial,
          expectedHash,
          idleTimeout,
          report,
        ).then((File? verified) {
          if (verified != null && !winner.isCompleted) {
            winner.complete(verified);
          }
        }),
      );
    }
    final Future<void> completed = Future.wait(transfers).then((_) {
      if (!winner.isCompleted) winner.complete(null);
    });
    try {
      return await winner.future;
    } finally {
      for (final HttpClient client in clients) {
        client.close(force: true);
      }
      await completed;
    }
  }

  static Future<File?> _tryDownload(
    HttpClient client,
    String url,
    File partial,
    String expectedHash,
    Duration idleTimeout,
    void Function(double progress) onProgress,
  ) async {
    try {
      final HttpClientRequest request = await client
          .getUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 15));
      request.headers.set(HttpHeaders.userAgentHeader, 'ApexDrama-App');
      final HttpClientResponse response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      if (response.statusCode != HttpStatus.ok) return null;

      final int total = response.contentLength;
      final RandomAccessFile output = await partial.open(mode: FileMode.write);
      int received = 0;
      try {
        await for (final List<int> chunk in response.timeout(idleTimeout)) {
          await output.writeFrom(chunk);
          received += chunk.length;
          onProgress(total > 0 ? (received / total).clamp(0.0, 0.99) : -1);
        }
      } finally {
        await output.close();
      }
      return await _matchesDigest(partial, expectedHash) ? partial : null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static Future<bool> _matchesDigest(File file, String expectedHash) async {
    try {
      final crypto.Digest digest = await crypto.sha256
          .bind(file.openRead())
          .first;
      return digest.toString() == expectedHash;
    } on FileSystemException {
      return false;
    }
  }
}
