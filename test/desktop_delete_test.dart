import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/desktop.dart';
import 'package:labnote/model.dart';

import 'navigation.dart';

void main() {
  late Directory sandbox;
  late LabStore store;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('labnote-desktop-trash-');
    store = await LabStore.open(Directory('${sandbox.path}/data'));
  });

  tearDown(() async {
    store.dispose();
    await sandbox.delete(recursive: true);
  });

  Future<void> mount(
    WidgetTester tester, {
    Size size = const Size(1180, 840),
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
    'Narrow desktop can cancel, delete and recover the only experiment',
    (tester) async {
      final record = LabRecord(title: '初次观察', sample: 'SOI-01');
      await tester.runAsync(() => store.save(record));
      await mount(tester, size: const Size(320, 660));
      await openCurrent(tester);
      await tap(tester, find.byTooltip('删除实验'));
      await tap(tester, find.text('取消'));
      expect(store.current?.id, record.id);
      expect(store.trash, isEmpty);

      await tap(tester, find.byTooltip('删除实验'));
      await tap(tester, find.text('移入回收站'));
      expect(store.records, isEmpty);
      expect(store.trash.single.id, record.id);
      expect(find.text('暂无记录'), findsOneWidget);
      await tap(tester, find.text('查看回收站'));
      await tap(tester, find.text('恢复'));
      expect(store.current?.id, record.id);
      expect(store.trash, isEmpty);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('初次观察'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Timeline removal can be reversed from the sidebar without moving other steps',
    (tester) async {
      final first = LabStep(title: '初检', note: '复查边缘');
      final last = LabStep(title: '复检');
      final record = LabRecord(
        title: '显微观察',
        sample: 'SOI-02',
        steps: [first, last],
      );
      await tester.runAsync(() => store.save(record));
      await mount(tester);
      await openCurrent(tester);
      await tap(tester, find.byTooltip('删除记录').first);
      await tap(tester, find.text('移入回收站'));
      expect(store.trash, isEmpty);
      expect(store.current?.steps.single.id, last.id);
      expect(store.current?.deletedSteps.single.id, first.id);
      expect(find.text('初检'), findsNothing);
      expect(find.text('复检'), findsOneWidget);

      await openSettings(tester);
      await pressNav(tester, find.text('回收站'));
      await tap(tester, find.text('恢复'));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(store.current?.steps.map((step) => step.id), [first.id, last.id]);
      expect(store.current?.steps.first.note, first.note);
      expect(store.current?.deletedSteps, isEmpty);
      await openCurrent(tester);
      expect(find.text('初检'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Deleting the last filtered row offers a safe return to all experiments and undo',
    (tester) async {
      final kept = LabRecord(title: '保留项', project: '项目甲', sample: 'S1');
      final removed = LabRecord(title: '废弃项', project: '项目乙', sample: 'S2');
      await tester.runAsync(() async {
        await store.save(kept);
        await store.save(removed);
      });
      await mount(tester);
      await browseHistory(tester, project: '项目乙');
      await tap(tester, find.text('实验列表'));
      await tester.enterText(find.byType(TextFormField), 'S2');
      await tester.pumpAndSettle();
      await tap(tester, find.byTooltip('删除实验'));
      await tap(tester, find.text('移入回收站'));
      expect(store.records.single.id, kept.id);
      expect(find.text('该项目暂无实验记录。'), findsOneWidget);
      expect(find.text('查看旧版记录'), findsOneWidget);
      expect(find.text('返回实验'), findsNothing);
      await tap(tester, find.text('撤销'));
      expect(find.text('废弃项'), findsOneWidget);
      expect(find.text('保留项'), findsNothing);
      expect(store.current?.id, kept.id);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'A synced deletion never opens an unrelated experiment in the old detail view',
    (tester) async {
      final kept = LabRecord(title: '其他实验', sample: 'S1');
      final removed = LabRecord(title: '原实验', sample: 'S2');
      await tester.runAsync(() async {
        await store.save(kept);
        await store.save(removed);
      });
      await mount(tester);
      await openCurrent(tester);
      await tap(tester, find.text('附件 0'));
      final incoming = await store.snapshot();
      incoming['records'] = [removed.edit(deleted: true).toJson()];
      await store.mergeSnapshot(incoming);
      await tester.pumpAndSettle();
      expect(store.current?.id, kept.id);
      expect(find.text('原实验'), findsNothing);
      expect(find.text('添加照片'), findsNothing);
      expect(find.text('返回实验'), findsNothing);
      expect(find.byType(TextFormField), findsOneWidget);
      await tap(tester, find.text('其他实验'));
      expect(find.text('实验记录'), findsOneWidget);
      expect(find.text('添加记录'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
