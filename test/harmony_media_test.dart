import 'dart:io';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/harmony_media.dart';
import 'package:labnote/lab_platform.dart';
import 'package:labnote/media.dart';
import 'package:labnote/model.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const capture = MethodChannel('org.labnote/capture');
  const audio = MethodChannel('org.labnote/audio');
  const paths = MethodChannel('org.labnote/paths');
  late Directory root, cache, selection;
  late LabStore store;
  late List<String> calls;
  late bool allowed;
  bool? photoSaved;
  late File stage;
  late List<String>? picked;
  final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
  );
  const clip = [1, 2, 3, 4];
  String key() => 'audio.' + store.current!.id;
  setUp(() async {
    LabPlatform.debugOverride = LabPlatform.harmony;
    root = await Directory.systemTemp.createTemp('labnote-harmony-');
    cache = await Directory(p.join(root.path, 'cache')).create();
    selection = await Directory(
      p.join(
        cache.path,
        'labnote-capture-11111111-1111-1111-1111-111111111111',
      ),
    ).create();
    store = await LabStore.open(Directory(p.join(root.path, 'notebook-v7')));
    await store.save(LabRecord(title: '薄膜', sample: 'A'));
    calls = [];
    picked = null;
    photoSaved = null;
    allowed = true;
    messenger.setMockMethodCallHandler(paths, (c) async {
      expect(c.method, 'temporary');
      return cache.path;
    });
    messenger.setMockMethodCallHandler(capture, (c) async {
      calls.add(c.method);
      return picked;
    });
    messenger.setMockMethodCallHandler(audio, (c) async {
      calls.add(c.method);
      switch (c.method) {
        case 'hasPermission':
          return allowed;
        case 'start':
          stage = File(c.arguments as String);
          expect(stage.parent.path, store.rootPath);
          expect(store.readDraft(key()), contains(p.basename(stage.path)));
          stage.writeAsBytesSync(clip);
        case 'stop':
          return stage.path;
        case 'play':
          expect(c.arguments, stage.path);
        case 'cancel':
          stage.deleteSync();
      }
      return null;
    });
  });
  tearDown(() async {
    for (final c in [paths, capture, audio]) {
      messenger.setMockMethodCallHandler(c, null);
    }
    LabPlatform.debugOverride = null;
    store.dispose();
    await root.delete(recursive: true);
  });
  test('Cancellation and invalid paths leave originals alone', () async {
    expect(await HarmonyCapture.pick(gallery: true), isNull);
    final original = File(p.join(root.path, '0.png'))..writeAsBytesSync(png);
    final first = File(p.join(selection.path, '0.png'))..writeAsBytesSync(png);
    picked = [original.path];
    await expectLater(
      HarmonyCapture.pick(gallery: true),
      throwsFormatException,
    );
    picked = [first.path, original.path];
    await expectLater(
      HarmonyCapture.pick(gallery: true),
      throwsFormatException,
    );
    final extra = File(p.join(selection.path, 'extra'))
      ..writeAsStringSync('keep');
    picked = [first.path];
    final valid = await HarmonyCapture.pick(gallery: true);
    await valid!.release();
    expect(first.existsSync(), isFalse);
    expect(original.readAsBytesSync(), png);
    expect(extra.readAsStringSync(), 'keep');
  });
  Future<void> render(WidgetTester t) async {
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => Scaffold(
            body: Column(
              children: [
                TextButton(
                  onPressed: () async {
                    photoSaved = await capturePhoto(c, store);
                  },
                  child: const Text('相机'),
                ),
                TextButton(
                  onPressed: () => recordAudio(c, store),
                  child: const Text('语音'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> tap(WidgetTester t, String text) async {
    final target = find.text(text);
    await t.ensureVisible(target);
    await t.tap(target);
    await t.pumpAndSettle();
  }

  Future<void> waitFor(WidgetTester t, bool Function() done) async {
    for (int i = 0; i < 200 && !done(); i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(done(), isTrue);
    await t.pumpAndSettle();
  }

  Future<void> event(WidgetTester t, String name, [Object? value]) async {
    await messenger.handlePlatformMessage(
      audio.name,
      const StandardMethodCodec().encodeMethodCall(MethodCall(name, value)),
      (_) {},
    );
    await t.pumpAndSettle();
  }

  for (final gallery in [false, true]) {
    testWidgets(
      gallery
          ? 'Photo review commits the selection to the original sample'
          : 'Camera saves before discarding its cache copy',
      (t) async {
        final first = File(p.join(selection.path, '0.png'))
          ..writeAsBytesSync(png);
        picked = [first.path];
        await render(t);
        await tap(t, '相机');
        await tap(t, gallery ? '从相册选择' : '拍照');
        if (gallery) {
          await waitFor(t, () => find.text('保存').evaluate().isNotEmpty);
          expect(first.existsSync(), isTrue);
          await tap(t, '保存');
        }
        // The directory can disappear before the picker releases its lock.
        await waitFor(t, () => photoSaved != null);
        expect(photoSaved, isTrue);
        expect(selection.existsSync(), isFalse);
        expect(calls, [gallery ? 'gallery' : 'camera']);
        final step = store.current!.steps.single;
        expect(step.kind, 'photo');
        expect(store.mediaFile(step.files.single).readAsBytesSync(), png);
        expect(step.sampleIds, [store.current!.participants.single.id]);
      },
    );
  }
  testWidgets('Microphone denial leaves no draft and a retry can save', (
    t,
  ) async {
    await render(t);
    allowed = false;
    await tap(t, '语音');
    await tap(t, '开始录音');
    expect(find.textContaining('麦克风'), findsOneWidget);
    expect(store.readDraft(key()), isNull);
    allowed = true;
    await tap(t, '开始录音');
    await tap(t, '停止并保存');
    await waitFor(t, () => store.readDraft(key()) == null);
    expect(
      calls,
      containsAllInOrder([
        'hasPermission',
        'hasPermission',
        'start',
        'stop',
        'disposeRecorder',
      ]),
    );
    expect(stage.existsSync(), isFalse);
    final step = store.current!.steps.single;
    expect(step.kind, 'audio');
    expect(store.mediaFile(step.files.single).readAsBytesSync(), clip);
  });
  testWidgets(
    'Background interruption allows preview and recovery into the original experiment',
    (t) async {
      await render(t);
      await tap(t, '语音');
      await tap(t, '开始录音');
      await event(t, 'interrupted');
      await tap(t, '保留录音，稍后处理');
      expect(store.current!.steps, isEmpty);
      expect(stage.readAsBytesSync(), clip);
      await tap(t, '语音');
      await tap(t, '试听');
      await tap(t, '播放');
      await event(t, 'position', 3000);
      await tap(t, '暂停');
      await tap(t, '播放');
      await event(t, 'completed');
      expect(find.text('播放'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(
        calls,
        containsAllInOrder(['play', 'pause', 'resume', 'stopPlayer']),
      );
      await tap(t, '恢复录音');
      await waitFor(t, () => store.readDraft(key()) == null);
      expect(stage.existsSync(), isFalse);
      final step = store.current!.steps.single;
      expect(step.sampleIds, [store.current!.participants.single.id]);
      expect(store.mediaFile(step.files.single).readAsBytesSync(), clip);
    },
  );
}
