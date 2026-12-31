import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/flow.dart';
import 'package:labnote/flow_catalog.dart';
import 'package:labnote/flow_projects.dart';
import 'package:labnote/lab_platform.dart';
import 'package:labnote/model.dart';

void main() {
  late Directory root;
  late LabStore store;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('labnote-projects-');
    store = await LabStore.open(root);
  });
  tearDown(() async {
    store.dispose();
    await root.delete(recursive: true);
  });

  Future<void> showProjects(
    WidgetTester tester, {
    String? selected,
    bool mobile = false,
  }) async {
    LabPlatform.debugOverride = mobile
        ? LabPlatform.android
        : LabPlatform.windows;
    addTearDown(() => LabPlatform.debugOverride = null);
    tester.view.physicalSize = mobile
        ? const Size(360, 760)
        : const Size(1366, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: FlowProjects(store: store, initialProject: selected),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'phone creates project and multiple samples, rejects duplicates without writing partial results',
    (tester) async {
      store.importPreset(
        deviceTemplates().firstWhere((p) => p.name == 'MOS 电容'),
      );
      await showProjects(tester, mobile: true);
      expect(find.byTooltip('检查更新'), findsOneWidget);
      await tap(tester, find.text('新建项目'));
      await tester.enterText(find.byType(TextField).first, '混合沟道');
      await tester.enterText(find.byType(TextField).last, '比较不同衬底');
      await tap(tester, find.text('创建项目'));
      expect(find.text('比较不同衬底'), findsOneWidget);
      await tap(tester, find.text('添加第一批样品'));
      await tester.enterText(find.byType(TextField).first, 'S01、S01');
      await tap(tester, find.text('确认添加'));
      expect(find.textContaining('编号 S01 重复'), findsOneWidget);
      expect(FlowWorkspace(store, '混合沟道').samples, isEmpty);

      await tester.enterText(find.byType(TextField).first, 'S01、S02\nS03');
      await tester.enterText(find.byType(TextField).at(1), 'SiGe');
      await tap(tester, find.byType(DropdownButtonFormField<FlowPlan>));
      await tap(tester, find.text('Flow 库 · MOS 电容').last);
      await tap(tester, find.text('确认添加'));
      final w = FlowWorkspace(store, '混合沟道');
      expect(w.samples.map((s) => s.label), ['S01', 'S02', 'S03']);
      expect(
        w.samples.every(
          (s) => s.material == 'SiGe' && w.route(s.id).plan?.name == 'MOS 电容',
        ),
        isTrue,
      );
      expect(w.plans.single.name, 'MOS 电容');
      expect(find.textContaining('下一步 · 衬底准备'), findsWidgets);
      await tester.enterText(find.byType(TextField).first, '03');
      await tester.pumpAndSettle();
      expect(find.text('S03'), findsOneWidget);
      expect(find.text('S01'), findsNothing);
      await tap(tester, find.text('S03'));
      expect(find.text('S03  /  混合沟道'), findsOneWidget);
      expect(find.byTooltip('混合沟道  /  S03'), findsOneWidget);
      expect(find.text('添加模块'), findsOneWidget);
      expect(find.text('下一步'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'phone can edit an existing local plan and preselect it for the first batch',
    (tester) async {
      const project = '器件工艺';
      await FlowWorkspace(store, project).create('首批');
      await FlowWorkspace(
        store,
        project,
      ).savePlan(deviceTemplates().firstWhere((p) => p.name == 'MOS 电容'));
      await showProjects(tester, mobile: true);
      await tap(tester, find.byTooltip('管理项目 器件工艺'));
      await tap(tester, find.text('已有项目方案'));
      expect(find.text('MOS 电容'), findsOneWidget);
      await tap(tester, find.text('编辑方案'));
      await tester.enterText(find.byType(TextFormField).first, '电容第一版');
      await tap(tester, find.text('保存方案'));
      expect(FlowWorkspace(store, project).plans.single.name, '电容第一版');
      await tap(tester, find.byTooltip('管理项目 器件工艺'));
      await tap(tester, find.text('已有项目方案'));
      await tap(tester, find.text('添加样品'));
      await tester.enterText(find.byType(TextField).first, 'A01、A02');
      await tap(tester, find.text('确认添加'));
      expect(find.textContaining('下一步 · 衬底准备'), findsWidgets);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        store.dispose();
        store = await LabStore.open(root);
      });
      final saved = FlowWorkspace(store, project);
      expect(saved.samples.length, 2);
      for (final s in saved.samples) {
        expect(saved.route(s.id).plan?.name, '电容第一版');
        expect(
          saved.route(s.id).plan?.tasks.length,
          saved.plans.single.tasks.length,
        );
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'desktop batch plan selection leaves existing sample plan intact and groups preserve purpose and conclusion',
    (tester) async {
      const name = '光刻对比';
      FlowWorkspace current() => FlowWorkspace(store, name);
      final samples = [
        LabSample(label: 'T01'),
        LabSample(label: 'T02'),
        LabSample(label: 'T03'),
      ];
      await current().addSamples([
        samples.first,
      ], plan: deviceTemplates().first);
      await current().addSamples(samples.skip(1).toList());
      await showProjects(tester, selected: name);
      expect(find.text('检查更新'), findsOneWidget);
      await tap(tester, find.byTooltip('管理项目 光刻对比'));
      await tap(tester, find.text('已有项目方案'));
      await tap(tester, find.text('应用到样品'));
      expect(find.widgetWithText(CheckboxListTile, 'T01'), findsNothing);
      await tap(tester, find.text('全选'));
      await tap(tester, find.text('确认应用'));
      expect(
        samples.every(
          (s) =>
              current().route(s.id).plan?.name == deviceTemplates().first.name,
        ),
        isTrue,
      );

      expect(find.text('实验分组'), findsNothing);
      await tester.pumpWidget(
        MaterialApp(
          home: FlowProjects(
            key: const ValueKey('compare'),
            store: store,
            initialProject: name,
            view: ProjectView.comparison,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('已保存的对比'), findsOneWidget);
      await tap(tester, find.text('记录结论'));
      await tester.enterText(find.byType(TextFormField).at(0), '温度对照');
      await tester.enterText(find.byType(TextFormField).at(1), '对比接触电阻');
      await tester.enterText(find.byType(TextFormField).at(2), '需要复测');
      await tap(tester, find.text('T01'));
      await tap(tester, find.text('T03'));
      await tap(tester, find.text('保存对比'));
      expect(find.text('温度对照'), findsOneWidget);
      final group = store.records.singleWhere(
        (r) => r.title.startsWith('实验分组'),
      );
      expect(group.purpose, '对比接触电阻');
      expect(group.conclusion, '需要复测');
      expect(group.participants.map((s) => s.id), [
        samples.first.id,
        samples.last.id,
      ]);
      expect(current().samples.length, 3);
      expect(current().route(samples.first.id).doneCount, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('空白样品直接套用 Flow 库流程，保留同项目已分配的工艺', (t) async {
    final first = LabSample(label: 'A'), second = LabSample(label: 'B');
    const project = '器件';
    FlowWorkspace workspace() => FlowWorkspace(store, project);
    final original = deviceTemplates().first;
    final imported = deviceTemplates().last;
    store.importPreset(imported);
    await workspace().addSamples([first], plan: original);
    await workspace().addSamples([second]);
    await showProjects(t, selected: project);
    await tap(t, find.text('从 Flow 库套用'));
    await tap(t, find.text(imported.name));
    expect(find.widgetWithText(CheckboxListTile, 'A'), findsNothing);
    await tap(t, find.widgetWithText(CheckboxListTile, 'B'));
    await tap(t, find.text('确认应用'));
    expect(workspace().route(first.id).plan?.name, original.name);
    expect(workspace().route(second.id).plan?.name, imported.name);
    expect(workspace().route(second.id).plan?.sourceFlowId, isNotNull);
    expect(find.text('从 Flow 库套用'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('Windows 自由滑动区分空列和待做列，添加和移除样品后分栏对应', (t) async {
    final a = LabSample(label: 'A01'),
        b = LabSample(label: 'B01'),
        c = LabSample(label: 'C01');
    await FlowWorkspace(
      store,
      '甲',
    ).addSamples([a], plan: deviceTemplates().first);
    await FlowWorkspace(store, '乙').addSamples([b, c]);
    await showProjects(t, selected: '甲');
    await tap(t, find.text('样品对比').first);
    await tap(t, find.text('开始对比'));
    await tap(t, find.text('自由滑动'));
    final empty = find.text('暂无工艺计划或记录');
    final dividers = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(VerticalDivider),
    );
    expect(empty, findsOneWidget);
    expect(dividers, findsOneWidget);
    expect(t.getCenter(empty).dx, greaterThan(t.getCenter(dividers).dx));
    final first = find.byKey(ValueKey(('free', a.id)));
    await t.drag(first, const Offset(0, -240));
    await t.pumpAndSettle();
    final scroller = find.descendant(
      of: first,
      matching: find.byType(Scrollable),
    );
    final offset = t.state<ScrollableState>(scroller).position.pixels;
    expect(offset, greaterThan(0));
    await tap(
      t,
      find.descendant(of: find.byType(Dialog), matching: find.text('添加样品')),
    );
    await tap(t, find.byType(CheckboxListTile));
    await tap(t, find.text('添加（1）'));
    expect(empty, findsNWidgets(2));
    expect(dividers, findsNWidgets(2));
    expect(t.state<ScrollableState>(scroller).position.pixels, offset);
    await tap(t, find.byTooltip('从对比中移除 A01'));
    expect(empty, findsNWidgets(2));
    expect(dividers, findsOneWidget);
    await tap(t, find.text('自动对齐'));
    expect(empty, findsNothing);
    expect(find.text('所选样品暂无工艺计划或记录。'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'mobile card progress reflects completed tasks only and direct comparison works across projects',
    (tester) async {
      final s = LabSample(label: 'S01');
      final b = LabSample(label: 'S02');
      final plan = deviceTemplates().first;
      await FlowWorkspace(store, '甲').addSamples([s], plan: plan);
      await FlowWorkspace(store, '乙').addSamples([b], plan: plan);
      final first = plan.tasks.first;
      await FlowWorkspace(store, '甲').append(s.id, [
        LabStep(title: first.name, kind: 'process', sampleIds: [s.id]),
      ], task: first);
      await FlowWorkspace(store, '甲').append(s.id, [
        LabStep(title: '等设备', kind: 'note', sampleIds: [s.id]),
      ]);
      await showProjects(tester, selected: '甲', mobile: true);
      expect(find.textContaining('步骤 1/'), findsOneWidget);
      expect(find.textContaining(plan.tasks[1].name), findsOneWidget);
      await tap(tester, find.byTooltip('样品对比'));
      expect(find.textContaining('S02 · 乙'), findsWidgets);
      await tap(tester, find.text('开始对比'));
      expect(find.text('样品工艺对比'), findsOneWidget);
      expect(find.text('S02'), findsOneWidget);
      final original = store.current!.id;
      await tap(tester, find.byTooltip('保存对比结论'));
      await tester.enterText(find.byType(TextField).first, '对比组');
      await tester.enterText(find.byType(TextField).last, '保留两片复查');
      await tap(tester, find.text('保存对比'));
      final group = store.records.singleWhere(isComparisonGroup);
      expect(group.conclusion, '保留两片复查');
      expect(group.participants.map((p) => p.id), [s.id, b.id]);
      expect(store.current!.id, original);
      expect(FlowWorkspace(store, '甲').samples.single.id, s.id);
      expect(FlowWorkspace(store, '乙').samples.single.label, 'S02');
      expect(FlowWorkspace(store, '甲').route(s.id).doneCount, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'legacy samples are project scoped but comparison spans projects; paused samples leave active list',
    (tester) async {
      final first = LabSample(label: 'A01'), second = LabSample(label: 'B01');
      for (final (project, sample) in [('一号项目', first), ('二号项目', second)]) {
        await store.save(
          LabRecord(
            title: '光刻',
            project: project,
            participants: [sample],
            steps: [
              LabStep(title: '曝光', sampleIds: [sample.id]),
            ],
          ),
        );
      }
      await showProjects(tester, selected: '一号项目');
      expect(find.text('A01'), findsOneWidget);
      expect(find.text('B01'), findsNothing);
      await tap(tester, find.text('展开工艺'));
      expect(find.text('曝光'), findsOneWidget);
      await tap(tester, find.text('对比样品'));
      expect(find.text('样品工艺对比'), findsOneWidget);
      expect(find.textContaining('二号项目'), findsWidgets);
      Navigator.of(tester.element(find.text('样品工艺对比'))).pop();
      await tester.pumpAndSettle();
      await tap(tester, find.byTooltip('精简列表'));
      expect(find.byTooltip('卡片'), findsOneWidget);
      await tap(tester, find.byTooltip('更改 A01 的状态'));
      await tap(tester, find.text('暂停').last);
      expect(find.text('A01'), findsNothing);
      expect(FlowWorkspace(store, '一号项目').route(first.id).status, '暂停');
      await tap(tester, find.text('暂停 · 1'));
      expect(find.text('A01'), findsOneWidget);
      await tap(tester, find.text('一号项目').first);
      await tap(tester, find.text('二号项目').last);
      expect(find.text('A01'), findsNothing);
      await tap(tester, find.text('进行中 · 1'));
      expect(find.text('B01'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
