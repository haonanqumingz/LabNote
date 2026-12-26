import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/model.dart';
import 'package:labnote/sync.dart';
import 'package:labnote/sync_channel.dart';

void main() {
  testWidgets(
    'Automatic sync requires pairing, remembers opt-in and resets when unpaired',
    (tester) async {
      final folder = Directory.systemTemp.createTempSync(
        'labnote-preferences-',
      );
      addTearDown(() => folder.deleteSync(recursive: true));
      var store = (await tester.runAsync(() => LabStore.open(folder)))!;
      addTearDown(() => store.dispose());
      expect(store.autoSyncEnabled, isFalse);
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => openSync(context, store),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      );
      Future<void> waitFor(String text) async {
        for (var i = 0; i < 80 && find.text(text).evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 60));
        }
        expect(find.text(text), findsOneWidget);
      }

      await tester.tap(find.text('打开'));
      await waitFor('未配对');
      expect(find.text('连接后自动同步'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      final pairFile = File('${folder.path}/.labnote-pair.json');
      final pair = SyncPair.manual('192.168.0.23', 'A' * 32);
      pairFile.writeAsStringSync(jsonEncode({'pair': pair.qrText}));
      await tester.tap(find.text('打开'));
      await waitFor('已配对');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('连接后自动同步'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('连接后自动同步'));
      await tester.pumpAndSettle();
      expect(store.autoSyncEnabled, isTrue);
      await tester.pageBack();
      await tester.pumpAndSettle();
      store.dispose();
      store = (await tester.runAsync(() => LabStore.open(folder)))!;
      expect(store.autoSyncEnabled, isTrue);
      await tester.tap(find.text('打开'));
      await waitFor('已配对');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('解除本机配对'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('解除本机配对'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('解除'));
      await waitFor('未配对');
      expect(store.autoSyncEnabled, isFalse);
      expect(pairFile.existsSync(), isFalse);
      expect(tester.takeException(), isNull);
    },
  );
}
