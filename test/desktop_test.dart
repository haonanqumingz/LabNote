import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/desktop.dart';
import 'package:labnote/model.dart';

import 'navigation.dart';

void main() {
  late Directory sandbox;
  late LabStore store;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('labnote-ui-');
    store = await LabStore.open(
      Directory('${sandbox.path}/data'),
      archiveDir: Directory('${sandbox.path}/archive'),
    );
  });

  tearDown(() async {
    store.dispose();
    await sandbox.delete(recursive: true);
  });

  Future<void> mount(WidgetTester tester, Size size, {bool dark = false}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: dark ? ThemeData.dark() : ThemeData.light(),
        home: ListenableBuilder(
          listenable: store,
          builder: (context, child) => DesktopShell(store: store),
        ),
      ),
    );
  }

  testWidgets('First use offers local creation and device sync without demo data', (tester) async {
    await mount(tester, const Size(1070, 780));
    expect(find.text('从第一个项目开始'), findsOneWidget);
    expect(find.text('新建项目'), findsWidgets);
    expect(find.text('新建实验'), findsNothing);
    expect(find.text('设备同步'), findsNothing);
    await pressNav(tester, find.byTooltip('设置'));
    expect(find.text('设备同步'), findsOneWidget);
    expect(find.text('本地归档'), findsNothing);
    expect(store.records, isEmpty);
  });

  testWidgets('数据管理收进设置，保留旧版和当前记录的本地归档入口', (t) async {
    await store.save(LabRecord(title: '复检', sample: 'S01', project: '光刻'));
    await mount(t, const Size(1280, 850));
    const labels = ['数据管理', '数据归档', '本地归档', '设备同步', '回收站', '备份与恢复', '旧版与待归属记录'];
    for (final label in labels) {
      expect(find.text(label), findsNothing);
    }
    await pressNav(t, find.byTooltip('设置'));
    for (final label in labels) {
      expect(find.text(label), findsOneWidget);
    }
    await t.tap(find.text('本地归档'));
    // Allow the archive preview to read the actual Markdown file on disk.
    final preview = find.textContaining('# 复检');
    for (var i = 0; i < 100 && preview.evaluate().isEmpty; i++) {
      await t.pump(const Duration(milliseconds: 20));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    }
    expect(preview, findsOneWidget);
    expect(find.text('在资源管理器中打开'), findsOneWidget);
    expect(store.current!.title, '复检');
    expect(t.takeException(), isNull);
  });

  testWidgets('Samples and projects open the selected local experiment', (tester) async {
    await tester.runAsync(() async {
      await store.save(LabRecord(title: '金属化', sample: 'SOI-02', project: '金属工艺', material: 'SOI'));
      await store.save(
        LabRecord(title: '光刻测试', sample: 'SOI-03', project: '器件制备', material: 'SOI'),
      );
    });
    await mount(tester, const Size(1180, 850));
    await browseHistory(tester, project: '金属工艺');
    await tester.pumpAndSettle();
    expect(find.text('光刻测试'), findsNothing);
    expect(find.text('金属化'), findsNothing);
    await tester.tap(find.text('SOI-02'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('金属化'));
    await tester.pumpAndSettle();
    expect(store.current?.sample, 'SOI-02');
    await browseHistory(tester);
    await tester.pumpAndSettle();
    expect(find.text('SOI-03'), findsNothing);
    await tester.tap(find.byTooltip('切换项目'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckedPopupMenuItem<int>, '器件制备'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SOI-03'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('光刻测试'));
    await tester.pumpAndSettle();
    expect(store.current?.title, '光刻测试');
    expect(find.text('实验记录.md'), findsOneWidget);
    expect(find.text('实验参数.json'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Compact dark window retains access to records and templates', (tester) async {
    await tester.runAsync(() async {
      await store.save(
        LabRecord(title: '长标题的样品显微镜观察与二次复查', project: '工艺', sample: 'SOI-03', material: 'SOI'),
      );
    });
    await mount(tester, const Size(365, 650), dark: true);
    await openCurrent(tester);
    expect(find.text('实验记录'), findsOneWidget);
    await tester.tap(find.byTooltip('导航菜单'));
    await tester.pumpAndSettle();
    await pressNav(tester, find.text('Flow 库'));
    expect(find.text('单步工艺模板'), findsNothing);
    await openSettings(tester);
    await pressNav(tester, find.text('旧版单步模板'));
    await tester.pumpAndSettle();
    expect(find.text('匀胶'), findsOneWidget);
    expect(find.text('曝光与显影'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Timeline, attachment controls and search use the same record', (tester) async {
    await tester.runAsync(() async {
      await store.save(
        LabRecord(
          title: '第一轮测试',
          project: '器件制备',
          sample: 'SOI-01',
          steps: [
            LabStep(
              title: '匀胶',
              kind: 'coat',
              fields: {'光刻胶': 'AZ 5214', '转速': '4000 rpm', '时间': '30 s'},
              note: '观察边缘覆盖情况',
            ),
          ],
        ),
      );
    });
    await mount(tester, const Size(880, 760));
    await openCurrent(tester);
    expect(find.text('匀胶'), findsOneWidget);
    expect(find.text('转速'), findsOneWidget);
    await tester.tap(find.text('附件 0'));
    await tester.pumpAndSettle();
    expect(find.text('添加照片'), findsOneWidget);
    await openLegacy(tester);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'SOI-02');
    await tester.pump();
    expect(find.text('没有符合条件的记录'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '边缘');
    await tester.pump();
    expect(find.text('第一轮测试'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
