import 'dart:io';
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'backup.dart';
import 'media_health.dart';
import 'model.dart';

const _channel = MethodChannel('org.labnote/backup');

/// Android returns a private temporary copy. The caller releases it after use.
Future<File?> pickBackupFile() async {
  if (Platform.isAndroid) {
    final path = await _channel.invokeMethod<String>('open');
    return path == null ? null : File(path);
  }
  final file = await FileSelectorPlatform.instance.openFile(
    acceptedTypeGroups: const [
      XTypeGroup(label: 'LabNote 备份', extensions: ['labnote']),
    ],
    confirmButtonText: '选择备份',
  );
  return file == null ? null : File(file.path);
}

Future<void> openBackups(BuildContext context, LabStore store) async {
  await Navigator.of(
    context,
  ).push<void>(MaterialPageRoute(builder: (_) => _Backups(store)));
}

class _Backups extends StatefulWidget {
  const _Backups(this.store);
  final LabStore store;
  @override
  State<_Backups> createState() => _BackupsState();
}

class _BackupsState extends State<_Backups> {
  LabStore get store => widget.store;
  bool _busy = false;
  bool _error = false;
  String? _message;
  List<File> _files = [];
  String? _scanError;

  @override
  void initState() {
    super.initState();
    _refresh();
    store.addListener(_refresh);
  }

  @override
  void dispose() {
    store.removeListener(_refresh);
    super.dispose();
  }

  Future<void> _refresh() async {
    final folder = store.backupDirectory;
    if (folder == null) return;
    final files = <File>[];
    String? issue;
    try {
      if (await folder.exists()) {
        await for (final file in folder.list(followLinks: false)) {
          if (file is File && file.path.toLowerCase().endsWith('.labnote'))
            files.add(file);
        }
        final time = {for (final f in files) f: f.lastModifiedSync()};
        files.sort((a, b) => time[b]!.compareTo(time[a]!));
      }
    } on FileSystemException {
      issue = '无法读取备份文件夹，请检查移动硬盘是否已接入。';
    }
    if (!mounted || folder.path != store.backupDirectory?.path) return;
    setState(() {
      _files = files.take(5).toList();
      _scanError = issue;
    });
  }

