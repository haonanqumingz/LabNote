import 'dart:io';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/backup.dart';
import 'package:labnote/model.dart';
import 'package:labnote/report.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory root;
  late LabStore store;
  late LabSample a, b;
  late LabRecord run;
  LabStep reading(String value, LabSample s, {String? id}) => LabStep(
    title: '膜厚',
    kind: 'measurement',
    sampleIds: [s.id],
    id: id,
    reading: LabReading(
      metric: '膜厚',
      method: '椭偏',
      point: '中心',
      repeat: 1,
      value: value,
      unit: 'nm',
    ),
  );
  setUp(() async {
    root = await Directory.systemTemp.createTemp('labnote-lineage-');
    store = await LabStore.open(Directory(root.path + '/db'));
    a = LabSample(label: 'A', batch: 'B01');
    b = LabSample(label: 'B', batch: 'B01');
    run = LabRecord(
      title: '对照组',
      participants: [a, b],
      steps: [
        LabStep(title: '共同操作', sampleIds: [a.id, b.id]),
        LabStep(title: '未确认', sampleIds: []),
        reading('0.00', a),
        reading('', b),
      ],
    );
    await store.save(run);
  });
  tearDown(() async {
    store.dispose();
    await root.delete(recursive: true);
  });
  test(
    'Adding a third specimen cannot expand scopes. Archived versions and current SQL match',
    () async {
      final c = LabSample(label: 'C', parentId: a.id);
      final updated = run.edit(participants: [a, b, c]);
      await store.save(updated);
      expect(store.current!.steps.first.sampleIds, [a.id, b.id]);
      expect(store.current!.steps[1].sampleIds, isEmpty);
      expect(store.historyFor(run.id).single.participants, hasLength(2));
      expect(() => updated.edit(participants: [a, c]), throwsFormatException);
      expect(
        () => updated.edit(
          steps: [
            reading('12', b).withSamples([a.id, b.id]),
          ],
        ),
        throwsFormatException,
      );
      final copy = await createBackup(store, root);
      final other = await LabStore.open(Directory(root.path + '/other'));
      addTearDown(other.dispose);
      await restoreBackup(other, copy);
      expect(other.current!.toJson(), updated.toJson());
      final db = sqlite3.open(
        other.rootPath + '/labnote.db',
        mode: OpenMode.readOnly,
      );
      addTearDown(db.close);
      expect(db.select('PRAGMA foreign_key_check'), isEmpty);
      expect(db.select('SELECT * FROM participants'), hasLength(3));
      expect(
        db.select('SELECT * FROM step_samples WHERE specimen=?', [c.id]),
        isEmpty,
      );
      expect(
        db.select('SELECT parent FROM specimens WHERE id=?', [
          c.id,
        ]).single['parent'],
        a.id,
      );
      expect(
        db.select('SELECT raw_value FROM readings').map((r) => r['raw_value']),
        unorderedEquals(['0.00', '']),
      );
      await other.setDeleted(other.current!, true);
      await other.emptyTrash(other.dataVersion);
      for (final table in [
        'specimens',
        'steps',
        'participants',
        'step_samples',
        'readings',
      ]) {
        expect(db.select('SELECT * FROM $table'), isEmpty);
      }
    },
  );
  test(
    'A bad sample reference or lost identity cannot silently become a local step',
    () async {
      final target = await LabStore.open(Directory(root.path + '/other'));
      addTearDown(target.dispose);
      for (final error in [
        'foreign',
        'missing',
        'multiple',
        'empty',
        'missing-participants',
      ]) {
        final data = await store.snapshot();
        final r = data['records'].single;
        final s = r['steps'].last;
        if (error == 'foreign') s['sampleIds'] = [LabSample(label: 'A').id];
        if (error == 'missing') s.remove('sampleIds');
        if (error == 'multiple') s['sampleIds'] = [a.id, b.id];
        if (error == 'empty') s['sampleIds'] = [];
        if (error == 'missing-participants') r.remove('participants');
        await expectLater(target.mergeSnapshot(data), throwsFormatException);
        expect(target.records, isEmpty);
      }
    },
  );
  test(
    'An annotated picture has a full original reference and stays within its scope',
    () async {
      final name = await store.importFile(
        await File(root.path + '/image.jpg').writeAsBytes([1, 2, 3]),
      );
      final derived = await store.importFile(
        await File(root.path + '/marks.png').writeAsBytes([4, 5, 6]),
      );
      final photo = LabStep(
        title: '照片',
        kind: 'photo',
        files: [name],
        sampleIds: [a.id],
      );
      final annotated = LabStep(
        title: '标注',
        kind: 'photo',
        files: [derived],
        sourceFile: name,
        sampleIds: [a.id],
      );
      expect(
        () => run.edit(
          steps: [
            photo,
            annotated.withSamples([b.id]),
          ],
        ),
        throwsFormatException,
      );
      await store.save(run.edit(steps: [photo, annotated]));
      expect(
        LabRecord.fromJson(store.current!.toJson()).steps.last.sourceFile,
        name,
      );
    },
  );
  test(
    'CSV has one row per reading, identifies the actual specimen and distinguishes blank from zero',
    () async {
      final file = File(root.path + '/scope.csv');
      await writeReport(store, run, file);
      final csv = utf8.decode(await file.readAsBytes());
      final lines = csv.trim().split('\r\n');
      expect(lines, hasLength(5));
      expect(lines[1], contains('"共同 · A、B"'));
      expect(lines[2], contains('"待确认"'));
      expect(lines[3], contains('"0.00"'));
      expect(lines[3], contains('"A","' + a.id + '"'));
      expect(lines[4], contains('"未测"'));
      expect(lines[4], contains('"B","' + b.id + '"'));
      expect(lines[4], contains(run.revision));
      final html = File(root.path + '/scope.html');
      await writeReport(store, run, html);
      expect(html.readAsStringSync(), contains('适用样品　<b>B</b>'));
    },
  );
  test(
    'Two offline corrections keep both readings and replay creates no duplicates',
    () async {
      final target = await LabStore.open(Directory(root.path + '/other'));
      addTearDown(target.dispose);
      await target.mergeSnapshot(await store.snapshot());
      final id = run.steps[2].id;
      for (final s in [target, store]) {
        await s.save(
          s.current!.edit(
            steps: [
              for (final step in s.current!.allSteps)
                if (step.id == id)
                  reading(s == store ? '12.5' : '14.2', a, id: id)
                else
                  step,
            ],
          ),
        );
      }
      for (int n = 0; n < 3; n++) {
        final left = await store.snapshot(), right = await target.snapshot();
        await target.mergeSnapshot(left);
        await store.mergeSnapshot(right);
      }
      for (final s in [target, store]) {
        expect(s.records, hasLength(2));
        expect(s.records.where((r) => r.title.contains('冲突副本')), hasLength(1));
        expect(
          s.records.map(
            (r) => r.steps.singleWhere((step) => step.id == id).reading!.value,
          ),
          unorderedEquals(['12.5', '14.2']),
        );
      }
    },
  );
}
