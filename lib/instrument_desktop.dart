import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'flow.dart';
import 'flow_projects.dart' show createProject;
import 'instrument_archive.dart';
import 'instrument_io.dart';
import 'instrument_mobile.dart' show editInstrument;
import 'model.dart';
import 'sample_picker.dart';

Future<void> openInstrumentDesktop(
  BuildContext context,
  LabStore store, {
  LabRecord? record,
  LabStep? step,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(builder: (_) => _ArchiveHome(store, record?.id, step?.id)),
);

String _size(int bytes) {
  if (bytes < 1024) return '$bytes B';
  var number = bytes / 1024;
  for (final unit in ['KiB', 'MiB', 'GiB', 'TiB']) {
    if (number < 1024 || unit == 'TiB') {
      return number.toStringAsFixed(1) + ' ' + unit;
    }
    number /= 1024;
  }
  return '$bytes B';
}

String _when(DateTime time) => time.toLocal().toString().substring(0, 16);

String _recordInfo(LabRecord record) => [
  record.title,
  record.project,
  if (record.batch.isNotEmpty) record.batch,
  record.sampleLabel,
  _when(record.created).split(' ').first,
].where((e) => e.isNotEmpty).join(' · ');

String _stepInfo(LabRecord r, LabStep s) =>
    [_when(s.time), s.title, r.scopeLabel(s)].join(' · ');

String _message(Object error) => switch (error) {
  FormatException() => error.message,
  StateError() => error.message,
  FileSystemException() => '无法访问文件。请检查 U 盘、文件夹权限和可用空间。' + error.message,
  _ => '操作未完成，请检查原件与目标文件夹，稍后重试。',
};

Future<Directory?> _directory(String confirm, {bool create = false}) async {
  final path = await FileSelectorPlatform.instance.getDirectoryPathWithOptions(
    FileDialogOptions(confirmButtonText: confirm, canCreateDirectories: create),
  );
  return path == null || path.isEmpty ? null : Directory(path);
}

class _ArchiveHome extends StatefulWidget {
  const _ArchiveHome(this.store, this.id, this.stepId);
  final LabStore store;
  final String? id, stepId;
  @override
  State<_ArchiveHome> createState() => _ArchiveHomeState();
}

enum _Filter {
  all('全部'),
  pending('待归档'),
  location('仅记位置'),
  copied('已归档'),
  linked('已关联');

  const _Filter(this.label);
  final String label;
}

class _ArchiveHomeState extends State<_ArchiveHome> {
  LabStore get store => widget.store;
  String? _busy, _notice;
  bool _error = false;
  _Filter _filter = _Filter.all;
  final _query = TextEditingController();
  String get _search => _query.text.trim().toLowerCase();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  final _results = <String, (String, bool)>{};

  void _progress(String text) {
    if (mounted) setState(() => _busy = text);
  }

  Future<void> _run(String message, Future<String?> Function() task) async {
    if (_busy != null) return;
    setState(() {
      _busy = message;
      _notice = null;
      _error = false;
    });
    try {
      _notice = await task();
    } catch (error) {
      _notice = _message(error);
      _error = true;
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _changeRoot() => _run('选择归档位置…', () async {
    final root = await _directory('设为数据根目录', create: true);
    if (root == null || !mounted) return null;
    await setInstrumentRoot(store, root);
    return '后续复制将使用新位置，已归档的文件保留在原处。';
  });

  Future<void> _pick({required bool copy, required bool folder}) =>
      _run('请选择来源…', () async {
        final List<String> paths;
        if (folder) {
          final picked = await _directory(copy ? '选择要复制的文件夹' : '选择要关联的文件夹');
          if (picked == null) return null;
          paths = [picked.path];
        } else {
          final picked = await FileSelectorPlatform.instance.openFiles(
            confirmButtonText: '选择文件',
          );
          paths = picked.map((e) => e.path).toList();
          if (paths.isEmpty) return null;
        }
        if (!mounted) return null;
        _progress('正在检查文件…');
        final scan = await scanForArchive(store, paths, progress: _progress);
        if (!mounted) return null;
        if (scan.files.isEmpty)
          throw const FormatException('没有找到可登记的原始文件，请检查选择的目录。');
        final record = _record;
        final pending = _entry;
        if ((widget.id != null && record == null) ||
            (widget.stepId != null &&
                (pending == null || pending.instrument?.registered != false))) {
          throw StateError('原登记或实验已变化，请返回并重新选择。');
        }
        final saved = await Navigator.of(context).push<LabStep>(
          MaterialPageRoute(
            builder: (_) => _ArchiveReview(store, scan, copy, record, pending),
          ),
        );
        if (saved == null || !mounted) return null;
        _filter = _Filter.all;
        _query.clear();
        final count = saved.instrument!.files.length;
        return copy ? '已复制并校验 $count 个文件，原件保持不变。' : '已关联 $count 个文件，原件仍在原位置。';
      });

  LabRecord? get _record =>
      store.records.where((r) => r.id == widget.id).firstOrNull;
  LabStep? get _entry =>
      _record?.steps.where((s) => s.id == widget.stepId).firstOrNull;

  Future<void> _check(InstrumentInfo info, InstrumentScan scan) =>
      _run('正在核对原件…', () async {
        _results.remove(info.batchId);
        final result = await checkInstrumentFiles(scan, progress: _progress);
        _results[info.batchId!] = (
          switch (result) {
            InstrumentCheck.valid => '文件完整，内容与登记一致。',
            InstrumentCheck.missing => '部分文件已移动或缺失，请重新定位。',
            InstrumentCheck.changed => '文件内容有变化，请检查原件或备份。',
            InstrumentCheck.unreadable => '无法读取文件，请检查设备和目录权限。',
          },
          result == InstrumentCheck.valid,
        );
        return null;
      });

  Future<void> _relink(InstrumentInfo info) => _run('请选择包含原件的文件夹…', () async {
    final picked = await _directory('重新定位原件');
    if (picked == null || !mounted) return null;
    await relinkInstrument(store, info, picked, progress: _progress);
    _results[info.batchId!] = ('新位置已核对，文件完整。', true);
    return null;
  });

  Future<void> _open(Directory folder) => _run('正在打开文件夹…', () async {
    if (!p.isAbsolute(folder.path) ||
        await FileSystemEntity.type(folder.path, followLinks: false) !=
            FileSystemEntityType.directory) {
      throw StateError('找不到原件所在的文件夹，请重新定位。');
    }
    await Process.start('explorer.exe', [
      folder.path,
    ], mode: ProcessStartMode.detached);
    return null;
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      final record = _record, entry = _entry;
      final missing =
          (widget.id != null && record == null) ||
          (widget.stepId != null && entry == null);
      final all = [
        for (final r in store.records)
          if (widget.id == null || widget.id == r.id)
            for (final s in r.steps)
              if (s.instrument != null &&
                  (widget.stepId == null || s.id == widget.stepId))
                (r, s),
      ]..sort((a, b) => b.$2.time.compareTo(a.$2.time));
      final matches = all.where((pair) {
        final (r, s) = pair;
        final info = s.instrument!;
        if (_filter != _Filter.all && _filter.name != info.status.name)
          return false;
        return _search.isEmpty ||
            [
              _recordInfo(r),
              s.title,
              s.note,
              info.device,
              info.expectedName,
              info.location,
              ...info.files.map((e) => e.name),
            ].join(' ').toLowerCase().contains(_search);
      }).toList();
      final theme = Theme.of(context);
      return PopScope(
        canPop: _busy == null,
        child: Scaffold(
          appBar: AppBar(
            title: Text(widget.stepId != null ? '归档详情' : '数据归档'),
            automaticallyImplyLeading: _busy == null,
          ),
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1010),
              child: Column(
                children: [
                  if (_busy != null) _Banner(_busy!, working: true),
                  if (_notice != null)
                    _Banner(
                      _notice!,
                      error: _error,
                      onClose: () => setState(() => _notice = null),
                    ),
                  Expanded(
                    child: AbsorbPointer(
                      absorbing: _busy != null,
                      child: ListView.builder(
                        padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
                        itemCount: 1 + matches.length,
                        itemBuilder: (context, i) {
                          if (i > 0) {
                            final (r, s) = matches[i - 1];
                            return _tile(r, s);
                          }
                          if (missing) return const Text('原实验或登记已移除，请返回重新选择。');
                          if (store.records.every(isComparisonGroup))
                            return Center(
                              child: Column(
                                children: [
                                  const SizedBox(height: 40),
                                  const Text('请先新建项目，再归档仪器数据。'),
                                  const SizedBox(height: 16),
                                  FilledButton.icon(
                                    onPressed: () =>
                                        createProject(context, store),
                                    icon: const Icon(Icons.add),
                                    label: const Text('新建项目'),
                                  ),
                                ],
                              ),
                            );
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (record != null) ...[
                                Text(
                                  _recordInfo(record),
                                  style: theme.textTheme.titleMedium,
                                ),
                                if (entry != null)
                                  Text(_stepInfo(record, entry)),
                                const SizedBox(height: 12),
                              ],
                              if (entry?.instrument?.registered != true)
                                _sources(),
                              if (widget.stepId == null) ...[
                                const SizedBox(height: 22),
                                Wrap(
                                  alignment: WrapAlignment.spaceBetween,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  runSpacing: 8,
                                  children: [
                                    Text(
                                      '仪器数据记录 · ' + all.length.toString(),
                                      style: theme.textTheme.titleMedium,
                                    ),
                                    if (record != null)
                                      TextButton.icon(
                                        onPressed: () => editInstrument(
                                          context,
                                          store,
                                          record,
                                        ),
                                        icon: const Icon(Icons.add),
                                        label: const Text('登记仪器数据'),
                                      ),
                                  ],
                                ),
                                if (all.isNotEmpty) ...[
                                  const SizedBox(height: 10),
                                  TextField(
                                    decoration: const InputDecoration(
                                      prefixIcon: Icon(Icons.search),
                                      hintText: '搜索实验、样品、仪器或文件名',
                                    ),
                                    controller: _query,
                                    onChanged: (_) => setState(() {}),
                                  ),
                                  const SizedBox(height: 10),
                                  Wrap(
                                    spacing: 7,
                                    runSpacing: 4,
                                    children: [
                                      for (final v in _Filter.values)
                                        ChoiceChip(
                                          label: Text(v.label),
                                          selected: v == _filter,
                                          onSelected: (_) =>
                                              setState(() => _filter = v),
                                        ),
                                    ],
                                  ),
                                ],
                                if (matches.isEmpty)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 18,
                                    ),
                                    child: Text(
                                      all.isEmpty
                                          ? '手机上登记的仪器数据会在同步后显示在这里。也可以直接从电脑选择文件。'
                                          : '没有符合条件的记录。',
                                    ),
                                  ),
                              ],
                              const SizedBox(height: 10),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );

  Widget _sources() {
    final theme = Theme.of(context), colors = theme.colorScheme;
    final root = instrumentRoot(store);
    Widget mode(
      IconData icon,
      String title,
      String detail,
      List<Widget> actions,
    ) => Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: colors.primary),
              const SizedBox(width: 10),
              Expanded(child: Text(title, style: theme.textTheme.titleMedium)),
            ],
          ),
          const SizedBox(height: 8),
          Text(detail, style: theme.textTheme.bodyMedium),
          const SizedBox(height: 14),
          Wrap(spacing: 8, runSpacing: 6, children: actions),
        ],
      ),
    );
    final copying = mode(
      Icons.drive_folder_upload_outlined,
      '复制归档',
      '适合 U 盘或仪器导出的文件。核对后复制到本机，保留原件。',
      [
        FilledButton.icon(
          onPressed: () => _pick(copy: true, folder: false),
          icon: const Icon(Icons.file_copy_outlined, size: 17),
          label: const Text('选择文件'),
        ),
        OutlinedButton(
          onPressed: () => _pick(copy: true, folder: true),
          child: const Text('选择文件夹'),
        ),
      ],
    );
    final linking = mode(Icons.link, '原位关联', '适合已整理的电脑目录。登记所选文件，不复制。请保留原目录。', [
      OutlinedButton.icon(
        onPressed: () => _pick(copy: false, folder: true),
        icon: const Icon(Icons.folder_open_outlined, size: 18),
        label: const Text('关联已有文件夹'),
      ),
    ]);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, size) => size.maxWidth < 680
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [copying, const SizedBox(height: 10), linking],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: copying),
                    const SizedBox(width: 14),
                    Expanded(child: linking),
                  ],
                ),
        ),
        const SizedBox(height: 12),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SelectableText(
              '复制到　' + (root?.path ?? '请先指定数据根目录'),
              style: theme.textTheme.bodyMedium,
            ),
            TextButton(onPressed: _changeRoot, child: const Text('更改位置')),
          ],
        ),
        Text(
          '原件只保留在电脑上。手机和 .labnote 备份只记录文件信息，请单独备份原始数据。',
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }

  Widget _tile(LabRecord record, LabStep step) {
    final info = step.instrument!;
    final theme = Theme.of(context), colors = theme.colorScheme;
    final local = info.registered ? localInstrumentScan(store, info) : null;
    final check = _results[info.batchId];
    final related = record.steps.where((s) => s.id == info.stepId).firstOrNull;
    final detail = widget.stepId != null;
    final statusColor = info.status == InstrumentStatus.pending
        ? colors.tertiary
        : colors.primary;
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                Text(info.device, style: theme.textTheme.titleMedium),
                Text(
                  info.status.label,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: statusColor,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            if (!detail) Text(_recordInfo(record)),
            Text(
              '适用样品　' + record.scopeLabel(step) + '　·　登记于 ' + _when(step.time),
            ),
            if (info.archivedAt != null)
              Text(
                (info.status == InstrumentStatus.copied ? '归档于 ' : '关联于 ') +
                    _when(info.archivedAt!),
              ),
            if (info.stepId != null)
              Text('关联步骤　' + (related?.title ?? '原步骤已移除')),
            if (info.expectedName.isNotEmpty) Text('登记文件　' + info.expectedName),
            if (info.location.isNotEmpty) Text('存放说明　' + info.location),
            if (step.note.isNotEmpty) Text(step.note),
            if (info.registered) ...[
              const SizedBox(height: 6),
              if (local == null)
                const Text('本机尚未定位原件。请选择原文件夹，核对一致后再关联。')
              else
                SelectableText(
                  local.folder.path,
                  style: theme.textTheme.bodySmall,
                ),
              if (check != null)
                Text(
                  check.$1,
                  style: TextStyle(
                    color: check.$2 ? colors.primary : colors.error,
                  ),
                ),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text(
                  '文件清单 · ' +
                      info.files.length.toString() +
                      ' 个　' +
                      _size(info.totalBytes),
                ),
                children: [
                  SizedBox(
                    height: (info.files.length * 58.0).clamp(58.0, 248.0),
                    child: ListView.builder(
                      primary: false,
                      itemCount: info.files.length,
                      itemBuilder: (context, i) {
                        final f = info.files[i];
                        return ListTile(
                          dense: true,
                          title: Text(local?.files[i].relativePath ?? f.name),
                          subtitle: Text(
                            _size(f.bytes) + ' · ' + f.digest.substring(0, 12),
                          ),
                          contentPadding: EdgeInsets.zero,
                        );
                      },
                    ),
                  ),
                ],
              ),
            ],
            Wrap(
              spacing: 10,
              runSpacing: 6,
              children: [
                if (info.registered) ...[
                  if (local != null) ...[
                    TextButton.icon(
                      onPressed: () => _check(info, local),
                      icon: const Icon(Icons.fact_check_outlined, size: 17),
                      label: const Text('核对原件'),
                    ),
                    TextButton.icon(
                      onPressed: () => _open(local.folder),
                      icon: const Icon(Icons.folder_open_outlined, size: 17),
                      label: const Text('打开所在文件夹'),
                    ),
                  ],
                  TextButton(
                    onPressed: () => _relink(info),
                    child: const Text('重新定位'),
                  ),
                ] else ...[
                  if (!detail)
                    TextButton.icon(
                      icon: const Icon(Icons.folder_open_outlined, size: 17),
                      label: const Text('补充原件'),
                      onPressed: () => openInstrumentDesktop(
                        context,
                        store,
                        record: record,
                        step: step,
                      ),
                    ),
                  TextButton(
                    onPressed: () =>
                        editInstrument(context, store, record, step: step),
                    child: const Text('更正登记'),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner(
    this.text, {
    this.error = false,
    this.working = false,
    this.onClose,
  });
  final String text;
  final bool error, working;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: error ? colors.errorContainer : colors.primaryContainer,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    text,
                    style: TextStyle(
                      color: error
                          ? colors.onErrorContainer
                          : colors.onPrimaryContainer,
                    ),
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (onClose != null)
                  IconButton(
                    onPressed: onClose,
                    icon: const Icon(Icons.close, size: 18),
                    tooltip: '收起提示',
                  ),
              ],
            ),
          ),
          if (working) const LinearProgressIndicator(),
        ],
      ),
    );
  }
}

