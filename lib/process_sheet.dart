part of 'flow.dart';

// An execution and its supplements are separate observations. Group by task
// identity, never by display number, recipe name or user-correctable timestamp.
class ProcessSheet {
  final SampleRoute route;
  ProcessSheet(this.route);

  // A v9 FlowPlan must contain a step in every module. Keep named, empty
  // modules in the existing extension map until their first step is added.
  late final List<FlowStage> modules = () {
    final stages = [...?route.plan?.stages];
    final placeholders = route.state.extra['emptyModules'];
    if (placeholders is List) {
      for (final value in placeholders) {
        if (value is! Map ||
            value['index'] is! int ||
            value['name'] is! String ||
            value['id'] is! String)
          continue;
        if (stages.any((s) => s.id == value['id'])) continue;
        stages.insert(
          (value['index'] as int).clamp(0, stages.length),
          FlowStage(id: value['id'], name: value['name'], tasks: const []),
        );
      }
    }
    return List<FlowStage>.unmodifiable(stages);
  }();

  // Orphaned and legacy notes remain visible outside the modules.
  late final Map<String, List<FlowEvent>> notes = () {
    final tasks =
        route.plan?.tasks.map((t) => t.id).toSet() ?? const <String>{};
    final result = <String, List<FlowEvent>>{};
    for (final e in route.events) {
      final key = e.link.noteTaskId;
      if (key != null && tasks.contains(key) && e.step.kind == 'note') {
        (result[key] ??= []).add(e);
      }
    }
    return result;
  }();

  late final Map<String, List<FlowEvent>> supplements = () {
    final children = <String, List<FlowEvent>>{};
    for (final e in route.events) {
      if (e.link.additive) (children[e.link.parent] ??= []).add(e);
    }
    return children;
  }();

  // A correction draft must target the exact execution, not the most recent
  // addition to a step, and may never reopen a historical round for editing.
  String? activeTaskFor(String eventKey) {
    final event = route.byKey[eventKey];
    if (event == null) return null;
    final base = event.link.additive ? route.byKey[event.link.parent] : event;
    if (base == null || route.current[base.link.task]?.key != base.key)
      return null;
    return base.link.task;
  }

  late final Map<String, List<FlowEvent>> attempts = () {
    final result = <String, List<FlowEvent>>{};
    void add(FlowEvent e) {
      if (e.link.task.isEmpty || !e.isProcess || e.link.parent.isNotEmpty)
        return;
      (result[e.link.task] ??= []).addAll([e, ...?supplements[e.key]]);
    }

    for (final round in route.rounds) {
      for (final key in round.keys) {
        final e = route.byKey[key];
        if (e != null) add(e);
      }
    }
    for (final e in route.active) {
      add(e);
    }
    return result;
  }();

  FlowRound? retainedBefore(FlowEvent e) {
    for (final round in route.rounds.reversed) {
      if (round.retained != null) {
        if (round.retained!.contains(e.key)) return round;
        continue;
      }
      // v2.3.0 did not save the unselected keys. Only describe the known
      // chronological relationship; never infer whether a result was valid.
      final tasks = route.plan?.tasks;
      final start =
          tasks?.indexWhere(
            (t) => t.id == route.state.links[round.start]?.task,
          ) ??
          -1;
      if (start >= 0 &&
          tasks!.indexWhere((t) => t.id == e.link.task) > start &&
          e.step.time.isBefore(round.time) &&
          e.step.enteredAt.isBefore(round.time))
        return round;
    }
    return null;
  }

  String pendingReason(String task) {
    final pending = route.state.extra['pendingIssues'];
    return pending is Map && pending[task] is String ? pending[task] : '';
  }

  bool abnormal(String task) =>
      pendingReason(task).isNotEmpty ||
      (attempts[task]?.any(route.issue) ?? false);
  bool canConfirm(String task) {
    final rows = attempts[task] ?? const <FlowEvent>[];
    return rows.length > 1 &&
        route.current.containsKey(task) &&
        !route.issue(rows.last) &&
        rows.any(route.issue);
  }

  bool recovered(String task) {
    final rows = attempts[task] ?? const <FlowEvent>[];
    return rows.length > 1 &&
        route.current.containsKey(task) &&
        !abnormal(task) &&
        rows.last.link.extra['verifiedNormal'] == true;
  }

  late final Set<String> unresolved = {
    for (final e in route.events.where(route.issue))
      e.link.attemptGroup.isNotEmpty
          ? e.link.attemptGroup
          : route.byKey[e.link.parent]?.link.task.isNotEmpty == true
          ? route.byKey[e.link.parent]!.link.task
          : e.key,
    for (final t in route.plan?.tasks ?? const <FlowTask>[])
      if (pendingReason(t.id).isNotEmpty) t.id,
  };
}

