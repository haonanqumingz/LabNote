import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/instrument_archive.dart';
import 'package:labnote/instrument_io.dart';
import 'package:labnote/model.dart';
import 'package:labnote/backup.dart';
import 'package:labnote/report.dart';
import 'package:labnote/record_search.dart';

void main() {
  late Directory base, usb;
  late LabStore pc;
  late LabRecord record;
  late LabStep pending, related;
  late File csv;
  late InstrumentScan scan;
  late String id;
  Future<LabStore> open(String name) async {
    final db = await LabStore.open(Directory(base.path + '/' + name));
    addTearDown(db.dispose);
    return db;
  }

  setUp(() async {
    base = await Directory.systemTemp.createTemp('labnote-instrument-');
    addTearDown(() => base.delete(recursive: true));
    usb = await Directory(base.path + '/USB_private').create();
    csv = await File(
      usb.path + '/SOI03_001.csv',
    ).writeAsString('private raw acquisition data');
    scan = await scanInstrumentFiles([usb.path]);
    pc = await LabStore.open(
      Directory(base.path + '/desktop'),
      archiveDir: Directory(base.path + '/archive'),
    );
    addTearDown(() => pc.dispose());
    final a = LabSample(label: 'SOI-03'), b = LabSample(label: 'SOI-030');
    id = a.id;
    related = LabStep(title: '测量', sampleIds: [id]);
    pending = LabStep(
      title: '椭偏仪 · 仪器数据',
      kind: 'instrument',
      sampleIds: [id],
      note: '右上角',
      instrument: InstrumentInfo(
        device: '椭偏仪',
        stepId: related.id,
        expectedName: 'SOI03_001.csv',
        location: '3 号机',
      ),
    );
    record = LabRecord(
      title: '测厚',
      participants: [a, b],
      steps: [related, pending],
    );
  });

  test(
    'An enclosing folder must never import the private notebook media',
    () async {
      await pc.save(record);
      final photo = await File(
        base.path + '/photo.jpg',
      ).writeAsBytes([11, 22, 33]);
      final name = await pc.importFile(photo);
      await expectLater(scanForArchive(pc, [base.path]), throwsFormatException);
      await expectLater(
        scanForArchive(pc, [pc.mediaFile(name).path, csv.path]),
        throwsFormatException,
      );
      final mixed = await scanInstrumentFiles([
        pc.mediaFile(name).path,
        csv.path,
      ]);
      await expectLater(
        archiveInstrument(
          pc,
          record,
          mixed,
          copy: false,
          device: '显微镜',
          sampleIds: [id],
        ),
        throwsFormatException,
      );
      expect(pc.current!.revision, record.revision);
    },
  );

  test(
    'Export and search cover the complete file list without any local paths',
    () async {
      await pc.save(record);
      for (var i = 1; i <= 5; i++) {
        await File(
          usb.path + '/image_0' + i.toString() + '.tif',
        ).writeAsString('raw image data ' + i.toString());
      }
      final all = await scanForArchive(pc, [usb.path]);
      final saved = await archiveInstrument(
        pc,
        record,
        all,
        copy: false,
        device: '显微镜',
        sampleIds: [id],
        related: related,
      );
      final current = pc.current!;
      expect(
        RecordSearch(
          'image_05.tif',
        ).matches(current, identity: record.participants.first),
        isTrue,
      );
      expect(
        RecordSearch(
          'image_05.tif',
        ).matches(current, identity: record.participants.last),
        isFalse,
      );
      expect(RecordFilter.media.accepts(current, sampleId: id), isTrue);
      for (final ext in ['csv', 'html']) {
        final out = File(base.path + '/report.' + ext);
        expect(await writeReport(pc, current, out), 0);
        final text = await out.readAsString();
        expect(text, contains(related.id));
        for (final file in saved.instrument!.files) {
          expect(text, contains(file.name));
          expect(text, contains(file.digest));
        }
        expect(text, isNot(contains('USB_private')));
        expect(text, isNot(contains('raw image data')));
      }
    },
  );

  test(
    'Phone to desktop to phone keeps identity, with raw data and paths only on PC',
    () async {
      final phone = await open('phone');
      await phone.save(record);
      expect(await pc.mergeSnapshot(await phone.snapshot()), 1);
      final match = suggestInstrument(pc, scan).first;
      expect(match.pending!.id, pending.id);
      expect(match.sampleIds, [id]);
      expect(match.related!.id, related.id);
      expect(match.reason, contains('登记文件名'));
      expect(match.reason, contains('样品编号'));
      final other = await File(
        usb.path + '/SOI-030.csv',
      ).writeAsString('other');
      final otherMatch = suggestInstrument(
        pc,
        await scanInstrumentFiles([other.path]),
      );
      expect(otherMatch.single.pending, isNull);
      expect(otherMatch.single.sampleIds, [record.participants.last.id]);
      final generic = await File(
        usb.path + '/0001.csv',
      ).writeAsString('random');
      expect(
        suggestInstrument(pc, await scanInstrumentFiles([generic.path])),
        isEmpty,
      );
      final saved = await archiveInstrument(
        pc,
        match.record,
        scan,
        copy: true,
        device: match.device,
        sampleIds: match.sampleIds,
        pending: match.pending,
        related: match.related,
      );
      final info = saved.instrument!;
      expect(saved.id, pending.id);
      expect(saved.note, pending.note);
      expect(info.status, InstrumentStatus.copied);
      expect(info.stepId, related.id);
      expect(info.files.single.name, 'SOI03_001.csv');
      expect(pc.current!.steps.length, 2);
      expect(await csv.readAsString(), 'private raw acquisition data');
      final local = localInstrumentScan(pc, info)!;
      expect(local.folder.path, contains('仪器原件'));
      await usb.delete(recursive: true);
      expect(await checkInstrumentFiles(local), InstrumentCheck.valid);
      final data = await pc.snapshot();
      expect(data['files'], isEmpty);
      for (final json in [jsonEncode(data), jsonEncode(pc.backupData())]) {
        expect(json, isNot(contains('USB_private')));
        expect(json, isNot(contains('仪器原件')));
        expect(json, isNot(contains('private raw acquisition data')));
        expect(
          json,
          isNot(
            contains(base.uri.pathSegments.where((s) => s.isNotEmpty).last),
          ),
        );
      }
      expect(await phone.mergeSnapshot(data), 1);
      final onPhone = phone.current!.steps.singleWhere(
        (s) => s.instrument != null,
      );
      expect(onPhone.instrument!.toJson(), info.toJson());
      expect(localInstrumentScan(phone, info), isNull);
      final backup = await createBackup(pc, base);
      final restored = await open('restored');
      await restoreBackup(restored, backup);
      expect(localInstrumentScan(restored, info), isNull);
      await relinkInstrument(restored, info, local.folder);
      expect(
        await checkInstrumentFiles(localInstrumentScan(restored, info)!),
        InstrumentCheck.valid,
      );
      pc.dispose();
      pc = await LabStore.open(
        Directory(base.path + '/desktop'),
        archiveDir: Directory(base.path + '/archive'),
      );
      expect(localInstrumentScan(pc, info)!.folder.path, local.folder.path);
      await pc.setDeleted(pc.current!, true);
      await pc.emptyTrash(pc.dataVersion);
      expect(await checkInstrumentFiles(local), InstrumentCheck.valid);
    },
  );

  test(
    'Linked data must match after moving, and a failed re-link retains original mapping',
    () async {
      await pc.save(record);
      final saved = await archiveInstrument(
        pc,
        record,
        scan,
        copy: false,
        device: '椭偏仪',
        sampleIds: [id],
      );
      final info = saved.instrument!;
      expect(info.status, InstrumentStatus.linked);
      expect(await instrumentRoot(pc)!.exists(), false);
      final original = localInstrumentScan(pc, info)!;
      final newDir = await usb.rename(base.path + '/moved');
      expect(await checkInstrumentFiles(original), InstrumentCheck.missing);
      final moved = File(newDir.path + '/SOI03_001.csv');
      await moved.writeAsString('private raw acquisition datX');
      await expectLater(
        relinkInstrument(pc, info, newDir),
        throwsFormatException,
      );
      expect(localInstrumentScan(pc, info)!.folder.path, original.folder.path);
      await moved.writeAsString('private raw acquisition data');
      await relinkInstrument(pc, info, newDir);
      expect(
        await checkInstrumentFiles(localInstrumentScan(pc, info)!),
        InstrumentCheck.valid,
      );
      final again = await scanInstrumentFiles([newDir.path]);
      expect(existingInstrumentCount(pc, again), 1);
      await expectLater(
        archiveInstrument(
          pc,
          pc.current!,
          again,
          copy: false,
          device: '椭偏仪',
          sampleIds: [id],
        ),
        throwsFormatException,
      );
      expect(pc.current!.steps, hasLength(3));
      await pc.setDeleted(pc.current!, true);
      await pc.emptyTrash(pc.dataVersion);
      expect(await moved.readAsString(), 'private raw acquisition data');
    },
  );

  test(
    'Invalid assignments, changed originals or stale experiments cannot finalize a pending entry',
    () async {
      await pc.save(record);
      await expectLater(
        archiveInstrument(
          pc,
          record,
          scan,
          copy: true,
          device: '椭偏仪',
          sampleIds: [record.participants.last.id],
          pending: pending,
          related: related,
        ),
        throwsFormatException,
      );
      expect(await instrumentRoot(pc)!.exists(), false);
      await csv.writeAsString('changed');
      await expectLater(
        archiveInstrument(
          pc,
          record,
          scan,
          copy: false,
          device: '椭偏仪',
          sampleIds: [id],
          pending: pending,
        ),
        throwsFormatException,
      );
      await pc.save(record.edit(title: '修改'));
      await expectLater(
        archiveInstrument(
          pc,
          record,
          scan,
          copy: false,
          device: '椭偏仪',
          sampleIds: [id],
        ),
        throwsStateError,
      );
      expect(pc.current!.steps.last.instrument!.registered, isFalse);
      expect(
        () => InstrumentInfo(device: '设备', location: r'D:\secret'),
        throwsFormatException,
      );
      expect(
        () => InstrumentInfo(device: '设备', expectedName: 'sub/name.csv'),
        throwsFormatException,
      );
    },
  );
}
