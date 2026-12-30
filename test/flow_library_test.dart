import 'dart:io';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/flow.dart';
import 'package:labnote/lab_platform.dart';
import 'package:labnote/model.dart';
import 'package:labnote/backup.dart';
import 'package:labnote/migration.dart';
import 'package:labnote/report.dart';
import 'package:labnote/sample_lineage.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory root;
  late LabStore a, b;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('lab-flow-library-');
    a = await LabStore.open(Directory('${root.path}/a'));
    b = await LabStore.open(Directory('${root.path}/b'));
  });
  tearDown(() async {
    a.dispose();
    b.dispose();
    await root.delete(recursive: true);
  });
  FlowItem item(FlowKind kind, String name, List<String> children) =>
      a.saveLibraryItem(FlowItem(kind: kind, name: name, children: children));
  FlowItem recipe(LabStore store, String value, [FlowItem? old]) =>
      store.saveLibraryItem(
        FlowItem(
          kind: FlowKind.recipe,
          name: '薄膜',
          equipment: 'A',
          category: '沉积',
          params: [FlowParam('时间', value, 's')],
          id: old?.id,
        ),
        previous: old,
      );
  test('Windows 同类型新建和改名时检查重名，保留旧重名、跨类型名称和重复引用', () {
    LabPlatform.debugOverride = LabPlatform.android;
    addTearDown(() => LabPlatform.debugOverride = null);
    final old = recipe(a, '10');
    final other = recipe(a, '20');
    LabPlatform.debugOverride = LabPlatform.windows;
    final updated = recipe(a, '15', old);
    expect(a.libraryItem(other.id)!.params.single.value, '20');
    for (final kind in FlowKind.values.reversed) {
      final children = kind.child == null
          ? <String>[]
          : List.filled(2, a.library(kind.child!).first.id);
      if (kind != FlowKind.recipe) item(kind, '薄膜', children);
      final original = item(kind, '单独名称', children);
      final before = a.dataVersion;
      expect(() => item(kind, ' 薄膜 ', children), throwsFormatException);
      expect(
        () => a.saveLibraryItem(
          FlowItem(id: original.id, kind: kind, name: '薄膜', children: children),
          previous: original,
        ),
        throwsFormatException,
      );
      expect(a.dataVersion, before);
      expect(a.libraryItem(original.id)!.name, '单独名称');
      a.removeLibraryItem(original);
      expect(item(kind, '单独名称', children).id, isNot(original.id));
    }
    expect(a.libraryItem(updated.id)!.params.single.value, '15');
  });

  test('重复引用按次复制，修改配方不会改变样品，备份还原保留不同参数和上层引用', () async {
    final r = recipe(a, '1.00');
    final s = item(FlowKind.step, '沉积', [r.id]);
    final m = item(FlowKind.module, '成膜', [s.id, s.id]);
    final f = item(FlowKind.flow, '器件', [m.id, m.id]);
    final p = a.libraryPlan(f);
    expect(p.tasks.map((t) => t.id).toSet(), hasLength(4));
    expect(p.stages.map((t) => t.id).toSet(), hasLength(2));
    final sample = LabSample(label: 'S1');
    await FlowWorkspace(a, 'P').addSamples([sample], plan: p);
    final file = await createBackup(a, root);
    final revised = recipe(a, '2.00', r);
    expect(a.libraryPlan(f).tasks.first.params.single.value, '2.00');
    expect(
      FlowWorkspace(a, 'P').route(sample.id).plan!.tasks.first.preset['时间 (s)'],
      '1.00',
    );
    expect(() => a.removeLibraryItem(revised), throwsStateError);
    await restoreBackup(a, file);
    await restoreBackup(a, file);
    expect(a.library(FlowKind.flow), hasLength(2));
    expect(
      a
          .libraryPlan(a.library(FlowKind.flow).last)
          .tasks
          .last
          .params
          .single
          .value,
      '1.00',
    );
    await restoreBackup(b, file);
    expect(
      b.libraryPlan(b.library(FlowKind.flow).single).tasks.first.sourceRecipeId,
      r.id,
    );
    expect(FlowWorkspace(b, 'P').samples.single.createdAt, sample.createdAt);
  });
  test('旧版单配方原样读取，增删前后候选时保留原步骤和选中值', () {
    final json = {
      'id': newLabId(),
      'name': '匀胶',
      'hint': '',
      'recipeName': 'A',
      'equipment': '1',
      'params': [const FlowParam('时间', '20', 's').toJson()],
    };
    final old = FlowTask.fromJson(json);
    expect(old.toJson(), json);
    final before = old.insertRecipe(TaskRecipe(name: 'B'), before: true);
    final both = before.insertRecipe(TaskRecipe(name: 'C'));
    expect(both.id, old.id);
    expect(both.recipes.map((r) => r.name), ['B', 'A', 'C']);
    expect(both.recipeName, 'A');
    expect(FlowTask.fromJson(both.toJson()).preset, old.preset);
    expect(both.selectRecipe(2).withRecipe(null).toJson(), before.toJson());
    expect(both.withRecipe(null).recipeName, 'C');
    expect(old.withRecipe(null).recipes, isEmpty);
    expect(() => both.insertRecipe(old.recipe!), throwsFormatException);
    expect(
      () => FlowTask.fromJson({...both.toJson(), 'recipeIndex': 3}),
      throwsFormatException,
    );
  });

  test('多配方导入、返工、回存与备份保留每次所用配方，导出只含本次实测', () async {
    final first = recipe(a, '10');
    final second = a.saveLibraryItem(
      FlowItem(
        kind: FlowKind.recipe,
        name: '沉积乙',
        category: '镀膜',
        equipment: 'B',
        params: const [FlowParam('功率', '200', 'W')],
      ),
    );
    final step = item(FlowKind.step, '成膜', [first.id, second.id]);
    final module = item(FlowKind.module, '薄膜模块', [step.id]);
    final flow = item(FlowKind.flow, '工艺', [module.id]);
    final plan = a.libraryPlan(flow);
    for (final row in [step, module, flow]) {
      final t = a.libraryPlan(row).tasks.single;
      expect(t.recipes.map((r) => r.sourceId), [first.id, second.id]);
      expect(t.recipeIndex, 0);
    }
    expect(
      a.libraryPlan(step, recipeId: second.id).tasks.single.recipeIndex,
      1,
    );
    final sample = LabSample(label: 'S01');
    FlowWorkspace w() => FlowWorkspace(a, '工艺');
    SampleRoute route() => w().route(sample.id);
    final task = plan.tasks.single;
    await w().addSamples([sample], plan: plan);
    Future<void> select(int index) {
      final stage = plan.stages.single;
      return w().customize(
        sample.id,
        plan.withStages([
          FlowStage(
            id: stage.id,
            name: stage.name,
            tasks: [task.selectRecipe(index)],
          ),
        ]),
      );
    }

    Future<void> finish(Map<String, String> values) => w().append(sample.id, [
      LabStep(
        kind: 'process',
        title: task.name,
        sampleIds: [sample.id],
        fields: values,
      ),
    ], task: route().next!);
    await finish(task.preset);
    await w().rework(sample.id, route().events.single, '功率不合适');
    await select(1);
    recipe(a, '99', first);
    await finish({'设备': 'B', '功率 (W)': '210'});
    await select(0);
    expect(route().doneCount, 1);
    expect(route().plan!.tasks.single.params.single.value, '10');
    expect(route().events.map((e) => e.link.recipe!.name), ['薄膜', '沉积乙']);
    final profile = SampleProfile(sample, w().records, '');
    expect(profile.comparison.single.recipeName, '沉积乙');
    expect(profile.comparison.single.fields, {'设备': 'B', '功率 (W)': '210'});
    for (final ext in ['csv', 'html']) {
      final file = File('${root.path}/current.$ext');
      await writeSampleReport(a, profile, file);
      final text = await file.readAsString();
      expect(text, contains('沉积乙'));
      expect(text, contains('210'));
      expect(text, isNot(contains('时间 (s)')));
    }
    for (final kind in FlowKind.values) {
      final preview = SampleTemplates(a, route());
      final saved = preview.save(kind, '回存${kind.label}', preview.rows);
      if (kind == FlowKind.recipe) {
        expect(saved.params.single.value, '210');
        expect(saved.children, isEmpty);
      } else {
        final restored = a.libraryPlan(saved).tasks.single;
        expect(restored.recipes.map((r) => r.name), ['沉积乙', '薄膜']);
        expect(restored.params.single.unit, 'W');
        expect(restored.params.single.value, '210');
        expect(restored.recipes.last.params.single.value, '10');
      }
    }
    final backup = await createBackup(a, root);
    await restoreBackup(b, backup);
    final copy = FlowWorkspace(b, '工艺').route(sample.id);
    expect(copy.plan!.toJson(), route().plan!.toJson());
    expect(copy.events.map((e) => e.link.recipe!.name), ['薄膜', '沉积乙']);
  });
  test('离线并发修改保留冲突副本，删除在重连时生效，拒绝坏引用', () async {
    final r = recipe(a, '1');
    await b.mergeSnapshot(await a.snapshot());
    recipe(a, '2', r);
    recipe(b, '3', r);
    final left = await a.snapshot(), right = await b.snapshot();
    await a.mergeSnapshot(right);
    await b.mergeSnapshot(left);
    expect(
      jsonEncode((await a.snapshot())['flowLibrary']),
      jsonEncode((await b.snapshot())['flowLibrary']),
    );
    expect(
      a.library(FlowKind.recipe).map((e) => e.params.single.value).toSet(),
      {'2', '3'},
    );
    a.removeLibraryItem(a.libraryItem(r.id)!);
    await b.mergeSnapshot(await a.snapshot());
    await b.mergeSnapshot(left);
    expect(b.libraryItem(r.id), isNull);
    final bad = await a.snapshot();
    bad['flowLibrary'][0]['children'] = [newLabId()];
    await expectLater(b.mergeSnapshot(bad), throwsFormatException);
  });
  test('v7 实验库安全迁移，旧模板只引入一次，旧样品回退时间', () async {
    final oldDir = Directory('${root.path}/notebook-v7');
    final old = await LabStore.open(oldDir);
    await old.saveFlowTemplate(
      FlowStage(
        name: '清洗',
        tasks: [FlowTask(name: '冲洗', hint: '用量')],
      ),
    );
    await old.saveTemplate(null, '退火', ['温度', '时长']);
    final s = LabSample(id: newLabId(), label: 'S2');
    await FlowWorkspace(old, '旧样品').addSamples([s]);
    old.dispose();
    final db = sqlite3.open('${oldDir.path}/labnote.db');
    db.execute('PRAGMA user_version=7');
    db.execute("DELETE FROM settings WHERE k='flowLibrary'");
    db.close();
    for (var i = 0; i < 2; i++) {
      final upgraded = await openApplicationNotebook(root);
      try {
        expect(upgraded.library(FlowKind.step), hasLength(2));
        expect(upgraded.library(FlowKind.recipe).single.params.last.name, '时长');
        expect(
          upgraded
              .libraryPlan(upgraded.library(FlowKind.module).single)
              .tasks
              .first
              .hint,
          '用量',
        );
        expect(
          FlowWorkspace(upgraded, '旧样品').addedAt(s),
          upgraded.records.single.created,
        );
      } finally {
        upgraded.dispose();
      }
    }
    final source = sqlite3.open(
      '${oldDir.path}/labnote.db',
      mode: OpenMode.readOnly,
    );
    expect(source.select('PRAGMA user_version').single.values.first, 7);
    source.close();
  });
}
