import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:apexduanju/services/update_manifest.dart';
import 'package:apexduanju/services/update_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late HttpServer server;
  late String base;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://127.0.0.1:${server.port}';
  });

  tearDown(() async {
    await server.close(force: true);
  });

  test('API 失败时从 updates.json 取说明，并打开 GitHub Release', () async {
    server.listen((HttpRequest request) {
      if (request.uri.path == '/latest') {
        request.response.statusCode = HttpStatus.internalServerError;
        request.response.close();
        return;
      }
      final String body = jsonEncode(<String, dynamic>{
        '1.5.1': <String, dynamic>{'date': '2026-11-19', 'notes': '## 国内镜像兜底'},
        '1.5.0': <String, dynamic>{'date': '2026-11-18', 'notes': 'old'},
      });
      request.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write(body);
      request.response.close();
    });

    final UpdateInfo? info = await UpdateService.check(
      '1.5.0',
      useCache: false,
      apiUrl: '$base/latest',
      manifestUrls: <String>['$base/updates.json'],
    );

    expect(info, isNotNull);
    expect(info!.version, '1.5.1');
    expect(info.notes, '## 国内镜像兜底');
    expect(
      info.downloadUrl,
      'https://github.com/xiamuceer-j/open-apex-drama/releases/tag/v1.5.1',
    );
    expect(info.sha256, isNull);
  });

  test('按 ABI 选包，Windows 优先安装器，并缓存官方摘要', () async {
    const String root =
        'https://github.com/xiamuceer-j/open-apex-drama/releases/download/v1.6.1';
    final String hash = List<String>.filled(64, 'a').join();
    int calls = 0;
    server.listen((HttpRequest request) async {
      calls++;
      final List<String> names = <String>[
        'ApexDrama-1.6.1-windows-x64.zip',
        'ApexDrama-v1.6.1-arm64-v8a.apk',
        'ApexDrama-v1.6.1-armeabi-v7a.apk',
        'ApexDrama-1.6.1-windows-x64-setup.exe',
        'ApexDrama-1.6.1_ios_unsigned.ipa',
      ];
      request.response.write(
        jsonEncode(<String, Object>{
          'tag_name': 'v1.6.1',
          'assets': <Map<String, String>>[
            for (final String name in names)
              <String, String>{
                'name': name,
                'browser_download_url': '$root/$name',
                'digest': 'sha256:$hash',
              },
          ],
        }),
      );
      await request.response.close();
    });

    Future<UpdateInfo?> check(Abi abi, {bool useCache = false}) =>
        UpdateService.check(
          '1.6.0',
          apiUrl: '$base/latest',
          abi: abi,
          useCache: useCache,
        );

    expect(
      (await check(Abi.windowsX64))?.downloadUrl,
      '$root/ApexDrama-1.6.1-windows-x64-setup.exe',
    );
    expect(
      (await check(Abi.androidArm64))?.downloadUrl,
      '$root/ApexDrama-v1.6.1-arm64-v8a.apk',
    );
    expect(
      (await check(Abi.androidArm))?.downloadUrl,
      '$root/ApexDrama-v1.6.1-armeabi-v7a.apk',
    );
    final UpdateInfo? cached = await check(Abi.androidArm, useCache: true);
    expect(cached?.sha256, hash);
    expect(calls, 3);

    for (final Abi abi in <Abi>[Abi.iosArm64, Abi.androidX64]) {
      final UpdateInfo? info = await check(abi, useCache: true);
      expect(
        info?.downloadUrl,
        'https://github.com/xiamuceer-j/open-apex-drama/releases/tag/v1.6.1',
      );
      expect(info?.sha256, isNull);
    }
  });

  test('清单可达但已是最新时返回 null，不抛限流错误', () async {
    server.listen((HttpRequest request) {
      if (request.uri.path == '/latest') {
        request.response.statusCode = HttpStatus.forbidden;
        request.response.close();
        return;
      }
      final String body = jsonEncode(<String, dynamic>{
        '1.5.0': <String, dynamic>{'notes': 'same'},
      });
      request.response
        ..statusCode = HttpStatus.ok
        ..write(body);
      request.response.close();
    });

    final UpdateInfo? info = await UpdateService.check(
      '1.5.0',
      useCache: false,
      apiUrl: '$base/latest',
      manifestUrls: <String>['$base/updates.json'],
    );

    expect(info, isNull);
  });

  test('高版本写下的「已是最新」缓存不会短路低版本的检查', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'update.checkedAt': DateTime.now().millisecondsSinceEpoch,
      'update.version': '1.5.0',
    });
    server.listen((HttpRequest request) {
      final String body = jsonEncode(<String, dynamic>{
        'tag_name': 'v1.5.0',
        'body': 'notes',
        'published_at': '2026-11-18T06:55:11Z',
        'assets': <Map<String, String>>[
          <String, String>{
            'name': 'ApexDrama-v1.5.0-arm64-v8a.apk',
            'browser_download_url':
                'https://github.com/xiamuceer-j/open-apex-drama/releases/download/'
                'v1.5.0/ApexDrama-v1.5.0-arm64-v8a.apk',
          },
          <String, String>{
            'name': 'ApexDrama-1.5.0-windows-x64-setup.exe',
            'browser_download_url':
                'https://github.com/xiamuceer-j/open-apex-drama/releases/download/'
                'v1.5.0/ApexDrama-1.5.0-windows-x64-setup.exe',
          },
        ],
      });
      request.response
        ..statusCode = HttpStatus.ok
        ..write(body);
      request.response.close();
    });

    // 1.4.0 不应被 1.5.0 写下的「已是最新」标记挡住，应重新检查并
    // 发现 1.5.0。
    final UpdateInfo? info = await UpdateService.check(
      '1.4.0',
      apiUrl: '$base/latest',
      manifestUrls: <String>['$base/updates.json'],
      abi: Abi.windowsX64,
    );
    expect(info?.version, '1.5.0');
    expect(
      info?.downloadUrl,
      'https://github.com/xiamuceer-j/open-apex-drama/releases/tag/v1.5.0',
    );
    expect(info?.sha256, isNull);
  });

  test('API 与清单都失败时抛出 UpdateException', () async {
    server.listen((HttpRequest request) {
      request.response.statusCode = HttpStatus.internalServerError;
      request.response.close();
    });

    await expectLater(
      UpdateService.check(
        '1.5.0',
        useCache: false,
        apiUrl: '$base/latest',
        manifestUrls: <String>['$base/updates.json'],
      ),
      throwsA(isA<UpdateException>()),
    );
  });

  test('macOS assets are selected by ABI without Windows fallback', () {
    for (final abi in [Abi.macosArm64, Abi.macosX64]) {
      expect(UpdateManifest.assetNamesFor('1.6.1', abi), [
        'ApexDrama-1.6.1-macos-universal.zip',
      ]);
    }
  });
}
