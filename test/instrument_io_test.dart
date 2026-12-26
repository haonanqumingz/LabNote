import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/instrument_io.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory sandbox, usb, root;
  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('labnote-instrument-');
    usb = await Directory(p.join(sandbox.path, '仪器数据')).create();
    root = Directory(p.join(sandbox.path, '归档', '数据'));
  });
  tearDown(() async => sandbox.delete(recursive: true));

  Future<File> raw(String relative, List<int> bytes) async {
    final f = File(p.joinAll([usb.path, ...relative.split('/')]));
    await f.parent.create(recursive: true);
    return f.writeAsBytes(bytes);
  }

  File archived(InstrumentScan copy, String path) =>
      File(p.joinAll([copy.folder.path, ...path.split('/')]));

  test(
    'Preview indexes only selected data, excludes empty files and shortcuts, and preserves equal-content names',
    () async {
      final a = await raw('样品甲/测点-1.CSV', [1, 2, 3]);
      final b = await raw('样品乙/测点-1.CSV', [3, 2, 1]);
      final c = await raw('样品乙/测点-2.txt', [1, 2, 3]);
      await raw('其他.xlsx', [3, 4]);
      await raw('empty.txt', []);
      await raw('工具.exe', [9]);
      await raw('曲线.csv.lnk', [9]);
      await raw(r'~$临时.xlsx', [9]);
      final logs = <String>[];
      final picked = await scanInstrumentFiles([
        a.path,
        a.path,
        b.path,
        c.path,
      ], progress: logs.add);
      expect(picked.folder.path, usb.path);
      expect(
        picked.files.map((f) => f.relativePath),
        unorderedEquals(['样品甲/测点-1.CSV', '样品乙/测点-1.CSV', '样品乙/测点-2.txt']),
      );
      expect(
        picked.files.map((f) => f.name),
        unorderedEquals(['测点-1.CSV', '测点-1.CSV', '测点-2.txt']),
      );
      expect(picked.totalBytes, 9);
      expect(picked.skippedCount, 1);
      expect(picked.duplicateCount, 1);
      expect(logs.last, contains('3/3'));
      final all = await scanInstrumentFiles([usb.path]);
      expect(all.files, hasLength(4));
      expect(all.totalBytes, 11);
      expect(all.skippedCount, 4);
      expect(all.duplicateCount, 1);
      expect(root.existsSync(), false);
      expect(usb.listSync(recursive: true).whereType<File>(), hasLength(8));
      await expectLater(
        scanInstrumentFiles([p.join(usb.path, '工具.exe')]),
        throwsFormatException,
      );
      await expectLater(scanInstrumentFiles([]), throwsFormatException);
    },
  );

  test(
    'Two copy batches stay independent with the same label and source names, bytes verified after USB removal',
    () async {
      final data = List.generate(1024 * 1024 + 53, (i) => i % 251);
      final first = await raw('a/轮廓.tiff', data);
      await raw('b/轮廓.tiff', [4, 5, 6]);
      for (final ext in [
        'XLS',
        'xlsx',
        'PDF',
        'tif',
        'txt',
        'bin',
        'raw',
        'dm4',
      ]) {
        await raw('仪器.$ext', [2, 4, 8]);
      }
      final scan = await scanInstrumentFiles([usb.path]);
      expect(scan.files, hasLength(10));
      final preview = scan.files.firstWhere(
        (f) => f.relativePath == 'a/轮廓.tiff',
      );
      expect(preview.digest, sha256.convert(data).toString());
      expect(preview.modified, await first.lastModified());
      final progress = <String>[];
      const label = r'../器件\Cu: *? 声明';
      final copy = await copyInstrumentFiles(
        scan,
        root,
        label,
        progress: progress.add,
      );
      expect(p.dirname(copy.folder.path), root.path);
      expect(p.basename(copy.folder.path), isNot(matches(RegExp(r'[\\/:?*]'))));
      expect(progress.any((s) => s.contains('校验副本')), isTrue);
      expect(first.readAsBytesSync(), orderedEquals(data));
      await first.writeAsBytes([9, 8, 7]);
      final second = await copyInstrumentFiles(
        await scanInstrumentFiles([usb.path]),
        root,
        label,
      );
      expect(second.folder.path, isNot(copy.folder.path));
      await usb.rename(p.join(sandbox.path, 'USB-已拔出'));
      expect(await checkInstrumentFiles(copy), InstrumentCheck.valid);
      expect(await checkInstrumentFiles(second), InstrumentCheck.valid);
      expect(
        archived(copy, 'a/轮廓.tiff').readAsBytesSync(),
        orderedEquals(data),
      );
      expect(archived(copy, 'b/轮廓.tiff').readAsBytesSync(), [4, 5, 6]);
      expect(archived(second, 'a/轮廓.tiff').readAsBytesSync(), [9, 8, 7]);
      expect(root.listSync(), hasLength(2));
    },
  );

  test(
    'Linking does not copy anything; relocation checks old contents even with equal size and timestamp',
    () async {
      final f = await raw('目录/原件.DAT', [1, 2, 3, 4]);
      final original = await scanInstrumentFiles([usb.path]);
      await raw('目录/后来新增.TXT', [7]);
      expect(await checkInstrumentFiles(original), InstrumentCheck.valid);
      expect(usb.listSync(recursive: true).whereType<File>(), hasLength(2));
      final time = await f.lastModified();
      await f.writeAsBytes([5, 6, 7, 8]);
      await f.setLastModified(time);
      expect(await checkInstrumentFiles(original), InstrumentCheck.changed);
      await f.writeAsBytes([1, 2, 3, 4]);
      final renamed = await usb.rename(p.join(sandbox.path, '迁移后'));
      expect(await checkInstrumentFiles(original), InstrumentCheck.missing);
      final moved = InstrumentScan(folder: renamed, files: original.files);
      expect(await checkInstrumentFiles(moved), InstrumentCheck.valid);
      await archived(moved, '目录/原件.DAT').delete();
      expect(await checkInstrumentFiles(moved), InstrumentCheck.missing);
      expect(root.existsSync(), false);
    },
  );

  test(
    'A changed second file and an interrupted transfer leave no partial group or affected earlier archives',
    () async {
      final a = await raw('01.csv', [1, 2, 3]);
      final b = await raw('02.csv', [4, 5, 6]);
      final scan = await scanInstrumentFiles([usb.path]);
      final prior = await copyInstrumentFiles(scan, root, '批次');
      await b.writeAsBytes([8, 8, 8]);
      await expectLater(
        copyInstrumentFiles(scan, root, '批次'),
        throwsFormatException,
      );
      await b.writeAsBytes([4, 5, 6]);
      await expectLater(
        copyInstrumentFiles(
          scan,
          root,
          '批次',
          progress: (message) {
            if (message.startsWith('正在校验副本 1/2')) {
              final stage = root.listSync().singleWhere(
                (dir) => dir.path != prior.folder.path,
              );
              File(p.join(stage.path, '01.csv')).writeAsBytesSync([7, 8, 9]);
            }
          },
        ),
        throwsFormatException,
      );
      await expectLater(
        copyInstrumentFiles(
          scan,
          root,
          '批次',
          progress: (message) {
            if (message.contains('正在复制 2/2')) throw StateError('中断');
          },
        ),
        throwsStateError,
      );
      expect(root.listSync().single.path, prior.folder.path);
      expect(await checkInstrumentFiles(prior), InstrumentCheck.valid);
      expect(a.readAsBytesSync(), [1, 2, 3]);
      expect(b.readAsBytesSync(), [4, 5, 6]);
    },
  );

  test(
    'Reject path escape, reserved names, programs and archive folders under selected originals',
    () async {
      final f = await raw('01.csv', [8]);
      final scan = await scanInstrumentFiles([usb.path]);
      final inside = Directory(p.join(usb.path, '目标'));
      await expectLater(
        copyInstrumentFiles(scan, inside, '批次'),
        throwsFormatException,
      );
      expect(inside.existsSync(), false);
      final item = scan.files.single;
      for (final path in [
        '../01.csv',
        r'..\01.csv',
        'private/../01.csv',
        '/01.csv',
        'C:/01.csv',
        'NUL.csv',
        'x.cmd',
        'x.exe',
        'x.url',
        'x.lnk',
        'x.csv:hidden.dat',
      ]) {
        final altered = InstrumentScan(
          folder: usb,
          files: [
            ScannedFile(
              relativePath: path,
              bytes: item.bytes,
              digest: item.digest,
              modified: item.modified,
            ),
          ],
        );
        expect(await checkInstrumentFiles(altered), InstrumentCheck.unreadable);
        await expectLater(
          copyInstrumentFiles(altered, root, '批次'),
          throwsFormatException,
        );
      }
      expect(root.existsSync(), false);
      expect(f.readAsBytesSync(), [8]);
    },
  );

  test(
    'A directory link cannot add unrelated files or replace a source or destination folder',
    () async {
      await raw('01.csv', [1]);
      final other = await Directory(p.join(sandbox.path, '不相关')).create();
      final outside = File(p.join(other.path, '01.csv'))..writeAsBytesSync([1]);
      final link = await Link(p.join(usb.path, '链接')).create(other.path);
      final scan = await scanInstrumentFiles([usb.path]);
      expect(scan.files.single.name, '01.csv');
      expect(scan.skippedCount, 1);
      final moved = InstrumentScan(
        folder: Directory(link.path),
        files: scan.files,
      );
      expect(await checkInstrumentFiles(moved), InstrumentCheck.unreadable);
      await expectLater(
        copyInstrumentFiles(moved, root, '批次'),
        throwsFormatException,
      );
      final selected = await scanInstrumentFiles([p.join(usb.path, '01.csv')]);
      await expectLater(
        copyInstrumentFiles(selected, Directory(link.path), '批次'),
        throwsFormatException,
      );
      expect(other.listSync().single.path, outside.path);
      expect(outside.readAsBytesSync(), [1]);
      await link.delete();
    },
  );
}
