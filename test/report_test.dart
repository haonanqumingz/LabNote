import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/model.dart';
import 'package:labnote/report.dart';
import 'package:path/path.dart' as p;

class _CancelPicker extends FileSelectorPlatform {
  final names = <String>[];
  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async {
    names.add(options.suggestedName!);
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late LabStore store;
  late LabRecord record;
  File output(String name) => File(p.join(root.path, name));

  setUp(() async {
    root = await Directory.systemTemp.createTemp('labnote-report-');
    store = await LabStore.open(Directory(p.join(root.path, 'db')));
    final audio = await output('private.m4a').writeAsString('private-audio');
    final ref = await store.importFile(audio);
    await store.save(
      LabRecord(
        title: '衬底 <script>../测试?',
        project: '实验,项目',
        sample: 'A-01',
        otherSamples: const ['A-02'],
        batch: 'B-01',
        material: 'Si & SiC',
        purpose: '对照两片样品',
        conclusion: '检查结果 < 3',
        created: DateTime(2026, 12, 4, 10, 02, 5),
        steps: [
          LabStep(
            title: '测试步骤',
            note: '第一行\n第二行"备注"',
            fields: {'厚度 (nm)': '-2.75E+3', '\t=1+1': '  @SUM(A1)'},
            files: [ref],
          ),
          LabStep(title: '现场随记', note: '<img src="file:///private.png">'),
          LabStep(title: '已删除文字', deletedAt: DateTime(2026, 12, 4)),
        ],
      ),
    );
    record = store.current!;
  });

  tearDown(() async {
    store.dispose();
    await root.delete(recursive: true);
  });

  test(
    'HTML is self-contained with escaped metadata, no trashed or audio data',
    () async {
      final target = output('out.html');
      expect(await writeReport(store, record, target), 0);
      final html = await target.readAsString();
      for (final text in [
        'A-01、A-02',
        'B-01',
        '2026-12-04 10:02:05',
        '对照两片样品',
        '检查结果 &lt; 3',
        '&lt;script&gt;',
        'Si &amp; SiC',
        '@media print',
        '1 段录音未导出',
        '实验,项目',
      ]) {
        expect(html, contains(text));
      }
      for (final text in [
        '<script>',
        '<img ',
        'private-audio',
        record.steps.first.files.first,
        '已删除文字',
      ]) {
        expect(html, isNot(contains(text)));
      }
    },
  );

  test('Embedded images are resized, opt-in and errors are explicit', () async {
    final drawing = ui.PictureRecorder();
    ui.Canvas(drawing).drawColor(const ui.Color(0xff227755), ui.BlendMode.src);
    final picture = drawing.endRecording();
    final image = await picture.toImage(1600, 100);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();
    final original = await output(
      'photo.png',
    ).writeAsBytes(png!.buffer.asUint8List());
    final valid = await store.importFile(original);
    final missing = '${"a" * 64}.png';
    final bad = await store.importFile(
      await output('bad.jpg').writeAsString('invalid'),
    );
    await store.addStep(
      LabStep(title: '三张图', files: [valid, missing, bad]),
      recordId: record.id,
    );
    final target = output('images.html');
    final textOnly = output('plain.html');
    expect(await writeReport(store, store.current!, textOnly), 0);
    expect(await textOnly.readAsString(), isNot(contains('data:image/')));
    expect(
      await writeReport(store, store.current!, target, includePhotos: true),
      2,
    );
    final html = await target.readAsString();
    expect('原图缺失或无法读取'.allMatches(html), hasLength(2));
    final data = RegExp(r'data:image/png;base64,([^"]+)').firstMatch(html)![1]!;
    final decoded = base64Decode(data);
    expect(ByteData.sublistView(decoded).getUint32(16), 1440);
    expect(ByteData.sublistView(decoded).getUint32(20), 90);
    expect(
      await store.mediaFile(valid).readAsBytes(),
      await original.readAsBytes(),
    );
  });

  test(
    'CSV has Excel BOM, one field per row, escaped formulas, quotes and signed numbers',
    () async {
      final target = output('data.csv');
      await writeReport(store, record, target);
      final bytes = await target.readAsBytes();
      expect(bytes.take(3), [0xef, 0xbb, 0xbf]);
      final csv = utf8.decode(bytes);
      expect(csv.trimRight().split('\r\n'), hasLength(4));
      expect(csv, contains('"实验,项目","A-01、A-02","B-01"'));
      expect(csv, contains('"厚度 (nm)","-2.75E+3","第一行\n第二行""备注"""'));
      expect(csv, contains('"\'\t=1+1","\'  @SUM(A1)"'));
      expect(csv, isNot(contains('已删除文字')));
      expect(csv, isNot(contains('private-audio')));
    },
  );

  test(
    'Existing files, invalid extensions and stale or deleted reports are protected',
    () async {
      final existing = await output('old.csv').writeAsString('keep');
      await expectLater(writeReport(store, record, existing), throwsStateError);
      expect(await existing.readAsString(), 'keep');
      await expectLater(
        writeReport(store, record, output('bad.exe')),
        throwsFormatException,
      );
      final destination = output('stale.html');
      await store.save(record.edit(title: '新内容'));
      await expectLater(
        writeReport(store, record, destination),
        throwsStateError,
      );
      final updated = store.current!;
      await store.setDeleted(updated, true);
      await expectLater(
        writeReport(store, updated, destination),
        throwsStateError,
      );
      expect(await destination.exists(), false);
    },
  );

  testWidgets(
    'Narrow preview, cancelled exports and stale preview after an edit',
    (tester) async {
      final picker = _CancelPicker();
      final original = FileSelectorPlatform.instance;
      FileSelectorPlatform.instance = picker;
      addTearDown(() => FileSelectorPlatform.instance = original);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 568);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => openReport(context, store, record),
                child: const Text('预览'),
              ),
            ),
          ),
        ),
      );
      for (final label in ['预览', '导出 HTML', '导出 CSV']) {
        await tester.ensureVisible(find.text(label));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }
      expect(picker.names, hasLength(2));
      expect(picker.names.first, endsWith('.html'));
      expect(picker.names.last, endsWith('.csv'));
      expect(picker.names.first, isNot(matches(RegExp(r'[\\/:*?"<>|]'))));
      expect(find.textContaining('已导出到'), findsNothing);
      expect(find.text('已删除文字'), findsNothing);
      await store.save(record.edit(title: '更新'));
      await tester.pumpAndSettle();
      expect(find.textContaining('实验已更新'), findsOneWidget);
      expect(find.text('导出 HTML'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
