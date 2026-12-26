import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/backup.dart';
import 'package:labnote/backup_page.dart';
import 'package:labnote/device_files.dart';
import 'package:labnote/lab_platform.dart';
import 'package:labnote/main.dart';
import 'package:labnote/model.dart';
import 'package:labnote/report.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _Directories extends PathProviderPlatform {
  final String base;
  _Directories(this.base);
  @override
  Future<String?> getApplicationSupportPath() async => p.join(base, 'support');
  @override
  Future<String?> getTemporaryPath() async => p.join(base, 'cache');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const docs = MethodChannel('org.labnote/backup');
  const paths = MethodChannel('org.labnote/paths');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory root, cache, app;
  late LabStore store;
  late PathProviderPlatform original;
  late List<String> requested;
  late Map<String, File> exports;
  String? picked;

  setUp(() async {
    original = PathProviderPlatform.instance;
    root = await Directory.systemTemp.createTemp('labnote-port-');
    app = await Directory(p.join(root.path, 'support')).create();
    cache = await Directory(p.join(root.path, 'cache')).create();
    store = await LabStore.open(app);
    requested = [];
    exports = {};
    picked = null;
    PathProviderPlatform.instance = _Directories(root.path);
    messenger.setMockMethodCallHandler(paths, (call) async {
      requested.add(call.method);
      return switch (call.method) {
        'support' => app.path,
        'temporary' => cache.path,
        _ => throw MissingPluginException(),
      };
    });
    messenger.setMockMethodCallHandler(docs, (call) async {
      requested.add(call.method);
      if (call.method == 'open') return picked;
      if (call.method != 'save' && call.method != 'saveReport')
        throw MissingPluginException();
      final file = File(call.arguments as String);
      expect(p.isWithin(cache.path, file.path), isTrue);
      expect(
        p.basename(file.parent.path),
        startsWith(
          call.method == 'save' ? 'labnote-export-' : 'labnote-report-',
        ),
      );
      final target = File(p.join(root.path, p.basename(file.path)));
      target.writeAsBytesSync(file.readAsBytesSync());
      exports[call.method] = target;
      return p.basename(target.path);
    });
  });
  tearDown(() async {
    LabPlatform.debugOverride = null;
    PathProviderPlatform.instance = original;
    messenger.setMockMethodCallHandler(paths, null);
    messenger.setMockMethodCallHandler(docs, null);
    store.dispose();
    await root.delete(recursive: true);
  });
  test('Device names never reclassify imported records as Windows', () async {
    for (final e in {
      'android': 'Android',
      'ohos': 'HarmonyOS',
      'windows': 'Windows',
    }.entries) {
      LabPlatform.debugOverride = LabPlatform.fromSystem(e.key);
      final r = LabRecord(title: '测试', sample: e.key);
      expect(r.origin, e.value);
      LabPlatform.debugOverride = LabPlatform.windows;
      expect(LabRecord.fromJson(r.toJson()).origin, e.value);
    }
    expect(LabPlatform.fromSystem('unknown').mobile, isFalse);
    expect(LabPlatform.fromSystem('linux').desktop, isFalse);
  });

  Future<void> waitFor(WidgetTester t, Finder result) async {
    for (var i = 0; i < 150 && result.evaluate().isEmpty; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(result, findsWidgets);
    await t.pumpAndSettle();
  }

  for (final platform in [LabPlatform.android, LabPlatform.harmony]) {
    group(platform.label, () {
      setUp(() async {
        LabPlatform.debugOverride = platform;
        await store.save(LabRecord(title: '薄膜测量', sample: 'SOI-03'));
      });
      test(
        'Document selection cancels safely and refuses the original path',
        () async {
          expect((await DeviceFiles.current.support()).path, app.path);
          expect(await pickBackupFile(), isNull);
          expect(
            requested.contains('support'),
            platform == LabPlatform.harmony,
          );
          expect(
            requested.contains('temporary'),
            platform == LabPlatform.harmony,
          );
          final original = await File(
            p.join(root.path, 'labnote-import-123.labnote'),
          ).writeAsString('keep');
          picked = original.path;
          await expectLater(pickBackupFile(), throwsFormatException);
          expect(original.readAsStringSync(), 'keep');
          picked = (await File(
            p.join(cache.path, 'regular.labnote'),
          ).writeAsString('keep')).path;
          await expectLater(pickBackupFile(), throwsFormatException);
          expect(File(picked!).readAsStringSync(), 'keep');
        },
      );
      testWidgets('Mobile backup and report round trip via the file picker', (
        t,
      ) async {
        await t.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (c) => Scaffold(
                body: Column(
                  children: [
                    TextButton(
                      onPressed: () => openBackups(c, store),
                      child: const Text('备份'),
                    ),
                    TextButton(
                      onPressed: () => openReport(c, store, store.current!),
                      child: const Text('报告'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        Future<void> tap(String label) async {
          final item = find.text(label);
          await t.ensureVisible(item);
          await t.pumpAndSettle();
          await t.tap(item);
          await t.pump();
        }

        await tap('备份');
        await t.pumpAndSettle();
        await tap('备份全部实验');
        await waitFor(t, find.textContaining('备份已保存到所选位置'));
        final saved = exports['save']!;
        expect((await t.runAsync(() => verifyBackup(saved)))!.records, 1);
        final disposable = saved.copySync(
          p.join(cache.path, 'labnote-import-abc-123.labnote'),
        );
        picked = disposable.path;
        await tap('仅校验备份');
        await waitFor(t, find.textContaining('校验通过，未修改本机实验库'));
        expect(saved.existsSync(), isTrue);
        expect(disposable.existsSync(), isFalse);
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        await tap('报告');
        await t.pumpAndSettle();
        for (final ext in ['CSV', 'HTML']) {
          exports.remove('saveReport');
          await tap('导出 ' + ext);
          await waitFor(t, find.textContaining('已导出到所选位置'));
          final file = exports['saveReport']!;
          expect(p.extension(file.path), '.' + ext.toLowerCase());
          expect(file.readAsStringSync(), contains('薄膜测量'));
        }
        expect(cache.listSync(), isEmpty);
      });
      testWidgets('Mobile home, camera choices and manual pairing fallback', (
        t,
      ) async {
        t.view.physicalSize = const Size(390, 844);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetDevicePixelRatio);
        addTearDown(t.view.resetPhysicalSize);
        // On Android the photo recovery check does real file I/O before
        // reviewing voice drafts. Wait for that sequence before opening the camera.
        if (platform == LabPlatform.android) {
          store.writeDraft('audio.' + store.current!.id, '{}');
        }
        await t.pumpWidget(LabNoteApp(store: store));
        await t.pumpAndSettle();
        if (platform == LabPlatform.android) {
          await waitFor(t, find.text('发现未保存的录音'));
          await t.tap(find.text('稍后'));
          await t.pumpAndSettle();
        }
        expect(find.text('随记'), findsOneWidget);
        expect(find.text('语音'), findsOneWidget);
        await t.tap(find.text('拍照'));
        await t.pumpAndSettle();
        expect(find.text('从相册选择'), findsOneWidget);
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        await t.tap(find.text('同步').first);
        await waitFor(t, find.text('手动配对'));
        expect(find.text('扫描电脑配对码'), findsOneWidget);
        if (platform == LabPlatform.harmony) {
          const capture = MethodChannel('org.labnote/capture');
          messenger.setMockMethodCallHandler(capture, (call) async {
            expect(call.method, 'scan');
            return 'unrelated QR';
          });
          addTearDown(() => messenger.setMockMethodCallHandler(capture, null));
          final scan = find.text('扫描电脑配对码');
          await t.ensureVisible(scan);
          await t.tap(scan);
          await waitFor(t, find.textContaining('二维码不匹配'));
          expect(find.text('电脑配对码'), findsWidgets);
        }
        await t.pumpWidget(const SizedBox());
      });
    });
  }
}
