import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/backup_page.dart';
import 'package:labnote/lab_platform.dart';
import 'package:labnote/model.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory root;
  late LabStore store;
  late List<MethodCall> clipboard;
  late bool blocked;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('labnote-invite-');
    store = await LabStore.open(root);
    await store.save(LabRecord(title: '私有测试记录', sample: 'PRIVATE-03'));
    store.writeDraft('experiment.new', '未保存的测试内容');
    clipboard = [];
    blocked = false;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method.startsWith('Clipboard.')) {
        clipboard.add(call);
        if (blocked)
          throw PlatformException(code: 'denied', message: root.path);
      }
      return null;
    });
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    LabPlatform.debugOverride = null;
    store.dispose();
    await root.delete(recursive: true);
  });

  Future<void> tap(WidgetTester tester, String label) async {
    final target = find.text(label);
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester, LabPlatform platform) async {
    LabPlatform.debugOverride = platform;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => openBackups(context, store),
              child: const Text('备份'),
            ),
          ),
        ),
      ),
    );
    await tap(tester, '备份');
    expect(find.text('备份与恢复'), findsOneWidget);
    expect(find.text('试用步骤'), findsNothing);
    expect(clipboard, isEmpty);
  }

  for (final platform in [LabPlatform.android, LabPlatform.windows]) {
    testWidgets('No invitation entry on ' + platform.label, (tester) async {
      await open(tester, platform);
      expect(find.text('邀请测试说明'), findsNothing);
      expect(find.text('备份全部实验'), findsOneWidget);
    });
  }

  testWidgets(
    'HarmonyOS guide opens on request and copies only a blank versioned template',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final before = store.backupData();
      final drafts = store.drafts;
      await open(tester, LabPlatform.harmony);
      await tap(tester, '邀请测试说明');
      expect(find.text('LabNote v$labNoteVersion · 鸿蒙'), findsOneWidget);
      for (final part in [
        '虚构记录',
        '备份全部实验',
        '仅校验备份',
        '试用步骤',
        '麦克风',
        '局域网同步',
        '实验内容、配对码和二维码',
      ]) {
        expect(find.textContaining(part), findsOneWidget);
      }
      expect(find.textContaining('私有测试记录'), findsNothing);
      expect(find.textContaining('PRIVATE-03'), findsNothing);
      expect(clipboard, isEmpty);
      await tap(tester, '复制空白反馈模板');
      expect(clipboard.single.method, 'Clipboard.setData');
      expect(clipboard.single.arguments, {
        'text': 'LabNote v$labNoteVersion\n\n操作步骤\n\n预期结果\n\n实际结果\n',
      });
      expect(find.textContaining('已复制空白模板'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('备份与恢复'), findsOneWidget);
      expect(store.backupData(), before);
      expect(store.drafts, drafts);
    },
  );

  testWidgets(
    'Clipboard denial offers manual feedback without showing platform details',
    (tester) async {
      blocked = true;
      await open(tester, LabPlatform.harmony);
      await tap(tester, '邀请测试说明');
      await tap(tester, '复制空白反馈模板');
      expect(clipboard.single.method, 'Clipboard.setData');
      expect(find.textContaining('未能复制'), findsOneWidget);
      expect(find.textContaining(root.path), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
