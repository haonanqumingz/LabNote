part of 'model.dart';

/// Snapshot of one physical specimen at the time of participation.
/// A label can be reused. Only an explicit choice carries the id across runs.
class LabSample {
  final String id, label, batch, material, notes, location;
  final Map<String, dynamic> extra;
  final List<String> aliases;
  final String? parentId;
  final DateTime? createdAt;

  LabSample({
    String? id,
    required this.label,
    this.batch = '',
    this.material = '',
    this.notes = '',
    this.location = '',
    this.extra = const {},
    List<String> aliases = const [],
    this.parentId,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? (id == null ? DateTime.now() : null),
       id = _validId(id ?? _id()),
       aliases = List.unmodifiable(aliases.toSet()) {
    if (label.trim().isEmpty ||
        (parentId != null && _validId(parentId) == this.id)) {
      throw const FormatException('请核对样品编号与母片。');
    }
  }

  LabSample.editFromLegacy(
    String recordId,
    String name,
    String batch,
    String material,
  ) : this(
        id: sha256
            .convert(utf8.encode('legacy-sample/$recordId/$name'))
            .toString()
            .substring(0, 32),
        label: name,
        batch: batch,
        material: material,
      );

  LabSample edit({
    String? label,
    String? batch,
    String? material,
    String? notes,
    String? location,
    String? parentId,
    bool clearParent = false,
  }) => LabSample(
    id: id,
    createdAt: createdAt,
    label: label ?? this.label,
    batch: batch ?? this.batch,
    material: material ?? this.material,
    notes: notes ?? this.notes,
    location: location ?? this.location,
    extra: extra,
    parentId: clearParent ? null : parentId ?? this.parentId,
    aliases: [...aliases, if (label != null && label != this.label) this.label]
      ..remove(label ?? this.label),
  );

  Map<String, dynamic> toJson() => {
    ...extra,
    'id': id,
    'label': label,
    if (createdAt != null) 'createdAt': _stamp(createdAt!),
    'batch': batch,
    'material': material,
    if (notes.isNotEmpty) 'notes': notes,
    if (location.isNotEmpty) 'location': location,
    if (aliases.isNotEmpty) 'aliases': aliases,
    if (parentId != null) 'parentId': parentId,
  };
  factory LabSample.fromJson(Map<String, dynamic> j) => LabSample(
    extra: extraFields(j, const {
      'id',
      'label',
      'createdAt',
      'batch',
      'material',
      'notes',
      'aliases',
      'parentId',
      'location',
    }),
    location: j['location'] ?? '',
    id: _validId(j['id']),
    label: j['label'],
    createdAt: j['createdAt'] == null ? null : _date(j['createdAt']),
    batch: j['batch'],
    material: j['material'],
    notes: j['notes'] ?? '',
    aliases: List<String>.from(j['aliases'] ?? const []),
    parentId: j['parentId'],
  );
}

/// Raw strings retain significant zeros, exponent notation and the entered unit.
class LabReading {
  final String metric, method, point, value, unit;
  final int repeat;
  LabReading({
    required this.metric,
    required this.method,
    required this.point,
    required this.repeat,
    required this.value,
    required this.unit,
  }) {
    if (metric.trim().isEmpty ||
        unit.trim().isEmpty ||
        repeat < 1 ||
        repeat > 0x7fffffffffffffff ||
        (value.isNotEmpty && double.tryParse(value)?.isFinite != true)) {
      throw const FormatException('请核对指标、读数、单位及重复序号。');
    }
  }
  String get display => value.isEmpty ? '未测' : '$value $unit';
  Map<String, String> get fields => {
    '指标': metric,
    '方法': method,
    '测点': point,
    '重复序号': '$repeat',
    '原值': value.isEmpty ? '未测' : value,
    '单位': unit,
  };
  Map<String, dynamic> toJson() => {
    'metric': metric,
    'method': method,
    'point': point,
    'repeat': repeat,
    'value': value,
    'unit': unit,
  };
  factory LabReading.fromJson(Map<String, dynamic> j) => LabReading(
    metric: j['metric'],
    method: j['method'],
    point: j['point'],
    repeat: j['repeat'],
    value: j['value'],
    unit: j['unit'],
  );
}

List<LabSample> _members(
  String sample,
  List<String> others,
  String batch,
  String material, {
  List<LabSample> previous = const [],
  String? legacyId,
}) {
  final known = {for (final old in previous) old.label: old};
  return [
    for (final label in {sample, ...others})
      if (label.trim().isNotEmpty)
        if (legacyId != null)
          LabSample.editFromLegacy(legacyId, label, batch, material)
        else
          known[label] ??
              LabSample(label: label, batch: batch, material: material),
  ];
}

List<LabStep> _bindSteps(List<LabStep> steps, List<LabSample> members) {
  final ids = members.map((s) => s.id).toSet();
  if (ids.length != members.length ||
      members.map((s) => s.label).toSet().length != members.length) {
    throw const FormatException('本次实验的样品编号或身份重复，请核对。');
  }
  final stepIds = <String>{};
  final result = <LabStep>[];
  for (final input in steps) {
    if (!stepIds.add(input.id)) throw const FormatException('同一实验内步骤编号重复。');
    final step = input._implicitScope
        ? input.withSamples(ids.length == 1 ? [ids.single] : [])
        : input;
    if (step.sampleIds.toSet().length != step.sampleIds.length ||
        !ids.containsAll(step.sampleIds)) {
      throw const FormatException('有步骤仍关联要移除的样品，请先更正这些步骤的归属。');
    }
    if (step.inherited &&
        (step.sampleIds.length != 1 ||
            !RegExp(
              r'^[0-9a-f]{32}/[0-9a-f]{32}$',
            ).hasMatch(step.splitSource!))) {
      throw const FormatException('请核对分片记录的来源与样品归属。');
    }
    if ((step.kind == 'measurement') != (step.reading != null) ||
        (step.reading != null && step.sampleIds.length != 1)) {
      throw const FormatException('一条实测只能对应一片样品。');
    }
    if ((step.kind == 'instrument') != (step.instrument != null) ||
        (step.instrument != null &&
            (step.files.isNotEmpty || step.sourceFile != null))) {
      throw const FormatException('仪器登记只允许同步文件信息。');
    }
    if (step.instrument != null &&
        [step.note, step.title].any(
          (v) => RegExp(
            r'([a-zA-Z]:[/\\]|\\\\|^/|file://)',
            caseSensitive: false,
            multiLine: true,
          ).hasMatch(v.trim()),
        )) {
      throw const FormatException('仪器登记说明中不能包含电脑路径。');
    }
    result.add(step);
  }
  final byId = {for (final step in result) step.id: step};
  for (final step in result) {
    final parent = byId[step.instrument?.stepId];
    if (parent != null &&
        (parent.instrument != null ||
            !parent.sampleIds.toSet().containsAll(step.sampleIds))) {
      throw const FormatException('仪器登记的样品范围超出了关联步骤。请核对两处的归属。');
    }
    if (step.sourceFile == null || step.deletedAt != null) continue;
    // File content is shared, but the parent's annotation and each frozen
    // copy belong to separate histories, even after one original is purged.
    final sources = result.where(
      (s) =>
          s.id != step.id &&
          s.files.contains(step.sourceFile) &&
          s.inherited == step.inherited &&
          (!step.inherited || s.sampleIds.single == step.sampleIds.single),
    );
    if (sources.isNotEmpty &&
        !sources.any((s) => s.sampleIds.toSet().containsAll(step.sampleIds))) {
      throw const FormatException('标注图的归属超出了原图范围，请先核对原图和标注图。');
    }
  }
  return List.unmodifiable(result);
}

// Only combine changes descended from the same append-only history.
// Edited readings, different memberships and deliberate rollbacks require review.
List<LabStep>? _independentSteps(LabRecord a, LabRecord b) {
  if (a._appendFrom == null ||
      a._appendFrom != b._appendFrom ||
      a.deletedAt != null ||
      b.deletedAt != null)
    return null;
  String metadata(LabRecord r) {
    final data = r.toJson();
    for (final key in ['revision', 'updated', 'ancestors', 'origin', 'steps']) {
      data.remove(key);
    }
    return jsonEncode(data);
  }

  if (metadata(a) != metadata(b)) return null;
  final combined = {for (final s in a.allSteps) s.id: s};
  for (final s in b.allSteps) {
    final old = combined[s.id];
    if (old != null && jsonEncode(old.toJson()) != jsonEncode(s.toJson()))
      return null;
    combined[s.id] = s;
  }
  final readings = <(String, String, String, String, int)>{};
  for (final s in combined.values) {
    final reading = s.reading;
    if (reading != null &&
        s.deletedAt == null &&
        !readings.add((
          s.sampleIds.single,
          reading.metric,
          reading.method,
          reading.point,
          reading.repeat,
        ))) {
      return null;
    }
  }
  return combined.values.toList();
}
