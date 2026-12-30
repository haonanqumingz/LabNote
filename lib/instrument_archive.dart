import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'instrument_io.dart';
import 'model.dart';

Directory? instrumentRoot(LabStore store) => store.rawDirectory;

void _outsideStore(LabStore store, Directory folder) {
  final path = p.normalize(folder.absolute.path);
  final home = p.normalize(p.absolute(store.rootPath));
  if (p.equals(path, home) || p.isWithin(home, path)) {
    throw const FormatException('请在应用私有实验库之外选择文件夹。');
  }
}

void _checkSource(LabStore store, InstrumentScan scan) {
  _outsideStore(store, scan.folder);
  for (final file in scan.files) {
    _outsideStore(
      store,
      Directory(p.joinAll([scan.folder.path, ...file.relativePath.split('/')])),
    );
  }
}

Future<InstrumentScan> scanForArchive(
  LabStore store,
  List<String> paths, {
  void Function(String)? progress,
}) async {
  for (final path in paths) {
    _outsideStore(store, Directory(path));
    if (p.isWithin(p.absolute(path), p.absolute(store.rootPath))) {
      throw const FormatException('所选文件夹包含应用私有实验库，请只选择仪器原件所在的文件夹。');
    }
  }
  return scanInstrumentFiles(paths, progress: progress);
}

Future<void> setInstrumentRoot(LabStore store, Directory root) async {
  _outsideStore(store, root);
  if (await FileSystemEntity.type(root.path, followLinks: false) !=
      FileSystemEntityType.directory) {
    throw const FormatException('请选择可用的数据根目录。');
  }
  store.selectRawDirectory(root);
}

String _binding(InstrumentScan scan) => jsonEncode({
  'folder': scan.folder.absolute.path,
  if (scan.wholeFolder) 'wholeFolder': true,
  'items': [
    for (final file in scan.files)
      {
        'relative': file.relativePath,
        'modified': file.modified.toUtc().toIso8601String(),
        'digest': file.digest,
      },
  ],
});

InstrumentScan? localInstrumentScan(LabStore store, InstrumentInfo info) {
  if (!info.registered) return null;
  final raw = store.instrumentBinding(info.batchId!);
  if (raw == null) return null;
  try {
    final data = jsonDecode(raw);
    final path = data['folder'] as String;
    final items = data['items'] as List;
    if (!p.isAbsolute(path) || items.length != info.files.length) return null;
    final files = <ScannedFile>[];
    for (final (i, entry) in info.files.indexed) {
      final item = items[i];
      final relative = item['relative'] as String;
      if (p.posix.isAbsolute(relative) ||
          relative.contains('\\') ||
          relative.contains(':') ||
          relative.split('/').any((v) => v.isEmpty || v == '.' || v == '..') ||
          p.posix.basename(relative) != entry.name ||
          entry.digest != item['digest'])
        return null;
      files.add(
        ScannedFile(
          relativePath: relative,
          bytes: entry.bytes,
          digest: entry.digest,
          modified: DateTime.parse(item['modified']).toLocal(),
        ),
      );
    }
    return InstrumentScan(
      folder: Directory(path),
      files: files,
      wholeFolder: data['wholeFolder'] == true,
    );
  } on FormatException {
    return null;
  } on TypeError {
    return null;
  }
}

Future<void> relinkInstrument(
  LabStore store,
  InstrumentInfo info,
  Directory folder, {
  void Function(String)? progress,
}) async {
  if (!info.registered) throw const FormatException('请先完成数据归档或关联。');
  _outsideStore(store, folder);
  final old = localInstrumentScan(store, info);
  final oldValue = store.instrumentBinding(info.batchId!);
  InstrumentScan? candidate;
  if (old != null) {
    candidate = InstrumentScan(
      folder: folder,
      files: old.files,
      wholeFolder: old.wholeFolder,
    );
    if (await checkInstrumentFiles(candidate, progress: progress) !=
        InstrumentCheck.valid)
      candidate = null;
  }
  if (candidate == null) {
    // A new computer has no folder map. Match both name and contents, and
    // consume every candidate once even for identically-named subfolders.
    final found = await scanForArchive(store, [
      folder.path,
    ], progress: progress);
    final matches = <(String, int, String), List<ScannedFile>>{};
    for (final file in found.files) {
      (matches[(file.name, file.bytes, file.digest)] ??= []).add(file);
    }
    final files = <ScannedFile>[];
    for (final meta in info.files) {
      final same = matches[(meta.name, meta.bytes, meta.digest)];
      if (same == null || same.isEmpty) {
        throw FormatException('未找到相同的原件「' + meta.name + '」，请核对文件名及内容。原关联已保留。');
      }
      files.add(same.removeLast());
    }
    candidate = InstrumentScan(
      folder: found.folder,
      files: files,
      wholeFolder: old?.wholeFolder ?? false,
    );
  }
  _checkSource(store, candidate);
  if (store.instrumentBinding(info.batchId!) != oldValue)
    throw StateError('文件夹已变化，请重新定位。');
  store.updateInstrumentBinding(info.batchId!, _binding(candidate));
}

