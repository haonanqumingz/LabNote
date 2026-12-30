import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show listEquals, visibleForTesting;
import 'package:path/path.dart' as p;

import 'model.dart';

// LABNOTE1 | u64 JSON byte count | SHA-256 of JSON | UTF-8 JSON |
// (u64 byte count | original bytes) for each distinct media name, sorted.
// Lengths are big-endian. Each name embeds the SHA-256 of its original bytes.
final _magic = ascii.encode('LABNOTE1');
const _invalid = FormatException('备份不完整或格式错误，请选择完整的 .labnote 文件。');

List<String> _media(Map<String, dynamic> data) =>
    LabStore.validateBackupMetadata(data).toList()..sort();

Uint8List _size(int value) =>
    (ByteData(8)..setUint64(0, value)).buffer.asUint8List();

Future<int> _length(RandomAccessFile input) async {
  final header = await input.read(8);
  if (header.length != 8) throw _invalid;
  final length = ByteData.sublistView(header).getUint64(0);
  final remaining = await input.length() - await input.position();
  if (length < 0 || length > remaining) throw _invalid;
  return length;
}

Stream<List<int>> _chunks(RandomAccessFile input, int remaining) async* {
  while (remaining > 0) {
    final chunk = await input.read(min(remaining, 256 * 1024));
    if (chunk.isEmpty) throw _invalid;
    remaining -= chunk.length;
    yield chunk;
  }
}

Future<void> _copyMedia(
  RandomAccessFile input,
  RandomAccessFile? output,
  int length,
  String name,
) async {
  if (length == 0) throw const FormatException('备份附件为空，请检查原件或换一份备份。');
  final stream = _chunks(input, length).asyncMap((chunk) async {
    if (output != null) await output.writeFrom(chunk);
    return chunk;
  });
  final hash = await sha256.bind(stream).single;
  if (hash.toString() != name.split('.').first) {
    throw const FormatException('附件校验失败，请检查原件或换一份备份。');
  }
}

// Only notebook contents belong here. Device pairing and local settings stay local.
class _Snapshot {
  _Snapshot(Map<String, dynamic> data)
    : names = _media(data),
      json = JsonUtf8Encoder().convert({
        'schema': data['schema'],
        'templates': data['templates'],
        'flowTemplates': data['flowTemplates'],
        'flowLibrary': data['flowLibrary'],
        'records': data['records'],
        'history': data['history'],
        'purged': data['purged'],
        'clearedVersions': data['clearedVersions'],
        'files': <String, String>{},
      });

  final List<String> names;
  final List<int> json;
  late final hash = sha256.convert(json);
}

Future<File> createBackup(LabStore store, Directory folder) async =>
    _write(store, folder, _Snapshot(store.backupData()), 'LabNote');

Future<File> _write(
  LabStore store,
  Directory folder,
  _Snapshot snapshot,
  String prefix,
) async {
  await folder.create(recursive: true);
  final now = DateTime.now();
  final stamp = now
      .toIso8601String()
      .split('T')
      .last
      .replaceAll(RegExp(r'[:.]'), '');
  final name = prefix == 'LabNote'
      ? 'LabNote-${_day(now)}_$stamp'
      : '$prefix-$stamp';
  final part = File(p.join(folder.path, '$name.part'));
  await part.create(exclusive: true);
  try {
    final output = await part.open(mode: FileMode.write);
    try {
      await output.writeFrom(_magic);
      await output.writeFrom(_size(snapshot.json.length));
      await output.writeFrom(snapshot.hash.bytes);
      await output.writeFrom(snapshot.json);
      for (final name in snapshot.names) {
        final input = await store.mediaFile(name).open();
        try {
          final size = await input.length();
          await output.writeFrom(_size(size));
          await _copyMedia(input, output, size, name);
        } finally {
          await input.close();
        }
      }
      await output.flush();
    } finally {
      await output.close();
    }
    // Validate the bytes on disk before publishing the finished file.
    final written = await _readBackup(part);
    if (written.hash != snapshot.hash) throw _invalid;
    final base = prefix == 'LabNote' ? name : '$name-${await part.length()}';
    final destination = File(p.join(folder.path, '$base.labnote'));
    if (await destination.exists())
      throw const FileSystemException('备份文件已存在，请重试。');
    return await part.rename(destination.path);
  } catch (_) {
    if (await part.exists()) await part.delete();
    rethrow;
  }
}

