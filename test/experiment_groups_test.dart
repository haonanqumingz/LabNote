import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/experiment_groups.dart';
import 'package:labnote/model.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temp;
  late LabStore store;
  Future<LabStore> open() => LabStore.open(
    Directory(p.join(temp.path, 'db')),
    archiveDir: Directory(p.join(temp.path, 'archive')),
  );
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('labnote-library-');
    store = await open();
  });
  tearDown(() async {
    store.dispose();
    await temp.delete(recursive: true);
  });

  test(
    'Group by start day or project, remember locally and ignore later edits',
    () async {
      final early = LabRecord(
        title: '第一次',
        project: '项目甲',
        sample: '1',
        created: DateTime(2026, 12, 12, 9),
      );
      final late = LabRecord(
        title: '第二次',
        project: '项目甲',
        sample: '2',
        created: DateTime(2026, 12, 14, 12),
      );
      final other = LabRecord(
        title: '第三次',
        project: '  ',
        sample: '3',
        created: DateTime(2026, 12, 14, 15),
      );
      for (final record in [late, other, early]) {
        await store.save(record);
      }
      await store.save(early.edit(title: '复查旧实验'));
      expect(store.byProject, isFalse);
      final days = groupExperiments(store.records, byProject: false);
      expect(days.map((g) => g.title), ['2026年12月14日', '2026年12月12日']);
      expect(days.first.records.map((e) => e.id), [other.id, late.id]);
      final before = await store.snapshot();
      await store.markSynced();
      store.setByProject(true);
      expect(store.syncLabel, '已同步');
      store.dispose();
      store = await open();
      expect(store.byProject, isTrue);
      final projects = groupExperiments(
        store.records,
        byProject: store.byProject,
      );
      expect(projects.map((g) => g.title), ['未分类', '项目甲']);
      expect(projects.last.records.map((r) => r.id), [late.id, early.id]);
      expect(await store.snapshot(), before);
      await store.setDeleted(projects.first.records.single, true);
      expect(
        groupExperiments(store.records, byProject: true).single.title,
        '项目甲',
      );
    },
  );

  test(
    'Removing a step filters both exports, preserves originals and restores order after reopen',
    () async {
      final first = LabStep(title: '第一次', note: '只在回收站');
      final record = LabRecord(
        title: '记录',
        sample: 'A',
        steps: [
          first,
          LabStep(title: '第二次'),
        ],
      );
      await store.save(record);
      await store.setDeleted(record, true, step: first);
      await store.addStep(LabStep(title: '第三次'));
      final md = File(p.join(store.archivePath(record), '实验记录.md'));
      final data = File(p.join(store.archivePath(record), '实验参数.json'));
      expect(md.readAsStringSync(), isNot(contains(first.note)));
      expect(data.readAsStringSync(), isNot(contains(first.note)));
      expect(jsonDecode(data.readAsStringSync())['steps'], hasLength(2));
      await store.setDeleted(store.current!, true);
      expect(md.existsSync(), isTrue);
      store.dispose();
      store = await open();
      expect(store.current, isNull);
      expect(store.records, isEmpty);
      expect(store.trash.single.deletedSteps.single.note, first.note);
      await store.setDeleted(store.trash.single, false);
      await store.setDeleted(
        store.current!,
        false,
        step: store.current!.deletedSteps.single,
      );
      expect(store.current!.steps.map((s) => s.title), ['第一次', '第二次', '第三次']);
      expect(md.readAsStringSync(), contains(first.note));
      expect(jsonDecode(data.readAsStringSync())['steps'], hasLength(3));
    },
  );

  test('Stale confirmation cannot delete an updated experiment', () async {
    final original = LabRecord(title: '旧标题', sample: 'S1');
    await store.save(original);
    await store.save(original.edit(title: '新标题'));
    await expectLater(store.setDeleted(original, true), throwsStateError);
    expect(store.current!.title, '新标题');
    expect(store.trash, isEmpty);
  });
}
