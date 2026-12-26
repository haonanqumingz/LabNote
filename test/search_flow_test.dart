import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/desktop.dart';
import 'package:labnote/mobile.dart';
import 'package:labnote/model.dart';
import 'package:labnote/record_search.dart';

void main() {
  for (final desktop in [false, true]) {
    testWidgets('Combined search and filtering, desktop=$desktop', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = desktop
          ? const Size(1160, 850)
          : const Size(360, 750);
      final dir = Directory.systemTemp.createTempSync('test-search-');
      final store = (await t.runAsync(() => LabStore.open(dir)))!;
      addTearDown(() async {
        t.view.resetPhysicalSize();
        t.view.resetDevicePixelRatio();
        store.dispose();
        await dir.delete(recursive: true);
      });
      await store.save(LabRecord(title: '旧实验', sample: 'S-1', done: true));
      await store.save(
        LabRecord(
          title: '补测',
          sample: 'S-1',
          otherSamples: ['S-2'],
          batch: 'B01',
          steps: [
            LabStep(title: '测量', fields: {'台阶高度 (nm)': '125'}),
          ],
        ),
      );
      await t.pumpWidget(
        MaterialApp(
          home: ListenableBuilder(
            listenable: store,
            builder: (_, _) => desktop
                ? DesktopShell(store: store)
                : MobileShell(store: store),
          ),
        ),
      );
      Future<void> tap(Finder f) async {
        await t.tap(f);
        await t.pumpAndSettle();
      }

      if (!desktop) {
        await tap(find.text('补测'));
        expect(find.text('记一步'), findsOneWidget);
        await tap(find.byTooltip('返回'));
      }
      await tap(desktop ? find.byTooltip('全部实验') : find.text('实验'));
      await t.enterText(find.byType(TextField), 's-2  b01 高度 125');
      await t.pumpAndSettle();
      expect(find.text('补测'), findsOneWidget);
      expect(find.text('旧实验'), findsNothing);
      await tap(find.byTooltip('筛选实验'));
      await tap(find.widgetWithText(CheckedPopupMenuItem<RecordFilter>, '已完成'));
      expect(find.text('补测'), findsNothing);
      await tap(find.byTooltip('筛选实验'));
      await tap(
        find.widgetWithText(CheckedPopupMenuItem<RecordFilter>, '全部状态'),
      );
      expect(find.text('补测'), findsOneWidget);
      await tap(desktop ? find.byTooltip('样品库') : find.text('样品'));
      await tap(find.text('S-2'));
      expect(find.text('补测'), findsOneWidget);
      expect(find.text('旧实验'), findsNothing);
      await t.pumpWidget(const SizedBox.shrink());
    });
  }
}