class _ArchiveReview extends StatefulWidget {
  const _ArchiveReview(
    this.store,
    this.scan,
    this.copy,
    this.record,
    this.pending,
  );
  final LabStore store;
  final InstrumentScan scan;
  final bool copy;
  final LabRecord? record;
  final LabStep? pending;

  @override
  State<_ArchiveReview> createState() => _ArchiveReviewState();
}

class _ArchiveReviewState extends State<_ArchiveReview> {
  final _device = TextEditingController();
  late final List<LabRecord> _records;
  late Set<String> _known;
  late final _selected = widget.scan.files.toSet();
  late InstrumentScan _scan;
  late List<InstrumentMatch> _matches;
  late int _existing;
  LabRecord? _record;
  LabStep? _pending, _related;
  List<String> _ids = [];
  String? _error, _busy;

  @override
  void initState() {
    super.initState();
    _records = widget.store.records
        .where((r) => !isComparisonGroup(r))
        .toList();
    _choose(widget.record, widget.pending);
    _refreshSelection();
  }

  @override
  void dispose() {
    _device.dispose();
    super.dispose();
  }

  void _choose(LabRecord? record, LabStep? pending, {InstrumentMatch? match}) {
    _record = record;
    _pending = pending;
    final info = pending?.instrument;
    _related =
        match?.related ??
        record?.steps
            .where((s) => s.id == info?.stepId && s.instrument == null)
            .firstOrNull;
    _device.text = info?.device ?? match?.device ?? '';
    _ids = (match?.sampleIds ?? pending?.sampleIds ?? <String>[])
        .where((id) => _related?.sampleIds.contains(id) ?? true)
        .toList();
    _error = null;
  }

