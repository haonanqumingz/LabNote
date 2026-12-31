import 'navigation.dart';
import 'dart:async';
import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/desktop.dart';
import 'package:labnote/flow.dart';
import 'package:labnote/flow_detail.dart';
import 'package:labnote/instrument_io.dart';
import 'package:labnote/lab_platform.dart';
import 'package:labnote/instrument_archive.dart';
import 'package:labnote/instrument_desktop.dart';
import 'package:labnote/model.dart';
import 'package:path/path.dart' as p;

class _Picker extends FileSelectorPlatform {
  List<XFile> files = [];
  String? folder;

  @override
  Future<List<XFile>> openFiles({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async => files;

  @override
  Future<String?> getDirectoryPathWithOptions(
    FileDialogOptions options,
  ) async => folder;
}

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.ensureVisible(target);
  await tester.pump();
  await tester.tap(target);
  await tester.pump();
}

Future<void> _waitFor(WidgetTester tester, String message) async {
  final target = find.textContaining(message);
  for (var i = 0; i < 150; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 50));
    if (target.evaluate().isNotEmpty) break;
  }
  expect(target, findsWidgets);
  await tester.pumpAndSettle();
}

void main() {
  late Directory root, target, source;
  late LabStore store;
  late _Picker picker;
  late FileSelectorPlatform previous;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('labnote-desktop-import-');
    store = await LabStore.open(Directory(p.join(root.path, 'store')));
    source = await Directory(p.join(root.path, '仪器导出')).create();
    target = await Directory(p.join(root.path, '原件')).create();
    previous = FileSelectorPlatform.instance;
    picker = _Picker();
    FileSelectorPlatform.instance = picker;
    for (final name in ['01.csv', '02.csv']) {
      final file = await File(p.join(source.path, name)).writeAsString('A,2');
      picker.files.add(XFile(file.path));
    }
  });

  tearDown(() async {
    FileSelectorPlatform.instance = previous;
    store.dispose();
    await root.delete(recursive: true);
  });

  testWidgets('步骤中选择文件并拖入文件夹，共同工艺按样品隔离，返工仍能找回原件', (t) async {
    final old = LabPlatform.debugOverride;
    LabPlatform.debugOverride = LabPlatform.windows;
    t.view.physicalSize = const Size(1160, 790);
    t.view.devicePixelRatio = 1;
    const drops = MethodChannel('org.labnote/step-files');
    final messenger = t.binding.defaultBinaryMessenger;
    bool accepting = false;
    messenger.setMockMethodCallHandler(drops, (call) async {
      accepting = call.arguments as bool;
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(drops, null);
      LabPlatform.debugOverride = old;
      t.view.reset();
    });
    final a = LabSample(label: 'S01'), b = LabSample(label: 'S02');
    final task = FlowTask(name: '结果检查');
    FlowWorkspace w() => FlowWorkspace(store, '测试项目');
    await w().create('');
    await w().addSamples(
      [a, b],
      plan: FlowPlan(
        name: '工艺',
        stages: [
          FlowStage(name: '检测', tasks: [task]),
        ],
      ),
    );
    final step = LabStep(
      title: task.name,
      kind: 'process',
      sampleIds: [a.id, b.id],
    );
    await w().append(a.id, [step], task: task);
    await t.pumpWidget(
      MaterialApp(
        home: FlowDetail(store: store, project: '测试项目', sampleId: a.id),
      ),
    );
    await t.pumpAndSettle();
    await pressNav(t, find.byKey(ValueKey(('record-task', task.id))));
    await pressNav(t, find.text('记录详情与附件'));
    expect(accepting, isTrue);
    expect(find.text('关联文件夹'), findsOneWidget);
    picker.files.removeLast();
    await _tap(t, '添加文件');
    await _waitFor(t, '确认关联文件');
    expect(find.textContaining('S01  /  结果检查'), findsOneWidget);
    await _tap(t, '原位关联');
    await _waitFor(t, '关联 1 个文件');
    final linked = w().book!.steps.last;
    expect(linked.sampleIds, [a.id]);
    expect(linked.instrument!.stepId, step.id);
    expect(linked.instrument!.status, InstrumentStatus.linked);
    final scan = localInstrumentScan(store, linked.instrument!)!;
    await t.runAsync(() async {
      expect(
        await verifiedOriginalPath(scan, scan.files.single),
        picker.files.first.path,
      );
      expect(await verifiedOriginalPath(scan, null), source.path);
    });
    picker.folder = source.path;
    await _tap(t, '关联文件夹');
    await _waitFor(t, '确认关联文件');
    await pressNav(t, find.text('取消'));
    expect(w().book!.steps.length, 2);
    unawaited(
      messenger.handlePlatformMessage(
        drops.name,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('drop', [source.path]),
        ),
        (_) {},
      ),
    );
    await _waitFor(t, '确认关联文件');
    await _tap(t, '原位关联');
    await _waitFor(t, '仪器导出 · 2 个文件');
    final r = w().route(a.id);
    expect(r.doneCount, 1);
    expect(r.fileCounts.values.single, 3);
    expect(w().route(b.id).fileCounts, isEmpty);
    expect(w().book!.toJson().toString(), isNot(contains(source.path)));
    await pressNav(t, find.byTooltip('记录操作'));
    await pressNav(t, find.text('再做一次'));
    await pressNav(t, find.text('确认返工'));
    expect(accepting, isFalse);
    expect(w().route(a.id).doneCount, 0);
    expect(w().route(b.id).doneCount, 1);
    final next = LabStep(title: task.name, kind: 'process', sampleIds: [a.id]);
    await w().append(a.id, [next], task: task);
    await t.pumpAndSettle();
    await pressNav(t, find.byKey(ValueKey(('record-task', task.id))));
    await pressNav(t, find.text('记录详情与附件'));
    expect(find.text('01.csv'), findsNothing);
    await pressNav(t, find.text('关闭'));
    await pressNav(t, find.textContaining('结果检查 · 异常 · 第 1 轮返工前'));
    expect(find.text('01.csv'), findsOneWidget);
    await t.runAsync(() async {
      await File(picker.files.first.path).writeAsString('changed');
      await expectLater(
        verifiedOriginalPath(scan, scan.files.single),
        throwsFormatException,
      );
      final phone = await LabStore.open(Directory(p.join(root.path, 'phone')));
      try {
        await phone.mergeSnapshot(await store.snapshot());
        expect(
          FlowWorkspace(phone, '测试项目').route(a.id).fileCounts.values.single,
          3,
        );
        expect(phone.instrumentBinding(linked.instrument!.batchId!), isNull);
      } finally {
        phone.dispose();
      }
    });
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'Desktop copies a reviewed subset into the pending entry and verifies it',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1320, 920);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final record = LabRecord(
        title: '样品测试',
        sample: 'A01',
        otherSamples: ['A02'],
      );
      final ids = [record.participants.first.id];
      final before = LabStep(title: '测厚', sampleIds: ids);
      final pending = LabStep(
        kind: 'instrument',
        title: '登记原件',
        sampleIds: ids,
        instrument: InstrumentInfo(
          device: '台阶仪',
          stepId: before.id,
          expectedName: '01.csv',
        ),
      );
      await store.save(record.edit(steps: [before, pending]));
      await tester.pumpWidget(MaterialApp(home: DesktopShell(store: store)));
      await openSettings(tester);
      expect(find.text('数据归档'), findsOneWidget);
      await openCurrent(tester);
      expect(find.text('仪器数据'), findsOneWidget);
      await _tap(tester, '补充原件');
      await tester.pumpAndSettle();
      picker.folder = target.path;
      await _tap(tester, '更改位置');
      await _waitFor(tester, '后续复制将使用新位置');
      expect(instrumentRoot(store)!.path, target.path);
      final version = store.dataVersion;
      await _tap(tester, '选择文件');
      await _waitFor(tester, '核对复制归档');
      expect(find.textContaining('个文件内容重复'), findsOneWidget);
      expect(find.widgetWithText(FilterChip, 'A01'), findsOneWidget);
      expect(find.widgetWithText(FilterChip, 'A02'), findsNothing);
      await _tap(tester, '02.csv');
      await tester.pumpAndSettle();
      expect(find.textContaining('个文件内容重复'), findsNothing);
      await _tap(tester, '复制归档');
      await tester.pumpAndSettle();
      await _tap(tester, '返回核对');
      await tester.pumpAndSettle();
      expect(store.dataVersion, version);
      expect(target.listSync(), isEmpty);
      await _tap(tester, '复制归档');
      await tester.pumpAndSettle();
      await _tap(tester, '确认复制');
      await _waitFor(tester, '已复制并校验 1 个文件');
      final saved = store.current!.steps.singleWhere(
        (s) => s.instrument != null,
      );
      expect(saved.id, pending.id);
      expect(saved.sampleIds, ids);
      expect(saved.instrument!.stepId, before.id);
      expect(saved.instrument!.status, InstrumentStatus.copied);
      expect(saved.instrument!.files.single.name, '01.csv');
      expect(
        target
            .listSync(recursive: true)
            .whereType<File>()
            .single
            .readAsStringSync(),
        'A,2',
      );
      expect(source.listSync().length, 2);
      await _tap(tester, '核对原件');
      await _waitFor(tester, '文件完整，内容与登记一致');
      expect(find.text('打开所在文件夹'), findsOneWidget);
    },
  );

  testWidgets(
    'Small window links existing files after explicit duplicate consent',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(380, 640);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final record = LabRecord(title: '测试', sample: 'S1');
      await store.save(record);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () =>
                    openInstrumentDesktop(context, store, record: record),
                child: const Text('归档入口'),
              ),
            ),
          ),
        ),
      );
      await _tap(tester, '归档入口');
      await tester.pumpAndSettle();
      picker.folder = source.path;
      await _tap(tester, '关联已有文件夹');
      await _waitFor(tester, '核对原位关联');
      await tester.enterText(find.byType(TextField), '四探针');
      await _tap(tester, 'S1');
      await tester.pumpAndSettle();
      await _tap(tester, '原位关联');
      await tester.pumpAndSettle();
      expect(find.text('仍然继续'), findsOneWidget);
      expect(store.current!.steps, isEmpty);
      await _tap(tester, '仍然继续');
      await _waitFor(tester, '已关联 2 个文件');
      final saved = store.current!.steps.single;
      expect(saved.sampleIds, [record.participants.first.id]);
      expect(saved.instrument!.status, InstrumentStatus.linked);
      expect(
        localInstrumentScan(store, saved.instrument!)!.folder.path,
        source.path,
      );
      expect(source.listSync().length, 2);
      expect(target.listSync(), isEmpty);
      await _tap(tester, '关联已有文件夹');
      await _waitFor(tester, '核对原位关联');
      expect(find.textContaining('库内已有'), findsNWidgets(2));
      expect(find.textContaining('2 个文件已在库中登记'), findsOneWidget);
    },
  );

  testWidgets(
    'Main entry applies a recommendation only on request and keeps the inferred sample',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1320, 920);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      const name = 'A01-SEM.csv';
      final file = File(p.join(source.path, name))..writeAsStringSync('A,1');
      picker.files = [XFile(file.path)];
      store.selectRawDirectory(target);
      final pending = LabStep(
        kind: 'instrument',
        title: '登记原件',
        sampleIds: [],
        instrument: InstrumentInfo(device: '扫描电镜', expectedName: name),
      );
      final match = LabRecord(
        title: '扫描图像',
        sample: 'A01',
        otherSamples: ['A02'],
        steps: [pending],
      );
      await store.save(match);
      await store.save(LabRecord(title: '另一实验', sample: 'B01'));
      await tester.pumpWidget(MaterialApp(home: DesktopShell(store: store)));
      await openSettings(tester);
      await _tap(tester, '数据归档');
      await tester.pumpAndSettle();
      await _tap(tester, '选择文件');
      await _waitFor(tester, '核对复制归档');
      expect(find.byType(FilterChip), findsNothing);
      final suggestion = find.textContaining('登记文件名一致');
      await tester.ensureVisible(suggestion);
      await tester.tap(suggestion);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilterChip>(find.widgetWithText(FilterChip, 'A01'))
            .selected,
        isTrue,
      );
      expect(
        tester
            .widget<FilterChip>(find.widgetWithText(FilterChip, 'A02'))
            .selected,
        isFalse,
      );
      await _tap(tester, '复制归档');
      await tester.pumpAndSettle();
      await _tap(tester, '确认复制');
      await _waitFor(tester, '已复制并校验 1 个文件');
      final updated = store.records.singleWhere((r) => r.id == match.id);
      expect(updated.steps.single.id, pending.id);
      expect(updated.steps.single.sampleIds, [match.participants.first.id]);
      expect(store.records.singleWhere((r) => r.id != match.id).steps, isEmpty);
    },
  );
}
