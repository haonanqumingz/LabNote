import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/desktop.dart';
import 'package:labnote/model.dart';

void main() {
  late Directory sandbox;
  late LabStore store;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('labnote-desktop-groups-');
    store = await LabStore.open(Directory('${sandbox.path}/data'));
    final sameChip = LabSample(label: 'S-01');
    // Save the earliest experiment last to distinguish start time from edit time.
    await store.save(
      LabRecord(
        title: '晚间复测',
        project: '光学',
        participants: [sameChip],
        created: DateTime(2026, 8, 3, 17),
      ),
    );
    await store.save(
      LabRecord(
        title: '上午复测',
        project: '材料',
        sample: 'S-02',
        created: DateTime(2026, 8, 3, 9),
      ),
    );
    await store.save(
      LabRecord(
        title: '初次观察',
        project: '光学',
        participants: [sameChip],
        created: DateTime(2026, 7, 31),
      ),
    );
  });

  tearDown(() async {
    store.dispose();
    await sandbox.delete(recursive: true);
  });

  Future<void> mount(
    WidgetTester tester, {
    Size size = const Size(880, 840),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: ListenableBuilder(
          listenable: store,
          builder: (context, child) => DesktopShell(store: store),
        ),
      ),
    );
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'Time and project views group by start date and collapse independently',
    (tester) async {
      await mount(tester);
      await tap(tester, find.byTooltip('全部实验'));
      double y(String label) => tester.getTopLeft(find.text(label)).dy;
      expect(y('2026年8月3日'), lessThan(y('晚间复测')));
      expect(y('晚间复测'), lessThan(y('上午复测')));
      expect(y('上午复测'), lessThan(y('2026年7月31日')));
      expect(y('2026年7月31日'), lessThan(y('初次观察')));
      expect(find.text('2 次实验'), findsOneWidget);

      await tap(tester, find.text('按项目'));
      expect(store.byProject, isTrue);
      expect(find.text('2026年8月3日'), findsNothing);
      expect(y('光学'), lessThan(y('晚间复测')));
      expect(y('晚间复测'), lessThan(y('初次观察')));
      expect(y('初次观察'), lessThan(y('材料')));
      expect(find.text('2 次实验'), findsOneWidget);
      await tap(tester, find.text('光学'));
      expect(find.text('晚间复测'), findsNothing);
      expect(find.text('初次观察'), findsNothing);
      expect(find.text('上午复测'), findsOneWidget);
      await tap(tester, find.text('按时间'));
      expect(find.byTooltip('删除实验'), findsNWidgets(3));
      await tap(tester, find.text('按项目'));
      expect(find.text('初次观察'), findsNothing);
      await tap(tester, find.byTooltip('展开光学'));
      await tap(tester, find.text('晚间复测'));
      expect(store.current?.title, '晚间复测');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'View switch keeps sample and search filters and counts visible records only',
    (tester) async {
      await mount(tester);
      await tap(tester, find.byTooltip('样品库'));
      expect(find.text('按项目'), findsNothing);
      await tap(tester, find.text('S-01'));
      await tester.enterText(find.byType(TextFormField), '复测');
      await tester.pumpAndSettle();
      await tap(tester, find.text('按项目'));
      expect(find.text('晚间复测'), findsOneWidget);
      expect(find.text('上午复测'), findsNothing);
      expect(find.text('初次观察'), findsNothing);
      expect(find.text('1 次实验'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField), '');
      await tester.pumpAndSettle();
      expect(find.text('2 次实验'), findsOneWidget);
      expect(find.text('上午复测'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'A narrow window retains the project filter and searches collapsed groups',
    (tester) async {
      await mount(tester, size: const Size(320, 740));
      await tap(tester, find.byTooltip('导航菜单'));
      await tap(tester, find.byTooltip('光学'));
      await tap(tester, find.text('实验列表'));
      await tap(tester, find.text('按项目'));
      await tap(tester, find.byTooltip('收起光学'));
      expect(find.text('晚间复测'), findsNothing);
      await tester.enterText(find.byType(TextFormField), '复测');
      await tester.pumpAndSettle();
      expect(find.text('晚间复测'), findsOneWidget);
      expect(find.text('上午复测'), findsNothing);
      await tap(tester, find.text('按时间'));
      expect(find.text('2026年8月3日'), findsOneWidget);
      expect(find.text('2026年7月31日'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
