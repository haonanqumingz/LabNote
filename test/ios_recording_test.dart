import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/lab_platform.dart';
import 'package:labnote/media.dart';
import 'package:labnote/model.dart';
import 'package:path/path.dart' as p;
import 'package:record/record.dart';

// Exercise AudioRecorder and its real event forwarding, replacing only native I/O.
class _IosRecorder extends Fake implements RecordPlatform {
  final states = StreamController<RecordState>(onCancel: () async {});
  static const clip = [0, 1, 2, 3, 4];
  late File stage;
  bool failStop = false;
  Completer<void>? stopGate;
  bool disposed = false;
  int stops = 0;

  @override
  Future<void> create(String recorderId) async {}

  @override
  Future<bool> hasPermission(String recorderId, {bool request = true}) async =>
      true;

  @override
  Stream<RecordState> onStateChanged(String recorderId) => states.stream;

  @override
  Future<void> start(
    String recorderId,
    RecordConfig config, {
    required String path,
  }) async {
    stage = File(path)..writeAsBytesSync(clip);
  }

  @override
  Future<String?> stop(String recorderId) async {
    stops++;
    if (failStop) throw PlatformException(code: 'stop-failed');
    if (stopGate != null) await stopGate!.future;
    states.add(RecordState.stop);
    return stage.path;
  }

  @override
  Future<void> dispose(String recorderId) async {
    await states.close();
    disposed = true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late LabStore store;
  late RecordPlatform previous;

  setUp(() async {
    previous = RecordPlatform.instance;
    LabPlatform.debugOverride = LabPlatform.ios;
    root = await Directory.systemTemp.createTemp('labnote-ios-recording-');
    store = await LabStore.open(root);
    await store.save(LabRecord(title: '薄膜', sample: 'A'));
  });

  tearDown(() async {
    RecordPlatform.instance = previous;
    LabPlatform.debugOverride = null;
    store.dispose();
    await root.delete(recursive: true);
  });

  Future<void> tap(WidgetTester tester, String label) async {
    final button = find.text(label);
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  Future<void> lifecycle(WidgetTester tester, AppLifecycleState state) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      SystemChannels.lifecycle.name,
      const StringCodec().encodeMessage(state.toString()),
      null,
    );
    await tester.pump();
  }

  for (final reason in [
    'recorder pause',
    'background',
    'stop failure',
    'pause during stop',
  ]) {
    testWidgets('iOS $reason leaves the recording available for review', (
      tester,
    ) async {
      final recorder = _IosRecorder();
      RecordPlatform.instance = recorder;
      final record = store.current!;
      final key = 'audio.' + record.id;
      final results = <bool>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async =>
                    results.add(await recordAudio(context, store)),
                child: const Text('语音'),
              ),
            ),
          ),
        ),
      );
      await tap(tester, '语音');
      await tap(tester, '开始录音');
      expect(find.text('停止并保存'), findsOneWidget);
      final stage = recorder.stage;
      expect(stage.parent.path, store.rootPath);
      final initial = jsonDecode(store.readDraft(key)!);
      expect(initial['file'], p.basename(stage.path));
      expect(initial['sampleIds'], [record.participants.single.id]);

      switch (reason) {
        case 'recorder pause':
          recorder.states.add(RecordState.pause);
        case 'background':
          try {
            await lifecycle(tester, AppLifecycleState.paused);
            expect(recorder.stops, 1);
          } finally {
            await lifecycle(tester, AppLifecycleState.resumed);
          }
        case 'stop failure':
          recorder.failStop = true;
          await tap(tester, '停止并保存');
        case 'pause during stop':
          final gate = recorder.stopGate = Completer<void>();
          await tap(tester, '停止并保存');
          expect(recorder.stops, 1);
          recorder.states.add(RecordState.pause);
          await tester.pump();
          gate.complete();
      }
      await tester.pumpAndSettle();
      expect(recorder.stops, 1);
      expect(find.text('停止并保存'), findsNothing);
      expect(find.text('保留录音，稍后处理'), findsOneWidget);
      await tap(tester, '保留录音，稍后处理');
      expect(results, [false]);
      // The sheet releases AudioRecorder asynchronously. Allow cancellation
      // and the plugin's global semaphore to complete before the next test.
      for (var i = 0; i < 25 && !recorder.disposed; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 2)),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(recorder.disposed, isTrue);
      expect(recorder.stops, 1);
      expect(store.current!.revision, record.revision);
      expect(store.current!.steps, isEmpty);
      expect(stage.readAsBytesSync(), _IosRecorder.clip);
      final saved = jsonDecode(store.readDraft(key)!);
      for (final field in ['file', 'started', 'sampleIds']) {
        expect(saved[field], initial[field]);
      }

      await tap(tester, '语音');
      expect(find.text('发现未保存的录音'), findsOneWidget);
      expect(find.text('恢复录音'), findsOneWidget);
      await tap(tester, '稍后');
      expect(store.current!.steps, isEmpty);
      expect(stage.readAsBytesSync(), _IosRecorder.clip);
      expect(store.readDraft(key), isNotNull);
    });
  }
}
