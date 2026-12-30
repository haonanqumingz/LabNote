part of 'report.dart';

Future<void> writeComparisonReport(
  LabStore store,
  SampleComparison comparison,
  File target, {
  bool overwrite = false,
}) async {
  final version = store.dataVersion;
  final columns = comparison.columns;
  if (columns.length < 2 ||
      comparison.rows.isEmpty && !comparison.hasResultDifference) {
    throw StateError('没有可导出的对比内容。');
  }
  void check() {
    final current = store.records.toSet();
    if (store.dataVersion != version ||
        columns.any((p) => !current.containsAll(p.records))) {
      throw StateError('样品已更新，请重新打开对比。');
    }
  }

  return _writeExport(
    target,
    overwrite,
    check,
    (out, csv) => _renderComparison(out, comparison, csv),
  );
}

// One field per row so spreadsheets and the printable table agree, even
// when a sample lacks the whole operation or just one of its parameters.
Iterable<(String, List<String>, String)> _comparisonLines(
  List<ComparisonEntry?> entries,
  bool multipleProjects, {
  required bool csv,
}) sync* {
  final present = entries.nonNulls;
  final changed = differingDetails(entries);
  String mark(ComparisonDetail detail) =>
      changed.contains(detail) ? 'detail-diff' : '';
  yield (
    '状态',
    [for (final e in entries) e?.status ?? '无对应记录'],
    mark(ComparisonDetail.status),
  );
  final details = <(String, String Function(ComparisonEntry), String)>[
    if (multipleProjects)
      ('所属项目', (e) => e.record.project.isEmpty ? '未分组' : e.record.project, ''),
    ('记录时间', (e) => e.actual == null ? '' : _when(e.actual!.step.time), ''),
    ('归属', (e) => e.actual?.scope ?? '', ''),
    ('异常状态', (e) => e.actual?.issue ?? '', mark(ComparisonDetail.issue)),
    ('配方', (e) => e.recipeName, mark(ComparisonDetail.recipe)),
    (
      '计划提示',
      (e) =>
          e.task?.hint ??
          (!csv && changed.contains(ComparisonDetail.hint) ? '无关联计划' : ''),
      mark(ComparisonDetail.hint),
    ),
  ];
  for (final (label, read, style) in details) {
    final cells = [for (final e in entries) e == null ? '' : read(e)];
    if (cells.any((v) => v.isNotEmpty)) yield (label, cells, style);
  }
  final differences = differingFields(present);
  for (final key in present.expand((e) => e.fields.keys).toSet()) {
    final values = <String>[];
    for (final e in entries) {
      final v = e?.fields[key];
      values.add(
        e == null
            ? ''
            : v == null
            ? '—'
            : v.isEmpty
            ? '未填写'
            : v,
      );
    }
    yield (key, values, differences.contains(key) ? 'diff' : '');
  }
  if (present.any((e) => e.note.isNotEmpty)) {
    yield (
      '备注',
      [for (final e in entries) e?.note ?? ''],
      mark(ComparisonDetail.note),
    );
  }
  if (present.any((e) => e.actual?.step.files.isNotEmpty == true)) {
    final counts = [
      for (final e in entries)
        if (e == null) '' else '${e.actual?.step.files.length ?? 0}',
    ];
    final sameCount = counts.where((n) => n.isNotEmpty).toSet().length == 1;
    final explain =
        !csv && changed.contains(ComparisonDetail.files) && sameCount;
    yield (
      explain ? '附件数量（文件或顺序不同）' : '附件数量',
      counts,
      mark(ComparisonDetail.files),
    );
  }
}

