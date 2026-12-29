import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/model.dart';
import 'package:labnote/record_search.dart';
import 'package:labnote/report.dart';
import 'package:labnote/sample_lineage.dart';
import 'package:labnote/sample_process.dart';

void main() {
  late LabStore store;
  late Directory root;
  late LabSample a, b;
  final time = DateTime(2026, 12, 27, 9);
  File output(String name) => File('${root.path}/$name');

  setUp(() async {
    root = await Directory.systemTemp.createTemp('labnote-process-');
    store = await LabStore.open(root);
    a = LabSample(label: 'S01', batch: 'A', material: 'Si & SiC');
    b = LabSample(label: 'S02');
  });
  tearDown(() async {
    store.dispose();
    await root.delete(recursive: true);
  });

  test(
    'Repeated titles cannot displace shared steps or silently drop a different progress state',
    () {
      LabStep step(String title, List<LabSample> samples) => LabStep(
        title: title,
        time: time,
        sampleIds: samples.map((s) => s.id).toList(),
      );
      final record = LabRecord(
        title: '对比',
        participants: [a, b],
        steps: [
          step('清洗', [a]),
          step('清洗', [a, b]),
          step('匀胶', [a]),
          step('匀胶', [b]),
          step('烘烤', [a]),
          step('曝光', [a]),
          step('曝光', [b]),
          step('曝光', [b]),
          step('测量', [a, b]),
          step('检查', [b]),
        ],
      );
      final left = processHistory(a.id, [record]);
      final right = processHistory(b.id, [record]);
      final pairs = compareProcesses([left, right]).map((r) => (r[0], r[1]));
      expect(pairs, [
        (0, null),
        (1, 0),
        (2, 1),
        (3, null),
        (4, 2),
        (null, 3),
        (5, 4),
        (null, 5),
      ]);
      expect(compareProcesses([[], right]), [
        for (final i in right.indexed) [null, i.$1],
      ]);
      expect(compareProcesses([left, []]), [
        for (final i in left.indexed) [i.$1, null],
      ]);
    },
  );

  test('An extra bake does not steal the bake in a later cycle', () {
    final record = LabRecord(
      title: '两轮工艺',
      participants: [a, b],
      steps: [
        for (final (sample, titles) in [
          (a, ['烘烤', '曝光', '测量', '检查', '匀胶', '烘烤']),
          (b, ['曝光', '检查', '匀胶', '烘烤']),
        ])
          for (final title in titles)
            LabStep(title: title, time: time, sampleIds: [sample.id]),
      ],
    );
    final left = processHistory(a.id, [record]);
    final right = processHistory(b.id, [record]);
    final expected = [(0, null), (1, 0), (2, null), (3, 1), (4, 2), (5, 3)];
    expect(compareProcesses([left, right]).map((r) => (r[0], r[1])), expected);
    expect(compareProcesses([right, left]).map((r) => (r[0], r[1])), [
      for (final (i, j) in expected) (j, i),
    ]);
  });

  test(
    'Shared steps outside the first sample stay aligned with gaps and repeats',
    () {
      final c = LabSample(label: 'S03');
      final record = LabRecord(
        title: '多片',
        participants: [a, b, c],
        steps: [
          LabStep(title: '清洗', time: time, sampleIds: [a.id, b.id, c.id]),
          LabStep(title: '烘烤', time: time, sampleIds: [a.id]),
          LabStep(title: '曝光', time: time, sampleIds: [b.id, c.id]),
          LabStep(title: '曝光', time: time, sampleIds: [c.id]),
          LabStep(title: '检查', time: time, sampleIds: [a.id, c.id]),
        ],
      );
      final data = [
        for (final s in [a, b, c]) processHistory(s.id, [record]),
      ];
      final rows = compareProcesses([...data, []]);
      expect(rows, [
        [0, 0, 0, null],
        [1, null, null, null],
        [null, 1, 1, null],
        [null, null, 2, null],
        [2, null, 3, null],
      ]);
    },
  );

  test(
    'Only a confirmed export replaces an existing file and failed writes keep the original',
    () async {
      final r = LabRecord(
        title: '测试',
        participants: [a],
        steps: [LabStep(title: '已核对参数')],
      );
      await store.save(r);
      final profile = SampleProfile.list(store, RecordSearch('')).single;
      for (final ext in ['csv', 'html']) {
        final file = await output('已导出.$ext').writeAsString('原文件');
        await expectLater(
          writeSampleReport(store, profile, file),
          throwsStateError,
        );
        expect(await file.readAsString(), '原文件');
        await writeSampleReport(store, profile, file, overwrite: true);
        expect(await file.readAsString(), contains('已核对参数'));
      }
      final file = await output('已导出.csv').writeAsString('不可丢失');
      final pending = writeSampleReport(store, profile, file, overwrite: true);
      await store.setDeleted(r, true);
      await expectLater(pending, throwsStateError);
      expect(await file.readAsString(), '不可丢失');
      expect(
        root.listSync().where((f) => f.path.contains('.labnote-export-')),
        isEmpty,
      );
    },
  );

  test(
    'One profile preserves past labels, time order, units and scope even after search',
    () async {
      await store.save(
        LabRecord(
          title: '旧实验',
          project: '项目甲',
          participants: [a.edit(label: '原编号')],
          created: time.subtract(const Duration(days: 1)),
          updated: time.subtract(const Duration(days: 1)),
          steps: [
            LabStep(title: '后补记录', time: time.add(const Duration(minutes: 2))),
            LabStep(
              title: '检查',
              time: time.subtract(const Duration(hours: 1)),
              note: '<script>文本</script>',
            ),
          ],
        ),
      );
      await store.save(
        LabRecord(
          title: '同名实验',
          project: '项目甲',
          participants: [LabSample(label: 'S01')],
          steps: [LabStep(title: '另一个档案')],
        ),
      );
      await store.save(
        LabRecord(
          title: '其他项目',
          project: '项目乙',
          participants: [a],
          steps: [LabStep(title: '外项目步骤')],
        ),
      );
      final record = LabRecord(
        title: '共用实验',
        project: '项目甲',
        participants: [a, b],
        conclusion: '其他样品结论',
        created: time,
        steps: [
          LabStep(
            title: '清洗',
            kind: 'clean',
            time: time,
            sampleIds: [a.id, b.id],
            fields: {'时间 (min)': '0', '温度 (℃)': '', '介质': '=1+2'},
          ),
          LabStep(
            title: '烘烤',
            kind: 'custom:${newTemplateId()}',
            time: time,
            sampleIds: [a.id],
            fields: {'温度 (℃)': '-2.4', '时长 (s)': '90'},
            note: '第一行\n第二行"备注"',
          ),
          LabStep(
            title: '高度',
            kind: 'measurement',
            time: time,
            sampleIds: [a.id],
            reading: LabReading(
              metric: '台阶高度',
              method: '台阶仪',
              point: '中心',
              repeat: 2,
              value: '',
              unit: 'nm',
            ),
          ),
          LabStep(title: '待确认步骤', sampleIds: []),
          LabStep(title: '其他样品步骤', sampleIds: [b.id]),
          LabStep(title: '已删除步骤', deletedAt: time, sampleIds: [a.id]),
          LabStep(title: '附件记录', kind: 'photo', sampleIds: [a.id]),
          LabStep(
            title: '仪器登记',
            kind: 'instrument',
            sampleIds: [a.id],
            instrument: InstrumentInfo(device: '仪器名称'),
          ),
        ],
      );
      await store.save(record);
      final profile = SampleProfile.list(
        store,
        RecordSearch('烘烤'),
        project: '项目甲',
      ).single;
      expect(profile.process.map((e) => e.step.title), [
        '检查',
        '清洗',
        '烘烤',
        '高度',
        '后补记录',
      ]);
      expect(profile.process.first.label, '原编号');
      expect(profile.process[3].summary, contains('未测'));
      final global = SampleProfile.list(store, RecordSearch('烘烤')).single;
      expect(global.process.map((e) => e.step.title), contains('外项目步骤'));
      final csv = output('steps.csv');
      final html = output('steps.html');
      await writeSampleReport(store, profile, csv);
      await writeSampleReport(store, profile, html);
      final text = await csv.readAsString();
      final page = await html.readAsString();
      expect(
        text.split('\r\n').first,
        '"样品编号","所属项目","序号","步骤时间","工艺步骤","参数与单位","值","备注",'
        '"归属","实验名称","当时编号","批次","材料"',
      );
      expect(text, isNot(contains(profile.sample.id)));
      for (final entry in profile.process) {
        expect(text, isNot(contains(entry.record.id)));
        expect(text, isNot(contains(entry.step.id)));
      }
      for (final content in [text, page]) {
        for (final expected in [
          'S01',
          '原编号',
          '检查',
          '共同',
          '项目甲',
          '清洗',
          '时间 (min)',
          '温度 (℃)',
          '-2.4',
          '未测',
          'nm',
          '后补记录',
        ]) {
          expect(content, contains(expected));
        }
        for (final hidden in [
          'S02',
          '其他样品',
          '待确认步骤',
          '已删除步骤',
          '附件记录',
          '仪器名称',
          '另一个档案',
          '外项目步骤',
          '项目乙',
        ]) {
          expect(content, isNot(contains(hidden)));
        }
      }
      expect(text, contains('"\'=1+2"'));
      expect(text, contains('"时间 (min)","0"'));
      expect(text, contains('"温度 (℃)",""'));
      expect(text, contains('第一行\n第二行""备注""'));
      expect(text, contains('"检查","",""'));
      expect(page, contains('未填写'));
      expect(page, contains('Si &amp; SiC'));
      expect(page, contains('&lt;script&gt;'));
      expect(page, isNot(contains('<script>')));
      expect('<article>'.allMatches(page), hasLength(5));
      await expectLater(
        writeSampleReport(store, profile, html),
        throwsStateError,
      );
      expect(await html.readAsString(), page);
      await store.setDeleted(record, true);
      await expectLater(
        writeSampleReport(store, profile, output('stale.csv')),
        throwsStateError,
      );
      expect(output('stale.csv').existsSync(), isFalse);
    },
  );
}