  void _refreshSelection() {
    _scan = InstrumentScan(
      folder: widget.scan.folder,
      files: widget.scan.files.where(_selected.contains).toList(),
      wholeFolder: widget.scan.wholeFolder,
      skippedCount: widget.scan.skippedCount,
    );
    _known = knownInstrumentDigests(widget.store);
    _existing = _selected.where((f) => _known.contains(f.digest)).length;
    _matches = _selected.isEmpty
        ? []
        : suggestInstrument(widget.store, _scan)
              .where((m) => _records.contains(m.record))
              .where(
                (m) =>
                    widget.record == null || m.record.id == widget.record!.id,
              )
              .where(
                (m) =>
                    widget.pending == null ||
                    m.pending?.id == widget.pending!.id,
              )
              .take(3)
              .toList();
    _error = null;
  }

  String _pendingName(LabStep s) => [
    s.instrument!.device,
    if (s.instrument!.expectedName.isNotEmpty) s.instrument!.expectedName,
    _when(s.time),
  ].join(' · ');

  String get _duplicates => [
    if (_existing > 0) '有 $_existing 个文件已在库中登记',
    if (_scan.duplicateCount > 0)
      '本批有 ' + _scan.duplicateCount.toString() + ' 个文件内容重复',
  ].join('，');

