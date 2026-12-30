part of 'model.dart';

// Keep project and sample changes in the existing versioned records. One
// transaction covers all participants, including legacy records and groups.
extension ProjectManagement on LabStore {
  Set<String> get archivedProjects => {
    for (final r in records)
      if (r.flow?.archived == true) r.project,
  };

  Set<String> get activeProjects {
    final hidden = archivedProjects;
    return {
      for (final r in records)
        if (r.project.trim().isNotEmpty && !hidden.contains(r.project))
          r.project,
    };
  }

  void batchLocation(FlowWorkspace w, Set<String> ids, String location) {
    _checkWorkspace(w);
    if (w.data.archived ||
        ids.isEmpty ||
        !w.samples.map((s) => s.id).toSet().containsAll(ids))
      throw StateError('请核对项目和样品。');
    _commit([
      for (final r in w.records)
        if (r.participants.any((s) => ids.contains(s.id)))
          r.edit(
            participants: [
              for (final s in r.participants)
                ids.contains(s.id) ? s.edit(location: location.trim()) : s,
            ],
          ),
    ], local: true);
  }

  void _checkWorkspace(FlowWorkspace w) {
    if (w.store != this ||
        w.version != dataVersion ||
        w.records.isEmpty ||
        w.records.where((r) => r.flow != null).length > 1) {
      throw StateError('项目已变化，请重新打开后再操作。');
    }
  }

  void editProject(
    FlowWorkspace w, {
    required String name,
    required String goal,
    required int color,
    bool? archived,
  }) {
    _checkWorkspace(w);
    name = name.trim();
    if (name.isEmpty) throw StateError('请填写项目名称。');
    if (records.any(
      (r) =>
          r.project != w.project &&
          r.project.trim().toLowerCase() == name.toLowerCase(),
    )) {
      throw StateError('已有同名项目，请更换名称。');
    }
    final flow = w.data.edit(color: color, archived: archived);
    final book = w.book;
    final changes = <LabRecord>[];
    if (name != w.project) {
      for (final r in _records.values) {
        if (r == book || r.project != w.project) continue;
        // An earlier deleted project with this name is a separate group.
        if (r.deletedAt != null &&
            r.trashBatch != null &&
            r.sampleSource == null)
          continue;
        changes.add(r.edit(project: name));
      }
    }
    changes.add(
      book == null
          ? LabRecord(
              title: '项目 · $name',
              project: name,
              purpose: goal.trim(),
              flow: flow,
            )
          : book.edit(
              title: book.title == '项目 · ${w.project}'
                  ? '项目 · $name'
                  : book.title,
              project: name,
              purpose: goal.trim(),
              flow: flow,
            ),
    );
    _commit(changes, local: true);
  }

  void deleteProject(FlowWorkspace w) {
    _checkWorkspace(w);
    final batch = _id();
    _commit([
      for (final r in w.records) r.edit(deleted: true, trashBatch: batch),
    ], local: true);
  }

  void checkSampleLabel(FlowWorkspace w, String label, [String? except]) {
    if (label.isEmpty ||
        label != label.trim() ||
        label.contains(RegExp(r'[,，、;；\r\n]'))) {
      throw StateError('请填写一个样品编号，不要包含分隔符。');
    }
    if (w.samples.any(
      (s) => s.id != except && s.label.toLowerCase() == label.toLowerCase(),
    )) {
      throw StateError('项目中已存在样品「$label」，请换一个编号。');
    }
  }

