import 'dart:io';
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'backup.dart';
import 'media_health.dart';
import 'device_files.dart';
import 'lab_platform.dart';
import 'model.dart';
import 'update_dialog.dart';

/// Mobile file pickers return a private copy, released by the caller.
Future<File?> pickBackupFile() async {
  if (LabPlatform.current.mobile) return DeviceFiles.current.importBackup();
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

class _HarmonyInvite extends StatelessWidget {
  const _HarmonyInvite();

  Future<void> _copyTemplate(BuildContext context) async {
    const template = 'LabNote v$labNoteVersion\n\n操作步骤\n\n预期结果\n\n实际结果\n';
    String message;
    try {
      await Clipboard.setData(const ClipboardData(text: template));
      message = '已复制空白模板，请填好后再发给邀请人。';
    } on Exception {
      message = '未能复制，请手动写下操作步骤、预期结果和实际结果。';
    }
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final heading = Theme.of(context).textTheme.titleMedium;
    return Scaffold(
      appBar: AppBar(title: const Text('邀请测试说明')),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 36),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('LabNote v$labNoteVersion · 鸿蒙', style: heading),
                  const SizedBox(height: 8),
                  const Text(
                    '请只用虚构记录试用。已有数据时，先点「备份全部实验」，把备份存到应用外，再用「仅校验备份」检查。',
                  ),
                  const SizedBox(height: 20),
                  Text('试用步骤', style: heading),
                  const SizedBox(height: 8),
                  const Text(
                    '1. 点「新建项目」，创建测试项目并添加虚构样品。\n'
                    '2. 打开样品写一条「随记」，试拍一张空白纸。重新打开应用，核对记录和照片是否在原样品中。\n'
                    '3. 回到「备份与恢复」，导出并校验新的 .labnote 文件。',
                  ),
                  const SizedBox(height: 20),
                  Text('数据与权限', style: heading),
                  const SizedBox(height: 8),
                  const Text('实验保存在本机。拍照、选图和选择文件由系统处理。录音时才申请麦克风权限，可跳过语音测试。'),
                  const SizedBox(height: 8),
                  const Text(
                    '网络用于局域网同步。配对会合并两端的全部实验和附件。请只用自己的测试电脑，已有真实记录时请跳过配对。',
                  ),
                  const SizedBox(height: 20),
                  Text('反馈问题', style: heading),
                  const SizedBox(height: 8),
                  const Text(
                    '请写下操作步骤、预期结果和实际结果。发送截图前，请遮住实验内容、配对码和二维码。请勿发送备份文件。',
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: () => _copyTemplate(context),
                    icon: const Icon(Icons.copy_outlined),
                    label: const Text('复制空白反馈模板'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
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
    if (!LabPlatform.current.mobile) {
      final file = await createBackup(store, store.backupDirectory!);
      store.reportBackup('最近一次手动备份已完成。');
      return '已生成完整备份\n${file.path}';
    }
    final cache = await (await DeviceFiles.current.cache()).createTemp(
      'labnote-export-',
    );
    try {
      final file = await createBackup(store, cache);
      if (!await DeviceFiles.current.exportBackup(file)) return null;
      return '备份已保存到所选位置。可用「仅校验备份」检查保存的文件。';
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
        if (LabPlatform.current.mobile) temporary = selected;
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
      Set<String> libraryIds() => {
        for (final kind in FlowKind.values)
          for (final item in store.library(kind)) item.id,
      };
      final before = libraryIds();
      final count = await restoreBackup(store, selected);
      final imported = libraryIds().difference(before).length;
      if (imported > 0)
        return '已恢复 $count 项实验、$imported 个 Flow 库条目，请到项目和 Flow 库查看。';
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
          actions: [
            if (LabPlatform.current == LabPlatform.android ||
                LabPlatform.current.desktop)
              TextButton(
                onPressed: _busy ? null : () => checkForUpdates(context),
                child: const Text('检查更新'),
              ),
          ],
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
                  if (LabPlatform.current == LabPlatform.harmony)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.help_outline),
                      title: const Text('邀请测试说明'),
                      trailing: const Icon(Icons.chevron_right),
                      enabled: !_busy,
                      onTap: () => Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => const _HarmonyInvite(),
                        ),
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
