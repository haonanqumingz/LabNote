import 'dart:io';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'lab_platform.dart';

/// The mobile pickers return a private copy. Never expose the user's original
/// to the cleanup performed after a restore, a check or a migration.
class DeviceFiles {
  const DeviceFiles(this.platform);
  final LabPlatform platform;
  static DeviceFiles get current => DeviceFiles(LabPlatform.current);
  static const _files = MethodChannel('org.labnote/backup');
  static const _paths = MethodChannel('org.labnote/paths');

  Future<Directory> _harmonyDirectory(String kind) async {
    final path = await _paths.invokeMethod<String>(kind);
    if (path == null ||
        !p.isAbsolute(path) ||
        !await Directory(path).exists()) {
      throw StateError('无法打开应用存储目录。请检查剩余空间和系统权限。');
    }
    return Directory(path);
  }

  Future<Directory> support() => platform == LabPlatform.harmony
      ? _harmonyDirectory('support')
      : getApplicationSupportDirectory();

  Future<Directory> cache() => platform == LabPlatform.harmony
      ? _harmonyDirectory('temporary')
      : getTemporaryDirectory();

  Future<File?> importBackup() async {
    final directory = await cache();
    final path = await _files.invokeMethod<String>('open');
    if (path == null) return null;
    final file = File(path);
    if (!p.isAbsolute(path) ||
        !RegExp(
          r'^labnote-import-[a-zA-Z0-9_-]+\.labnote$',
        ).hasMatch(p.basename(path)) ||
        await FileSystemEntity.type(path, followLinks: false) !=
            FileSystemEntityType.file ||
        !p.equals(
          await file.parent.resolveSymbolicLinks(),
          await directory.resolveSymbolicLinks(),
        )) {
      throw const FormatException('未能获取备份的临时副本。请重新选取文件。');
    }
    return file;
  }

  Future<bool> exportBackup(File file) async =>
      await _files.invokeMethod<String>('save', file.path) != null;

  Future<bool> exportReport(File file, {bool replace = false}) async =>
      await _files.invokeMethod<String>(
        replace ? 'replaceReport' : 'saveReport',
        file.path,
      ) !=
      null;
}
