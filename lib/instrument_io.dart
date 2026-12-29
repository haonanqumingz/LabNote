import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// A relative path is always stored with "/" separators, never a drive letter.
class ScannedFile {
  const ScannedFile({
    required this.relativePath,
    required this.bytes,
    required this.digest,
    required this.modified,
  });

  final String relativePath;
  final int bytes;
  final String digest;
  final DateTime modified;
  String get name => p.posix.basename(relativePath);
}

/// This object is local to the computer. The folder must never be synchronized.
class InstrumentScan {
  InstrumentScan({
    required this.folder,
    required List<ScannedFile> files,
    this.skippedCount = 0,
    this.wholeFolder = false,
  }) : files = List.unmodifiable(files);

  final Directory folder;
  final List<ScannedFile> files;
  final int skippedCount;
  final bool wholeFolder;
  int get duplicateCount =>
      files.length - files.map((f) => f.digest).toSet().length;
  int get totalBytes => files.fold(0, (n, file) => n + file.bytes);
}

enum InstrumentCheck { valid, missing, changed, unreadable }

const _extensions = {
  '.csv',
  '.tsv',
  '.txt',
  '.dat',
  '.asc',
  '.log',
  '.bin',
  '.raw',
  '.data',
  '.xls',
  '.xlsx',
  '.xlsb',
  '.ods',
  '.pdf',
  '.docx',
  '.pptx',
  '.md',
  '.json',
  '.tif',
  '.tiff',
  '.jpg',
  '.jpeg',
  '.png',
  '.bmp',
  '.gif',
  '.webp',
  '.heic',
  '.heif',
  '.dm3',
  '.dm4',
  '.emd',
  '.czi',
  '.nd2',
  '.lsm',
  '.ser',
  '.img',
  '.dcm',
  '.spc',
  '.spe',
  '.dpt',
  '.xy',
  '.xrd',
  '.xrdml',
  '.s1p',
  '.s2p',
  '.s3p',
  '.s4p',
  '.h5',
  '.hdf5',
  '.mat',
  '.tdms',
  '.lvm',
  '.opj',
  '.opju',
  '.dta',
  '.jdx',
};

final _illegal = RegExp(r'[\x00-\x1f<>:"/\\|?*\u202a-\u202e\u2066-\u2069]');
final _device = RegExp(
  r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\.|$)',
  caseSensitive: false,
);

bool _validPart(String part) =>
    part.isNotEmpty &&
    !part.endsWith('.') &&
    !part.endsWith(' ') &&
    !_illegal.hasMatch(part) &&
    !_device.hasMatch(part);

bool _supported(String path) =>
    path.split('/').every(_validPart) &&
    _extensions.contains(p.posix.extension(path).toLowerCase()) &&
    !p.posix.basename(path).startsWith(r'~$');

String _absolute(String path) {
  if (path.trim().isEmpty || p.split(path).contains('..')) {
    throw const FormatException('请重新选择有效的本机路径。');
  }
  return p.normalize(p.absolute(path));
}

// Do not follow a junction through an intermediate component, even if the
// selected file itself is an ordinary file. Recheck on every later use.
Future<bool> _folderExists(Directory folder, {bool create = false}) async {
  final chain = <Directory>[];
  for (
    var dir = folder;
    !p.equals(dir.parent.path, dir.path);
    dir = dir.parent
  ) {
    chain.add(dir);
  }
  for (final dir in chain.reversed) {
    var type = await FileSystemEntity.type(dir.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      if (!create) return false;
      await dir.create();
      type = await FileSystemEntity.type(dir.path, followLinks: false);
    }
    if (type != FileSystemEntityType.directory) {
      throw const FormatException('目录已变更或含有链接，请选择实际文件夹。');
    }
  }
  return true;
}

File _relativeFile(Directory folder, String relative) {
  if (!_supported(relative)) {
    throw const FormatException('原始文件名称、格式或相对路径无效。');
  }
  final path = p.joinAll([folder.path, ...relative.split('/')]);
  if (!p.isWithin(folder.path, path)) throw const FormatException('原件路径越界。');
  return File(path);
}

Future<bool> _fileExists(File file) async {
  if (!await _folderExists(file.parent)) return false;
  final type = await FileSystemEntity.type(file.path, followLinks: false);
  if (type == FileSystemEntityType.notFound) return false;
  if (type != FileSystemEntityType.file)
    throw const FormatException('请选择原件，不能使用链接或快捷方式。');
  return true;
}

