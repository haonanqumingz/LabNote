import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/flow.dart';
import 'package:labnote/flow_entry.dart';
import 'package:labnote/flow_library_page.dart';
import 'package:labnote/lab_platform.dart';
import 'package:labnote/model.dart';
import 'navigation.dart';

void main() {
  late LabStore store;
  late Directory root;
  FlowItem? result;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('labnote-params-');
    store = await LabStore.open(root);
    LabPlatform.debugOverride = LabPlatform.windows;
    result = null;
  });
  tearDown(() async {
    LabPlatform.debugOverride = null;
    store.dispose();
    await root.delete(recursive: true);
  });

  Finder field(String label, [int index = 0]) => find
      .byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == label,
      )
      .at(index);

  Future<void> open(WidgetTester t, {bool local = true}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = LabPlatform.current.desktop
        ? const Size(1220, 720)
        : const Size(360, 720);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (c) => TextButton(
              onPressed: () async {
                result = await editLibraryItem(
                  c,
                  store,
                  FlowKind.recipe,
                  localOnly: local,
                  seed: FlowItem(
                    kind: FlowKind.recipe,
                    name: '333',
                    equipment: '333',
                  ),
                );
              },
              child: const Text('编辑配方'),
            ),
          ),
        ),
      ),
    );
    await pressNav(t, find.text('编辑配方'));
  }

  Future<void> enter(WidgetTester t, Finder f, String value) async {
    await t.ensureVisible(f);
    await t.enterText(f, value);
    await t.pumpAndSettle();
  }

  testWidgets('应用到步骤忽略全空行和纯空格行，配方名可与设备相同', (t) async {
    await open(t);
    await pressNav(t, find.text('添加参数'));
    await pressNav(t, find.text('添加参数'));
    await enter(t, field('单位', 1), '   ');
    await pressNav(t, find.text('应用到步骤'));
    expect(result?.name, '333');
    expect(result?.equipment, '333');
    expect(result?.params, isEmpty);
    expect(store.library(FlowKind.recipe), isEmpty);
  });

  for (final platform in [LabPlatform.windows, LabPlatform.android]) {
    testWidgets('配方库逐行提示缺名、专用名和重名，改正或删行后清除 · ${platform.name}', (t) async {
      LabPlatform.debugOverride = platform;
      await open(t, local: false);
      for (int i = 0; i < 5; i++) {
        await pressNav(t, find.text('添加参数'));
      }
      await enter(t, field('参数名'), '时间');
      await enter(t, field('单位'), 's');
      await enter(t, field('数值', 1), '15');
      await enter(t, field('参数名', 2), '设备');
      await enter(t, field('参数名', 3), ' 时间 ');
      await enter(t, field('单位', 3), ' s ');
      await pressNav(t, find.text('保存 Recipe'));
      expect(store.library(FlowKind.recipe), isEmpty);
      String? error(int i) =>
          t.widget<TextField>(field('参数名', i)).decoration!.errorText;
      expect(error(0), isNull);
      expect(error(1), contains('请补填参数名'));
      expect(error(2), contains('专用字段'));
      expect(error(3), contains('第 1 行'));
      expect(error(4), isNull);
      expect(find.textContaining('请填写不重复的参数名'), findsNothing);
      expect(find.textContaining('请补填参数名').hitTestable(), findsOneWidget);
      await enter(t, field('参数名', 1), '功率');
      expect(error(1), isNull);
      expect(error(2), isNotNull);
      await pressNav(t, find.byTooltip('移除参数').at(2));
      expect(error(2), contains('第 1 行'));
      await enter(t, field('单位', 2), 'min');
      expect(error(2), isNull);
      await pressNav(t, find.text('保存 Recipe'));
      final saved = store.library(FlowKind.recipe).single;
      expect(saved.params.map((p) => p.label), ['时间 (s)', '功率', '时间 (min)']);
      expect(saved.params[1].value, '15');
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('临时步骤只填单位时错误定位在名称，补全后可保存待做', (t) async {
    final sample = LabSample(label: 'S01');
    FlowTask? saved;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (c) => TextButton(
              onPressed: () => composeFlowEntry(
                c,
                store,
                samples: [sample],
                sampleId: sample.id,
                explore: (task, ids, steps) async {
                  saved = task;
                },
              ),
              child: const Text('临时步骤'),
            ),
          ),
        ),
      ),
    );
    await pressNav(t, find.text('临时步骤'));
    await enter(t, field('工艺名称'), '匀胶');
    await enter(t, field('单位'), 'rpm');
    await pressNav(t, find.text('存为待做'));
    expect(
      t.widget<TextField>(field('参数名')).decoration!.errorText,
      contains('请补填参数名'),
    );
    expect(saved, isNull);
    await enter(t, field('参数名'), '转速');
    expect(t.widget<TextField>(field('参数名')).decoration!.errorText, isNull);
    await pressNav(t, find.text('存为待做'));
    expect(saved!.preset, {'转速 (rpm)': ''});
  });
}
