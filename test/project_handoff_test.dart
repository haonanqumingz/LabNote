import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/backup.dart';
import 'package:labnote/flow.dart';
import 'package:labnote/flow_library_page.dart';
import 'package:labnote/lab_platform.dart';
import 'package:labnote/model.dart';
import 'package:labnote/report.dart';
import 'package:labnote/template_usage.dart';

void main() {
  late Directory root;
  late LabStore store;
  const project = '光刻';
  final a = LabSample(label: 'S01', location: 'A03'),
      b = LabSample(label: 'S02'),
      other = LabSample(label: '外部');
  late FlowItem recipe, old, flow, module, step;
  late FlowTask task;
  FlowWorkspace w() => FlowWorkspace(store, project);
  setUp(() async {
    LabPlatform.debugOverride = LabPlatform.windows;
    root = await Directory.systemTemp.createTemp('labnote-handoff-');
    store = await LabStore.open(Directory('${root.path}/db'));
    recipe = store.saveLibraryItem(
      FlowItem(
        kind: FlowKind.recipe,
        name: '标准',
        lifecycle: TemplateState.golden,
        equipment: '机台 A',
        params: [const FlowParam('刻蚀时间', '60', 's')],
      ),
    );
    old = store.saveLibraryItem(
      FlowItem(
        kind: FlowKind.recipe,
        name: '01旧版',
        lifecycle: TemplateState.deprecated,
        lifecycleNote: '停用',
        equipment: '机台 A',
      ),
    );
    step = store.saveLibraryItem(
      FlowItem(kind: FlowKind.step, name: '刻蚀', children: [recipe.id, old.id]),
    );
    module = store.saveLibraryItem(
      FlowItem(kind: FlowKind.module, name: '图形转移', children: [step.id]),
    );
    flow = store.saveLibraryItem(
      FlowItem(kind: FlowKind.flow, name: '器件', children: [module.id]),
    );
    final plan = store.libraryPlan(flow);
    task = plan.tasks.single;
    await w().create('<项目说明>');
    await w().addSamples([a, b], plan: plan);
  });
  tearDown(() async {
    store.dispose();
    LabPlatform.debugOverride = null;
    await root.delete(recursive: true);
  });
  Future<void> runA({String? photo}) => w().append(a.id, [
    LabStep(
      kind: 'process',
      title: task.name,
      sampleIds: [a.id],
      fields: {...task.preset, '阈值 (V)': '1.5'},
      files: [if (photo != null) photo],
      fileNotes: {if (photo != null) photo: '边缘'},
    ),
  ], task: task);
  test('模板状态排序与反查按来源区分已做、计划和同设备', () async {
    await runA();
    expect(store.library(FlowKind.recipe).first.id, recipe.id);
    for (final item in [recipe, module, step, flow]) {
      final uses = templateUses(store, item);
      expect(uses, hasLength(2));
      expect(
        uses.singleWhere((u) => u.profile.sample.id == a.id).reason,
        contains('已执行'),
      );
    }
    expect(
      templateUses(
        store,
        recipe,
      ).singleWhere((u) => u.profile.sample.id == b.id).reason,
      '仅计划',
    );
    expect(templateUses(store, old).single.reason, contains('仅同设备'));
    final changed = store.saveLibraryItem(
      FlowItem(
        id: recipe.id,
        kind: FlowKind.recipe,
        name: '参数更新',
        lifecycle: TemplateState.deprecated,
      ),
      previous: recipe,
    );
    expect(templateUses(store, changed), hasLength(2));
    expect(w().route(a.id).active.single.link.recipe!.name, '标准');
    await w().removeFromPlan(a.id, w().route(a.id).plan!.stages.single.id);
    for (final item in [changed, step, module, flow]) {
      expect(
        templateUses(
          store,
          item,
        ).singleWhere((u) => u.profile.sample.id == a.id).reason,
        contains('历史执行'),
      );
    }
  });

  test('跨期联验，补做、关键结果、图片、模板、对比结论随备份与同步保留，交接限于当前项目', () async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawColor(const ui.Color(0xff004466), ui.BlendMode.src);
    final picture = recorder.endRecording(),
        image = await picture.toImage(16, 16);
    final bytes = (await image.toByteData(
      format: ui.ImageByteFormat.png,
    ))!.buffer.asUint8List();
    image.dispose();
    picture.dispose();
    final photo = await store.importFile(
      await File('${root.path}/chip.png').writeAsBytes(bytes),
    );
    await runA(photo: photo);
    final first = w().route(a.id).active.single;
    final stale = w();
    await w().supplement(
      a.id,
      first,
      LabStep(
        kind: 'process',
        title: '刻蚀',
        sampleIds: [a.id],
        fields: {'刻蚀时间 (s)': '15'},
      ),
    );
    await expectLater(writeHandoff(stale, root), throwsStateError);
    await w().pinResult(a.id, first.key, '阈值 (V)', true);
    await store.save(
      LabRecord(
        title: '${comparisonPrefix}组/../一',
        project: project,
        participants: [a, b],
        conclusion: '对比 <结论>',
      ),
    );
    await FlowWorkspace(store, '新项目').addSamples([other]);
    await store.save(
      LabRecord(
        title: '${comparisonPrefix}跨项目',
        project: project,
        participants: [a, other],
        conclusion: '不随项目外发',
      ),
    );
    final snap = await store.snapshot(),
        backup = await createBackup(store, root);
    for (final restore in [true, false]) {
      final copy = await LabStore.open(Directory('${root.path}/copy-$restore'));
      try {
        if (restore) {
          await restoreBackup(copy, backup);
        } else {
          await copy.mergeSnapshot(snap);
        }
        final ws = FlowWorkspace(copy, project);
        expect(copy.libraryItem(old.id)!.lifecycleNote, '停用');
        expect(copy.libraryItem(recipe.id)!.lifecycle, TemplateState.golden);
        expect(templateUses(copy, module), hasLength(2));
        expect(ws.route(a.id).keyResults, {'阈值 (V)': '1.5'});
        final result = await writeHandoff(ws, root);
        expect(result.skipped, 1);
        expect(result.groups, 1);
        expect(result.missing, 0);
        final folder = result.directory.path;
        final index = await File('$folder/index.html').readAsString();
        expect(index, contains('&lt;项目说明&gt;'));
        expect(index, contains('阈值 (V)'));
        expect(index, contains('A03'));
        expect(index, contains('对比 &lt;结论&gt;'));
        expect(index, isNot(contains('不随项目外发')));
        final links = RegExp('href="([^"]+)"').allMatches(index);
        expect(links, hasLength(3));
        for (final link in links) {
          final path = link[1]!;
          expect(path, isNot(contains('..')));
          final html = await File('$folder/$path').readAsString();
          expect(html, contains('../index.html'));
          if (path.contains('S01')) {
            expect(html, contains('边缘'));
            expect(html, contains('data:image/png'));
            expect(html, contains('累计刻蚀时间 (s)'));
          } else if (path.startsWith('comparisons/')) {
            expect(html, contains('class="diff"'));
            expect(html, contains('75'));
            expect(html, contains('关键结果'));
          }
        }
      } finally {
        copy.dispose();
      }
    }
  });
  testWidgets('Windows 库筛选废弃配方并多选使用样品进入对比', (t) async {
    await runA();
    t.view.physicalSize = const Size(1280, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: FlowLibraryPage(store)));
    Future<void> tap(Finder f) async {
      await t.tap(f);
      await t.pumpAndSettle();
    }

    await tap(find.text('Recipe'));
    expect(find.text('已废弃'), findsOneWidget);
    await tap(find.text('隐藏已废弃'));
    expect(find.text('已废弃'), findsNothing);
    await tap(find.byTooltip('管理 标准'));
    await tap(find.text('使用过的样品'));
    await tap(find.byType(Checkbox).first);
    await tap(find.byType(Checkbox).last);
    await tap(find.text('对比已选（2）'));
    expect(find.text('样品工艺对比'), findsOneWidget);
  });
}