// Files are read incrementally. A simultaneous edit invalidates the preview.
Future<ScannedFile> _read(
  File file,
  String relative,
  String label,
  void Function(String)? progress, {
  RandomAccessFile? copy,
}) async {
  progress?.call(label);
  if (!await _fileExists(file))
    throw FileSystemException('文件不存在，请重新选择。', file.path);
  final before = await file.stat();
  if (before.size <= 0) throw const FormatException('原始文件为空或无法读取。');
  var done = 0;
  final clock = Stopwatch()..start();
  final stream = file.openRead().asyncMap((bytes) async {
    if (copy != null) await copy.writeFrom(bytes);
    done += bytes.length;
    if (progress != null && clock.elapsedMilliseconds >= 250) {
      progress('$label · ' + (done * 100 ~/ before.size).toString() + '%');
      clock.reset();
    }
    return bytes;
  });
  final digest = (await sha256.bind(stream).single).toString();
  final after = await file.stat();
  if (before.size != done ||
      after.size != done ||
      before.modified != after.modified ||
      before.changed != after.changed ||
      !await _fileExists(file)) {
    throw const FormatException('读取时文件发生变化，请等待仪器写入完成再重试。');
  }
  return ScannedFile(
    relativePath: relative,
    bytes: done,
    digest: digest,
    modified: before.modified,
  );
}

Future<InstrumentScan> scanInstrumentFiles(
  List<String> paths, {
  void Function(String)? progress,
}) async {
  if (paths.isEmpty) throw const FormatException('请选择文件或文件夹。');
  progress?.call('正在列出所选原件…');
  final selected = paths.map(_absolute).toList();
  final singleFolder =
      selected.length == 1 &&
      await FileSystemEntity.type(selected.first, followLinks: false) ==
          FileSystemEntityType.directory;
  final sources = <String, File>{};
  var skipped = 0;
  late Directory folder;
  Future<void> include(File file) async {
    final relative = p
        .split(p.relative(file.path, from: folder.path))
        .join('/');
    final key = Platform.isWindows ? relative.toLowerCase() : relative;
    if (!_supported(relative) ||
        sources.containsKey(key) ||
        await FileSystemEntity.type(file.path, followLinks: false) ==
            FileSystemEntityType.link) {
      skipped++;
      return;
    }
    if (!await _fileExists(file)) {
      throw FileSystemException('文件已移动，请重新选择。', file.path);
    }
    if (await file.length() == 0) {
      skipped++;
      return;
    }
    sources[key] = file;
  }

  if (singleFolder) {
    folder = Directory(selected.first);
    if (!await _folderExists(folder)) throw const FormatException('所选文件夹已移动。');
    Future<void> walk(Directory dir) async {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is File) {
          await include(entity);
        } else if (entity is Directory &&
            _validPart(p.basename(entity.path)) &&
            await FileSystemEntity.type(entity.path, followLinks: false) ==
                FileSystemEntityType.directory) {
          await walk(entity);
        } else {
          skipped++;
        }
      }
    }

    await walk(folder);
  } else {
    folder = File(selected.first).parent;
    for (final path in selected) {
      while (!p.isWithin(folder.path, path)) {
        if (p.equals(folder.path, folder.parent.path)) {
          throw const FormatException('请按驱动器分别选择文件。');
        }
        folder = folder.parent;
      }
    }
    for (final path in selected) {
      await include(File(path));
    }
  }
  if (sources.isEmpty)
    throw const FormatException('没有可用的仪器文件。空文件、链接、程序和不支持的格式会跳过。');
  final ordered = sources.values.toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  final files = <ScannedFile>[];
  for (final (i, file) in ordered.indexed) {
    final relative = p
        .split(p.relative(file.path, from: folder.path))
        .join('/');
    files.add(
      await _read(
        file,
        relative,
        '正在核对 ' + (i + 1).toString() + '/' + ordered.length.toString(),
        progress,
      ),
    );
  }
  return InstrumentScan(
    folder: folder,
    files: files,
    skippedCount: skipped,
    wholeFolder: singleFolder,
  );
}

void _validate(InstrumentScan scan) {
  if (scan.files.isEmpty) throw const FormatException('请至少选择一个原始文件。');
  final seen = <String>{};
  for (final item in scan.files) {
    if (!_supported(item.relativePath) ||
        item.bytes <= 0 ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(item.digest) ||
        !seen.add(item.relativePath.toLowerCase())) {
      throw const FormatException('登记的文件信息无效或路径重复，请重新选择。');
    }
  }
}