Future<(Map<String, dynamic>, Digest)> _readManifest(
  RandomAccessFile input,
) async {
  if (!listEquals(await input.read(_magic.length), _magic)) throw _invalid;
  final size = await _length(input);
  final expected = await input.read(32);
  if (expected.length != 32 ||
      size == 0 ||
      size > await input.length() - await input.position())
    throw _invalid;
  late Digest digest;
  final hash = sha256.startChunkedConversion(
    ChunkedConversionSink<Digest>.withCallback(
      (values) => digest = values.single,
    ),
  );
  final bytes = _chunks(input, size).map((chunk) {
    hash.add(chunk);
    return chunk;
  });
  final data = await bytes
      .transform(utf8.decoder)
      .transform(json.decoder)
      .single;
  hash.close();
  if (!listEquals(digest.bytes, expected) || data is! Map<String, dynamic>)
    throw _invalid;
  return (data, digest);
}

// All readers use the same checks. Only a restore stages attachment bytes.
Future<
  ({
    Map<String, dynamic> data,
    Digest hash,
    int attachments,
    Map<String, File> staged,
  })
>
_readBackup(File source, {Directory? stage, Set<String>? only}) async {
  final input = await source.open();
  try {
    final (data, hash) = await _readManifest(input);
    final names = _media(data);
    final staged = <String, File>{};
    for (final name in names) {
      final size = await _length(input);
      if (stage == null || (only != null && !only.contains(name))) {
        await _copyMedia(input, null, size, name);
        continue;
      }
      // No text from the input file is ever interpreted as a staging path.
      final file = File(p.join(stage.path, '${staged.length}.part'));
      final output = await file.open(mode: FileMode.write);
      try {
        await _copyMedia(input, output, size, name);
      } finally {
        await output.close();
      }
      staged[name] = file;
    }
    if (await input.position() != await input.length()) throw _invalid;
    return (data: data, hash: hash, attachments: names.length, staged: staged);
  } on TypeError {
    throw _invalid;
  } finally {
    await input.close();
  }
}

Future<({int records, int history, int attachments})> verifyBackup(
  File source,
) async {
  final backup = await _readBackup(source);
  return (
    records: (backup.data['records'] as List).length,
    history: (backup.data['history'] as List).length,
    attachments: backup.attachments,
  );
}

// Upgrade repair uses only matching original bytes. No records from a
// different backup or device are imported into the migration candidate.
Future<void> repairBackupMedia(
  LabStore candidate,
  File source,
  Set<String> missing,
) async {
  final stage = await Directory(
    candidate.rootPath,
  ).createTemp('.labnote-repair-');
  try {
    final backup = await _readBackup(source, stage: stage, only: missing);
    if (!backup.staged.keys.toSet().containsAll(missing)) {
      throw const FormatException('这份备份未包含所有待修复的原件，请选择更完整的备份。');
    }
    for (final name in missing) {
      final actual = await candidate.importFile(
        backup.staged[name]!,
        extension: p.extension(name),
      );
      if (actual != name || !await candidate.mediaIsValid(name, force: true))
        throw _invalid;
    }
  } finally {
    await stage.delete(recursive: true);
  }
}

Future<int> restoreBackup(LabStore store, File source) async {
  final stage = await Directory(store.rootPath).createTemp('.labnote-restore-');
  try {
    final backup = await _readBackup(source, stage: stage);
    // No database writes until the last byte has passed validation.
    return await store.importBackup(backup.data, backup.staged);
  } finally {
    await stage.delete(recursive: true);
  }
}

final _autoName = RegExp(
  r'^LabNote-auto-(\d{4}-\d\d-\d\d)-([a-f0-9]{20})-(\d+)-(\d+)\.labnote$',
);

String _day(DateTime when) => when.toLocal().toIso8601String().substring(0, 10);

