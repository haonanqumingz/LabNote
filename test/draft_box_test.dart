import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/drafts.dart';
import 'package:labnote/media.dart';
import 'package:labnote/model.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory dir;
  late LabStore store;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('labnote_box_');
    store = await LabStore.open(dir);
  });
  tearDown(() async {
    store.dispose();
    await dir.delete(recursive: true);
  });

  Future<void> tap(WidgetTester tester, String text) async {
    final finder = find.text(text).last;
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  Future<void> mount(WidgetTester tester, {bool desktop = false}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = desktop
        ? const Size(960, 760)
        : const Size(320, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => openDrafts(context, store),
              child: const Text('草稿箱'),
            ),
          ),
        ),
      ),
    );
    await tap(tester, '草稿箱');
  }

  String form(Map<String, String> inputs, {LabRecord? original}) => jsonEncode({
    'kind': 'note',
    'lastTemplate': 'coat',
    'pairs': [],
    'inputs': inputs,
    'revision': original?.revision,
  });

  testWidgets(
    'New, similar and step drafts resume without shifting the source',
    (tester) async {
      final source = LabRecord(title: '源样品', sample: 'A');
      await store.save(source);
      await store.save(LabRecord(title: '当前样品', sample: 'B'));
      store.writeDraft('experiment.new', form({'title': '新实验', 'sample': 'C'}));
      store.writeDraft(
        'experiment.copy.${source.id}',
        form({'title': '相似样品', 'sample': 'D'}),
      );
      store.writeDraft(
        'step.${source.id}.new',
        form({'step': '测量', '["note",null]': '结果 124'}, original: source),
      );
      await mount(tester);
      await tap(tester, '新增步骤');
      await tap(tester, '继续填写');
      await tap(tester, '保存记录');
      expect(store.current!.id, source.id);
      expect(store.current!.steps.single.note, '结果 124');
      expect(store.records.singleWhere((r) => r.sample == 'B').steps, isEmpty);
      expect(find.text('新增步骤'), findsNothing);
      await tap(tester, '相似实验');
      await tap(tester, '继续填写');
      await tap(tester, '开始实验');
      expect(store.current!.sample, 'D');
      expect(store.current!.steps, isEmpty);
      await tap(tester, '新建实验');
      await tap(tester, '继续填写');
      await tap(tester, '开始实验');
      expect(store.current!.sample, 'C');
      expect(find.text('本机暂无草稿'), findsOneWidget);
      expect(store.drafts, isEmpty);
    },
  );

  testWidgets(
    'Detached step stays available on cancel and can create an experiment atomically',
    (tester) async {
      final gone = LabRecord(title: '已移除', sample: 'Q');
      final key = 'step.${gone.id}.new';
      final raw = form({
        'step': '实测',
        '["note",null]': '厚度 92 nm',
      }, original: gone);
      store.writeDraft(key, raw);
      await mount(tester);
      await tap(tester, '新增步骤 · 原实验已移除');
      expect(find.text('继续填写'), findsNothing);
      expect(find.text('复制内容'), findsOneWidget);
      await tap(tester, '另存为随记');
      await tap(tester, '取消');
      expect(store.records, isEmpty);
      expect(store.readDraft(key), raw);
      await tap(tester, '另存为随记');
      await tester.enterText(find.byType(TextFormField).first, '核对记录');
      await tester.enterText(find.byType(TextFormField).last, 'Q');
      await tester.pumpAndSettle();
      await tap(tester, '确认保存');
      final saved = store.records.single;
      expect(saved.title, '核对记录');
      expect(saved.id, isNot(gone.id));
      expect(saved.steps.single.note, contains('厚度 92 nm'));
      expect(store.readDraft(key), isNull);
      expect(find.text('本机暂无草稿'), findsOneWidget);
    },
  );

  testWidgets(
    'A stale edit can be saved as a note to an explicitly chosen experiment',
    (tester) async {
      final source = LabRecord(title: '旧版本', sample: 'A');
      await store.save(source);
      await store.save(source.edit(title: '新版本'));
      await store.save(LabRecord(title: '目标', sample: 'B', done: true));
      final key = 'experiment.${source.id}';
      store.writeDraft(
        key,
        form({'title': '测量结果', 'sample': 'A'}, original: source),
      );
      await mount(tester, desktop: true);
      await tap(tester, '编辑实验');
      expect(find.textContaining('原实验已更新'), findsOneWidget);
      expect(find.text('继续填写'), findsNothing);
      await tap(tester, '另存为随记');
      await tap(tester, '保存到哪个实验？');
      await tap(tester, 'B · 目标');
      expect(find.textContaining('回到进行中'), findsOneWidget);
      await tap(tester, '确认保存');
      expect(store.current!.sample, 'B');
      expect(store.current!.done, isFalse);
      expect(store.current!.steps.single.note, contains('测量结果'));
      expect(store.records.singleWhere((r) => r.id == source.id).title, '新版本');
      expect(store.readDraft(key), isNull);
    },
  );

  testWidgets(
    'Unreadable drafts remain visible and discard checks for concurrent changes',
    (tester) async {
      const key = 'experiment.new';
      store.writeDraft(key, '{损坏');
      await mount(tester);
      await tap(tester, '新建实验');
      expect(find.text('继续填写'), findsNothing);
      expect(find.textContaining('未能完整读取'), findsOneWidget);
      await tap(tester, '丢弃草稿');
      await tap(tester, '返回');
      expect(store.readDraft(key), '{损坏');
      await tap(tester, '丢弃草稿');
      store.writeDraft(key, '已被其他窗口修改');
      await tap(tester, '确认丢弃');
      expect(store.readDraft(key), '已被其他窗口修改');
      expect(find.textContaining('草稿已变化'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(tester, '新建实验');
      await tap(tester, '丢弃草稿');
      await tap(tester, '确认丢弃');
      expect(store.drafts, isEmpty);
      expect(store.records, isEmpty);
    },
  );

  testWidgets(
    'Malformed audio marker never removes an unrelated file; timer stays visible',
    (tester) async {
      final file = File(p.join(dir.path, 'private.m4a'))
        ..writeAsBytesSync([1, 2]);
      store.writeDraft('timer.missing', '{');
      store.writeDraft('audio.missing', jsonEncode({'file': 'private.m4a'}));
      await mount(tester);
      await tap(tester, '录音 · 原实验已移除');
      expect(find.text('试听'), findsNothing);
      await tap(tester, '放弃录音');
      await tap(tester, '返回');
      expect(store.readDraft('audio.missing'), isNotNull);
      await tap(tester, '放弃录音');
      await tap(tester, '放弃录音');
      expect(store.readDraft('audio.missing'), isNull);
      expect(file.readAsBytesSync(), [1, 2]);
      await tap(tester, '计时 · 原实验已移除');
      expect(find.text('计时草稿'), findsOneWidget);
      await tap(tester, '关闭');
      expect(store.readDraft('timer.missing'), '{');
    },
  );

  testWidgets(
    'Detached interrupted audio can be saved to a new experiment with its recording time',
    (tester) async {
      final start = DateTime.utc(2026, 3, 2, 1, 2, 3);
      final name = 'recording-${start.microsecondsSinceEpoch}.m4a';
      final file = File(p.join(dir.path, name))..writeAsBytesSync([3, 2, 1]);
      const key = 'audio.missing';
      store.writeDraft(
        key,
        jsonEncode({
          'file': name,
          'started': start.toIso8601String(),
          'seconds': 17,
        }),
      );
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      final context = tester.element(find.byType(Scaffold));
      late Future<void> pending;
      await tester.runAsync(() async {
        pending = openAudioDraft(context, store, key);
      });
      await tester.pumpAndSettle();
      expect(find.text('试听'), findsOneWidget);
      expect(find.text('恢复录音'), findsNothing);
      await tap(tester, '另存录音');
      // The audio flow runs outside fake time for its file operations.
      // Let the first dialog complete before looking for the destination form.
      await tester.runAsync(() => Future<void>.value());
      await tester.pumpAndSettle();
      expect(find.byType(TextFormField), findsNWidgets(2));
      await tester.enterText(find.byType(TextFormField).first, '复核');
      await tester.enterText(find.byType(TextFormField).last, 'Z');
      await tester.pumpAndSettle();
      await tap(tester, '确认保存');
      await tester.runAsync(() => pending);
      await tester.pumpAndSettle();
      final step = store.records.single.steps.single;
      expect(step.time.toUtc(), start);
      expect(step.fields['录音时长'], '00:17');
      expect(store.mediaFile(step.files.single).readAsBytesSync(), [3, 2, 1]);
      expect(store.readDraft(key), isNull);
      expect(file.existsSync(), isFalse);
    },
  );
}
