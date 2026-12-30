part of 'model.dart';

enum FlowKind {
  flow('流程', '整套流程'),
  module('模块', '工艺模块'),
  step('步骤', '工艺步骤'),
  recipe('配方', '工艺配方');

  const FlowKind(this.label, this.description);
  final String label, description;
  FlowKind? get child => this == recipe ? null : values[index + 1];
}

enum TemplateState {
  active('试验中'),
  golden('稳定基线'),
  deprecated('已废弃');

  const TemplateState(this.label);
  final String label;
}

// One library entry per revision. A list may reference the same module or
// step twice. Each occurrence receives new identities on import.
class FlowItem {
  final TemplateState lifecycle;
  final String lifecycleNote;
  final Map<String, dynamic> extra;
  final FlowKind kind;
  final String id, name, note, equipment, category, revision, hint;
  final List<String> children, ancestors;
  final List<FlowParam> params;
  final bool deleted;
  String? get defaultRecipeId =>
      kind == FlowKind.step ? children.firstOrNull : null;
  FlowItem({
    this.lifecycle = TemplateState.active,
    this.lifecycleNote = '',
    this.extra = const {},
    required this.kind,
    required String name,
    String? id,
    String? revision,
    this.note = '',
    this.hint = '',
    this.equipment = '',
    this.category = '',
    this.deleted = false,
    Iterable<String> children = const [],
    Iterable<String> ancestors = const [],
    Iterable<FlowParam> params = const [],
  }) : id = _validId(id ?? _id()),
       revision = _validId(revision ?? _id()),
       name = name.trim(),
       children = List.unmodifiable(children.map(_validId)),
       ancestors = List.unmodifiable(ancestors.map(_validId)),
       params = List.unmodifiable(params) {
    if (this.name.isEmpty || this.ancestors.contains(this.revision))
      throw const FormatException('请核对库条目的名称或版本。');
    if (kind == FlowKind.recipe) {
      if (this.children.isNotEmpty) throw const FormatException('配方不能引用其他条目。');
      FlowParam.validate(this.params);
    } else if (kind != FlowKind.step && this.children.isEmpty) {
      throw FormatException('请先添加${kind.child!.description}。');
    }
  }
  Map<String, dynamic> get _content => {
    ...extra,
    if (lifecycle != TemplateState.active) 'lifecycle': lifecycle.name,
    if (lifecycleNote.isNotEmpty) 'lifecycleNote': lifecycleNote,
    'kind': kind.name,
    'name': name,
    'note': note,
    'hint': hint,
    'equipment': equipment,
    'category': category,
    'params': [for (final p in params) p.toJson()],
    'children': children,
    'deleted': deleted,
  };
  Map<String, dynamic> toJson() => {
    'id': id,
    'revision': revision,
    'ancestors': ancestors,
    ..._content,
  };
  factory FlowItem.fromJson(Map<String, dynamic> j) => FlowItem(
    lifecycle: TemplateState.values.byName(j['lifecycle'] ?? 'active'),
    lifecycleNote: j['lifecycleNote'] ?? '',
    extra: extraFields(j, const {
      'lifecycle',
      'lifecycleNote',
      'id',
      'revision',
      'ancestors',
      'kind',
      'name',
      'note',
      'hint',
      'equipment',
      'category',
      'params',
      'children',
      'deleted',
    }),
    id: _validId(j['id']),
    revision: _validId(j['revision']),
    kind: FlowKind.values.byName(j['kind']),
    name: j['name'],
    note: j['note'],
    hint: j['hint'],
    equipment: j['equipment'],
    category: j['category'],
    deleted: j['deleted'],
    children: List<String>.from(j['children']),
    ancestors: List<String>.from(j['ancestors']),
    params: [for (final p in j['params'] as List) FlowParam.fromJson(p)],
  );
  FlowItem _revise({
    Map<String, dynamic>? extra,
    String? id,
    String? name,
    String? revision,
    Iterable<String>? parents,
    bool? deleted,
    List<String>? children,
  }) => FlowItem(
    extra: extra ?? this.extra,
    lifecycle: lifecycle,
    lifecycleNote: lifecycleNote,
    kind: kind,
    id: id ?? this.id,
    name: name ?? this.name,
    revision: revision,
    note: note,
    hint: hint,
    category: category,
    equipment: equipment,
    params: params,
    deleted: deleted ?? this.deleted,
    children: children ?? this.children,
    ancestors: parents ?? [],
  );
}

