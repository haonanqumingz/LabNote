import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/desktop.dart';
import 'package:labnote/flow.dart';
import 'package:labnote/lab_platform.dart';
import 'package:labnote/mobile.dart';
import 'package:labnote/model.dart';
import 'navigation.dart';

void main() {
  late LabStore store;
  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('labnote-nav-');
    store = await LabStore.open(root);
  });
  tearDown(() async {
    store.dispose();
    await root.delete(recursive: true);
  });
  for (final phone in [false, true]) {
    testWidgets('样品库跨项目找同名片，旧对比从统一入口编辑，手机 $phone', (t) async {
      LabPlatform.debugOverride = phone
          ? LabPlatform.android
          : LabPlatform.windows;
      t.view.physicalSize = phone
          ? const Size(360, 760)
          : const Size(1366, 860);
      t.view.devicePixelRatio = 1;
      addTearDown(() {
        LabPlatform.debugOverride = null;
        t.view.reset();
      });
      final a = LabSample(label: 'S01', location: '一号柜');
      final b = LabSample(label: 'S01', location: '二号柜');
      await FlowWorkspace(store, '甲').addSamples([a]);
      await FlowWorkspace(store, '乙').addSamples([b]);
      await store.save(
        LabRecord(
          title: '实验分组 · 剂量对比',
          project: '甲',
          participants: [
            a,
            b.edit(label: '乙 · S01'),
          ],
          conclusion: '待复测',
        ),
      );
      await t.pumpWidget(
        MaterialApp(
          home: ListenableBuilder(
            listenable: store,
            builder: (_, _) =>
                phone ? MobileShell(store: store) : DesktopShell(store: store),
          ),
        ),
      );
      await t.pumpAndSettle();
      Future<void> section(String name) => pressNav(
        t,
        phone
            ? find.widgetWithText(NavigationDestination, name)
            : find.byTooltip(name),
      );
      expect(find.text('首页'), findsNothing);
      await section('样品库');
      expect(find.text('样品库 · 2 片'), findsOneWidget);
      expect(find.text('S01 · 甲'), findsOneWidget);
      expect(find.text('S01 · 乙'), findsOneWidget);
      await pressNav(t, find.byTooltip('精简列表'));
      await pressNav(t, find.byTooltip('筛选存放位置'));
      await pressNav(t, find.text('二号柜'));
      expect(find.text('S01 · 甲'), findsNothing);
      await pressNav(t, find.text('S01 · 乙'));
      expect(
        phone ? find.byTooltip('乙  /  S01') : find.text('乙  /  S01'),
        findsOneWidget,
      );
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await pressNav(t, find.text('全部项目').first);
      await pressNav(t, find.text('甲').last);
      expect(find.text('S01 · 甲'), findsOneWidget);
      expect(find.text('S01 · 乙'), findsNothing);
      await section('Flow 库');
      expect(find.text('单步工艺模板'), findsNothing);
      expect(find.text('导入内置模板'), findsOneWidget);
      await section('样品对比');
      expect(find.text('已保存的对比'), findsOneWidget);
      await pressNav(t, find.text('甲').first);
      await pressNav(t, find.text('乙').last);
      await pressNav(t, find.text('剂量对比'));
      expect(find.text('待复测'), findsOneWidget);
      await t.enterText(find.byType(TextFormField).last, '复查通过');
      await pressNav(t, find.text('保存对比'));
      final saved = store.records.singleWhere(isComparisonGroup);
      expect(saved.project, '甲');
      expect(saved.participants.map((s) => s.id), [a.id, b.id]);
      expect(saved.conclusion, '复查通过');
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('从新建项目到首页续写、搜索和项目附件，手机 $phone', (t) async {
      LabPlatform.debugOverride = phone
          ? LabPlatform.android
          : LabPlatform.windows;
      t.view.physicalSize = phone
          ? const Size(320, 660)
          : const Size(1280, 820);
      t.view.devicePixelRatio = 1;
      addTearDown(() async {
        LabPlatform.debugOverride = null;
        t.view.reset();
      });
      await t.pumpWidget(
        MaterialApp(
          home: ListenableBuilder(
            listenable: store,
            builder: (_, _) =>
                phone ? MobileShell(store: store) : DesktopShell(store: store),
          ),
        ),
      );
      await t.pumpAndSettle();
      Future<void> press(String label) => pressNav(t, find.text(label));
      Future<void> back() async {
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
      }

      for (final title in ['新建实验', '全部实验', '草稿箱', '旧版与待归属记录']) {
        expect(find.text(title), findsNothing);
      }
      if (phone) {
        expect(find.text('首页'), findsNothing);
        for (final title in ['项目', '样品库', 'Flow 库', '样品对比', '我的']) {
          expect(
            find.widgetWithText(NavigationDestination, title),
            findsOneWidget,
          );
        }
        await press('我的');
        expect(find.text('检查更新'), findsOneWidget);
        expect(find.text('备份与恢复'), findsOneWidget);
        await pressNav(t, find.widgetWithText(NavigationDestination, '项目'));
      } else {
        expect(find.text('检查更新'), findsOneWidget);
      }
      await press('新建项目');
      await t.enterText(find.byType(TextField).first, '器件验证');
      await press('创建项目');
      for (final label in ['样品库', '工艺方案', '项目进度']) {
        expect(find.widgetWithText(Tab, label), findsNothing);
      }
      await press('添加第一批样品');
      await t.enterText(find.byType(TextField).first, 'S01、S02');
      await press('确认添加');
      if (phone) {
        await back();
      } else {
        await pressNav(t, find.byTooltip('项目'));
      }
      expect(find.textContaining('条记录未保存'), findsNothing);
      await press('查看工艺单');
      await press('添加模块');
      await t.enterText(find.byType(TextField).first, '光刻');
      await press('确认添加');
      await press('添加步骤');
      await t.enterText(find.byType(TextField).first, '显影');
      await press('确认添加');
      await press('1.1　显影');
      await t.enterText(find.byKey(const ValueKey('flow-actual')), '复查区域 36');
      await t.pumpAndSettle();
      expect(find.textContaining('已自动保存到本机'), findsOneWidget);
      await back();
      expect(store.drafts.length, 1);
      if (find.text('有 1 条记录未保存').evaluate().isEmpty)
        await t.scrollUntilVisible(
          find.text('有 1 条记录未保存'),
          -240,
          scrollable: find.byType(Scrollable).first,
        );
      await press('有 1 条记录未保存');
      await press('样品记录草稿');
      expect(find.text('复查区域 36'), findsOneWidget);
      await press('完成');
      expect(store.drafts, isEmpty);
      expect(store.records.single.steps.single.fields['实际参数'], '复查区域 36');
      expect(store.records.single.steps.single.sampleIds.length, 1);
      await back();
      await back();
      expect(find.textContaining('条记录未保存'), findsNothing);
      expect(find.text('旧版与待归属记录'), findsNothing);
      await t.enterText(find.byType(TextField), '复查区域 36');
      await t.pumpAndSettle();
      expect(find.text('匹配的样品'), findsOneWidget);
      final w = FlowWorkspace(store, '器件验证');
      for (final s in w.samples) {
        expect(
          find.text(s.label),
          w.route(s.id).events.isEmpty ? findsNothing : findsOneWidget,
        );
      }
      await pressNav(t, find.byTooltip('清空搜索'));
      final project = find.byKey(const ValueKey(('project', '器件验证')));
      await t.scrollUntilVisible(
        project,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await pressNav(t, project);
      await pressNav(t, find.byTooltip('项目记录与附件'));
      expect(find.text('显影'), findsOneWidget);
      if (phone) {
        await back();
        expect(find.text('样品列表 · 2 片'), findsOneWidget);
      }
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
    });
  }
}
