import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/flow.dart';
import 'package:labnote/flow_detail.dart';
import 'package:labnote/lab_platform.dart';
import 'package:labnote/model.dart';
import 'package:labnote/backup.dart';
import 'package:labnote/sample_lineage.dart';
import 'package:labnote/report.dart';
import 'navigation.dart';

void main() {
  late LabStore store;
  late Directory dir;
  late LabSample a, b;
  FlowWorkspace w() => FlowWorkspace(store, '器件');
  SampleRoute route() => w().route(a.id);
  SampleTemplates preview() => SampleTemplates(store, route());
  setUp(() async {
    LabPlatform.debugOverride = LabPlatform.windows;
    dir = await Directory.systemTemp.createTemp('labnote-explore-');
    store = await LabStore.open(Directory('${dir.path}/book'));
    a = LabSample(label: 'S01');
    b = LabSample(label: 'S02');
    await w().addSamples([a, b]);
  });
  tearDown(() async {
    LabPlatform.debugOverride = null;
    store.dispose();
    await dir.delete(recursive: true);
  });

  Future<void> mount(WidgetTester t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1200, 720);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: FlowDetail(store: store, project: '器件', sampleId: a.id),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> add(String title, {String? value}) async {
    final task = FlowTask(
      name: title,
      equipment: '设备甲',
      params: const [FlowParam('时长', '40', 's')],
    );
    await w().explore(
      task,
      {a.id},
      [
        if (value != null)
          LabStep(
            title: title,
            sampleIds: [a.id],
            kind: 'process',
            note: '现场观察',
            fields: {'设备': '设备乙', '时长 (s)': value},
          ),
      ],
    );
  }

  test('先做再规划，整条回存优先记录值，覆盖只更新原 Flow，备份可恢复', () async {
    await add('清洗', value: '30');
    await add('匀胶', value: '45');
    await add('观察');
    expect(route().doneCount, 2);
    expect(w().route(b.id).plan, isNull);
    final data = preview();
    final flow = data.save(FlowKind.flow, '探索版', data.rows);
    final plan = store.libraryPlan(flow);
    expect(plan.tasks.map((t) => t.params.single.value), ['30', '45', '40']);
    expect(plan.tasks.map((t) => t.equipment), ['设备乙', '设备乙', '设备甲']);
    expect(plan.tasks.every((t) => !t.summary.contains('现场观察')), isTrue);
    expect(plan.sourceFlowId, flow.id);
    expect(() => data.save(FlowKind.flow, '旧预览', data.rows), throwsStateError);
    await w().apply(plan, {b.id});
    await w().customize(
      b.id,
      FlowPlan(
        name: plan.name,
        stages: [
          ...plan.stages,
          FlowStage(
            name: '量测',
            tasks: [FlowTask(name: '复检')],
          ),
        ],
      ),
    );
    final before = w().route(b.id).plan!.toJson();
    final update = SampleTemplates(store, w().route(b.id));
    expect(update.original!.id, flow.id);
    final newer = update.save(
      FlowKind.flow,
      flow.name,
      update.rows,
      replace: flow,
    );
    expect(newer.id, flow.id);
    expect(newer.ancestors, contains(flow.revision));
    expect(store.libraryPlan(newer).tasks.last.name, '复检');
    expect(w().route(b.id).plan!.toJson(), before);
    expect(w().plans.single.tasks.length, 3);
    final backup = await createBackup(store, dir);
    final copy = await LabStore.open(Directory('${dir.path}/other'));
    try {
      await restoreBackup(copy, backup);
      final restored = FlowWorkspace(copy, '器件').route(b.id);
      expect(restored.plan!.toJson(), before);
      expect(copy.libraryPlan(copy.libraryItem(flow.id)!).tasks, hasLength(4));
    } finally {
      copy.dispose();
    }
  });

  test('排除异常和返工旧值，保留同名步骤、方案外工艺，回存失败不写半份模板', () async {
    for (final n in ['1', '2', '3', '4']) {
      await add('清洗', value: n);
    }
    await w().rework(a.id, route().events.last, '返工');
    await w().flag(a.id, route().events.first, true);
    await w().append(a.id, [
      LabStep(
        kind: 'process',
        title: '清洗',
        sampleIds: [a.id],
        fields: {'时长 (s)': '8'},
      ),
    ], task: route().next!);
    await w().append(a.id, [
      LabStep(kind: 'process', title: '旧版自由工艺', sampleIds: [a.id]),
    ]);
    await w().append(a.id, [
      LabStep(kind: 'note', title: '仅观察', sampleIds: [a.id]),
    ]);
    final data = preview();
    expect(data.rows.map((r) => r.name), ['清洗', '清洗', '清洗', '旧版自由工艺']);
    expect(data.rows.take(3).map((r) => r.params.single.value), [
      '2',
      '3',
      '8',
    ]);
    expect(
      () => data.save(FlowKind.module, '失误', [data.rows.first, data.rows.last]),
      throwsFormatException,
    );
    expect(store.library(FlowKind.step), isEmpty);
    final module = data.save(
      FlowKind.module,
      '重复清洗',
      data.rows.take(3).toList(),
    );
    expect(store.libraryPlan(module).tasks.map((t) => t.params.single.value), [
      '2',
      '3',
      '8',
    ]);
  });

  test('整段删除遇到草稿不会部分写入，移除返工步骤后旧记录不会重新计入进度', () async {
    final stage = FlowStage(
      name: '光刻',
      tasks: [
        FlowTask(
          name: '匀胶',
          recipeName: '配方 A',
          params: const [FlowParam('时间', '40', 's')],
        ),
        FlowTask(name: '前烘'),
        FlowTask(name: '检查'),
      ],
    );
    final plan = FlowPlan(name: '原始方案', stages: [stage]);
    await w().apply(plan, {a.id, b.id});
    for (final t in stage.tasks.take(2)) {
      await w().append(a.id, [
        LabStep(
          kind: 'process',
          title: t.name,
          sampleIds: [a.id, b.id],
          fields: t.preset,
        ),
      ], task: t);
    }
    await w().rework(a.id, route().events.first, '膜厚不均');
    final draft = flowDraftKey('器件', a.id, stage.tasks.last.id);
    store.writeDraft(draft, '草稿内容');
    final before = route().state.toJson();
    await expectLater(
      w().removeFromPlan(a.id, stage.id),
      throwsFormatException,
    );
    expect(route().state.toJson(), before);
    expect(store.readDraft(draft), '草稿内容');
    store.writeDraft(draft, null);
    await w().removeFromPlan(a.id, stage.id, taskId: stage.tasks.first.id);
    expect(route().next!.id, stage.tasks[1].id);
    expect(route().pendingRework, {stage.tasks[1].id});
    expect(route().rounds.single.reason, '膜厚不均');
    final legacy = route().state.toJson()..remove('roundHistory');
    expect(FlowState.fromJson(legacy).rounds.single.keys, [
      route().events[1].key,
    ]);
    expect(
      FlowState.fromJson(route().state.toJson()).rounds.single.keys,
      hasLength(2),
    );
    expect(route().events.first.link.recipe!.name, '配方 A');
    expect(route().events.first.link.removed, isTrue);
    expect(route().canUndo, isFalse);
    expect(w().route(b.id).doneCount, 2);
    expect(w().route(b.id).plan!.toJson(), plan.toJson());
    expect(w().plans.single.toJson(), plan.toJson());
    final t = route().next!;
    await w().append(a.id, [
      LabStep(
        kind: 'process',
        title: t.name,
        sampleIds: [a.id],
        fields: {'温度': '105'},
      ),
    ], task: t);
    await w().removeFromPlan(a.id, stage.id);
    expect(route().plan, isNull);
    expect(route().active, isEmpty);
    expect(route().locked, isEmpty);
    expect(route().pendingRework, isEmpty);
    expect(route().state.toJson()['rounds'], isEmpty);
    expect(route().state.rounds.single.keys, hasLength(2));
    expect(
      route().events[1].link.attemptGroup,
      route().events[2].link.attemptGroup,
    );
    expect(preview().rows, isEmpty);
    expect(SampleProfile(a, w().records, '').process, isEmpty);
    final profile = SampleProfile(a, w().records, '', full: true);
    expect(profile.process, hasLength(3));
    final file = File('${dir.path}/full.csv');
    await writeSampleReport(store, profile, file);
    final csv = await file.readAsString();
    for (final name in ['配方 A', '膜厚不均', '105', '已从计划移除']) {
      expect(csv, contains(name));
    }
    await w().apply(plan, {a.id});
    expect(route().doneCount, 0);
    expect(route().next!.id, stage.tasks.first.id);
    expect(route().pendingRework, isEmpty);
    final backup = await createBackup(store, dir);
    final copy = await LabStore.open(Directory('${dir.path}/restored'));
    try {
      await restoreBackup(copy, backup);
      final restored = FlowWorkspace(copy, '器件').route(a.id);
      expect(restored.state.toJson(), route().state.toJson());
      expect(restored.events, hasLength(3));
      expect(restored.doneCount, 0);
    } finally {
      copy.dispose();
    }
  });

  testWidgets('Windows 直接编辑、删除未选中的配方，删除最后一个配方保留 Step', (t) async {
    final step = FlowTask(
      name: '匀胶',
      recipeIndex: 1,
      recipes: [
        TaskRecipe(name: '配方甲', equipment: '设备甲'),
        TaskRecipe(name: '配方乙', equipment: '设备乙'),
      ],
    );
    await w().explore(step, {a.id, b.id}, []);
    await mount(t);
    FlowTask current() => route().plan!.tasks.single;
    Future<void> menu(int i) =>
        pressNav(t, find.byKey(ValueKey(('recipe-menu', step.id, i))));
    Future<void> tap(String label) => pressNav(t, find.text(label).last);
    await tap('1.1　匀胶');
    await tap('换配方 / 对比');
    await menu(0);
    await tap('编辑配方');
    await t.enterText(find.byType(TextFormField).first, '配方甲修改');
    await t.enterText(find.byType(TextFormField).at(1), '新的机台');
    await tap('应用到步骤');
    expect(current().recipes.first.name, '配方甲修改');
    expect(current().recipes.first.equipment, '新的机台');
    expect(current().recipeName, '配方乙');
    await menu(0);
    await tap('删除配方');
    await tap('取消');
    expect(current().recipes, hasLength(2));
    for (var remaining = 1; remaining >= 0; remaining--) {
      await menu(0);
      await tap('删除配方');
      await tap('确认删除配方');
      expect(current().recipes, hasLength(remaining));
      if (remaining == 1) expect(current().equipment, '设备乙');
    }
    expect(current().preset, isEmpty);
    expect(current().id, step.id);
    expect(route().doneCount, 0);
    expect(w().route(b.id).plan!.tasks.single.toJson(), step.toJson());
    await pressNav(t, find.byKey(ValueKey(('finish-task', step.id))));
    await pressNav(t, find.byKey(ValueKey(('sample-menu', step.id))));
    await tap('删除');
    await tap('确认删除 步骤');
    expect(route().plan, isNull);
    expect(route().events.single.step.title, '匀胶');
    expect(route().events.single.link.removed, isTrue);
    expect(t.takeException(), isNull);
  });

  testWidgets('Windows 本片菜单可删除含已完成步骤的整个 Module，时间线保留实测', (t) async {
    await add('匀胶', value: '35');
    await add('前烘');
    await mount(t);
    final module = route().plan!.stages.single;
    final original = route().events.single.step.toJson();
    Future<void> menu() =>
        pressNav(t, find.byKey(ValueKey(('sample-menu', module.id))));
    await menu();
    expect(find.text('删除模块'), findsOneWidget);
    await pressNav(t, find.text('删除模块'));
    await pressNav(t, find.text('取消'));
    expect(route().plan!.tasks, hasLength(2));
    await menu();
    await pressNav(t, find.text('删除模块'));
    await pressNav(t, find.text('确认删除 模块'));
    expect(route().plan, isNull);
    expect(route().doneCount, 0);
    expect(route().events.single.step.toJson(), original);
    await pressNav(t, find.text('更多'));
    await pressNav(t, find.text('按时间'));
    expect(find.textContaining('已从计划移除'), findsWidgets);
    expect(find.textContaining('35'), findsWidgets);
    expect(t.takeException(), isNull);
  });

  testWidgets('Windows 调整待做顺序并移除最后一步，草稿和实测受保护', (t) async {
    await add('观察');
    await add('复查');
    await mount(t);
    final first = route().plan!.tasks.first.id;
    final second = route().plan!.tasks.last.id;
    Future<void> tap(String s) => pressNav(t, find.text(s).last);
    Future<void> menu(String id) =>
        pressNav(t, find.byKey(ValueKey(('sample-menu', id))));
    await tap('调整步骤顺序');
    await pressNav(t, find.byTooltip('上移 复查'));
    await tap('保存顺序');
    expect(route().plan!.tasks.map((t) => t.id), [second, first]);
    await menu(first);
    await tap('删除');
    await tap('确认删除 步骤');
    expect(route().next?.id, second);
    final key = flowDraftKey('器件', a.id, second);
    store.writeDraft(key, '{}');
    await expectLater(w().removePending(a.id, second), throwsFormatException);
    expect(route().next?.id, second);
    store.writeDraft(key, null);
    await menu(second);
    await tap('删除');
    await tap('确认删除 步骤');
    expect(route().plan, isNull);
    expect(route().events, isEmpty);
    await t.pumpWidget(const SizedBox.shrink());
    await t.runAsync(() => add('已实测', value: '55'));
    await expectLater(
      w().removePending(a.id, route().plan!.tasks.single.id),
      throwsStateError,
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('Windows 空白样品录入、续写参数草稿、待做及从履历另存单步', (t) async {
    await mount(t);
    Future<void> tap(String s) => pressNav(t, find.text(s).last);
    Future<void> fill(String k, String v) async {
      final f = find.byKey(ValueKey('flow-$k'));
      await t.ensureVisible(f);
      await t.pumpAndSettle();
      await t.enterText(f, v);
      await t.pumpAndSettle();
    }

    await tap('添加模块');
    await t.enterText(find.byType(TextField).first, '光刻');
    await tap('确认添加');
    expect(route().sheet.modules.single.tasks, isEmpty);
    expect(route().plan, isNull);
    await tap('添加步骤');
    await t.enterText(find.byType(TextField).first, '匀胶');
    await tap('确认添加');
    await tap('1.1　匀胶');
    await tap('选择或添加配方');
    await tap('本片新建 配方');
    await t.enterText(find.byType(TextFormField).first, '匀胶参数');
    await t.enterText(find.byType(TextFormField).at(1), '匀胶机 #1');
    for (final row in [
      ['主转速', '4000', 'rpm'],
      ['时间', '40', 's'],
    ]) {
      await tap('添加参数');
      for (var i = 0; i < 3; i++) {
        final f = find
            .byType(TextFormField)
            .at(2 + (row.first == '主转速' ? 0 : 3) + i);
        await t.ensureVisible(f);
        await t.enterText(f, row[i]);
      }
    }
    await tap('应用到步骤');
    await tap('添加到本步');
    await fill('preset:主转速 (rpm)', '4000');
    await tap('1.1　匀胶');
    await tap('1.1　匀胶');
    expect(find.text('4000'), findsOneWidget);
    expect(find.text('40'), findsOneWidget);
    await tap('完成');
    expect(store.drafts, isEmpty);
    expect(route().doneCount, 1);
    expect(route().current.values.single.step.fields['主转速 (rpm)'], '4000');
    await tap('添加步骤');
    await t.enterText(find.byType(TextField).first, '形貌复核');
    await tap('确认添加');
    expect(route().next!.name, '形貌复核');
    expect(route().events, hasLength(1));
    expect(store.drafts, isEmpty);
    await tap('1.1　匀胶');
    await tap('记录详情与附件');
    await pressNav(t, find.byTooltip('记录操作'));
    await tap('另存为新步骤');
    await tap('保存 步骤');
    expect(
      store
          .libraryPlan(store.library(FlowKind.step).single)
          .tasks
          .single
          .params
          .last
          .unit,
      's',
    );
    await tap('更多');
    await tap('存回 Flow 库');
    await tap('保存 流程');
    expect(
      store.libraryPlan(store.library(FlowKind.flow).single).tasks,
      hasLength(1),
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('Windows 选取连续步骤和新版本，更新原模板需要确认', (t) async {
    for (final n in ['清洗', '匀胶', '前烘', '曝光', '显影']) {
      await add(n, value: '30');
    }
    final data = preview();
    final flow = data.save(FlowKind.flow, '图形转移', data.rows);
    await w().apply(store.libraryPlan(flow), {b.id});
    await mount(t);
    Future<void> tap(String s) => pressNav(t, find.text(s).last);
    await tap('更多');
    await tap('存回 Flow 库');
    await tap('模块');
    await pressNav(t, find.byKey(const ValueKey(('save-row', 1))));
    await pressNav(t, find.byKey(const ValueKey(('save-row', 3))));
    await t.enterText(find.byKey(const ValueKey('template-name')), '局部光刻');
    await tap('打包存为 模块');
    final m = store
        .library(FlowKind.module)
        .singleWhere((x) => x.name == '局部光刻');
    expect(store.libraryPlan(m).tasks.map((e) => e.name), ['匀胶', '前烘', '曝光']);
    await t.pumpWidget(
      MaterialApp(
        home: FlowDetail(
          key: const ValueKey('second'),
          store: store,
          project: '器件',
          sampleId: b.id,
        ),
      ),
    );
    await t.pumpAndSettle();
    await tap('更多');
    await tap('存回 Flow 库');
    await tap('另存为 流程');
    await tap('另存为新版本 流程');
    await tap('保存 流程');
    expect(
      store.library(FlowKind.flow).map((e) => e.name),
      contains('图形转移-v2'),
    );
    await tap('更多');
    await tap('存回 Flow 库');
    await tap('另存为 流程');
    await tap('更新原模板 · 图形转移');
    await tap('核对更新');
    await tap('返回核对');
    expect(store.libraryItem(flow.id)!.revision, flow.revision);
    await tap('核对更新');
    await tap('确认更新原模板');
    expect(store.libraryItem(flow.id)!.revision, isNot(flow.revision));
    expect(t.takeException(), isNull);
  });
}
