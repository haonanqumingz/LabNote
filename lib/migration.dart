import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'model.dart';
import 'backup.dart';

const _database = 'labnote.db';

class UpgradeMediaIssue extends StateError {
  UpgradeMediaIssue(int count)
    : super('旧实验库有 $count 个附件缺失或损坏。可选择包含这些原件的完整备份，补齐升级副本。旧库保留，备份中的其他记录不会导入。');
}

/// Always stage from the most recent generation, leaving earlier stores intact.
Future<LabStore> openApplicationNotebook(
  Directory base, {
  Directory? archiveDir,
  void Function(String)? progress,
  File? repairBackup,
}) async {
  await base.create(recursive: true);
  final v6 = Directory(p.join(base.path, 'notebook-v6'));
  final v7 = Directory(p.join(base.path, 'notebook-v7'));
  final v8 = Directory(p.join(base.path, 'notebook-v8'));
  final previous = await v8.exists()
      ? v8
      : await v7.exists()
      ? v7
      : await v6.exists()
      ? v6
      : Directory(p.join(base.path, 'notebook-v5'));
  final old = await previous.exists()
      ? previous
      : Directory(p.join(base.path, 'notebook'));
  final target = Directory(p.join(base.path, 'notebook-v$notebookSchema'));
  if (await target.exists()) {
    if (!await File(p.join(target.path, _database)).exists()) {
      throw StateError('新版目录缺少实验库，已停止打开。请保留新旧目录并检查文件。');
    }
  } else {
    final staging = await base.createTemp('.labnote-upgrade-');
    try {
      if (await File(p.join(old.path, _database)).exists()) {
        progress?.call('正在制作旧版实验库副本，请保持应用打开。');
        await _copyNotebook(old, staging, progress, repairBackup);
      } else {
        if (old == previous ||
            (await old.exists() && !await old.list().isEmpty)) {
          throw StateError('旧版目录中找不到实验库，已保留现有文件，请先检查。');
        }
        (await LabStore.open(staging)).dispose();
      }
      if (await target.exists()) throw StateError('另一个窗口已完成升级，请重新打开。');
      // Same-volume rename is the only point at which a new notebook goes live.
      await staging.rename(target.path);
    } finally {
      if (await staging.exists()) await staging.delete(recursive: true);
    }
  }
  return LabStore.open(target, archiveDir: archiveDir);
}

Future<void> _copyNotebook(
  Directory old,
  Directory staging,
  void Function(String)? progress,
  File? repairBackup,
) async {
  final source = sqlite3.open(
    p.join(old.path, _database),
    mode: OpenMode.readOnly,
  );
  try {
    final start = source.select('PRAGMA data_version').single.values.first;
    final destination = sqlite3.open(p.join(staging.path, _database));
    try {
      await source.backup(destination, nPage: 256).drain<void>();
      if (destination.select('PRAGMA quick_check').single.values.first !=
          'ok') {
        throw const FormatException('旧版数据库检查未通过。');
      }
    } finally {
      destination.close();
    }
    final tables = source
        .select("SELECT name FROM sqlite_master WHERE type='table'")
        .map((r) => r['name'])
        .toSet();
    if (!tables.containsAll(['records', 'settings']))
      throw const FormatException('旧实验库结构不完整。');
    final store = await LabStore.open(staging);
    try {
      final data = store.backupData();
      final names = LabStore.validateBackupMetadata(data);
      for (final table in ['records', 'history']) {
        final rows = tables.contains(table)
            ? source.select('SELECT content FROM $table ORDER BY rowid')
            : const [];
        final migrated = {
          for (final item in (data[table] as List))
            (item['id'], item['revision']): item,
        };
        if (rows.length != migrated.length)
          throw const FormatException('升级后版本数量不一致。');
        for (final row in rows) {
          final record = LabRecord.fromJson(jsonDecode(row['content']));
          if (jsonEncode(record.toJson()) !=
              jsonEncode(migrated[(record.id, record.revision)])) {
            throw const FormatException('升级后实验内容或顺序不一致。');
          }
        }
      }
      final files = <File>[];
      await for (final item in old.list(followLinks: false)) {
        final name = p.basename(item.path);
        if (item is Directory && (name == 'media' || name == 'damaged')) {
          await for (final file in item.list(followLinks: false)) {
            if (file is File && !file.path.endsWith('.part')) files.add(file);
          }
        } else if (item is File &&
            (name == '.labnote-pair.json' ||
                name == '.camera-target' ||
                RegExp(r'^recording-[0-9]+[.]m4a$').hasMatch(name))) {
          files.add(item);
        }
      }
      for (final (i, file) in files.indexed) {
        progress?.call(
          '正在复制并核对附件与本机文件　' +
              (i + 1).toString() +
              ' / ' +
              files.length.toString(),
        );
        final relative = p.relative(file.path, from: old.path);
        final target = File(p.join(staging.path, relative));
        await target.parent.create(recursive: true);
        final before = await file.stat();
        await file.copy(target.path);
        final after = await file.stat();
        if (before.modified != after.modified ||
            before.size != after.size ||
            await sha256.bind(file.openRead()).first !=
                await sha256.bind(target.openRead()).first) {
          throw StateError('复制期间文件有变化，请关闭旧版后重试。');
        }
        final name = p.basename(relative);
        if (p.dirname(relative) == 'media' &&
            names.contains(name) &&
            await store.mediaIsValid(name, force: true))
          names.remove(name);
      }
      if (names.isNotEmpty) {
        if (repairBackup == null) throw UpgradeMediaIssue(names.length);
        progress?.call('正在核对备份并补回缺失或损坏的原件…');
        await repairBackupMedia(store, repairBackup, names);
      }
    } finally {
      store.dispose();
    }
    final check = sqlite3.open(
      p.join(staging.path, _database),
      mode: OpenMode.readOnly,
    );
    try {
      for (final table in ['settings', 'purges']) {
        if (!tables.contains(table)) continue;
        String raw(Database db) => jsonEncode(
          db
              .select('SELECT * FROM $table ORDER BY rowid')
              .map((r) => r.values.toList())
              .toList(),
        );
        if (raw(check) != raw(source))
          throw const FormatException('本机草稿、设置或删除标记校验失败。');
      }
      if (check.select('PRAGMA foreign_key_check').isNotEmpty ||
          check.select('PRAGMA quick_check').single.values.first != 'ok') {
        throw const FormatException('新版实验库关联检查未通过。');
      }
    } finally {
      check.close();
    }
    if (start != source.select('PRAGMA data_version').single.values.first) {
      throw StateError('升级时旧库有新的更改。请退出旧版并重试。');
    }
  } finally {
    source.close();
  }
}