Set<String> knownInstrumentDigests(LabStore store) => {
  for (final record in [...store.records, ...store.trash])
    for (final step in record.allSteps)
      if (step.instrument != null)
        for (final item in step.instrument!.files) item.digest,
};
int existingInstrumentCount(LabStore store, InstrumentScan scan) {
  final known = knownInstrumentDigests(store);
  return scan.files.where((f) => known.contains(f.digest)).length;
}

class InstrumentMatch {
  const InstrumentMatch(
    this.record,
    this.pending,
    this.related,
    this.sampleIds,
    this.reason,
    this.device,
  );
  final LabRecord record;
  final LabStep? pending, related;
  final List<String> sampleIds;
  final String reason, device;
}

// Treat the separators in SOI-03 and SOI03 as optional. Keep numeric and
// alphabetic boundaries so e.g. S-1 does not also suggest S-10 or AS-1.
bool _mentions(String text, String label) {
  final parts = label
      .trim()
      .split(RegExp(r'[\s_\-]+'))
      .where((v) => v.isNotEmpty)
      .map(RegExp.escape);
  if (parts.isEmpty) return false;
  return RegExp(
    r'(^|[^0-9a-z])' + parts.join(r'[\s_\-]*') + r'(?=$|[^0-9a-z])',
    caseSensitive: false,
  ).hasMatch(text);
}

List<InstrumentMatch> suggestInstrument(LabStore store, InstrumentScan scan) {
  if (scan.files.isEmpty) return [];
  final names = scan.files.map((f) => f.name.toLowerCase()).toSet();
  final text = scan.files.map((f) => f.relativePath).join('\n');
  final deviceHints = <String, RegExp>{
    '台阶仪': RegExp('台阶|profilometer|dektak', caseSensitive: false),
    '四探针': RegExp('四探针|four[ _-]?point', caseSensitive: false),
    '椭偏仪': RegExp('椭偏|ellips', caseSensitive: false),
    '半导体参数分析仪': RegExp('半导体参数|b1500|keithley', caseSensitive: false),
    '扫描电镜': RegExp(
      r'扫描电镜|扫描电子显微镜|(^|[^a-z])sem([^a-z]|$)',
      caseSensitive: false,
    ),
    '显微镜': RegExp('显微镜|microscop', caseSensitive: false),
  };
  final hints = deviceHints.entries
      .where((h) => h.value.hasMatch(text))
      .map((h) => h.key)
      .toList();
  final device = hints.length == 1 ? hints.single : '';
  final ranked = <(int, InstrumentMatch)>[];
  for (final record in store.records) {
    final ids = record.participants
        .where((m) => [m.label, ...m.aliases].any((s) => _mentions(text, s)))
        .map((m) => m.id)
        .toList();
    final pending = record.steps.where(
      (s) => s.instrument?.registered == false,
    );
    for (final step in <LabStep?>[...pending, null]) {
      final info = step?.instrument;
      final reasons = <String>[];
      var score = 0;
      final scope = step?.sampleIds ?? const <String>[];
      final agrees =
          scope.isEmpty || ids.isEmpty || scope.toSet().containsAll(ids);
      if (!agrees) continue;
      if (info != null &&
          names.contains(info.expectedName.trim().toLowerCase())) {
        score += 100;
        reasons.add('登记文件名一致');
      }
      if (ids.isNotEmpty) {
        score += 30;
        reasons.add('样品编号匹配');
      }
      if (info != null &&
          (info.device == device || _mentions(text, info.device))) {
        score += 20;
        reasons.add('仪器名称匹配');
      }
      if (score == 0) continue;
      if (info != null) score += 5;
      final day = (step?.time ?? record.created).toLocal();
      if (scan.files.any((f) {
        final t = f.modified.toLocal();
        return t.year == day.year && t.month == day.month && t.day == day.day;
      })) {
        score++;
        reasons.add('修改日期相同');
      }
      final related = record.steps
          .where((s) => s.id == info?.stepId)
          .firstOrNull;
      ranked.add((
        score,
        InstrumentMatch(
          record,
          step,
          related,
          scope.isNotEmpty ? scope : ids,
          reasons.join(' · '),
          info?.device ?? device,
        ),
      ));
    }
  }
  ranked.sort((a, b) {
    final comparison = b.$1.compareTo(a.$1);
    return comparison != 0
        ? comparison
        : b.$2.record.updated.compareTo(a.$2.record.updated);
  });
  return ranked.map((m) => m.$2).toList();
}

