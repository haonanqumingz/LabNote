import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'lab_platform.dart';
import 'model.dart';
import 'updates.dart';

Future<void> checkForUpdates(BuildContext context) {
  final client = GitHubUpdates();
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => UpdateDialog(client: client),
  );
}

class UpdateDialog extends StatefulWidget {
  const UpdateDialog({super.key, required this.client});
  final GitHubUpdates client;

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  final android = LabPlatform.current == LabPlatform.android;
  ReleaseUpdate? update;
  File? archive;
  File? exe;
  bool busy = true, failed = false, preparing = false;
  double? progress;
  String message = '正在从 GitHub 检查正式版…';

  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void dispose() {
    widget.client.close();
    super.dispose();
  }

  Future<void> _check() => _run(() async {
    update = await widget.client.check(
      installed: labNoteVersion,
      android: android,
    );
    message = update == null
        ? '当前已是最新版本。'
        : '建议先保存并备份实验。' +
              (android ? '更新时保留原应用，按系统提示覆盖安装。' : '将新版解压到下载文件夹，旧版程序和实验库会保留。');
  });

  Future<void> _run(
    Future<void> Function() action, {
    bool mirror = false,
  }) async {
    setState(() {
      busy = true;
      failed = false;
      progress = null;
      if (update == null) message = '正在从 GitHub 检查正式版…';
    });
    try {
      await action();
    } catch (e) {
      failed = true;
      message = switch (e) {
        FormatException() => e.source == null ? e.message : '无法解析 GitHub 发布信息。',
        FileSystemException() =>
          archive == null
              ? '请检查剩余空间和文件夹权限。'
              : '请在下载文件夹中手动解压已校验的 ZIP。\n${archive!.path}',
        PlatformException() => e.message ?? '无法打开安装程序，请保留原应用。',
        _ when update == null => '无法从 GitHub 获取版本信息。请检查网络后重试，或复制发布页链接。',
        _ when archive != null => '无法打开安装文件，请手动打开或稍后再试。',
        _ when mirror => '备用线路下载中断。可以重试，或点「下载更新」使用 GitHub 直连。',
        _ => '已找到新版，但 GitHub 直连下载失败。请试试「备用下载」。',
      };
    } finally {
      if (mounted)
        setState(() {
          busy = false;
          preparing = false;
        });
    }
  }

  Future<void> _download({bool mirror = false}) => _run(() async {
    final release = update!;
    message = mirror
        ? '正在通过 $mirrorHost 下载，完成后将校验安装包…'
        : '正在从 GitHub 下载，完成后将校验安装包…';
    final Directory folder;
    if (android) {
      folder = await Directory(
        p.join((await getTemporaryDirectory()).path, 'labnote-updates'),
      ).create(recursive: true);
      final cached = File(p.join(folder.path, release.name));
      if (await cached.exists()) {
        if (await release.verifies(cached)) {
          archive = cached;
        } else {
          await cached.delete();
        }
      }
    } else {
      final downloads = await getDownloadsDirectory();
      if (downloads == null) throw const FileSystemException('下载目录不可用');
      folder = await downloads.createTemp('LabNote-${release.version}-');
    }
    if (!mounted) return;
    archive ??= await widget.client.download(release, folder, (received) {
      final value = received / release.bytes;
      if (mounted &&
          (progress == null || value - progress! >= 0.01 || value == 1))
        setState(() => progress = value);
    }, mirror: mirror);
    if (!mounted) return;
    if (android) {
      message = '安装包已校验。点「安装更新」，在系统提示中确认。请勿卸载旧版。';
    } else {
      setState(() {
        preparing = true;
        progress = null;
        message = '正在解压新版…';
      });
      exe = await unpackWindows(release, archive!);
      message =
          '新版已准备好。打开文件夹，退出当前 LabNote 后双击新版 LabNote.exe。以后从这个目录启动。\n${exe!.parent.path}';
    }
  }, mirror: mirror);

  Future<void> _install() => _run(() async {
    preparing = true;
    if (!await update!.verifies(archive!)) {
      archive = null;
      exe = null;
      throw const FormatException('安装文件已变化，请重新下载。');
    }
    if (!mounted) return;
    if (!android) {
      await Process.start('explorer.exe', [
        '/select,',
        (exe ?? archive!).path,
      ], mode: ProcessStartMode.detached);
      return;
    }
    final settings = await const MethodChannel(
      'org.labnote/update',
    ).invokeMethod<bool>('install', archive!.path);
    message = settings == true
        ? '如需更新，请仅为 LabNote 允许安装应用，返回后再点「安装更新」。'
        : '请在系统安装界面确认更新。若提示签名冲突，请取消并保留旧版。';
  });

  @override
  Widget build(BuildContext context) {
    final release = update;
    return PopScope(
      canPop: !preparing,
      child: AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        title: Text(release == null ? '检查更新' : '发现新版 v${release.version}'),
        scrollable: true,
        content: SizedBox(
          width: 430,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '当前 v$labNoteVersion' +
                    (release == null
                        ? ''
                        : '  ·  ${(release.bytes / 1048576).toStringAsFixed(1)} MiB'),
              ),
              const SizedBox(height: 12),
              if (busy) ...[
                LinearProgressIndicator(value: progress),
                const SizedBox(height: 10),
              ],
              Text(
                message,
                style: failed
                    ? TextStyle(color: Theme.of(context).colorScheme.error)
                    : null,
              ),
              if (!busy && release != null && archive == null) ...[
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: () => _download(mirror: true),
                  icon: const Icon(Icons.alt_route, size: 18),
                  label: const Text('备用下载'),
                ),
                const SizedBox(height: 6),
                Text(
                  '「下载更新」直连 GitHub。备用下载由第三方 $mirrorHost 转发公开安装包。两条线路都按 GitHub 公布的大小和 SHA-256 校验。',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              if (!busy &&
                  !failed &&
                  release != null &&
                  archive == null &&
                  release.notes.isNotEmpty) ...[
                const Divider(height: 28),
                Text(release.notes),
              ],
              const Divider(height: 28),
              Text(
                '从 GitHub 检查正式版，不上传实验数据。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (failed)
                TextButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(
                      const ClipboardData(text: releasePage),
                    );
                    if (context.mounted)
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('已复制 GitHub 发布页链接')),
                      );
                  },
                  icon: const Icon(Icons.copy, size: 16),
                  label: const Text('复制发布页链接'),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: preparing ? null : () => Navigator.pop(context),
            child: Text(busy ? '取消' : '关闭'),
          ),
          if (!busy && (failed || release != null))
            FilledButton(
              onPressed: release == null
                  ? _check
                  : archive == null
                  ? () => _download()
                  : _install,
              child: Text(
                release == null
                    ? '重试'
                    : archive == null
                    ? '下载更新'
                    : android
                    ? '安装更新'
                    : '打开文件夹',
              ),
            ),
        ],
      ),
    );
  }
}
