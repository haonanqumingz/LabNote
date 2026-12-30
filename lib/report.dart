import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'device_files.dart';
import 'flow.dart';
import 'project_form.dart';
import 'lab_platform.dart';
import 'model.dart';
import 'sample_lineage.dart';
import 'sample_process.dart';

part 'sample_report.dart';
part 'comparison_report.dart';
part 'project_handoff.dart';

String _when(DateTime date) => date.toLocal().toString().substring(0, 19);
Iterable<String> _photos(LabStep step) => step.files.where(
  (name) => !name.endsWith('.m4a') && !name.endsWith('.wav'),
);

Map<String, String> _details(LabRecord record) => {
  '所属项目': record.project,
  '样品编号': record.samples.join('、'),
  if (record.batch.isNotEmpty) '批次': record.batch,
  if (record.material.isNotEmpty) '材料': record.material,
  '实验时间': _when(record.created),
  '最后更新': _when(record.updated),
};

String _suggestedName(String label, DateTime date, bool csv) {
  final title = label
      .replaceAll(
        RegExp(r'[\x00-\x1f\x7f\\/:*?"<>|\u202a-\u202e\u2066-\u2069]+'),
        '_',
      )
      .trim();
  final suffix = String.fromCharCodes(
    title.runes.take(40),
  ).replaceAll(RegExp(r'[. ]+$'), '');
  final day = _when(date).substring(0, 10);
  return 'LabNote-$day-$suffix.${csv ? "csv" : "html"}';
}

Future<File?> _chooseReport(String name, bool csv, String label) async {
  final ext = csv ? 'csv' : 'html';
  final location = await FileSelectorPlatform.instance.getSaveLocation(
    acceptedTypeGroups: [
      XTypeGroup(label: label, extensions: [ext]),
    ],
    options: SaveDialogOptions(suggestedName: name, confirmButtonText: '导出'),
  );
  if (location == null) return null;
  final path = location.path;
  if (p.extension(path).isNotEmpty &&
      p.extension(path).toLowerCase() != '.$ext') {
    throw FormatException('请保留 .$ext 文件扩展名。');
  }
  return File(p.extension(path).isEmpty ? '$path.$ext' : path);
}

const _changed = '实验已更新，请返回实验详情重新打开报告。';

// Write user-entered formulas as spreadsheet text. Keep signed measurements numeric.
String _cell(String value) {
  final text = value.replaceAll('\x00', '');
  final front = text.trimLeft();
  final risky =
      RegExp(r'^[=+\-@＝＋－＠]').hasMatch(front) &&
      !RegExp(
        r'^[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?$',
      ).hasMatch(front.trimRight());
  return '"${risky ? "'" : ""}${text.replaceAll('"', '""')}"';
}

Future<void> _csv(RandomAccessFile out, LabRecord record) async {
  Future<void> row(List<String> cells) =>
      out.writeString('${cells.map(_cell).join(",")}\r\n');
  await out.writeString('\ufeff');
  await row([
    '实验名称',
    '所属项目',
    '实验参与名单',
    '批次',
    '材料',
    '实验时间',
    '状态',
    '记录序号',
    '记录时间',
    '步骤',
    '参数与单位',
    '实测值',
    '备注',
    '照片数',
    '录音数',
    '适用样品',
    '样品身份',
    '类型',
    '方法',
    '测点',
    '重复序号',
    '单位',
    '实验ID',
    '版本',
    '步骤ID',
    '录入时间',
  ]);
  final experiment = [
    record.title,
    record.project,
    record.samples.join('、'),
    record.batch,
    record.material,
    _when(record.created),
    '', // Keep legacy CSV column positions without inferring a lifecycle state.
  ];
  if (record.steps.isEmpty) {
    await row([
      ...experiment,
      ...List.filled(15, ''),
      record.id,
      record.revision,
      '',
      '',
    ]);
  }
  for (final (i, step) in record.steps.indexed) {
    final photos = _photos(step).length;
    final m = step.reading;
    final fields = m != null
        ? [MapEntry(m.metric, m.value.isEmpty ? '未测' : m.value)]
        : step.fields.isEmpty
        ? [const MapEntry('', '')]
        : record.parameterEntries(step);
    for (final field in fields) {
      await row([
        ...experiment,
        '${i + 1}',
        _when(step.time),
        step.title,
        field.key,
        field.value,
        record.allNotes(step),
        '$photos',
        '${step.files.length - photos}',
        record.scopeLabel(step),
        step.sampleIds.join('、'),
        m != null
            ? '逐片实测'
            : step.instrument != null
            ? '仪器数据'
            : '步骤',
        m?.method ?? '',
        m?.point ?? '',
        m?.repeat.toString() ?? '',
        m?.unit ?? '',
        record.id,
        record.revision,
        step.id,
        _when(step.enteredAt),
      ]);
    }
  }
}