final _activeImports = <LabStore>{};

Future<LabStep> archiveInstrument(
  LabStore store,
  LabRecord record,
  InstrumentScan scan, {
  required bool copy,
  required String device,
  required List<String> sampleIds,
  LabStep? pending,
  LabStep? related,
  String? title,
  bool allowDuplicates = false,
  void Function(String)? progress,
}) async {
  if (!_activeImports.add(store)) throw StateError('正在处理上一批原件，请稍后再试。');
  try {
    if (scan.files.isEmpty) throw const FormatException('请选择需要登记的文件。');
    _checkSource(store, scan);
    final ids = List<String>.unmodifiable(sampleIds);
    final samples = record.participants
        .where((s) => ids.contains(s.id))
        .toList();
    final previous = pending == null
        ? null
        : record.steps.where((s) => s.id == pending.id).firstOrNull;
    final parent = related == null
        ? null
        : record.steps.where((s) => s.id == related.id).firstOrNull;
    if (pending != null && previous?.instrument?.registered != false) {
      throw StateError('原登记已变更，请重新选择。');
    }
    if (ids.length != samples.length ||
        related != null &&
            (parent == null ||
                parent.instrument != null ||
                !parent.sampleIds.toSet().containsAll(ids))) {
      throw const FormatException('请核对实验、步骤和样品归属。');
    }
    final known = existingInstrumentCount(store, scan);
    if (!allowDuplicates && (scan.duplicateCount > 0 || known > 0)) {
      throw const FormatException('发现重复内容，请先核对清单。');
    }
    void checkCurrent() {
      if (!store.records.any(
            (r) => r.id == record.id && r.revision == record.revision,
          ) ||
          existingInstrumentCount(store, scan) != known) {
        throw StateError('实验或已归档文件发生变化，请重新核对。');
      }
    }

    checkCurrent();
    final files = [
      for (final f in scan.files)
        InstrumentFile(name: f.name, bytes: f.bytes, digest: f.digest),
    ];
    final batch = store.nextInstrumentBatchId;
    final step = LabStep(
      id: previous?.id,
      extra: previous?.extra ?? const {},
      title: title ?? device.trim() + ' · 仪器数据',
      kind: 'instrument',
      sampleIds: ids,
      time: previous?.time,
      enteredAt: previous?.enteredAt,
      note: previous?.note ?? '',
      instrument: InstrumentInfo(
        device: device.trim(),
        expectedName: previous?.instrument?.expectedName ?? '',
        location: previous?.instrument?.location ?? '',
        stepId: parent?.id,
        status: copy ? InstrumentStatus.copied : InstrumentStatus.linked,
        batchId: batch,
        archivedAt: DateTime.now(),
        files: files,
      ),
    );

    InstrumentScan imported;
    if (copy) {
      final root = instrumentRoot(store);
      if (root == null) throw const FormatException('请先设置原件保存目录。');
      _outsideStore(store, root);
      final label = [
        record.created.toIso8601String().split('T').first,
        if (samples.isNotEmpty) samples.map((s) => s.label).join('_'),
        device.trim(),
        record.title,
      ].join('_');
      imported = await copyInstrumentFiles(
        scan,
        root,
        label,
        progress: progress,
      );
    } else {
      if (await checkInstrumentFiles(scan, progress: progress) !=
          InstrumentCheck.valid) {
        throw const FormatException('原件已变化或暂时不可读，请重新选择文件夹。');
      }
      imported = scan;
    }
    try {
      checkCurrent();
      store.commitInstrument(record, step, _binding(imported));
      return step;
    } catch (e) {
      if (copy)
        throw StateError(
          '原件已复制到 ' +
              imported.folder.path +
              '，但登记未完成。可重新关联该文件夹。' +
              e.toString(),
        );
      rethrow;
    }
  } finally {
    _activeImports.remove(store);
  }
}
