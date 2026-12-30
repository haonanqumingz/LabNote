import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/flow.dart';
import 'package:labnote/flow_catalog.dart';
import 'package:labnote/flow_editor.dart';
import 'package:labnote/model.dart';

void main() {
  test('内置器件与阶段每次分配新编号，两个光刻阶段的同名步骤分开', () {
    final plans = deviceTemplates();
    final stages = stageTemplates();
    expect(plans, hasLength(4));
    expect(stages, hasLength(15));
    final all = [
      ...stages,
      ...stageTemplates(),
      for (final p in [...plans, ...deviceTemplates()]) ...p.stages,
    ];
    final tasks = all.expand((s) => s.tasks);
    expect(all.map((s) => s.id).toSet(), hasLength(all.length));
    expect(tasks.map((t) => t.id).toSet(), hasLength(tasks.length));
    final mosfet = plans.singleWhere((p) => p.name.contains('MOSFET'));
    expect(
      mosfet.stages
          .where((s) => s.tasks.any((t) => t.name == '曝光'))
          .map((s) => s.name),
      ['栅极光刻', '源漏光刻'],
    );
  });

  late Directory root;
  late LabStore store;
  FlowPlan? result;
  setUp(() async {
    result = null;
    root = await Directory.systemTemp.createTemp('labnote-flow-editor-');
    store = await LabStore.open(root);
  });
  tearDown(() async {
    store.dispose();
    await root.delete(recursive: true);
  });

  Future<void> click(WidgetTester tester, Finder button) async {
    // Let the focused field finish scrolling to its caret before scrolling to a button.
    await tester.pumpAndSettle();
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  Future<void> start(
    WidgetTester tester, {
    FlowPlan? initial,
    Set<String> locked = const {},
    bool phone = false,
  }) async {
    if (phone) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 700);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
    }
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await editFlowPlan(
                  context,
                  store,
                  initial: initial,
                  locked: locked,
                );
              },
              child: const Text('进入'),
            ),
          ),
        ),
      ),
    );
    await click(tester, find.text('进入'));
  }

  testWidgets('窄屏选择器件，复制阶段并保留所有独立步骤', (tester) async {
    await start(tester, phone: true);
    await click(tester, find.text('从模板添加'));
    await click(tester, find.text('MOS 电容'));
    await click(tester, find.text('复制阶段'));
    await click(tester, find.text('保存方案'));
    expect(result!.name, 'MOS 电容');
    expect(result!.stages, hasLength(6));
    expect(result!.stages[1].name, '衬底准备（副本）');
    expect(
      result!.stages[1].tasks.first.id,
      isNot(result!.stages.first.tasks.first.id),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('桌面可以修改已执行步骤的计划名称和参数，保留编号和相对顺序', (tester) async {
    final stage = stageTemplates().first;
    await start(
      tester,
      initial: FlowPlan(name: '方案', stages: [stage]),
      locked: {stage.tasks.first.id},
    );
    final fields = find.byType(TextField);
    for (final i in [1, 2, 3]) {
      expect(tester.widget<TextField>(fields.at(i)).readOnly, isFalse);
    }
    await tester.enterText(fields.at(1), '修订模块');
    await tester.enterText(fields.at(2), '修订第一步');
    await tester.enterText(fields.at(3), '新计划参数');
    expect(find.byTooltip('删除阶段'), findsNothing);
    expect(find.byTooltip('删除步骤'), findsNWidgets(2));
    expect(
      tester
          .widget<IconButton>(
            find
                .byWidgetPredicate(
                  (w) => w is IconButton && w.tooltip == '步骤上移',
                )
                .first,
          )
          .onPressed,
      isNull,
    );
    await tester.enterText(fields.at(4), '调整清洗');
    await click(tester, find.byTooltip('步骤下移').first);
    await click(tester, find.text('保存方案'));
    expect(result!.stages.single.id, stage.id);
    expect(result!.stages.single.name, '修订模块');
    expect(stage.name, isNot('修订模块'));
    final saved = result!.stages.single.tasks;
    expect(saved.map((t) => t.id), [
      stage.tasks.first.id,
      stage.tasks.last.id,
      stage.tasks[1].id,
    ]);
    expect(saved.first.name, '修订第一步');
    expect(saved.first.hint, '新计划参数');
    expect(stage.tasks.first.name, isNot('修订第一步'));
    expect(saved.last.name, '调整清洗');
    expect(stage.tasks[1].name, '表面清洗');
  });

  testWidgets('窄屏自定义阶段，保存模板后再次添加，两次执行可分开编辑', (tester) async {
    await start(tester, phone: true);
    await click(tester, find.text('自定义阶段'));
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), '自定义方案');
    await tester.enterText(fields.at(1), '一次光刻');
    await tester.enterText(fields.at(2), '曝光');
    await tester.enterText(fields.at(3), '时间');
    await click(tester, find.text('存为阶段模板'));
    await click(tester, find.text('保存模板'));
    expect(store.flowTemplates.single.name, '一次光刻');
    await click(tester, find.text('从模板添加'));
    await click(tester, find.textContaining('我的模板'));
    await tester.enterText(fields.at(3), '第二次曝光时间');
    await click(tester, find.text('保存方案'));
    final saved = result!.stages;
    expect(saved, hasLength(2));
    expect(saved.first.tasks.single.id, isNot(saved.last.tasks.single.id));
    expect(saved.first.tasks.single.hint, '时间');
    expect(saved.last.tasks.single.hint, '第二次曝光时间');
    expect(store.flowTemplates.single.tasks.single.hint, '时间');
    expect(tester.takeException(), isNull);
  });

  testWidgets('组合模板可以增删重排，缺少步骤名称时保留草稿', (tester) async {
    await start(tester);
    await click(tester, find.text('从模板添加'));
    await click(tester, find.text('工艺阶段 · 15'));
    await click(tester, find.text('光刻 · 6 步'));
    await click(tester, find.text('从模板添加'));
    await click(tester, find.text('衬底准备 · 3 步'));
    await click(tester, find.byTooltip('阶段上移'));
    await click(tester, find.byTooltip('删除步骤').first);
    await click(tester, find.text('添加小步骤'));
    await click(tester, find.text('保存方案'));
    expect(result, isNull);
    expect(find.text('请填写阶段名称和各步骤名称'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.enterText(find.byType(TextField).at(6), '补充检查');
    await click(tester, find.text('保存方案'));
    final stages = result!.stages;
    expect(stages.map((s) => s.name), ['衬底准备', '光刻']);
    expect(stages.first.tasks.map((t) => t.name), ['表面清洗', '表面检查', '补充检查']);
  });

  testWidgets('返回可继续编辑，放弃修改不影响原方案', (tester) async {
    final initial = deviceTemplates().first;
    await start(tester, initial: initial);
    await click(tester, find.byTooltip('删除阶段'));
    await tester.pageBack();
    await tester.pumpAndSettle();
    await click(tester, find.text('继续编辑'));
    expect(find.textContaining('1　栅极制备'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await click(tester, find.text('放弃修改'));
    expect(find.text('进入'), findsOneWidget);
    expect(result, isNull);
    expect(initial.stages.first.name, '衬底准备');
  });
}
