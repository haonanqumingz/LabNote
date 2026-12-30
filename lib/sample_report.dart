part of 'report.dart';

enum SampleImages { none, thumbnail, fullSize }

/// Returns the number of requested pictures that could not be embedded.
Future<int> writeSampleReport(
  LabStore store,
  SampleProfile profile,
  File target, {
  bool overwrite = false,
  SampleImages images = SampleImages.none,
}) async {
  final version = store.dataVersion;
  void check() {
    if (!profile.hasExport) throw StateError('本片暂无可导出的工艺记录。');
    if (store.dataVersion != version ||
        !store.records.toSet().containsAll(profile.records)) {
      throw StateError('实验已更新，请在样品库重新导出。');
    }
  }

  return _writeExport(target, overwrite, check, (out, csv) async {
    if (!csv) return _sampleHtml(out, store, profile, images);
    await _sampleCsv(out, profile);
    return 0;
  });
}

Future<T> _writeExport<T>(
  File target,
  bool overwrite,
  void Function() check,
  Future<T> Function(RandomAccessFile out, bool csv) render,
) async {
  Future<T> write(File file) => _writeFile(file, check, render);
  if (!overwrite) return write(target);

  // Finish and validate a sibling file before replacing the confirmed target.
  check();
  final original = await target.stat();
  if (original.type != FileSystemEntityType.file ||
      await FileSystemEntity.type(target.path, followLinks: false) !=
          FileSystemEntityType.file) {
    throw StateError('目标文件已变化，请重新选择要覆盖的文件。');
  }
  final dir = await target.parent.createTemp('.labnote-export-');
  final staged = File(p.join(dir.path, 'report${p.extension(target.path)}'));
  try {
    final result = await write(staged);
    final current = await target.stat();
    if (current.modified != original.modified ||
        current.size != original.size ||
        await FileSystemEntity.type(target.path, followLinks: false) !=
            FileSystemEntityType.file) {
      throw StateError('导出期间原文件已变化，已取消覆盖。');
    }
    check();
    await staged.rename(target.path);
    return result;
  } finally {
    if (await staged.exists()) await staged.delete();
    await dir.delete();
  }
}

Future<void> _sampleCsv(RandomAccessFile out, SampleProfile profile) async {
  Future<void> row(List<String> cells) =>
      out.writeString('${cells.map(_cell).join(",")}\r\n');
  await out.writeString('\ufeff');
  final planned = profile.records.any((r) => r.flow != null);
  await row([
    '样品编号',
    '所属项目',
    '序号',
    '步骤时间',
    '工艺步骤',
    '参数与单位',
    '值',
    '备注',
    '归属',
    '实验名称',
    '当时编号',
    '批次',
    '材料',
    if (planned) ...['工艺阶段', '记录范围', '返工原因', '异常状态'],
  ]);
  final sample = profile.sample;
  for (final (i, entry) in profile.process.indexed) {
    final step = entry.step;
    final fields = [
      if (entry.recipeName.isNotEmpty) MapEntry('使用配方', entry.recipeName),
      ...entry.reportFields.entries,
      if (entry.recipeName.isEmpty && step.fields.isEmpty)
        const MapEntry('', ''),
    ];
    for (final f in fields) {
      await row([
        sample.label,
        entry.record.project,
        '${i + 1}',
        _when(step.time),
        entry.name,
        f.key,
        f.value,
        entry.note,
        entry.scope,
        entry.record.title,
        entry.label,
        sample.batch,
        sample.material,
        if (planned) ...[
          entry.stage,
          entry.history.isEmpty ? '当前' : entry.history,
          entry.reason,
          entry.issue,
        ],
      ]);
    }
  }
  // No execution time, sequence number or measured value for a skipped task.
  for (final skip in profile.skipped) {
    await row([
      sample.label,
      skip.record.project,
      '',
      '',
      skip.name,
      '',
      '',
      skip.skipReason!,
      '计划',
      skip.record.title,
      '',
      sample.batch,
      sample.material,
      skip.stage,
      '已跳过',
      '',
      '',
    ]);
  }
}