  void editSample(FlowWorkspace w, LabSample edited) {
    _checkWorkspace(w);
    final before = w.samples.where((s) => s.id == edited.id).firstOrNull;
    if (before == null) throw StateError('样品已不在此项目中。');
    checkSampleLabel(w, edited.label, edited.id);
    final reparent = before.parentId != edited.parentId;
    if (reparent &&
        records.any((r) => r.flow?.routes[edited.id]?.split != null)) {
      throw StateError('分片的来源母片随履历保留，不能更改。');
    }
    if (reparent &&
        edited.parentId != null &&
        !sampleCatalog.any((s) => s.id == edited.parentId)) {
      throw StateError('请选择样品库中已有的母片。');
    }
    final changes = <LabRecord>[];
    for (final r in _records.values) {
      final old = r.participants.where((s) => s.id == edited.id).firstOrNull;
      if (old == null) continue;
      final here = r.project == w.project && r.deletedAt == null;
      if (!here && !reparent) continue;
      final sample = old.edit(
        label: here ? edited.label : null,
        material: here ? edited.material : null,
        batch: here ? edited.batch : null,
        notes: here ? edited.notes : null,
        location: here ? edited.location : null,
        parentId: edited.parentId,
        clearParent: edited.parentId == null,
      );
      changes.add(
        r.edit(
          participants: [
            for (final s in r.participants)
              if (s.id == edited.id) sample else s,
          ],
        ),
      );
    }
    _commit(changes, local: true);
  }

  // Draft keys include the project name. Move a draft only when every
  // participant has moved together, and never overwrite another local draft.
  void _relocateDrafts(Iterable<String> changed, Map<String, LabRecord> next) {
    final from = <(String, String)>{};
    final destinations = <String, Set<String>>{};
    for (final id in changed) {
      final old = _records[id], now = next[id];
      final retained = {
        for (final s in now?.participants ?? const <LabSample>[]) s.id,
      };
      final previous = {
        for (final s in old?.participants ?? const <LabSample>[]) s.id,
      };
      if (old != null && old.deletedAt == null && !isComparisonGroup(old)) {
        for (final s in old.participants) {
          if (now == null ||
              now.project != old.project ||
              !retained.contains(s.id)) {
            from.add((old.project, s.id));
          }
        }
      }
      if (now == null || now.deletedAt != null || isComparisonGroup(now))
        continue;
      for (final s in now.participants) {
        if (old == null ||
            old.project != now.project ||
            !previous.contains(s.id)) {
          destinations.putIfAbsent(s.id, () => {}).add(now.project);
        }
      }
    }
    if (from.isEmpty || destinations.isEmpty) return;
    for (final e in drafts.entries) {
      if (!e.key.startsWith('flow.')) continue;
      try {
        final parts = jsonDecode(e.key.substring(5));
        if (parts is! List ||
            parts.length != 5 ||
            !from.contains((parts[0], parts[1])))
          continue;
        final targets = destinations[parts[1]];
        if (targets == null || targets.length != 1) continue;
        final data = jsonDecode(e.value);
        if (data is! Map ||
            data['samples'] is! List ||
            !(data['samples'] as List).every(
              (id) => destinations[id]?.contains(targets.single) == true,
            ))
          continue;
        parts[0] = targets.single;
        final key = 'flow.' + jsonEncode(parts);
        if (readDraft(key) != null) continue;
        _set('draft/$key', e.value);
        _db.execute('DELETE FROM settings WHERE k=?', ['draft/${e.key}']);
      } on FormatException {
        // Keep unreadable drafts available for manual recovery.
      }
    }
  }

  // Parentage is shared by every appearance of a physical specimen. Refresh
  // its index only when all incoming snapshots agree, also during sync.
  void _updateParents(Iterable<String> changed, Map<String, LabRecord> next) {
    final changedIds = <String>{};
    for (final id in changed) {
      final old = _records[id], now = next[id];
      if (old == null || now == null) continue;
      final parents = {for (final s in old.participants) s.id: s.parentId};
      for (final s in now.participants) {
        if (parents.containsKey(s.id) && parents[s.id] != s.parentId)
          changedIds.add(s.id);
      }
    }
    if (changedIds.isEmpty) return;
    final parents = <String, String?>{};
    for (final s in next.values.expand((r) => r.participants)) {
      if (parents.containsKey(s.id) && parents[s.id] != s.parentId) {
        throw StateError('同一片样品的母片信息不一致，请核对后再操作。');
      }
      parents[s.id] = s.parentId;
    }
    for (final id in changedIds) {
      final seen = {id};
      for (var p = parents[id]; p != null; p = parents[p]) {
        if (!seen.add(p)) throw StateError('不能选择该样品自身或其子片作为母片。');
      }
      _db.execute('UPDATE specimens SET parent=? WHERE id=?', [
        parents[id],
        id,
      ]);
    }
  }