Future<bool> _canReuse(
  LabStore store,
  String day,
  File file,
  RegExpMatch match,
) async {
  try {
    final stat = await file.stat();
    if (stat.type != FileSystemEntityType.file ||
        stat.size != int.tryParse(match[4]!))
      return false;
    // Only the scheduler caches checks. Opening the app, changing the file,
    // a new day or an explicit verification always reads the contents again.
    final key = (day, file.path, stat.size, stat.modified, stat.changed);
    final daily = _daily[store];
    // Some removable drives round write timestamps to two seconds.
    final stable = DateTime.now().difference(stat.modified).inSeconds > 2;
    if (stable && daily?._verified == key) return true;
    daily?._verified = null;
    final backup = await _readBackup(file);
    if (!backup.hash.toString().startsWith(match[2]!)) return false;
    final after = await file.stat();
    if (after.size != stat.size ||
        after.modified != stat.modified ||
        after.changed != stat.changed)
      return false;
    if (stable) daily?._verified = key;
    return true;
  } on FormatException {
    return false;
  } on FileSystemException {
    return false;
  }
}

@visibleForTesting
Future<File?> runDailyBackup(LabStore store, DateTime now) async {
  final folder = store.backupDirectory;
  if (folder == null) return null;
  final day = _day(now);
  RegExpMatch? latest;
  File? candidate;
  if (await folder.exists()) {
    await for (final file in folder.list(followLinks: false)) {
      if (file is! File) continue;
      final match = _autoName.firstMatch(p.basename(file.path));
      if (match == null || match[1]!.compareTo(day) > 0) continue;
      if (latest != null) {
        final dateOrder = match[1]!.compareTo(latest[1]!);
        if (dateOrder < 0 ||
            (dateOrder == 0 && match[3]!.compareTo(latest[3]!) <= 0))
          continue;
      }
      latest = match;
      candidate = file;
    }
  }
  if (latest != null &&
      latest[1] == day &&
      await _canReuse(store, day, candidate!, latest))
    return null;
  final data = store.backupData();
  if ([
    'templates',
    'flowTemplates',
    'flowLibrary',
    'records',
    'history',
    'purged',
  ].every((key) => (data[key] as List).isEmpty))
    return null;
  final snapshot = _Snapshot(data);
  final tag = snapshot.hash.toString().substring(0, 20);
  if (latest != null &&
      latest[1] != day &&
      latest[2] == tag &&
      await _canReuse(store, day, candidate!, latest))
    return null;
  return _write(store, folder, snapshot, 'LabNote-auto-$day-$tag');
}

final _daily = Expando<_DailyBackup>();

void startDailyBackup(LabStore store) {
  if (!Platform.isWindows || _daily[store] != null) return;
  _daily[store] = _DailyBackup(store)..start();
}

void stopDailyBackup(LabStore store) {
  _daily[store]?.dispose();
  _daily[store] = null;
}

class _DailyBackup {
  _DailyBackup(this.store);

  final LabStore store;
  (String?, String, int)? _seen;
  (String, String, int, DateTime, DateTime)? _verified;
  Timer? _debounce;
  Timer? _midnight;
  bool _running = false;
  bool _disposed = false;

  void start() {
    store.addListener(_schedule);
    _schedule();
  }

  void _schedule() {
    if (_disposed || _running) return;
    final now = DateTime.now();
    final key = (store.backupDirectory?.path, _day(now), store.dataVersion);
    if (_seen == key) return;
    _seen = key;
    _debounce?.cancel();
    _midnight?.cancel();
    if (key.$1 == null) return;
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    _midnight = Timer(tomorrow.difference(now), _schedule);
    _debounce = Timer(const Duration(seconds: 2), _run);
  }

  Future<void> _run() async {
    _running = true;
    try {
      final file = await runDailyBackup(store, DateTime.now());
      if (!_disposed && file != null)
        store.reportBackup('已自动备份至 ${file.parent.path}');
    } catch (_) {
      if (!_disposed) {
        store.reportBackup('自动备份失败，请检查备份目录、磁盘空间和原附件。既有备份已保留。', error: true);
      }
    } finally {
      _running = false;
      _schedule();
    }
  }

  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    _midnight?.cancel();
    store.removeListener(_schedule);
  }
}
