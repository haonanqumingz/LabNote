import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/flow.dart';
import 'package:labnote/flow_detail.dart';
import 'package:labnote/lab_platform.dart';
import 'package:labnote/model.dart';
import 'package:labnote/report.dart';
import 'package:labnote/sample_lineage.dart';
import 'navigation.dart';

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
  for (final platform in [LabPlatform.windows, LabPlatform.android]) {
    testWidgets('${platform.label} 返工前后分别追加补做，主记录独立编辑，累计不跨轮', (t) async {
      LabPlatform.debugOverride = platform;
      t.view.physicalSize = platform.desktop
          ? const Size(1280, 960)
          : const Size(340, 760);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await add('15');
      final original = first(a);
      final oldAddition = r(a).events.last;
      await w().rework(a.id, original, '图形不清');
      await w().append(a.id, [extra('30')], task: task);
      await add('5');
      await add('2');
      final additions = r(a).sheet.supplements[first(a).key]!;
      await t.pumpWidget(
        MaterialApp(
          home: FlowDetail(store: store, project: '芯片', sampleId: a.id),
        ),
      );
      await t.pumpAndSettle();
      Finder row(FlowEvent e) => find.byKey(ValueKey(('supplement', e.key)));
      final base = find.byKey(ValueKey(('record-task', task.id)));
      final order = [
        find.textContaining('异常 · 第 1 轮返工前'),
        row(oldAddition),
        base,
        row(additions.first),
        row(additions.last),
        find.text('添加步骤'),
      ];
      for (var i = 1; i < order.length; i++) {
        expect(
          t.getTopLeft(order[i]).dy,
          greaterThan(t.getTopLeft(order[i - 1]).dy),
        );
      }
      expect(find.text('2 次'), findsOneWidget);
      expect(find.textContaining('第 2 次补做'), findsOneWidget);
      expect(find.textContaining('累计 37'), findsOneWidget);
      expect(find.textContaining('累计 75'), findsOneWidget);
      expect(r(a).doneCount, 1);
      final field = find.byKey(const ValueKey('flow-preset:刻蚀时间 (s)'));
      String value() => t
          .widget<EditableText>(
            find.descendant(of: field, matching: find.byType(EditableText)),
          )
          .controller
          .text;
      await pressNav(t, base);
      expect(value(), '30');
      await pressNav(t, row(additions.first));
      expect(value(), '5');
      await t.enterText(field, '6');
      await t.pump(const Duration(milliseconds: 550));
      await t.pumpAndSettle();
      expect(totals(a)['刻蚀时间 (s)'], '38');
      expect(first(a).step.fields['刻蚀时间 (s)'], '30');
      expect(r(a).byKey[oldAddition.key]!.step.fields['刻蚀时间 (s)'], '15');
      await pressNav(t, row(additions.last));
      expect(value(), '2');
      await pressNav(t, find.text('已复查，确认恢复正常'));
      expect(find.text('已恢复'), findsOneWidget);
      expect(find.text('待复查'), findsNothing);
      expect(t.takeException(), isNull);
    });
  }
  testWidgets('返工前后续步骤的补做随对应历史折叠，撤销后回到该步下方', (t) async {
    final stage = r(a).plan!.stages.single;
    final later = FlowTask(name: '检查');
    await w().insertTask(a.id, stage.id, 1, later);
    LabStep check() =>
        LabStep(title: later.name, kind: 'process', sampleIds: [a.id]);
    await w().append(a.id, [check()], task: later);
    final addition = check();
    await w().supplement(a.id, r(a).current[later.id]!, addition);
    final root = first(a);
    await w().rework(a.id, root, '重新刻蚀');
    expect(r(a).sheet.activeTaskFor(addition.id), isNull);
    await t.pumpWidget(
      MaterialApp(
        home: FlowDetail(store: store, project: '芯片', sampleId: a.id),
      ),
    );
    await t.pumpAndSettle();
    final row = find.byKey(ValueKey(('supplement', addition.id)));
    final fold = find.byKey(ValueKey(('fold-round', root.key)));
    expect(row, findsNothing);
    await pressNav(t, fold);
    expect(row, findsOneWidget);
    expect(find.textContaining('1.2　检查 · 第 1 次补做'), findsOneWidget);
    await pressNav(t, fold);
    expect(row, findsNothing);
    await w().undo(a.id);
    await t.pumpAndSettle();
    expect(r(a).sheet.activeTaskFor(addition.id), later.id);
    expect(row, findsOneWidget);
    expect(
      t.getTopLeft(row).dy,
      greaterThan(t.getTopLeft(find.text('1.2　检查')).dy),
    );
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
    expect(find.textContaining('第 1 次补做'), findsOneWidget);
    expect(find.textContaining('累计 75'), findsOneWidget);
    expect(find.byKey(ValueKey(('attempts', task.id))), findsNothing);
  });
}
