import 'dart:io';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/flow.dart';
import 'package:labnote/model.dart';
import 'package:labnote/backup.dart';
import 'package:labnote/migration.dart';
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
