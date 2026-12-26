import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/model.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory sandbox, archive;
  late LabStore store;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('labnote_archive_');
    archive = Directory(p.join(sandbox.path, '实验归档'));
    store = await LabStore.open(
      Directory(p.join(sandbox.path, 'data')),
      archiveDir: archive,
    );
  });
  tearDown(() async {
    store.dispose();
    await sandbox.delete(recursive: true);
  });

  test(
    'Sanitize only folder names and preserve external edits on update',
    () async {
      const title = r'硅片/显影\复查: "A" <2 μm> | *?';
      final record = LabRecord(title: title, sample: '样品 甲');
      await store.save(record);
      expect(store.archiveError, isNull);
      final dir = Directory(store.archivePath(record));
      expect(dir.parent.path, archive.path);
      expect(p.basename(dir.path), contains('硅片'));
      expect(p.basename(dir.path), isNot(matches(RegExp(r'[<>:"/\\|?*]'))));
      final md = File(p.join(dir.path, '实验记录.md'));
      final json = File(p.join(dir.path, '实验参数.json'));
      expect(md.readAsStringSync(), contains(title));
      expect(jsonDecode(json.readAsStringSync())['title'], title);

      const edits = {'实验记录.md': '手写备注：待复查\r\n', '实验参数.json': '{"外部编辑":true}'};
      for (final entry in edits.entries) {
        File(
          p.join(dir.path, entry.key),
        ).writeAsBytesSync(utf8.encode(entry.value));
      }
      await store.save(record.edit(title: '显影复查'));
      await store.toggleDone();
      expect(store.archiveError, isNull);
      expect(store.archivePath(store.current!), dir.path);
      expect(md.readAsStringSync(), contains('显影复查'));
      expect(jsonDecode(json.readAsStringSync())['done'], isTrue);
      final copies = dir.listSync().whereType<File>().where(
        (file) => p.basename(file.path).startsWith('外部修改_'),
      );
      expect(copies, hasLength(2));
      for (final entry in edits.entries) {
        final copy = copies.singleWhere(
          (file) => file.path.endsWith(entry.key),
        );
        expect(copy.readAsBytesSync(), utf8.encode(entry.value));
      }
    },
  );

  test(
    'Archive original attachment bytes and use relative Markdown links',
    () async {
      final record = LabRecord(title: '附件留存', sample: 'SOI-03');
      await store.save(record);
      final dir = store.archivePath(record);
      for (final (name, bytes, folder, kind) in [
        ('边缘 图像.JPG', [255, 216, 0, 255, 217], '原始照片', 'photo'),
        ('观察说明.M4A', [0, 128, 254, 255], '录音', 'audio'),
      ]) {
        final source = File(p.join(sandbox.path, name))
          ..writeAsBytesSync(bytes);
        final file = await store.importFile(source);
        await store.addStep(LabStep(title: name, kind: kind, files: [file]));
        expect(store.archiveError, isNull);
        expect(File(p.join(dir, folder, file)).readAsBytesSync(), bytes);
        final md = File(p.join(dir, '实验记录.md')).readAsStringSync();
        expect(md, contains('($folder/$file)'));
        expect(md, isNot(contains(sandbox.path)));
      }
    },
  );
}