Map<String, FlowItem> _readLibrary(dynamic raw) {
  if (raw == null) return {};
  const invalid = FormatException('Flow 库格式不正确，请核对备份或同步版本。');
  try {
    final result = <String, FlowItem>{};
    for (final j in raw as List) {
      final item = FlowItem.fromJson(j);
      if (result.containsKey(item.id)) throw invalid;
      result[item.id] = item;
    }
    for (final item in result.values) {
      if (item.children.any((id) => result[id]?.kind != item.kind.child))
        throw invalid;
    }
    return result;
  } on TypeError {
    throw invalid;
  } on ArgumentError {
    throw invalid;
  }
}

String _flowKey(String value) => sha256
    .convert(utf8.encode('flow-library/$value'))
    .toString()
    .substring(0, 32);

extension FlowLibrary on LabStore {
  List<FlowItem> library(FlowKind kind) =>
      _library.values.where((i) => i.kind == kind && !i.deleted).toList()
        ..sort((a, b) {
          int rank(FlowItem i) => switch (i.lifecycle) {
            TemplateState.golden => 0,
            TemplateState.active => 1,
            TemplateState.deprecated => 2,
          };
          return rank(a) == rank(b)
              ? a.name.compareTo(b.name)
              : rank(a).compareTo(rank(b));
        });
  FlowItem? libraryItem(String? id) {
    final i = _library[id];
    return i == null || i.deleted ? null : i;
  }

  List<Map<String, dynamic>> _libraryJson([
    Map<String, FlowItem> updates = const {},
  ]) {
    final all = {..._library, ...updates};
    return [for (final k in all.keys.toList()..sort()) all[k]!.toJson()];
  }

  void _checkLibraryItem(
    FlowItem item, [
    Map<String, FlowItem> pending = const {},
  ]) {
    for (final id in item.children) {
      if ((pending[id] ?? libraryItem(id))?.kind != item.kind.child)
        throw FormatException(
          '「${item.name}」引用的${item.kind.child!.description}已删除，请编辑后重新选择。',
        );
    }
  }

  // Project old settings deterministically without rewriting them during the
  // verified notebook copy. Retain tombstones to prevent re-import on restart.
  void _includeLegacy() {
    void put(FlowItem i) => _library.putIfAbsent(i.id, () => i);
    String key(String s) => _flowKey('legacy/$s');
    for (final e in customTemplates.entries) {
      if (e.value.isEmpty || e.value.first.trim().isEmpty) continue;
      final id = key(e.key);
      if (_library.containsKey(id)) continue;
      final recipe = key('recipe/${e.key}');
      final labels = <String>{'异常', '实际参数', '设备'};
      String distinct(String field) {
        var label = field.trim();
        while (!labels.add(label)) {
          label += '（模板）';
        }
        return label;
      }

      put(
        FlowItem(
          kind: FlowKind.recipe,
          id: recipe,
          revision: key('r/$recipe'),
          name: e.value.first,
          category: '旧参数模板',
          params: [
            for (final f in e.value.skip(1))
              if (f.trim().isNotEmpty) FlowParam(distinct(f)),
          ],
        ),
      );
      put(
        FlowItem(
          kind: FlowKind.step,
          id: id,
          revision: key('r/$id'),
          name: e.value.first,
          children: [recipe],
        ),
      );
    }
    for (final stage in flowTemplates) {
      final id = key(stage.id);
      if (_library.containsKey(id) ||
          stage.tasks.isEmpty ||
          stage.name.trim().isEmpty)
        continue;
      final ids = <String>[];
      for (final t in stage.tasks) {
        final sid = key('${stage.id}/${t.id}');
        final choices = <String>[];
        for (final r in [
          if (t.recipe != null) t.recipe!,
          ...t.recipes.where((r) => r != t.recipe),
        ]) {
          final rid = key(
            choices.isEmpty ? 'recipe/$sid' : 'recipe/$sid/${choices.length}',
          );
          choices.add(rid);
          put(
            FlowItem(
              kind: FlowKind.recipe,
              id: rid,
              revision: key('r/$rid'),
              name: r.name.isEmpty ? t.name : r.name,
              equipment: r.equipment,
              note: r.note,
              category: r.category,
              params: r.params,
            ),
          );
        }
        put(
          FlowItem(
            kind: FlowKind.step,
            id: sid,
            revision: key('r/$sid'),
            name: t.name,
            hint: t.hint,
            note: t.note,
            children: choices,
          ),
        );
        ids.add(sid);
      }
      put(
        FlowItem(
          kind: FlowKind.module,
          id: id,
          revision: key('r/$id'),
          name: stage.name,
          children: ids,
        ),
      );
    }
  }