// Re-encode one display copy at a time. This also avoids embedding EXIF locations.
Future<String?> _photo(File original, {int? limit = 1440}) async {
  try {
    final codec = await ui.instantiateImageCodecWithSize(
      await ui.ImmutableBuffer.fromFilePath(original.path),
      getTargetSize: (width, height) {
        if (limit == null) return const ui.TargetImageSize();
        if (width > limit && width >= height)
          return ui.TargetImageSize(width: limit);
        if (height > limit) return ui.TargetImageSize(height: limit);
        return const ui.TargetImageSize();
      },
    );
    try {
      final image = (await codec.getNextFrame()).image;
      try {
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        if (bytes != null)
          return base64Encode(
            bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
          );
      } finally {
        image.dispose();
      }
    } finally {
      codec.dispose();
    }
  } on Exception {
    return null;
  }
  return null;
}

Future<int> _writePhotos(
  RandomAccessFile out,
  LabStore store,
  Iterable<String> files,
  int number, {
  int? limit = 1440,
  Map<String, String> captions = const {},
}) async {
  var missing = 0;
  for (final (j, file) in files.indexed) {
    final label =
        '图 $number-${j + 1}' +
        (captions[file] == null
            ? ''
            : ' · ${const HtmlEscape().convert(captions[file]!)}');
    final png = await _photo(store.mediaFile(file), limit: limit);
    if (png == null) {
      missing++;
      await out.writeString('<p>$label · 原图缺失或无法读取</p>');
    } else {
      await out.writeString(
        '<figure><img src="data:image/png;base64,$png" alt="$label"><figcaption>$label</figcaption></figure>',
      );
    }
  }
  return missing;
}

const _styles = '''
*{box-sizing:border-box}
body{margin:0;background:#f3f6f5;color:#183632;font:16px/1.65 "Microsoft YaHei UI","PingFang SC",sans-serif;overflow-wrap:anywhere}
main{max-width:910px;margin:32px auto;padding:clamp(18px,5vw,54px);background:white;border-top:6px solid #007964}
header,article{border-bottom:1px solid #dbe6e3;padding-bottom:20px}
header div,footer,small{font-size:14px;color:#496963}
b{color:#007964;letter-spacing:1px}
h1,h2,p,dt,dd,th,td{white-space:pre-wrap}
h1{font-size:clamp(24px,4vw,34px);line-height:1.32;margin:14px 0 22px}
h2{font-size:19px;line-height:1.45;margin:6px 0;color:#075e51}
dl{display:grid;grid-template-columns:6em 1fr;gap:6px 0;margin:0}
dt{color:#496963}dd{margin:0;font-weight:600}
p{margin:8px 0 0}article,footer{padding-top:20px}
table{border-collapse:collapse;width:100%;table-layout:fixed;margin-top:12px;font-size:15px}
th,td{border:1px solid #dbe6e3;text-align:left;padding:8px 12px}th{width:45%;background:#f1f7f5}
figure{margin:18px auto 0;text-align:center}img{max-height:68vh;max-width:100%;object-fit:contain}
figcaption{font-size:14px;color:#496963}
@media(max-width:660px){main{margin:0}dl{grid-template-columns:5.3em 1fr}}
@page{size:A4;margin:17mm}
@media print{
  body{background:white;font-size:11pt;line-height:1.48}
  main{margin:0;padding:0;border:0}
  h1{font-size:19pt;margin:8px 0 14px}
  dl{grid-template-columns:5.4em minmax(0,1fr) 5.4em minmax(0,1fr);gap:6px 12px}
  header,article{padding-bottom:12px}
  article,footer{padding-top:12px}
  small{display:block;font-size:10pt}
  h2{font-size:13pt;margin:3px 0}
  h2,small{break-after:avoid}
  article,figure,tr{break-inside:avoid}
  table{font-size:10.5pt;margin-top:8px}
  th,td{padding:5px 9px}
  img{max-height:143mm}
}
''';

