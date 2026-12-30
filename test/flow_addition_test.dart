import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/flow.dart';
import 'package:labnote/flow_detail.dart';
import 'package:labnote/lab_platform.dart';
import 'package:labnote/model.dart';
import 'package:labnote/report.dart';
import 'package:labnote/sample_lineage.dart';

void main() {
  late LabStore store;
  late Directory dir;
  final a = LabSample(label: 'A'), b = LabSample(label: 'B');
  final task = FlowTask(name: '刻蚀');
  FlowWorkspace w() => FlowWorkspace(store, '芯片');
  SampleRoute r(LabSample sample) => w().route(sample.id);
  FlowEvent first(LabSample s) => r(s).current[task.id]!;
  SampleProfile profile(LabSample s) => SampleProfile(s, w().records, '');
  LabStep extra(String t, {LabSample? sample}) => LabStep(
    kind: 'process',
    title: '刻蚀',
    fields: {'刻蚀时间 (s)': t, '温度': '23', '剂量': '0.1 mg'},
    sampleIds: [(sample ?? a).id],
  );
  Future<void> add(String t) => w().supplement(a.id, first(a), extra(t));
  Map<String, String> totals(LabSample s) => r(s).summaryFor(first(s)).totals;
  setUp(() async {
    LabPlatform.debugOverride = LabPlatform.windows;
    dir = await Directory.systemTemp.createTemp('labnote-add-');
    store = await LabStore.open(dir);
    await w().create('');
    await w().addSamples(
      [a, b],
      plan: FlowPlan(
        name: '制备',
        stages: [
          FlowStage(name: '图形', tasks: [task]),
        ],
      ),
    );
    await w().append(a.id, [
      LabStep(
        kind: 'process',
        title: task.name,
        sampleIds: [a.id, b.id],
        fields: {'刻蚀时间 (s)': '60', '温度': '25', '剂量': '0.2 mg'},
      ),
    ], task: task);
  });
  tearDown(() async {
    store.dispose();
    LabPlatform.debugOverride = null;
    await dir.delete(recursive: true);
  });

  test('同批原工艺只在本片累加，单位与小数、删除恢复、导出和持久化', () async {
    final stale = first(a);
    await add('15');
    expect(totals(a), {'刻蚀时间 (s)': '75', '剂量': '0.3 mg'});
    expect(totals(b), isEmpty);
    expect(r(a).doneCount, 1);
    expect(r(a).active, hasLength(1));
    expect(first(a).step.fields['刻蚀时间 (s)'], '60');
    await expectLater(
      w().supplement(a.id, stale, extra('4')),
      throwsStateError,
    );
    await expectLater(add('3 min'), throwsFormatException);
    await w().supplement(a.id, first(a), extra('0.5'), sumFields: {'刻蚀时间 (s)'});
    final last = r(a).events.last;
    expect(r(a).canSupplement(last), isFalse);
    await store.setDeleted(w().book!, true, step: last.step);
    expect(totals(a)['刻蚀时间 (s)'], '75');
    await store.setDeleted(w().book!, false, step: last.step);
    store.dispose();
    store = await LabStore.open(dir);
    expect(totals(a), {'刻蚀时间 (s)': '75.5', '剂量': '0.3 mg'});
    final pa = profile(a);
    expect(pa.comparison.first.status, contains('含补做 2 次'));
    for (final ext in ['html', 'csv']) {
      final file = File('${dir.path}/compare.$ext');
      await writeComparisonReport(
        store,
        SampleComparison([pa, profile(b)]),
        file,
      );
      expect(await file.readAsString(), contains('75.5'));
      final single = File('${dir.path}/a.$ext');
      await writeSampleReport(store, pa, single);
      expect(await single.readAsString(), contains('累计刻蚀时间 (s)'));
    }
  });
  test('分片保留补做，返工与撤销按轮次隔离', () async {
    await add('15');
    final child = (await w().splitSample(a.id, [
      (label: 'A-1', location: ''),
      (label: 'A-2', location: ''),
    ])).first;
    expect(totals(child)['刻蚀时间 (s)'], '75');
    await w().supplement(child.id, first(child), extra('5', sample: child));
    expect(totals(child)['刻蚀时间 (s)'], '80');
    expect(totals(a)['刻蚀时间 (s)'], '75');
    Future<void> redo() => w().rework(
      child.id,
      first(child),
      '重做',
      selectedKeys: {first(child).key},
    );
    await redo();
    expect(profile(child).process, isEmpty);
    expect(r(child).events.every(r(child).historical), isTrue);
    await w().undo(child.id);
    expect(totals(child)['刻蚀时间 (s)'], '80');
    await redo();
    await w().append(child.id, [extra('30', sample: child)], task: task);
    await w().supplement(child.id, first(child), extra('1', sample: child));
    expect(totals(child)['刻蚀时间 (s)'], '31');
  });
  testWidgets('Windows 步骤菜单打开补做并预览累计值', (t) async {
    t.view.physicalSize = const Size(1280, 960);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: FlowDetail(store: store, project: '芯片', sampleId: a.id),
      ),
    );
    await t.pumpAndSettle();
    Future<void> tap(Finder f) async {
      await t.tap(f);
      await t.pumpAndSettle();
    }

    final menu = find.byKey(ValueKey(('sample-menu', task.id)));
    if (menu.evaluate().isEmpty) await tap(find.text('图形').last);
    await tap(menu);
    await tap(find.text('再做一次'));
    await tap(find.text('补做一次（累加）'));
    await t.enterText(find.byKey(const ValueKey('flow-preset:刻蚀时间 (s)')), '15');
    await t.pumpAndSettle();
    expect(find.text('累计 75'), findsOneWidget);
    await tap(find.text('保存补做'));
    expect(totals(a)['刻蚀时间 (s)'], '75');
    expect(find.text('补做'), findsOneWidget);
    expect(find.textContaining('2 次'), findsWidgets);
  });
}
