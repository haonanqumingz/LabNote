import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'instrument_archive.dart';
import 'instrument_desktop.dart' show openInstrumentDesktop;
import 'instrument_io.dart';
import 'lab_platform.dart';
import 'model.dart';
import 'trash.dart' show deleteStep;

/// Links belong to the saved execution and the current sample, even when
/// multiple samples share the same process or a task has been repeated.
class StepFiles extends StatefulWidget {
  const StepFiles({
    super.key,
    required this.store,
    required this.recordId,
    required this.stepId,
    required this.sampleId,
  });

  final LabStore store;
  final String recordId, stepId, sampleId;

  @override
  State<StepFiles> createState() => _StepFilesState();
}

class _StepFilesState extends State<StepFiles> {
  static const _drops = MethodChannel('org.labnote/step-files');
  final _desktop = LabPlatform.current.desktop;
  String? _progress, _error;
  bool _dropsEnabled = false;
  LabStore get store => widget.store;
  LabRecord? get _record =>
      store.records.where((r) => r.id == widget.recordId).firstOrNull;
  LabStep? _parent(LabRecord r) => r.steps
      .where(
        (s) => s.id == widget.stepId && s.sampleIds.contains(widget.sampleId),
      )
      .firstOrNull;

  @override
  void initState() {
    super.initState();
    if (_desktop) {
      _drops.setMethodCallHandler((call) async {
        if (call.method != 'drop' ||
            !mounted ||
            ModalRoute.of(context)?.isCurrent != true)
          return;
        await _add(dropped: List<String>.from(call.arguments));
      });
      _enableDrops(true);
    }
  }

  Future<void> _enableDrops(bool enabled) async {
    try {
      await _drops.invokeMethod<void>('acceptDrops', enabled);
      if (mounted && enabled) setState(() => _dropsEnabled = true);
    } on MissingPluginException {
      // The file pickers are also available without the Windows runner.
    } on PlatformException {
      if (mounted && enabled) setState(() => _dropsEnabled = false);
    }
  }

  @override
  void dispose() {
    if (_desktop) {
      _drops.setMethodCallHandler(null);
      _enableDrops(false);
    }
    super.dispose();
  }

  void _report(String text) {
    if (mounted) setState(() => _progress = text);
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (_progress != null) return;
    setState(() {
      _error = null;
      _progress = '正在处理…';
    });
    try {
      await operation();
    } catch (e) {
      if (mounted)
        setState(
          () => _error = e is FormatException ? e.message : e.toString(),
        );
    } finally {
      if (mounted) setState(() => _progress = null);
    }
  }

  Future<List<String>> _pick(bool folder) async {
    final picker = FileSelectorPlatform.instance;
    if (folder) {
      final path = await picker.getDirectoryPathWithOptions(
        const FileDialogOptions(
          confirmButtonText: '选择文件夹',
          canCreateDirectories: false,
        ),
      );
      return [if (path != null && path.isNotEmpty) path];
    }
    final files = await picker.openFiles(confirmButtonText: '选择文件');
    return [for (final file in files) file.path];
  }

