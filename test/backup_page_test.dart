import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/backup.dart';
import 'package:labnote/backup_page.dart';
import 'package:labnote/model.dart';
import 'package:path/path.dart' as p;

class _Picker extends FileSelectorPlatform {
  XFile? selection;

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async {
    expect(acceptedTypeGroups!.single.extensions, ['labnote']);
    return selection;
  }
}

void main() {
  late Directory root;
  late LabStore store;
  late File file;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('labnote-backup-page-');
    final source = await LabStore.open(Directory(p.join(root.path, 'source')));
    try {
      await source.save(LabRecord(title: '只读的实验', sample: 'S1'));
      file = await createBackup(source, root);
    } finally {
      source.dispose();
    }
    store = await LabStore.open(Directory(p.join(root.path, 'target')));
    await store.save(LabRecord(title: '本机实验', sample: 'S2'));
  });

  tearDown(() async {
    store.dispose();
    await root.delete(recursive: true);
  });

  testWidgets('Check-only reports good and damaged files without a restore', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final picker = _Picker();
    final previous = FileSelectorPlatform.instance;
    FileSelectorPlatform.instance = picker;
    addTearDown(() => FileSelectorPlatform.instance = previous);
    final before = store.backupData();
    final version = store.dataVersion;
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
    await tester.tap(find.text('备份'));
    await tester.pumpAndSettle();
    final button = find.text('仅校验备份');
    expect(find.text('检查本机附件'), findsOneWidget);
    await tester.ensureVisible(button);
    await tester.tap(button); // User cancels the file picker.
    await tester.pumpAndSettle();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);

    picker.selection = XFile(file.path);
    for (final message in ['校验通过，未修改本机实验库', '校验未通过']) {
      await tester.ensureVisible(button);
      await tester.tap(button);
      for (var i = 0; i < 100; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 50));
        if (find.textContaining(message).evaluate().isNotEmpty) break;
      }
      expect(find.textContaining(message), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(store.dataVersion, version);
      expect(store.backupData(), before);
      expect(store.backupMessage, isNull);
      if (message.startsWith('校验通过')) {
        expect(find.textContaining('1 项实验（含回收站）'), findsOneWidget);
        file.writeAsBytesSync([0]);
      }
    }
    await tester.ensureVisible(find.text('从备份恢复'));
    await tester.tap(find.text('从备份恢复'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('从备份恢复？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('检查本机附件'));
    await tester.tap(find.text('检查本机附件'));
    await tester.pumpAndSettle();
    expect(find.text('还没有附件'), findsOneWidget);
    expect(store.backupData(), before);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
