import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/flow.dart';
import 'package:labnote/flow_detail.dart';
import 'package:labnote/flow_library_page.dart';
import 'package:labnote/lab_platform.dart';
import 'package:labnote/media.dart';
import 'package:labnote/model.dart';
import 'package:labnote/sample_process.dart';
import 'navigation.dart';

void main() {
  late LabStore store;
  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('lab-flow-ui-');
    store = await LabStore.open(root);
  });
  tearDown(() async {
    LabPlatform.debugOverride = null;
    store.dispose();
    await root.delete(recursive: true);
  });
  test('Android 粘贴图片保留入库的独立副本，不删除非临时文件', () async {
    LabPlatform.debugOverride = LabPlatform.android;
    const channel = MethodChannel('org.labnote/clipboard');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final file = File('${root.path}/labnote-paste-1.png');
    final bytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );
    await file.writeAsBytes(bytes);
    String? path = file.path;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'image');
      return path;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final name = await pasteFlowPhoto(store);
    expect(await file.exists(), isFalse);
    final stored = store.mediaFile(name);
    path = stored.path;
    await expectLater(pasteFlowPhoto(store), throwsFormatException);
    expect(await stored.readAsBytes(), bytes);
    path = null;
    await expectLater(pasteFlowPhoto(store), throwsFormatException);
  });
  for (final phone in [true, false]) {
    void size(WidgetTester t) {
      LabPlatform.debugOverride = phone
          ? LabPlatform.android
          : LabPlatform.windows;
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = phone
          ? const Size(320, 660)
          : const Size(1270, 800);
      addTearDown(t.view.reset);
    }

    testWidgets('拖动调整模块内步骤的实际执行次序 · 手机 $phone', (t) async {
      size(t);
      final ids = [
        for (final name in ['冲洗', '检查'])
          store.saveLibraryItem(FlowItem(kind: FlowKind.step, name: name)).id,
      ];
      store.saveLibraryItem(
        FlowItem(kind: FlowKind.module, name: '模块甲', children: ids),
      );
      await t.pumpWidget(MaterialApp(home: FlowLibraryPage(store)));
      await t.pumpAndSettle();
      await pressNav(t, find.text('模块'));
      await pressNav(t, find.text('模块甲'));
      final handles = find.byIcon(Icons.drag_handle);
      await t.ensureVisible(handles.last);
      await t.pumpAndSettle();
      final delta = t.getCenter(handles.last) - t.getCenter(handles.first);
      await t.timedDrag(
        handles.first,
        delta + const Offset(0, 20),
        const Duration(milliseconds: 600),
      );
      await t.pumpAndSettle();
      await pressNav(t, find.text('保存 模块'));
      final module = store.library(FlowKind.module).single;
      expect(module.children, ids.reversed.toList());
      expect(store.libraryPlan(module).tasks.first.name, '检查');
    });
    testWidgets('本片前后插入 Module、Step，配方只加入所选 Step，保护共用方案、实测和返工 · 手机 $phone', (
      t,
    ) async {
      size(t);
      final a = LabSample(label: 'S01'), b = LabSample(label: 'S02');
      FlowWorkspace w() => FlowWorkspace(store, 'GAA');
      final recipe = store.saveLibraryItem(
        FlowItem(
          kind: FlowKind.recipe,
          name: '清洗 A',
          equipment: 'R1',
          note: '配方备注',
          params: const [FlowParam('时间', '10', 's')],
        ),
      );
      final alt = store.saveLibraryItem(
        FlowItem(
          kind: FlowKind.recipe,
          name: '清洗 B',
          equipment: 'R2',
          params: const [FlowParam('时间', '25', 's')],
        ),
      );
      final step = store.saveLibraryItem(
        FlowItem(
          kind: FlowKind.step,
          name: '表面清洗',
          note: '步骤备注',
          children: [recipe.id],
        ),
      );
      final module = store.saveLibraryItem(
        FlowItem(
          kind: FlowKind.module,
          name: '衬底准备',
          children: [step.id, step.id],
        ),
      );
      final plan = store.libraryPlan(module);
      await w().addSamples([a, b], plan: plan);
      SampleRoute route() => w().route(a.id);
      for (final task in plan.tasks) {
        await w().append(a.id, [
          LabStep(
            kind: 'process',
            title: task.name,
            sampleIds: [a.id],
            fields: {'时间 (s)': '12'},
          ),
        ], task: task);
      }
      await w().rework(a.id, route().events.last, '需要重洗');
      final original = w().book!.steps.map((s) => s.toJson()).toList();
      final catalog = [
        for (final kind in FlowKind.values)
          ...store.library(kind).map((e) => e.toJson()),
      ];
      await t.pumpWidget(
        MaterialApp(
          home: FlowDetail(store: store, project: 'GAA', sampleId: a.id),
        ),
      );
      await t.pumpAndSettle();
      Future<void> tap(String label) => pressNav(t, find.text(label).last);
      Future<void> menu(String id, String action) async {
        final button = find.byKey(ValueKey(('sample-menu', id)));
        expect(button, findsOneWidget);
        await pressNav(t, button);
        await tap(action);
      }

      final stageId = plan.stages.single.id;
      final first = plan.tasks.first.id, last = plan.tasks.last.id;
      FlowStage stage() => route().plan!.stageOf(first);
      await tap('添加模块');
      await pressNav(t, find.byType(DropdownButtonFormField<int>));
      await tap('放在最前面');
      await tap('从库里选模块');
      await tap('衬底准备');
      await tap('确认添加');
      expect(route().plan!.stages.last.id, stageId);
      expect(route().plan!.stages.first.id, isNot(stageId));
      await tap('添加模块');
      await t.enterText(find.byType(TextField).first, '复检');
      await tap('确认添加');
      expect(route().sheet.modules.last.tasks, isEmpty);
      await pressNav(
        t,
        find.byKey(ValueKey(('add-step', route().sheet.modules.last.id))),
      );
      await t.enterText(find.byType(TextField).first, '外观检查');
      await tap('确认添加');
      expect(route().plan!.stages.last.name, '复检');
      expect(route().plan!.stages[1].id, stageId);
      await pressNav(t, find.byKey(ValueKey(('add-step', stageId))));
      await tap('从库里选步骤');
      await tap('表面清洗');
      await tap('确认添加');
      expect(stage().tasks[1].sourceStepId, step.id);
      final inserted = stage().tasks[1].id;
      await pressNav(t, find.byKey(ValueKey(('record-task', inserted))));
      await tap('编辑步骤');
      await tap('替换当前配方');
      await tap('清洗 B');
      await tap('保存到本片');
      expect(stage().tasks[1].sourceRecipeId, alt.id);
      expect(stage().tasks[1].summary, contains('步骤备注'));
      expect(stage().tasks[1].summary, isNot(contains('配方备注')));
      final originalIds = stage().tasks.map((e) => e.id).toList();
      await tap('添加配方');
      await tap('清洗 A');
      await tap('添加到本步');
      expect(stage().tasks.map((e) => e.id), originalIds);
      expect(stage().tasks[1].recipes.map((r) => r.name), ['清洗 B', '清洗 A']);
      expect(stage().tasks[1].sourceRecipeId, alt.id);
      expect(stage().tasks[1].name, '表面清洗');

      await pressNav(t, find.byKey(ValueKey(('recipe-choice', inserted, 1))));
      expect(stage().tasks[1].sourceRecipeId, recipe.id);
      expect(stage().tasks[1].preset, {'设备': 'R1', '时间 (s)': '10'});
      await tap('编辑步骤');
      await tap('移除配方');
      await tap('取消');
      expect(stage().tasks[1].recipes, hasLength(2));
      await pressNav(t, find.byKey(ValueKey(('record-task', first))));
      expect(find.text('编辑步骤'), findsNothing);
      expect(find.text('实际记录'), findsOneWidget);
      expect(stage().tasks.first.params.single.value, '10');
      expect(route().current[first]!.step.fields['时间 (s)'], '12');
      expect(stage().tasks.last.id, last);
      await menu(stageId, '编辑模块');
      await t.enterText(find.widgetWithText(TextFormField, '模块名称'), '衬底清洗');
      await tap('保存');
      final expectedPlan = route().plan!.toJson();
      await t.pumpWidget(const SizedBox.shrink());
      store.dispose();
      store = (await t.runAsync(() => LabStore.open(root)))!;
      expect(route().plan!.toJson(), expectedPlan);
      expect(stage().name, '衬底清洗');
      expect(stage().tasks[1].recipes.last.note, '配方备注');
      expect(stage().tasks[1].sourceRecipeId, recipe.id);
      expect(route().current[first]!.link.stage, '衬底准备');
      expect(route().pendingRework, contains(last));
      expect(route().doneCount, 1);
      expect(w().book!.steps.map((s) => s.toJson()).toList(), original);
      expect(w().route(b.id).plan!.toJson(), plan.toJson());
      expect(w().plans.single.toJson(), plan.toJson());
      expect([
        for (final kind in FlowKind.values)
          ...store.library(kind).map((e) => e.toJson()),
      ], catalog);
      expect(t.takeException(), isNull);
    });
    testWidgets('四级就地新建、设备参数和筛选 · 手机 $phone', (t) async {
      size(t);
      await t.pumpWidget(MaterialApp(home: FlowLibraryPage(store)));
      await t.pumpAndSettle();
      Future<void> tap(String s) => pressNav(t, find.text(s));
      Future<void> write(int i, String s) async {
        final field = find.byType(TextFormField).at(i);
        await t.ensureVisible(field);
        await t.enterText(field, s);
        await t.pumpAndSettle();
      }

      await tap('新建 流程');
      await write(0, '器件流程');
      await tap('新建 模块');
      await write(0, '图形转移');
      await tap('新建 步骤');
      await write(0, '刻蚀');
      await tap('新建 配方');
      await write(0, '方案 A');
      await write(1, '设备 A');
      await write(2, '刻蚀类');
      await tap('添加参数');
      await write(3, '时间');
      await write(4, '2.00');
      await write(5, 'min');
      for (final k in ['配方', '步骤', '模块', '流程']) {
        await tap('保存 $k');
      }
      final task = store
          .libraryPlan(store.library(FlowKind.flow).single)
          .tasks
          .single;
      expect(task.preset, {'设备': '设备 A', '时间 (min)': '2.00'});
      expect(find.text('器件流程'), findsOneWidget);
      await tap('配方');
      expect(find.text('方案 A'), findsOneWidget);
      await tap('全部设备');
      await pressNav(t, find.text('设备 A').last);
      expect(find.text('方案 A'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
    testWidgets('导入模块、乱序完成、行内填写、草稿保护、另存配方及两个对比模式 · 手机 $phone', (t) async {
      size(t);
      final a = LabSample(label: 'S1'), b = LabSample(label: 'S2');
      FlowWorkspace w() => FlowWorkspace(store, '测试');
      await w().addSamples([a, b]);
      final r = store.saveLibraryItem(
        FlowItem(
          kind: FlowKind.recipe,
          name: '配方 A',
          equipment: 'P1',
          params: const [FlowParam('时长', '7', 's')],
        ),
      );
      final s = store.saveLibraryItem(
        FlowItem(kind: FlowKind.step, name: '开窗', children: [r.id]),
      );
      final m = store.saveLibraryItem(
        FlowItem(kind: FlowKind.module, name: '光刻模块', children: [s.id, s.id]),
      );
      await w().apply(store.libraryPlan(m), {b.id});
      await t.pumpWidget(
        MaterialApp(
          home: FlowDetail(store: store, project: '测试', sampleId: a.id),
        ),
      );
      await t.pumpAndSettle();
      Future<void> tap(String s) => pressNav(t, find.text(s));
      await tap('添加模块');
      await tap('从库里选模块');
      await tap('光刻模块');
      await tap('确认添加');
      SampleRoute route() => w().route(a.id);
      final tasks = route().plan!.tasks;
      await pressNav(t, find.byKey(ValueKey(('record-task', tasks.last.id))));
      await tap('完成');
      expect(route().doneCount, 1);
      expect(route().current[tasks.last.id]!.step.fields['时长 (s)'], '7');
      await pressNav(t, find.byKey(ValueKey(('record-task', tasks.first.id))));
      final input = find.byKey(const ValueKey('flow-preset:时长 (s)'));
      await t.ensureVisible(input);
      await t.enterText(input, '8');
      await t.enterText(find.byKey(const ValueKey('flow-note')), '观察 A');
      await t.pumpAndSettle();
      expect(find.text('粘贴图片'), findsOneWidget);
      await tap('1.1　开窗');
      expect(store.drafts, hasLength(1));
      await tap('1.1　开窗');
      expect(route().doneCount, 1);
      expect(find.text('观察 A'), findsOneWidget);
      await tap('完成');
      expect(route().doneCount, 2);
      expect(route().current[tasks.first.id]!.step.fields['时长 (s)'], '8');
      expect(w().route(b.id).doneCount, 0);
      expect(store.drafts, isEmpty);
      await tap('1.1　开窗');
      await tap('记录详情与附件');
      await pressNav(t, find.byTooltip('记录操作'));
      await tap('另存为新配方');
      await tap('保存 配方');
      expect(
        store
            .library(FlowKind.recipe)
            .singleWhere((i) => i.id != r.id)
            .params
            .single
            .value,
        '8',
      );
      await pressNav(t, find.byTooltip('对比样品'));
      expect(find.textContaining('待做'), findsWidgets);
      expect(find.textContaining('已完成'), findsWidgets);
      await tap('仅看差异');
      await tap('自由滑动');
      for (final id in [a.id, b.id]) {
        expect(find.byKey(ValueKey(('free', id))), findsOneWidget);
      }
      await tap('自动对齐');
      expect(t.takeException(), isNull);
    });
  }
  testWidgets('配方同步建步骤、按配方组模块、步骤直接填参数', (t) async {
    LabPlatform.debugOverride = LabPlatform.windows;
    t.view.physicalSize = const Size(1200, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: FlowLibraryPage(store)));
    await t.pumpAndSettle();
    Future<void> tap(String s) => pressNav(t, find.text(s).last);
    await tap('配方');
    await tap('新建 配方');
    await t.enterText(find.byType(TextFormField).first, '清洗 A');
    await tap('同时创建同名步骤');
    await tap('保存 配方');
    final recipe = store.library(FlowKind.recipe).single;
    expect(store.library(FlowKind.step).single.defaultRecipeId, recipe.id);
    await tap('模块');
    await tap('新建 模块');
    await t.enterText(find.byType(TextFormField).first, '准备');
    await tap('直接选配方');
    await tap('清洗 A');
    await tap('添加 (1)');
    await tap('保存 模块');
    final prepared = store.libraryPlan(store.library(FlowKind.module).single);
    expect(prepared.tasks.single.sourceRecipeId, recipe.id);
    expect(store.library(FlowKind.step), hasLength(1));
    await tap('步骤');
    await tap('新建 步骤');
    await t.enterText(find.byType(TextFormField).first, '甩干');
    await tap('直接填写参数');
    await t.enterText(find.byType(TextFormField).at(3), '时间');
    await t.enterText(find.byType(TextFormField).at(4), '40');
    await t.enterText(find.byType(TextFormField).at(5), 's');
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(find.byTooltip('移除参数'), findsNWidgets(2));
    await tap('保存 步骤');
    final dry = store.library(FlowKind.step).singleWhere((s) => s.name == '甩干');
    expect(store.libraryItem(dry.defaultRecipeId)!.params.single.value, '40');
    expect(t.takeException(), isNull);
  });
  testWidgets('Windows 复制时依次建议副本名称，手动改回重名时保留表单', (t) async {
    LabPlatform.debugOverride = LabPlatform.windows;
    final recipe = store.saveLibraryItem(
      FlowItem(kind: FlowKind.recipe, name: '匀胶', equipment: '匀胶机 A'),
    );
    await t.pumpWidget(MaterialApp(home: FlowLibraryPage(store)));
    await t.pumpAndSettle();
    Future<void> tap(String s) => pressNav(t, find.text(s));
    await tap('配方');
    for (final title in ['匀胶（副本）', '匀胶（副本 2）']) {
      await pressNav(t, find.byTooltip('管理 匀胶'));
      await tap('复制为新条目');
      expect(find.text(title), findsOneWidget);
      final name = find.byType(TextFormField).first;
      await t.enterText(name, ' 匀胶 ');
      await tap('保存');
      expect(find.textContaining('已有同名条目'), findsOneWidget);
      expect(find.text('匀胶机 A'), findsOneWidget);
      await t.enterText(name, title);
      await tap('保存 配方');
      final saved = store
          .library(FlowKind.recipe)
          .singleWhere((r) => r.name == title);
      expect(saved.id, isNot(recipe.id));
      expect(saved.equipment, recipe.equipment);
    }
    expect(store.library(FlowKind.recipe), hasLength(3));
  });

  testWidgets('Windows 点 Step 原位展开所有配方，查看和收起不改动样品', (t) async {
    LabPlatform.debugOverride = LabPlatform.windows;
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1200, 510);
    addTearDown(t.view.reset);
    final sample = LabSample(label: 'S01');
    final task = FlowTask(
      name: '匀胶',
      recipes: [
        TaskRecipe(
          name: '1',
          equipment: '设备甲',
          params: const [FlowParam('转速', '3000', 'rpm')],
          note: '正胶',
        ),
        TaskRecipe(
          name: '2',
          equipment: '设备乙',
          params: const [
            FlowParam('转速', '4000', 'rpm'),
            FlowParam('时间', '40', 's'),
          ],
          note: '厚度复核',
        ),
        TaskRecipe(name: '3', equipment: '设备丙', note: '暂未设置转速'),
      ],
    );
    FlowWorkspace w() => FlowWorkspace(store, '工艺');
    await w().addSamples([sample]);
    await w().explore(task, {sample.id}, []);
    await t.pumpWidget(
      MaterialApp(
        home: FlowDetail(store: store, project: '工艺', sampleId: sample.id),
      ),
    );
    await t.pumpAndSettle();
    final version = store.dataVersion;
    final header = find.textContaining('1.1　匀胶');
    Finder choice(int i) => find.byKey(ValueKey(('recipe-choice', task.id, i)));
    expect(choice(0), findsNothing);
    await pressNav(t, header);
    await pressNav(t, find.text('换配方 / 对比'));
    expect(header, findsOneWidget);
    expect(choice(2), findsOneWidget);
    await t.ensureVisible(choice(2));
    await t.pumpAndSettle();
    expect(choice(2).hitTestable(), findsOneWidget);
    for (final (i, recipe) in task.recipes.indexed) {
      expect(choice(i), findsOneWidget);
      for (final text in [
        recipe.name,
        recipe.equipment,
        recipe.note,
        for (final p in recipe.params) '${p.value} ${p.unit}',
      ]) {
        expect(
          find.descendant(of: choice(i), matching: find.textContaining(text)),
          findsWidgets,
        );
      }
      if (i > 0)
        expect(
          t.getTopLeft(choice(i)).dy,
          greaterThan(t.getTopLeft(choice(i - 1)).dy),
        );
    }
    expect(find.text('保存记录'), findsNothing);
    t.view.physicalSize = const Size(490, 890);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.textContaining('厚度复核'), findsWidgets);
    await pressNav(t, header);
    expect(choice(1), findsNothing);
    expect(store.dataVersion, version);
    expect(w().route(sample.id).events, isEmpty);
    expect(store.drafts, isEmpty);
  });
  testWidgets('Windows 先选再记录，草稿不被切换覆盖，快捷完成只采用一套配方', (t) async {
    LabPlatform.debugOverride = LabPlatform.windows;
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1280, 940);
    addTearDown(t.view.reset);
    final a = LabSample(label: 'S01');
    FlowWorkspace w() => FlowWorkspace(store, '光刻');
    SampleRoute route() => w().route(a.id);
    final recipes = [
      TaskRecipe(
        name: '配方甲',
        equipment: '设备甲',
        params: const [FlowParam('主转速', '3000', 'rpm')],
      ),
      TaskRecipe(
        name: '配方乙',
        equipment: '设备乙',
        params: const [FlowParam('时间', '40', 's')],
      ),
    ];
    final tasks = [
      for (final n in ['匀胶', '复涂']) FlowTask(name: n, recipes: recipes),
    ];
    await w().addSamples(
      [a],
      plan: FlowPlan(
        name: '流程',
        stages: [FlowStage(name: '光刻', tasks: tasks)],
      ),
    );
    await t.pumpWidget(
      MaterialApp(
        home: FlowDetail(store: store, project: '光刻', sampleId: a.id),
      ),
    );
    await t.pumpAndSettle();
    Future<void> choose(FlowTask task, int i) =>
        pressNav(t, find.byKey(ValueKey(('recipe-choice', task.id, i))));
    await pressNav(t, find.text('1.2　复涂'));
    await pressNav(t, find.byKey(ValueKey(('recipe-toggle', tasks.last.id))));
    await choose(tasks.last, 1);
    await pressNav(t, find.byKey(ValueKey(('finish-task', tasks.last.id))));
    expect(route().doneCount, 1);
    final quick = route().current[tasks.last.id]!;
    expect(quick.link.recipe!.name, '配方乙');
    expect(quick.step.fields, {'设备': '设备乙', '时间 (s)': '40'});
    await pressNav(t, find.text('1.2　复涂'));
    expect(find.text('换配方 / 对比'), findsNothing);
    expect(route().current[tasks.last.id]!.link.recipe!.name, '配方乙');
    expect(
      find.byKey(ValueKey(('recipe-choice', tasks.last.id, 0))),
      findsNothing,
    );
    expect(route().next!.id, tasks.first.id);
    await pressNav(t, find.byKey(ValueKey(('record-task', tasks.first.id))));
    final speed = find.byKey(const ValueKey('flow-preset:主转速 (rpm)'));
    final time = find.byKey(const ValueKey('flow-preset:时间 (s)'));
    expect(speed, findsOneWidget);
    await pressNav(t, find.byKey(ValueKey(('recipe-toggle', tasks.first.id))));
    await choose(tasks.first, 1);
    expect(speed, findsNothing);
    expect(time, findsOneWidget);
    await t.ensureVisible(time);
    await t.enterText(time, '47');
    await t.pumpAndSettle();
    final toggle = find.byKey(ValueKey(('recipe-toggle', tasks.first.id)));
    await pressNav(t, toggle);
    await pressNav(t, toggle);
    expect(find.text('47'), findsOneWidget);
    await choose(tasks.first, 0);
    expect(find.textContaining('这一步有未保存的草稿'), findsOneWidget);
    expect(route().next!.recipeName, '配方乙');
    expect(find.text('47'), findsOneWidget);
    await pressNav(t, find.text('完成'));
    expect(route().doneCount, 2);
    final entry = route().current[tasks.first.id]!;
    expect(entry.link.recipe!.name, '配方乙');
    expect(entry.step.fields, {'设备': '设备乙', '时间 (s)': '47'});
    expect(store.drafts, isEmpty);
    expect(t.takeException(), isNull);
  });
  test('历史记录不受待做计划影响，同序重复步骤可比较，参数与状态差异都保留', () async {
    final a = LabSample(label: 'A'), b = LabSample(label: 'B');
    FlowWorkspace w() => FlowWorkspace(store, '测试');
    final plan = FlowPlan(
      name: '测试',
      stages: [
        FlowStage(
          name: '光刻',
          tasks: [
            for (var n = 0; n < 4; n++)
              FlowTask(name: '重复', params: [FlowParam('时间', '$n', 's')]),
          ],
        ),
      ],
    );
    await w().addSamples([a, b], plan: plan);
    for (final n in [3, 1]) {
      await w().append(a.id, [
        LabStep(
          kind: 'process',
          title: '重复',
          sampleIds: [a.id],
          fields: {'时间 (s)': '10'},
        ),
      ], task: plan.tasks[n]);
    }
    List<ComparisonEntry> data(String id) =>
        comparisonHistory(id, store.records, processHistory(id, store.records));
    final rows = alignComparison([data(a.id), data(b.id)]);
    expect(rows, [
      [0, 0],
      [1, 1],
      [2, 2],
      [3, 3],
    ]);
    expect(processHistory(b.id, store.records), isEmpty);
    expect(differentRow([data(a.id)[0], data(b.id)[0]]), isFalse);
    expect(differentRow([data(a.id)[1], data(b.id)[1]]), isTrue);
    expect(differingFields([data(a.id)[1], data(b.id)[1]]), {'时间 (s)'});
    await w().rework(a.id, w().route(a.id).current[plan.tasks.last.id]!, '异常');
    expect(data(a.id).last.status, '待返工');
    expect(processHistory(a.id, store.records, full: true), hasLength(2));
  });
}
