import 'navigation.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/mobile.dart';
import 'package:labnote/instrument_mobile.dart' show editInstrument;
import 'package:labnote/model.dart';

Future<LabStore> _open(
  WidgetTester tester,
  LabRecord record, {
  Size size = const Size(390, 844),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final dir = Directory.systemTemp.createTempSync('labnote_instrument_mobile_');
  addTearDown(() => dir.deleteSync(recursive: true));
  final store = (await tester.runAsync(() => LabStore.open(dir)))!;
  addTearDown(store.dispose);
  await store.save(record);
  await tester.pumpWidget(
    MaterialApp(
      home: ListenableBuilder(
        listenable: store,
        builder: (_, _) => MobileShell(store: store),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return store;
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

Finder _field(String key) => find.byKey(ValueKey('instrument.' + key));

Future<void> _fill(WidgetTester tester, String key, String value) async {
  final field = _field(key);
  await tester.ensureVisible(field);
  await tester.pumpAndSettle();
  await tester.enterText(field, value);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'A source step limits samples and survives a local draft round trip',
    (tester) async {
      final a = LabSample(label: 'A01'), b = LabSample(label: 'B02');
      final source = LabStep(title: '测量膜厚', sampleIds: [a.id]);
      final deleted = LabStep(title: '已移除', deletedAt: DateTime.now());
      final store = await _open(
        tester,
        LabRecord(
          title: '薄膜实验',
          participants: [a, b],
          steps: [source, deleted],
        ),
      );
      await openCurrent(tester);
      await _tap(tester, find.byTooltip('记录操作：测量膜厚'));
      expect(find.text('登记仪器数据'), findsNothing);
      expect(find.byTooltip('登记仪器数据'), findsNothing);
      await _back(tester);
      // Seed the old editor directly to exercise recovery of pre-upgrade drafts.
      editInstrument(
        tester.element(find.byType(MobileShell)),
        store,
        store.current!,
        related: source,
      );
      await tester.pumpAndSettle();
      expect(find.text('A01'), findsOneWidget);
      expect(find.text('B02'), findsNothing);
      await _fill(tester, 'device', '台阶仪');
      await _fill(tester, 'expectedName', 'A01.csv');
      await _fill(tester, 'note', '另有一张显微图');
      await _back(tester);
      expect(store.drafts.length, 1);
      expect(store.current!.steps.length, 1);
      await _tap(tester, find.byTooltip('返回'));
      await pressNav(tester, find.text('项目'));
      await _tap(tester, find.textContaining('条记录未保存'));
      await _tap(tester, find.text('仪器数据登记'));
      await _tap(tester, find.text('继续填写'));
      expect(find.text('A01.csv'), findsOneWidget);
      await _tap(tester, find.text('保存登记'));
      expect(store.drafts, isEmpty);
      final entry = store.current!.steps.last;
      expect(entry.instrument!.stepId, source.id);
      expect(entry.sampleIds, [a.id]);
      expect(entry.files, isEmpty);
      expect(entry.note, '另有一张显微图');
      expect(store.current!.deletedSteps.single.id, deleted.id);
      await _back(tester);
      await pressNav(tester, find.text('我的'));
      await _tap(tester, find.text('待归档 1'));
      await _tap(tester, find.text('台阶仪 · 待归档'));
      await _tap(tester, find.text('仅记位置'));
      await _tap(tester, find.text('保存登记'));
      expect(find.text('请填写数据存放位置。'), findsOneWidget);
      await _fill(tester, 'location', '3 号仪器电脑');
      await _tap(tester, find.text('保存登记'));
      final updated = store.current!.steps.last;
      expect(updated.id, entry.id);
      expect(updated.time, entry.time);
      expect(updated.enteredAt, entry.enteredAt);
      expect(updated.instrument!.status, InstrumentStatus.location);
      expect(find.text('暂无待归档数据'), findsOneWidget);
      await _tap(tester, find.text('全部 1'));
      expect(find.text('台阶仪 · 仅记位置'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'A private path is rejected and a stale draft cannot overwrite a newer experiment',
    (tester) async {
      final store = await _open(tester, LabRecord(title: '样品测试', sample: 'A'));
      await pressNav(tester, find.text('我的'));
      expect(find.text('登记'), findsNothing);
      editInstrument(
        tester.element(find.byType(MobileShell)),
        store,
        store.current!,
      );
      await tester.pumpAndSettle();
      await _fill(tester, 'device', '四探针');
      await _fill(tester, 'expectedName', r'C:\user\secret.txt');
      await _tap(tester, find.text('保存登记'));
      expect(find.text('请只填写文件名，不含文件夹路径。'), findsOneWidget);
      await _fill(tester, 'expectedName', 'file.txt');
      await store.save(store.current!.edit(title: '已更新实验'));
      await tester.pumpAndSettle();
      await _tap(tester, find.text('保存登记'));
      expect(store.current!.steps, isEmpty);
      expect(store.current!.title, '已更新实验');
      await _back(tester);
      await pressNav(tester, find.text('项目'));
      await _tap(tester, find.textContaining('条记录未保存'));
      await _tap(tester, find.text('仪器数据登记'));
      expect(find.text('草稿的原记录已变更'), findsOneWidget);
      expect(find.text('继续填写'), findsNothing);
      expect(find.textContaining('file.txt'), findsWidgets);
      await _tap(tester, find.text('放弃草稿'));
      await _tap(tester, find.text('取消'));
      expect(store.drafts.length, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Linked and copied files display their synced names without exposing local paths or an ordinary editor',
    (tester) async {
      final specimen = LabSample(label: 'A01');
      final batch = 'a' * 32;
      LabStep archived(InstrumentStatus status, String name, String batchId) =>
          LabStep(
            title: name + ' · 仪器数据',
            kind: 'instrument',
            sampleIds: [specimen.id],
            instrument: InstrumentInfo(
              device: name,
              status: status,
              batchId: batchId,
              archivedAt: DateTime.now(),
              files: [
                for (final n in ['scan.tif', 'notes.xlsx'])
                  InstrumentFile(name: n, bytes: 101, digest: 'd' * 64),
              ],
            ),
          );
      final store = await _open(
        tester,
        LabRecord(
          title: 'SEM 测试',
          participants: [specimen],
          steps: [
            archived(InstrumentStatus.copied, '台阶仪', 'b' * 32),
            archived(InstrumentStatus.linked, 'SEM', batch),
          ],
        ),
        size: const Size(320, 640),
      );
      store.updateInstrumentBinding(batch, r'C:\local\user-folder');
      await tester.pumpAndSettle();
      await pressNav(tester, find.text('我的'));
      await _tap(tester, find.text('待归档 0'));
      await _tap(tester, find.text('SEM · 已关联 · 2 个文件'));
      expect(find.text('仪器文件清单'), findsOneWidget);
      expect(find.text('notes.xlsx'), findsOneWidget);
      expect(find.textContaining('user-folder'), findsNothing);
      expect(find.text('保存登记'), findsNothing);
      await _back(tester);
      await _tap(tester, find.text('台阶仪 · 已归档 · 2 个文件'));
      expect(find.text('scan.tif'), findsOneWidget);
      expect(store.drafts, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}
