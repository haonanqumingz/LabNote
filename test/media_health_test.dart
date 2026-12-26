import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/media_health.dart';
import 'package:labnote/model.dart';

void main() {
  late Directory root;
  late LabStore store;
  late File intact;
  late String name;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('health-');
    store = await LabStore.open(root);
    intact = await File(
      root.path + '/initial.jpg',
    ).writeAsBytes([1, 2, 3, 4, 5]);
    name = await store.importFile(intact);
    await store.save(
      LabRecord(
        title: '试样照片',
        sample: 'S1',
        steps: [
          LabStep(title: '测量', files: [name]),
        ],
      ),
    );
    await store.addStep(LabStep(title: '补记', files: [name]));
  });
  tearDown(() async {
    store.dispose();
    await root.delete(recursive: true);
  });
  testWidgets(
    'The read-only scan groups references, shows their source and can run again after repair',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 568);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final before = store.backupData();
      store.mediaFile(name).writeAsBytesSync([0, 0, 0, 0, 0]);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => openMediaHealth(context, store),
                child: const Text('检查'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('检查'));
      for (final status in ['内容损坏', '文件缺失', '1 个附件均通过检查']) {
        await tester.pump();
        for (
          var i = 0;
          i < 100 && find.textContaining(status).evaluate().isEmpty;
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.textContaining(status), findsOneWidget);
        expect(store.backupData(), before);
        expect(tester.takeException(), isNull);
        if (status == '内容损坏') {
          expect(find.textContaining('试样照片 / S1 / 测量'), findsOneWidget);
          expect(store.mediaFile(name).readAsBytesSync(), [0, 0, 0, 0, 0]);
          store.mediaFile(name).deleteSync();
        } else if (status == '文件缺失') {
          await tester.runAsync(() => store.importFile(intact));
        } else {
          break;
        }
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('重新检查'));
        await tester.tap(find.text('重新检查'));
      }
      await tester.pumpWidget(const SizedBox());
    },
  );
}
