import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:labnote/model.dart';
import 'package:labnote/backup.dart';
import 'package:labnote/flow.dart';
import 'package:labnote/flow_detail.dart';
import 'package:labnote/lab_platform.dart';
import 'package:labnote/desktop.dart';
import 'package:labnote/mobile.dart';
import 'package:labnote/migration.dart';
import 'package:labnote/report.dart';
import 'package:labnote/sample_lineage.dart';

import 'navigation.dart';

void main() {
  late Directory base;
  late LabStore store;
  late LabSample a, b;
  late FlowPlan plan;
  FlowWorkspace w() => FlowWorkspace(store, '器件');
  SampleRoute route() => w().route(a.id);
  setUp(() async {
    base = await Directory.systemTemp.createTemp('labnote-device-');
    store = await LabStore.open(Directory(base.path + '/test'));
    a = LabSample(label: 'S01');
    b = LabSample(label: 'S02');
    plan = FlowPlan(
      name: '光刻方案',
      stages: [
        FlowStage(
          name: '光刻',
          tasks: [
            for (final t in ['清洗', '匀胶', '前烘', '曝光', '显影']) FlowTask(name: t),
          ],
        ),
      ],
    );
    await w().create('比较图形');
    await w().addSamples([a, b], plan: plan);
  });
  tearDown(() async {
    store.dispose();
    await base.delete(recursive: true);
  });
  Future<void> save({bool shared = false, bool reading = false}) async {
    final s = route().next!;
    await w().append(a.id, [
      LabStep(
        title: s.name,
        kind: 'process',
        sampleIds: [a.id, if (shared) b.id],
        fields: {'实际参数': route().rounds.isEmpty ? '初次数据' : '重做'},
      ),
      if (reading)
        LabStep(
          title: '膜厚',
          kind: 'measurement',
          sampleIds: [a.id],
          reading: LabReading(
            metric: '膜厚',
            method: '椭偏',
            point: '中心',
            repeat: 1,
            value: '0.00',
            unit: 'nm',
          ),
        ),
    ], task: s);
  }

  Future<void> redo() async =>
      w().rework(a.id, route().current[plan.tasks[1].id]!, '图形不完整');
  test('隔步返工保留共同记录和关联读数，多轮后可重开、同步、备份及导出', () async {
    for (var i = 0; i < 5; i++) {
      await save(shared: true, reading: i == 2 || i == 3);
    }
    final before = route().active;
    final start = before[1], keep = before[2], repeat = before[3];
    final firstRound = {repeat.key, start.key};
    await w().rework(a.id, start, '  隔步复查  ', selectedKeys: firstRound);
    final partial = route();
    expect(partial.rounds.single.keys, [start.key, repeat.key]);
    expect(partial.pendingRework, {start.link.task, repeat.link.task});
    expect(partial.current[keep.link.task]!.key, keep.key);
    expect(partial.doneCount, 3);
    final json = partial.state.toJson();
    expect((json['rounds'] as List).single, isNot(contains('retained')));
    expect(FlowState.fromJson(json).rounds.single.retained, contains(keep.key));
    expect(
      partial.events
          .where((e) => e.step.reading != null)
          .map(partial.historical),
      [false, true],
    );
    expect(w().route(b.id).rounds, isEmpty);
    final current = SampleProfile(a, w().records, '');
    expect(current.process.map((e) => e.step.title), ['清洗', '前烘', '膜厚', '显影']);
    final csv = File('${base.path}/selective.csv');
    await writeSampleReport(store, current, csv);
    expect(await csv.readAsString(), isNot(contains('曝光')));
    await writeSampleReport(
      store,
      SampleProfile(a, w().records, '', full: true),
      csv,
      overwrite: true,
    );
    expect(await csv.readAsString(), contains('隔步复查'));
    await save();
    final again = route().current[start.link.task]!;
    await w().rework(a.id, again, '只重做一次匀胶', selectedKeys: {again.key});
    expect(route().pendingRework, partial.pendingRework);
    expect(route().rounds.last.keys, [again.key]);
    await save();
    expect(route().next!.name, '曝光');
    store.dispose();
    store = await LabStore.open(Directory('${base.path}/test'));
    final synced = await LabStore.open(Directory('${base.path}/phone'));
    final restored = await LabStore.open(Directory('${base.path}/recover'));
    try {
      await synced.mergeSnapshot(await store.snapshot());
      await restoreBackup(
        restored,
        await createBackup(store, Directory('${base.path}/backup')),
      );
      for (final library in [store, synced, restored]) {
        final space = FlowWorkspace(library, '器件');
        final r = space.route(a.id);
        expect(r.rounds.first.keys, [start.key, repeat.key]);
        expect(r.rounds.last.keys, [again.key]);
        expect(r.current[keep.link.task]!.key, keep.key);
        expect(r.pendingRework, {repeat.link.task});
        expect(r.doneCount, 4);
        expect(space.route(b.id).doneCount, 5);
      }
    } finally {
      synced.dispose();
      restored.dispose();
    }
    await save();
    expect(route().pendingRework, isEmpty);
    expect(route().stageCount, 1);
  });

  testWidgets('快捷搜索支持库中四级、方向键和回车，弹窗和编辑页不被打断', (t) async {
    t.view.physicalSize = const Size(1280, 860);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    FlowItem? previous;
    for (final kind in FlowKind.values.reversed) {
      previous = store.saveLibraryItem(
        FlowItem(
          kind: kind,
          name: '对照${kind.label}',
          children: [if (previous != null) previous.id],
        ),
      );
    }
    await t.pumpWidget(MaterialApp(home: DesktopShell(store: store)));
    await t.pumpAndSettle();
    Future<void> shortcut() async {
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyK);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pumpAndSettle();
    }

    final search = find.byKey(const ValueKey('quick-search'));
    await pressNav(t, find.text('新建项目'));
    await shortcut();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(search, findsNothing);
    await pressNav(t, find.text('取消'));
    await shortcut();
    await t.enterText(search, '对照');
    await t.pumpAndSettle();
    for (final k in FlowKind.values) {
      expect(find.text('对照${k.label}'), findsOneWidget);
    }
    for (final key in [
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.enter,
    ]) {
      await t.sendKeyEvent(key);
      await t.pumpAndSettle();
    }
    expect(find.text('编辑 模块'), findsOneWidget);
    await shortcut();
    expect(search, findsNothing);
    expect(t.takeException(), isNull);
  });

  test('返工拒绝空选择、缺起点、越界及过期记录，保持原进度', () async {
    for (int i = 0; i < 3; i++) {
      await save();
    }
    final rows = route().active, start = rows[1];
    for (final invalid in [
      <String>{},
      {rows.last.key},
      {start.key, rows.first.key},
      {start.key, 'unknown'},
    ]) {
      await expectLater(
        w().rework(a.id, start, '', selectedKeys: invalid),
        throwsStateError,
      );
    }
    expect(route().doneCount, 3);
    expect(route().rounds, isEmpty);
    final stale = w();
    await w().rework(a.id, start, '', selectedKeys: {start.key});
    await expectLater(stale.rework(a.id, start, ''), throwsStateError);
    await expectLater(w().rework(a.id, start, ''), throwsStateError);
    expect(route().rounds.single.keys, [start.key]);
    expect(route().doneCount, 2);
  });

  test('无方案时只有选中工艺转为临时任务，撤销后恢复原样', () async {
    final sample = LabSample(label: '自由样品');
    await w().addSamples([sample]);
    SampleRoute free() => w().route(sample.id);
    for (final title in ['观察前处理', '清洗', '复查', '清洗']) {
      await w().append(sample.id, [
        LabStep(title: title, kind: 'process', sampleIds: [sample.id]),
      ]);
    }
    final original = free().active;
    await w().rework(
      sample.id,
      original[1],
      '分开重做',
      selectedKeys: {original[1].key, original[3].key},
    );
    expect(free().plan!.tasks.length, 2);
    expect(free().active.map((e) => e.step.title), ['观察前处理', '复查']);
    expect(free().active.every((e) => e.link.task.isEmpty), isTrue);
    await w().undo(sample.id);
    expect(free().plan, isNull);
    expect(free().active.map((e) => e.key), original.map((e) => e.key));
  });

  test(
    'Two independent rounds retain exact order, shared sample, readings and history on disk, backup, sync and export',
    () async {
      for (int i = 0; i < 5; i++) {
        await save(shared: true, reading: i == 2);
      }
      for (int i = 0; i < 2; i++) {
        await redo();
        expect(route().doneCount, 1);
        expect(route().next!.name, '匀胶');
        expect(route().rounds.last.keys.length, 4);
        expect(w().route(b.id).doneCount, 5);
        expect(route().canUndo, isTrue);
        for (int j = 0; j < 4; j++) {
          await save();
        }
        expect(route().canUndo, isFalse);
      }
      await store.saveFlowTemplate(plan.stages.first);
      store.dispose();
      store = await LabStore.open(Directory(base.path + '/test'));
      final r = route();
      expect(r.rounds.length, 2);
      expect(r.stageCount, 1);
      expect(r.rounds.expand((x) => x.keys).toSet().length, 8);
      expect(
        r.events.where((e) => e.isProcess).map((e) => e.step.title).join(','),
        '清洗,匀胶,前烘,曝光,显影,匀胶,前烘,曝光,显影,匀胶,前烘,曝光,显影',
      );
      final current = SampleProfile(a, w().records, '');
      final full = SampleProfile(a, w().records, '', full: true);
      expect(current.process.length, 5);
      expect(full.process.length, 14);
      expect(
        full.process.firstWhere((e) => e.step.reading != null).history,
        '第 1 次返工前',
      );
      final file = File(base.path + '/test.csv');
      await writeSampleReport(store, current, file);
      expect(await file.readAsString(), isNot(contains('图形不完整')));
      await writeSampleReport(store, full, file, overwrite: true);
      final text = await file.readAsString();
      expect(text, contains('图形不完整'));
      expect(text, contains('第 2 次返工前'));
      expect(text, contains('光刻'));
      expect(text, isNot(contains(a.id)));
      final device = await LabStore.open(Directory(base.path + '/phone'));
      final restored = await LabStore.open(Directory(base.path + '/restored'));
      try {
        await device.mergeSnapshot(await store.snapshot());
        await restoreBackup(
          restored,
          await createBackup(store, Directory(base.path + '/exports')),
        );
        for (final d in [device, restored]) {
          expect(FlowWorkspace(d, '器件').route(a.id).rounds.length, 2);
          expect(FlowWorkspace(d, '器件').route(a.id).doneCount, 5);
          expect(d.flowTemplates.single.name, '光刻');
        }
        expect(await device.mergeSnapshot(await store.snapshot()), 0);
      } finally {
        device.dispose();
        restored.dispose();
      }
    },
  );
  test(
    'Stage boundaries and duplicate names are stable. Executed tasks cannot be removed. Notes and repair never count',
    () async {
      final second = FlowStage(
        name: '第二次光刻',
        tasks: [FlowTask(name: '匀胶')],
      );
      final modified = FlowPlan(name: '双层', stages: [...plan.stages, second]);
      await w().customize(a.id, modified);
      for (int i = 0; i < 6; i++) {
        await save();
      }
      expect(route().doneCount, 6);
      await redo();
      expect(route().rounds.single.keys.length, 5);
      await w().undo(a.id);
      expect(route().doneCount, 6);
      await redo();
      await w().append(a.id, [
        LabStep(title: '排队', sampleIds: [a.id]),
      ], task: route().next);
      await w().append(a.id, [
        LabStep(title: '去胶', kind: 'process', sampleIds: [a.id]),
      ], repair: true);
      expect(route().doneCount, 1);
      expect(route().next!.name, '匀胶');
      await expectLater(w().customize(a.id, plan), throwsStateError);
      expect(w().route(b.id).plan!.stages.length, 1);
    },
  );
  test(
    'Legacy v6 library is copied with its cover, draft and history. Original stays at v6',
    () async {
      final dir = Directory(base.path + '/notebook-v6');
      final old = await LabStore.open(dir);
      await old.save(
        LabRecord(
          title: '第一版',
          participants: [a],
          project: '旧项目',
          steps: [
            LabStep(title: '清洗', kind: 'clean', sampleIds: [a.id]),
          ],
        ),
      );
      await old.save(old.current!.edit(title: '旧版'));
      old.writeDraft('step.test', '原草稿');
      old.setSampleCover(a.id, Uint8List.fromList([1, 2, 3]));
      final backup = old.backupData()
        ..remove('flowTemplates')
        ..['schema'] = 6;
      old.dispose();
      final db = sqlite3.open(dir.path + '/labnote.db');
      db.execute('PRAGMA user_version=6');
      db.close();
      final upgraded = await openApplicationNotebook(base);
      try {
        expect(upgraded.current!.title, '旧版');
        expect(upgraded.historyFor(upgraded.current!.id).single.title, '第一版');
        expect(upgraded.sampleCover(a.id), [1, 2, 3]);
        expect(upgraded.readDraft('step.test'), '原草稿');
        expect(LabStore.validateBackupMetadata(backup), isEmpty);
        final legacy = FlowWorkspace(upgraded, '旧项目');
        await legacy.rework(a.id, legacy.route(a.id).active.single, '清洗');
        expect(FlowWorkspace(upgraded, '旧项目').route(a.id).next!.name, '清洗');
        await FlowWorkspace(upgraded, '旧项目').undo(a.id);
        expect(FlowWorkspace(upgraded, '旧项目').route(a.id).plan, isNull);
        expect(
          FlowWorkspace(upgraded, '旧项目').route(a.id).active.single.step.title,
          '清洗',
        );
        final source = sqlite3.open(
          dir.path + '/labnote.db',
          mode: OpenMode.readOnly,
        );
        expect(source.select('PRAGMA user_version').single.values.first, 6);
        expect(source.select('SELECT * FROM records').length, 1);
        source.close();
      } finally {
        upgraded.dispose();
      }
    },
  );
  test(
    'Stale edits cannot overwrite a changed project or relabel a linked process',
    () async {
      final before = w();
      await save();
      await expectLater(before.setStatus(a.id, '暂停'), throwsStateError);
      final rec = w().book!;
      expect(
        () => rec.edit(
          steps: [
            rec.steps.single.withSamples([b.id]),
          ],
        ),
        throwsFormatException,
      );
      expect(route().status, '进行中');
      expect(route().doneCount, 1);
      expect(w().route(b.id).doneCount, 0);
    },
  );

  test('跳步只记所选步骤，补记后按方案范围返工，时间线保留实际顺序', () async {
    Future<void> enter(int i, {bool shared = false}) async {
      final t = plan.tasks[i - 1];
      await w().append(a.id, [
        LabStep(
          title: t.name,
          kind: 'process',
          sampleIds: [a.id, if (shared) b.id],
        ),
      ], task: t);
    }

    await enter(3);
    expect(route().doneCount, 1);
    expect(route().next!.id, plan.tasks.first.id);
    await enter(1);
    await enter(4, shared: true);
    await enter(2);
    expect(route().doneCount, 4);
    expect(w().route(b.id).current.keys, [plan.tasks[3].id]);
    expect(w().route(b.id).next!.id, plan.tasks.first.id);
    await expectLater(enter(4), throwsStateError);
    expect(route().events.map((e) => e.step.title), ['前烘', '清洗', '曝光', '匀胶']);
    await redo();
    expect(route().current.keys, [plan.tasks.first.id]);
    expect(
      route().rounds.single.keys.map((k) => route().byKey[k]!.step.title),
      ['匀胶', '前烘', '曝光'],
    );
    await enter(4);
    expect(route().doneCount, 2);
    expect(route().next!.name, '匀胶');
    expect(w().route(b.id).doneCount, 1);
    expect(route().events.length, 5);
  });

  test('跨方案只匹配唯一的同阶段步骤，不能覆盖已填样品或串到同名步骤', () async {
    final t = plan.tasks[2];
    final target = FlowTask(name: t.name);
    FlowPlan other({bool duplicate = false}) => FlowPlan(
      name: '另一套',
      stages: [
        FlowStage(
          name: '光刻',
          tasks: [
            FlowTask(name: '清洗'),
            target,
            if (duplicate) FlowTask(name: t.name),
          ],
        ),
      ],
    );
    Future<void> record() => w().append(a.id, [
      LabStep(title: t.name, kind: 'process', sampleIds: [a.id, b.id]),
    ], task: t);
    await w().customize(b.id, other(duplicate: true));
    await expectLater(record(), throwsStateError);
    expect(route().doneCount, 0);
    await w().customize(b.id, other());
    await w().setStatus(b.id, '暂停');
    await expectLater(record(), throwsStateError);
    await w().setStatus(b.id, '进行中');
    await record();
    expect(w().route(b.id).current.keys, [target.id]);
    expect(route().current.keys, [t.id]);
    await w().rework(a.id, route().active.single, '检查');
    await expectLater(record(), throwsStateError);
    expect(route().doneCount, 0);
  });

  testWidgets('第 4 步草稿可从首页续写，保存后第 1 步仍待记录', (t) async {
    t.view.physicalSize = const Size(1280, 820);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: ListenableBuilder(
          listenable: store,
          builder: (_, _) => DesktopShell(store: store),
        ),
      ),
    );
    await t.pumpAndSettle();
    await pressNav(t, find.text('S01'));
    final fourth = plan.tasks[3];
    await pressNav(t, find.byKey(ValueKey(('record-task', fourth.id))));
    await t.enterText(find.byKey(const ValueKey('flow-actual')), '42');
    await t.pumpAndSettle();
    expect(store.drafts, hasLength(1));
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await pressNav(t, find.text('有 1 条记录未保存'));
    await pressNav(t, find.text('样品记录草稿'));
    expect(find.text('42'), findsOneWidget);
    await pressNav(t, find.text('完成'));
    expect(route().current.keys, [fourth.id]);
    expect(route().next!.name, '清洗');
    expect(store.drafts, isEmpty);
    expect(t.takeException(), isNull);
  });

  test('修订已记录的步骤名称和计划参数不会改写原始工艺或另一片样品', () async {
    await save();
    final first = plan.tasks.first;
    await w().customize(
      a.id,
      FlowPlan(
        name: plan.name,
        stages: [
          FlowStage(
            id: plan.stages.first.id,
            name: '光刻',
            tasks: [
              FlowTask(id: first.id, name: '表面清洗', hint: '附注'),
              ...plan.tasks.skip(1),
            ],
          ),
        ],
      ),
    );
    expect(route().plan!.tasks.first.hint, '附注');
    expect(route().current[first.id]!.step.title, '清洗');
    expect(route().doneCount, 1);
    expect(w().route(b.id).plan!.tasks.first.name, '清洗');
    await expectLater(
      w().customize(
        a.id,
        FlowPlan(
          name: plan.name,
          stages: [
            FlowStage(
              id: plan.stages.first.id,
              name: '光刻',
              tasks: plan.tasks.skip(1).toList(),
            ),
          ],
        ),
      ),
      throwsStateError,
    );
  });

  testWidgets('连续插入到阶段开头和中间，已记步骤与返工历史保持原归属', (t) async {
    t.view.physicalSize = const Size(360, 780);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    for (var i = 0; i < 5; i++) {
      await save();
    }
    await redo();
    final first = route().current[plan.tasks.first.id]!;
    final round = route().rounds.single;
    await t.pumpWidget(
      MaterialApp(
        home: FlowDetail(store: store, project: '器件', sampleId: a.id),
      ),
    );
    await t.pumpAndSettle();
    for (final (position, name) in [
      ('放在模块最前面', '清洗前检查'),
      ('在 1.1 清洗前检查后', '补充观察'),
    ]) {
      await pressNav(t, find.text('添加步骤'));
      await pressNav(t, find.byType(DropdownButtonFormField<int>));
      await pressNav(t, find.text(position).last);
      await t.enterText(find.byType(TextField).first, name);
      await pressNav(t, find.text('确认添加'));
      expect(find.textContaining('　$name').hitTestable(), findsOneWidget);
    }
    expect(route().plan!.tasks.take(2).map((t) => t.name), ['清洗前检查', '补充观察']);
    expect(
      route().plan!.tasks.skip(2).map((t) => t.id),
      plan.tasks.map((t) => t.id),
    );
    expect(route().current[plan.tasks.first.id]!.key, first.key);
    expect(route().rounds.single.toJson(), round.toJson());
    expect(route().doneCount, 1);
    expect(route().next!.name, '清洗前检查');
    expect(t.takeException(), isNull);
  });

  testWidgets('电脑快捷搜索能从首页打开样品，再从样品搜索配方', (t) async {
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    store.saveLibraryItem(FlowItem(kind: FlowKind.recipe, name: '参考配方'));
    await t.pumpWidget(MaterialApp(home: DesktopShell(store: store)));
    Future<void> go(String query) async {
      await t.pumpAndSettle();
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyK);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).last, query);
      await t.pumpAndSettle();
      await pressNav(
        t,
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(ListTile, query),
        ),
      );
    }

    await go('S01');
    expect(find.text('器件  /  S01'), findsOneWidget);
    final task = find.byKey(ValueKey(('record-task', plan.tasks.first.id)));
    await pressNav(t, task);
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyK);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('quick-search')), findsNothing);
    expect(find.byKey(const ValueKey('flow-actual')), findsOneWidget);
    await pressNav(t, task);
    await go('参考配方');
    expect(find.text('编辑 配方'), findsOneWidget);
  });

  test('空模块和未做步骤异常保留在快照，批量修改不改工艺', () async {
    final empty = FlowStage(name: '预留', tasks: []);
    await w().insertModule(a.id, 0, empty);
    final task = plan.tasks.first;
    await w().markPending(a.id, task.id, '需重新检查');
    final ids = {a.id, b.id};
    store.batchLocation(w(), ids, 'A3');
    await w().batchStatus(ids, '外发中', '待测');
    await w().setStatus(a.id, '进行中');
    await save();
    final copy = await LabStore.open(Directory('${base.path}/copy'));
    try {
      await copy.mergeSnapshot(await store.snapshot());
      final replica = FlowWorkspace(copy, '器件');
      expect(replica.samples.every((s) => s.location == 'A3'), isTrue);
      expect(replica.route(b.id).status, '外发中');
      final r = replica.route(a.id);
      expect(r.sheet.modules.first.id, empty.id);
      expect(r.sheet.abnormal(task.id), isTrue);
      expect(r.events.first.link.extra['issueReason'], '需重新检查');
      expect(r.sheet.pendingReason(task.id), isEmpty);
    } finally {
      copy.dispose();
    }
  });
  for (final width in [320.0, 1366.0]) {
    testWidgets('同一起点连续返工两轮，各轮分别折叠，调整模块和步骤不串历史 · $width', (t) async {
      LabPlatform.debugOverride = width < 600
          ? LabPlatform.android
          : LabPlatform.windows;
      addTearDown(() => LabPlatform.debugOverride = null);
      t.view.physicalSize = Size(width, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final stage = plan.stages.first;
      final other = FlowStage(
        name: '测试',
        tasks: [FlowTask(name: '电学测试')],
      );
      await w().insertModule(a.id, 1, other);
      for (var round = 0; round < 2; round++) {
        while (route().next != other.tasks.single) {
          await save();
        }
        await redo();
      }
      expect(route().doneCount, 1);
      final originals = route().events.map((e) => e.step.toJson()).toList();
      expect(originals, hasLength(9));
      final rounds = route().rounds;
      await t.pumpWidget(
        MaterialApp(
          home: FlowDetail(store: store, project: '器件', sampleId: a.id),
        ),
      );
      await t.pumpAndSettle();
      final old = find.textContaining('1.2　匀胶 · 异常');
      final folds = find.text('返工前已做 · 1.3、1.4、1.5（3 步）');
      expect(old, findsNWidgets(2));
      expect(folds, findsNWidgets(2));
      final order = [
        old.first,
        folds.first,
        old.last,
        folds.last,
        find.text('1.2　匀胶'),
        find.text('1.3　前烘'),
        find.text('1.4　曝光'),
        find.text('1.5　显影'),
      ];
      for (var i = 1; i < order.length; i++) {
        expect(
          t.getTopLeft(order[i]).dy,
          greaterThan(t.getTopLeft(order[i - 1]).dy),
        );
      }
      final fold = find.byKey(ValueKey(('fold-round', rounds.last.start)));
      await pressNav(t, fold);
      expect(find.textContaining('前烘 · 第 1 轮返工前'), findsNothing);
      expect(find.textContaining('前烘 · 第 2 轮返工前'), findsOneWidget);
      await pressNav(t, fold);
      await pressNav(t, find.text('调整模块顺序'));
      expect(find.byTooltip('上移 测试'), findsOneWidget);
      expect(find.byTooltip('上移 匀胶'), findsNothing);
      await pressNav(t, find.byTooltip('上移 测试'));
      await pressNav(t, find.text('保存顺序'));
      expect(route().plan!.stages.last.id, stage.id);
      await pressNav(t, find.byKey(ValueKey(('order-steps', stage.id))));
      expect(find.byTooltip('上移 测试'), findsNothing);
      await pressNav(t, find.byTooltip('上移 曝光'));
      await pressNav(t, find.text('保存顺序'));
      expect(route().plan!.stages.last.tasks[2].name, '曝光');
      expect(route().events.map((e) => e.step.toJson()), originals);
      expect(
        route().rounds.map((r) => r.toJson()),
        rounds.map((r) => r.toJson()),
      );
      expect(w().route(b.id).plan!.toJson(), plan.toJson());
      expect(t.takeException(), isNull);
    });
    testWidgets('整段只选本阶段已执行工艺，自定义允许跨阶段同名步骤 at $width', (t) async {
      t.view.physicalSize = Size(width, 680);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final first = FlowStage(
        name: '制备',
        tasks: [
          FlowTask(name: '清洗'),
          FlowTask(name: '处理'),
          FlowTask(name: '检查'),
        ],
      );
      final second = FlowStage(
        name: '复核',
        tasks: [
          FlowTask(name: '清洗'),
          FlowTask(name: '检查'),
        ],
      );
      await w().apply(FlowPlan(name: '跨阶段', stages: [first, second]), {a.id});
      for (final task in [
        second.tasks.last,
        first.tasks.last,
        first.tasks.first,
      ]) {
        await w().append(a.id, [
          LabStep(title: task.name, kind: 'process', sampleIds: [a.id]),
        ], task: task);
      }
      await t.pumpWidget(
        MaterialApp(
          home: FlowDetail(store: store, project: '器件', sampleId: a.id),
        ),
      );
      await t.pumpAndSettle();
      await pressNav(
        t,
        find.byKey(ValueKey(('sample-menu', first.tasks.first.id))),
      );
      await pressNav(t, find.text('再做一次'));
      expect(find.text('已选 2 步'), findsOneWidget);
      await pressNav(t, find.text('确认再做'));
      expect(route().current.keys, [second.tasks.last.id]);
      expect(route().pendingRework, {
        first.tasks.first.id,
        first.tasks.last.id,
      });
      await pressNav(t, find.text('更多'));
      await pressNav(t, find.text('撤销上次再做'));
      await pressNav(
        t,
        find.byKey(ValueKey(('sample-menu', first.tasks.first.id))),
      );
      await pressNav(t, find.text('再做一次'));
      await pressNav(t, find.text('全选后续'));
      expect(find.text('已选 3 步'), findsOneWidget);
      await pressNav(
        t,
        find.byKey(
          ValueKey(('rework', route().current[first.tasks.last.id]!.key)),
        ),
      );
      expect(find.text('已选 2 步'), findsOneWidget);
      final reason = find.byKey(const ValueKey('rework-reason'));
      await t.ensureVisible(reason);
      await t.enterText(reason, '跨阶段核对');
      if (width < 600) {
        t.view.viewInsets = const FakeViewPadding(bottom: 300);
        await t.pumpAndSettle();
      }
      await pressNav(t, find.text('确认再做'));
      expect(route().rounds.single.reason, '跨阶段核对');
      expect(route().current.keys, [first.tasks.last.id]);
      expect(route().pendingRework, {
        first.tasks.first.id,
        second.tasks.last.id,
      });
      expect(t.takeException(), isNull);
    });

    testWidgets('在 7.2 后插入，结果检查和草稿一起顺延到 7.4 at $width', (t) async {
      t.view.physicalSize = Size(width, 780);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final stage = FlowStage(
        name: '源漏掺杂',
        tasks: [
          for (final name in ['窗口确认', '掺杂处理', '结果检查']) FlowTask(name: name),
        ],
      );
      final basePlan = FlowPlan(
        name: '七阶段',
        stages: [
          for (var i = 1; i < 7; i++)
            FlowStage(
              name: '阶段 $i',
              tasks: [FlowTask(name: '准备 $i')],
            ),
          stage,
        ],
      );
      await w().apply(basePlan, {a.id, b.id});
      // Exercise both the 0/3 state and a stage with two saved steps.
      final completed = width < 600 ? 8 : 6;
      for (var i = 0; i < completed; i++) {
        await save();
      }
      await t.pumpWidget(
        MaterialApp(
          home: FlowDetail(store: store, project: '器件', sampleId: a.id),
        ),
      );
      await t.pumpAndSettle();
      final original = stage.tasks.last;
      final record = find.byKey(ValueKey(('record-task', original.id)));
      await t.scrollUntilVisible(record, 250);
      await pressNav(t, record);
      await t.enterText(find.byKey(const ValueKey('flow-actual')), '原检查草稿');
      await t.pumpAndSettle();
      await pressNav(t, record);
      final before = w().book!;
      await pressNav(t, find.text('添加步骤'));
      final picker = find.byType(DropdownButtonFormField<int>);
      expect(picker, findsOneWidget);
      if (completed == 8)
        expect(find.textContaining('新增为 7.3'), findsOneWidget);
      await t.enterText(find.byType(TextField).first, '补充检查');
      await pressNav(t, picker);
      await pressNav(t, find.text('在 7.2 掺杂处理后').last);
      expect(find.textContaining('新增为 7.3'), findsOneWidget);
      expect(find.textContaining('顺延为 7.4'), findsOneWidget);
      await pressNav(t, find.text('确认添加'));
      final tasks = route().plan!.stages.last.tasks;
      final added = tasks[2];
      expect(tasks.map((e) => e.name), ['窗口确认', '掺杂处理', '补充检查', '结果检查']);
      expect(tasks.map((e) => e.id), [
        stage.tasks[0].id,
        stage.tasks[1].id,
        added.id,
        original.id,
      ]);
      expect(route().doneCount, completed);
      expect(
        route().next!.id,
        completed == 8 ? added.id : stage.tasks.first.id,
      );
      expect(w().route(b.id).plan!.stages.last.tasks.length, 3);
      expect(w().plans.last.stages.last.tasks.length, 3);
      expect(
        w().book!.steps.map((e) => e.toJson()),
        before.steps.map((e) => e.toJson()),
      );
      expect(find.text('7.3　补充检查').hitTestable(), findsOneWidget);
      await pressNav(t, find.text('7.3　补充检查'));
      expect(find.text('原检查草稿'), findsNothing);
      await t.enterText(find.byKey(const ValueKey('flow-actual')), '只记新增步骤');
      await pressNav(t, find.text('完成'));
      expect(route().current[added.id]!.step.fields['实际参数'], '只记新增步骤');
      await pressNav(t, find.text('7.4　结果检查'));
      expect(find.text('原检查草稿'), findsOneWidget);
      await pressNav(t, find.text('完成'));
      expect(route().current[original.id]!.step.fields['实际参数'], '原检查草稿');
      expect(store.drafts, isEmpty);
      expect(t.takeException(), isNull);
    });

    testWidgets('完成检查后在原阶段添加 2.4，仅影响当前样品 at $width', (t) async {
      t.view.physicalSize = Size(width, 780);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final stage = FlowStage(
        name: '有源区定义',
        tasks: [
          for (final name in ['有源区光刻', '图形转移', '表面检查']) FlowTask(name: name),
        ],
      );
      final basePlan = FlowPlan(name: '器件流程', stages: [...plan.stages, stage]);
      await w().apply(basePlan, {a.id, b.id});
      for (var i = 0; i < basePlan.tasks.length; i++) {
        await save();
      }
      expect(route().next, isNull);
      final original = w().book!;
      await t.pumpWidget(
        MaterialApp(
          home: FlowDetail(store: store, project: '器件', sampleId: a.id),
        ),
      );
      await t.pumpAndSettle();
      await pressNav(t, find.text('有源区定义'));
      final add = find.text('添加步骤');
      await pressNav(t, add);
      expect(find.textContaining('2.4'), findsOneWidget);
      await pressNav(t, find.text('确认添加'));
      expect(find.text('请填写步骤名称。'), findsOneWidget);
      await pressNav(t, find.text('取消'));
      expect(w().book!.revision, original.revision);
      await pressNav(t, add);
      await t.enterText(find.byType(TextField).first, '显微复检');
      await t.enterText(find.byType(TextField).last, '边缘缺陷');
      await pressNav(t, find.text('确认添加'));
      final added = route().plan!.stages.last.tasks.last;
      expect(added.name, '显微复检');
      expect(added.hint, '边缘缺陷');
      expect(route().next!.id, added.id);
      expect(route().plan!.stages.last.id, stage.id);
      expect(route().plan!.tasks.map((t) => t.id), [
        ...basePlan.tasks.map((t) => t.id),
        added.id,
      ]);
      expect(route().doneCount, basePlan.tasks.length);
      expect(w().route(b.id).plan!.stages.last.tasks.length, 3);
      expect(w().plans.last.stages.last.tasks.length, 3);
      expect(
        w().book!.steps.map((s) => s.toJson()),
        original.steps.map((s) => s.toJson()),
      );
      expect(find.textContaining('3 / 4 步'), findsOneWidget);
      await pressNav(t, find.text('2.4　显微复检'));
      await t.enterText(find.byKey(const ValueKey('flow-actual')), '边缘正常');
      await pressNav(t, find.text('完成'));
      expect(route().current[added.id]!.step.fields['实际参数'], '边缘正常');
      expect(route().next, isNull);
      expect(find.textContaining('4 / 4 步'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('任意步骤可以跨阶段记录、修改和补填原先空缺的参数 at $width', (t) async {
      t.view.physicalSize = Size(width, 780);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final later = FlowTask(name: '检查');
      await w().customize(
        a.id,
        FlowPlan(
          name: '验证',
          stages: [
            ...plan.stages,
            FlowStage(name: '复核', tasks: [later]),
          ],
        ),
      );
      await t.pumpWidget(
        MaterialApp(
          home: FlowDetail(store: store, project: '器件', sampleId: a.id),
        ),
      );
      await t.pumpAndSettle();
      await t.scrollUntilVisible(find.text('复核'), 240);
      await pressNav(t, find.text('复核'));
      await pressNav(t, find.textContaining('2.1　检查'));
      await t.enterText(find.byKey(const ValueKey('flow-note')), '先记现象');
      await pressNav(t, find.text('完成'));
      expect(route().doneCount, 1);
      expect(route().next!.name, '清洗');
      final before = route().current[later.id]!.step;
      await pressNav(t, find.byKey(ValueKey(('record-task', later.id))));
      final actual = find.byKey(const ValueKey('flow-actual'));
      await t.enterText(actual, '补填 25');
      await pressNav(t, find.byKey(ValueKey(('record-task', later.id))));
      final after = route().current[later.id]!.step;
      expect(after.fields['实际参数'], '补填 25');
      expect(after.note, before.note);
      expect(after.id, before.id);
      expect(after.enteredAt, before.enteredAt);
      expect(route().doneCount, 1);
      expect(
        store.historyFor(w().book!.id).first.steps.single.note,
        before.note,
      );
      await t.scrollUntilVisible(find.textContaining('1.2　匀胶'), -240);
      await pressNav(t, find.textContaining('1.2　匀胶'));
      await t.enterText(find.byKey(const ValueKey('flow-actual')), 'A');
      await pressNav(t, find.text('完成'));
      expect(route().doneCount, 2);
      expect(route().next!.name, '清洗');
      expect(t.takeException(), isNull);
    });

    testWidgets(
      'Project home at $width keeps update access and routes to the sample',
      (t) async {
        LabPlatform.debugOverride = width < 600
            ? LabPlatform.android
            : LabPlatform.windows;
        addTearDown(() => LabPlatform.debugOverride = null);
        t.view.physicalSize = Size(width, 780);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        await t.pumpWidget(
          MaterialApp(
            home: ListenableBuilder(
              listenable: store,
              builder: (_, _) => width < 600
                  ? MobileShell(store: store)
                  : DesktopShell(store: store),
            ),
          ),
        );
        await t.pumpAndSettle();
        if (width < 600) {
          await pressNav(t, find.byTooltip('器件'));
          await t.pumpAndSettle();
          expect(find.byTooltip('检查更新'), findsOneWidget);
        } else {
          expect(find.text('检查更新'), findsOneWidget);
          await pressNav(t, find.byTooltip('器件'));
        }
        expect(find.textContaining('样品列表 ·'), findsOneWidget);
        await t.tap(find.text('S01').first);
        await t.pumpAndSettle();
        expect(
          find.byKey(ValueKey(('record-task', plan.tasks.first.id))),
          findsOneWidget,
        );
        expect(t.takeException(), isNull);
      },
    );
    testWidgets('单步和跳选返工只重做勾选的工艺，允许撤销 at $width', (t) async {
      t.view.physicalSize = Size(width, 720);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.runAsync(() async {
        for (var i = 0; i < 5; i++) {
          await save(shared: true);
        }
      });
      await t.pumpWidget(
        MaterialApp(
          home: FlowDetail(store: store, project: '器件', sampleId: a.id),
        ),
      );
      await t.pumpAndSettle();
      final original = route().active.map((e) => e.key).toList();
      Future<void> redoSecond() async {
        await pressNav(t, find.byTooltip('调整本片步骤：匀胶'));
        await pressNav(t, find.text('再做一次'));
        await pressNav(t, find.text('仅当前步骤'));
      }

      await redoSecond();
      await pressNav(t, find.text('确认再做'));
      expect(route().rounds.single.keys, [original[1]]);
      expect(route().doneCount, 4);
      expect(find.text('待返工'), findsOneWidget);
      await pressNav(t, find.text('更多'));
      await pressNav(t, find.text('撤销上次再做'));
      expect(route().doneCount, 5);
      await redoSecond();
      await pressNav(t, find.byKey(ValueKey(('rework', original[3]))));
      await pressNav(t, find.text('取消'));
      expect(route().rounds, isEmpty);
      await redoSecond();
      await pressNav(t, find.byKey(ValueKey(('rework', original[3]))));
      await pressNav(t, find.text('确认再做'));
      expect(route().rounds.single.keys, [original[1], original[3]]);
      expect(route().doneCount, 3);
      expect(find.text('待返工'), findsOneWidget);
      expect(find.text('待重做'), findsOneWidget);
      expect(find.text('1.3　前烘'), findsOneWidget);
      expect(find.text('1.5　显影'), findsOneWidget);
      expect(find.text('匀胶返工前完成'), findsNWidgets(2));
      expect(w().route(b.id).doneCount, 5);
      expect(t.takeException(), isNull);
    });
    testWidgets('Record, fold past executions, reopen one and redo at $width', (
      t,
    ) async {
      t.view.physicalSize = Size(width, 780);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.runAsync(() async {
        for (int i = 0; i < 5; i++) {
          await save();
        }
      });
      await t.pumpWidget(
        MaterialApp(
          home: FlowDetail(store: store, project: '器件', sampleId: a.id),
        ),
      );
      await t.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await tap(find.byTooltip('调整本片步骤：匀胶'));
      await tap(find.text('再做一次'));
      expect(find.text('已选 4 步'), findsOneWidget);
      await tap(find.text('确认再做'));
      expect(route().doneCount, 1);
      final fold = find.text('返工前已做 · 1.3、1.4、1.5（3 步）');
      final history = find.textContaining('1.2　匀胶 · 异常');
      expect(t.getTopLeft(history).dy, lessThan(t.getTopLeft(fold).dy));
      expect(
        t.getTopLeft(fold).dy,
        lessThan(t.getTopLeft(find.text('1.2　匀胶')).dy),
      );
      expect(find.textContaining('前烘 · 第 1 轮返工前'), findsNothing);
      await tap(fold);
      expect(find.textContaining('前烘 · 第 1 轮返工前'), findsOneWidget);
      await tap(fold);
      await tap(find.byKey(ValueKey(('record-task', plan.tasks[1].id))));
      await t.enterText(find.byKey(const ValueKey('flow-actual')), '3000 rpm');
      await pressNav(t, find.text('完成'));
      expect(route().doneCount, 2);
      expect(store.drafts, isEmpty);
      await tap(find.text('1.2　匀胶'));
      await tap(find.text('已复查，确认恢复正常'));
      expect(find.text('已恢复'), findsOneWidget);
      await tap(find.text('记录详情与附件'));
      await pressNav(t, find.byTooltip('记录操作'));
      await tap(find.text('历次对比'));
      expect(find.textContaining('3000 rpm'), findsWidgets);
      expect(find.textContaining('初次数据'), findsWidgets);
      expect(t.takeException(), isNull);
    });
  }
}
