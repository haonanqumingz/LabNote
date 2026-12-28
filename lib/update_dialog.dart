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

  Future<void> _run(Future<void> Function() action) async {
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
        _ => '未能连接 GitHub。请检查网络后重试，或复制发布页链接在浏览器打开。',
      };
    } finally {
      if (mounted)
        setState(() {
          busy = false;
          preparing = false;
        });
    }
  }

  Future<void> _download() => _run(() async {
    final release = update!;
    message = '正在下载，完成后将核对文件大小和 SHA-256…';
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
    });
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
  });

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
              if (!busy &&
                  release != null &&
                  archive == null &&
                  release.notes.isNotEmpty) ...[
                const Divider(height: 28),
                Text(release.notes),
              ],
              const Divider(height: 28),
              Text(
                '仅访问 GitHub 上的 LabNote 正式版，不上传实验数据。',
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
                  ? _download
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
