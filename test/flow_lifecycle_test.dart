import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/backup.dart';
import 'package:labnote/flow.dart';
import 'package:labnote/flow_projects.dart';
import 'package:labnote/lab_platform.dart';
import 'package:labnote/migration.dart';
import 'package:labnote/model.dart';
import 'package:labnote/report.dart';
import 'package:labnote/sample_lineage.dart';
import 'package:sqlite3/sqlite3.dart';

import 'navigation.dart';

void main() {
  late Directory root;
  late LabStore store;
  late LabSample a, b;
  late FlowTask first, second;
  const project = '器件';
  const metadata = {
    'nested': [
      1,
      null,
      {'field': '保留'},
    ],
  };
  FlowWorkspace w() => FlowWorkspace(store, project);
  SampleRoute route() => w().route(a.id);
  LabStep step(FlowTask task, List<String> ids) =>
      LabStep(kind: 'process', title: task.name, sampleIds: ids);
  setUp(() async {
    LabPlatform.debugOverride = LabPlatform.windows;
    root = await Directory.systemTemp.createTemp('labnote-lifecycle-');
    store = await LabStore.open(Directory('${root.path}/working'));
    a = LabSample.fromJson({
      ...LabSample(label: 'S01').toJson(),
      'future': metadata,
    });
    b = LabSample(label: 'S02');
    first = FlowTask(name: '清洗', params: [const FlowParam('时间', '55', 's')]);
    second = FlowTask(name: '检查');
    await w().create('测试');
    await w().addSamples(
      [a, b],
      plan: FlowPlan(
        name: '流程',
        stages: [
          FlowStage(name: '准备', tasks: [first, second]),
        ],
      ),
    );
  });
  tearDown(() async {
    store.dispose();
    LabPlatform.debugOverride = null;
    await root.delete(recursive: true);
  });

  test('跳过不生成记录，阻止误记共同工艺、移除和覆盖已有记录，恢复后可执行', () async {
    await w().setSkipped(a.id, first.id, '  对照组  ');
    expect(route().next!.id, second.id);
    expect(route().state.skipped[first.id], '对照组');
    expect(route().events, isEmpty);
    expect(route().doneCount, 0);
    expect(route().handledCount, 1);
    await expectLater(w().removePending(a.id, first.id), throwsStateError);
    await expectLater(
      w().append(b.id, [
        step(first, [b.id, a.id]),
      ], task: first),
      throwsStateError,
    );
    expect(w().route(b.id).events, isEmpty);
    await w().append(a.id, [
      step(second, [a.id]),
    ], task: second);
    expect(route().stageCount, 1);
    expect(route().next, isNull);
    await expectLater(w().setSkipped(a.id, second.id, ''), throwsStateError);
    await w().setSkipped(a.id, first.id, null);
    expect(route().next!.id, first.id);
    await w().append(a.id, [
      step(first, [a.id]),
    ], task: first);
    expect(route().doneCount, 2);
  });

  test('跳过需先核对草稿。返工跳过可恢复待返工，撤销后找回状态说明', () async {
    store.writeDraft(flowDraftKey(project, a.id, second.id), '草稿');
    await expectLater(
      w().setSkipped(a.id, second.id, ''),
      throwsFormatException,
    );
    await w().append(a.id, [
      step(first, [a.id]),
    ], task: first);
    await w().setStatus(a.id, '报废', note: '检查时碎片');
    await w().rework(a.id, route().active.single, '补记');
    await w().setSkipped(a.id, first.id, '');
    expect(route().pendingRework, isEmpty);
    expect(route().canUndo, isFalse);
    expect(route().events, hasLength(1));
    await w().setSkipped(a.id, first.id, null);
    expect(route().pendingRework, contains(first.id));
    await w().undo(a.id);
    expect(route().status, '报废');
    expect(route().state.statusNote, '检查时碎片');
    expect(route().doneCount, 1);
  });

  test('仅有跳过项也可导出，单片与仅看差异报告保留原因、转义文本且不冒用预设值', () async {
    await w().setSkipped(a.id, first.id, '对照 <B>');
    SampleProfile profile(LabSample s) => SampleProfile(s, w().records, '');
    final p = profile(a);
    expect(p.process, isEmpty);
    expect(p.hasExport, isTrue);
    expect(p.comparison.first.fields, isEmpty);
    final comparison = SampleComparison([p, profile(b)], onlyChanges: true);
    expect(comparison.rows, hasLength(1));
    for (final ext in ['csv', 'html']) {
      final single = File('${root.path}/single.$ext');
      final multiple = File('${root.path}/multiple.$ext');
      await writeSampleReport(store, p, single);
      await writeComparisonReport(store, comparison, multiple);
      for (final file in [single, multiple]) {
        final text = await file.readAsString();
        expect(text, contains('已跳过'));
        expect(text, contains(ext == 'csv' ? '对照 <B>' : '对照 &lt;B&gt;'));
        if (ext == 'html') expect(text, isNot(contains('<B>')));
      }
      if (ext == 'csv') {
        final csv = await single.readAsLines();
        expect(csv.last.split(','), hasLength(csv.first.split(',').length));
        expect(csv.last, isNot(contains('55')));
      }
    }
  });

  test('批量追加独立的 Module 和 Step，空白片可用，失效选择整批不写入', () async {
    final c = LabSample(label: '空白');
    await w().addSamples([c]);
    final item = store.saveLibraryItem(
      FlowItem(kind: FlowKind.step, name: '显影'),
    );
    final module = store.saveLibraryItem(
      FlowItem(kind: FlowKind.module, name: '图形', children: [item.id]),
    );
    final stale = w();
    await w().setStatus(b.id, '外发中', note: '电镜中心');
    await expectLater(
      stale.appendLibraryItem(module, {a.id, c.id}),
      throwsStateError,
    );
    await expectLater(
      w().appendLibraryItem(module, {a.id, b.id}),
      throwsStateError,
    );
    expect(route().plan!.tasks, hasLength(2));
    expect(w().route(c.id).plan, isNull);
    await w().setSkipped(a.id, first.id, '');
    await w().appendLibraryItem(module, {a.id, c.id});
    expect(route().plan!.stages, hasLength(2));
    expect(
      route().plan!.tasks.last.id,
      isNot(w().route(c.id).plan!.tasks.last.id),
    );
    await w().appendLibraryItem(item, {a.id, c.id});
    expect(route().plan!.stages.last.tasks, hasLength(2));
    expect(route().plan!.tasks.map((t) => t.id).toSet(), hasLength(4));
    expect(route().handledCount, 1);
    expect(w().route(b.id).plan!.tasks, hasLength(2));
  });

  test('保存、同步和再编辑保留样品、步骤、状态、关联与库条目的未知字段', () async {
    store.editSample(w(), a.edit(location: 'A3'));
    final old = store.saveLibraryItem(
      FlowItem.fromJson({
        ...FlowItem(kind: FlowKind.step, name: '检验').toJson(),
        'future': metadata,
      }),
    );
    final saved = store.saveLibraryItem(
      FlowItem(kind: old.kind, id: old.id, name: '终检'),
      previous: old,
    );
    expect(saved.toJson()['future'], metadata);
    final event = LabStep.fromJson({
      ...step(first, [a.id]).toJson(),
      'future': metadata,
    });
    await w().append(a.id, [
      event.withSamples([a.id]),
    ], task: first);
    final book = w().book!;
    final state = FlowState.fromJson({
      ...route().state.toJson(),
      'future': metadata,
      'links': {
        event.id: {
          ...route().state.links[event.id]!.toJson(),
          'future': metadata,
        },
      },
    });
    await store.save(
      book.edit(
        flow: book.flow!.edit(routes: {...book.flow!.routes, a.id: state}),
      ),
    );
    await w().setSkipped(a.id, second.id, '免检');
    await w().setStatus(a.id, '外发中', note: '电镜中心');
    final peer = await LabStore.open(Directory('${root.path}/peer'));
    try {
      await peer.mergeSnapshot(await store.snapshot());
      final copy = FlowWorkspace(peer, project);
      final s = copy.samples.firstWhere((x) => x.id == a.id);
      expect(s.location, 'A3');
      expect(s.toJson()['future'], metadata);
      final r = copy.route(a.id);
      expect(r.state.statusNote, '电镜中心');
      expect(r.state.skipped[second.id], '免检');
      expect(r.state.toJson()['future'], metadata);
      expect(r.events.single.step.toJson()['future'], metadata);
      expect(r.events.single.link.toJson()['future'], metadata);
      expect(peer.libraryItem(old.id)!.toJson()['future'], metadata);
      await copy.setStatus(a.id, '进行中');
      await store.mergeSnapshot(await peer.snapshot());
      expect(route().state.statusNote, isEmpty);
      expect(route().state.toJson()['future'], metadata);
    } finally {
      peer.dispose();
    }
  });

  test('备份校验和恢复后保留位置、当前说明、跳过与未知数据', () async {
    store.editSample(w(), a.edit(location: '样品柜 A3'));
    await w().setSkipped(a.id, first.id, '免做');
    await w().setStatus(a.id, '外发中', note: '送测');
    final backup = await createBackup(store, root);
    await verifyBackup(backup);
    final restored = await LabStore.open(Directory('${root.path}/restored'));
    try {
      await restoreBackup(restored, backup);
      final copy = FlowWorkspace(restored, project);
      final sample = copy.samples.firstWhere((s) => s.id == a.id);
      expect(sample.location, '样品柜 A3');
      expect(sample.toJson()['future'], metadata);
      expect(copy.route(a.id).state.skipped[first.id], '免做');
      expect(copy.route(a.id).state.statusNote, '送测');
    } finally {
      restored.dispose();
    }
  });

  test('首次升级优先复制 v8，旧库不变，二次打开保留新增状态', () async {
    final source = Directory('${root.path}/notebook-v8');
    final old = await LabStore.open(source);
    await old.mergeSnapshot(await store.snapshot());
    old.writeDraft('step.x', '保留草稿');
    old.dispose();
    final path = '${source.path}/labnote.db';
    final db = sqlite3.open(path);
    db.execute('PRAGMA user_version=8');
    db.close();
    await Directory('${root.path}/notebook-v7').create();
    final upgraded = await openApplicationNotebook(root);
    try {
      expect(upgraded.readDraft('step.x'), '保留草稿');
      await FlowWorkspace(upgraded, project).setSkipped(a.id, first.id, '免做');
    } finally {
      upgraded.dispose();
    }
    final reopened = await openApplicationNotebook(root);
    try {
      expect(
        FlowWorkspace(reopened, project).route(a.id).state.skipped[first.id],
        '免做',
      );
    } finally {
      reopened.dispose();
    }
    final check = sqlite3.open(path, mode: OpenMode.readOnly);
    expect(check.select('PRAGMA user_version').single.values.first, 8);
    check.close();
  });

  testWidgets('Windows 项目页筛选与批量追加，步骤菜单跳过并恢复', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1280, 960);
    addTearDown(t.view.reset);
    store.saveLibraryItem(FlowItem(kind: FlowKind.step, name: '抽检'));
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FlowProjects(store: store, initialProject: project),
        ),
      ),
    );
    await t.pumpAndSettle();
    Future<void> tap(String label) => pressNav(t, find.text(label));
    await pressNav(t, find.byTooltip('更改 S02 的状态'));
    await tap('外发中');
    await t.enterText(find.byType(TextField).last, '电镜中心');
    await tap('保存状态');
    expect(w().route(b.id).state.statusNote, '电镜中心');
    await pressNav(t, find.byTooltip('筛选样品状态'));
    await tap('进行中 · 1');
    expect(find.text('S02'), findsNothing);
    await tap('批量追加工艺');
    await tap('选择 步骤');
    await tap('抽检');
    await pressNav(t, find.widgetWithText(CheckboxListTile, 'S01'));
    await tap('确认追加');
    expect(route().plan!.tasks.last.name, '抽检');
    expect(w().route(b.id).plan!.tasks.last.name, '检查');
    await tap('S01');
    await pressNav(t, find.byKey(ValueKey(('sample-menu', first.id))));
    await tap('跳过此步');
    await t.enterText(find.byType(TextField).last, '对照片');
    await tap('确认跳过');
    expect(find.text('已跳过 · 对照片'), findsOneWidget);
    await pressNav(t, find.byKey(ValueKey(('sample-menu', first.id))));
    await tap('恢复待做');
    expect(route().state.skipped, isEmpty);
  });
}
