import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/desktop.dart';
import 'package:labnote/media.dart';
import 'package:labnote/model.dart';
import 'package:labnote/sample_lineage.dart';

class _Picker extends FileSelectorPlatform {
  File? file;
  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async {
    expect(acceptedTypeGroups!.single.extensions, contains('png'));
    return file == null ? null : XFile(file!.path);
  }
}

Future<File> _image(Directory root, String name, Color color) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawColor(color, BlendMode.src);
  final picture = recorder.endRecording();
  final image = await picture.toImage(1400, 700);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return File(
    '${root.path}/$name.png',
  ).writeAsBytes(bytes!.buffer.asUint8List());
}

void main() {
  late Directory root;
  late LabStore store;
  late LabSample first, other;
  late LabRecord record;
  late File original, replacement;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('labnote-library-');
    store = await LabStore.open(root);
    first = LabSample(label: 'S01', batch: 'A');
    other = LabSample(label: 'S02', batch: 'B');
    record = LabRecord(
      title: '两片实验',
      project: '薄膜工艺',
      participants: [first, other],
      steps: [
        LabStep(title: '共同清洗', sampleIds: [first.id, other.id]),
        LabStep(title: '只看 S01', sampleIds: [first.id]),
        LabStep(title: '只看 S02', sampleIds: [other.id]),
      ],
    );
    await store.save(record);
    original = await _image(root, 'A', Colors.red);
    replacement = await _image(root, 'B', Colors.green);
  });
  tearDown(() async {
    store.dispose();
    await root.delete(recursive: true);
  });

  test(
    'Cover keeps a bounded local copy and survives moving the source and reopening',
    () async {
      final before = await store.snapshot();
      final png = await sampleCoverPng(original);
      final codec = await ui.instantiateImageCodec(png);
      final image = (await codec.getNextFrame()).image;
      expect([image.width, image.height], [960, 480]);
      image.dispose();
      codec.dispose();
      store.setSampleCover(first.id, png);
      await original.rename('${root.path}/relocated.png');
      store.dispose();
      store = await LabStore.open(root);
      expect(store.sampleCover(first.id), png);
      expect(store.sampleCover(other.id), isNull);
      expect(await store.snapshot(), before);
      expect(store.historyFor(record.id), isEmpty);
      final namesake = LabSample(label: 'S01');
      final another = LabRecord(
        title: '复测',
        participants: [
          first.edit(label: '变更编号'),
          namesake,
        ],
      );
      await store.save(another);
      expect(store.sampleCover(namesake.id), isNull);
      expect(store.sampleCover(first.id), png);
      await store.setDeleted(record, true);
      await store.emptyTrash(store.dataVersion);
      expect(store.sampleCover(first.id), png);
      await store.setDeleted(another, true);
      await store.emptyTrash(store.dataVersion);
      expect(store.sampleCover(first.id), isNull);
    },
  );

  testWidgets(
    'Opening S02 hides S01 and returning preserves the project and search',
    (t) async {
      await mount(t, store);
      expect(find.byType(SampleExperiment), findsNothing);
      expect(find.textContaining('共同清洗'), findsNothing);
      await tap(t, find.text('S01'));
      expect(find.text('共同清洗'), findsOneWidget);
      expect(find.text('只看 S01'), findsOneWidget);
      expect(find.text('只看 S02'), findsNothing);
      expect(find.byKey(ValueKey(other.id)), findsNothing);
      expect(find.text('S02'), findsNothing);
      await tap(t, find.text('返回样品库'));
      expect(find.text('薄膜工艺'), findsWidgets);
      expect(find.text('S02'), findsOneWidget);
      await tap(t, find.text('S02'));
      expect(find.text('只看 S01'), findsNothing);
      expect(find.text('只看 S02'), findsOneWidget);
      expect(find.byKey(ValueKey(first.id)), findsNothing);
      expect(find.text('S01'), findsNothing);
      expect(find.text('设置封面'), findsOneWidget);
      expect(find.text('查看记录'), findsNothing);
      await tap(t, find.text('返回样品库'));
      expect(find.byType(SampleExperiment), findsNothing);
      await t.enterText(find.byType(TextFormField), 'S01');
      await t.pumpAndSettle();
      expect(find.text('S02'), findsNothing);
      expect(find.text('只看 S01'), findsNothing);
      await tap(t, find.byKey(ValueKey('sample-card-${first.id}')));
      await tap(t, find.text('返回样品库'));
      expect(find.text('S02'), findsNothing);
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        'S01',
      );
    },
  );

  testWidgets(
    'Choose, cancel, reject invalid, replace and remove without opening the card',
    (t) async {
      final picker = _Picker();
      final saved = FileSelectorPlatform.instance;
      FileSelectorPlatform.instance = picker;
      addTearDown(() => FileSelectorPlatform.instance = saved);
      final originalBytes = original.readAsBytesSync();
      final replacementBytes = replacement.readAsBytesSync();
      await mount(t, store);

      Future<void> waitForPicker() async {
        for (int i = 0; i < 60 && find.text('处理中').evaluate().isNotEmpty; i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await t.pumpAndSettle();
        }
        expect(find.text('处理中'), findsNothing);
        expect(find.byType(SampleExperiment), findsNothing);
        expect(t.takeException(), isNull);
      }

      Future<void> replace(File? file) async {
        picker.file = file;
        await tap(t, find.byTooltip('编辑 S01 的封面'));
        await tap(t, find.text('更换封面'));
        await waitForPicker();
      }

      picker.file = original;
      await tap(t, find.byTooltip('为 S01 选择本机图片'));
      await waitForPicker();
      final firstCover = store.sampleCover(first.id)!;
      expect(find.text('编辑封面'), findsOneWidget);
      expect(store.sampleCover(other.id), isNull);
      await replace(null);
      expect(store.sampleCover(first.id), firstCover);

      final bad = File('${root.path}/broken.png')..writeAsStringSync('broken');
      await replace(bad);
      expect(store.sampleCover(first.id), firstCover);
      expect(find.textContaining('无法保存封面'), findsOneWidget);
      await replace(replacement);
      expect(store.sampleCover(first.id), isNotNull);
      expect(store.sampleCover(first.id), isNot(equals(firstCover)));
      await tap(t, find.byTooltip('编辑 S01 的封面'));
      await tap(t, find.text('移除封面'));
      expect(store.sampleCover(first.id), isNull);
      expect(find.text('设置封面'), findsNWidgets(2));
      expect(store.current!.revision, record.revision);
      expect(original.readAsBytesSync(), originalBytes);
      expect(replacement.readAsBytesSync(), replacementBytes);
      await t.pumpWidget(const SizedBox());
    },
  );
}

Future<void> mount(WidgetTester t, LabStore store) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(1264, 820);
  addTearDown(t.view.resetDevicePixelRatio);
  addTearDown(t.view.resetPhysicalSize);
  await t.pumpWidget(
    MaterialApp(
      home: ListenableBuilder(
        listenable: store,
        builder: (_, _) => DesktopShell(store: store),
      ),
    ),
  );
  await tap(t, find.byTooltip('样品库'));
}

Future<void> tap(WidgetTester t, Finder target) async {
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
  expect(t.takeException(), isNull);
}