  String? libraryNameError(FlowKind kind, String name) {
    final trimmed = name.trim();
    if (_library.values.any(
      (i) => !i.deleted && i.kind == kind && i.name == trimmed,
    )) {
      return '已有同名条目，请换一个名字。';
    }
    return null;
  }

  void _checkLibraryName(FlowKind kind, String name) {
    final issue = libraryNameError(kind, name);
    if (issue != null) throw FormatException(issue);
  }

  FlowItem libraryCopySeed(FlowItem source) {
    if (!LabPlatform.current.desktop) return source;
    final names = library(source.kind).map((i) => i.name).toSet();
    final base = source.name.replaceFirst(RegExp(r'（副本(?: \d+)?）$'), '');
    var name = '$base（副本）';
    for (var n = 2; names.contains(name); n++) {
      name = '$base（副本 $n）';
    }
    return source._revise(id: _id(), name: name);
  }

  FlowItem saveLibraryItem(
    FlowItem item, {
    FlowItem? previous,
    Iterable<FlowItem> created = const [],
  }) {
    final old = _library[item.id];
    if (old?.revision != previous?.revision ||
        old?.kind != previous?.kind ||
        old?.deleted == true ||
        old != null && old.kind != item.kind)
      throw StateError('库条目已变化，请重新打开。');
    // Legacy and synced entries can share a name. Allow editing them in place.
    if (LabPlatform.current.desktop && item.name != old?.name) {
      _checkLibraryName(item.kind, item.name);
    }
    final pending = <String, FlowItem>{};
    final names = <(FlowKind, String)>{(item.kind, item.name)};
    for (final child in created) {
      if (child.deleted ||
          child.id == item.id ||
          _library.containsKey(child.id) ||
          pending.containsKey(child.id) ||
          !names.add((child.kind, child.name))) {
        throw const FormatException('请检查新条目的名称和引用。');
      }
      _checkLibraryName(child.kind, child.name);
      pending[child.id] = child;
    }
    pending[item.id] = item;
    for (final entry in pending.values) {
      _checkLibraryItem(entry, pending);
    }
    final saved = item._revise(
      extra: old?.extra,
      parents: old == null ? [] : [...old.ancestors, old.revision],
    );
    _commit([], local: true, libraryChanges: {...pending, saved.id: saved});
    return saved;
  }

  void removeLibraryItem(FlowItem item) {
    if (libraryItem(item.id)?.revision != item.revision)
      throw StateError('库条目已变化，请重新打开。');
    final used = _library.values
        .where((i) => !i.deleted && i.children.contains(item.id))
        .firstOrNull;
    if (used != null) throw StateError('「${used.name}」仍在使用此条目，请先移除引用。');
    _commit(
      [],
      local: true,
      libraryChanges: {
        item.id: item._revise(
          deleted: true,
          parents: [...item.ancestors, item.revision],
        ),
      },
    );
  }

  FlowItem importPreset(FlowPlan plan, {bool moduleOnly = false}) {
    plan.validate();
    final changes = <String, FlowItem>{};
    String add(
      FlowKind kind,
      String name,
      List<String> children, {
      String hint = '',
    }) {
      final i = FlowItem(
        kind: kind,
        name: name,
        children: children,
        hint: hint,
      );
      changes[i.id] = i;
      return i.id;
    }

    final modules = [
      for (final s in plan.stages)
        add(FlowKind.module, s.name, [
          for (final t in s.tasks) add(FlowKind.step, t.name, [], hint: t.hint),
        ]),
    ];
    final id = moduleOnly
        ? modules.single
        : add(FlowKind.flow, plan.name, modules);
    _commit([], local: true, libraryChanges: changes);
    return changes[id]!;
  }

