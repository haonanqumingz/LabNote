import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/flow.dart';
import 'package:labnote/flow_detail.dart';
import 'package:labnote/flow_editor.dart';
import 'package:labnote/flow_entry.dart';
import 'package:labnote/flow_library_page.dart';
import 'package:labnote/flow_suggestions.dart';
import 'package:labnote/lab_platform.dart';
import 'package:labnote/model.dart';

import 'navigation.dart';

void main() {
  late LabStore store;
  late Directory dir;
  final sample = LabSample(label: 'S01');
  setUp(() async {
    LabPlatform.debugOverride = LabPlatform.windows;
    dir = await Directory.systemTemp.createTemp('labnote-assist-');
    store = await LabStore.open(dir);
  });
  tearDown(() async {
    LabPlatform.debugOverride = null;
    store.dispose();
    await dir.delete(recursive: true);
  });

  Future<void> seed() async {
    store.saveLibraryItem(
      FlowItem(
        kind: FlowKind.recipe,
        name: '清洗',
        equipment: '设备 C',
        params: const [FlowParam('流量', '30', 'sccm')],
      ),
    );
    await store.save(
      LabRecord(
        title: '旧记录',
        participants: [sample],
        steps: [
          for (final i in [1, 2, 3])
            LabStep(
              title: '工艺',
              kind: 'process',
              enteredAt: DateTime(2025, 1, i),
              fields: {
                '设备': i == 3 ? '设备 B' : '设备 A',
                '实际参数': '不要提示这段内容',
                '异常': '待处理',
                if (i == 3) '功率 (W)': '80' else '转速 (rpm)': '4000',
              },
            ),
          LabStep(title: '随记', fields: {'设备': '未使用的设备'}),
        ],
      ),
    );
  }

  test('联想包含近期高频参数、单位、三项快捷词和配方库，不带出数值或随记', () async {
    await seed();
    final hints = FlowSuggestions(store);
    expect(hints.matches(SuggestionKind.equipment, ''), [
      '设备 A',
      '设备 B',
      '设备 C',
    ]);
    expect(hints.matches(SuggestionKind.parameter, ''), [
      '转速',
      '功率',
      '掩膜版',
      '耗材批次',
      '环境温湿度',
      '流量',
    ]);
    expect(hints.matches(SuggestionKind.unit, ''), ['rpm', 'W', 'sccm']);
    expect(hints.matches(SuggestionKind.unit, 'SCC'), ['sccm']);
    expect(hints.matches(SuggestionKind.parameter, '4000'), isEmpty);
  });

  testWidgets('候选配方只标出设备、数值、单位和缺项差异，顺序不影响判断', (t) async {
    final task = FlowTask(
      name: '匀胶',
      recipes: [
        TaskRecipe(
          name: 'A',
          equipment: '甲',
          params: const [
            FlowParam('时间', '40', 's'),
            FlowParam('转速', '3000', 'rpm'),
            FlowParam('胶', 'AZ'),
            FlowParam('温度', '20', '℃'),
          ],
        ),
        TaskRecipe(
          name: 'B',
          equipment: '乙',
          params: const [
            FlowParam('胶', 'AZ'),
            FlowParam('转速', '4000', 'rpm'),
            FlowParam('时间', '40', 'min'),
          ],
        ),
      ],
    );
    await t.pumpWidget(
      MaterialApp(home: Scaffold(body: RecipeChoices(task, (_) {}))),
    );
    final marked = find.byWidgetPredicate(
      (w) =>
          w is DecoratedBox &&
          w.decoration is BoxDecoration &&
          (w.decoration as BoxDecoration).color == const Color(0xffffecab),
    );
    for (final label in [
      '甲',
      '乙',
      '转速  3000 rpm',
      '转速  4000 rpm',
      '时间  40 min',
      '时间  40 s',
      '温度  未设置',
      '温度  20 ℃',
    ]) {
      expect(
        find.descendant(of: marked, matching: find.text(label)),
        findsOneWidget,
      );
    }
    expect(
      find.descendant(of: marked, matching: find.textContaining('AZ')),
      findsNothing,
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('间隔按实际时序，跨日和超过12小时显示，补救保留，跳过随记计时和其他片', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1250, 1400);
    addTearDown(t.view.reset);
    final other = LabSample(label: 'S02');
    FlowWorkspace w() => FlowWorkspace(store, '光刻');
    await w().addSamples([sample, other]);
    Future<void> add(
      String title,
      int day,
      int hour,
      int minute, {
      String kind = 'process',
      bool repair = false,
      bool another = false,
    }) {
      final id = another ? other.id : sample.id;
      return w().append(id, [
        LabStep(
          kind: kind,
          title: title,
          time: DateTime(2025, 2, day, hour, minute),
          sampleIds: [id],
        ),
      ], repair: repair);
    }

    await add('清洗', 1, 23, 55);
    await add('烘干', 2, 12, 5);
    await add('补记', 2, 0, 5, repair: true);
    await add('排队', 2, 12, 0, kind: 'note');
    await add('计时', 2, 12, 1, kind: 'timer');
    await add('其他片工艺', 2, 12, 2, another: true);
    await add('短间隔', 2, 12, 13);
    await add('次日', 3, 0, 1);
    await add('长间隔', 3, 12, 2);
    final route = w().route(sample.id);
    expect(
      route
          .previousProcess[route.events
              .firstWhere((e) => e.step.title == '烘干')
              .key]
          ?.step
          .title,
      '补记',
    );
    await t.pumpWidget(
      MaterialApp(
        home: FlowDetail(store: store, project: '光刻', sampleId: sample.id),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('距上次工艺记录 10 分钟'), findsOneWidget);
    expect(find.text('距上次工艺记录 12 小时 1 分钟'), findsOneWidget);
    expect(find.text('距上次工艺记录 12 小时'), findsNothing);
    expect(find.text('距上次工艺记录 8 分钟'), findsNothing);
    expect(
      find.byTooltip('距上次工艺记录 8 分钟 · 烘干（2025-02-02 12:05）'),
      findsOneWidget,
    );
    await pressNav(t, find.text('短间隔'));
    expect(find.text('距上次工艺记录 8 分钟 · 烘干（2025-02-02 12:05）'), findsOneWidget);
  });

  testWidgets('临时步骤可点击常用项、设备和单位联想，恢复草稿后保留用户输入', (t) async {
    await seed();
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1200, 1250);
    addTearDown(t.view.reset);
    FlowTask? saved;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => composeFlowEntry(
                context,
                store,
                samples: [sample],
                sampleId: sample.id,
                explore: (task, ids, steps) async {
                  saved = task;
                },
              ),
              child: const Text('开始填写'),
            ),
          ),
        ),
      ),
    );
    Future<void> open() => pressNav(t, find.text('开始填写'));
    Finder field(String name) => find.byKey(ValueKey('flow-$name'));
    await open();
    await t.enterText(field('title'), '匀胶');
    await pressNav(t, field('temp-0-name'));
    await pressNav(t, find.text('掩膜版'));
    await t.enterText(field('temp-0-value'), 'M1');
    await t.enterText(field('equipment'), '设备');
    await t.pumpAndSettle();
    await pressNav(t, find.text('设备 A'));
    await pressNav(t, find.text('添加参数'));
    await t.enterText(field('temp-1-name'), '转');
    await t.pumpAndSettle();
    await pressNav(t, find.text('转速'));
    await t.enterText(field('temp-1-unit'), 'RP');
    await t.pumpAndSettle();
    await pressNav(t, find.text('rpm'));
    await t.enterText(field('temp-1-value'), '3500');
    await pressNav(t, find.text('保留草稿'));
    await open();
    await pressNav(t, find.text('存为待做'));
    expect(saved?.preset, {'设备': '设备 A', '掩膜版': 'M1', '转速 (rpm)': '3500'});
    expect(store.drafts, isEmpty);
  });

  testWidgets('Flow 库编辑配方时能选历史词，手写字段保持原样', (t) async {
    await seed();
    await t.pumpWidget(MaterialApp(home: FlowLibraryPage(store)));
    await pressNav(t, find.text('Recipe'));
    await pressNav(t, find.text('新建 Recipe'));
    Future<void> type(int i, String v) async {
      await t.enterText(find.byType(TextFormField).at(i), v);
      await t.pumpAndSettle();
    }

    await type(0, '新方案');
    await type(1, '设备');
    await pressNav(t, find.text('设备 B'));
    await pressNav(t, find.text('添加参数'));
    await type(3, '时间差');
    await type(4, '5');
    await type(5, 'ms');
    await pressNav(t, find.text('保存 Recipe'));
    final item = store
        .library(FlowKind.recipe)
        .singleWhere((i) => i.name == '新方案');
    expect(item.equipment, '设备 B');
    expect(item.params.single.label, '时间差 (ms)');
  });
}
