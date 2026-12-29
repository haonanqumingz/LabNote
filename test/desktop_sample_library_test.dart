import 'navigation.dart';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/desktop.dart';
import 'package:labnote/media.dart';
import 'package:labnote/model.dart';
import 'package:labnote/sample_lineage.dart';

class _Picker extends FileSelectorPlatform {
  File? file;
  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async => file == null ? null : FileSaveLocation(file!.path);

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
    'Expanding two process summaries, comparing and visiting a single sample are independent',
    (t) async {
      await mount(t, store);
      expect(find.text('展开工艺'), findsNWidgets(2));
      await tap(t, find.text('展开工艺').first);
      expect(find.byType(SampleExperiment), findsNothing);
      expect(find.text('只看 S01'), findsOneWidget);
      expect(find.text('只看 S02'), findsNothing);
      await tap(t, find.text('展开工艺'));
      expect(find.text('共同清洗'), findsNWidgets(2));
      expect(find.text('只看 S02'), findsOneWidget);
      expect(find.text('导出工艺'), findsNWidgets(2));
      await tap(t, find.text('对比样品').first);
      final dialog = find.byType(Dialog);
      expect(dialog, findsOneWidget);
      for (final title in ['只看 S01', '只看 S02']) {
        expect(
          find.descendant(of: dialog, matching: find.text(title)),
          findsOneWidget,
        );
      }
      await tap(t, find.byTooltip('关闭对比'));
      await tap(t, find.text('收起工艺').first);
      expect(find.text('只看 S01'), findsNothing);
      expect(find.text('只看 S02'), findsOneWidget);
      await tap(t, find.text('S02'));
      expect(find.byType(SampleExperiment), findsOneWidget);
      expect(find.text('S01'), findsNothing);
      expect(find.text('导出工艺'), findsOneWidget);
      await tap(t, find.text('返回样品库'));
      expect(find.text('只看 S02'), findsOneWidget);
      expect(find.text('只看 S01'), findsNothing);
      expect(store.current!.revision, record.revision);
    },
  );

  testWidgets(
    'Select several columns in one operation and remove them without deleting a sample',
    (t) async {
      final c = LabSample(label: 'C'), d = LabSample(label: 'D');
      await store.save(
        record.edit(
          participants: [first, other, c, d],
          steps: [
            LabStep(title: '清洗', sampleIds: [first.id, other.id, c.id, d.id]),
            for (final p in [first, other, c, d])
              LabStep(
                title: '烘烤',
                fields: {'温度': p == d ? '150' : '100'},
                sampleIds: [p.id],
              ),
            LabStep(title: '另两片共同处理', sampleIds: [c.id, d.id]),
          ],
        ),
      );
      await mount(t, store);
      await tap(t, find.text('展开工艺').first);
      await tap(t, find.text('对比样品'));
      await tap(t, find.text('添加样品'));
      for (final label in ['C', 'D']) {
        await tap(t, find.widgetWithText(CheckboxListTile, label));
      }
      await tap(t, find.text('添加（2）'));
      final dialog = find.byType(Dialog);
      Finder within(String s) =>
          find.descendant(of: dialog, matching: find.text(s));
      expect(within('清洗'), findsNWidgets(4));
      expect(within('另两片共同处理'), findsNWidgets(2));
      expect(
        t.widget<Text>(within('温度  150')).style!.fontWeight,
        FontWeight.w600,
      );
      await tap(t, find.byTooltip('从对比中移除 C'));
      expect(within('清洗'), findsNWidgets(3));
      await tap(t, find.byTooltip('从对比中移除 D'));
      expect(within('清洗'), findsNWidgets(2));
      expect(t.widget<Text>(within('温度  100').first).style, isNull);
      expect(store.current!.participants, hasLength(4));
    },
  );

  testWidgets(
    'Cancel preserves the target and confirmation publishes the new sample CSV',
    (t) async {
      final csv = File('${root.path}/sample.csv')..writeAsStringSync('原始文件');
      final old = FileSelectorPlatform.instance;
      FileSelectorPlatform.instance = _Picker()..file = csv;
      addTearDown(() => FileSelectorPlatform.instance = old);
      await mount(t, store);
      await tap(t, find.text('展开工艺').first);
      Future<void> waitFor(Finder f) async {
        for (var i = 0; i < 150 && f.evaluate().isEmpty; i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await t.pumpAndSettle();
        }
        expect(f, findsOneWidget);
      }

      for (final action in ['取消', '确认覆盖']) {
        await tap(t, find.text('导出工艺'));
        await tap(t, find.textContaining('CSV 参数表'));
        await waitFor(find.text('覆盖已有文件？'));
        expect(csv.readAsStringSync(), '原始文件');
        await tap(t, find.text(action));
      }
      await waitFor(find.textContaining('的工艺已导出'));
      expect(csv.readAsStringSync(), contains('只看 S01'));
      expect(csv.readAsStringSync(), isNot(contains('只看 S02')));
    },
  );

  testWidgets(
    'Long previews scroll independently with fixed actions and retain their place',
    (t) async {
      final start = DateTime(2026, 12, 28);
      await store.save(
        record.edit(
          participants: [
            first,
            other,
            LabSample(label: 'S03'),
            LabSample(label: 'S04'),
          ],
          steps: [
            for (final (sample, count) in [(first, 80), (other, 24)])
              for (var i = 1; i <= count; i++)
                LabStep(
                  title: '${sample.label} 第 $i 步',
                  fields: {'时间 (s)': '$i'},
                  time: start.add(Duration(minutes: i)),
                  sampleIds: [sample.id],
                ),
          ],
        ),
      );
      await mount(t, store);
      await tap(t, find.byKey(ValueKey('process-toggle-${first.id}')));
      await tap(t, find.byKey(ValueKey('process-toggle-${other.id}')));
      final left = find.byKey(ValueKey(first.id)),
          right = find.byKey(ValueKey(other.id));
      expect(t.getSize(left).height, t.getSize(right).height);
      expect(t.getSize(left).height, lessThan(700));
      expect(find.text('S01 第 80 步'), findsNothing);
      final header = t.getRect(find.text('共 80 条'));
      final export = t.getRect(find.text('导出工艺').first);
      final nextRow = find.byKey(ValueKey(store.current!.participants.last.id));
      final rowTop = t.getTopLeft(nextRow);
      final leftList = find.descendant(
        of: left,
        matching: find.byType(ListView),
      );
      final rightList = find.descendant(
        of: right,
        matching: find.byType(ListView),
      );
      expect(t.getSize(leftList).height, inInclusiveRange(280, 340));
      final rightStart = t.getRect(find.text('S02 第 1 步'));
      Future<void> wheel(Finder list, double delta) async {
        await t.sendEventToBinding(
          PointerScrollEvent(
            position: t.getCenter(list),
            scrollDelta: Offset(0, delta),
          ),
        );
        await t.pumpAndSettle();
      }

      await wheel(leftList, 620);
      expect(find.text('S01 第 1 步').hitTestable(), findsNothing);
      expect(t.getRect(find.text('S02 第 1 步')), rightStart);
      await wheel(leftList, 10000);
      expect(find.text('S01 第 80 步').hitTestable(), findsOneWidget);
      final bar = t.getTopRight(rightList) + const Offset(-5, 14);
      await t.dragFrom(
        bar,
        const Offset(0, 145),
        kind: PointerDeviceKind.mouse,
      );
      await t.pumpAndSettle();
      expect(find.text('S02 第 1 步').hitTestable(), findsNothing);
      await t.drag(rightList, const Offset(0, 1000));
      await t.pumpAndSettle();
      expect(find.text('S02 第 1 步').hitTestable(), findsOneWidget);
      expect(find.text('S01 第 80 步').hitTestable(), findsOneWidget);
      expect(t.getRect(find.text('共 80 条')), header);
      expect(t.getRect(find.text('导出工艺').first), export);
      expect(t.getTopLeft(nextRow), rowTop);
      await t.tap(find.text('对比样品').first);
      await t.pumpAndSettle();
      final pairList = find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(ListView),
      );
      expect(pairList, findsOneWidget);
      await wheel(pairList, 20000);
      expect(
        find
            .descendant(
              of: find.byType(Dialog),
              matching: find.text('S01 第 80 步'),
            )
            .hitTestable(),
        findsOneWidget,
      );
      await tap(t, find.byTooltip('关闭对比'));
      expect(find.text('S01 第 80 步').hitTestable(), findsOneWidget);
      await t.tap(find.text('S01'));
      await t.pumpAndSettle();
      await tap(t, find.text('返回样品库'));
      expect(find.text('S01 第 80 步').hitTestable(), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Search leaves project peers available for comparison, even in a narrow window',
    (t) async {
      final third = LabSample(label: 'S03');
      await store.save(
        LabRecord(
          title: '三片',
          project: record.project,
          participants: [first, other, third],
        ),
      );
      await mount(t, store);
      await t.enterText(find.byType(TextFormField), 'S01');
      await t.pumpAndSettle();
      expect(find.text('S02'), findsNothing);
      await tap(t, find.text('展开工艺'));
      t.view.physicalSize = const Size(380, 700);
      await t.pumpAndSettle();
      await tap(t, find.text('对比样品'));
      expect(find.text('只看 S02'), findsOneWidget);
      await tap(t, find.byTooltip('更换对比样品'));
      await tap(
        t,
        find.ancestor(
          of: find.textContaining('S03 · 档案'),
          matching: find.byType(CheckedPopupMenuItem<SampleProfile>),
        ),
      );
      expect(find.text('只看 S02'), findsNothing);
      expect(find.text('S03'), findsOneWidget);
      expect(find.textContaining('无对应记录'), findsNWidgets(2));
      await tap(t, find.byTooltip('关闭对比'));
      await tap(t, find.text('导出工艺'));
      expect(find.text('CSV 参数表（Excel）'), findsOneWidget);
      expect(find.text('HTML 工艺履历（可打印）'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.byType(SampleExperiment), findsNothing);
      await tap(t, find.byTooltip('切换项目'));
      await tap(t, find.widgetWithText(CheckedPopupMenuItem<int>, '全部项目'));
      expect(find.text('收起工艺'), findsNothing);
      expect(find.text('展开工艺'), findsWidgets);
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
  await browseHistory(t);
}

Future<void> tap(WidgetTester t, Finder target) async {
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
  expect(t.takeException(), isNull);
}