  bool canImport(FlowItem item) =>
      !item.deleted &&
      item.children.every((id) {
        final child = libraryItem(id);
        return child != null &&
            child.kind == item.kind.child &&
            canImport(child);
      });
  FlowPlan libraryPlan(FlowItem root, {String? recipeId}) {
    FlowItem read(String id) {
      final i = libraryItem(id);
      if (i == null) throw const FormatException('缺少库条目，请重新选择。');
      _checkLibraryItem(i);
      return i;
    }

    final entry = read(root.id);
    if (root.revision != entry.revision) throw StateError('条目已更新，请重新选择。');
    FlowTask task(FlowItem s, [String? moduleId]) {
      final rid = recipeId ?? s.defaultRecipeId;
      if (rid != null && !s.children.contains(rid))
        throw const FormatException('请选择本步骤的配方。');
      return FlowTask(
        name: s.name,
        hint: s.hint,
        sourceStepId: s.id,
        sourceModuleId: moduleId,
        sourceFlowId: entry.kind == FlowKind.flow ? entry.id : null,
        note: s.note,
        recipes: [
          for (final id in s.children)
            TaskRecipe.fromItem(read(id), source: id),
        ],
        recipeIndex: rid == null ? 0 : s.children.indexOf(rid),
      );
    }

    FlowStage stage(FlowItem m) => FlowStage(
      name: m.name,
      tasks: [for (final id in m.children) task(read(id), m.id)],
    );
    return FlowPlan(
      name: entry.name,
      sourceFlowId: entry.kind == FlowKind.flow ? entry.id : null,
      stages: switch (entry.kind) {
        FlowKind.flow => [for (final id in entry.children) stage(read(id))],
        FlowKind.module => [stage(entry)],
        FlowKind.step => [
          FlowStage(name: '补充工艺', tasks: [task(entry)]),
        ],
        FlowKind.recipe => throw const FormatException('请先选择工艺步骤。'),
      },
    )..validate();
  }

  Map<String, FlowItem> _mergeLibrary(
    Map<String, FlowItem> incoming, {
    bool backup = false,
  }) {
    final updates = <String, FlowItem>{};
    final restored = <String, String>{};
    // Restore from leaves up, so a recovered parent never points at a
    // different local recipe just because the old IDs match.
    for (final kind in FlowKind.values.reversed) {
      for (final other in incoming.values.where((i) => i.kind == kind)) {
        final old = _library[other.id];
        if (old != null && old.kind != kind)
          throw const FormatException('库条目类型冲突。');
        final children = other.children.map((c) => restored[c] ?? c).toList();
        if (backup &&
            !other.deleted &&
            (!listEquals(children, other.children) ||
                old != null &&
                    jsonEncode(old._content) != jsonEncode(other._content))) {
          var key = _backupCopyId(
            'flow/${other.revision}/${children.join(",")}',
          );
          while (_library.containsKey(key) &&
              _library[key]!.revision != _flowKey(key)) {
            key = _backupCopyId(key);
          }
          restored[other.id] = key;
          if (!_library.containsKey(key))
            updates[key] = other._revise(
              id: key,
              revision: _flowKey(key),
              children: children,
              name: '${other.name}（备份恢复）',
            );
          continue;
        }
        if (old == null) {
          updates[other.id] = other;
          continue;
        }
        if (backup ||
            old.revision == other.revision ||
            old.ancestors.contains(other.revision))
          continue;
        if (other.ancestors.contains(old.revision)) {
          updates[other.id] = other;
          continue;
        }
        final parents = {
          ...old.ancestors,
          ...other.ancestors,
          old.revision,
          other.revision,
        }.toList()..sort();
        final winner =
            (old.deleted != other.deleted
                ? old.deleted
                : old.revision.compareTo(other.revision) < 0)
            ? old
            : other;
        final copy = winner == old ? other : old;
        updates[winner.id] = winner._revise(
          revision: _flowKey(parents.join(',')),
          parents: parents,
        );
        if (!copy.deleted &&
            jsonEncode(copy._content) != jsonEncode(winner._content)) {
          final key = _flowKey('conflict/${copy.revision}');
          if (!_library.containsKey(key) && !incoming.containsKey(key))
            updates[key] = copy._revise(
              id: key,
              revision: copy.revision,
              name: '${copy.name}（冲突副本）',
            );
        }
      }
    }
    return updates;
  }
}
