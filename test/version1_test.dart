import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/backup.dart';
import 'package:labnote/model.dart';
import 'package:labnote/record_search.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory d;
  late LabStore a, b;
  Future<LabStore> open(String name) => LabStore.open(
    Directory(p.join(d.path, name)),
    archiveDir: Directory(p.join(d.path, 'docs', name)),
  );
  setUp(() async {
    d = await Directory.systemTemp.createTemp('labnote-v1-');
    a = await open('a');
    b = await open('b');
  });
  tearDown(() async {
    a.dispose();
    b.dispose();
    await d.delete(recursive: true);
  });
  Future<void> sync() async {
    final left = await a.snapshot(), right = await b.snapshot();
    await b.mergeSnapshot(left);
    await a.mergeSnapshot(right);
  }

  Future<void> erase(LabStore store) async {
    await store.setDeleted(store.current!, true);
    await store.emptyTrash(store.dataVersion);
  }

  test(
    'v1 sample fields and dated entries survive history, sync, backup and search',
    () async {
      final when = DateTime(2026, 1, 1);
      final r = LabRecord(
        title: '记录',
        sample: 'S1',
        otherSamples: ['S3', 'S2'],
        project: '器件',
        purpose: '复查',
        conclusion: '待分析',
        batch: 'B01',
        created: when,
        steps: [
          LabStep(
            title: '二',
            time: when.add(const Duration(hours: 1)),
            fields: {'高度 (nm)': '125'},
          ),
          LabStep(title: '一', time: when, note: '边缘'),
          LabStep(title: '三', time: when.add(const Duration(hours: 1))),
        ],
      );
      await a.save(r);
      await a.save(
        r.edit(
          otherSamples: [],
          batch: '',
          purpose: '',
          conclusion: '',
          created: DateTime(2026, 2),
        ),
      );
      await a.restoreVersion(a.current!, r);
      expect(a.current!.steps.map((s) => s.title), ['一', '二', '三']);
      expect(a.current!.samples, ['S1', 'S3', 'S2']);
      expect(
        RecordSearch('S3  b01 边缘 nm 125 复查 分析 2026-01-01').matches(a.current!),
        isTrue,
      );
      expect(RecordSearch('S3').matches(a.current!, sample: 'S2'), isFalse);
      expect(RecordFilter.all.accepts(a.current!), isTrue);
      expect(RecordFilter.conflict.accepts(a.current!), isFalse);
      await sync();
      expect(b.current!.toJson(), a.current!.toJson());
      final md = File(
        p.join(b.archivePath(b.current!), '实验记录.md'),
      ).readAsStringSync();
      for (final phrase in ['B01', '待分析', '复查', 'S1、S3、S2']) {
        expect(md, contains(phrase));
      }
      await b.setDeleted(b.current!, true, step: b.current!.steps.first);
      expect(RecordSearch('边缘').matches(b.current!), isFalse);
      final backup = await createBackup(b, d);
      await restoreBackup(a, backup);
      expect(a.records, hasLength(2));
      expect(a.records.every((e) => e.batch == 'B01'), isTrue);
    },
  );

  test(
    'Standalone templates persist, auto-back up, sync and resolve concurrent edits',
    () async {
      await a.saveTemplate(null, '厚度', ['位置', '高度 (nm)']);
      final id = a.customTemplates.keys.single;
      final backup = await runDailyBackup(a, DateTime(2026, 1));
      expect(backup, isNotNull);
      await restoreBackup(b, backup!);
      expect(b.customTemplates, a.customTemplates);
      await a.saveTemplate(id, '手机', ['厚度']);
      await b.saveTemplate(id, '电脑', ['宽度']);
      await sync();
      expect(a.customTemplates.length, 2);
      expect(a.customTemplates, b.customTemplates);
      await sync();
      expect(a.customTemplates, b.customTemplates);
      await b.removeTemplate(id);
      await sync();
      a.dispose();
      a = await open('a');
      expect(a.customTemplates, b.customTemplates);
      expect(a.customTemplates.length, 1);
    },
  );

  test(
    'A removed template must stay removed when restoring a backup to an empty notebook',
    () async {
      await a.saveTemplate(null, '形貌', ['位置']);
      final kind = a.customTemplates.keys.single;
      await a.save(
        LabRecord(
          title: '检查',
          sample: 'S',
          steps: [
            LabStep(kind: kind, title: '形貌', fields: {'位置': '中心'}),
          ],
        ),
      );
      await a.removeTemplate(kind);
      await restoreBackup(b, await createBackup(a, d));
      expect(b.customTemplates, isEmpty);
      await b.save(b.current!.edit(batch: 'A'));
      expect(b.customTemplates, isEmpty);
      expect(b.current!.steps.single.fields, {'位置': '中心'});
    },
  );

  test(
    'Restoring a cleared backup copy again restores media, never duplicates a live copy',
    () async {
      final file = File(p.join(d.path, 'test.png'))
        ..writeAsStringSync('example');
      final name = await a.importFile(file);
      await a.save(
        LabRecord(
          title: '图片',
          sample: 'S',
          steps: [
            LabStep(title: '图', files: [name]),
          ],
        ),
      );
      final backup = await createBackup(a, d);
      for (var i = 0; i < 3; i++) {
        await erase(a);
        expect(a.mediaFile(name).existsSync(), isFalse);
        expect(await restoreBackup(a, backup), 1);
        expect(await restoreBackup(a, backup), 0);
        expect(a.records.length, 1);
        expect(a.mediaFile(name).readAsStringSync(), 'example');
      }
    },
  );
  test('Backups either side of a step purge can both be restored', () async {
    await a.save(
      LabRecord(
        title: '图',
        sample: 'S',
        steps: [LabStep(title: '原片', note: '原始说明')],
      ),
    );
    await sync();
    await b.save(b.current!.edit(title: '更新'));
    await a.setDeleted(a.current!, true, step: a.current!.steps.single);
    final before = await createBackup(a, d);
    await a.emptyTrash(a.dataVersion);
    final after = await createBackup(a, d);
    expect(await restoreBackup(b, after), 1);
    expect(await restoreBackup(b, before), 1);
    expect(await restoreBackup(b, before), 0);
    expect(b.trashCount, 1);
    expect(b.records.length, 3);
  });
  test('Deleted backup template copies can be restored explicitly', () async {
    await a.saveTemplate(null, '旧模板', ['位置']);
    final backup = await createBackup(a, d);
    await a.removeTemplate(a.customTemplates.keys.single);
    for (var i = 0; i < 2; i++) {
      await restoreBackup(a, backup);
      await restoreBackup(a, backup);
      expect(a.customTemplates.length, 1);
      await a.removeTemplate(a.customTemplates.keys.single);
    }
  });
  for (final whole in [true, false]) {
    test(
      'Offline edits survive a permanent purge on the other device, whole=$whole',
      () async {
        final original = LabRecord(
          title: '初版',
          sample: 'SOI',
          steps: [LabStep(title: '观察', note: '未修改')],
        );
        await a.save(original);
        await sync();
        final file = File(p.join(d.path, 'img.jpg'))
          ..writeAsStringSync('photo');
        final photo = await b.importFile(file);
        final changed = LabStep(
          id: original.steps.single.id,
          title: '观察',
          note: '新增数据',
          files: [photo],
        );
        await b.save(b.current!.edit(steps: [changed]));
        await a.setDeleted(
          a.current!,
          true,
          step: whole ? null : a.current!.steps.first,
        );
        await a.emptyTrash(a.dataVersion);
        a.dispose();
        a = await open('a');
        final metadataA = await a.snapshot(metadataOnly: true);
        final metadataB = await b.snapshot(metadataOnly: true);
        expect(
          LabStore.requiredSyncFiles(metadataA, metadataB),
          contains(photo),
        );
        await sync();
        for (final store in [a, b]) {
          final copy = store.records.singleWhere(
            (r) => r.title.contains('冲突副本'),
          );
          expect(copy.steps.single.note, '新增数据');
          expect(store.mediaFile(photo).readAsStringSync(), 'photo');
        }
        await sync();
        expect(a.records.length, whole ? 1 : 2);
        expect(b.records.length, whole ? 1 : 2);
      },
    );
  }
}
