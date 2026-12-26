part of 'model.dart';

String newTemplateId() => _id();

/// Template definitions never contain measurements. A deleted definition is
/// retained by id so an older offline device cannot recreate it from a step.
class _Template {
  final String id, revision, title;
  final List<String> fields, ancestors;
  final bool deleted;

  _Template(
    this.id,
    this.revision,
    this.title,
    this.fields,
    this.ancestors,
    this.deleted,
  );

  factory _Template.create(
    String id,
    String title,
    List<String> fields, {
    _Template? previous,
    bool deleted = false,
  }) {
    final labels = fields.map((s) => s.trim()).toList();
    if (!deleted &&
        (title.trim().isEmpty ||
            labels.isEmpty ||
            labels.contains('') ||
            labels.toSet().length != labels.length)) {
      throw const FormatException('请填写模板名称和不重复的参数名称。');
    }
    return _Template(
      id,
      _id(),
      deleted ? '' : title.trim(),
      deleted ? [] : labels,
      [
        if (previous != null) ...[...previous.ancestors, previous.revision],
      ],
      deleted,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'revision': revision,
    'title': title,
    'fields': fields,
    'ancestors': ancestors,
    'deleted': deleted,
  };
}

List<Map<String, dynamic>> _templateList(Map<String, _Template> templates) => [
  for (final key in templates.keys.toList()..sort()) templates[key]!.toJson(),
];

Map<String, _Template> _readTemplates(dynamic raw) {
  const invalid = FormatException('模板数据无效。');
  final out = <String, _Template>{};
  if (raw is! List) throw invalid;
  try {
    for (final item in raw) {
      if (item is! Map) throw invalid;
      final id = item['id'] as String;
      final labels = List<String>.from(item['fields']);
      final title = item['title'] as String;
      final deleted = item['deleted'] as bool;
      if (!id.startsWith('custom:') ||
          id.length <= 7 ||
          out.containsKey(id) ||
          (deleted
              ? title.isNotEmpty || labels.isNotEmpty
              : title.trim().isEmpty ||
                    labels.isEmpty ||
                    labels.any((e) => e.trim().isEmpty) ||
                    labels.toSet().length != labels.length)) {
        throw invalid;
      }
      out[id] = _Template(
        id,
        _validId(item['revision']),
        title,
        labels,
        (item['ancestors'] as List).map(_validId).toList(),
        deleted,
      );
    }
  } on TypeError {
    throw invalid;
  }
  return out;
}

Map<String, _Template> _mergeTemplates(
  Map<String, _Template> local,
  Map<String, _Template> remote, {
  bool backup = false,
  Set<String> legacyIds = const {},
}) {
  final updates = <String, _Template>{};
  for (final entry in remote.values) {
    final old = local[entry.id];
    if (old == null) {
      // A tombstone prevents old steps from reintroducing the template.
      // Do not let an imported deletion hide a live legacy definition.
      if (!backup || !entry.deleted || !legacyIds.contains(entry.id)) {
        updates[entry.id] = entry;
      }
      continue;
    }
    if (old.revision == entry.revision) continue;
    final same =
        old.title == entry.title && listEquals(old.fields, entry.fields);
    var copy = entry;
    if (!backup) {
      if (old.ancestors.contains(entry.revision)) continue;
      if (entry.ancestors.contains(old.revision)) {
        updates[entry.id] = entry;
        continue;
      }
      // Resolve both directions identically. A concurrently edited definition
      // survives a deletion as a separate, reusable template.
      final primary =
          (old.deleted != entry.deleted
              ? old.deleted
              : old.revision.compareTo(entry.revision) < 0)
          ? old
          : entry;
      copy = primary == old ? entry : old;
      final parents = {
        ...old.ancestors,
        ...entry.ancestors,
        old.revision,
        entry.revision,
      }.toList()..sort();
      final revision = sha256
          .convert(utf8.encode(parents.join(',')))
          .toString()
          .substring(0, 32);
      updates[entry.id] = _Template(
        primary.id,
        revision,
        primary.title,
        primary.fields,
        parents,
        primary.deleted,
      );
    }
    if (same || copy.deleted) continue;
    var id = 'custom:' + copy.revision;
    if (backup) {
      while (local.containsKey(id)) {
        final previous = local[id]!;
        if (!previous.deleted &&
            previous.title == copy.title + '（备份恢复）' &&
            listEquals(previous.fields, copy.fields))
          break;
        id = 'custom:' + _backupCopyId(id);
      }
    }
    if (local.containsKey(id) || remote.containsKey(id)) continue;
    updates[id] = _Template(
      id,
      copy.revision,
      copy.title + (backup ? '（备份恢复）' : '（冲突副本）'),
      copy.fields,
      [],
      false,
    );
  }
  return updates;
}

extension TemplateLibrary on LabStore {
  Future<void> saveTemplate(
    String? id,
    String title,
    List<String> fields,
  ) async {
    final available = customTemplates;
    if (id != null && !available.containsKey(id))
      throw StateError('模板已被移除，请重新打开模板库。');
    if (available.entries.any(
      (e) => e.key != id && e.value.first == title.trim(),
    )) {
      throw const FormatException('请输入未使用的模板名称。');
    }
    final key = id ?? 'custom:' + _id();
    final template = _Template.create(
      key,
      title,
      fields,
      previous: _templates[key],
    );
    _commit([], local: true, templates: {key: template});
  }

  Future<void> removeTemplate(String id) async {
    if (!customTemplates.containsKey(id)) throw StateError('模板已被移除，请重新打开模板库。');
    _commit(
      [],
      local: true,
      templates: {
        id: _Template.create(
          id,
          '',
          [],
          previous: _templates[id],
          deleted: true,
        ),
      },
    );
  }
}