  Future<void> copySamplePlan(
    FlowWorkspace w,
    LabSample s,
    String label,
  ) async {
    _checkWorkspace(w);
    checkSampleLabel(w, label);
    final plan = w.route(s.id).plan;
    if (plan == null) throw StateError('该样品暂无工艺方案。');
    await w.addSamples([
      LabSample(
        label: label,
        material: s.material,
        batch: s.batch,
        parentId: s.parentId,
      ),
    ], plan: plan);
  }

  void deleteSample(FlowWorkspace w, LabSample sample) =>
      _transfer(w, sample, null);
  void moveSample(FlowWorkspace w, LabSample sample, String project) =>
      _transfer(w, sample, FlowWorkspace(this, project));

  void _transfer(FlowWorkspace w, LabSample sample, FlowWorkspace? target) {
    _checkWorkspace(w);
    final id = sample.id;
    if (!w.samples.any((s) => s.id == id)) throw StateError('找不到此样品。');
    if (target != null) {
      _checkWorkspace(target);
      if (target.data.archived || target.samples.any((s) => s.id == id)) {
        throw StateError('目标项目已归档或已有这片样品。');
      }
      checkSampleLabel(target, sample.label);
    }
    final batch = _id();
    final changes = <LabRecord>[];
    final legacyIds = <String, String>{};
    // Split only this sample's scope. The other samples retain the original
    // step IDs and files. Keep legacy experiments separate from the plan.
    for (final r in [
      ...w.records.where((r) => r.flow == null),
      if (w.book != null) w.book!,
    ]) {
      if (isComparisonGroup(r) || !r.participants.any((s) => s.id == id))
        continue;
      final member = r.participants.firstWhere((s) => s.id == id);
      final scoped = [
        for (final step in r.allSteps)
          if (step.sampleIds.contains(id)) step.withSamples([id]),
      ];
      final remaining = [
        for (final step in r.allSteps)
          if (!step.sampleIds.contains(id))
            step
          else if (step.sampleIds.length > 1)
            step.withSamples(step.sampleIds.where((v) => v != id).toList()),
      ];
      final route = r.flow?.routes[id];
      final whole =
          r.flow == null && r.participants.length == 1 && remaining.isEmpty;
      if (whole) {
        changes.add(
          target == null
              ? r.edit(deleted: true, trashBatch: batch, sampleSource: r.id)
              : r.edit(project: target.project),
        );
        continue;
      }
      changes.add(
        r.edit(
          participants: r.participants.where((s) => s.id != id).toList(),
          steps: remaining,
          flow: r.flow?.edit(routes: {...r.flow!.routes}..remove(id)),
        ),
      );
      if (target == null) {
        changes.add(
          LabRecord(
            title: '样品 · ${sample.label}',
            project: w.project,
            participants: [member],
            steps: scoped,
            deletedAt: DateTime.now(),
            trashBatch: batch,
            sampleSource: r.id,
            flow: r.flow == null
                ? null
                : FlowBook(routes: {if (route != null) id: route}),
          ),
        );
      } else if (r.flow != null) {
        final book =
            target.book ??
            LabRecord(
              title: '项目 · ${target.project}',
              project: target.project,
              flow: const FlowBook(),
            );
        changes.add(_joinSample(book, member, scoped, route, legacyIds));
      } else {
        final split = LabRecord(
          title: r.title,
          project: target.project,
          created: r.created,
          batch: r.batch,
          material: r.material,
          purpose: r.purpose,
          conclusion: r.conclusion,
          done: r.done,
          participants: [member],
          steps: scoped,
        );
        changes.add(split);
        legacyIds[r.id] = split.id;
      }
    }
    _commit(changes, local: true);
  }