  Future<void> _run(Future<String?> Function() operation) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
      _error = false;
    });
    try {
      _message = await operation();
    } catch (e) {
      _error = true;
      _message = switch (e) {
        FormatException() => '校验未通过。${e.message}',
        StateError() => e.message,
        PlatformException() => e.message ?? '无法打开所选文件。',
        _ => '操作未完成。请检查原始附件、可用空间和文件夹权限，再重试。',
      };
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        await _refresh();
      }
    }
  }

  Future<String?> _backup() async {
    if (!Platform.isAndroid) {
      final file = await createBackup(store, store.backupDirectory!);
      store.reportBackup('最近一次手动备份已完成。');
      return '已生成完整备份\n${file.path}';
    }
    final cache = await (await getTemporaryDirectory()).createTemp(
      'labnote-export-',
    );
    try {
      final file = await createBackup(store, cache);
      final name = await _channel.invokeMethod<String>('save', file.path);
      return name == null ? null : '备份已保存到所选位置。可用「仅校验备份」检查保存的文件。';
    } finally {
      await cache.delete(recursive: true);
    }
  }

  Future<String?> _readSelection({
    File? selected,
    bool verifyOnly = false,
  }) async {
    File? temporary;
    try {
      if (selected == null) {
        selected = await pickBackupFile();
        if (selected == null) return null;
        if (Platform.isAndroid) temporary = selected;
      }
      if (!mounted) return null;
      if (verifyOnly) {
        final result = await verifyBackup(selected);
        return '校验通过，未修改本机实验库。\n'
            '${result.records} 项实验（含回收站）、${result.history} 个历史版本、${result.attachments} 份附件。\n'
            '已核对文件结构、记录和附件内容，未试恢复或播放媒体。';
      }
      final yes = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('从备份恢复？'),
          scrollable: true,
          content: Text(
            '${temporary == null ? "${p.basename(selected!.path)}\n\n" : ""}将先校验备份，再合并到本机。相同版本会跳过，内容不同的实验会另存副本。现有实验和配对信息会保留。下次同步时，新增内容会传到配对设备。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('校验并恢复'),
            ),
          ],
        ),
      );
      if (yes != true) return null;
      final existing = store.customTemplates.keys.toSet();
      final count = await restoreBackup(store, selected);
      final added = store.customTemplates.keys
          .where((key) => !existing.contains(key))
          .length;
      if (added > 0) return '已恢复 $count 项实验、$added 个模板，请到实验列表和工艺模板中查看。';
      return count == 0 ? '备份已校验，没有需要新增的实验。' : '已恢复 $count 项实验，请在实验列表和回收站查看。';
    } finally {
      if (temporary != null && await temporary.exists())
        await temporary.delete();
    }
  }

  Future<String?> _chooseFolder() async {
    final picked = await FileSelectorPlatform.instance
        .getDirectoryPathWithOptions(
          const FileDialogOptions(
            confirmButtonText: '用作备份位置',
            canCreateDirectories: true,
          ),
        );
    if (picked == null) return null;
    final folder = Directory(picked);
    if (!await folder.exists()) throw StateError('选中的目录不可用。');
    store.setBackupDirectory(folder);
    return '已选择新目录。原来的备份仍在原处。';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final folder = store.backupDirectory;
    final last = store.lastSynced;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('备份与恢复'),
          automaticallyImplyLeading: !_busy,
        ),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 36),
                children: [
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.inventory_2_outlined),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                '本机实验库',
                                style: theme.textTheme.titleMedium,
                              ),
                            ),
                            const Text('v$labNoteVersion'),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Text(
                          '${store.records.length} 项实验　·　回收站 ${store.trashCount} 项',
                        ),
                        Text(
                          last == null
                              ? '尚无成功同步记录'
                              : '上次同步　${last.toString().substring(0, 16)}',
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    '备份包含已保存的实验、自定义模板、原始附件、回收站及本机历史版本。仪器数据仅含登记信息与文件清单，电脑上的原件和关联文件夹请另行备份。草稿和配对信息仅留在本机。',
                  ),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    onPressed: _busy ? null : () => _run(_backup),
                    icon: const Icon(Icons.save_alt),
                    label: const Text('备份全部实验'),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : () => _run(_readSelection),
                    icon: const Icon(Icons.settings_backup_restore),
                    label: const Text('从备份恢复'),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: _busy
                        ? null
                        : () => _run(() => _readSelection(verifyOnly: true)),
                    icon: const Icon(Icons.fact_check_outlined),
                    label: const Text('仅校验备份'),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: _busy
                        ? null
                        : () => openMediaHealth(context, store),
                    icon: const Icon(Icons.attach_file),
                    label: const Text('检查本机附件'),
                  ),
                  if (_busy) ...[
                    const SizedBox(height: 14),
                    const LinearProgressIndicator(),
                    const Text('正在处理，请保持应用打开…'),
                  ],
                  if (_message != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 14),
                      child: SelectableText(
                        _message!,
                        style: TextStyle(
                          color: _error
                              ? theme.colorScheme.error
                              : theme.colorScheme.primary,
                        ),
                      ),
                    ),
                  if (folder != null) ...[
                    const Divider(height: 36),
                    Text('电脑自动备份', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 6),
                    const Text('软件运行期间，实验库有变动时每天自动保存一份。当天后续改动可随时手动备份。'),
                    const SizedBox(height: 10),
                    SelectableText(
                      folder.path,
                      style: theme.textTheme.bodySmall,
                    ),
                    Wrap(
                      spacing: 10,
                      children: [
                        TextButton(
                          onPressed: _busy ? null : () => _run(_chooseFolder),
                          child: const Text('更改备份位置'),
                        ),
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => _run(() async {
                                  await folder.create(recursive: true);
                                  await Process.start('explorer.exe', [
                                    folder.path,
                                  ], mode: ProcessStartMode.detached);
                                  return null;
                                }),
                          child: const Text('打开文件夹'),
                        ),
                      ],
                    ),
                    if (store.backupMessage != null)
                      Text(
                        store.backupMessage!,
                        style: TextStyle(
                          color: store.backupError
                              ? theme.colorScheme.error
                              : null,
                        ),
                      ),
                    const Divider(height: 32),
                    Text('最近的备份', style: theme.textTheme.titleMedium),
                    if (_scanError != null)
                      Text(_scanError!)
                    else if (_files.isEmpty)
                      const Text('这个文件夹中还没有备份。')
                    else
                      for (final f in _files)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            p.basename(f.path),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: TextButton(
                            onPressed: _busy
                                ? null
                                : () => _run(() => _readSelection(selected: f)),
                            child: const Text('恢复'),
                          ),
                        ),
                  ] else ...[
                    const Divider(height: 36),
                    const Text(
                      '换手机时，将 .labnote 备份文件复制到新手机，再选择「从备份恢复」。卸载前先在另一台设备核对备份。',
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
