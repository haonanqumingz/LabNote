import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/flow.dart';
import 'package:labnote/lab_platform.dart';
import 'package:labnote/model.dart';
import 'package:labnote/report.dart';
import 'package:labnote/sample_lineage.dart';
import 'package:labnote/sample_process_view.dart';

void main() {
  late Directory root;
  late LabStore store;
  final a = LabSample(label: 'A'),
      b = LabSample(label: 'B'),
      c = LabSample(label: 'C');
  const metric = '阈值 (V)';
  final task = FlowTask(name: '电学检查');
  FlowWorkspace w() => FlowWorkspace(store, '器件');
  SampleRoute r(LabSample s) => w().route(s.id);
  SampleProfile p(LabSample s) => SampleProfile(s, w().records, '');
  Future<void> save(LabSample s, String value, String file) async {
    await w().append(s.id, [
      LabStep(
        title: task.name,
        kind: 'process',
        sampleIds: [s.id],
        files: [file],
        fields: {'温度': '25'},
        fileNotes: {file: '${s.label} 区域'},
      ),
      LabStep(
        title: '电学',
        kind: 'measurement',
        sampleIds: [s.id],
        reading: LabReading(
          metric: '阈值',
          method: '',
          point: '',
          repeat: 1,
          value: value,
          unit: 'V',
        ),
      ),
    ], task: task);
    await w().pinResult(s.id, r(s).events.last.key, metric, true);
  }

  setUp(() async {
    LabPlatform.debugOverride = LabPlatform.windows;
    root = await Directory.systemTemp.createTemp('labnote-results-');
    store = await LabStore.open(root);
    await w().addSamples(
      [a, b, c],
      plan: FlowPlan(
        name: '流程',
        stages: [
          FlowStage(name: '测试', tasks: [task]),
        ],
      ),
    );
  });
  tearDown(() async {
    store.dispose();
    LabPlatform.debugOverride = null;
    await root.delete(recursive: true);
  });
  test('图注、指标跨重启及分片保留，返工隐藏，按数值排序，报表转义', () async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawColor(const ui.Color(0xff225533), ui.BlendMode.src);
    final picture = recorder.endRecording(),
        image = await picture.toImage(12, 12);
    final bytes = (await image.toByteData(
      format: ui.ImageByteFormat.png,
    ))!.buffer.asUint8List();
    image.dispose();
    picture.dispose();
    final file = await store.importFile(
      await File('${root.path}/test.png').writeAsBytes(bytes),
    );
    await save(a, '2', file);
    await save(b, '10', file);
    await w().captionPhoto(r(a).events.first, file, '<中央> 50×');
    store.dispose();
    store = await LabStore.open(root);
    expect(r(a).keyResults, {metric: '2'});
    expect(p(a).keyResults, {metric: '2'});
    expect(p(b).process.first.step.fileNotes[file], 'B 区域');
    final sorted = sortByResult([p(c), p(a), p(b)], metric, descending: true);
    expect(sorted.map((p) => p.sample.label), ['B', 'A', 'C']);
    expect(
      sortByResult(
        sorted,
        metric,
        descending: false,
      ).map((p) => p.sample.label),
      ['A', 'B', 'C'],
    );
    final single = File('${root.path}/single.html');
    expect(
      await writeSampleReport(
        store,
        p(a),
        single,
        images: SampleImages.thumbnail,
      ),
      0,
    );
    expect(
      await single.readAsString(),
      contains('&lt;中央&gt; 50×</figcaption>'),
    );
    for (final ext in ['html', 'csv']) {
      final table = File('${root.path}/table.$ext');
      await writeComparisonReport(store, SampleComparison(sorted), table);
      expect(await table.readAsString(), contains('关键结果'));
    }
    final child = (await w().splitSample(a.id, [
      (label: 'A1', location: ''),
      (label: 'A2', location: ''),
    ])).first;
    expect(p(child).keyResults, {metric: '2'});
    expect(r(child).events.first.step.fileNotes[file], '<中央> 50×');
    await w().rework(a.id, r(a).current[task.id]!, '重做');
    expect(r(a).keyResults, isEmpty);
    expect(p(a).keyResults, isEmpty);
    expect(p(child).keyResults, {metric: '2'});
    await w().undo(a.id);
    expect(r(a).keyResults, {metric: '2'});
  });
  testWidgets('Windows 自动对齐的同一步并排查看图注并按指标排序', (t) async {
    final f = '${'a' * 64}.png';
    await save(a, '2', f);
    await save(b, '10', f);
    t.view.physicalSize = const Size(1280, 920);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final left = p(a), right = p(b);
    final widget = ProcessSummary(
      store: store,
      profile: left,
      profiles: [left, right],
      expanded: {},
    );
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => widget.compare(context),
              child: const Text('对比'),
            ),
          ),
        ),
      ),
    );
    Future<void> tap(Finder f) async {
      await t.tap(f);
      await t.pumpAndSettle();
    }

    await tap(find.text('对比'));
    await tap(find.byTooltip('按关键结果排序'));
    await tap(find.text('$metric · 降序'));
    expect(
      t.getTopLeft(find.text('B')).dx,
      lessThan(t.getTopLeft(find.text('A')).dx),
    );
    await tap(find.text('B 区域'));
    expect(find.text('并排看图 · 电学检查'), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsNWidgets(2));
    expect(find.text('1/1  A 区域'), findsOneWidget);
  });
}