Future<int> _sampleHtml(
  RandomAccessFile out,
  LabStore store,
  SampleProfile profile,
  SampleImages images, {
  bool handoff = false,
}) async {
  var missing = 0;
  final h = const HtmlEscape().convert;
  final sample = profile.sample;
  final details = [
    if (sample.material.isNotEmpty) sample.material,
    if (sample.batch.isNotEmpty) '批次 ${sample.batch}',
    if (profile.split case final source?)
      '分片来源 · ${source.project} / ${source.label} · ${_when(source.time)}',
    if (profile.full) '含返工历史',
  ].join(' · ');
  await out.writeString('''<!doctype html>
<html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:; base-uri 'none'">
<title>${h(sample.label)} · 工艺履历</title><style>$_styles</style></head>
<body><main><header>${handoff ? '<a href="../index.html">← 项目总览</a>' : ''}<div><b>LabNote</b>　样品工艺履历　·　${profile.process.length} 条记录</div>
<h1>${h(sample.label)}</h1><div>${h(details)}</div></header>''');
  for (final (i, entry) in profile.process.indexed) {
    final step = entry.step;
    final source = [
      entry.record.project.isEmpty ? '未分组' : entry.record.project,
      entry.record.title,
      if (entry.stage.isNotEmpty) entry.stage,
      if (entry.recipeName.isNotEmpty) '使用配方 · ' + entry.recipeName,
      if (entry.history.isNotEmpty) entry.history,
      if (entry.reason.isNotEmpty) '返工原因 · ' + entry.reason,
      if (entry.issue.isNotEmpty) entry.issue,
      entry.scope,
      if (entry.label != sample.label) '当时编号 ${entry.label}',
    ].join(' · ');
    final article = StringBuffer(
      '''<article><small>${_when(step.time)}　·　${h(source)}</small>
<h2>${i + 1}　${h(entry.name)}</h2>''',
    );
    if (step.fields.isNotEmpty) {
      article.write('<table><tbody>');
      for (final f in entry.reportFields.entries) {
        article.write(
          '<tr><th scope="row">${h(f.key)}</th><td>${f.value.isEmpty ? "未填写" : h(f.value)}</td></tr>',
        );
      }
      article.write('</tbody></table>');
    }
    if (entry.note.isNotEmpty) article.write('<p>${h(entry.note)}</p>');
    await out.writeString(article.toString());
    if (images != SampleImages.none) {
      missing += await _writePhotos(
        out,
        store,
        _photos(step),
        i + 1,
        limit: images == SampleImages.thumbnail ? 960 : null,
        captions: step.fileNotes,
      );
    }
    await out.writeString('</article>');
  }
  if (profile.skipped.isNotEmpty) {
    await out.writeString('<article><h2>跳过的计划步骤</h2>');
    for (final skip in profile.skipped) {
      await out.writeString('<p>${h(skip.title)} · ${h(skip.status)}</p>');
    }
    await out.writeString('</article>');
  }
  await out.writeString(
    '<footer>仅含本片的记录和跳过的计划步骤。导出于 ${_when(DateTime.now())}（本机时间）</footer></main></body></html>',
  );
  return missing;
}

Future<(File, bool)?> _desktopTarget(
  BuildContext context,
  String name,
  bool csv,
  String label,
  String description,
) async {
  final target = await _chooseReport(name, csv, label);
  if (target == null) return null;
  final exists = await target.exists();
  if (!context.mounted) return null;
  if (exists) {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('覆盖已有文件？'),
        content: Text(
          '用${description}替换以下文件的内容，包括你在表格中手动修改的内容。\n\n${target.path}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('确认覆盖'),
          ),
        ],
      ),
    );
    if (confirmed != true) return null;
  }
  return (target, exists);
}

Future<SampleImages?> _chooseImages(BuildContext context, int count) =>
    showDialog<SampleImages>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('HTML 工艺履历 · 步骤图片'),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 10),
            child: Text('所选记录包含 $count 张图片。内嵌后可以离线查看和打印，分享前请核对图片内容。'),
          ),
          for (final (mode, title, hint) in [
            (SampleImages.none, '不带图片', '只导出文字和参数'),
            (SampleImages.thumbnail, '内嵌缩略图', '长边最多 960 像素，适合组会和分享'),
            (SampleImages.fullSize, '内嵌原图尺寸', '按原分辨率转为 PNG，不含拍摄元数据，文件较大'),
          ])
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              title: Text(title),
              subtitle: Text(hint),
              onTap: () => Navigator.pop(c, mode),
            ),
        ],
      ),
    );

