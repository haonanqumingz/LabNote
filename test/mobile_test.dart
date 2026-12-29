import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/mobile.dart';
import 'package:labnote/model.dart';

import 'navigation.dart';

void main() {
  for (final size in [const Size(320, 640), const Size(390, 844)]) {
    testWidgets('Android ${size.width}: local records, timeline and samples', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final folder = Directory.systemTemp.createTempSync('labnote_mobile_');
      addTearDown(() => folder.deleteSync(recursive: true));
      final store = (await tester.runAsync(() => LabStore.open(folder)))!;
      addTearDown(store.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            brightness: size.width == 320 ? Brightness.dark : Brightness.light,
            useMaterial3: true,
          ),
          home: ListenableBuilder(
            listenable: store,
            builder: (_, _) => MobileShell(store: store),
          ),
        ),
      );
      expect(find.text('新建项目'), findsOneWidget);
      expect(find.text('继续记录'), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.runAsync(() async {
        final sameChip = LabSample(label: 'SOI-03', material: 'SOI');
        for (final title in ['清洗', 'SOI 光刻实验']) {
          await store.save(
            LabRecord(
              title: title,
              participants: [sameChip],
              project: 'PN 结器件制备',
              material: 'SOI',
            ),
          );
        }
        await store.addStep(
          LabStep(
            title: '匀胶',
            kind: 'coat',
            fields: const {'光刻胶': 'AZ 5214', '主转速': '4000 rpm', '时间': '30 s'},
          ),
        );
      });
      await tester.pumpAndSettle();
      expect(find.text('最近使用'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await openCurrent(tester);
      await tester.pumpAndSettle();
      expect(find.text('4000 rpm'), findsOneWidget);
      expect(find.text('记一步'), findsOneWidget);
      await tester.tap(find.text('匀胶'));
      await tester.pumpAndSettle();
      expect(find.text('4000 rpm'), findsNothing);
      await tester.tap(find.text('匀胶'));
      await tester.pumpAndSettle();
      expect(find.text('4000 rpm'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      await browseHistory(tester);
      await tester.pumpAndSettle();
      expect(find.text('2 项实验'), findsOneWidget);
      await tester.tap(find.text('SOI-03'));
      await tester.pumpAndSettle();
      expect(find.text('清洗'), findsOneWidget);
      await tester.tap(find.text('清洗'));
      await tester.pumpAndSettle();
      expect(store.current!.title, '清洗');
      expect(find.text('暂无步骤'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