extension SheetWorkspace on FlowWorkspace {
  Future<void> batchStatus(Set<String> ids, String status, String note) {
    if (data.archived ||
        ids.isEmpty ||
        !samples.map((s) => s.id).toSet().containsAll(ids) ||
        !const {'进行中', '外发中', '暂停', '完成', '报废'}.contains(status))
      throw StateError('请核对项目和样品状态。');
    return _write(
      changed: {
        for (final id in ids)
          id: route(id).state.edit(status: status, statusNote: note.trim()),
      },
    );
  }

  // The callbacks below only rearrange existing objects or insert new ones.
  // They must not replace a locked task or detach its samples/attachments.
  Future<void> _saveSheet(String id, List<FlowStage> stages) {
    final state = route(id).state;
    final nonempty = stages.where((s) => s.tasks.isNotEmpty).toList();
    final empty = [
      for (final (i, s) in stages.indexed)
        if (s.tasks.isEmpty) {'index': i, 'id': s.id, 'name': s.name},
    ];
    final extra = {...state.extra}..remove('emptyModules');
    if (empty.isNotEmpty) extra['emptyModules'] = empty;
    final plan = nonempty.isEmpty
        ? null
        : state.plan?.withStages(nonempty) ??
              FlowPlan(name: '本片工艺', stages: nonempty);
    plan?.validate();
    return _write(
      changed: {
        id: state.edit(plan: plan, clearPlan: plan == null, extra: extra),
      },
    );
  }

  Future<void> insertModule(String id, int position, FlowStage stage) {
    final stages = [...route(id).sheet.modules];
    if (stage.name.trim().isEmpty || stages.any((s) => s.id == stage.id))
      throw const FormatException('请核对模块名称与来源。');
    stages.insert(position, stage);
    return _saveSheet(id, stages);
  }

  Future<void> editEmptyModule(String id, String moduleId, {String? name}) {
    final stages = [...route(id).sheet.modules];
    final index = stages.indexWhere((s) => s.id == moduleId && s.tasks.isEmpty);
    if (index < 0) throw StateError('模块已变化。');
    if (name == null) {
      stages.removeAt(index);
    } else {
      if (name.trim().isEmpty) throw const FormatException('请填写模块名。');
      stages[index] = FlowStage(
        id: moduleId,
        name: name.trim(),
        tasks: const [],
      );
    }
    return _saveSheet(id, stages);
  }

  Future<void> insertTask(
    String id,
    String moduleId,
    int position,
    FlowTask task,
  ) {
    final stages = [...route(id).sheet.modules];
    final index = stages.indexWhere((s) => s.id == moduleId);
    if (index < 0 || route(id).locked.contains(task.id))
      throw StateError('模块或步骤已变化。');
    final stage = stages[index];
    stages[index] = FlowStage(
      id: stage.id,
      name: stage.name,
      tasks: [...stage.tasks]..insert(position, task),
    );
    return _saveSheet(id, stages);
  }

  Future<void> reorderSheet(String id, List<String> ids, {String? moduleId}) {
    final stages = [...route(id).sheet.modules];
    List<T> permute<T>(Map<String, T> items) {
      if (ids.length != items.length ||
          ids.toSet().length != items.length ||
          !items.keys.toSet().containsAll(ids))
        throw StateError('排序范围已变化，请重新打开。');
      return [for (final key in ids) items[key]!];
    }

    if (moduleId == null)
      return _saveSheet(id, permute({for (final s in stages) s.id: s}));
    final i = stages.indexWhere((s) => s.id == moduleId);
    if (i < 0) throw StateError('模块已变化。');
    final stage = stages[i];
    stages[i] = FlowStage(
      id: moduleId,
      name: stage.name,
      tasks: permute({for (final t in stage.tasks) t.id: t}),
    );
    return _saveSheet(id, stages);
  }

  Future<void> markPending(String id, String task, String reason) {
    final r = route(id);
    if (r.pendingTask(task) == null) throw StateError('步骤已变化。');
    final pending = {
      for (final t in r.plan!.tasks)
        if (r.sheet.pendingReason(t.id).isNotEmpty)
          t.id: r.sheet.pendingReason(t.id),
    };
    if (reason.trim().isEmpty) {
      pending.remove(task);
    } else {
      pending[task] = reason.trim();
    }
    return _write(
      changed: {
        id: r.state.edit(extra: {...r.state.extra, 'pendingIssues': pending}),
      },
    );
  }

  Future<void> confirmRecovery(String id, String task) {
    final r = route(id);
    if (!r.sheet.canConfirm(task)) throw StateError('请先完成新一次操作并核对结果。');
    final attempts = r.sheet.attempts[task]!;
    final latest = attempts.last;
    return _write(
      changed: {
        id: r.state.edit(
          links: {
            ...r.state.links,
            latest.key: FlowLink.fromJson({
              ...latest.link.toJson(),
              'verifiedNormal': true,
            }),
          },
          issues: {
            ...r.state.issues,
            for (final e in attempts.where(r.issue)) e.key: false,
          },
        ),
      },
    );
  }
}
