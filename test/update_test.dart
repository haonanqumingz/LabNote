import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/lab_platform.dart';
import 'package:labnote/model.dart' show labNoteVersion;
import 'package:labnote/update_dialog.dart';
import 'package:labnote/updates.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

const _bytes = [1, 2, 3];

Map<String, dynamic> _release({String version = '1.10.0'}) {
  final assets = <Map<String, dynamic>>[];
  for (final suffix in ['Android.apk', 'Windows-x64.zip']) {
    final name = 'LabNote-$version-$suffix';
    assets.add({
      'name': name,
      'state': 'uploaded',
      'size': _bytes.length,
      'digest': 'sha256:${sha256.convert(_bytes)}',
      'browser_download_url':
          'https://github.com/haonanqumingz/LabNote/releases/download/v$version/$name',
    });
  }
  return {
    'tag_name': 'v$version',
    'draft': false,
    'prerelease': false,
    'assets': assets,
    'body': '新版说明\n<details>hash</details>',
  };
}

ReleaseUpdate? _parse(dynamic data, {bool android = true}) =>
    ReleaseUpdate.parse(data, installed: '1.9.9', android: android);

class _Cache extends PathProviderPlatform {
  _Cache(this.folder);
  final Directory folder;
  @override
  Future<String?> getTemporaryPath() async => folder.path;
}

class _Headers extends Fake implements HttpHeaders {
  @override
  ContentType? contentType;
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  String? value(String name) => 'https://github.com/unexpected';
}

class _Response extends StreamView<List<int>> implements HttpClientResponse {
  _Response(List<int> body, {this.statusCode = 200})
    : contentLength = body.length,
      super(Stream.value(body));
  @override
  final int statusCode, contentLength;
  @override
  final headers = _Headers();
  @override
  bool get isRedirect => statusCode == 302;
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _Request extends Fake implements HttpClientRequest {
  _Request(this.response);
  final _Response response;
  @override
  final headers = _Headers();
  @override
  bool followRedirects = true;
  @override
  Future<HttpClientResponse> close() async {
    expect(followRedirects, isFalse);
    return response;
  }
}

class _Http extends Fake implements HttpClient {
  final urls = <Uri>[];
  late _Response response;
  @override
  Duration? connectionTimeout;
  @override
  String? userAgent;
  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    urls.add(url);
    return _Request(response);
  }

  @override
  void close({bool force = false}) {}
}

class _Updates extends GitHubUpdates {
  int downloads = 0;
  bool offline = false;
  bool interruptDownload = false;
  final sources = <bool>[];
  @override
  Future<ReleaseUpdate?> check({
    required String installed,
    required bool android,
  }) async {
    if (offline) throw const SocketException('offline');
    return _parse(_release(), android: android);
  }

  @override
  Future<File> download(
    ReleaseUpdate release,
    Directory folder,
    void Function(int) progress, {
    bool mirror = false,
  }) {
    sources.add(mirror);
    downloads++;
    if (interruptDownload) {
      return release.save(
        Stream<List<int>>.error(const SocketException('offline')),
        folder,
        progress,
      );
    }
    return release.save(Stream.value(_bytes), folder, progress);
  }
}

