part of 'model.dart';

enum InstrumentStatus {
  pending('待归档'),
  location('仅记位置'),
  copied('已归档'),
  linked('已关联');

  const InstrumentStatus(this.label);
  final String label;
}

// Only these portable descriptions travel with a step. A remote file name is
// never interpreted as a file path, even when restoring a notebook.
bool _plainFileName(String value) =>
    value.trim().isNotEmpty &&
    value != '.' &&
    value != '..' &&
    !RegExp(r'[/\\:\x00-\x1f]').hasMatch(value);

class InstrumentFile {
  final String name, digest;
  final int bytes;
  InstrumentFile({
    required this.name,
    required this.bytes,
    required this.digest,
  }) {
    if (!_plainFileName(name) ||
        bytes <= 0 ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(digest)) {
      throw const FormatException('仪器文件的名称、大小或校验值无效。');
    }
  }
  Map<String, dynamic> toJson() => {
    'name': name,
    'bytes': bytes,
    'digest': digest,
  };
  factory InstrumentFile.fromJson(Map<String, dynamic> data) => InstrumentFile(
    name: data['name'],
    bytes: data['bytes'],
    digest: data['digest'],
  );
}

class InstrumentInfo {
  final String device, expectedName, location;
  final String? stepId, batchId;
  final DateTime? archivedAt;
  final InstrumentStatus status;
  final List<InstrumentFile> files;
  bool get registered =>
      status == InstrumentStatus.copied || status == InstrumentStatus.linked;
  int get totalBytes => files.fold(0, (n, f) => n + f.bytes);
  InstrumentInfo({
    required this.device,
    this.expectedName = '',
    this.location = '',
    this.stepId,
    this.status = InstrumentStatus.pending,
    List<InstrumentFile> files = const [],
    this.batchId,
    this.archivedAt,
  }) : files = List.unmodifiable(files) {
    if (device.trim().isEmpty) throw const FormatException('请填写仪器名称。');
    if (expectedName.isNotEmpty && !_plainFileName(expectedName)) {
      throw const FormatException('请只填写文件名，不含文件夹路径。');
    }
    if ([device, location].any(
      (s) => RegExp(
        r'([a-zA-Z]:[/\\]|\\\\|^/|file://)',
        caseSensitive: false,
      ).hasMatch(s.trim()),
    )) {
      throw const FormatException('请用设备名等简短说明代替电脑路径。');
    }
    if (status == InstrumentStatus.location && location.trim().isEmpty) {
      throw const FormatException('请填写数据存放位置。');
    }
    if (stepId != null) _validId(stepId);
    if (batchId != null) _validId(batchId);
    if (registered != files.isNotEmpty ||
        registered != (batchId != null) ||
        registered != (archivedAt != null)) {
      throw const FormatException('仪器归档信息不完整。');
    }
  }
  Map<String, String> get fields => {
    '仪器': device,
    '数据状态': status.label,
    if (expectedName.isNotEmpty) '登记文件名': expectedName,
    if (location.isNotEmpty) '存放说明': location,
    if (registered) '文件数量': files.length.toString(),
    if (registered)
      '原始文件':
          files.take(3).map((f) => f.name).join('、') +
          (files.length > 3 ? ' 等 ' + files.length.toString() + ' 份' : ''),
  };
  Map<String, dynamic> toJson() => {
    'device': device,
    'expectedName': expectedName,
    'location': location,
    'status': status.name,
    if (stepId != null) 'stepId': stepId,
    if (registered) ...{
      'batchId': batchId,
      'archivedAt': _stamp(archivedAt!),
      'files': files.map((v) => v.toJson()).toList(),
    },
  };
  factory InstrumentInfo.fromJson(Map<String, dynamic> j) {
    final status = InstrumentStatus.values
        .where((s) => s.name == j['status'])
        .firstOrNull;
    if (status == null) throw const FormatException('未知的仪器归档状态。');
    return InstrumentInfo(
      device: j['device'],
      expectedName: j['expectedName'] ?? '',
      location: j['location'] ?? '',
      status: status,
      stepId: j['stepId'],
      batchId: j['batchId'],
      archivedAt: j['archivedAt'] == null ? null : _date(j['archivedAt']),
      files: (j['files'] as List? ?? const [])
          .map((e) => InstrumentFile.fromJson(e))
          .toList(),
    );
  }
}

// The timeline shows a short summary. Exports list every file, keeping
// local timestamps and directory paths out of the shared revision fields.
extension RecordParameters on LabRecord {
  Iterable<MapEntry<String, String>> parameterEntries(LabStep step) sync* {
    final info = step.instrument;
    if (info == null) {
      yield* step.fields.entries;
      return;
    }
    yield* step.fields.entries.where((e) => e.key != '原始文件');
    if (info.stepId != null) {
      final parent = steps.where((s) => s.id == info.stepId).firstOrNull;
      yield MapEntry('关联步骤', parent?.title ?? '原步骤已移除');
      yield MapEntry('关联步骤ID', info.stepId!);
    }
    if (info.archivedAt case final time?)
      yield MapEntry('归档登记时间', _day(time) + ' ' + _time(time));
    for (final (i, file) in info.files.indexed) {
      yield MapEntry('原始文件 ' + (i + 1).toString(), file.name);
      yield MapEntry('大小（字节） ' + (i + 1).toString(), file.bytes.toString());
      yield MapEntry('SHA-256 ' + (i + 1).toString(), file.digest);
    }
  }
}

// A local binding never enters the record JSON, sync data or .labnote backup.
// Commit it in the record transaction, so the UI cannot observe a half-link.
extension InstrumentStorage on LabStore {
  String get nextInstrumentBatchId => _id();
  Directory? get rawDirectory {
    final custom = _setting('rawDirectory');
    if (custom != null && custom.isNotEmpty) return Directory(custom);
    return _archive == null
        ? null
        : Directory(p.join(_archive.parent.path, '仪器原件'));
  }

  void selectRawDirectory(Directory folder) {
    _changeLocalSetting('rawDirectory', folder.absolute.path);
  }

  String? instrumentBinding(String batchId) =>
      _setting('instrument/' + _validId(batchId));
  void updateInstrumentBinding(String batchId, String value) {
    _changeLocalSetting('instrument/' + _validId(batchId), value);
  }

  void commitInstrument(LabRecord before, LabStep step, String binding) {
    final info = step.instrument;
    if (info == null || !info.registered)
      throw const FormatException('缺少归档信息。');
    final current = _records[before.id];
    if (current == null ||
        current.deletedAt != null ||
        before.revision != current.revision) {
      throw StateError('实验已经更新，请重新核对归属。');
    }
    final existing = current.allSteps.where((s) => s.id == step.id).firstOrNull;
    if (existing != null &&
        (existing.deletedAt != null ||
            existing.instrument?.registered != false)) {
      throw StateError('原登记已变更。');
    }
    final updated = current.edit(
      steps: [
        for (final old in current.allSteps)
          if (old.id == step.id) step else old,
        if (existing == null) step,
      ],
    );
    _commit(
      [updated],
      select: updated.id,
      local: true,
      binding: (id: info.batchId!, value: binding),
    );
  }
}