Future<void> _renderComparison(
  RandomAccessFile out,
  SampleComparison comparison,
  bool csv, {
  LabRecord? group,
}) async {
  final h = const HtmlEscape().convert;
  final projects = [
    for (final p in comparison.columns)
      p.records.map((r) => r.project.isEmpty ? '未分组' : r.project).toSet(),
  ];
  final multipleProjects = projects.any((names) => names.length > 1);
  final labels = [
    for (final (i, p) in comparison.columns.indexed)
      '${p.sample.label} · ${projects[i].join("、")}',
  ];
  final count = labels.length;
  final range = comparison.onlyChanges ? '仅看差异' : '全部步骤';
  Future<void> writeRow(List<String> cells) =>
      out.writeString('${cells.map(_cell).join(",")}\r\n');
  if (csv) {
    await out.writeString('\ufeff');
    await writeRow(['序号', '工艺步骤', '对比项', ...labels]);
  } else {
    await out.writeString(
      '''<!doctype html>
<html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'">
<title>样品工艺对比 · LabNote</title>
<style>$_styles
main{max-width:1500px;padding:30px}section{overflow:auto}
table{min-width:${155 + 200 * count}px}th{width:auto}
thead th{background:#075e51;color:white}thead th:first-child{width:9em}
.step th{background:#d9eee8;color:#134e45;padding-block:12px}
td,th{vertical-align:top}td:empty{background:#f9fbfa}
tr.diff>*,mark.params{background:#ffecab;color:#5c4008;font-weight:600}
tr.detail-diff>*,mark.details{background:#deefff;color:#154b75;font-weight:600}
tr.diff th,tr.detail-diff th{border-left:4px solid currentColor}
mark{display:inline-block;padding:2px 10px;border-radius:5px;margin:0 6px 6px 0}
@page{size:A4 landscape;margin:12mm}
@media print{main{padding:0}section{overflow:visible}table{min-width:0;font-size:9pt}
thead{display:table-header-group}tbody{break-inside:avoid}tr.step{break-after:avoid}
th,td{padding:4px 6px}*{print-color-adjust:exact;-webkit-print-color-adjust:exact}}
</style></head><body><main><header><b>LabNote</b>　·　$count 片样品　·　$range
${group == null ? '' : '<a href="../index.html">← 项目总览</a>'}
<h1>${group == null ? '样品工艺对比' : h(group.title)}</h1>
${group == null ? '' : '<p>${h(group.purpose)}</p><p>已保存结论 · ${h(group.conclusion)}</p><p>表格依据导出时的样品记录重新对齐。</p>'}
<div><mark class="params">参数差异</mark><mark class="details">状态、配方、备注等差异</mark>按工艺步骤自动对齐，共 ${comparison.rows.length} 组。</div>
<div>待做、待返工为计划值，已完成为记录值。已跳过的步骤没有执行值。— 表示该项未设置。</div>
</header><section><table><thead><tr><th scope="col">对比项</th>${labels.map((s) => '<th scope="col">${h(s)}</th>').join()}</tr></thead>''',
    );
  }
  for (final metric in comparison.metrics) {
    final cells = [
      for (final p in comparison.columns) p.keyResults[metric] ?? '',
    ];
    if (csv) {
      await writeRow(['', '关键结果', metric, ...cells]);
    } else {
      final style = cells.toSet().length > 1 ? ' class="diff"' : '';
      await out.writeString(
        '<tbody><tr$style><th scope="row">★ 关键结果 · ${h(metric)}</th>${cells.map((s) => "<td>${h(s)}</td>").join()}</tr></tbody>',
      );
    }
  }
  for (final (index, row) in comparison.rows.indexed) {
    final entries = comparison.entries(row);
    final title = entries.nonNulls.first.title;
    final number = '${index + 1}';
    if (!csv) {
      await out.writeString(
        '<tbody><tr class="step"><th scope="rowgroup" colspan="${count + 1}">$number　${h(title)}</th></tr>',
      );
    }
    for (final (field, values, style) in _comparisonLines(
      entries,
      multipleProjects,
      csv: csv,
    )) {
      if (csv) {
        await writeRow([number, title, field, ...values]);
      } else {
        final attr = style.isEmpty ? '' : ' class="$style"';
        await out.writeString(
          '<tr$attr><th scope="row">${h(field)}</th>${values.map((s) => '<td>${h(s)}</td>').join()}</tr>',
        );
      }
    }
    if (!csv) await out.writeString('</tbody>');
  }
  if (!csv) {
    await out.writeString(
      '</table></section><footer>仅含当前对比范围，未嵌入附件。导出于 ${_when(DateTime.now())}（本机时间）</footer></main></body></html>',
    );
  }
}

class ComparisonExportButton extends StatelessWidget {
  const ComparisonExportButton({
    super.key,
    required this.store,
    required this.comparison,
    required this.free,
  });
  final LabStore store;
  final SampleComparison comparison;
  final bool free;

  Future<void> _save(BuildContext context, bool csv) async {
    final version = store.dataVersion;
    final count = comparison.columns.length;
    final suffix = comparison.onlyChanges ? '-仅差异' : '';
    String message;
    var ok = false;
    try {
      final choice = await _desktopTarget(
        context,
        _suggestedName('样品对比-$count片$suffix', DateTime.now(), csv),
        csv,
        csv ? 'CSV 对比表' : 'HTML 对比表',
        '$count 片样品的对比表',
      );
      if (choice == null || !context.mounted) return;
      if (store.dataVersion != version) throw StateError('实验已更新，请重新打开对比。');
      await writeComparisonReport(
        store,
        comparison,
        choice.$1,
        overwrite: choice.$2,
      );
      ok = true;
      message =
          '$count 片样品 · ${comparison.rows.length} 组工艺步骤\n${choice.$1.path}';
    } catch (e) {
      message = switch (e) {
        FormatException() => e.message,
        StateError() => e.message,
        PlatformException() => e.message ?? '无法选择保存位置。',
        _ => '请检查保存位置和剩余空间，并关闭正在使用该文件的程序。',
      };
    }
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(ok ? '对比表已导出' : '未能导出对比表'),
        content: SelectableText(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('确定'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final empty = comparison.rows.isEmpty && !comparison.hasResultDifference;
    final theme = Theme.of(context);
    final color = empty ? theme.disabledColor : theme.colorScheme.primary;
    return PopupMenuButton<bool>(
      enabled: !empty,
      tooltip: empty ? '当前没有可导出的步骤' : '导出对比表',
      position: PopupMenuPosition.under,
      onSelected: (csv) => _save(context, csv),
      itemBuilder: (_) => [
        PopupMenuItem(
          enabled: false,
          child: Text(
            free
                ? '按工艺步骤自动对齐后导出'
                : comparison.onlyChanges
                ? '仅导出有差异的步骤'
                : '导出全部对齐步骤',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        const PopupMenuItem(value: true, child: Text('CSV 对比表（Excel）')),
        const PopupMenuItem(value: false, child: Text('HTML 对比表（差异高亮）')),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.download_rounded, size: 18, color: color),
            const SizedBox(width: 5),
            Text(
              '导出对比表',
              style: theme.textTheme.labelLarge?.copyWith(color: color),
            ),
            Icon(Icons.expand_more, size: 16, color: color),
          ],
        ),
      ),
    );
  }
}
