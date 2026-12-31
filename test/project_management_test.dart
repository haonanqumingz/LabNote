import 'dart:io';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/desktop.dart';
import 'package:labnote/flow.dart';
import 'package:labnote/lab_platform.dart';
import 'package:labnote/mobile.dart';
import 'package:labnote/model.dart';
import 'package:labnote/backup.dart';
import 'navigation.dart';

void main() {
  late Directory root;
  late LabStore store;
  late LabSample a, b;
  late FlowPlan plan;
  FlowWorkspace w([String name = '光刻']) => FlowWorkspace(store, name);
  setUp(() async {
    root = await Directory.systemTemp.createTemp('labnote-management-');
    store = await LabStore.open(Directory('${root.path}/a'));
    a = LabSample(label: 'S01');
    b = LabSample(label: 'S02');
    plan = FlowPlan(
      name: '方案',
      stages: [
        FlowStage(
          name: '准备',
          tasks: [
            FlowTask(name: '清洗'),
            FlowTask(name: '检查'),
          ],
        ),
      ],
    );
    await w().create('目标');
    await w().addSamples([a, b], plan: plan);
  });
  tearDown(() async {
    store.dispose();
    await root.delete(recursive: true);
  });
  Future<void> shared() async {
    await w().append(a.id, [
      LabStep(kind: 'process', title: '共同清洗', sampleIds: [a.id, b.id]),
    ], task: plan.tasks.first);
    await w().append(a.id, [
      LabStep(kind: 'process', title: '单片检查', sampleIds: [a.id]),
    ], task: plan.tasks.last);
    final route = w().route(a.id);
    await w().rework(
      a.id,
      route.events.first,
      '残留',
      selectedKeys: {route.events.first.key},
    );
  }

  test('项目改名、归档、分组删除、恢复和跨设备同步覆盖独立实验及分组', () async {
    await shared();
    final peer = await LabStore.open(Directory('${root.path}/peer'));
    addTearDown(peer.dispose);
    await store.save(LabRecord(title: '旧实验', project: '光刻', participants: [a]));
    await store.save(
      LabRecord(title: '实验分组 · 对比', project: '光刻', participants: [a, b]),
    );
    await peer.mergeSnapshot(await store.snapshot());
    final old = w();
    store.editProject(
      old,
      name: '改进',
      goal: '新目的',
      color: 0xff123456,
      archived: true,
    );
    expect(() => store.deleteProject(old), throwsStateError);
    expect(store.activeProjects, isEmpty);
    expect(store.archivedProjects, {'改进'});
    expect(w('改进').goal, '新目的');
    expect(w('改进').records, hasLength(3));
    await w('改进').setStatus(a.id, '暂停');
    expect(w('改进').data.archived, isTrue);
    expect(w('改进').data.color, 0xff123456);
    await peer.mergeSnapshot(await store.snapshot());
    expect(peer.archivedProjects, {'改进'});
    store.deleteProject(w('改进'));
    expect(store.records, isEmpty);
    expect(store.trashCount, 1);
    await peer.mergeSnapshot(await store.snapshot());
    expect(peer.records, isEmpty);
    await peer.setDeleted(peer.trashEntries.single, false);
    await store.mergeSnapshot(await peer.snapshot());
    expect(w('改进').records, hasLength(3));
    expect(w('改进').route(a.id).rounds.single.reason, '残留');
  });
  test('样品编辑、母片循环检查、编号冲突、方案复制', () async {
    await shared();
    final peer = await LabStore.open(Directory('${root.path}/peer'));
    addTearDown(peer.dispose);
    await peer.mergeSnapshot(await store.snapshot());
    store.editSample(
      w(),
      a.edit(
        label: '新编号',
        batch: '1',
        material: 'Si',
        parentId: b.id,
        notes: '正面',
      ),
    );
    expect(
      () => store.editSample(w(), b.edit(parentId: a.id)),
      throwsStateError,
    );
    expect(() => store.editSample(w(), b.edit(label: '新编号')), throwsStateError);
    expect(w().samples.last.parentId, isNull);
    await peer.mergeSnapshot(await store.snapshot());
    final changed = FlowWorkspace(peer, '光刻').samples.first;
    expect(changed.parentId, b.id);
    expect(changed.notes, '正面');
    expect(changed.aliases, ['S01']);
    expect(changed.material, 'Si');
    expect(changed.batch, '1');
    await store.copySamplePlan(w(), changed, '副片');
    final copy = w().samples.last;
    expect(copy.id, isNot(a.id));
    expect(w().route(copy.id).doneCount, 0);
    expect(w().route(copy.id).plan!.tasks, hasLength(2));
    expect(w().route(copy.id).events, isEmpty);
    expect(w().route(a.id).rounds, hasLength(1));
  });
  test('样品跨项目移动、共同工艺、选择性返工及回收站保留独立历史', () async {
    await shared();
    await w('另一个').create('');
    store.moveSample(w(), a, '另一个');
    expect(w().samples.single.id, b.id);
    expect(w().route(b.id).events.single.step.sampleIds, [b.id]);
    expect(w('另一个').route(a.id).events, hasLength(2));
    expect(w('另一个').route(a.id).rounds, hasLength(1));
    store.moveSample(w('另一个'), a, '光刻');
    expect(w().book!.steps, hasLength(2));
    expect(w().book!.steps.first.sampleIds, unorderedEquals([a.id, b.id]));
    store.deleteSample(w(), a);
    expect(store.trashCount, 1);
    expect(w().route(b.id).doneCount, 1);
    final record = w().book!;
    final step = record.steps.single;
    await store.save(
      record.edit(
        steps: [
          LabStep.fromJson({...step.toJson(), 'title': '其他片已修改'}),
        ],
      ),
    );
    await store.setDeleted(store.trashEntries.single, false);
    expect(w().route(a.id).events.first.step.title, '共同清洗');
    expect(
      w().route(a.id).rounds.single.keys.single,
      w().route(a.id).events.first.key,
    );
    expect(w().route(b.id).events.single.step.title, '其他片已修改');
    expect(store.trashCount, 0);
  });
  test('带附件的样品从旧实验与方案共同删除，备份、同步及恢复后仍可读', () async {
    final file = await File('${root.path}/test.jpg').writeAsBytes([1, 2, 3, 4]);
    final name = await store.importFile(file);
    await shared();
    await store.save(
      LabRecord(
        title: '独立实验',
        project: '光刻',
        participants: [a, b],
        steps: [
          LabStep(title: '照片', sampleIds: [a.id], files: [name]),
        ],
      ),
    );
    final peer = await LabStore.open(Directory('${root.path}/peer'));
    addTearDown(peer.dispose);
    await peer.mergeSnapshot(await store.snapshot());
    store.deleteSample(w(), a);
    expect(w().samples.single.id, b.id);
    expect(store.trashEntries, hasLength(1));
    expect(store.trash, hasLength(2));
    store.editProject(w(), name: '新项目', goal: '', color: 0);
    await peer.mergeSnapshot(await store.snapshot());
    expect(peer.trashEntries, hasLength(1));
    final restored = await LabStore.open(Directory('${root.path}/restored'));
    addTearDown(restored.dispose);
    final backup = await createBackup(store, root);
    expect((await verifyBackup(backup)).attachments, 1);
    await restoreBackup(restored, backup);
    await restored.setDeleted(restored.trashEntries.single, false);
    expect(FlowWorkspace(restored, '新项目').route(a.id).events, hasLength(3));
    expect(await restored.mediaIsValid(name, force: true), isTrue);
    await peer.setDeleted(peer.trashEntries.single, false);
    await store.mergeSnapshot(await peer.snapshot());
    expect(w('新项目').route(a.id).events, hasLength(3));
    expect(await store.mediaIsValid(name, force: true), isTrue);
    expect(store.trash, isEmpty);
    store.dispose();
    store = await LabStore.open(Directory('${root.path}/a'));
    expect(w('新项目').route(a.id).events, hasLength(3));
  });
  test('改名和移动带走单片草稿，删除再恢复不会覆盖同编号的其他样品', () async {
    String key(String name) =>
        'flow.' +
        jsonEncode([
          name,
          a.id,
          ['', ''],
          true,
          false,
        ]);
    final raw = jsonEncode({
      'samples': [a.id],
      'text': {'note': '未保存的观察'},
      'files': [],
    });
    store.writeDraft(key('光刻'), raw);
    store.editProject(w(), name: '更名', goal: '', color: 0);
    expect(store.readDraft(key('更名')), raw);
    await w('项目二').create('测试');
    store.moveSample(w('更名'), a, '项目二');
    expect(store.readDraft(key('项目二')), raw);
    store.deleteSample(w('项目二'), a);
    final deleted = store.trashEntries.single;
    await w('项目二').addSamples([LabSample(label: 's01')]);
    await expectLater(store.setDeleted(deleted, false), throwsStateError);
    expect(store.trashCount, 1);
    expect(w('项目二').samples.single.id, isNot(a.id));
  });
  test('单片独立实验和共同记录一起恢复，其他样品的改动仍保留', () async {
    await shared();
    final old = LabRecord(
      project: '光刻',
      title: '单片旧实验',
      participants: [a],
      steps: [
        LabStep(title: '原始测量', sampleIds: [a.id]),
      ],
    );
    await store.save(old);
    store.deleteSample(w(), a);
    expect(w().records, hasLength(1));
    final book = w().book!;
    await store.save(
      book.edit(
        steps: [
          LabStep.fromJson({...book.steps.single.toJson(), 'note': '仅另一片更正'}),
        ],
      ),
    );
    final backup = await createBackup(store, root);
    final peer = await LabStore.open(Directory('${root.path}/restored'));
    addTearDown(peer.dispose);
    await restoreBackup(peer, backup);
    await peer.setDeleted(peer.trashEntries.single, false);
    final restored = FlowWorkspace(peer, '光刻');
    expect(restored.records.map((r) => r.id), contains(old.id));
    expect(restored.route(a.id).events.first.step.note, isEmpty);
    expect(restored.route(b.id).events.single.step.note, '仅另一片更正');
    expect(restored.route(a.id).rounds.single.reason, '残留');
  });
  for (final phone in [false, true]) {
    testWidgets('归档、取消归档、删除整个项目与恢复 phone=$phone', (t) async {
      LabPlatform.debugOverride = phone
          ? LabPlatform.android
          : LabPlatform.windows;
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = phone
          ? const Size(360, 720)
          : const Size(1280, 820);
      addTearDown(() {
        LabPlatform.debugOverride = null;
        t.view.reset();
      });
      await t.pumpWidget(
        MaterialApp(
          home: ListenableBuilder(
            listenable: store,
            builder: (_, _) =>
                phone ? MobileShell(store: store) : DesktopShell(store: store),
          ),
        ),
      );
      await t.pumpAndSettle();
      Future<void> tap(String label) => pressNav(t, find.text(label));
      Future<void> menu() => pressNav(t, find.byTooltip('管理项目 光刻'));
      if (phone)
        await pressNav(t, find.widgetWithText(NavigationDestination, '项目'));
      await menu();
      await tap('归档项目');
      await pressNav(t, find.widgetWithText(FilledButton, '归档项目'));
      expect(store.activeProjects, isEmpty);
      expect(find.text('已归档项目'), findsOneWidget);
      await tap('已归档项目');
      await menu();
      await tap('取消归档');
      await pressNav(t, find.widgetWithText(FilledButton, '取消归档'));
      expect(store.activeProjects, {'光刻'});
      await menu();
      await tap('删除项目');
      expect(find.textContaining('2 片样品'), findsWidgets);
      await tap('移入回收站');
      expect(store.activeProjects, isEmpty);
      await openSettings(t);
      await tap('回收站');
      await tap('恢复');
      expect(w().samples, hasLength(2));
      await t.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('编辑项目、样品、确认删除和回收站恢复 phone=$phone', (t) async {
      LabPlatform.debugOverride = phone
          ? LabPlatform.android
          : LabPlatform.windows;
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = phone
          ? const Size(320, 660)
          : const Size(1280, 820);
      addTearDown(() {
        LabPlatform.debugOverride = null;
        t.view.reset();
      });
      await t.pumpWidget(
        MaterialApp(
          home: ListenableBuilder(
            listenable: store,
            builder: (_, _) =>
                phone ? MobileShell(store: store) : DesktopShell(store: store),
          ),
        ),
      );
      await t.pumpAndSettle();
      Future<void> tap(String label) => pressNav(t, find.text(label));
      if (phone) {
        await pressNav(t, find.widgetWithText(NavigationDestination, '项目'));
        final project = find.byKey(const ValueKey(('project', '光刻')));
        await t.scrollUntilVisible(
          project,
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await t.pumpAndSettle();
        await t.longPress(project);
        await t.pumpAndSettle();
      } else {
        await pressNav(t, find.byTooltip('管理项目 光刻'));
      }
      await tap('编辑项目');
      await t.enterText(
        find
            .descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(TextField),
            )
            .first,
        '改进',
      );
      await tap('保存修改');
      expect(w('改进').samples.length, 2);
      await pressNav(t, find.byKey(const ValueKey(('project', '改进'))));
      await pressNav(t, find.byTooltip('管理样品 S01'));
      await tap('编辑样品');
      await t.enterText(
        find
            .descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(TextField),
            )
            .first,
        'A01',
      );
      await tap('保存修改');
      expect(w('改进').samples.first.label, 'A01');
      await pressNav(t, find.byTooltip('管理样品 A01'));
      await tap('删除样品');
      await tap('取消');
      expect(store.trashCount, 0);
      await pressNav(t, find.byTooltip('管理样品 A01'));
      await tap('删除样品');
      await tap('移入回收站');
      expect(store.trashCount, 1);
      if (phone) {
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
      }
      await openSettings(t);
      await tap('回收站');
      await tap('恢复');
      expect(w('改进').samples.map((s) => s.label), contains('A01'));
      expect(store.trashCount, 0);
      await t.pumpWidget(const SizedBox.shrink());
    });
  }
}
