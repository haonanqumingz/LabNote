import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:labnote/media.dart';
import 'package:labnote/model.dart';
import 'package:path/path.dart' as p;

class _Picker extends ImagePickerPlatform {
  List<File> selection = [];
  @override
  Future<List<XFile>> getMultiImageWithOptions({
    MultiImagePickerOptions options = const MultiImagePickerOptions(),
  }) async => [for (final file in selection) XFile(file.path)];
}

Future<File> _photo(
  Directory dir,
  String name,
  Color color, {
  int width = 128,
  int height = 64,
}) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(color, BlendMode.src);
  final pic = recorder.endRecording();
  final frame = await pic.toImage(width, height);
  pic.dispose();
  final bytes = (await frame.toByteData(format: ui.ImageByteFormat.png))!;
  frame.dispose();
  return File(p.join(dir.path, name)).writeAsBytes(bytes.buffer.asUint8List());
}

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 150 && finder.evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(finder, findsWidgets);
  await tester.pumpAndSettle();
}

void main() {
  late Directory root;
  late LabStore store;
  late _Picker picker;
  late BuildContext context;
  Future<void> init(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    root = Directory.systemTemp.createTempSync('labnote-photo-');
    addTearDown(() async {
      PaintingBinding.instance.imageCache.clear();
      await root.delete(recursive: true);
    });
    store = (await tester.runAsync(() => LabStore.open(root)))!;
    addTearDown(store.dispose);
    final original = ImagePickerPlatform.instance;
    picker = _Picker();
    ImagePickerPlatform.instance = picker;
    addTearDown(() => ImagePickerPlatform.instance = original);
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    context = tester.element(find.byType(Scaffold));
  }

  testWidgets(
    'multi-select checks intent and stores only confirmed originals in one step',
    (tester) async {
      await init(tester);
      expect(await importPhotos(context, store), isFalse);
      await store.save(LabRecord(title: '实验一', sample: 'A'));
      expect(await importPhotos(context, store), isFalse);
      await tester.runAsync(() async {
        picker.selection = [
          await _photo(root, '原始.png', Colors.grey),
          await _photo(root, 'skip.png', Colors.red),
          await _photo(root, 'x.PNG', Colors.blue),
        ];
      });
      final pending = importPhotos(context, store);
      await tester.pumpAndSettle();
      expect(find.text('导入照片 · 3'), findsOneWidget);
      expect(store.current!.steps, isEmpty);
      await tester.tap(find.byTooltip('移除第2张'));
      await tester.pumpAndSettle();
      expect(find.text('导入照片 · 2'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '显微镜');
      await tester.tap(find.text('保存'));
      await _waitFor(
        tester,
        find
            .byWidgetPredicate((w) => w is Scaffold && w.appBar == null)
            .hitTestable(),
      );
      expect(await pending, isTrue);
      final step = store.current!.steps.single;
      expect(step.note, '显微镜');
      expect(step.files.length, 2);
      for (final i in [0, 1]) {
        expect(
          store.mediaFile(step.files[i]).readAsBytesSync(),
          picker.selection[2 * i].readAsBytesSync(),
        );
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'photo review can cancel and cannot resurrect a deleted experiment',
    (tester) async {
      await init(tester);
      final record = LabRecord(title: '样品', sample: 'A');
      await store.save(record);
      picker.selection = [
        File(p.join(root.path, '不支持.tif'))..writeAsStringSync('test'),
      ];
      final pending = importPhotos(context, store);
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.textContaining('图片格式不支持'), findsOneWidget);
      await store.setDeleted(record, true);
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.textContaining('实验已变更'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(await pending, isFalse);
      expect(store.records, isEmpty);
      expect(store.trash.single.allSteps, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'preview is read only unless a current, active photo was supplied',
    (tester) async {
      await init(tester);
      final name = (await tester.runAsync(
        () async => store.importFile(await _photo(root, 'x.png', Colors.white)),
      ))!;
      final record = LabRecord(
        title: '旧实验',
        sample: 'A',
        steps: [
          LabStep(title: '原图', files: [name]),
        ],
      );
      await store.save(record);
      await store.setDeleted(record, true, step: record.steps.single);
      for (final r in [null, record, store.current]) {
        final pending = previewFile(context, store, name, record: r);
        await _waitFor(
          tester,
          find.byWidgetPredicate((w) => w is RawImage && w.image != null),
        );
        expect(find.text('标注照片'), findsNothing);
        await tester.tap(find.byTooltip('关闭照片'));
        await tester.pumpAndSettle();
        await pending;
      }
    },
  );

  testWidgets(
    'annotation saves a bounded PNG with marks and description without rewriting the source',
    (tester) async {
      await init(tester);
      final name = (await tester.runAsync(
        () async => store.importFile(
          await _photo(root, 'x.png', Colors.white, width: 2400, height: 1200),
        ),
      ))!;
      final original = store.mediaFile(name).readAsBytesSync();
      final record = LabRecord(
        title: '旧实验',
        sample: 'A',
        steps: [
          LabStep(title: '原图', files: [name]),
        ],
        done: true,
      );
      await store.save(record);
      final pending = previewFile(context, store, name, record: record);
      await _waitFor(tester, find.text('标注照片'));
      await tester.tap(find.text('标注照片'));
      final canvas = find.byKey(const ValueKey('photo-canvas'));
      await _waitFor(tester, canvas);
      expect(tester.getSize(canvas), const Size(320, 160));
      final center = tester.getCenter(canvas);
      Future<void> stroke() async {
        final point = await tester.startGesture(center - const Offset(100, 30));
        await point.moveBy(const Offset(50, 15));
        await point.moveBy(const Offset(100, 30));
        await point.up();
        await tester.pumpAndSettle();
      }

      await stroke();
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, '另存'))
            .onPressed,
        isNotNull,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.text('继续标注'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('撤销'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, '另存'))
            .onPressed,
        isNull,
      );
      await stroke();
      await tester.tap(find.byTooltip('颜色'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('蓝色'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('手绘'));
      await tester.pumpAndSettle();
      await stroke();
      await tester.tap(find.byTooltip('文字'));
      await tester.pumpAndSettle();
      await tester.tapAt(center + const Offset(100, 60));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'A01');
      await tester.tap(find.text('添加'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('另存'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '照片备注');
      await tester.tap(find.text('保存为新记录'));
      await _waitFor(tester, find.textContaining('标注图已另存'));
      await pending;
      expect(store.current!.steps.length, 2);
      expect(store.current!.done, isTrue);
      expect(store.mediaFile(name).readAsBytesSync(), original);
      final annotated = store.current!.steps.last;
      expect(annotated.note, '照片备注');
      expect(annotated.sourceFile, name);
      expect(annotated.sampleIds, store.current!.steps.first.sampleIds);
      final path = annotated.files.single;
      expect(path, endsWith('.png'));
      expect(path, isNot(name));
      await tester.runAsync(() async {
        final codec = await ui.instantiateImageCodec(
          await store.mediaFile(path).readAsBytes(),
        );
        final image = (await codec.getNextFrame()).image;
        final rgba = (await image.toByteData())!.buffer.asUint8List();
        expect(image.width, 2048);
        expect(image.height, 1024);
        // The blue line crosses the image center, with the background intact.
        expect(rgba[((512 * 2048) + 1024) * 4], lessThan(100));
        expect(rgba.take(4), [255, 255, 255, 255]);
        image.dispose();
        codec.dispose();
      });
      expect(tester.takeException(), isNull);
    },
  );
}
