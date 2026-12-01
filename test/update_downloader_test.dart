import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:apexduanju/services/update_downloader.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tempDir;
  late HttpServer server;
  late String assetUrl;
  final String packageHash = _sha256('fake-apk-content');

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('update_downloader_');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    assetUrl = 'http://127.0.0.1:${server.port}/ApexDrama-v9.9.9-arm64-v8a.apk';
    server.listen((HttpRequest request) {
      final List<int> body = 'fake-apk-content'.codeUnits;
      request.response
        ..statusCode = HttpStatus.ok
        ..headers.contentLength = body.length
        ..add(body);
      request.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('下载完成后写正式文件，二次调用直接复用不再请求', () async {
    final String? first = await UpdateDownloader.download(
      assetUrl,
      sha256: packageHash,
      directory: tempDir,
      urls: <String>[assetUrl],
    );
    expect(first, isNotNull);
    expect(File(first!).readAsStringSync(), 'fake-apk-content');
    // 完成后不应残留 .part
    expect(File('$first.part').existsSync(), isFalse);

    // 关掉服务端，若仍去下载会失败；能拿到路径说明走了复用分支。
    await server.close(force: true);
    final String? second = await UpdateDownloader.download(
      assetUrl,
      sha256: packageHash,
      directory: tempDir,
      urls: <String>[assetUrl],
    );
    expect(second, first);
    expect(File(second!).readAsStringSync(), 'fake-apk-content');
  });

  test('校验缓存文件，损坏后重新下载', () async {
    final String? first = await UpdateDownloader.download(
      assetUrl,
      sha256: packageHash,
      directory: tempDir,
      urls: <String>[assetUrl],
    );
    File(first!).writeAsStringSync('invalid');
    final String? second = await UpdateDownloader.download(
      assetUrl,
      sha256: packageHash,
      directory: tempDir,
      urls: <String>[assetUrl],
    );
    expect(second, first);
    expect(File(second!).readAsStringSync(), 'fake-apk-content');
  });

  test('下载失败不留下可复用的正式文件', () async {
    final String badUrl = 'http://127.0.0.1:1/ApexDrama-v9.9.9-arm64-v8a.apk';
    final String? path = await UpdateDownloader.download(
      badUrl,
      sha256: packageHash,
      directory: tempDir,
      urls: <String>[badUrl],
    );
    expect(path, isNull);
    expect(tempDir.listSync(), isEmpty);
  });

  test('多路并发：先下完的候选胜出，不等慢的那路', () async {
    final HttpServer slow = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    final HttpServer fast = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    slow.listen((HttpRequest request) async {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      request.response
        ..statusCode = HttpStatus.ok
        ..add('slow-mirror'.codeUnits);
      await request.response.close();
    });
    fast.listen((HttpRequest request) {
      request.response
        ..statusCode = HttpStatus.ok
        ..add('fast-mirror'.codeUnits);
      unawaited(request.response.close());
    });
    addTearDown(() async {
      slow.close(force: true);
      fast.close(force: true);
    });

    final String? path = await UpdateDownloader.download(
      assetUrl,
      sha256: _sha256('fast-mirror'),
      directory: tempDir,
      urls: <String>[
        'http://127.0.0.1:${slow.port}/pkg',
        'http://127.0.0.1:${fast.port}/pkg',
      ],
    );
    expect(path, isNotNull);
    expect(File(path!).readAsStringSync(), 'fast-mirror');
    // 落选流清理完成后不残留任何 .part
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(
      tempDir.listSync().where(
        (FileSystemEntity e) => e.path.endsWith('.part'),
      ),
      isEmpty,
    );
  });

  test('多路全部失败返回 null 且不留文件', () async {
    final String? path = await UpdateDownloader.download(
      assetUrl,
      sha256: packageHash,
      directory: tempDir,
      urls: <String>['http://127.0.0.1:1/a.apk', 'http://127.0.0.1:1/b.apk'],
    );
    expect(path, isNull);
    expect(tempDir.listSync(), isEmpty);
  });

  test('损坏镜像先完成时继续等待通过校验的候选', () async {
    final HttpServer mirror = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    addTearDown(() => mirror.close(force: true));
    mirror.listen((HttpRequest request) async {
      if (request.uri.path == '/valid') {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        request.response.write('valid');
      } else {
        request.response.write('invalid');
      }
      await request.response.close();
    });
    final String root = 'http://127.0.0.1:${mirror.port}';
    final String? path = await UpdateDownloader.download(
      assetUrl,
      sha256: _sha256('valid'),
      directory: tempDir,
      urls: <String>['$root/invalid', '$root/valid'],
    );
    expect(File(path!).readAsStringSync(), 'valid');
  });

  test('持续收到数据时重置空闲计时器，停滞时丢弃临时文件', () async {
    final HttpServer mirror = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    addTearDown(() => mirror.close(force: true));
    final Completer<void> stalled = Completer<void>();
    mirror.listen((HttpRequest request) async {
      final HttpResponse response = request.response..bufferOutput = false;
      if (request.uri.path == '/stalled') {
        response.write('1');
        await response.flush();
        await stalled.future;
      } else {
        for (final String chunk in <String>['1', '2', '3', '4']) {
          response.write(chunk);
          await response.flush();
          await Future<void>.delayed(const Duration(milliseconds: 65));
        }
      }
      await response.close();
    });
    addTearDown(stalled.complete);
    final String root = 'http://127.0.0.1:${mirror.port}';
    Future<String?> download(String path, String content) =>
        UpdateDownloader.download(
          '$root/$path.exe',
          sha256: _sha256(content),
          directory: tempDir,
          urls: <String>['$root/$path'],
          idleTimeout: const Duration(milliseconds: 200),
        );

    final String? valid = await download('alive', '1234');
    expect(File(valid!).readAsStringSync(), '1234');
    expect(await download('stalled', '1'), isNull);
    expect(tempDir.listSync().map((entry) => entry.path), <String>[valid]);
  });

  group('candidateUrls', () {
    test('GitHub 资产：gh-proxy → xget → ghfast → 官方直链', () {
      const String asset =
          'https://github.com/o/r/releases/download/v1.5.0/ApexDrama-v1.5.0-arm64-v8a.apk';
      expect(UpdateDownloader.candidateUrls(asset), <String>[
        'https://gh-proxy.com/$asset',
        'https://xget.xi-xu.me/gh/o/r/releases/download/v1.5.0/ApexDrama-v1.5.0-arm64-v8a.apk',
        'https://ghfast.top/$asset',
        asset,
      ]);
    });

    test('非 GitHub 地址不拼 xget，只保留前缀中转与直链', () {
      const String asset = 'https://example.com/ApexDrama.apk';
      expect(UpdateDownloader.candidateUrls(asset), <String>[
        'https://gh-proxy.com/$asset',
        'https://ghfast.top/$asset',
        asset,
      ]);
    });

    test('按测速顺序生成候选，未列出的镜像补在末尾', () {
      const String asset =
          'https://github.com/o/r/releases/download/v1.5.0/ApexDrama-v1.5.0-arm64-v8a.apk';
      expect(
        UpdateDownloader.candidateUrls(asset, order: <String>['gh-proxy']),
        <String>[
          'https://gh-proxy.com/$asset',
          'https://xget.xi-xu.me/gh/o/r/releases/download/v1.5.0/ApexDrama-v1.5.0-arm64-v8a.apk',
          'https://ghfast.top/$asset',
          asset,
        ],
      );
    });
  });
}

String _sha256(String content) =>
    sha256.convert(utf8.encode(content)).toString();
