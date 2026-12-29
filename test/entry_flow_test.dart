import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/mobile.dart';
import 'package:labnote/model.dart';
import 'package:path/path.dart' as p;

import 'navigation.dart';

void main() {
  testWidgets(
    'Small phone: create experiment, add note and template, reopen and inspect archive',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      final sandbox = Directory.systemTemp.createTempSync('labnote_entry_');
      addTearDown(() => sandbox.deleteSync(recursive: true));
      final database = Directory(p.join(sandbox.path, 'db'));
      final archive = Directory(p.join(sandbox.path, 'export'));
      Future<LabStore> open() async => (await tester.runAsync(
        () => LabStore.open(database, archiveDir: archive),
      ))!;
      var store = await open();
      addTearDown(() => store.dispose());
      Future<void> mount() async {
        await tester.pumpWidget(
          MaterialApp(
            home: ListenableBuilder(
              listenable: store,
              builder: (_, _) => MobileShell(store: store),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      Finder field(String label) => find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == label,
        description: 'field $label',
      );
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      Future<void> type(String label, String value, [int index = 0]) async {
        final target = field(label).at(index);
        await tester.ensureVisible(target);
        await tester.enterText(target, value);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      Future<void> chooseTemplate(String name) async {
        await tap(find.text('记一步'));
        await tap(find.text('工艺模板'));
        await tap(find.byType(DropdownButtonFormField<String>));
        await tap(find.text(name).last);
      }

      const observation = '中心图形清晰，右侧边缘残胶，需复查。';
      const params = {'测点': 'A1', '方阻 (Ω/□)': '12.45'};
      await mount();
      expect(store.records, isEmpty);
      await openLegacyEditor(tester);
      await type('实验名称 *', 'SOI 光刻实验');
      await type('样品编号 *', 'SOI-03');
      await type('所属项目', 'PN 结器件制备');
      await type('材料', 'SOI');
      await tap(find.text('保存记录'));
      await openCurrent(tester);
      await tap(find.text('记一步'));
      await type('步骤名称', '显微镜观察');
      await type('现场观察', observation);
      await tap(find.text('保存记录'));
      expect(find.text(observation), findsOneWidget);
      await chooseTemplate('＋ 自定义模板');
      // Keep the keyboard inset while adding rows and scrolling to Save.
      tester.view.viewInsets = const FakeViewPadding(bottom: 260);
      await tester.pumpAndSettle();
      await type('模板名称', '四探针测量');
      await type('参数与单位', '测点');
      await type('本次实测值', 'A1');
      await tap(find.text('添加参数'));
      await type('参数与单位', '测点', 1);
      await type('本次实测值', '12.45', 1);
      await tap(find.text('保存记录'));
      expect(find.text('请填写不重复的参数名称。'), findsOneWidget);
      expect(store.current!.steps.length, 1);
      await type('参数与单位', '方阻 (Ω/□)', 1);
      await tap(find.text('保存记录'));
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(find.text('12.45'), findsOneWidget);

      final saved = store.records.single;
      expect(store.archiveError, isNull);
      expect(saved.steps.length, 2);
      final folder = store.archivePath(saved);
      final md = File(p.join(folder, '实验记录.md')).readAsStringSync();
      for (final text in [
        'SOI 光刻实验',
        'SOI-03',
        'PN 结器件制备',
        '显微镜观察',
        observation,
        '四探针测量',
        ...params.keys,
        ...params.values,
      ]) {
        expect(md, contains(text));
      }
      final json = File(p.join(folder, '实验参数.json')).readAsStringSync();
      expect(jsonDecode(json), saved.toJson());

      await tester.pumpWidget(const SizedBox.shrink());
      store.dispose();
      store = await open();
      expect(store.current!.toJson(), saved.toJson());
      expect(store.current!.steps.first.note, observation);
      expect(store.current!.steps.last.fields, params);
      expect(store.archivePath(store.current!), folder);
      await mount();
      await openCurrent(tester);
      expect(find.text(observation), findsOneWidget);
      expect(find.text('12.45'), findsOneWidget);
      await chooseTemplate('四探针测量');
      for (final key in params.keys) {
        expect(tester.widget<TextField>(field(key)).controller!.text, isEmpty);
      }
      await tap(find.byTooltip('取消'));
      expect(store.current!.steps.length, 2);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
