import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/mobile.dart';
import 'package:labnote/model.dart';

import 'navigation.dart';

void main() {
  late Directory sandbox;
  late LabStore store;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('labnote_delete_');
    store = await LabStore.open(sandbox);
  });

  tearDown(() async {
    store.dispose();
    await sandbox.delete(recursive: true);
  });

  Future<void> mount(WidgetTester tester, {bool twoRecords = false}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.runAsync(() async {
      if (twoRecords) {
        await store.save(LabRecord(title: '保留实验', sample: 'SOI-01'));
      }
      await store.save(
        LabRecord(
          title: '光刻试验',
          sample: 'SOI-03',
          steps: [LabStep(title: '显微检查', note: '边缘有残胶')],
        ),
      );
    });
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

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  testWidgets(
    'Cancel a list deletion, delete the last experiment and restore it',
    (tester) async {
      await mount(tester);
      final original = store.current!;
      await openLegacy(tester);
      await tap(tester, find.byTooltip('实验操作：光刻试验'));
      await tap(tester, find.text('删除实验'));
      await tap(tester, find.text('取消'));
      expect(store.current!.toJson(), original.toJson());
      expect(store.trash, isEmpty);

      await tap(tester, find.text('光刻试验'));
      await tap(tester, find.byTooltip('实验操作'));
      await tap(tester, find.text('删除实验'));
      await tap(tester, find.text('移入回收站'));
      expect(store.records, isEmpty);
      expect(store.trash.single.id, original.id);
      expect(find.text('旧版与待归属记录'), findsOneWidget);
      expect(find.text('记一步'), findsNothing);
      await tap(tester, find.text('回收站'));
      await tap(tester, find.text('恢复'));
      expect(store.trash, isEmpty);
      expect(store.records.single.id, original.id);
      expect(store.records.single.steps.single.note, '边缘有残胶');
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Delete just one timeline entry after cancelling once', (
    tester,
  ) async {
    await mount(tester);
    final original = store.current!;
    await openCurrent(tester);
    await tap(tester, find.byTooltip('记录操作：显微检查'));
    await tap(tester, find.text('删除记录'));
    await tap(tester, find.text('取消'));
    expect(store.current!.toJson(), original.toJson());
    await tap(tester, find.byTooltip('记录操作：显微检查'));
    await tap(tester, find.text('删除记录'));
    await tap(tester, find.text('移入回收站'));
    expect(store.records.single.id, original.id);
    expect(store.current!.steps, isEmpty);
    expect(store.current!.deletedSteps.single.id, original.steps.single.id);
    expect(find.text('暂无步骤'), findsOneWidget);
    expect(find.text('记一步'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('An external deletion cannot redirect the open timeline', (
    tester,
  ) async {
    await mount(tester, twoRecords: true);
    await openCurrent(tester);
    expect(find.text('边缘有残胶'), findsOneWidget);
    await tester.runAsync(() => store.setDeleted(store.current!, true));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('旧版与待归属记录'), findsOneWidget);
    expect(find.text('保留实验'), findsOneWidget);
    expect(find.text('记一步'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