Future<int> _html(
  RandomAccessFile out,
  LabStore store,
  LabRecord record,
  bool photos,
) async {
  const esc = HtmlEscape();
  final h = esc.convert;
  await out.writeString('''<!doctype html>
<html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:; base-uri 'none'">
<title>${h(record.title)} · LabNote</title><style>$_styles</style></head>
<body><main><header><div><b>LabNote</b>　实验报告　·　${record.steps.length} 条记录</div>
<h1>${h(record.title)}</h1><dl>
${_details(record).entries.map((e) => '<dt>${e.key}</dt><dd>${h(e.value)}</dd>').join()}
</dl></header>''');
  if (record.purpose.isNotEmpty) {
    await out.writeString(
      '<article><h2>实验目的</h2><p>${h(record.purpose)}</p></article>',
    );
  }
  var missing = 0;
  for (final (i, step) in record.steps.indexed) {
    final images = _photos(step).toList();
    final audio = step.files.length - images.length;
    await out.writeString(
      '''<article><small>${i + 1}　·　${_when(step.time)}</small>
<h2>${h(step.title)}</h2>''',
    );
    await out.writeString(
      '<div>适用样品　<b>' + h(record.scopeLabel(step)) + '</b></div>',
    );
    if (step.fields.isNotEmpty) {
      await out.writeString('<table><tbody>');
      for (final field in record.parameterEntries(step)) {
        await out.writeString(
          '<tr><th scope="row">${h(field.key)}</th><td>${h(field.value)}</td></tr>',
        );
      }
      await out.writeString('</tbody></table>');
    }
    if (record.allNotes(step).isNotEmpty)
      await out.writeString('<p>${h(record.allNotes(step))}</p>');
    if (photos) {
      missing += await _writePhotos(
        out,
        store,
        images,
        i + 1,
        captions: step.fileNotes,
      );
    } else if (images.isNotEmpty) {
      await out.writeString('<p><small>${images.length} 张照片未导出</small></p>');
    }
    if (audio > 0) await out.writeString('<p><small>$audio 段录音未导出</small></p>');
    await out.writeString('</article>');
  }
  if (record.conclusion.isNotEmpty) {
    await out.writeString(
      '<article><h2>实验结论</h2><p>${h(record.conclusion)}</p></article>',
    );
  }
  await out.writeString(
    '<footer>LabNote　·　导出于 ${_when(DateTime.now())}（本机时间）</footer></main></body></html>',
  );
  return missing;
}

/// Returns the number of images requested but unavailable in the report.
Future<int> writeReport(
  LabStore store,
  LabRecord record,
  File target, {
  bool includePhotos = false,
}) async {
  return _writeFile(
    target,
    () {
      if (!store.records.contains(record)) throw StateError(_changed);
    },
    (out, csv) async {
      if (!csv) return _html(out, store, record, includePhotos);
      await _csv(out, record);
      return 0;
    },
  );
}

Future<T> _writeFile<T>(
  File target,
  void Function() check,
  Future<T> Function(RandomAccessFile out, bool csv) write,
) async {
  final ext = p.extension(target.path).toLowerCase();
  if (ext != '.csv' && ext != '.html')
    throw const FormatException('请保留报告的文件扩展名。');
  check();
  if (await target.exists()) throw StateError('已有同名文件，请更换名称后再导出。');
  await target.create(exclusive: true);
  try {
    final out = await target.open(mode: FileMode.write);
    final T result;
    try {
      result = await write(out, ext == '.csv');
      await out.flush();
    } finally {
      await out.close();
    }
    check();
    return result;
  } catch (_) {
    if (await target.exists()) await target.delete();
    rethrow;
  }
}

Future<void> openReport(
  BuildContext context,
  LabStore store,
  LabRecord record,
) async {
  await Navigator.of(
    context,
  ).push<void>(MaterialPageRoute(builder: (_) => _Report(store, record)));
}

class _Report extends StatefulWidget {
  const _Report(this.store, this.record);
  final LabStore store;
  final LabRecord record;

  @override
  State<_Report> createState() => _ReportState();
}

class _ReportState extends State<_Report> {
  LabRecord get record => widget.record;
  late final _count = record.steps.expand(_photos).length;
  bool _busy = false;
  bool _include = false;
  bool _error = false;
  String? _message;

