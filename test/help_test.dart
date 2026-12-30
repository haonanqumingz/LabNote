import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/lab_platform.dart';
import 'package:labnote/main.dart';
import 'package:labnote/model.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  late LabStore store;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('labnote-help-');
    store = await LabStore.open(folder);
    rootBundle.evict('docs/manual.md');
  });
  tearDown(() async {
    LabPlatform.debugOverride = null;
    store.dispose();
    await folder.delete(recursive: true);
  });

  Future<void> launch(WidgetTester t, {bool phone = false}) async {
    LabPlatform.debugOverride = phone
        ? LabPlatform.android
        : LabPlatform.windows;
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = phone ? const Size(360, 640) : const Size(1264, 681);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(LabNoteApp(store: store));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  }

  Future<void> tap(WidgetTester t, Finder target) async {
    await t.ensureVisible(target);
    await t.pumpAndSettle();
    await t.tap(target);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  }

  testWidgets('Skipping is remembered after reopening only this notebook', (
    t,
  ) async {
    await launch(t);
    expect(find.text('记下第一条观察'), findsOneWidget);
    await tap(t, find.text('跳过'));
    expect(store.localEpoch, 0);
    await t.pumpWidget(const SizedBox());
    await t.runAsync(() async {
      store.dispose();
      store = await LabStore.open(folder);
    });
    await launch(t);
    expect(find.text('跳过'), findsNothing);
    expect(store.needsIntroduction, isFalse);
    expect(store.records, isEmpty);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('An unsaved draft keeps priority over first use', (t) async {
    store.writeDraft('new', 'existing');
    await launch(t);
    expect(find.text('跳过'), findsNothing);
    t.view.physicalSize = const Size(320, 660);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.byTooltip('使用手册'), findsOneWidget);
    expect(find.byTooltip('检查更新'), findsOneWidget);
    expect(store.readDraft('new'), 'existing');
    await t.pumpWidget(const SizedBox());
  });

  for (final phone in [false, true]) {
    testWidgets(
      'Practice is isolated and opens project creation on phone=$phone',
      (t) async {
        await launch(t, phone: phone);
        await tap(t, find.text('下一步'));
        await tap(t, find.text('S02'));
        expect(find.text('只在 S02 的履历中显示。'), findsOneWidget);
        await tap(t, find.text('全部 2 片'));
        expect(find.text('两片的履历都会显示这条记录。'), findsOneWidget);
        await tap(t, find.text('下一步'));
        expect(
          find.textContaining(phone ? '更正已做记录' : '点铅笔可修改'),
          findsOneWidget,
        );
        await tap(t, find.text('上一步'));
        expect(find.text('两片的履历都会显示这条记录。'), findsOneWidget);
        await tap(t, find.text('下一步'));
        await tap(t, find.text('新建项目').last);
        expect(find.text('创建项目'), findsOneWidget);
        expect(find.text('S02'), findsNothing);
        expect(store.needsIntroduction, isFalse);
        expect(store.records, isEmpty);
        expect(store.drafts, isEmpty);
        expect(store.localEpoch, 0);
        await t.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'Existing users can search the manual and replay on phone=$phone',
      (t) async {
        final record = LabRecord(title: '样品初检', sample: 'TEST-01');
        await store.save(record);
        await launch(t, phone: phone);
        expect(find.text('跳过'), findsNothing);
        await t.tap(phone ? find.byTooltip('使用手册') : find.text('使用手册'));
        // Let the real asset read finish while advancing the test clock.
        final first = find.textContaining('第一次用');
        for (var i = 0; i < 100 && first.evaluate().isEmpty; i++) {
          await t.pump(const Duration(milliseconds: 50));
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
        }
        expect(first, findsWidgets);
        await t.pumpAndSettle();
        if (phone) {
          await tap(t, find.textContaining('第一次用'));
        } else {
          await tap(t, find.textContaining('同一个项目有多片'));
          expect(find.textContaining('共同清洗时'), findsOneWidget);
        }
        await t.enterText(find.byType(TextField), '二维码');
        await t.pumpAndSettle();
        expect(find.textContaining('扫描电脑配对码'), findsOneWidget);
        await t.enterText(find.byType(TextField), 'xxx-no-topic');
        await t.pumpAndSettle();
        expect(find.textContaining('没有找到相关内容'), findsOneWidget);
        await tap(t, find.byTooltip('清空搜索'));
        await tap(t, find.text('重看新手引导'));
        await tap(t, find.text('下一步'));
        await tap(t, find.text('下一步'));
        await tap(t, find.text('返回手册'));
        expect(find.text('重看新手引导'), findsOneWidget);
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        expect(store.records.single.revision, record.revision);
        expect(store.drafts, isEmpty);
        await t.pumpWidget(const SizedBox());
      },
    );
  }
}
