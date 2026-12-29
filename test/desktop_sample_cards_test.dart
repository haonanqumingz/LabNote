import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/desktop.dart';
import 'package:labnote/model.dart';
import 'package:labnote/sample_lineage.dart';
import 'package:labnote/sample_picker.dart';

import 'navigation.dart';

void main() {
  late Directory root;
  late LabStore store;
  late LabSample first, second, namesake;
  late String sharedFile, firstFile, secondFile, pendingFile;

  Future<String> audio(String name) async {
    final file = await File('${root.path}/$name.m4a').writeAsString(name);
    return store.importFile(file);
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('labnote-desktop-cards-');
    store = await LabStore.open(root);
    first = LabSample(label: 'S01', batch: 'A');
    second = LabSample(label: 'S02', batch: 'A');
    namesake = LabSample(label: 'S01', batch: 'B');
    sharedFile = await audio('shared');
    firstFile = await audio('first');
    secondFile = await audio('second');
    pendingFile = await audio('pending');

    await store.save(
      LabRecord(title: '另一批次', project: '薄膜工艺', participants: [namesake]),
    );
    await store.save(
      LabRecord(
        title: '跨项目复测',
        project: '材料分析',
        participants: [first],
        steps: [LabStep(title: '外项目观察', time: DateTime(2026, 8, 3))],
      ),
    );
    await store.save(
      LabRecord(
        title: '前道检查',
        project: '薄膜工艺',
        participants: [first, second],
        steps: [
          LabStep(
            title: '薄膜检查',
            time: DateTime(2026, 8, 2),
            sampleIds: [first.id],
          ),
          LabStep(title: '表面检查', sampleIds: [second.id]),
        ],
      ),
    );
    await store.save(
      LabRecord(
        title: '图形转移',
        project: '薄膜工艺',
        participants: [first, second],
        steps: [
          LabStep(
            title: '共同清洗',
            time: DateTime(2026, 8, 1, 9),
            sampleIds: [first.id, second.id],
            files: [sharedFile],
          ),
          LabStep(
            title: '曝光',
            time: DateTime(2026, 8, 1, 10),
            sampleIds: [first.id],
            files: [firstFile],
          ),
          LabStep(
            title: '刻蚀',
            time: DateTime(2026, 8, 1, 11),
            sampleIds: [second.id],
            files: [secondFile],
          ),
          LabStep(title: '旧记录', sampleIds: [], files: [pendingFile]),
          LabStep(
            title: '已删除的步骤',
            sampleIds: [first.id],
            files: [firstFile],
            deletedAt: DateTime.now(),
          ),
        ],
      ),
    );
  });

  tearDown(() async {
    store.dispose();
    await root.delete(recursive: true);
  });

  Finder card(LabSample sample) =>
      find.byKey(ValueKey('sample-card-${sample.id}'));
  Finder allSamples() => find.byKey(const ValueKey('all-samples'));

  void expectLatest(LabSample sample, String title) {
    expect(
      find.descendant(of: card(sample), matching: find.textContaining(title)),
      findsOneWidget,
    );
  }

  Future<void> mount(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 1260);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: ListenableBuilder(
          listenable: store,
          builder: (_, _) => DesktopShell(store: store),
        ),
      ),
    );
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  void expectTimeline({LabSample? selected}) {
    expect(find.text('共同清洗'), findsOneWidget);
    expect(find.text('曝光'), selected == second ? findsNothing : findsOneWidget);
    expect(find.text('刻蚀'), selected == first ? findsNothing : findsOneWidget);
    expect(find.text('旧记录'), selected == null ? findsOneWidget : findsNothing);
    expect(find.text('已删除的步骤'), findsNothing);
    expect(find.text(selected == null ? '附件 4' : '附件 2'), findsOneWidget);
  }

  testWidgets('Sample cards filter the timeline and attachments together', (
    tester,
  ) async {
    await mount(tester);
    await openCurrent(tester);
    expectTimeline();
    expect(card(namesake), findsNothing);
    expectLatest(first, '曝光');
    expectLatest(second, '刻蚀');
    await tap(tester, card(first));
    expectTimeline(selected: first);
    await tap(tester, find.text('附件 2'));
    expect(find.byTooltip(sharedFile), findsOneWidget);
    expect(find.byTooltip(firstFile), findsOneWidget);
    expect(find.byTooltip(secondFile), findsNothing);
    expect(find.byTooltip(pendingFile), findsNothing);
    await tap(tester, find.text('实验记录'));
    expectTimeline(selected: first);
    await tap(tester, card(second));
    expectTimeline(selected: second);
    await tap(tester, allSamples());
    expectTimeline();
  });

  testWidgets('Project cards use both sample identity and project', (
    tester,
  ) async {
    await mount(tester);
    await browseHistory(tester, project: '薄膜工艺');
    expect(find.byType(SampleExperiment), findsNothing);
    expect(find.textContaining('薄膜检查'), findsNothing);
    expect(find.textContaining('曝光'), findsNothing);
    expect(find.text('图形转移'), findsNothing);
    expect(find.text('按时间'), findsNothing);
    expect(find.text('设置封面'), findsNWidgets(3));
    expect(card(second), findsOneWidget);
    expect(card(namesake), findsOneWidget);
    await tap(tester, card(first));
    final history = tester.widgetList<SampleExperiment>(
      find.byType(SampleExperiment),
    );
    expect(
      history.map((item) => item.record.title),
      unorderedEquals(['前道检查', '图形转移']),
    );
    expect(history.map((item) => item.sampleId), everyElement(first.id));
    expect(find.text('共同清洗'), findsOneWidget);
    expect(find.text('曝光'), findsOneWidget);
    expect(find.text('刻蚀'), findsNothing);
    expect(find.text('旧记录'), findsNothing);
    expect(find.text('已删除的步骤'), findsNothing);
    await tap(tester, find.text('图形转移'));
    expectTimeline(selected: first);

    // An unrelated navigation must reset the filter even for the same chips.
    await openLegacy(tester);
    await tap(tester, find.text('前道检查'));
    expect(find.text('薄膜检查'), findsOneWidget);
    expect(find.text('表面检查'), findsOneWidget);
  });

  testWidgets('Global sample history still opens the complete experiment', (
    tester,
  ) async {
    await mount(tester);
    await browseHistory(tester);
    await tap(tester, find.byTooltip('切换项目'));
    await tap(tester, find.widgetWithText(CheckedPopupMenuItem<int>, '全部项目'));
    await tap(
      tester,
      find.descendant(
        of: find.byKey(ValueKey(first.id)),
        matching: find.text(first.label),
      ),
    );
    expect(find.text('跨项目复测'), findsOneWidget);
    expect(find.text('另一批次'), findsNothing);
    await tap(tester, find.text('图形转移'));
    expectTimeline();
  });

  testWidgets('A selected sample owns the next note and measurement', (
    tester,
  ) async {
    await store.save(LabRecord(title: '多片', participants: [first, second]));
    await mount(tester);
    await openCurrent(tester);
    await tap(tester, card(second));
    expect(find.text('S02 还没有实验记录。'), findsOneWidget);
    expect(find.text('结束实验'), findsNothing);
    await tap(tester, find.text('为 S02 添加记录'));
    List<String> scope() => tester
        .widget<SampleScopePicker>(find.byType(SampleScopePicker))
        .selected;
    expect(scope(), [second.id]);
    await tester.enterText(
      find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == '现场观察',
      ),
      '只属于 S02',
    );
    await tester.pumpAndSettle();
    await tap(tester, find.text('保存记录'));
    expect(store.current!.steps.single.sampleIds, [second.id]);
    expect(find.text('只属于 S02'), findsOneWidget);
    await tap(tester, card(first));
    expect(find.text('只属于 S02'), findsNothing);
    await tap(tester, find.text('逐片实测'));
    expect(scope(), [first.id]);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap(tester, allSamples());
    await tap(tester, find.text('逐片实测'));
    expect(scope(), isEmpty);
  });

  testWidgets(
    'Expanded cards keep the chosen sample visible in a narrow window',
    (tester) async {
      final chips = List.generate(8, (i) => LabSample(label: '长样品名-0000$i'));
      final record = LabRecord(title: '窄窗口', participants: chips);
      await store.save(record);
      await mount(tester);
      await openCurrent(tester);
      tester.view.physicalSize = const Size(365, 760);
      await tester.pumpAndSettle();
      await tap(tester, find.text('展开全部'));
      await tap(tester, card(chips.last));
      expect(card(chips.last), findsOneWidget);
      expect(find.text('为 长样品名-00007 添加记录'), findsOneWidget);
      await store.save(record.edit(participants: [chips.last]));
      await tester.pumpAndSettle();
      expect(find.text('结束实验'), findsNothing);
      expect(find.text('添加记录'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Project pending link opens the original for attribution', (
    tester,
  ) async {
    await mount(tester);
    await openCurrent(tester);
    await tap(tester, card(first));
    await tap(tester, find.text('查看本项目履历'));
    await tap(tester, find.text('另有 1 条归属待确认，未计入本片'));
    expectTimeline();
    expect(find.byTooltip('更正样品归属：旧记录'), findsOneWidget);
  });
}