  // Return a shared step to its peers only if their copies still match.
  // If edited independently, keep both executions with separate identities.
  LabRecord _joinSample(
    LabRecord source,
    LabSample member,
    List<LabStep> steps,
    FlowState? route,
    Map<String, String> legacyIds,
  ) {
    if (source.participants.any(
      (s) =>
          s.id == member.id ||
          s.label.toLowerCase() == member.label.toLowerCase(),
    )) {
      throw StateError('原项目中已有相同编号或同一片样品，请先核对。');
    }
    final byId = {for (final step in source.allSteps) step.id: step};
    final renamed = <String, String>{};
    for (final step in steps) {
      final found = byId[step.id];
      if (_purged.contains('${source.id}/${step.id}') ||
          (found != null &&
              jsonEncode(found.withSamples([]).toJson()) !=
                  jsonEncode(step.withSamples([]).toJson()))) {
        renamed[step.id] = _id();
      }
    }
    for (final step in steps) {
      if (renamed.containsKey(step.instrument?.stepId))
        renamed[step.id] = _id();
    }
    for (final step in steps) {
      final parent = renamed[step.instrument?.stepId];
      final key = renamed[step.id] ?? step.id;
      final old = byId[key];
      byId[key] = old != null
          ? old.withSamples(
              [...old.sampleIds, member.id],
              sampleNotes: {...old.sampleNotes, ...step.sampleNotes},
            )
          : LabStep.fromJson({
              ...step.toJson(),
              'id': key,
              if (parent != null)
                'instrument': {...step.instrument!.toJson(), 'stepId': parent},
            });
    }
    return source.edit(
      participants: [...source.participants, member],
      steps: byId.values.toList(),
      flow: source.flow?.edit(
        routes: {
          ...source.flow!.routes,
          if (route != null) member.id: _rekeyRoute(route, renamed, legacyIds),
        },
      ),
    );
  }

  FlowState _rekeyRoute(
    FlowState route,
    Map<String, String> steps,
    Map<String, String> records,
  ) {
    if (steps.isEmpty && records.isEmpty) return route;
    String key(String value) {
      final pieces = value.split('/');
      if (pieces.length == 2)
        return '${records[pieces.first] ?? pieces.first}/${pieces.last}';
      return steps[value] ?? value;
    }

    return route.remapKeys(key);
  }

  List<LabRecord> get trashEntries =>
      {for (final r in trash) r.trashBatch ?? r.id: r}.values.toList();

  List<LabRecord> trashGroup(LabRecord r) => r.trashBatch == null
      ? [r]
      : trash.where((v) => v.trashBatch == r.trashBatch).toList();

  void _restoreBatch(LabRecord r) {
    final batch = trashGroup(r);
    final changes = <LabRecord>[];
    final consumed = <String>{};
    if (r.sampleSource == null) {
      if (records.any(
        (v) => v.project.trim().toLowerCase() == r.project.trim().toLowerCase(),
      )) {
        throw StateError('已有同名项目，请先给当前项目改名再恢复。');
      }
      changes.addAll(batch.map((v) => v.edit(deleted: false)));
    } else {
      if (batch.map((piece) => piece.sampleSource).toSet().length !=
              batch.length ||
          batch.any(
            (piece) =>
                piece.participants.length != 1 ||
                piece.participants.single.id != r.participants.single.id,
          )) {
        throw StateError('样品存在不同的删除版本，已保留原记录，请先核对冲突副本。');
      }
      final project = FlowWorkspace(this, r.project);
      final member = r.participants.single;
      if (project.samples.any(
        (s) =>
            s.id == member.id ||
            s.label.toLowerCase() == member.label.toLowerCase(),
      )) {
        throw StateError('原项目已有相同编号或同一片样品，请先核对。');
      }
      for (final piece in batch) {
        if (piece.id == piece.sampleSource) {
          changes.add(piece.edit(deleted: false));
          continue;
        }
        final source = _records[piece.sampleSource];
        if (source == null || source.deletedAt != null) {
          throw StateError('请先恢复原项目或原实验。');
        }
        if (source.project != piece.project) {
          throw StateError('原记录已属于其他项目，请核对后再恢复。');
        }
        changes.add(
          _joinSample(
            source,
            piece.participants.single,
            piece.allSteps,
            piece.flow?.routes[piece.participants.single.id],
            const {},
          ),
        );
        consumed.add(piece.id);
      }
    }
    _commit(changes, purges: consumed, local: true);
  }
}
