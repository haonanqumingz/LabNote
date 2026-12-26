import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/model.dart';

void main() {
  late Directory sandbox, laptopDir, phoneDir;
  late LabStore laptop, phone;
  late LabRecord original;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('labnote_trash_conflict_');
    laptopDir = Directory('${sandbox.path}/laptop');
    phoneDir = Directory('${sandbox.path}/phone');
    laptop = await LabStore.open(laptopDir);
    phone = await LabStore.open(phoneDir);
    original = LabRecord(
      title: '光刻实验',
      sample: 'SOI-03',
      steps: [
        LabStep(title: '清洗'),
        LabStep(title: '显影', note: '保留原始观察'),
        LabStep(title: '复查'),
      ],
    );
    await laptop.save(original);
    await phone.mergeSnapshot(await laptop.snapshot());
  });

  tearDown(() async {
    laptop.dispose();
    phone.dispose();
    await sandbox.delete(recursive: true);
  });

  Map<String, dynamic> contents(LabStore store) => {
    for (final r in [...store.records, ...store.trash]) r.id: r.toJson(),
  };

  Future<void> exchange({bool unchanged = false}) async {
    // Capture both offline branches before either side merges.
    final deskCopy = await laptop.snapshot();
    final handCopy = await phone.snapshot();
    final a = await laptop.mergeSnapshot(handCopy);
    final b = await phone.mergeSnapshot(deskCopy);
    if (unchanged) expect([a, b], [0, 0]);
    expect(contents(laptop), contents(phone));
  }

  Future<void> reopen() async {
    final before = contents(laptop);
    laptop.dispose();
    phone.dispose();
    laptop = await LabStore.open(laptopDir);
    phone = await LabStore.open(phoneDir);
    expect(contents(laptop), before);
    expect(contents(phone), before);
    await exchange(unchanged: true);
  }

  // Force both lexical branch orders, independent of randomly generated IDs.
  for (final digit in ['0', 'f']) {
    test(
      'delete vs edit keeps the original ID in trash and one visible edit ($digit)',
      () async {
        final deleting = digit == '0' ? phone : laptop;
        final editing = digit == '0' ? laptop : phone;
        await deleting.setDeleted(deleting.records.single, true);
        final edit = editing.records.single.edit(
          title: '离线修订',
          steps: [
            ...original.steps,
            LabStep(title: '补录', note: '边缘有残胶'),
          ],
        );
        await editing.save(
          LabRecord.fromJson({...edit.toJson(), 'revision': digit * 32}),
        );

        await exchange();
        await exchange(unchanged: true);
        await reopen();
        final copy = laptop.records.single;
        expect(copy.id, isNot(original.id));
        expect(copy.title, contains('离线修订'));
        expect(copy.title, contains('冲突副本'));
        expect(copy.steps.last.note, '边缘有残胶');
        for (final store in [phone, laptop]) {
          final deleted = store.trash.single;
          expect(deleted.id, original.id);
          expect(deleted.title, original.title);
          expect(deleted.steps, hasLength(3));
          expect(store.records.single.toJson(), copy.toJson());
        }

        await phone.setDeleted(phone.trash.single, false);
        await exchange();
        await exchange(unchanged: true);
        await reopen();
        for (final store in [phone, laptop]) {
          expect(store.trash, isEmpty);
          expect(store.records, hasLength(2));
          expect(
            store.records.singleWhere((r) => r.id == original.id).title,
            original.title,
          );
          expect(
            store.records.singleWhere((r) => r.id == copy.id).toJson(),
            copy.toJson(),
          );
        }
      },
    );
  }

  for (final stepOnly in [false, true]) {
    test(
      'concurrent deletion of the same ${stepOnly ? 'step' : 'experiment'} produces no duplicate',
      () async {
        final target = stepOnly ? original.steps[1] : null;
        await laptop.setDeleted(laptop.records.single, true, step: target);
        await Future<void>.delayed(const Duration(milliseconds: 35));
        await phone.setDeleted(phone.records.single, true, step: target);
        LabRecord branch(LabStore store) =>
            stepOnly ? store.records.single : store.trash.single;
        DateTime? removedAt(LabStore store) => stepOnly
            ? branch(store).deletedSteps.single.deletedAt
            : branch(store).deletedAt;
        expect(branch(laptop).revision, isNot(branch(phone).revision));
        expect(removedAt(laptop), isNot(removedAt(phone)));

        await exchange();
        await exchange(unchanged: true);
        await reopen();
        for (final store in [phone, laptop]) {
          expect(branch(store).id, original.id);
          expect(removedAt(store), isNotNull);
          if (stepOnly) {
            expect(store.trash, isEmpty);
            expect(branch(store).steps.map((s) => s.title), ['清洗', '复查']);
            expect(branch(store).deletedSteps.single.id, target!.id);
          } else {
            expect(store.records, isEmpty);
          }
        }
        final deleted = branch(laptop);
        await laptop.setDeleted(
          deleted,
          false,
          step: stepOnly ? deleted.deletedSteps.single : null,
        );
        await exchange();
        await exchange(unchanged: true);
        await reopen();
        for (final store in [phone, laptop]) {
          expect(store.trash, isEmpty);
          final restored = store.records.single;
          expect(restored.id, original.id);
          expect(restored.deletedSteps, isEmpty);
          expect(
            restored.steps.map((s) => s.toJson()),
            original.steps.map((s) => s.toJson()),
          );
        }
      },
    );
  }
}
