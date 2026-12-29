import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/mobile.dart';
import 'package:labnote/model.dart';

import 'navigation.dart';

void main() {
  testWidgets(
    'Mobile grouping, project expansion and filtered actions at 320px',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.resetViewInsets);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final dir = Directory.systemTemp.createTempSync('labnote_groups_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = (await tester.runAsync(() => LabStore.open(dir)))!;
      addTearDown(store.dispose);
      await tester.runAsync(() async {
        // Deliberately save the earliest experiment last.
        for (final (title, project, sample, day, hour) in [
          ('显影', '器件制备', 'SOI-02', 12, 15),
          ('测厚', '材料表征', 'SOS-03', 12, 9),
          ('清洗', '器件制备', 'SOI-01', 11, 10),
        ]) {
          await store.save(
            LabRecord(
              title: title,
              project: project,
              sample: sample,
              created: DateTime(2026, 5, day, hour),
            ),
          );
        }
      });
      await tester.pumpWidget(
        MaterialApp(
          home: ListenableBuilder(
            listenable: store,
            builder: (_, _) => MobileShell(store: store),
          ),
        ),
      );
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      double top(String text) => tester.getTopLeft(find.text(text)).dy;
      await openLegacy(tester);
      expect(top('2026年5月12日'), lessThan(top('2026年5月11日')));
      expect(top('显影'), lessThan(top('测厚')));
      expect(find.text('2 项实验'), findsOneWidget);

      await tap(find.text('按项目'));
      expect(store.byProject, isTrue);
      expect(top('器件制备'), lessThan(top('显影')));
      expect(top('显影'), lessThan(top('清洗')));
      expect(top('清洗'), lessThan(top('材料表征')));
      await tap(find.text('器件制备'));
      expect(find.text('显影'), findsNothing);
      expect(find.text('清洗'), findsNothing);
      expect(find.text('测厚'), findsOneWidget);
      await tap(find.text('器件制备'));
      expect(find.text('显影'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'soi-02');
      tester.view.viewInsets = const FakeViewPadding(bottom: 260);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('1 项实验'), findsOneWidget);
      expect(find.text('材料表征'), findsNothing);
      await tap(find.text('按时间'));
      expect(store.byProject, isFalse);
      expect(find.text('2026年5月12日'), findsOneWidget);
      expect(find.text('2026年5月11日'), findsNothing);
      expect(find.text('测厚'), findsNothing);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      await tap(find.text('按项目'));
      expect(find.text('soi-02'), findsOneWidget);
      await tap(find.byTooltip('实验操作：显影'));
      await tap(find.text('删除实验'));
      await tap(find.text('取消'));
      expect(store.records, hasLength(3));
      expect(find.text('显影'), findsOneWidget);
      expect(find.text('清洗'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
