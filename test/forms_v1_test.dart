import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/actions.dart';
import 'package:labnote/model.dart';

void main() {
  late Directory temp;
  late LabStore store;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('labnote_forms_');
    store = await LabStore.open(temp);
  });
  tearDown(() async {
    store.dispose();
    await temp.delete(recursive: true);
  });

  Future<void> mount(WidgetTester t, {bool desktop = false}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = desktop ? const Size(920, 700) : const Size(320, 640);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetViewInsets);
    await t.pumpWidget(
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
                  child: const Text('编辑'),
                ),
                TextButton(
                  onPressed: () =>
                      editExperiment(context, store, copyFrom: store.current),
                  child: const Text('相似'),
                ),
                TextButton(
                  onPressed: () => editStep(
                    context,
                    store,
                    step: store.current!.steps.single,
                  ),
                  child: const Text('修改步骤'),
                ),
                TextButton(
                  onPressed: () => openTemplates(context, store),
                  child: const Text('打开模板库'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Finder input(String label, [int index = 0]) => find
      .byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.labelText == label,
        description: label,
      )
      .at(index);
  String value(WidgetTester t, String label) =>
      t.widget<TextField>(input(label)).controller!.text;

  Future<void> type(
    WidgetTester t,
    String label,
    String text, [
    int index = 0,
  ]) async {
    final target = input(label, index);
    await t.ensureVisible(target);
    await t.enterText(target, text);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  }

  Future<void> tap(WidgetTester t, String text, {Finder? target}) async {
    final item = target ?? find.text(text).last;
    await t.ensureVisible(item);
    await t.pumpAndSettle();
    await t.tap(item);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  }

  Future<void> leave(WidgetTester t) async {
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
  }

  testWidgets('Multiple samples and notes survive a draft and metadata edits', (
    t,
  ) async {
    await mount(t);
    await tap(t, '新建');
    await type(t, '实验名称 *', '厚度测量');
    await type(t, '样品编号 *', 'A');
    await tap(t, '更多样品与批次');
    await type(t, '其他样品编号', ' A，B、C, B\nD\n  ,E 、 F');
    await type(t, '批次', 'B-1');
    await tap(t, '实验目的与结论');
    await type(t, '实验目的', '检查均匀性');
    await type(t, '实验结论', '边缘偏薄');
    await leave(t);
    await tap(t, '新建');
    await tap(t, '继续填写');
    expect(value(t, '批次'), 'B-1');
    expect(value(t, '实验结论'), '边缘偏薄');
    await tap(t, '开始实验');
    final record = store.records.single;
    expect(record.sample, 'A');
    expect(record.otherSamples, ['B', 'C', 'D', 'E', 'F']);
    expect(record.purpose, '检查均匀性');
    await tap(t, '编辑');
    await type(t, '样品编号 *', 'B');
    await type(t, '实验结论', '需要复查');
    await tap(t, '保存记录');
    expect(store.current!.samples, ['B', 'C', 'D', 'E', 'F']);
    expect(store.current!.conclusion, '需要复查');
    expect(store.historyFor(record.id).single.conclusion, '边缘偏薄');
  });

  testWidgets(
    'A similar experiment uses an independent draft and no old results',
    (t) async {
      final original = LabRecord(
        title: '沉积',
        sample: 'A',
        otherSamples: ['B'],
        project: '项目乙',
        purpose: '检查速率',
        material: 'Si',
        batch: 'B-1',
        conclusion: '完成',
        steps: [
          LabStep(title: '测定', fields: {'厚度': '55'}),
        ],
        created: DateTime(2020),
        done: true,
      );
      await store.save(original);
      await mount(t, desktop: true);
      await tap(t, '新建');
      await type(t, '实验名称 *', '另一份草稿');
      await leave(t);
      await tap(t, '相似');
      expect(value(t, '实验名称 *'), '沉积');
      expect(value(t, '样品编号 *'), isEmpty);
      expect(value(t, '实验目的'), '检查速率');
      expect(value(t, '实验结论'), isEmpty);
      await type(t, '样品编号 *', 'C');
      await leave(t);
      await tap(t, '相似');
      await tap(t, '继续填写');
      await tap(t, '开始实验');
      final copy = store.current!;
      expect(copy.id, isNot(original.id));
      expect(copy.samples, ['C']);
      expect(copy.batch, isEmpty);
      expect(copy.done, isFalse);
      expect(copy.allSteps, isEmpty);
      expect(copy.created.isAfter(original.created), isTrue);
      expect(copy.project, '项目乙');
      expect(copy.material, 'Si');
      expect(store.readDraft('experiment.new'), contains('另一份草稿'));
      expect(store.readDraft('experiment.copy.${original.id}'), isNull);
    },
  );

  testWidgets('Date and time can be corrected on an experiment and its step', (
    t,
  ) async {
    final before = DateTime(2022, 9, 18, 9, 11, 55);
    await store.save(
      LabRecord(
        title: '测量',
        sample: 'A',
        created: before,
        steps: [LabStep(title: '比对', time: before, note: '标定')],
      ),
    );
    await mount(t);
    await tap(t, '编辑');
    await tap(t, '实验时间');
    await tap(t, '13');
    await tap(t, 'OK');
    await tap(t, '', target: find.byIcon(Icons.keyboard_outlined));
    final timeFields = find.descendant(
      of: find.byType(TimePickerDialog),
      matching: find.byType(TextField),
    );
    await t.enterText(timeFields.first, '15');
    await t.enterText(timeFields.last, '08');
    await tap(t, 'OK');
    await leave(t);
    await tap(t, '编辑');
    await tap(t, '继续填写');
    expect(find.text('2022-09-13 15:08'), findsOneWidget);
    await tap(t, '保存记录');
    expect(store.current!.created, DateTime(2022, 9, 13, 15, 8));
    expect(store.current!.steps.single.time, before);
    await tap(t, '修改步骤');
    await tap(t, '步骤时间');
    await tap(t, '16');
    await tap(t, 'OK');
    await tap(t, 'OK');
    await tap(t, '保存记录');
    expect(store.current!.steps.single.time, DateTime(2022, 9, 16, 9, 11));
  });

  testWidgets('Template creation validates fields even without an experiment', (
    t,
  ) async {
    await mount(t);
    await tap(t, '打开模板库');
    await tap(t, '新建模板');
    await type(t, '模板名称', '清洗');
    await type(t, '参数与单位', '温度 (℃)');
    await tap(t, '保存模板');
    expect(find.text('请输入未使用的模板名称。'), findsOneWidget);
    await type(t, '模板名称', '测试温度');
    t.view.viewInsets = const FakeViewPadding(bottom: 260);
    await t.pumpAndSettle();
    await tap(t, '添加参数');
    await type(t, '参数与单位', '温度 (℃)', 1);
    await tap(t, '保存模板');
    expect(find.text('请填写不重复的参数名称。'), findsOneWidget);
    await tap(t, '', target: find.byTooltip('删除此行').first);
    await tap(t, '保存模板');
    t.view.resetViewInsets();
    await t.pumpAndSettle();
    expect(store.records, isEmpty);
    expect(store.customTemplates.values.single, ['测试温度', '温度 (℃)']);
    await tap(t, '测试温度');
    await type(t, '实验名称 *', '实验乙');
    await type(t, '样品编号 *', 'D');
    await tap(t, '开始实验');
    await type(t, '温度 (℃)', '26');
    await tap(t, '保存记录');
    expect(store.current!.steps.single.fields, {'温度 (℃)': '26'});
    expect(find.text('打开模板库'), findsOneWidget);
  });

  testWidgets(
    'A renamed template cannot silently receive an earlier measurement draft',
    (t) async {
      await store.save(LabRecord(title: '实验甲', sample: 'B'));
      await store.saveTemplate(null, '清洗工艺', ['时间 (s)']);
      final key = store.customTemplates.keys.single;
      await mount(t);
      await tap(t, '打开模板库');
      await tap(t, '清洗工艺');
      await type(t, '时间 (s)', '38');
      await leave(t);
      await store.saveTemplate(key, '浸泡工艺', ['时间 (s)']);
      await t.pumpAndSettle();
      await tap(t, '浸泡工艺');
      expect(find.text('继续填写'), findsNothing);
      expect(find.textContaining('原模板已变更'), findsOneWidget);
      expect(
        t.widget<SelectableText>(find.byType(SelectableText)).data,
        contains('清洗工艺 · 时间 (s)　38'),
      );
    },
  );

  testWidgets(
    'Deleting a template while it is in use preserves the local draft',
    (t) async {
      await store.save(LabRecord(title: '实验乙', sample: 'B'));
      await store.saveTemplate(null, '测量时间', ['时间 (s)']);
      final key = store.customTemplates.keys.single;
      await mount(t);
      await tap(t, '打开模板库');
      await tap(t, '测量时间');
      await type(t, '时间 (s)', '54');
      await store.removeTemplate(key);
      await t.pumpAndSettle();
      await tap(t, '保存记录');
      expect(store.current!.steps, isEmpty);
      expect(store.readDraft('step.${store.current!.id}.new'), contains('54'));
      expect(find.textContaining('原模板已变更'), findsOneWidget);
    },
  );

  testWidgets(
    'Template renaming and removal preserve historical observations',
    (t) async {
      await store.saveTemplate(null, '测厚', ['膜厚 (nm)']);
      final key = store.customTemplates.keys.single;
      await store.save(
        LabRecord(
          title: '实验甲',
          sample: 'B',
          steps: [
            LabStep(title: '测厚', kind: key, fields: {'膜厚 (nm)': '52'}),
          ],
        ),
      );
      await mount(t, desktop: true);
      await tap(t, '打开模板库');
      await tap(t, '', target: find.byTooltip('管理测厚'));
      await tap(t, '编辑模板');
      await type(t, '模板名称', '膜厚检测');
      await type(t, '参数与单位', '膜厚 (μm)');
      await tap(t, '保存模板');
      await tap(t, '膜厚检测');
      expect(value(t, '膜厚 (μm)'), isEmpty);
      await type(t, '膜厚 (μm)', '0.1');
      await tap(t, '保存记录');
      expect(store.current!.steps.last.fields, {'膜厚 (μm)': '0.1'});
      await tap(t, '打开模板库');
      await tap(t, '', target: find.byTooltip('管理膜厚检测'));
      await tap(t, '删除模板');
      await tap(t, '确认删除');
      expect(store.customTemplates, isEmpty);
      expect(store.current!.steps.first.fields, {'膜厚 (nm)': '52'});
      expect(store.current!.steps.last.title, '膜厚检测');
    },
  );
}
