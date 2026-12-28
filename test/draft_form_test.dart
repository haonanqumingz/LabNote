import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/actions.dart';
import 'package:labnote/model.dart';

void main() {
  late Directory dir;
  late LabStore store;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('labnote_draft_');
    store = await LabStore.open(dir);
  });
  tearDown(() async {
    store.dispose();
    await dir.delete(recursive: true);
  });

  Future<void> mount(WidgetTester tester, {bool desktop = false}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = desktop
        ? const Size(900, 700)
        : const Size(320, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(
              children: [
                TextButton(
                  onPressed: () => editExperiment(context, store),
                  child: const Text('新建'),
                ),
                TextButton(
                  onPressed: () =>
                      editExperiment(context, store, record: store.current),
                  child: const Text('编辑基本信息'),
                ),
                TextButton(
                  onPressed: () => editStep(context, store),
                  child: const Text('新增'),
                ),
                TextButton(
                  onPressed: () => editStep(
                    context,
                    store,
                    step: store.current!.steps.first,
                  ),
                  child: const Text('修改第一步'),
                ),
                TextButton(
                  onPressed: () =>
                      editStep(context, store, step: store.current!.steps.last),
                  child: const Text('修改最后一步'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Finder field(String label) => find.byWidgetPredicate(
    (w) => w is TextField && w.decoration?.labelText == label,
    description: label,
  );
  Future<void> tap(WidgetTester t, String text) async {
    final finder = find.text(text).last;
    await t.ensureVisible(finder);
    await t.pumpAndSettle();
    await t.tap(finder);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  }

  Future<void> type(WidgetTester t, String label, String value) async {
    await t.ensureVisible(field(label));
    await t.enterText(field(label), value);
    await t.pumpAndSettle();
  }

  String read(WidgetTester t, String label) =>
      t.widget<TextField>(field(label)).controller!.text;
  Future<void> leave(WidgetTester t) async {
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  }

  Future<void> template(WidgetTester t, String name) async {
    final dropdown = find.byType(DropdownButtonFormField<String>);
    await t.ensureVisible(dropdown);
    await t.pumpAndSettle();
    await t.tap(dropdown);
    await t.pumpAndSettle();
    await tap(t, name);
  }

  testWidgets('New experiment survives a failed submission and a restart', (
    t,
  ) async {
    await mount(t);
    await tap(t, '新建');
    await type(t, '实验名称 *', '氧化层测量');
    await tap(t, '保存记录');
    expect(find.text('请填写实验名称和样品编号。'), findsOneWidget);
    await leave(t);
    expect(store.records, isEmpty);
    store.dispose();
    store = (await t.runAsync(() => LabStore.open(dir)))!;
    await tap(t, '新建');
    await tap(t, '继续填写');
    expect(read(t, '实验名称 *'), '氧化层测量');
    await type(t, '样品编号 *', 'SOI-03');
    await tap(t, '保存记录');
    expect(store.records.single.sample, 'SOI-03');
    expect(store.readDraft('experiment.new'), isNull);
    await tap(t, '新建');
    expect(read(t, '实验名称 *'), isEmpty);
  });

  testWidgets('Switching templates isolates parameters and observations', (
    t,
  ) async {
    await store.save(LabRecord(title: '光刻', sample: 'A'));
    await mount(t);
    await tap(t, '新增');
    await tap(t, '工艺模板');
    await template(t, '烘烤');
    await type(t, '温度 (℃)', '100');
    await type(t, '时间 (min)', '3');
    await type(t, '现场观察', '烘烤观察');
    await template(t, '清洗');
    expect(read(t, '温度 (℃)'), isEmpty);
    expect(read(t, '时间 (min)'), isEmpty);
    expect(read(t, '现场观察'), isEmpty);
    await type(t, '温度 (℃)', '22');
    await type(t, '现场观察', '清洗观察');
    await leave(t);
    await tap(t, '新增');
    await tap(t, '继续填写');
    expect(read(t, '温度 (℃)'), '22');
    await template(t, '烘烤');
    expect(read(t, '温度 (℃)'), '100');
    expect(read(t, '时间 (min)'), '3');
    expect(read(t, '现场观察'), '烘烤观察');
    await template(t, '清洗');
    await tap(t, '保存记录');
    final step = store.current!.steps.single;
    expect(step.kind, 'clean');
    expect(step.fields['时间 (min)'], isEmpty);
    expect(step.fields['温度 (℃)'], '22');
    expect(step.note, '清洗观察');
    expect(store.readDraft('step.${store.current!.id}.new'), isNull);
  });

  testWidgets('Desktop custom rows and notes are isolated by experiment', (
    t,
  ) async {
    final first = LabRecord(title: '甲', sample: 'A');
    await store.save(first);
    await mount(t, desktop: true);
    await tap(t, '新增');
    await tap(t, '工艺模板');
    await template(t, '＋ 自定义模板');
    await type(t, '模板名称', '薄膜测厚');
    await type(t, '参数与单位', '厚度 (nm)');
    await type(t, '本次实测值', '151');
    await leave(t);
    await store.save(LabRecord(title: '乙', sample: 'B'));
    await tap(t, '新增');
    expect(read(t, '现场观察'), isEmpty);
    await type(t, '现场观察', '边缘有残胶');
    await leave(t);
    expect(store.current!.steps, isEmpty);
    store.select(first.id);
    await tap(t, '新增');
    await tap(t, '继续填写');
    expect(read(t, '模板名称'), '薄膜测厚');
    expect(read(t, '参数与单位'), '厚度 (nm)');
    expect(read(t, '本次实测值'), '151');
    await tap(t, '保存记录');
    expect(store.current!.steps.single.fields['厚度 (nm)'], '151');
    store.select(store.records.firstWhere((r) => r.title == '乙').id);
    await tap(t, '新增');
    await tap(t, '继续填写');
    expect(read(t, '现场观察'), '边缘有残胶');
  });

  testWidgets(
    'A replaced custom template still exposes the old values for copying',
    (t) async {
      LabStep templateStep(String label) =>
          LabStep(title: '测厚', kind: 'custom:测厚', fields: {label: '1'});
      final definition = LabRecord(
        title: '模板来源',
        sample: 'A',
        steps: [templateStep('膜厚 (nm)')],
      );
      final experiment = LabRecord(title: '待测样品', sample: 'B');
      await store.save(definition);
      await store.save(experiment);
      await mount(t);
      await tap(t, '新增');
      await tap(t, '工艺模板');
      await template(t, '测厚');
      await type(t, '膜厚 (nm)', '125');
      await leave(t);
      await store.save(definition.edit(steps: [templateStep('膜厚 (μm)')]));
      store.select(experiment.id);
      await tap(t, '新增');
      expect(find.text('继续填写'), findsNothing);
      expect(find.textContaining('原模板已变更'), findsOneWidget);
      expect(
        t.widget<SelectableText>(find.byType(SelectableText)).data,
        contains('膜厚 (nm)　125'),
      );
    },
  );

  testWidgets('Editing metadata and steps never reapplies stale revisions', (
    t,
  ) async {
    final original = LabRecord(
      title: '原实验',
      sample: 'A',
      steps: [
        LabStep(title: '第一步'),
        LabStep(title: '第二步'),
      ],
    );
    await store.save(original);
    await mount(t);
    await tap(t, '编辑基本信息');
    await type(t, '实验名称 *', '修改中的名称');
    await leave(t);
    await tap(t, '修改第一步');
    await type(t, '现场观察', '手写随记');
    await leave(t);
    await tap(t, '修改最后一步');
    expect(read(t, '步骤名称'), '第二步');
    expect(read(t, '现场观察'), isEmpty);
    await leave(t);
    await tap(t, '修改第一步');
    await tap(t, '继续填写');
    expect(read(t, '现场观察'), '手写随记');
    await tap(t, '保存记录');
    await tap(t, '编辑基本信息');
    expect(find.text('继续填写'), findsNothing);
    expect(find.textContaining('原实验已更新'), findsOneWidget);
    await tap(t, '丢弃草稿');
    await tap(t, '确认丢弃');
    expect(read(t, '实验名称 *'), '原实验');
    expect(store.current!.steps.first.note, '手写随记');
    expect(store.readDraft('experiment.${original.id}'), isNull);
  });
}