String _batchName(String label) {
  final name = String.fromCharCodes(
    label.runes.take(48),
  ).replaceAll(_illegal, '_').trim().replaceAll(RegExp(r'[. ]+$'), '');
  return name.isEmpty || _device.hasMatch(name) ? '仪器原件' : name;
}

Future<InstrumentScan> copyInstrumentFiles(
  InstrumentScan scan,
  Directory root,
  String label, {
  void Function(String)? progress,
}) async {
  _validate(scan);
  final folder = Directory(_absolute(scan.folder.path));
  final base = Directory(_absolute(root.path));
  if (scan.wholeFolder &&
      (p.equals(folder.path, base.path) ||
          p.isWithin(folder.path, base.path))) {
    throw const FormatException('归档位置不能在所选源文件夹中，请更改归档位置。');
  }
  await _folderExists(base, create: true);
  // Publish all files together by renaming only a new sibling directory.
  const prefix = '.labnote-copy-';
  final stage = await base.createTemp(prefix);
  final suffix = p.basename(stage.path).substring(prefix.length);
  final destination = p.join(base.path, _batchName(label) + '_' + suffix);
  try {
    for (final (i, item) in scan.files.indexed) {
      final relative = item.relativePath;
      final source = _relativeFile(folder, relative);
      final target = _relativeFile(stage, relative);
      await _folderExists(target.parent, create: true);
      await target.create(exclusive: true);
      final counter = (i + 1).toString() + '/' + scan.files.length.toString();
      final output = await target.open(mode: FileMode.write);
      try {
        final actual = await _read(
          source,
          relative,
          '正在复制 ' + counter,
          progress,
          copy: output,
        );
        if (actual.digest != item.digest || actual.bytes != item.bytes) {
          throw const FormatException('原件与预览时不一致，请重新选择。');
        }
        await output.flush();
      } finally {
        await output.close();
      }
      final verified = await _read(
        target,
        relative,
        '正在校验副本 ' + counter,
        progress,
      );
      if (verified.digest != item.digest || verified.bytes != item.bytes) {
        throw const FormatException('副本校验失败，未发布归档。');
      }
    }
    if (await FileSystemEntity.type(destination, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw const FormatException('归档文件夹已存在，请重试。');
    }
    final published = await stage.rename(destination);
    return InstrumentScan(
      folder: published,
      files: scan.files,
      skippedCount: scan.skippedCount,
      wholeFolder: true,
    );
  } catch (_) {
    if (p.isWithin(base.path, stage.path) && await _folderExists(stage)) {
      await stage.delete(recursive: true);
    }
    rethrow;
  }
}

// Only local bindings supply paths. Recheck the chosen file before passing
// it to Windows, including directory links and changes since the last import.
Future<String> verifiedOriginalPath(
  InstrumentScan scan,
  ScannedFile? file,
) async {
  final folder = Directory(_absolute(scan.folder.path));
  if (file == null) {
    if (!await _folderExists(folder))
      throw const FormatException('文件夹已移动，请重新定位。');
    return folder.path;
  }
  if (!scan.files.contains(file)) throw const FormatException('文件不在本次关联清单中。');
  final check = await checkInstrumentFiles(
    InstrumentScan(folder: folder, files: [file]),
  );
  if (check != InstrumentCheck.valid) {
    throw const FormatException('原文件已移动、变化或无法读取，请先核对或重新定位。');
  }
  return _relativeFile(folder, file.relativePath).path;
}

Future<InstrumentCheck> checkInstrumentFiles(
  InstrumentScan scan, {
  void Function(String)? progress,
}) async {
  try {
    _validate(scan);
    final folder = Directory(_absolute(scan.folder.path));
    for (final (i, expected) in scan.files.indexed) {
      final file = _relativeFile(folder, expected.relativePath);
      if (!await _fileExists(file)) return InstrumentCheck.missing;
      if (await file.length() != expected.bytes) return InstrumentCheck.changed;
      final current = await _read(
        file,
        expected.relativePath,
        '正在检查原件 ' + (i + 1).toString() + '/' + scan.files.length.toString(),
        progress,
      );
      if (current.digest != expected.digest) return InstrumentCheck.changed;
    }
    return InstrumentCheck.valid;
  } on PathNotFoundException {
    return InstrumentCheck.missing;
  } on FileSystemException {
    return InstrumentCheck.unreadable;
  } on FormatException {
    return InstrumentCheck.unreadable;
  }
}
