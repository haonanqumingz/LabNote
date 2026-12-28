import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:labnote/actions.dart';
import 'package:labnote/model.dart';
import 'package:labnote/sample_picker.dart';
import 'package:path/path.dart' as p;

class _Picker extends ImagePickerPlatform {
  _Picker(this.file);
  final File file;

  @override
  Future<List<XFile>> getMultiImageWithOptions({
    MultiImagePickerOptions options = const MultiImagePickerOptions(),
  }) async => [XFile(file.path)];
}

void main() {
  late Directory root;
  late LabStore store;
  late LabRecord record;
  late String firstId, secondId;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('labnote-card-inputs-');
    store = await LabStore.open(root);
    record = LabRecord(title: '薄膜工艺', sample: 'S01', otherSamples: ['S02']);
    firstId = record.participants.first.id;
    secondId = record.participants.last.id;
    await store.save(record);
  });

  tearDown(() async {
    store.dispose();
    await root.delete(recursive: true);
  });

  Future<BuildContext> mount(WidgetTester t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1200, 980);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(const MaterialApp(home: Scaffold()));
    return t.element(find.byType(Scaffold));
  }

  List<String> selected(WidgetTester t) =>
      t.widget<SampleScopePicker>(find.byType(SampleScopePicker)).selected;

  Future<void> tap(WidgetTester t, String text) async {
    final target = find.text(text).last;
    await t.ensureVisible(target);
    await t.pumpAndSettle();
    await t.tap(target);
    await t.pumpAndSettle();
  }

  testWidgets('a template starts with the card and saves to that sample', (
    t,
  ) async {
    final context = await mount(t);
    final route = openTemplates(context, store, sampleId: secondId);
    await t.pumpAndSettle();
    await tap(t, '匀胶');
    expect(selected(t), [secondId]);
    final field = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == '光刻胶',
    );
    await t.ensureVisible(field);
    await t.enterText(field, 'A');
    await t.pumpAndSettle();
    await tap(t, '保存记录');
    expect(find.byType(SampleScopePicker), findsNothing);
    await route;
    expect(store.current!.steps.single.sampleIds, [secondId]);
  });

  testWidgets('a card never follows a shared specimen to another experiment', (
    t,
  ) async {
    final context = await mount(t);
    openTemplates(context, store, sampleId: secondId);
    await t.pumpAndSettle();
    await store.save(
      LabRecord(title: '另一次实验', participants: record.participants),
    );
    await t.pumpAndSettle();
    await tap(t, '匀胶');
    expect(selected(t), isEmpty);
  });

  testWidgets('editing a shared step preserves both samples and its ID', (
    t,
  ) async {
    final step = LabStep(title: '一起清洗', sampleIds: [firstId, secondId]);
    await store.save(record.edit(steps: [step]));
    final context = await mount(t);
    final saved = editStep(context, store, step: step, sampleId: secondId);
    await t.pumpAndSettle();
    expect(selected(t), [firstId, secondId]);
    await tap(t, '保存记录');
    expect(find.byType(SampleScopePicker), findsNothing);
    expect(await saved, isTrue);
    expect(store.current!.steps.single.id, step.id);
    expect(store.current!.steps.single.sampleIds, [firstId, secondId]);
  });

  testWidgets('restoring a draft never reassigns it to the open card', (
    t,
  ) async {
    final context = await mount(t);
    for (final scope in [
      <String>[firstId],
      null,
    ]) {
      store.writeDraft(
        'step.${record.id}.new',
        jsonEncode({
          'kind': 'note',
          'lastTemplate': 'coat',
          'revision': record.revision,
          'pairs': [],
          'inputs': {'["note",null]': '待整理'},
          if (scope != null) 'scope': scope,
        }),
      );
      editStep(context, store, sampleId: secondId);
      await t.pumpAndSettle();
      await tap(t, '继续填写');
      expect(selected(t), scope ?? <String>[]);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
    }
  });

  testWidgets('photo review validates the card and allows changing scope', (
    t,
  ) async {
    final context = await mount(t);
    final original = ImagePickerPlatform.instance;
    final file = File(p.join(root.path, 'photo.png'));
    file.writeAsBytesSync(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      ),
    );
    ImagePickerPlatform.instance = _Picker(file);
    addTearDown(() {
      ImagePickerPlatform.instance = original;
      PaintingBinding.instance.imageCache.clear();
    });
    for (final id in [secondId, 'stale', null]) {
      final pending = importPhotos(context, store, sampleId: id);
      await t.pumpAndSettle();
      expect(selected(t), id == secondId ? [secondId] : <String>[]);
      await tap(t, 'S01');
      expect(selected(t), id == secondId ? [firstId, secondId] : [firstId]);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.byType(SampleScopePicker), findsNothing);
      expect(await pending, isFalse);
    }
    expect(store.current!.steps, isEmpty);
  });
}
