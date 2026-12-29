import 'dart:io';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/backup.dart';
import 'package:labnote/desktop.dart';
import 'package:labnote/mobile.dart';
import 'package:labnote/model.dart';
import 'package:labnote/trash.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import 'navigation.dart';

void main() {
  late Directory sandbox;
  late LabStore store;
  late Directory notebook;
  Future<LabStore> open() => LabStore.open(
    notebook,
    archiveDir: Directory(p.join(sandbox.path, '文档', '实验记录')),
  );
  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('labnote-recover-');
    notebook = Directory(p.join(sandbox.path, 'db'));
    store = await open();
  });
  tearDown(() async {
    store.dispose();
    await sandbox.delete(recursive: true);
  });

  test(
    'Reading the 0.1.1 database keeps records, drafts, pairing and the current selection',
    () async {
      store.dispose();
      final db = sqlite3.open(p.join(notebook.path, 'labnote.db'));
      db.execute('DROP TABLE history');
      db.execute('DROP TABLE purges');
      final r = LabRecord(title: '既有实验', sample: 'A');
      db.execute('INSERT INTO records VALUES(?,?)', [
        r.id,
        jsonEncode(r.toJson()),
      ]);
      db.execute("INSERT INTO settings VALUES('current',?)", [r.id]);
      db.execute("INSERT INTO settings VALUES('autoSync','1')");
      db.close();
      final credentials = File(p.join(notebook.path, '.labnote-pair.json'))
        ..writeAsStringSync('test-pairing');
      store = await open();
      expect(store.current?.toJson(), r.toJson());
      expect(store.autoSyncEnabled, isTrue);
      store.writeDraft('step.${r.id}.new', '观察');
      await store.save(r.edit(title: '已修改'));
      expect(store.historyFor(r.id).single.title, '既有实验');
      expect(credentials.readAsStringSync(), 'test-pairing');
      expect(store.readDraft('step.${r.id}.new'), '观察');
    },
  );

  test(
    'Importing a prior backup never overwrites a newer edit, duplicates it twice or applies a deletion',
    () async {
      final r = LabRecord(title: '旧版', sample: 'A');
      await store.save(r);
      final backup = await createBackup(store, store.backupDirectory!);
      await store.save(r.edit(title: '新版'));
      expect(await restoreBackup(store, backup), 1);
      expect(await restoreBackup(store, backup), 0);
      expect(store.records, hasLength(2));
      expect(store.records.singleWhere((e) => e.id == r.id).title, '新版');
      expect(
        store.records.where((e) => e.title.contains('备份恢复')),
        hasLength(1),
      );
      await store.setDeleted(
        store.records.singleWhere((e) => e.id == r.id),
        true,
      );
      await store.emptyTrash(store.dataVersion);
      final cleared = await createBackup(store, store.backupDirectory!);
      final other = await LabStore.open(
        Directory(p.join(sandbox.path, 'other')),
      );
      try {
        await other.save(r);
        await restoreBackup(other, cleared);
        expect(other.records.singleWhere((e) => e.id == r.id).title, '旧版');
      } finally {
        other.dispose();
      }
    },
  );

  test(
    'A stale clear operation cannot erase new trash or resurrect a purged step from history',
    () async {
      final image = File(p.join(sandbox.path, 'sample.jpg'))
        ..writeAsBytesSync([1, 7, 9]);
      final name = await store.importFile(image);
      final s = LabStep(title: '照片', files: [name]);
      final a = LabRecord(title: '实验一', sample: 'S1', steps: [s]);
      final b = LabRecord(
        title: '实验二',
        sample: 'S2',
        steps: [
          LabStep(title: '同图', files: [name]),
        ],
      );
      await store.save(a);
      await store.save(b);
      await store.setDeleted(a, true, step: s);
      final outdated = store.dataVersion;
      final old = store.historyFor(a.id).first;
      await store.save(b.edit(title: '已更新'));
      await expectLater(store.emptyTrash(outdated), throwsStateError);
      expect(store.trashCount, 1);
      await store.emptyTrash(store.dataVersion);
      expect(store.mediaFile(name).existsSync(), isTrue);
      final current = store.records.singleWhere((e) => e.id == a.id);
      expect(current.allSteps, isEmpty);
      expect(store.historyFor(a.id).every((h) => h.allSteps.isEmpty), isTrue);
      await expectLater(store.restoreVersion(current, old), throwsStateError);
      await store.setDeleted(
        store.records.singleWhere((e) => e.id == b.id),
        true,
      );
      await store.emptyTrash(store.dataVersion);
      expect(store.mediaFile(name).existsSync(), isFalse);
      expect(image.existsSync(), isTrue);
    },
  );

  testWidgets('Small-screen trash cancellation and permanent confirmation', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final r = LabRecord(title: '测试记录', sample: 'S');
    await store.save(r);
    await store.setDeleted(r, true);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => Scaffold(
            body: TextButton(
              onPressed: () => openTrash(c, store),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    for (final label in ['打开', '清空回收站', '取消', '清空回收站', '确认永久删除']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      if (label == '取消') expect(store.trashCount, 1);
    }
    expect(store.trashCount, 0);
    expect(find.text('回收站为空'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final desktop in [true, false]) {
    testWidgets(
      'Backup page opens and creates a verified file from ${desktop ? "desktop" : "mobile"} navigation',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = desktop
            ? const Size(1120, 760)
            : const Size(320, 640);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        await store.save(LabRecord(title: '第一次实验', sample: 'SOI-03'));
        await tester.pumpWidget(
          MaterialApp(
            home: desktop
                ? DesktopShell(store: store)
                : MobileShell(store: store),
          ),
        );
        await openSettings(tester);
        await pressNav(tester, find.text('备份与恢复'));
        await tester.pumpAndSettle();
        expect(find.text('备份全部实验'), findsOneWidget);
        expect(find.text('从备份恢复'), findsOneWidget);
        await tester.tap(find.text('备份全部实验'));
        for (var n = 0; n < 100; n++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 50));
          if (find.textContaining('已生成完整备份').evaluate().isNotEmpty) break;
        }
        expect(find.textContaining('已生成完整备份'), findsOneWidget);
        expect(
          store.backupDirectory!.listSync().single.path,
          endsWith('.labnote'),
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
