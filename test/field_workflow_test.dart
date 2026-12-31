import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/backup.dart';
import 'package:labnote/drafts.dart';
import 'package:labnote/flow.dart';
import 'package:labnote/flow_detail.dart';
import 'package:labnote/flow_library_page.dart';
import 'package:labnote/flow_projects.dart';
import 'package:labnote/lab_platform.dart';
import 'package:labnote/model.dart';
import 'package:labnote/record_search.dart';
import 'package:labnote/report.dart';
import 'package:labnote/sample_lineage.dart';
import 'navigation.dart';

void main() {
  late Directory root;
  late LabStore store;
  const project = '器件';
  final a = LabSample(label: 'S01', location: '柜 A'),
      b = LabSample(label: 'S02', location: '柜 B');
  late FlowTask first, second;
  FlowWorkspace w() => FlowWorkspace(store, project);
  SampleRoute r() => w().route(a.id);
  setUp(() async {
    root = await Directory.systemTemp.createTemp('labnote-field-');
    store = await LabStore.open(Directory('${root.path}/one'));
    final recipe = store.saveLibraryItem(
      FlowItem(
        kind: FlowKind.recipe,
        name: '标准退火',
        equipment: '炉 1',
        params: [const FlowParam('时间', '60', 's')],
      ),
    );
    final step = store.saveLibraryItem(
      FlowItem(kind: FlowKind.step, name: '退火', children: [recipe.id]),
    );
    first = store.libraryPlan(step).tasks.single;
    second = FlowTask(name: '检查');
    await w().create('');
    await w().addSamples(
      [a, b],
      plan: FlowPlan(
        name: '工艺',
        stages: [
          FlowStage(name: '热处理', tasks: [first, second]),
        ],
      ),
    );
  });
  tearDown(() async {
    LabPlatform.debugOverride = null;
    store.dispose();
    await root.delete(recursive: true);
  });
  Future<void> shared() => w().append(a.id, [
    LabStep(
      kind: 'process',
      title: first.name,
      fields: {...first.preset, '阈值 (V)': '1.5'},
      sampleIds: [a.id, b.id],
      note: '同炉',
      sampleNotes: {a.id: '炉口', b.id: '炉尾'},
    ),
  ], task: first);

  test('单片备注按身份隔离，分片、移动、删除恢复、同步与备份后可查询和导出', () async {
    await shared();
    await w().setSampleNote(a.id, r().events.single, ' 靠近炉口 ');
    final child = (await w().splitSample(a.id, [
      (label: 'S01-A', location: '柜 A'),
    ])).single;
    expect(w().route(child.id).events.single.step.sampleNotes, {
      child.id: '靠近炉口',
    });
    await w().setSampleNote(a.id, r().events.single, '');
    expect(r().events.single.step.sampleNotes, {b.id: '炉尾'});
    await w().setSampleNote(a.id, r().events.single, '入口侧');
    await FlowWorkspace(store, '对照').create('');
    store.moveSample(w(), b, '对照');
    expect(r().events.single.step.sampleNotes, {a.id: '入口侧'});
    store.moveSample(FlowWorkspace(store, '对照'), b, project);
    expect(r().events.single.step.sampleNotes, {a.id: '入口侧', b.id: '炉尾'});
    store.deleteSample(w(), b);
    expect(r().events.single.step.sampleNotes, {a.id: '入口侧'});
    await store.setDeleted(store.trashEntries.single, false);
    final phone = await LabStore.open(Directory('${root.path}/two'));
    final restored = await LabStore.open(Directory('${root.path}/restored'));
    try {
      await phone.mergeSnapshot(await store.snapshot());
      await restoreBackup(
        restored,
        await createBackup(phone, Directory('${root.path}/backup')),
      );
      for (final copy in [store, phone, restored]) {
        expect(
          SampleProfile.list(copy, RecordSearch('炉尾')).single.sample.id,
          b.id,
        );
        final profiles = SampleProfile.list(copy, RecordSearch(''));
        for (final p in profiles) {
          final own = {a.id: '入口侧', b.id: '炉尾', child.id: '靠近炉口'}[p.sample.id]!;
          expect(p.comparison.first.note, '同炉\n单片备注 · $own');
          for (final ext in ['csv', 'html']) {
            final out = File(
              '${root.path}/${p.sample.label}-$ext-${copy.hashCode}.$ext',
            );
            await writeSampleReport(copy, p, out);
            final data = await out.readAsString();
            expect(data, contains(own));
            expect(data, contains('同炉'));
            for (final other in ['入口侧', '炉尾', '靠近炉口'].where((s) => s != own)) {
              expect(data, isNot(contains(other)));
            }
          }
        }
      }
    } finally {
      phone.dispose();
      restored.dispose();
    }
  });
  test('跨样品随记只关联各自的步骤，保留异常、同步备份和移除步骤前的内容', () async {
    final other = FlowTask(name: second.name);
    await w().customize(
      b.id,
      FlowPlan(
        name: '对照',
        stages: [
          FlowStage(name: '热处理', tasks: [other]),
        ],
      ),
    );
    await w().markPending(a.id, second.id, '待复查');
    final legacy = LabStep(
      kind: 'note',
      title: '现场随记',
      note: '旧随记',
      sampleIds: [a.id],
    );
    await w().append(a.id, [legacy]);
    final note = LabStep(
      kind: 'note',
      title: '检查 · 随记',
      note: '核对边缘',
      sampleIds: [a.id, b.id],
    );
    await w().append(a.id, [note], task: second);
    expect(r().doneCount, 0);
    expect(r().sheet.pendingReason(second.id), '待复查');
    expect(r().locked, isEmpty);
    final phone = await LabStore.open(Directory('${root.path}/phone'));
    final restored = await LabStore.open(Directory('${root.path}/restore'));
    try {
      await phone.mergeSnapshot(await store.snapshot());
      await restoreBackup(
        restored,
        await createBackup(phone, Directory('${root.path}/backup')),
      );
      for (final copy in [store, phone, restored]) {
        final projectCopy = FlowWorkspace(copy, project);
        final route = projectCopy.route(a.id);
        expect(route.sheet.notes[second.id]!.single.key, note.id);
        expect(route.byKey[legacy.id]!.link.noteTaskId, isNull);
        expect(
          projectCopy.route(b.id).sheet.notes[other.id]!.single.key,
          note.id,
        );
      }
      final original = w().route(b.id).plan!;
      await w().removePending(b.id, other.id);
      expect(w().route(b.id).events.single.step.note, '核对边缘');
      await w().apply(original, {b.id});
      expect(w().route(b.id).sheet.notes, isEmpty);
      expect(r().sheet.notes[second.id]!.single.key, note.id);
    } finally {
      phone.dispose();
      restored.dispose();
    }
  });

  for (final platform in [LabPlatform.windows, LabPlatform.android]) {
    group(platform.label, () {
      Future<void> mount(WidgetTester t, Widget child) async {
        LabPlatform.debugOverride = platform;
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = platform.desktop
            ? const Size(1280, 900)
            : const Size(360, 800);
        addTearDown(t.view.reset);
        await t.pumpWidget(MaterialApp(home: child));
        await t.pumpAndSettle();
      }

      Widget detail() =>
          FlowDetail(store: store, project: project, sampleId: a.id);
      testWidgets('从卡片分片，各子片继承母片自己的备注', (t) async {
        await shared();
        await mount(t, FlowProjects(store: store, initialProject: project));
        await pressNav(t, find.byTooltip('管理样品 S01'));
        await pressNav(t, find.text('从当前进度分片'));
        await pressNav(t, find.text('确认分片'));
        final children = w().samples.where((s) => s.parentId == a.id);
        expect(children, hasLength(2));
        for (final child in children) {
          expect(w().route(child.id).events.single.step.sampleNotes, {
            child.id: '炉口',
          });
        }
      });
      testWidgets('取消勾选后只保留本片备注，现场随记不推进进度', (t) async {
        await mount(t, detail());
        await pressNav(t, find.text('更多'));
        expect(find.text('按时间'), findsOneWidget);
        expect(find.text('存回 Flow 库'), findsOneWidget);
        for (final label in ['编辑样品', '从当前进度分片', '展开全部', '随记']) {
          expect(find.text(label), findsNothing);
        }
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        await pressNav(t, find.byKey(ValueKey(('record-task', second.id))));
        await pressNav(t, find.text('随记'));
        Future<void> tap(String label) => pressNav(t, find.text(label));
        await tap('全选');
        await tap('单片备注（选填）');
        for (final s in [a, b]) {
          final field = find.byKey(ValueKey('flow-sample-note:${s.id}'));
          await t.ensureVisible(field);
          await t.enterText(field, '观察 ${s.label}');
          await t.pumpAndSettle();
        }
        await tap('仅当前样品');
        await tap('保存记录');
        expect(r().events.single.step.sampleNotes, {a.id: '观察 S01'});
        expect(r().doneCount, 0);
        expect(w().route(b.id).events, isEmpty);
        expect(find.text('检查 · 随记'), findsOneWidget);
        expect(find.text('方案外记录'), findsNothing);
        await pressNav(t, find.byKey(ValueKey(('record-task', first.id))));
        expect(find.text('检查 · 随记'), findsNothing);
        await pressNav(t, find.text('更多'));
        await pressNav(t, find.text('按时间'));
        expect(find.textContaining('检查 · 随记'), findsOneWidget);
      });
      testWidgets('已做步骤可单独写随记，保留共同工艺和进度', (t) async {
        await shared();
        final original = r().current[first.id]!.step.toJson();
        await mount(t, detail());
        await pressNav(t, find.byKey(ValueKey(('record-task', first.id))));
        await pressNav(t, find.text('随记'));
        await t.enterText(find.byKey(const ValueKey('flow-note')), '复查炉口');
        await pressNav(t, find.text('保存记录'));
        expect(r().doneCount, 1);
        expect(r().next?.id, second.id);
        expect(r().current[first.id]!.step.toJson(), original);
        expect(w().route(b.id).events, hasLength(1));
        expect(find.textContaining('复查炉口'), findsOneWidget);
        await pressNav(t, find.text('记录详情与附件'));
        expect(find.text('移到回收站'), findsNothing);
        expect(find.text('从这步返工'), findsNothing);
        await pressNav(t, find.byTooltip('记录操作'));
        expect(find.text('编辑本片备注'), findsOneWidget);
        expect(find.text('移到回收站'), findsOneWidget);
      });
      testWidgets('随记草稿不覆盖步骤草稿，步骤完成后仍能从草稿箱恢复随记', (t) async {
        await mount(t, detail());
        await pressNav(t, find.byKey(ValueKey(('record-task', second.id))));
        final input = find.byKey(const ValueKey('flow-note'));
        await t.enterText(input, '步骤备注');
        await pressNav(t, find.text('随记'));
        await t.enterText(input.last, '检查时观察');
        await t.pumpAndSettle();
        await pressNav(t, find.text('保留草稿'));
        expect(find.text('步骤备注'), findsOneWidget);
        final key = flowDraftKey(project, a.id, second.id, note: true);
        expect(store.readDraft(key), contains('检查时观察'));
        await pressNav(t, find.byKey(ValueKey(('finish-task', second.id))));
        expect(r().doneCount, 1);
        expect(r().current[second.id]!.step.note, '步骤备注');
        openDrafts(t.element(find.byType(FlowDetail)), store);
        await t.pumpAndSettle();
        await pressNav(t, find.text('样品记录草稿'));
        expect(find.text('检查时观察'), findsOneWidget);
        await pressNav(t, find.text('保存记录'));
        expect(store.readDraft(key), isNull);
        expect(r().sheet.notes[second.id]!.single.step.note, '检查时观察');
        expect(r().doneCount, 1);
      });
      testWidgets('按位置和母片查找跨代子片，修改位置与外发说明', (t) async {
        final c = (await w().splitSample(a.id, [
          (label: 'S01-A', location: '柜 A'),
        ])).single;
        await w().splitSample(c.id, [(label: 'S01-A1', location: '柜 C')]);
        await mount(t, FlowProjects(store: store, initialProject: project));
        Future<void> tap(String label) => pressNav(t, find.text(label));
        await tap('按母片归组');
        expect(find.text('母片 · S01  ·  3 片'), findsOneWidget);
        await pressNav(t, find.byTooltip('筛选存放位置'));
        await tap('柜 C');
        expect(find.text('母片 · S01  ·  1 片'), findsOneWidget);
        expect(find.text('S01-A1'), findsOneWidget);
        expect(find.text('S02'), findsNothing);
        await pressNav(t, find.byTooltip('管理样品 S01-A1'));
        expect(find.text('从当前进度分片'), findsOneWidget);
        await tap('更改存放位置');
        await t.enterText(find.byType(TextField).last, '电镜室');
        await tap('保存位置');
        expect(
          w().samples.firstWhere((s) => s.label == 'S01-A1').location,
          '电镜室',
        );
        await pressNav(t, find.byTooltip('筛选存放位置'));
        await tap('电镜室');
        await pressNav(t, find.byTooltip('更改 S01-A1 的状态'));
        await tap('外发中');
        await t.enterText(find.byType(TextField).last, '送测 A');
        await tap('保存状态');
        expect(
          w()
              .route(w().samples.firstWhere((s) => s.label == 'S01-A1').id)
              .state
              .statusNote,
          '送测 A',
        );
      });
      testWidgets('同炉录入、恢复草稿、分片备注和已做操作菜单', (t) async {
        await mount(t, detail());
        Future<void> tap(String label) => pressNav(t, find.text(label));
        Future<void> input(String key, String value) async {
          final field = find.byKey(ValueKey('flow-$key'));
          await t.ensureVisible(field);
          await t.enterText(field, value);
          await t.pumpAndSettle();
        }

        Future<void> open() async {
          if (platform.desktop) {
            await pressNav(t, find.byKey(ValueKey(('record-task', first.id))));
          } else {
            await tap('1.1　退火');
          }
        }

        await open();
        if (platform.mobile) {
          expect(find.text('录音'), findsOneWidget);
          expect(find.text('拍照'), findsOneWidget);
        }
        await tap('适用样品 · 1 片');
        await tap('全选');
        await input('note', '同炉');
        await tap('单片备注（选填）');
        await input('sample-note:${a.id}', '炉口');
        await input('sample-note:${b.id}', '炉尾');
        await open();
        expect(store.drafts, hasLength(1));
        await open();
        await tap('完成');
        final step = r().events.single.step;
        expect(step.note, '同炉');
        expect(step.sampleNotes, {a.id: '炉口', b.id: '炉尾'});
        expect(find.textContaining('炉尾'), findsNothing);
        await pressNav(t, find.byKey(ValueKey(('sample-menu', first.id))));
        for (final name in ['再做一次', '标记异常', '删除', '存回 Flow 库']) {
          expect(find.text(name), findsOneWidget);
        }
        await tap('再做一次');
        await tap('补做一次（累加）');
        await input('note', '追加一次');
        await tap('保存补做');
        expect(r().events.last.link.additive, isTrue);
        expect(w().route(b.id).events, hasLength(1));
        await open();
        await tap('记录详情与附件');
        await pressNav(t, find.byTooltip('记录操作'));
        await tap('编辑本片备注');
        await t.enterText(find.byType(TextField).last, '修改入口');
        await tap('保存备注');
        expect(r().events.first.step.sampleNotes, {a.id: '修改入口', b.id: '炉尾'});
      });
      testWidgets('跳过并恢复待做、一键完成只影响本片', (t) async {
        await mount(t, detail());
        await pressNav(t, find.byKey(ValueKey(('sample-menu', second.id))));
        await pressNav(t, find.text('跳过此步'));
        await pressNav(t, find.text('确认跳过'));
        expect(r().state.skipped, contains(second.id));
        await pressNav(t, find.byKey(ValueKey(('sample-menu', second.id))));
        await pressNav(t, find.text('恢复待做'));
        expect(r().state.skipped, isEmpty);
        await pressNav(t, find.byKey(ValueKey(('record-task', second.id))));
        await pressNav(t, find.byKey(ValueKey(('finish-task', second.id))));
        expect(r().doneCount, 1);
        expect(w().route(b.id).doneCount, 0);
      });
      testWidgets('配方反查带出当前关键结果并直接进入对比', (t) async {
        await shared();
        await w().pinResult(a.id, r().events.single.key, '阈值 (V)', true);
        await mount(t, FlowLibraryPage(store));
        await pressNav(t, find.text('配方'));
        await pressNav(t, find.byTooltip('管理 标准退火'));
        await pressNav(t, find.text('使用过的样品'));
        expect(find.text('当前关键结果 · 阈值 (V) 1.5'), findsOneWidget);
        await pressNav(t, find.byType(Checkbox).first);
        await pressNav(t, find.byType(Checkbox).last);
        await pressNav(t, find.text('对比已选（2）'));
        expect(find.textContaining('★ 阈值 (V)'), findsOneWidget);
      });
    });
  }
}