class SampleExportButton extends StatelessWidget {
  const SampleExportButton({
    super.key,
    required this.store,
    required this.profile,
  });
  final LabStore store;
  final SampleProfile profile;

  Future<void> _save(BuildContext context, bool csv, bool replace) async {
    final version = store.dataVersion;
    var selected = profile;
    final full = SampleProfile(
      profile.sample,
      profile.records,
      profile.details,
      full: true,
    );
    if (full.process.length != profile.process.length) {
      final include = await showDialog<bool>(
        context: context,
        builder: (c) => SimpleDialog(
          title: const Text('选择导出范围'),
          children: [
            if (profile.hasExport)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(c, false),
                child: Text(
                  '当前工艺 · ' + profile.process.length.toString() + ' 条',
                ),
              ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(c, true),
              child: Text('完整履历（含返工前和已移出计划的记录） · ${full.process.length} 条'),
            ),
          ],
        ),
      );
      if (include == null || !context.mounted) return;
      if (include) selected = full;
    }
    var images = SampleImages.none;
    if (LabPlatform.current.desktop && !csv) {
      final count = selected.process.expand((e) => _photos(e.step)).length;
      if (count > 0) {
        final choice = await _chooseImages(context, count);
        if (choice == null || !context.mounted) return;
        images = choice;
      }
    }
    String message;
    Directory? temp;
    try {
      final name = _suggestedName(
        '工艺-${profile.sample.label}',
        DateTime.now(),
        csv,
      );
      final File target;
      if (LabPlatform.current.mobile) {
        temp = await (await DeviceFiles.current.cache()).createTemp(
          'labnote-report-',
        );
        target = File(p.join(temp.path, name));
      } else {
        final chosen = await _desktopTarget(
          context,
          name,
          csv,
          csv ? 'CSV 工艺参数表' : 'HTML 工艺履历',
          '样品「${profile.sample.label}」的工艺记录',
        );
        if (chosen == null) return;
        (target, replace) = chosen;
      }
      if (version != store.dataVersion) throw StateError('实验已更新，请重新导出。');
      final missing = await writeSampleReport(
        store,
        selected,
        target,
        overwrite: temp == null && replace,
        images: images,
      );
      if (temp != null) {
        if (!await DeviceFiles.current.exportReport(target, replace: replace))
          return;
        message = '${profile.sample.label} 的工艺已导出到所选位置。';
      } else {
        message = '${profile.sample.label} 的工艺已导出到 ${target.path}';
        if (missing > 0) message += '。$missing 张图片缺失或无法读取，已在报告中标注。';
      }
    } catch (e) {
      message = switch (e) {
        FormatException() => e.message,
        StateError() => e.message,
        PlatformException() => e.message ?? '无法保存工艺文件，请重试。',
        FileSystemException() when replace => '覆盖失败，请关闭正在使用该文件的程序并检查目录权限。',
        _ => '导出失败，请检查存储空间和文件夹权限后重试。',
      };
    } finally {
      if (temp != null) {
        try {
          await temp.delete(recursive: true);
        } on FileSystemException {
          if (context.mounted) {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(const SnackBar(content: Text('临时文件清理失败，请检查应用缓存。')));
          }
        }
      }
    }
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return PopupMenuButton<(bool, bool)>(
      tooltip: '导出 ${profile.sample.label} 的工艺步骤和参数',
      position: PopupMenuPosition.under,
      onSelected: (choice) => _save(context, choice.$1, choice.$2),
      itemBuilder: (_) => [
        const PopupMenuItem(
          value: (true, false),
          child: Text('CSV 参数表（Excel）'),
        ),
        const PopupMenuItem(
          value: (false, false),
          child: Text('HTML 工艺履历（可打印）'),
        ),
        if (LabPlatform.current == LabPlatform.android) ...const [
          PopupMenuDivider(),
          PopupMenuItem(value: (true, true), child: Text('覆盖已有参数表')),
          PopupMenuItem(value: (false, true), child: Text('覆盖已有工艺履历')),
        ],
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.download_rounded, size: 17, color: color),
            const SizedBox(width: 5),
            Text(
              '导出工艺',
              style: Theme.of(
                context,
              ).textTheme.labelLarge?.copyWith(color: color),
            ),
            Icon(Icons.expand_more, size: 16, color: color),
          ],
        ),
      ),
    );
  }
}
