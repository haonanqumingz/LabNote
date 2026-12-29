import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/mobile.dart';
import 'package:labnote/model.dart';
import 'package:labnote/timer_record.dart';

import 'navigation.dart';

void main() {
  late LabStore store;
  late Directory dir;
  late LabRecord r;
  String key() => 'timer.' + r.id;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('labnote-timer-');
    store = await LabStore.open(dir);
    r = LabRecord(title: '检测', sample: 'A-01');
    await store.save(r);
  });
  tearDown(() async {
    store.dispose();
    await dir.delete(recursive: true);
  });

  Future<void> mount(WidgetTester t) async {
    t.view.physicalSize = const Size(320, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      MaterialApp(
        home: ListenableBuilder(
          listenable: store,
          builder: (_, _) => MobileShell(store: store),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, String text) async {
    final f = find.text(text);
    await t.ensureVisible(f);
    await t.tap(f);
    await t.pumpAndSettle();
  }

  Future<void> reopen(WidgetTester t) async {
    await t.pumpWidget(const SizedBox.shrink());
    store.dispose();
    store = (await t.runAsync(() => LabStore.open(dir)))!;
    await mount(t);
    await openCurrent(t);
  }

  testWidgets(
    'Running timer persists before any explicit save and no restart auto-commits it',
    (t) async {
      await mount(t);
      await openCurrent(t);
      expect(find.text('计时'), findsNothing);
      // Simulate a timer already started in a previous version.
      final sessions = TimerSessions();
      sessions.open(t.element(find.byType(MobileShell)), store, store.current!);
      await t.pumpAndSettle();
      await tap(t, '开始');
      expect(store.readDraft(key()), isNotNull);
      await reopen(t);
      expect(store.current!.steps, isEmpty);
      await tap(t, '待核对');
      expect(find.text('计时中断，请核对时长'), findsOneWidget);
      expect(find.text('记入实验'), findsNothing);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  String seed({bool running = false, int secondsAgo = 60}) {
    final raw = jsonEncode({
      'step': LabStep(title: '计时记录').id,
      'title': '检测 · A-01',
      'us': const Duration(seconds: 11).inMicroseconds,
      'at': DateTime.now()
          .toUtc()
          .subtract(Duration(seconds: secondsAgo))
          .toIso8601String(),
      'running': running,
      'estimated': false,
    });
    store.writeDraft(key(), raw);
    return raw;
  }

  testWidgets(
    'A confirmed estimate pauses first and is never committed twice',
    (t) async {
      seed(running: true);
      await mount(t);
      await openCurrent(t);
      await tap(t, '待核对');
      await tap(t, '采用估算');
      final paused = store.readDraft(key())!;
      final data = jsonDecode(paused);
      expect(data['running'], isFalse);
      expect(data['estimated'], isTrue);
      expect(data['us'], greaterThanOrEqualTo(71000000));
      expect(store.current!.steps, isEmpty);
      await tap(t, '记入实验');
      expect(store.readDraft(key()), isNull);
      final step = store.current!.steps.single;
      expect(step.kind, 'timer');
      expect(step.note, contains('估算'));
      expect(step.id, data['step']);

      // Simulate process death after the step committed, before draft cleanup.
      store.writeDraft(key(), paused);
      await reopen(t);
      await tap(t, '已暂停');
      expect(store.readDraft(key()), isNull);
      expect(store.current!.steps.single.id, step.id);
    },
  );

  testWidgets(
    'Paused segments survive restarts and a selection change never moves them',
    (t) async {
      seed();
      final other = LabRecord(title: '对照', sample: 'B');
      await store.save(other);
      store.select(r.id);
      await mount(t);
      await openCurrent(t);
      await tap(t, '已暂停');
      expect(find.text('00:00:11'), findsOneWidget);
      await tap(t, '继续');
      expect(jsonDecode(store.readDraft(key())!)['running'], isTrue);
      await tap(t, '暂停');
      final paused = store.readDraft(key())!;
      expect(jsonDecode(paused)['running'], isFalse);
      expect(jsonDecode(paused)['us'], greaterThanOrEqualTo(11000000));
      await reopen(t);
      await tap(t, '已暂停');
      store.select(other.id);
      await t.pumpAndSettle();
      await tap(t, '记入实验');
      expect(find.textContaining('当前实验已切换'), findsOneWidget);
      expect(store.current!.steps, isEmpty);
      expect(store.readDraft('timer.' + other.id), isNull);
      expect(store.readDraft(key()), paused);
    },
  );

  testWidgets('A reversed device clock cannot reduce elapsed time', (t) async {
    seed(running: true, secondsAgo: -3600);
    await mount(t);
    await openCurrent(t);
    await tap(t, '待核对');
    expect(
      t
          .widget<FilledButton>(find.widgetWithText(FilledButton, '采用估算'))
          .onPressed,
      isNull,
    );
    await tap(t, '仅保留此前累计');
    await tap(t, '记入实验');
    expect(store.current!.steps.single.fields['时长'], '00:00:11');
    expect(store.current!.steps.single.note, isEmpty);
  });

  testWidgets(
    'Purging the experiment preserves a read-only draft until confirmed discard',
    (t) async {
      final raw = seed();
      await store.setDeleted(r, true);
      await store.emptyTrash(store.dataVersion);
      await store.save(LabRecord(title: '其他实验', sample: 'B'));
      expect(store.readDraft(key()), raw);
      await mount(t);
      final context = t.element(find.byType(MobileShell));
      final closed = openTimerDraft(context, store, key());
      await t.pumpAndSettle();
      final message = t
          .widget<SelectableText>(find.byType(SelectableText))
          .data!;
      expect(message, contains('A-01'));
      expect(message, contains('00:00:11'));
      expect(message, contains('原实验已删除'));
      expect(find.text('记入实验'), findsNothing);
      await tap(t, '放弃计时');
      await tap(t, '取消');
      expect(store.readDraft(key()), raw);
      await tap(t, '放弃计时');
      await tap(t, '确认放弃');
      await closed;
      expect(store.readDraft(key()), isNull);
      expect(store.current!.steps, isEmpty);
    },
  );

  testWidgets(
    'Invalid data stays available to copy and stale dialogs cannot erase a new draft',
    (t) async {
      store.writeDraft(key(), '{bad');
      await mount(t);
      await openCurrent(t);
      await tap(t, '待核对');
      expect(
        t.widget<SelectableText>(find.byType(SelectableText)).data!,
        contains('{bad'),
      );
      final replacement = seed();
      await tap(t, '放弃计时');
      await tap(t, '确认放弃');
      expect(store.readDraft(key()), replacement);
      expect(store.current!.steps, isEmpty);
    },
  );
}