  Future<void> _save(bool csv) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
      _error = false;
    });
    Directory? temp;
    try {
      final name = _suggestedName(record.title, record.created, csv);
      final File file;
      if (LabPlatform.current.mobile) {
        temp = await (await DeviceFiles.current.cache()).createTemp(
          'labnote-report-',
        );
        file = File(p.join(temp.path, name));
      } else {
        final target = await _chooseReport(
          name,
          csv,
          csv ? 'CSV 参数表' : 'HTML 实验报告',
        );
        if (target == null) return;
        file = target;
      }
      final missing = await writeReport(
        widget.store,
        record,
        file,
        includePhotos: _include,
      );
      if (LabPlatform.current.mobile) {
        if (!await DeviceFiles.current.exportReport(file)) return;
        _message = '已导出到所选位置。';
      } else {
        _message = '已导出到 ${file.path}';
      }
      if (missing > 0) {
        _error = true;
        _message = '$_message\n有 $missing 张照片缺失或无法读取，已在报告中标明。';
      }
    } catch (e) {
      _error = true;
      _message = switch (e) {
        FormatException() => e.message,
        StateError() => e.message,
        PlatformException() => e.message ?? '无法保存文件，请重试。',
        _ => '导出失败，请检查存储空间和文件夹权限后重试。',
      };
    } finally {
      if (temp != null) {
        try {
          await temp.delete(recursive: true);
        } on FileSystemException {
          _error = true;
          _message = '${_message ?? ""}\n临时文件清理失败，请检查应用缓存。';
        }
      }
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('实验报告'),
          automaticallyImplyLeading: !_busy,
        ),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 780),
              child: ListenableBuilder(
                listenable: widget.store,
                builder: (context, _) {
                  if (!widget.store.records.contains(record)) {
                    return const Center(child: Text(_changed));
                  }
                  return ListView.separated(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
                    itemCount:
                        record.steps.length +
                        1 +
                        (record.conclusion.isEmpty ? 0 : 1),
                    separatorBuilder: (_, _) => const Divider(height: 36),
                    itemBuilder: (context, i) {
                      if (i == 0) return _overview(context);
                      if (i > record.steps.length)
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '实验结论',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 8),
                            Text(record.conclusion),
                          ],
                        );
                      return _step(context, record.steps[i - 1], i);
                    },
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _overview(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(record.title, style: theme.textTheme.headlineSmall),
        const SizedBox(height: 6),
        Text(
          '${record.steps.length} 条记录　·　$_count 张照片',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.primary,
          ),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'HTML 可离线查看，使用浏览器打印可另存为 PDF。CSV 按步骤参数或逐次实测分行，保留样品归属和步骤备注，可用 Excel 打开。仪器数据列出关联步骤与文件清单。两种格式都不包含录音和仪器原件。',
              ),
              if (_count > 0)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('包含照片'),
                  subtitle: const Text('仅 HTML 含缩放图，分享前请核对照片内容。'),
                  value: _include,
                  onChanged: _busy
                      ? null
                      : (value) => setState(() => _include = value),
                ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: _busy ? null : () => _save(false),
                    icon: const Icon(Icons.description_outlined, size: 18),
                    label: const Text('导出 HTML'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : () => _save(true),
                    icon: const Icon(Icons.table_chart_outlined, size: 18),
                    label: const Text('导出 CSV'),
                  ),
                ],
              ),
              if (_busy) ...[
                const SizedBox(height: 12),
                const LinearProgressIndicator(),
                const Text('正在导出，请保持应用打开…'),
              ],
              if (_message != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: SelectableText(
                    _message!,
                    style: TextStyle(
                      color: _error
                          ? theme.colorScheme.error
                          : theme.colorScheme.primary,
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        for (final detail in _details(record).entries)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Text('${detail.key}　${detail.value}'),
          ),
        if (record.purpose.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text('实验目的', style: theme.textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(record.purpose),
        ],
      ],
    );
  }

  Widget _step(BuildContext context, LabStep step, int n) {
    final theme = Theme.of(context);
    final photos = _photos(step).toList();
    final audio = step.files.length - photos.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('$n　·　${_when(step.time)}', style: theme.textTheme.bodySmall),
        const SizedBox(height: 6),
        Text(step.title, style: theme.textTheme.titleMedium),
        Text(
          '适用样品　' + record.scopeLabel(step),
          style: theme.textTheme.bodyMedium,
        ),
        for (final entry in record.parameterEntries(step))
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('${entry.key}　${entry.value}'),
          ),
        if (record.allNotes(step).isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(record.allNotes(step)),
          ),
        if (photos.isNotEmpty && _include)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final photo in photos)
                  Image.file(
                    widget.store.mediaFile(photo),
                    cacheWidth: 220,
                    width: 104,
                    height: 90,
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) => const Text('照片无法读取'),
                  ),
              ],
            ),
          )
        else if (photos.isNotEmpty)
          Text('${photos.length} 张照片未导出', style: theme.textTheme.bodySmall),
        if (audio > 0) Text('$audio 段录音未导出', style: theme.textTheme.bodySmall),
      ],
    );
  }
}