void main() {
  test('两端备用下载只请求指定的公开文件，拒绝跳转、错误页面和损坏的安装包', () async {
    final http = _Http();
    final client = HttpOverrides.runZoned(
      GitHubUpdates.new,
      createHttpClient: (_) => http,
    );
    addTearDown(client.close);
    final folder = await Directory.systemTemp.createTemp('labnote-routes-');
    addTearDown(() => folder.delete(recursive: true));
    for (final android in [true, false]) {
      final r = _parse(_release(), android: android)!;
      final mirror = Uri.parse('https://gh-proxy.com/${r.url}');
      for (final response in [
        _Response([], statusCode: 302),
        _Response(_bytes)..headers.contentType = ContentType.html,
        _Response([1, 2]),
        _Response([1, 2, 0]),
      ]) {
        http.urls.clear();
        http.response = response;
        await expectLater(
          client.download(r, folder, (_) {}, mirror: true),
          throwsA(anyOf(isA<FormatException>(), isA<HttpException>())),
        );
        expect(http.urls, [mirror]);
        expect(folder.listSync(), isEmpty);
      }
      for (final alternate in [false, true]) {
        http.urls.clear();
        http.response = _Response(_bytes);
        final file = await client.download(
          r,
          folder,
          (_) {},
          mirror: alternate,
        );
        expect(http.urls, [alternate ? mirror : r.url]);
        expect(await r.verifies(file), isTrue);
        await file.delete();
      }
    }
  });

  test(
    'v1.4 can find this build and this build can still select a later release',
    () {
      final parts = labNoteVersion.split('.').map(int.parse).toList();
      parts.last++;
      final nextPatch = parts.join('.');
      for (final android in [true, false]) {
        final current = _release(version: labNoteVersion);
        expect(
          ReleaseUpdate.parse(
            current,
            installed: '1.4.0',
            android: android,
          )!.version,
          labNoteVersion,
        );
        expect(
          ReleaseUpdate.parse(
            current,
            installed: labNoteVersion,
            android: android,
          ),
          isNull,
        );
        expect(
          ReleaseUpdate.parse(
            _release(version: nextPatch),
            installed: labNoteVersion,
            android: android,
          )!.version,
          nextPatch,
        );
      }
    },
  );

  test('Compare numeric versions, select the platform and skip downgrades', () {
    expect(_parse(_release())!.name, 'LabNote-1.10.0-Android.apk');
    expect(
      _parse(_release(), android: false)!.name,
      'LabNote-1.10.0-Windows-x64.zip',
    );
    for (final version in ['1.9.9', '1.9.1', '1.8.10', '0.10.10']) {
      expect(_parse(_release(version: version)), isNull);
    }
    expect(_parse(_release(version: '2.0.0'))!.notes, '新版说明');
  });

  test(
    'Only accept an unambiguous, verified asset from the project release',
    () {
      for (final change in [
        {'prerelease': true},
        {'draft': true},
        {'tag_name': 'v2.0.0-rc1'},
        {'tag_name': 'v2.0.0/extra'},
        {'assets': []},
      ]) {
        expect(() => _parse({..._release(), ...change}), throwsFormatException);
      }
      for (final change in [
        {'size': 0},
        {'size': 400 * 1024 * 1024},
        {'digest': null},
        {'state': 'pending'},
        {'browser_download_url': 'https://example.org/example.apk'},
      ]) {
        final data = _release();
        data['assets'][0].addAll(change);
        expect(() => _parse(data), throwsFormatException);
      }
      final duplicate = _release();
      duplicate['assets'].add(duplicate['assets'][0]);
      expect(() => _parse(duplicate), throwsFormatException);
    },
  );

  test(
    'Interrupted, truncated and corrupted downloads are never offered for installation',
    () async {
      final folder = await Directory.systemTemp.createTemp('labnote-update-');
      addTearDown(() => folder.delete(recursive: true));
      final update = _parse(_release())!;
      for (final stream in [
        Stream.value([1]),
        Stream.value([1, 2, 0]),
        Stream.value([1, 2, 3, 4]),
        Stream<List<int>>.error(const SocketException('offline')),
      ]) {
        await expectLater(
          update.save(stream, folder, (_) {}),
          throwsA(anyOf(isA<FormatException>(), isA<SocketException>())),
        );
        expect(folder.listSync(), isEmpty);
      }
      final progress = <int>[];
      final file = await update.save(
        Stream.fromIterable([
          [1],
          [2, 3],
        ]),
        folder,
        progress.add,
      );
      expect(progress, [1, 3]);
      expect(await update.verifies(file), isTrue);
      await file.writeAsBytes([2, 2, 2]);
      expect(await update.verifies(file), isFalse);
    },
  );

  testWidgets('版本信息成功、直连下载中断时可以明确选择备用下载', (t) async {
    final original = PathProviderPlatform.instance;
    final folder = Directory.systemTemp.createTempSync('labnote-mirror-ui-');
    PathProviderPlatform.instance = _Cache(folder);
    LabPlatform.debugOverride = LabPlatform.android;
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 620);
    addTearDown(() {
      LabPlatform.debugOverride = null;
      PathProviderPlatform.instance = original;
      folder.deleteSync(recursive: true);
      t.view.reset();
    });
    final client = _Updates()..interruptDownload = true;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(body: UpdateDialog(client: client)),
      ),
    );
    await t.pumpAndSettle();
    Future<void> press(String action, String expected) async {
      await t.tap(find.text(action));
      for (
        var i = 0;
        i < 100 && find.textContaining(expected).evaluate().isEmpty;
        i++
      ) {
        await t.pump(const Duration(milliseconds: 30));
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
      }
      await t.pumpAndSettle();
    }

    await press('下载更新', '复制发布页链接');
    expect(client.downloads, 1);
    expect(find.text('备用下载'), findsOneWidget);
    expect(find.textContaining('gh-proxy.com'), findsWidgets);
    expect(find.text('安装更新'), findsNothing);
    client.interruptDownload = false;
    await press('备用下载', '安装包已校验');
    expect(client.downloads, 2);
    expect(client.sources, [false, true]);
    expect(find.text('安装更新'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
    'Android asks before downloading and before the system install request',
    (t) async {
      final original = PathProviderPlatform.instance;
      final folder = Directory.systemTemp.createTempSync('labnote-update-ui-');
      PathProviderPlatform.instance = _Cache(folder);
      LabPlatform.debugOverride = LabPlatform.android;
      const channel = MethodChannel('org.labnote/update');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return calls.length == 1;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        LabPlatform.debugOverride = null;
        PathProviderPlatform.instance = original;
        folder.deleteSync(recursive: true);
      });
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(360, 680);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final client = _Updates()..offline = true;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(body: UpdateDialog(client: client)),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('复制发布页链接'), findsOneWidget);
      client.offline = false;
      await t.tap(find.text('重试'));
      await t.pumpAndSettle();
      expect(client.downloads, 0);
      Future<void> step(String button, String expected) async {
        await t.tap(find.text(button));
        final text = find.textContaining(expected);
        for (var i = 0; i < 100 && text.evaluate().isEmpty; i++) {
          await t.pump(const Duration(milliseconds: 30));
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
        }
        expect(text, findsWidgets);
        await t.pumpAndSettle();
      }

      await step('下载更新', '安装包已校验');
      expect(calls, isEmpty);
      await step('安装更新', '请仅为 LabNote');
      await step('安装更新', '系统安装界面');
      expect(client.downloads, 1);
      expect(calls.map((c) => c.method), ['install', 'install']);
      expect(File(calls.last.arguments as String).readAsBytesSync(), _bytes);
      await t.pumpWidget(const SizedBox());
    },
  );
}
