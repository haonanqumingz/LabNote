import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/flow.dart';
import 'package:labnote/lab_platform.dart';
import 'package:labnote/model.dart';
import 'package:labnote/report.dart';
import 'package:labnote/sample_lineage.dart';
import 'package:labnote/sample_process_view.dart';

class _Destination extends FileSelectorPlatform {
  File? file;
  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async => file == null ? null : FileSaveLocation(file!.path);
}

void main() {
  late Directory root;
  late LabStore store;
  File output(String name) => File('${root.path}/$name');
  setUp(() async {
    LabPlatform.debugOverride = LabPlatform.windows;
    root = await Directory.systemTemp.createTemp('labnote-export-test-');
    store = await LabStore.open(root);
  });
  tearDown(() async {
    LabPlatform.debugOverride = null;
    store.dispose();
    await root.delete(recursive: true);
  });

  Future<SampleProfile> sample(
    String project,
    String value, {
    bool complete = false,
  }) async {
    final chip = LabSample(label: 'S01');
    final coat = FlowTask(
      name: '匀胶',
      recipeName: 'AZ <A>',
      params: [FlowParam('转速', value, 'rpm'), const FlowParam('时间', '40', 's')],
    );
    final plan = FlowPlan(
      name: '光刻',
      stages: [
        FlowStage(
          name: '图形',
          tasks: [
            FlowTask(name: '衬底清洗'),
            coat,
            FlowTask(name: '检查'),
          ],
        ),
      ],
    );
    FlowWorkspace w() => FlowWorkspace(store, project);
    await w().addSamples([chip], plan: plan);
    if (complete) {
      await w().append(chip.id, [
        LabStep(
          title: coat.name,
          kind: 'process',
          sampleIds: [chip.id],
          fields: {...coat.preset, '偏压 (V)': '-2.5', '说明': '=1+2'},
          note: '<script>测试</script>',
        ),
      ], task: coat);
    }
    return SampleProfile(chip, w().records, '');
  }

  test('多项目同编号、待做与实测、缺少步骤、差异筛选、表格转义及过期保护', () async {
    final a = await sample('甲', '3000'),
        b = await sample('乙', '4000', complete: true);
    final c = LabSample(label: 'C');
    await FlowWorkspace(store, '丙').addSamples([c]);
    final empty = SampleProfile(c, FlowWorkspace(store, '丙').records, '');
    final all = SampleComparison([b, a, empty]);
    final diff = SampleComparison([b, a], onlyChanges: true);
    final path = output('试验.csv'), page = output('试验.html');
    await writeComparisonReport(store, all, path);
    expect((await path.readAsBytes()).take(3), [239, 187, 191]);
    final text = await path.readAsString();
    expect(text, contains('"S01 · 乙","S01 · 甲","C · 丙"'));
    expect(text, contains('"已完成","待做","无对应记录"'));
    expect(text, contains('"转速 (rpm)","4000","3000",""'));
    expect(text, contains('"\'=1+2"'));
    expect(text, contains('"-2.5"'));
    expect(text, isNot(contains(b.sample.id)));
    await writeComparisonReport(store, diff, page);
    final html = await page.readAsString();
    expect(html, contains('class="diff"><th scope="row">转速 (rpm)'));
    expect(html, isNot(contains('class="diff"><th scope="row">时间 (s)')));
    expect(html, contains('&lt;script&gt;'));
    expect(html, isNot(contains('<script>')));
    expect(html, isNot(contains('衬底清洗')));
    expect(html, contains('仅看差异'));
    await expectLater(
      writeComparisonReport(store, all, path),
      throwsStateError,
    );
    await writeComparisonReport(store, diff, path, overwrite: true);
    expect(await path.readAsString(), isNot(contains('衬底清洗')));
    await store.setDeleted(b.records.first, true);
    await expectLater(
      writeComparisonReport(store, diff, page, overwrite: true),
      throwsStateError,
    );
    expect(await page.readAsString(), html);
  });

  test('仅看差异能逐行定位非参数差异，不把时间、项目和匹配的参数标成差异', () async {
    Future<SampleProfile> chip(String name, bool variant) async {
      final s = LabSample(label: name);
      final tasks = [
        for (final title in ['清洗', '匀胶', '前烘', '曝光', '显影', '检查', '拍照'])
          FlowTask(
            name: title,
            recipeName: title == '匀胶' && variant ? '配方 B' : '配方 A',
            params: const [FlowParam('时间', '40', 's')],
            hint: title == '曝光' && variant ? '复核版号' : '',
            note: title == '前烘' && variant ? '记录 <B>' : '',
          ),
        if (!variant) FlowTask(name: '复测'),
      ];
      final plan = FlowPlan(
        name: '测试',
        stages: [FlowStage(name: '光刻', tasks: tasks)],
      );
      FlowWorkspace w() => FlowWorkspace(store, name);
      await w().addSamples([s], plan: plan);
      for (final i in [if (variant) 0, 4, 5, 6]) {
        final task = tasks[i];
        await w().append(s.id, [
          LabStep(
            kind: 'process',
            title: task.name,
            sampleIds: [s.id],
            fields: task.preset,
            time: DateTime(2026, 11, 1, 9, variant ? 30 : 20),
            files: i == 6 ? ['${(variant ? "a" : "b") * 64}.jpg'] : [],
          ),
        ], task: task);
        if (i == 4 && variant)
          await w().flag(s.id, w().route(s.id).current[task.id]!, true);
      }
      return SampleProfile(s, w().records, '');
    }

    final samples = [await chip('甲', false), await chip('乙', true)];
    final diff = SampleComparison(samples, onlyChanges: true);
    final page = output('highlight.html');
    await writeComparisonReport(store, diff, page);
    final html = await page.readAsString();
    final blocks = html.split('<tbody>').skip(1).toList();
    expect(blocks, hasLength(7));
    for (final (i, field) in [
      '状态',
      '配方',
      '备注',
      '计划提示',
      '异常状态',
      '附件数量',
      '状态',
    ].indexed) {
      expect(blocks[i], contains('class="detail-diff"><th scope="row">$field'));
      expect('class="detail-diff"'.allMatches(blocks[i]), hasLength(1));
    }
    expect(html, isNot(contains('<tr class="diff"')));
    expect(html, isNot(contains('光刻 · 检查')));
    expect(html, contains('无对应记录'));
    expect(html, contains('记录 &lt;B&gt;'));
    expect(html, contains('文件或顺序不同'));
    expect(html, isNot(contains('a' * 64)));
    final csv = output('highlight.csv');
    await writeComparisonReport(store, diff, csv);
    expect(await csv.readAsString(), contains('"附件数量","1","1"'));
  });

  test('单片 HTML 只按需嵌入本片图片，保留原文件并标出损坏和缺图', () async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawColor(const ui.Color(0xff008855), ui.BlendMode.src);
    final picture = recorder.endRecording();
    final bitmap = await picture.toImage(1920, 240);
    final bytes = (await bitmap.toByteData(
      format: ui.ImageByteFormat.png,
    ))!.buffer.asUint8List();
    bitmap.dispose();
    picture.dispose();
    final photo = await store.importFile(
      await output('chip.png').writeAsBytes(bytes),
    );
    final bad = await store.importFile(
      await output('bad.jpg').writeAsString('broken'),
    );
    final a = LabSample(label: 'A'), b = LabSample(label: 'B');
    await store.save(
      LabRecord(
        title: '光刻',
        project: '甲',
        participants: [a, b],
        steps: [
          LabStep(title: '共有前处理', sampleIds: [a.id, b.id]),
          LabStep(
            title: '检查',
            sampleIds: [a.id],
            files: [photo, '${'a' * 64}.m4a', '${'b' * 64}.jpg', bad],
          ),
          LabStep(title: '别片', sampleIds: [b.id], files: [photo]),
        ],
      ),
    );
    final profile = SampleProfile(a, store.records, '');
    final f = output('report.html');
    expect(await writeSampleReport(store, profile, f), 0);
    expect(await f.readAsString(), isNot(contains('data:image/')));
    for (final (mode, width) in [
      (SampleImages.thumbnail, 960),
      (SampleImages.fullSize, 1920),
    ]) {
      expect(
        await writeSampleReport(
          store,
          profile,
          f,
          overwrite: true,
          images: mode,
        ),
        2,
      );
      final html = await f.readAsString();
      expect(html, isNot(contains('别片')));
      expect(html, isNot(contains(photo)));
      expect(html, contains('图 2-1'));
      expect(html, contains('img-src data:'));
      expect('原图缺失或无法读取'.allMatches(html), hasLength(2));
      final image = RegExp(
        'data:image/png;base64,([^"]+)',
      ).allMatches(html).single;
      final header = ByteData.sublistView(base64Decode(image[1]!));
      expect(header.getUint32(16), width);
      expect(header.getUint32(20), width ~/ 8);
    }
    expect(await store.mediaFile(photo).readAsBytes(), bytes);
  });

  testWidgets('Windows 从对比页导出可见差异，取消覆盖时保留原件', (t) async {
    final left = await sample('甲', '3000'),
        right = await sample('乙', '4000', complete: true);
    final previous = FileSelectorPlatform.instance;
    final picker = _Destination()..file = output('diff.csv');
    FileSelectorPlatform.instance = picker;
    addTearDown(() => FileSelectorPlatform.instance = previous);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProcessSummary(
            store: store,
            profile: left,
            profiles: [left, right],
            expanded: {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    Future<void> tap(String label) async {
      await t.tap(find.text(label));
      await t.pumpAndSettle();
    }

    await tap('对比样品');
    await tap('仅看差异');
    await tap('导出对比表');
    await tap('CSV 对比表（Excel）');
    Future<void> waitFor(String title) async {
      for (var i = 0; i < 60 && find.text(title).evaluate().isEmpty; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await t.pumpAndSettle();
      }
      expect(find.text(title), findsOneWidget);
    }

    await waitFor('对比表已导出');
    final file = picker.file!;
    final csv = file.readAsStringSync();
    expect(csv, contains('匀胶'));
    expect(csv, isNot(contains('衬底清洗')));
    await tap('确定');
    await tap('自由滑动');
    await tap('导出对比表');
    expect(find.textContaining('按工艺步骤自动对齐'), findsOneWidget);
    await tap('CSV 对比表（Excel）');
    await waitFor('覆盖已有文件？');
    await tap('取消');
    expect(file.readAsStringSync(), csv);
    picker.file = output('all.html');
    await tap('导出对比表');
    await tap('HTML 对比表（差异高亮）');
    await waitFor('对比表已导出');
    final page = picker.file!.readAsStringSync();
    expect(page, contains('衬底清洗'));
    expect(page, contains('class="diff"'));
  });
}
