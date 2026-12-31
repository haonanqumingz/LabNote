import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/backup.dart';
import 'package:labnote/flow.dart';
import 'package:labnote/flow_projects.dart';
import 'package:labnote/lab_platform.dart';
import 'package:labnote/model.dart';
import 'package:labnote/report.dart';
import 'package:labnote/sample_lineage.dart';
import 'navigation.dart';

void main() {
  const project = '器件';
  late Directory root;
  late LabStore store;
  late LabSample wafer, peer;
  late FlowPlan plan;
  FlowWorkspace w([String name = project]) => FlowWorkspace(store, name);
  SampleRoute route(LabSample s) => w().route(s.id);
  SampleProfile profile(LabSample s) => SampleProfile(s, w().records, '');
  const children = [
    (label: 'S01-A', location: 'A3'),
    (label: 'S01-B', location: '送测'),
  ];
  Future<List<LabSample>> split() => w().splitSample(wafer.id, children);
  setUp(() async {
    LabPlatform.debugOverride = LabPlatform.windows;
    root = await Directory.systemTemp.createTemp('labnote-split-');
    store = await LabStore.open(Directory('${root.path}/db'));
    wafer = LabSample(
      label: 'S01',
      material: 'Si',
      batch: 'B',
      location: '1号柜',
    );
    peer = LabSample(label: 'S02');
    plan = FlowPlan(
      name: '器件工艺',
      stages: [
        FlowStage(
          name: '制备',
          tasks: [
            FlowTask(name: '清洗'),
            FlowTask(name: '钝化'),
            FlowTask(name: '检查'),
            FlowTask(name: '退火'),
          ],
        ),
      ],
    );
    await w().create('分片测试');
    await w().addSamples([wafer, peer], plan: plan);
  });
  tearDown(() async {
    store.dispose();
    LabPlatform.debugOverride = null;
    await root.delete(recursive: true);
  });
  Future<void> save(
    LabSample s,
    int i, {
    String value = '5',
    List<String> files = const [],
  }) => w().append(s.id, [
    LabStep(
      kind: 'process',
      title: plan.tasks[i].name,
      sampleIds: [s.id],
      files: files,
      fields: {'时间': value},
    ),
  ], task: plan.tasks[i]);

  test('从当前进度创建多片，继承共同工艺、测量、跳过、异常和随记，分片后独立修改与执行', () async {
    final common = LabStep(
      kind: 'process',
      title: '清洗',
      sampleIds: [wafer.id, peer.id],
    );
    await w().append(wafer.id, [
      common,
      LabStep(
        kind: 'measurement',
        title: '厚度',
        sampleIds: [wafer.id],
        reading: LabReading(
          metric: '厚度',
          method: '台阶仪',
          point: '中心',
          repeat: 1,
          value: '2.00',
          unit: 'nm',
        ),
      ),
      LabStep(
        kind: 'measurement',
        title: '厚度',
        sampleIds: [peer.id],
        reading: LabReading(
          metric: '厚度',
          method: '台阶仪',
          point: '中心',
          repeat: 1,
          value: '9.00',
          unit: 'nm',
        ),
      ),
    ], task: plan.tasks.first);
    await w().setSkipped(wafer.id, plan.tasks[1].id, '对照');
    await save(wafer, 2);
    await w().flag(wafer.id, route(wafer).active.last, true);
    await w().append(wafer.id, [
      LabStep(title: '随记', note: '已划片', sampleIds: [wafer.id]),
    ]);
    final before = jsonEncode(route(wafer).state.toJson());
    final [a, b] = await split();
    expect(jsonEncode(route(wafer).state.toJson()), before);
    expect(route(wafer).events.first.step.sampleIds, [wafer.id, peer.id]);
    expect(a.parentId, wafer.id);
    expect(a.batch, wafer.batch);
    expect(a.material, 'Si');
    expect(a.location, 'A3');
    expect(b.location, '送测');
    expect(route(a).state.split!.time, a.createdAt);
    expect(route(a).handledCount, 3);
    expect(route(a).doneCount, 2);
    expect(route(a).next!.name, '退火');
    expect(route(a).state.skipped[plan.tasks[1].id], '对照');
    expect(route(a).issue(route(a).active.last), isTrue);
    expect(route(a).events, hasLength(4));
    final reading = route(a).events.singleWhere((e) => e.step.reading != null);
    expect(reading.step.reading!.value, '2.00');
    expect(reading.link.parent, route(a).active.first.key);
    expect(route(a).events.last.step.note, '已划片');
    expect(
      route(a).events.every(
        (e) => e.step.inherited && e.step.sampleIds.single == a.id,
      ),
      isTrue,
    );
    expect(route(a).active.first.step.time, common.time);
    expect(
      route(a).byKey.keys.toSet().intersection(route(b).byKey.keys.toSet()),
      isEmpty,
    );
    await w().setSkipped(b.id, plan.tasks[1].id, null);
    await save(a, 3, value: '60');
    await w().removePending(b.id, plan.tasks.last.id);
    expect(route(a).doneCount, 3);
    expect(route(b).plan!.tasks, hasLength(3));
    expect(route(wafer).plan!.tasks, hasLength(4));
    expect(route(wafer).next!.name, '退火');
    expect(profile(a).process.first.scope, '继承自 S01');
    final comparison = SampleComparison([profile(a), profile(b)]);
    expect(comparison.rows, hasLength(6));
    await expectLater(
      store.setDeleted(w().book!, true, step: reading.step),
      throwsStateError,
    );
    expect(
      () => store.editSample(w(), a.edit(clearParent: true)),
      throwsStateError,
    );
  });

  test('一次校验全批，空列表、编号冲突、已变更或已归档的项目均不落入部分数据', () async {
    final version = store.dataVersion;
    for (final rows in <List<SplitChild>>[
      [],
      [children.first, (label: ' ', location: '')],
      [children.first, (label: 's01-a', location: '')],
      [children.first, (label: 'S02', location: '')],
      [(label: 'A，B', location: '')],
    ]) {
      await expectLater(
        w().splitSample(wafer.id, rows),
        throwsA(anyOf(isA<FormatException>(), isA<StateError>())),
      );
      expect(w().samples, hasLength(2));
      expect(store.dataVersion, version);
    }
    final stale = w();
    await save(wafer, 2);
    await expectLater(stale.splitSample(wafer.id, children), throwsStateError);
    store.editProject(w(), name: project, goal: '结束', color: 0, archived: true);
    await expectLater(split(), throwsStateError);
    expect(w().samples, hasLength(2));
  });

  test('返工轮次和待返工任务跟随子片，不能撤销分片前的返工，子片可重新返工和撤销', () async {
    await save(wafer, 0);
    await save(wafer, 2);
    final first = route(wafer).active.first;
    await w().rework(wafer.id, first, '残留', selectedKeys: {first.key});
    final [a, b] = await split();
    expect(route(a).canUndo, isFalse);
    await expectLater(w().undo(a.id), throwsStateError);
    expect(route(a).pendingRework, contains(plan.tasks.first.id));
    expect(route(a).rounds.first.reason, '残留');
    expect(route(a).historical(route(a).events.first), isTrue);
    await save(a, 0, value: '8');
    final again = route(a).current[plan.tasks.first.id]!;
    await w().rework(a.id, again, '重试', selectedKeys: {again.key});
    expect(route(a).rounds, hasLength(2));
    expect(route(b).rounds, hasLength(1));
    await w().undo(a.id);
    expect(route(a).current[plan.tasks.first.id]!.step.fields['时间'], '8');
    expect(route(wafer).pendingRework, contains(plan.tasks.first.id));
    final grand = (await w().splitSample(a.id, [
      (label: 'A-1', location: ''),
    ])).single;
    expect(grand.parentId, a.id);
    expect(route(grand).state.split!.label, 'S01-A');
    expect(route(grand).events, hasLength(3));
  });

  test('修改、改名、移除母片和清空回收站不改变子片。备份同步共用一份附件，单片和对比导出标明来源', () async {
    final photo = await store.importFile(
      await File('${root.path}/image.png').writeAsBytes(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
        ),
      ),
    );
    await save(wafer, 0, files: [photo]);
    final [a, b] = await split();
    final book = w().book!;
    final original = route(wafer).events.single.step;
    await store.save(
      book.edit(
        steps: [
          for (final s in book.steps)
            if (s.id == original.id)
              LabStep.fromJson({
                ...s.toJson(),
                'fields': {'时间': '999'},
              })
            else
              s,
        ],
      ),
    );
    store.editSample(w(), wafer.edit(label: '已改名'));
    expect(route(a).active.single.step.fields['时间'], '5');
    expect(route(a).state.split!.label, 'S01');
    final snapshot = w().book!;
    final inherited = route(a).active.single.step;
    await expectLater(
      store.save(
        snapshot.edit(
          steps: [
            for (final s in snapshot.steps)
              if (s.id == inherited.id)
                LabStep.fromJson({...s.toJson(), 'note': '误改'})
              else
                s,
          ],
        ),
      ),
      throwsStateError,
    );
    store.deleteSample(w(), w().samples.firstWhere((s) => s.id == wafer.id));
    await store.emptyTrash(store.dataVersion);
    expect(store.fileNames, {photo});
    final copied = await store.snapshot();
    expect((copied['files'] as Map).keys, [photo]);
    final backup = await createBackup(store, root);
    expect((await verifyBackup(backup)).attachments, 1);
    for (final useBackup in [true, false]) {
      final other = await LabStore.open(
        Directory('${root.path}/other-$useBackup'),
      );
      try {
        if (useBackup) {
          await restoreBackup(other, backup);
        } else {
          await other.mergeSnapshot(copied);
        }
        final route = FlowWorkspace(other, project).route(a.id);
        expect(route.state.split!.parentId, wafer.id);
        expect(route.active.single.step.files, [photo]);
        expect(
          await other.mediaFile(photo).readAsBytes(),
          await store.mediaFile(photo).readAsBytes(),
        );
      } finally {
        other.dispose();
      }
    }
    final html = File('${root.path}/report.html');
    expect(
      await writeSampleReport(
        store,
        profile(a),
        html,
        images: SampleImages.thumbnail,
      ),
      0,
    );
    expect(await html.readAsString(), contains('data:image/png'));
    expect(await html.readAsString(), contains('继承自 S01'));
    final csv = File('${root.path}/comparison.csv');
    await writeComparisonReport(
      store,
      SampleComparison([profile(a), profile(b)]),
      csv,
    );
    expect(await csv.readAsString(), contains('继承自 S01'));
    store.deleteSample(w(), a);
    await store.emptyTrash(store.dataVersion);
    expect(route(b).doneCount, 1);
    expect(await store.mediaFile(photo).exists(), isTrue);
  });

  test('母片删除原图后仍可保留自己的标注，不把子片的同名图片当成母片原图', () async {
    final photo = await store.importFile(
      await File('${root.path}/source.png').writeAsString('source'),
    );
    final marked = await store.importFile(
      await File('${root.path}/marked.png').writeAsString('marked'),
    );
    await save(wafer, 0, files: [photo]);
    await w().append(wafer.id, [
      LabStep(
        kind: 'photo',
        title: '标注',
        sampleIds: [wafer.id],
        sourceFile: photo,
        files: [marked],
      ),
    ]);
    final [a, b] = await split();
    await store.setDeleted(
      w().book!,
      true,
      step: route(wafer).active.single.step,
    );
    await store.emptyTrash(store.dataVersion);
    expect(route(wafer).events.single.step.files, [marked]);
    for (final child in [a, b]) {
      expect(route(child).active.single.step.files, [photo]);
      expect(route(child).events.last.step.sourceFile, photo);
    }
    expect(store.fileNames, {photo, marked});
  });

  test('兼容无方案旧记录，跳过回收站、其他样品和未指定样品的记录，保留文件关联及跨项目移动', () async {
    final s = LabSample(label: '旧片');
    final base = LabStep(kind: 'process', title: '沉积', sampleIds: [s.id]);
    final deleted = LabStep(
      title: '删除',
      sampleIds: [s.id],
      deletedAt: DateTime.now(),
    );
    await store.save(
      LabRecord(
        title: '旧实验',
        project: '旧',
        participants: [s, peer],
        steps: [
          base,
          deleted,
          LabStep(title: '未指定', sampleIds: []),
          LabStep(title: '其他样品', sampleIds: [peer.id]),
          LabStep(
            title: '文件',
            kind: 'instrument',
            sampleIds: [s.id],
            instrument: InstrumentInfo(
              device: 'SEM',
              stepId: base.id,
              status: InstrumentStatus.linked,
              batchId: newLabId(),
              archivedAt: DateTime.now(),
              files: [
                InstrumentFile(name: 'img.tif', bytes: 8, digest: 'a' * 64),
              ],
            ),
          ),
        ],
      ),
    );
    final child = (await w('旧').splitSample(s.id, [children.first])).single;
    final snapshot = w('旧').route(child.id);
    expect(snapshot.events, hasLength(2));
    expect(snapshot.attachedFiles, hasLength(1));
    expect(
      snapshot.events.last.step.instrument!.stepId,
      snapshot.active.single.step.id,
    );
    store.moveSample(w('旧'), child, project);
    expect(route(child).attachedFiles, hasLength(1));
    expect(route(child).state.split!.project, '旧');
    store.deleteSample(w(), child);
    await store.setDeleted(store.trashEntries.first, false);
    expect(route(child).state.split!.project, '旧');
    expect(route(child).active.single.step.inherited, isTrue);
  });

  testWidgets('Windows 从样品卡创建两片，来源与记录可查，保留独立返工入口', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1310, 930);
    addTearDown(t.view.reset);
    await save(wafer, 0);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FlowProjects(store: store, initialProject: project),
        ),
      ),
    );
    await t.pumpAndSettle();
    Future<void> tap(String text) => pressNav(t, find.text(text));
    await pressNav(t, find.byTooltip('管理样品 S01'));
    await tap('从当前进度分片');
    await tap('添加子片');
    await pressNav(t, find.byTooltip('移除第 2 片'));
    expect(find.text('S01-C'), findsOneWidget);
    await t.enterText(find.byType(TextFormField).at(1), '3 号柜');
    await tap('批量填写编号');
    await t.enterText(find.byType(TextField).last, 'S01-A, S01-B、S01-B');
    await tap('应用编号');
    expect(find.textContaining('子片编号「S01-B」重复'), findsOneWidget);
    await t.enterText(find.byType(TextField).last, 'S01-A, S01-D');
    await tap('应用编号');
    expect(find.text('S01-D'), findsOneWidget);
    await tap('确认分片');
    final a = w().samples.singleWhere((s) => s.label == 'S01-A');
    expect(a.location, '3 号柜');
    await tap('S01-A');
    expect(find.textContaining('分片来源'), findsOneWidget);
    expect(find.byTooltip('修改记录：清洗'), findsNothing);
    expect(find.textContaining('继承自 S01'), findsOneWidget);
    await pressNav(t, find.text('1.1　清洗'));
    expect(find.textContaining('分片前的记录只读'), findsOneWidget);
    await pressNav(t, find.text('记录详情与附件'));
    await pressNav(t, find.byTooltip('记录操作'));
    expect(find.text('更正记录'), findsNothing);
    expect(find.text('移到回收站'), findsNothing);
    expect(find.text('再做一次'), findsOneWidget);
  });
}