  Future<void> _confirm() async {
    final record = _record;
    final device = _device.text.trim();
    final root = instrumentRoot(widget.store);
    if (_busy != null) return;
    final problem = _selected.isEmpty
        ? '请先勾选本批文件。'
        : record == null
        ? '请先选择对应的实验。'
        : device.isEmpty
        ? '请填写仪器名称。'
        : widget.copy && root == null
        ? '请返回上一步，先指定数据根目录。'
        : null;
    if (problem != null || record == null) {
      setState(() => _error = problem);
      return;
    }
    final scan = _scan, warning = _duplicates;
    final sampleNames = record.participants
        .where((s) => _ids.contains(s.id))
        .map((s) => s.label)
        .join('、');
    final answer = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(widget.copy ? '确认复制归档？' : '确认原位关联？'),
        scrollable: true,
        content: SizedBox(
          width: 460,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _recordInfo(record),
                style: Theme.of(dialog).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              Text(
                '登记　' + (_pending == null ? '新建一条' : _pendingName(_pending!)),
              ),
              Text('仪器　' + device),
              Text(
                '步骤　' +
                    (_related == null ? '不关联步骤' : _stepInfo(record, _related!)),
              ),
              Text('样品　' + (sampleNames.isEmpty ? '待确认' : sampleNames)),
              const Divider(height: 24),
              Text(
                '本批 ' +
                    scan.files.length.toString() +
                    ' 个文件　' +
                    _size(scan.totalBytes),
              ),
              Text('来源　' + scan.folder.path),
              if (widget.copy) ...[
                Text('复制到　' + root!.path),
                const Text('新建独立文件夹，保留原件，同名文件不会覆盖。'),
              ] else
                const Text('只登记本批文件。移动或删除原件会影响访问，后续新增文件需另行登记。'),
              if (warning.isNotEmpty) ...[
                const SizedBox(height: 12),
                _Banner(warning + '。继续将保留重复内容。', error: true),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('返回核对'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(
              warning.isNotEmpty
                  ? '仍然继续'
                  : widget.copy
                  ? '确认复制'
                  : '确认关联',
            ),
          ),
        ],
      ),
    );
    if (answer != true || !mounted) return;
    if (_existing != existingInstrumentCount(widget.store, scan) ||
        (widget.copy && root?.path != instrumentRoot(widget.store)?.path)) {
      setState(() {
        _refreshSelection();
        _error = '归档位置或重复文件有变化，请重新核对。';
      });
      return;
    }
    setState(() {
      _busy = '正在核对原件…';
      _error = null;
    });
    try {
      final saved = await archiveInstrument(
        widget.store,
        record,
        scan,
        copy: widget.copy,
        device: device,
        sampleIds: _ids,
        pending: _pending,
        related: _related,
        allowDuplicates: warning.isNotEmpty,
        progress: (message) {
          if (mounted) setState(() => _busy = message);
        },
      );
      if (mounted) Navigator.pop(context, saved);
    } catch (error) {
      if (mounted)
        setState(() {
          _busy = null;
          _error = _message(error);
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: _busy == null,
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.copy ? '核对复制归档' : '核对原位关联'),
          automaticallyImplyLeading: _busy == null,
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1010),
            child: Column(
              children: [
                if (_busy != null) _Banner(_busy!, working: true),
                if (_error != null)
                  _Banner(
                    _error!,
                    error: true,
                    onClose: () => setState(() => _error = null),
                  ),
                Expanded(
                  child: AbsorbPointer(
                    absorbing: _busy != null,
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(18),
                      child: LayoutBuilder(
                        builder: (context, size) {
                          final files = _files(theme),
                              details = _details(theme);
                          return size.maxWidth < 720
                              ? Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    files,
                                    const Divider(height: 34),
                                    details,
                                  ],
                                )
                              : Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(child: files),
                                    const SizedBox(width: 26),
                                    Expanded(child: details),
                                  ],
                                );
                        },
                      ),
                    ),
                  ),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: SizedBox(
                    width: double.infinity,
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '已选 ' +
                              _selected.length.toString() +
                              ' 个　' +
                              _size(_scan.totalBytes),
                        ),
                        FilledButton(
                          onPressed: _busy == null ? _confirm : null,
                          child: Text(widget.copy ? '复制归档' : '原位关联'),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _files(ThemeData theme) {
    final files = widget.scan.files;
    final all = _selected.length == files.length;
    final skipped = widget.scan.skippedCount;
    final counts = <String, int>{};
    for (final f in _scan.files) {
      counts[f.digest] = (counts[f.digest] ?? 0) + 1;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('1　选择同一批文件', style: theme.textTheme.titleMedium),
        const SizedBox(height: 6),
        SelectableText(
          widget.scan.folder.path,
          style: theme.textTheme.bodySmall,
        ),
        if (skipped > 0) Text('已跳过 $skipped 项不支持或无法登记的内容。'),
        CheckboxListTile(
          value: all ? true : (_selected.isEmpty ? false : null),
          tristate: true,
          title: Text('全选 · ' + files.length.toString() + ' 个文件'),
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: EdgeInsets.zero,
          onChanged: (_) => setState(() {
            if (all) {
              _selected.clear();
            } else {
              _selected.addAll(files);
            }
            _refreshSelection();
          }),
        ),
        Material(
          color: theme.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(14),
          child: SizedBox(
            height: (files.length * 76.0).clamp(76.0, 328.0),
            child: ListView.builder(
              primary: false,
              itemCount: files.length,
              itemBuilder: (context, i) {
                final f = files[i];
                return CheckboxListTile(
                  key: ValueKey(f.relativePath),
                  contentPadding: const EdgeInsets.only(right: 10),
                  value: _selected.contains(f),
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(f.relativePath),
                  subtitle: Text(
                    [
                      _size(f.bytes),
                      _when(f.modified),
                      if ((counts[f.digest] ?? 0) > 1) '本批重复',
                      if (_known.contains(f.digest)) '库内已有',
                    ].join(' · '),
                  ),
                  onChanged: (value) => setState(() {
                    if (value == true) {
                      _selected.add(f);
                    } else {
                      _selected.remove(f);
                    }
                    _refreshSelection();
                  }),
                );
              },
            ),
          ),
        ),
        const SizedBox(height: 10),
        if (_duplicates.isNotEmpty)
          _Banner(_duplicates + '。请核对后再继续。', error: true),
        Text(
          widget.copy ? '同名文件按原目录分开保存，每批新建文件夹。' : '原件保留在当前位置，关联 U 盘后拔出将无法访问。',
        ),
      ],
    );
  }

  Widget _dropdown<T extends Object>(
    String label,
    List<T> options,
    T? value,
    String Function(T) describe,
    ValueChanged<T?> changed, {
    String? none,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: InputDecorator(
        decoration: InputDecoration(labelText: label),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<T>(
            value: value,
            isExpanded: true,
            isDense: true,
            hint: Text(none ?? '请选择实验', overflow: TextOverflow.ellipsis),
            menuMaxHeight: 320,
            items: [
              if (none != null) DropdownMenuItem<T>(child: Text(none)),
              for (final option in options)
                DropdownMenuItem(
                  value: option,
                  child: Tooltip(
                    message: describe(option),
                    child: Text(
                      describe(option),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
            ],
            onChanged: changed,
          ),
        ),
      ),
    );
  }

  Widget _details(ThemeData theme) {
    final r = _record;
    final registrations =
        r?.steps.where((s) => s.instrument?.registered == false).toList() ??
        <LabStep>[];
    final steps =
        r?.steps.where((s) => s.instrument == null).toList() ?? <LabStep>[];
    final matches = _matches.where(
      (m) => m.record != r || m.pending != _pending || _ids.isEmpty,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('2　核对文件归属', style: theme.textTheme.titleMedium),
        const SizedBox(height: 6),
        const Text('同一批文件将归入相同的实验、步骤和样品。归属不同请分批处理。'),
        if (widget.pending == null)
          for (final m in matches)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(
                '推荐　' + _recordInfo(m.record),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                [
                  m.reason,
                  if (m.pending != null) _pendingName(m.pending!),
                  if (m.sampleIds.isNotEmpty)
                    m.record.participants
                        .where((s) => m.sampleIds.contains(s.id))
                        .map((s) => s.label)
                        .join('、'),
                ].join(' · '),
              ),
              trailing: const Icon(Icons.arrow_circle_right_outlined),
              onTap: () =>
                  setState(() => _choose(m.record, m.pending, match: m)),
            ),
        const SizedBox(height: 16),
        if (widget.record == null)
          _dropdown<LabRecord>(
            '实验 *',
            _records,
            r,
            _recordInfo,
            (record) => setState(() => _choose(record, null)),
          )
        else
          Text(_recordInfo(r!), style: theme.textTheme.titleSmall),
        if (r != null) ...[
          const SizedBox(height: 10),
          if (widget.pending != null) ...[
            Text('补充登记　' + _pendingName(widget.pending!)),
            const SizedBox(height: 16),
          ] else if (registrations.isNotEmpty)
            _dropdown<LabStep>(
              '对应登记',
              registrations,
              _pending,
              _pendingName,
              (s) => setState(() => _choose(r, s)),
              none: '新建一条登记',
            ),
          TextField(
            controller: _device,
            decoration: const InputDecoration(
              labelText: '仪器名称 *',
              hintText: '例如 台阶仪',
            ),
          ),
          const SizedBox(height: 16),
          if (steps.isNotEmpty)
            _dropdown<LabStep>(
              '关联步骤',
              steps,
              _related,
              (s) => _stepInfo(r, s),
              (s) => setState(() {
                _related = s;
                if (s != null) _ids = _ids.where(s.sampleIds.contains).toList();
              }),
              none: '不关联步骤',
            ),
          SampleScopePicker(
            record: r,
            selected: _ids,
            allowedIds: _related?.sampleIds,
            onChanged: (ids) => setState(() => _ids = ids),
          ),
          if (_related?.sampleIds.isEmpty == true)
            const Text('关联步骤尚未指定样品，本批文件将暂存到实验。'),
        ],
      ],
    );
  }
}
