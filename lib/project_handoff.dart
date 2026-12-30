part of 'report.dart';

typedef ProjectHandoff = ({
  Directory directory,
  int missing,
  int skipped,
  int groups,
});

String _component(String value) {
  final safe = value.replaceAll(RegExp(r'[^0-9A-Za-z_\-\u4e00-\u9fff]'), '_');
  return safe.length > 48 ? safe.substring(0, 48) : safe;
}

Future<ProjectHandoff> writeHandoff(FlowWorkspace w, Directory parent) async {
  void check() {
    if (w.store.dataVersion != w.version) throw StateError('项目内容已更新，请重新导出。');
  }

  check();
  if (w.samples.isEmpty) throw StateError('项目中还没有样品。');
  final root = await parent.resolveSymbolicLinks();
  final db = await Directory(w.store.rootPath).resolveSymbolicLinks();
  if (p.equals(db, root) || p.isWithin(db, root))
    throw StateError('请选择 LabNote 数据目录之外的文件夹。');
  final dir = await Directory(
    root,
  ).createTemp('LabNote-${_component(w.project)}-');
  final h = const HtmlEscape().convert;
  final profiles = <String, SampleProfile>{};
  final samples = StringBuffer(), groups = StringBuffer();
  var missing = 0, skipped = 0, count = 0;
  try {
    await Directory(p.join(dir.path, 'samples')).create();
    await Directory(p.join(dir.path, 'comparisons')).create();
    for (final (i, sample) in w.samples.indexed) {
      final r = w.route(sample.id);
      final records = w.records
          .where(
            (record) =>
                !isComparisonGroup(record) &&
                record.participants.any((s) => s.id == sample.id),
          )
          .toList();
      final full = SampleProfile(sample, records, '', full: true);
      profiles[sample.id] = SampleProfile(sample, records, '');
      final path = 'samples/${i + 1}-${_component(sample.label)}.html';
      missing += await _writeFile<int>(
        File(p.join(dir.path, path)),
        check,
        (out, _) => _sampleHtml(
          out,
          w.store,
          full,
          SampleImages.thumbnail,
          handoff: true,
        ),
      );
      final results = r.keyResults.entries
          .map((e) => '${e.key}  ${e.value}')
          .join(' · ');
      final status = [
        r.status,
        r.state.statusNote,
      ].where((s) => s.isNotEmpty).join(' · ');
      samples.write('<tr><th><a href="$path">${h(sample.label)}</a></th>');
      for (final value in [
        sample.material,
        sample.batch,
        sample.location,
        status,
        results,
      ]) {
        samples.write('<td>${h(value)}</td>');
      }
      samples.write('</tr>');
    }
    for (final group in w.records.where(isComparisonGroup)) {
      final ids = group.participants.map((s) => s.id).toSet();
      // Exclude whole mixed groups, including their free-text conclusions.
      if (ids.length < 2 || !ids.every(profiles.containsKey)) {
        skipped++;
        continue;
      }
      final comparison = SampleComparison([
        for (final id in ids) profiles[id]!,
      ]);
      final name = group.title.substring(comparisonPrefix.length);
      final path = 'comparisons/${++count}-${_component(name)}.html';
      await _writeFile<void>(
        File(p.join(dir.path, path)),
        check,
        (out, _) => _renderComparison(out, comparison, false, group: group),
      );
      groups.write(
        '<article><h3><a href="$path">${h(name)}</a></h3><p>${h(group.purpose)}</p><p>${h(group.conclusion)}</p></article>',
      );
    }
    final index = File(p.join(dir.path, 'index.html'));
    await _writeFile<void>(index, check, (out, _) async {
      await out.writeString(
        '''<!doctype html><html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'">
<title>${h(w.project)} · 项目交接</title><style>$_styles
main{max-width:1240px}a{color:#006558}p{white-space:pre-wrap}section{overflow:auto}th{width:auto}thead th{background:#075e51;color:white}
</style></head><body><main><header><b>LabNote　/　项目交接</b>
<h1>${h(w.project)}</h1><p>${h(w.goal)}</p>
<p>${profiles.length} 片样品　·　$count 个对比分组　·　${_when(DateTime.now())}</p></header>
<p>点样品编号查看含历史的工艺履历，点分组名查看导出时的对比。仅含缩略图，不含原图、录音和外部文件。</p>
${missing == 0 ? '' : '<p>有 $missing 张图片缺失或无法读取，已在履历标记。</p>'}
${skipped == 0 ? '' : '<p>已跳过 $skipped 个跨项目或成员不完整的对比分组。</p>'}
<section><table><thead><tr><th>样品</th><th>材料</th><th>批次</th><th>位置</th><th>状态</th><th>关键结果</th></tr></thead>
<tbody>$samples</tbody></table></section><h2>对比结论</h2>${count == 0 ? '<p>本项目暂无可导出的分组。</p>' : groups}
</main></body></html>''',
      );
    });
    return (directory: dir, missing: missing, skipped: skipped, groups: count);
  } catch (_) {
    // This unique directory was created solely for this export.
    if (await dir.exists()) await dir.delete(recursive: true);
    rethrow;
  }
}

Future<void> exportHandoff(BuildContext context, FlowWorkspace w) async {
  ProjectHandoff? result;
  final ok = await showProjectForm(
    context,
    title: '导出项目交接包',
    submit: '选择文件夹并导出',
    fields: (_) => [
      Text('「${w.project}」 · ${w.samples.length} 片样品'),
      const Text('新建一个离线文件夹，包含项目说明、样品位置、关键结果、工艺历史、图注和缩略图，以及本项目内的对比表与结论。'),
      const Text('跨项目或成员不完整的分组会跳过。文件夹未加密，交接前请核对备注和图片。原件、录音和外部文件需另行保管。'),
    ],
    save: () async {
      final path = await FileSelectorPlatform.instance
          .getDirectoryPathWithOptions(
            const FileDialogOptions(
              confirmButtonText: '在这里创建交接包',
              canCreateDirectories: true,
            ),
          );
      if (path != null) result = await writeHandoff(w, Directory(path));
    },
  );
  if (!ok || !context.mounted || result == null) return;
  final saved = result!;
  await showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('已导出项目交接包'),
      content: SelectableText(
        '双击 index.html 浏览，分享时请复制整个文件夹。\n${saved.directory.path}\n已导出 ${saved.groups} 组对比，跳过 ${saved.skipped} 组，缺图 ${saved.missing} 张。',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('关闭')),
        FilledButton(
          onPressed: () async {
            try {
              await Process.start('explorer.exe', [
                saved.directory.path,
              ], mode: ProcessStartMode.detached);
            } on ProcessException {
              if (c.mounted)
                ScaffoldMessenger.of(
                  c,
                ).showSnackBar(const SnackBar(content: Text('请复制路径手动打开文件夹。')));
              return;
            }
            if (c.mounted) Navigator.pop(c);
          },
          child: const Text('打开文件夹'),
        ),
      ],
    ),
  );
}
