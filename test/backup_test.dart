import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/backup.dart';
import 'package:labnote/model.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory sandbox, exports, archive;
  late LabStore store, destination;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('labnote-backup-');
    archive = Directory(p.join(sandbox.path, 'documents', '实验记录'));
    exports = Directory(p.join(sandbox.path, '我的备份'));
    store = await LabStore.open(
      Directory(p.join(sandbox.path, 'source')),
      archiveDir: archive,
    );
    destination = await LabStore.open(
      Directory(p.join(sandbox.path, 'destination')),
    );
  });

  tearDown(() async {
    stopDailyBackup(store);
    store.dispose();
    destination.dispose();
    await sandbox.delete(recursive: true);
  });

  Future<String> media(String name, List<int> bytes) async {
    final file = await File(p.join(sandbox.path, name)).writeAsBytes(bytes);
    return store.importFile(file);
  }

  Future<File> manifest(Map<String, dynamic> data) async {
    final bytes = utf8.encode(jsonEncode(data));
    return File(p.join(sandbox.path, '测试.labnote')).writeAsBytes([
      ...ascii.encode('LABNOTE1'),
      ...(ByteData(8)..setUint64(0, bytes.length)).buffer.asUint8List(),
      ...sha256.convert(bytes).bytes,
      ...bytes,
    ]);
  }

  test(
    'Restores original media from history, removed steps and trashed experiments',
    () async {
      final original = await media(
        '原图.jpg',
        Uint8List(1024 * 1024 + 19)..last = 41,
      );
      final sound = await media('录音.m4a', [1, 2, 3, 4]);
      final trashImage = await media('另一张.png', [137, 80, 78, 71]);
      final first = LabRecord(
        title: '原实验',
        sample: 'SOI-01',
        steps: [
          LabStep(title: '原图', files: [original]),
        ],
      );
      await store.save(first);
      final audio = LabStep(title: '语音', files: [sound]);
      final second = first.edit(title: '新标题', steps: [audio]);
      await store.save(second);
      await store.setDeleted(second, true, step: audio);
      final trash = LabRecord(
        title: '旧实验',
        sample: 'SOI-02',
        steps: [
          LabStep(title: '照片', files: [trashImage]),
        ],
      );
      await store.save(trash);
      await store.setDeleted(trash, true);
      store.writeDraft('private', 'device-only-secret');
      await File(
        p.join(store.rootPath, 'pair.json'),
      ).writeAsString('private-pairing-code');

      final file = await createBackup(store, exports);
      expect(file.path, endsWith('.labnote'));
      final raw = latin1.decode(await file.readAsBytes());
      expect(raw, isNot(contains('device-only-secret')));
      expect(raw, isNot(contains('private-pairing-code')));
      final summary = await verifyBackup(file);
      expect(summary.records, 2);
      expect(summary.history, greaterThan(0));
      expect(summary.attachments, 3);
      expect(exports.listSync().single.path, file.path);
      await restoreBackup(destination, file);
      expect(destination.records.single.title, '新标题');
      expect(destination.records.single.deletedSteps.single.id, audio.id);
      expect(destination.trash.single.id, trash.id);
      expect(
        destination.historyFor(first.id).map((r) => r.revision),
        contains(first.revision),
      );
      for (final name in [original, sound, trashImage]) {
        final hash = await sha256
            .bind(destination.mediaFile(name).openRead())
            .single;
        expect(hash.toString(), name.split('.').first);
      }
      expect(destination.readDraft('private'), isNull);
    },
  );

  test(
    'Damage to metadata, attachments, length or EOF cannot partially import',
    () async {
      final image = await media('photo.jpg', [1, 3, 5, 7]);
      await store.save(
        LabRecord(
          title: '新增',
          sample: 'S1',
          steps: [
            LabStep(title: '图片', files: [image]),
          ],
        ),
      );
      await destination.save(LabRecord(title: '保留', sample: 'S2'));
      final bytes = await (await createBackup(store, exports)).readAsBytes();
      final badHeader = Uint8List.fromList(bytes);
      badHeader[16] ^= 1;
      final badMedia = Uint8List.fromList(bytes);
      badMedia.last ^= 1;
      for (final damaged in [
        badHeader,
        Uint8List.fromList(bytes)..fillRange(8, 16, 0),
        Uint8List.fromList(bytes)..fillRange(8, 16, 255),
        bytes.sublist(0, 30),
        badMedia,
        bytes.sublist(0, bytes.length - 1),
        [...bytes, 0],
      ]) {
        final file = await File(
          p.join(sandbox.path, '损坏.labnote'),
        ).writeAsBytes(damaged);
        await expectLater(verifyBackup(file), throwsFormatException);
        await expectLater(
          restoreBackup(destination, file),
          throwsFormatException,
        );
        expect(destination.records.single.title, '保留');
        expect(destination.mediaFile(image).existsSync(), isFalse);
        expect(
          Directory(destination.rootPath).listSync().where(
            (f) => p.basename(f.path).startsWith('.labnote-restore-'),
          ),
          isEmpty,
        );
      }
    },
  );

  test(
    'A well-formed checksum never authorizes a path supplied as an attachment name',
    () async {
      final record = LabRecord(
        title: '路径检查',
        sample: 'S1',
        steps: [LabStep(title: '照片')],
      );
      final json = record.toJson();
      json['steps'][0]['files'] = ['../../outside.jpg'];
      final source = await manifest({
        ...store.backupData(),
        'records': [json],
      });
      await expectLater(verifyBackup(source), throwsFormatException);
      await expectLater(
        restoreBackup(destination, source),
        throwsFormatException,
      );
      expect(destination.records, isEmpty);
      expect(File(p.join(sandbox.path, 'outside.jpg')).existsSync(), isFalse);
    },
  );

  test(
    'Rejects invalid metadata even with a matching manifest checksum',
    () async {
      final record = LabRecord(title: '旧实验', sample: 'S1').toJson();
      for (final change in [
        {
          'history': [record],
        },
        {
          'records': [record],
          'purged': [record['id']],
        },
        {'templates': 42},
        {
          'files': {'x': 'abc'},
        },
        {'schema': 99},
      ]) {
        final source = await manifest({...store.backupData(), ...change});
        await expectLater(verifyBackup(source), throwsFormatException);
        await expectLater(
          restoreBackup(destination, source),
          throwsFormatException,
        );
        expect(destination.records, isEmpty);
      }
    },
  );

  test('A schema 3 notebook can still be verified and restored', () async {
    final legacy =
        {
            ...store.backupData(),
            'schema': 3,
            'records': [LabRecord(title: '旧实验', sample: 'S1').toJson()],
          }
          ..remove('templates')
          ..remove('clearedVersions');
    final source = await manifest(legacy);
    expect(await verifyBackup(source), (
      records: 1,
      history: 0,
      attachments: 0,
    ));
    expect(await restoreBackup(destination, source), 1);
    expect(destination.records.single.title, '旧实验');
  });

  test(
    'Corrupt or missing originals fail without replacing an earlier backup',
    () async {
      final image = await media('image.jpg', [11, 22]);
      await store.save(
        LabRecord(
          title: '有效副本',
          sample: 'S1',
          steps: [
            LabStep(title: '图', files: [image]),
          ],
        ),
      );
      final good = await createBackup(store, exports);
      final bytes = await good.readAsBytes();
      await store.mediaFile(image).writeAsBytes([11, 33]);
      await expectLater(createBackup(store, exports), throwsFormatException);
      await store.mediaFile(image).delete();
      await expectLater(
        createBackup(store, exports),
        throwsA(isA<FileSystemException>()),
      );
      expect(exports.listSync().single.path, good.path);
      expect(await good.readAsBytes(), bytes);
      await restoreBackup(destination, good);
      expect(await destination.mediaFile(image).readAsBytes(), [11, 22]);
    },
  );

  test(
    'A cleared trash keeps its deletion markers without reviving purged media',
    () async {
      final photo = await media('removed.jpg', [5, 6, 7]);
      final step = LabStep(title: '照片', files: [photo]);
      final kept = LabRecord(title: '保留实验', sample: 'S1', steps: [step]);
      final removed = LabRecord(title: '丢弃实验', sample: 'S2');
      await store.save(kept);
      await store.setDeleted(kept, true, step: step);
      await store.save(removed);
      await store.setDeleted(removed, true);
      await store.emptyTrash(store.dataVersion);
      await restoreBackup(destination, await createBackup(store, exports));
      expect(destination.records.single.allSteps, isEmpty);
      expect(
        destination.backupData()['purged'],
        unorderedEquals([removed.id, '${kept.id}/${step.id}']),
      );
      expect(destination.mediaFile(photo).existsSync(), isFalse);
      expect(destination.trashCount, 0);
    },
  );

  test(
    'Equal-length damage to an automatic backup triggers a new copy without deleting the old file',
    () async {
      final day = DateTime(2026, 12, 1);
      final file = await media('样品.jpg', [1, 3, 5]);
      await store.save(
        LabRecord(
          title: '照片',
          sample: 'S1',
          steps: [
            LabStep(title: '照片', files: [file]),
          ],
        ),
      );
      final first = (await runDailyBackup(store, day))!;
      final broken = await first.readAsBytes();
      broken.last ^= 1;
      await first.writeAsBytes(broken, flush: true);
      final replacement = await runDailyBackup(store, day);
      expect(replacement, isNotNull);
      expect(replacement!.path, isNot(first.path));
      expect(await first.readAsBytes(), broken);
      expect(await runDailyBackup(store, day), isNull);
      await restoreBackup(destination, replacement);
      expect(await destination.mediaFile(file).readAsBytes(), [1, 3, 5]);
      final badHeader = await replacement.readAsBytes();
      badHeader[16] ^= 1;
      await replacement.writeAsBytes(badHeader, flush: true);
      expect(
        await runDailyBackup(store, day.add(const Duration(days: 1))),
        isNotNull,
      );
    },
  );

  test(
    'Corrupt automatic backup and missing originals report failure, preserving the damaged file',
    () async {
      final day = DateTime(2026, 12, 2);
      final name = await media('照片.jpg', [7, 8, 9]);
      await store.save(
        LabRecord(
          title: '照片',
          sample: 'S2',
          steps: [
            LabStep(title: '照片', files: [name]),
          ],
        ),
      );
      final first = (await runDailyBackup(store, day))!;
      final broken = await first.readAsBytes();
      broken.last ^= 1;
      await first.writeAsBytes(broken);
      await store.mediaFile(name).delete();
      await expectLater(
        runDailyBackup(store, day),
        throwsA(isA<FileSystemException>()),
      );
      expect(first.parent.listSync().single.path, first.path);
      expect(await first.readAsBytes(), broken);
    },
  );

  test(
    'A valid file under another snapshot name cannot suppress a daily backup',
    () async {
      final day = DateTime(2026, 12, 3);
      await store.save(LabRecord(title: '第一版', sample: 'S3'));
      final first = (await runDailyBackup(store, day))!;
      final mislabeled = first.path.replaceFirst(
        RegExp(r'-[a-f0-9]{20}-'),
        '-00000000000000000000-',
      );
      final renamed = await first.rename(mislabeled);
      expect((await verifyBackup(renamed)).records, 1);
      final replacement = await runDailyBackup(store, day);
      expect(replacement, isNotNull);
      expect(renamed.existsSync(), isTrue);
      expect((await verifyBackup(replacement!)).records, 1);
    },
  );

  test(
    'Daily backup handles restarts, changes, custom paths and incomplete files',
    () async {
      final today = DateTime(2026, 5, 7, 11);
      final tomorrow = DateTime(2026, 5, 8, 9);
      expect(await runDailyBackup(store, today), isNull);
      await destination.save(LabRecord(title: '未启用归档', sample: 'S0'));
      expect(await runDailyBackup(destination, today), isNull);
      store.setBackupDirectory(exports);
      await store.save(LabRecord(title: '每日备份', sample: 'S1'));
      final first = (await runDailyBackup(store, today))!;
      expect(first.parent.path, exports.path);
      final root = Directory(store.rootPath);
      store.dispose();
      store = await LabStore.open(root, archiveDir: archive);
      expect(await runDailyBackup(store, today), isNull);
      expect(await runDailyBackup(store, tomorrow), isNull);
      await store.toggleDone();
      expect(await runDailyBackup(store, today), isNull);
      final second = (await runDailyBackup(store, tomorrow))!;
      expect(second.path, isNot(first.path));
      await second.writeAsBytes([0]);
      final repaired = (await runDailyBackup(store, tomorrow))!;
      expect(repaired.lengthSync(), greaterThan(1));
      expect(first.existsSync(), isTrue);
    },
  );
}
