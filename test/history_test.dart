import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/history.dart';
import 'package:labnote/model.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory sandbox;
  late LabStore store;
  late LabRecord original;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('labnote-history-');
    store = await LabStore.open(Directory(p.join(sandbox.path, 'data')));
    final media = <String>[];
    for (final extension in ['jpg', 'm4a']) {
      final file = await File(
        p.join(sandbox.path, 'test.$extension'),
      ).writeAsBytes([1, 2, 3]);
      media.add(await store.importFile(file));
    }
    original = LabRecord(
      title: '调整前',
      project: '测试项目',
      material: 'SOI',
      sample: 'A-01',
      created: DateTime(2026, 8, 3, 9),
      updated: DateTime(2026, 8, 3, 11, 21, 7),
      steps: [
        LabStep(
          title: '现场随记',
          time: DateTime(2026, 8, 3, 10, 15),
          fields: {'转速': '4000 rpm'},
          note: '观察并记录边缘',
          files: media,
        ),
      ],
    );
    await store.save(original);
  });

  tearDown(() async {
    store.dispose();
    await sandbox.delete(recursive: true);
  });

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(1180, 780),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => openHistory(context, store, store.current!),
              child: const Text('查看历史'),
            ),
          ),
        ),
      ),
    );
    await tap(tester, find.text('查看历史'));
  }

  testWidgets('First save clearly indicates that no older versions exist', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('历史版本'), findsOneWidget);
    expect(find.text('调整前'), findsOneWidget);
    expect(find.textContaining('暂无历史版本'), findsOneWidget);
    expect(find.text('恢复此版本'), findsNothing);
  });

  testWidgets(
    'Narrow preview can scroll, cancel and restore while retaining the displaced version',
    (tester) async {
      final latest = original.edit(title: '调整后', sample: 'B-02', steps: []);
      await store.save(latest);
      await open(tester, size: const Size(320, 568));
      await tap(tester, find.text('2026年8月3日 11:21:07'));
      expect(find.text('版本预览'), findsOneWidget);
      expect(find.text('样品　A-01'), findsOneWidget);
      expect(find.text('材料　SOI'), findsOneWidget);
      expect(find.text('转速　4000 rpm'), findsOneWidget);
      expect(find.text('观察并记录边缘'), findsOneWidget);
      await tester.ensureVisible(find.text('录音 2 · M4A'));
      await tester.pumpAndSettle();
      expect(find.text('照片 1 · JPG'), findsOneWidget);
      expect(find.text('录音 2 · M4A'), findsOneWidget);
      await tap(tester, find.text('恢复此版本'));
      expect(find.textContaining('之后仍可找回'), findsOneWidget);
      await tap(tester, find.text('取消'));
      expect(store.current?.revision, latest.revision);
      await tap(tester, find.text('恢复此版本'));
      await tap(tester, find.text('确认恢复'));
      // Restore now reads and validates the actual image and audio files.
      for (var i = 0; i < 100 && find.text('查看历史').evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pumpAndSettle();
      }
      expect(find.text('查看历史'), findsOneWidget);
      expect(store.current?.title, original.title);
      expect(store.current?.steps.single.files, original.steps.single.files);
      expect(store.current?.revision, isNot(original.revision));
      expect(
        store.historyFor(original.id).map((r) => r.revision),
        contains(latest.revision),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Concurrent edits invalidate restoration even while the confirmation is open',
    (tester) async {
      final latest = original.edit(title: '第二次保存');
      await store.save(latest);
      await open(tester);
      await tap(tester, find.text('2026年8月3日 11:21:07'));
      await tap(tester, find.text('恢复此版本'));
      final changed = latest.edit(title: '来自另一台设备的修改');
      await store.save(changed);
      await tester.pumpAndSettle();
      await tap(tester, find.text('确认恢复'));
      expect(store.current?.revision, changed.revision);
      expect(find.textContaining('实验已更新'), findsOneWidget);
      expect(find.text('恢复此版本'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
