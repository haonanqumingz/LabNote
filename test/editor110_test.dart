import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/actions.dart';
import 'package:labnote/drafts.dart';
import 'package:labnote/model.dart';

void main() {
  late LabStore store;
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('labnote-editor110-');
    store = await LabStore.open(dir);
  });
  tearDown(() async {
    store.dispose();
    await dir.delete(recursive: true);
  });

  Future<void> mount(WidgetTester t, {bool desktop = false}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = desktop
        ? const Size(1150, 750)
        : const Size(320, 640);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetViewInsets);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(
              children: [
                TextButton(
                  onPressed: () => editExperiment(context, store),
                  child: const Text('新建'),
                ),
                TextButton(
                  onPressed: () =>
                      editExperiment(context, store, record: store.current!),
                  child: const Text('编辑'),
                ),
                TextButton(
                  onPressed: () => editStep(context, store),
                  child: const Text('增加步骤'),
                ),
                TextButton(
                  onPressed: () => editStep(
                    context,
                    store,
                    step: store.current!.steps.first,
                  ),
                  child: const Text('改第一条'),
                ),
                TextButton(
                  onPressed: () =>
                      editStep(context, store, kind: 'measurement'),
                  child: const Text('测量入口'),
                ),
                TextButton(
                  onPressed: () => openDrafts(context, store),
                  child: const Text('草稿箱'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> tap(WidgetTester t, String text, {Finder? finder}) async {
    final target = finder ?? find.text(text).last;
    await t.ensureVisible(target);
    await t.pumpAndSettle();
    await t.tap(target);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  }

  Finder field(String label) => find.byWidgetPredicate(
    (w) => w is TextField && w.decoration?.labelText == label,
    description: label,
  );
  String currentValue(WidgetTester t, String label) =>
      t.widget<TextField>(field(label)).controller!.text;
  Future<void> type(WidgetTester t, String label, String value) async {
    await t.ensureVisible(field(label));
    await t.pumpAndSettle();
    await t.enterText(field(label), value);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  }

  Future<void> leave(WidgetTester t) async {
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
  }

  testWidgets(
    'Reused labels stay separate until an existing specimen is explicitly selected and carried through a draft',
    (t) async {
      await store.save(
        LabRecord(
          title: '批次甲',
          sample: 'SOI-03',
          batch: 'B-01',
          material: 'Si',
        ),
      );
      final first = store.current!.participants.single;
      await mount(t);
      await tap(t, '新建');
      await type(t, '实验名称 *', '另一片');
      await type(t, '样品编号 *', 'SOI-03');
      expect(find.textContaining('同名样品将独立新建'), findsOneWidget);
      await tap(t, '保存记录');
      expect(store.current!.participants.single.id, isNot(first.id));
      await tap(t, '新建');
      await type(t, '实验名称 *', '沿用样品');
      await tap(t, '从样品库选择');
      await t.enterText(find.byType(TextFormField), 'B-01');
      await t.pumpAndSettle();
      await tap(t, '', finder: find.textContaining('最近实验　批次甲'));
      expect(currentValue(t, '样品编号 *'), 'SOI-03');
      await leave(t);
      await tap(t, '新建');
      await tap(t, '继续填写');
      await tap(t, '保存记录');
      expect(store.current!.participants.single.id, first.id);
      expect(store.current!.batch, 'B-01');
      expect(store.sampleCatalog, hasLength(2));
    },
  );

  testWidgets(
    'Common steps freeze their membership and referenced specimens cannot silently disappear',
    (t) async {
      await store.save(
        LabRecord(title: '测试', sample: 'A', otherSamples: ['B']),
      );
      final ids = store.current!.participants.map((p) => p.id).toList();
      await mount(t);
      await tap(t, '增加步骤');
      await tap(t, '全部 2 片');
      await type(t, '现场观察', '共同处理');
      await leave(t);
      await tap(t, '增加步骤');
      await tap(t, '继续填写');
      await tap(t, '保存记录');
      expect(store.current!.steps.single.sampleIds, ids);
      await tap(t, '编辑');
      await type(t, '其他样品编号', 'B、C');
      await tap(t, '保存记录');
      expect(store.current!.samples, ['A', 'B', 'C']);
      expect(store.current!.steps.single.sampleIds, ids);
      await tap(t, '编辑');
      await type(t, '其他样品编号', 'C');
      await tap(t, '保存记录');
      expect(find.textContaining('请先更正步骤归属'), findsOneWidget);
      expect(store.current!.steps.single.sampleIds, ids);
      expect(store.current!.samples, ['A', 'B', 'C']);
      await leave(t);
      await tap(t, '改第一条');
      await tap(t, '待确认');
      await tap(t, '保存记录');
      expect(store.current!.steps.single.sampleIds, isEmpty);
      await tap(t, '改第一条');
      await tap(t, 'B');
      await tap(t, '保存记录');
      expect(store.current!.steps.single.sampleIds, [ids.last]);
    },
  );

  testWidgets(
    'A specimen substitution previews all affected records before rewriting explicit scope',
    (t) async {
      await store.save(LabRecord(title: '正式实验', batch: 'B-02', sample: 'A'));
      final target = store.current!.participants.single;
      await store.save(
        LabRecord(
          title: '原实验',
          batch: 'B-01',
          sample: 'A',
          steps: [LabStep(title: '观察', note: '记录')],
        ),
      );
      final old = store.current!;
      await mount(t, desktop: true);
      await tap(t, '编辑');
      await tap(t, '从样品库选择');
      await tap(t, '', finder: find.textContaining('最近实验　正式实验'));
      await tap(t, '保存记录');
      expect(find.textContaining('观察'), findsOneWidget);
      await tap(t, '返回核对');
      expect(store.current!.revision, old.revision);
      await tap(t, '保存记录');
      await tap(t, '确认转移');
      expect(store.current!.steps.single.sampleIds, [target.id]);
      expect(store.historyFor(old.id).single.steps.single.sampleIds, [
        old.participants.single.id,
      ]);
      await tap(t, '编辑');
      await tap(t, '核对样品身份 · 1 片');
      await tap(t, '', finder: find.byTooltip('管理样品 A'));
      await tap(t, '改名并保留履历');
      await type(t, '新编号', 'A-2');
      await tap(t, '确认改名');
      await tap(t, '保存记录');
      final renamed = store.current!.participants.single;
      expect(renamed.id, target.id);
      expect(renamed.aliases, contains('A'));
      expect(renamed.label, 'A-2');
      expect(store.current!.steps.single.sampleIds, [target.id]);
    },
  );

  testWidgets(
    'Measurements separate zero from missing, continue per sample and preserve the original revision on correction',
    (t) async {
      await store.save(
        LabRecord(title: '测膜厚', sample: 'A', otherSamples: ['B']),
      );
      final ids = store.current!.participants.map((p) => p.id).toList();
      await mount(t);
      await tap(t, '测量入口');
      await tap(t, 'B');
      await type(t, '指标 *', '膜厚');
      await type(t, '方法 *', '椭偏法');
      await type(t, '测点 *', '中心');
      await type(t, '单位 *', 'nm');
      await type(t, '原始读数 *', 'NaN');
      await tap(t, '保存记录');
      expect(find.textContaining('请填写有效读数'), findsOneWidget);
      expect(store.current!.steps, isEmpty);
      await type(t, '原始读数 *', '0.00');
      await leave(t);
      await tap(t, '草稿箱');
      await tap(t, '逐片测量');
      await tap(t, '继续填写');
      expect(currentValue(t, '原始读数 *'), '0.00');
      await tap(t, '保存并继续测量');
      expect(store.current!.steps.single.reading!.value, '0.00');
      expect(store.current!.steps.single.sampleIds, [ids.last]);
      expect(currentValue(t, '重复序号 *'), '2');
      expect(currentValue(t, '原始读数 *'), isEmpty);
      await tap(t, 'A');
      expect(currentValue(t, '重复序号 *'), '1');
      await tap(t, '此测点未测');
      await tap(t, '保存记录');
      expect(store.current!.steps.last.reading!.value, isEmpty);
      expect(store.current!.steps.last.sampleIds, [ids.first]);
      expect(store.drafts, isEmpty);
      await leave(t);
      final first = store.current!.steps.first;
      await tap(t, '改第一条');
      await type(t, '原始读数 *', '146.0');
      await tap(t, '保存记录');
      expect(store.current!.steps.first.id, first.id);
      expect(store.current!.steps.first.enteredAt, first.enteredAt);
      expect(store.current!.steps.first.reading!.value, '146.0');
      expect(
        store.historyFor(store.current!.id).first.steps.first.reading!.value,
        '0.00',
      );
    },
  );
}