  Future<void> _add({bool folder = false, List<String>? dropped}) => _run(
    () async {
      final record = _record;
      final parent = record == null ? null : _parent(record);
      if (record == null || parent == null) throw StateError('原工艺已移除，请返回样品核对。');
      final sample = record.participants.firstWhere(
        (s) => s.id == widget.sampleId,
      );
      final paths = dropped ?? await _pick(folder);
      if (!mounted || paths.isEmpty) return;
      if (paths.length > 1) {
        for (final path in paths) {
          if (await FileSystemEntity.type(path, followLinks: false) ==
              FileSystemEntityType.directory) {
            throw const FormatException('请每次拖入一个文件夹，或同时拖入多个文件。');
          }
        }
      }
      final scan = await scanForArchive(store, paths, progress: _report);
      if (!mounted) return;
      final duplicate =
          scan.duplicateCount > 0 || existingInstrumentCount(store, scan) > 0;
      final copy = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          scrollable: true,
          title: const Text('确认关联文件'),
          content: SizedBox(
            width: 440,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${record.project}  /  ${sample.label}  /  ${parent.title}',
                  style: Theme.of(c).textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                Text('${scan.files.length} 个文件 · ${scan.folder.path}'),
                const SizedBox(height: 6),
                for (final file in scan.files.take(6))
                  Text(
                    file.relativePath,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                if (scan.files.length > 6)
                  ExpansionTile(
                    title: Text('另外 ${scan.files.length - 6} 个文件'),
                    children: [
                      for (final file in scan.files.skip(6))
                        Text(file.relativePath),
                    ],
                  ),
                if (scan.skippedCount > 0)
                  Text('已跳过 ${scan.skippedCount} 项空文件、链接或不支持的格式。'),
                if (duplicate)
                  Text(
                    '发现重复内容，请核对是否仍要关联。',
                    style: TextStyle(color: Theme.of(c).colorScheme.error),
                  ),
                const SizedBox(height: 14),
                const Text('原位关联会保留现有位置。来自 U 盘的文件建议复制归档，再拔出 U 盘。手机仅同步文件清单。'),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('取消'),
            ),
            if (instrumentRoot(store) != null)
              OutlinedButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Text('复制归档'),
              ),
            FilledButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('原位关联'),
            ),
          ],
        ),
      );
      if (copy == null || !mounted) return;
      final label = scan.wholeFolder ? '关联文件夹' : '关联文件';
      await archiveInstrument(
        store,
        record,
        scan,
        copy: copy,
        device: label,
        sampleIds: [widget.sampleId],
        related: parent,
        title: '${parent.title} · $label',
        allowDuplicates: duplicate,
        progress: _report,
      );
    },
  );

  Future<void> _open(InstrumentScan scan, [ScannedFile? file]) =>
      _run(() async {
        final path = await verifiedOriginalPath(scan, file);
        if (mounted) {
          await Process.start('explorer.exe', [
            path,
          ], mode: ProcessStartMode.detached);
        }
      });

  Widget _group(LabRecord record, LabStep entry) {
    final info = entry.instrument!;
    final local = _desktop ? localInstrumentScan(store, info) : null;
    final names = info.files;
    final folder = local?.wholeFolder == true;
    final single = !folder && names.length == 1;
    final title = single
        ? names.single.name
        : '${folder ? p.basename(local!.folder.path) : info.device} · ${names.length} 个文件';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(
            single ? Icons.insert_drive_file_outlined : Icons.folder_outlined,
          ),
          title: Text(title),
          subtitle: Text(
            !_desktop
                ? '原件保存在电脑上'
                : local == null
                ? '本机尚未定位原件'
                : local.folder.path,
          ),
          onTap: local == null
              ? null
              : () => _open(local, single ? local.files.single : null),
          trailing: !_desktop
              ? null
              : PopupMenuButton<String>(
                  tooltip: '文件操作',
                  onSelected: (action) async {
                    if (action == 'manage') {
                      await openInstrumentDesktop(
                        context,
                        store,
                        record: record,
                        step: entry,
                      );
                    } else if (action == 'folder' && local != null) {
                      await _open(local);
                    } else if (action == 'unlink') {
                      await deleteStep(context, store, record, entry);
                    }
                  },
                  itemBuilder: (_) => [
                    if (local != null)
                      const PopupMenuItem(
                        value: 'folder',
                        child: Text('打开文件夹'),
                      ),
                    const PopupMenuItem(
                      value: 'manage',
                      child: Text('核对或重新定位'),
                    ),
                    const PopupMenuItem(value: 'unlink', child: Text('移除关联记录')),
                  ],
                ),
        ),
        if (!single)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('文件清单'),
            children: [
              for (final (i, file) in names.indexed)
                ListTile(
                  title: Text(local?.files[i].relativePath ?? file.name),
                  onTap: local == null
                      ? null
                      : () => _open(local, local.files[i]),
                  trailing: local == null
                      ? null
                      : const Icon(Icons.open_in_new, size: 16),
                ),
            ],
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (_, _) {
      final record = _record;
      if (record == null || _parent(record) == null)
        return const SizedBox.shrink();
      final groups = record.steps
          .where(
            (s) =>
                s.instrument?.registered == true &&
                s.instrument!.stepId == widget.stepId &&
                s.sampleIds.contains(widget.sampleId),
          )
          .toList();
      if (!_desktop && groups.isEmpty) return const SizedBox.shrink();
      return PopScope(
        canPop: _progress == null,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Divider(height: 24),
            Text('关联文件', style: Theme.of(context).textTheme.titleSmall),
            for (final group in groups) _group(record, group),
            if (_desktop) ...[
              Wrap(
                spacing: 10,
                children: [
                  TextButton.icon(
                    onPressed: _progress != null ? null : () => _add(),
                    icon: const Icon(Icons.attach_file, size: 18),
                    label: const Text('添加文件'),
                  ),
                  TextButton.icon(
                    onPressed: _progress != null
                        ? null
                        : () => _add(folder: true),
                    icon: const Icon(
                      Icons.create_new_folder_outlined,
                      size: 18,
                    ),
                    label: const Text('关联文件夹'),
                  ),
                ],
              ),
              if (_dropsEnabled) const Text('也可将文件或一个文件夹拖到此窗口。'),
              if (_progress != null) Text(_progress!),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ],
        ),
      );
    },
  );
}
