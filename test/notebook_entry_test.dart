import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/desktop.dart';
import 'package:labnote/mobile.dart';
import 'package:labnote/model.dart';
import 'package:labnote/sample_picker.dart';

void main() {
  late Directory root;
  late LabStore store;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('labnote-writing-');
    store = await LabStore.open(root);
  });
  tearDown(() async {
    store.dispose();
    await root.delete(recursive: true);
  });

  Future<void> mount(WidgetTester t, {bool mobile = false}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = mobile ? const Size(390, 844) : const Size(1264, 900);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      MaterialApp(
        home: ListenableBuilder(
          listenable: store,
          builder: (_, _) =>
              mobile ? MobileShell(store: store) : DesktopShell(store: store),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  }

  Future<void> type(WidgetTester t, String label, String text) async {
    final f = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == label,
    );
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.enterText(f, text);
    await t.pumpAndSettle();
  }

  void expectNotebook() {
    for (final name in ['开始实验', '继续实验', '结束实验', '进行中', '已完成']) {
      expect(find.text(name), findsNothing);
    }
  }

  testWidgets(
    'Quick note saves a new notebook entry once without another dialog',
    (t) async {
      await mount(t, mobile: true);
      await tap(t, find.text('随记'));
      expectNotebook();
      await type(t, '实验名称 *', '清洗');
      await type(t, '样品编号 *', 'S02');
      await type(t, '第一条记录（选填）', '表面有少量残留');
      await tap(t, find.text('保存记录'));
      final r = store.records.single;
      expect(r.steps.single.sampleIds, [r.participants.single.id]);
      expect(r.steps.single.time, r.created);
      expect(r.steps.single.note, '表面有少量残留');
      expect(find.text('现场观察'), findsNothing);
      expect(store.drafts, isEmpty);
      expectNotebook();
    },
  );

  testWidgets(
    'Cancel multi-sample assignment, recover the draft and save one scoped note',
    (t) async {
      await mount(t);
      await tap(t, find.byTooltip('新建实验'));
      await type(t, '实验名称 *', '检查');
      await type(t, '样品编号 *', 'S01');
      await type(t, '第一条记录（选填）', '复查');
      await tap(t, find.text('更多样品与批次'));
      await type(t, '其他样品编号', 'S02');
      await tap(t, find.text('保存记录'));
      await tap(t, find.text('取消'));
      expect(store.records, isEmpty);
      await tap(t, find.byTooltip('取消'));
      await tap(t, find.byTooltip('新建实验'));
      await tap(t, find.text('继续填写'));
      await tap(t, find.text('保存记录'));
      await tap(t, find.widgetWithText(FilterChip, 'S02'));
      await tap(t, find.text('确认归属'));
      final r = store.records.single;
      expect(r.steps.single.sampleIds, [r.participants.last.id]);
      expect(r.steps.single.note, '复查');
      expect(store.drafts, isEmpty);
      expectNotebook();
    },
  );

  for (final mobile in [true, false]) {
    testWidgets(
      'An older completed entry accepts notes and measurements on mobile=$mobile',
      (t) async {
        final record = LabRecord(
          title: '已有笔记',
          sample: 'S02',
          done: true,
          steps: [LabStep(title: '初步检查')],
        );
        await store.save(record);
        await mount(t, mobile: mobile);
        if (mobile) {
          expectNotebook();
          await tap(t, find.text('继续记录'));
          await tap(t, find.byTooltip('实验操作'));
          expectNotebook();
          await t.binding.handlePopRoute();
          await t.pumpAndSettle();
        }
        expectNotebook();
        expect(find.text(mobile ? '实测' : '逐片实测'), findsOneWidget);
        expect(store.current!.revision, record.revision);
        await tap(t, find.text(mobile ? '记一步' : '添加记录'));
        await type(t, '现场观察', '继续复查');
        await tap(t, find.text('保存记录'));
        final saved = store.records.single;
        expect(saved.id, record.id);
        expect(saved.created, record.created);
        expect(saved.steps.last.note, '继续复查');
        expect(saved.steps.first.title, '初步检查');
        expect(store.historyFor(record.id).first.done, isTrue);
        expectNotebook();
      },
    );
  }

  testWidgets(
    'Sample note uses the chosen experiment and skips selection with one match',
    (t) async {
      final a = LabSample(label: 'S01'), b = LabSample(label: 'S02');
      final first = LabRecord(
        title: '初检',
        project: 'A',
        participants: [b],
        done: true,
      );
      final second = LabRecord(title: '复检', project: 'A', participants: [a, b]);
      await store.save(first);
      await store.save(second);
      await mount(t);
      await tap(t, find.byTooltip('样品库'));
      await tap(t, find.text('S02'));
      await tap(t, find.text('添加记录'));
      expect(find.text('为 S02 选择实验'), findsOneWidget);
      await tap(
        t,
        find.descendant(
          of: find.byType(SimpleDialog),
          matching: find.text('初检'),
        ),
      );
      expect(
        t.widget<SampleScopePicker>(find.byType(SampleScopePicker)).selected,
        [b.id],
      );
      expect(store.current!.id, second.id);
      await type(t, '现场观察', '记录到初检');
      await tap(t, find.text('保存记录'));
      expect(store.current!.id, first.id);
      expect(store.current!.steps.single.sampleIds, [b.id]);
      expect(
        store.records.singleWhere((r) => r.id == second.id).steps,
        isEmpty,
      );
      await tap(t, find.text('返回样品库'));
      await tap(t, find.text('S01'));
      await tap(t, find.text('添加记录'));
      expect(find.byType(SimpleDialog), findsNothing);
      expect(
        t.widget<SampleScopePicker>(find.byType(SampleScopePicker)).selected,
        [a.id],
      );
      await type(t, '现场观察', '另一个样品');
      await tap(t, find.text('保存记录'));
      expect(store.current!.id, second.id);
      expect(store.current!.steps.single.sampleIds, [a.id]);
      expectNotebook();
    },
  );
}
