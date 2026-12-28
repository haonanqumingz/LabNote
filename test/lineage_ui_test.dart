import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/desktop.dart';
import 'package:labnote/mobile.dart';
import 'package:labnote/model.dart';
import 'package:labnote/record_search.dart';
import 'package:labnote/sample_lineage.dart';

void main() {
  late Directory root;
  late LabStore store;
  late LabSample first, second, namesake;
  late LabRecord run;

  LabStep observed(LabSample sample, String raw) => LabStep(
    kind: 'measurement',
    sampleIds: [sample.id],
    title: '逐片测厚',
    reading: LabReading(
      metric: '厚度',
      point: '中心',
      method: '台阶仪',
      repeat: 2,
      value: raw,
      unit: 'nm',
    ),
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('labnote-lineage-ui-');
    store = await LabStore.open(root);
    first = LabSample(
      label: 'S-01',
      batch: 'B-07',
      material: 'SOI',
      aliases: ['旧片号X'],
    );
    second = LabSample(label: 'S-02', batch: 'B-07', material: 'SOI');
    namesake = LabSample(label: 'S-01', batch: 'B-08', material: 'SiC');
    await store.save(LabRecord(title: '另一批薄膜', participants: [namesake]));
    run = LabRecord(
      title: '清洗后测量',
      project: '热工艺',
      participants: [first, second],
      steps: [
        LabStep(title: '旧记录', note: '归属没有确认', sampleIds: []),
        LabStep(title: '共同清洗', sampleIds: [first.id, second.id]),
        observed(first, '0.00'),
        observed(second, '154.2'),
        LabStep(title: '另一片的表面痕迹', sampleIds: [second.id]),
        LabStep(
          title: '回收站中',
          sampleIds: [first.id],
          deletedAt: DateTime.now(),
        ),
      ],
    );
    await store.save(run);
  });

  tearDown(() async {
    store.dispose();
    await root.delete(recursive: true);
  });

  test(
    'Catalog search finds a specimen by alias or scoped data and never a pending value',
    () async {
      List<String> results(String query) => SampleProfile.list(
        store,
        RecordSearch(query),
      ).map((p) => p.sample.id).toList();
      expect(results('S-01'), unorderedEquals([first.id, namesake.id]));
      expect(results('旧片号X 热工艺'), [first.id]);
      expect(results('S-01 B-08'), [namesake.id]);
      expect(results('0.00 台阶仪'), [first.id]);
      expect(results('154.2'), [second.id]);
      expect(results('归属没有确认'), isEmpty);
      expect(results('回收站中'), isEmpty);
      expect(results('共同清洗'), unorderedEquals([first.id, second.id]));
      await store.save(
        LabRecord(
          title: '第二项目',
          project: '器件',
          participants: [first.edit(label: '新编号')],
        ),
      );
      final profile = SampleProfile.list(store, RecordSearch('旧片号X')).single;
      expect(
        profile.records.map((r) => r.title),
        unorderedEquals(['清洗后测量', '第二项目']),
      );
      expect(profile.details, contains('S-01'));
    },
  );

  for (final desktop in [false, true]) {
    testWidgets(
      'Separate physical chips, source record and attribution on desktop=$desktop',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = desktop
            ? const Size(1240, 860)
            : const Size(320, 640);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        await tester.pumpWidget(
          MaterialApp(
            home: ListenableBuilder(
              listenable: store,
              builder: (_, _) => desktop
                  ? DesktopShell(store: store)
                  : MobileShell(store: store),
            ),
          ),
        );
        Future<void> tap(Finder finder) async {
          await tester.ensureVisible(finder);
          await tester.pumpAndSettle();
          await tester.tap(finder);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }

        await tap(desktop ? find.byTooltip('样品库') : find.text('样品'));
        if (desktop) {
          expect(find.text('S-01'), findsOneWidget);
          expect(find.textContaining('B-08'), findsNothing);
          await tap(find.byTooltip('切换项目'));
          await tap(find.widgetWithText(CheckedPopupMenuItem<int>, '全部项目'));
        }
        expect(find.text('S-01'), findsNWidgets(2));
        expect(find.textContaining('B-07'), findsNWidgets(2));
        expect(find.textContaining('B-08'), findsOneWidget);
        await tap(
          find.descendant(
            of: find.byKey(ValueKey(first.id)),
            matching: find.text('S-01'),
          ),
        );
        expect(find.text('共同清洗'), findsOneWidget);
        expect(find.textContaining('0.00 nm'), findsOneWidget);
        expect(find.textContaining('154.2 nm'), findsNothing);
        expect(find.text('另一批薄膜'), findsNothing);
        expect(find.text('另一片的表面痕迹'), findsNothing);
        expect(find.text('归属没有确认'), findsNothing);
        expect(find.textContaining('1 条归属待确认'), findsOneWidget);
        await tap(find.text('清洗后测量'));
        expect(find.text(desktop ? '逐片实测' : '实测'), findsOneWidget);
        await tap(find.byTooltip('更正样品归属：旧记录'));
        await tap(find.widgetWithText(FilterChip, 'S-02'));
        await tap(find.text('确认归属'));
        expect(store.current!.steps.first.sampleIds, [second.id]);
        expect(store.historyFor(run.id).first.steps.first.sampleIds, isEmpty);
        expect(store.current!.deletedSteps.single.title, '回收站中');
        if (desktop) {
          await tap(find.byTooltip('切换关联样品'));
          await tap(
            find.widgetWithText(CheckedPopupMenuItem<String>, 'S-02 · B-07'),
          );
          expect(find.text('3 步'), findsNothing);
          expect(find.text('4 步'), findsOneWidget);
        }
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
