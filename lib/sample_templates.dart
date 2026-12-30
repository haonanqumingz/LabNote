part of 'model.dart';

// A template contains reusable settings only. Actual values come from the
// execution itself, never from a plan that may have changed since then.
List<FlowParam> executionParams(LabStep step, TaskRecipe? recipe) {
  final known = {
    for (final p in recipe?.params ?? const <FlowParam>[]) p.label: p,
  };
  final params = <FlowParam>[];
  for (final e in step.fields.entries) {
    if (e.key == '设备' || e.key == '异常') continue;
    final preset = known[e.key];
    var name = preset?.name ?? e.key;
    if (e.key == '实际参数') {
      name = '工艺参数';
      while (step.fields.containsKey(name)) {
        name += '（补充）';
      }
    }
    params.add(FlowParam(name, e.value, preset?.unit ?? ''));
  }
  return params;
}

class TemplateStep {
  final FlowStage? stage;
  final FlowTask? plan;
  final FlowEvent? actual;
  TemplateStep(this.stage, this.plan, this.actual);
  String get moduleName => stage?.name ?? '方案外工艺';
  String get name => actual?.step.title ?? plan!.name;
  TaskRecipe? get recipe => actual == null ? plan!.recipe : actual!.link.recipe;
  Iterable<TaskRecipe> get alternatives =>
      (plan?.recipes ?? const <TaskRecipe>[]).where(
        (candidate) => recipe?.sameSettings(candidate) != true,
      );
  String get equipment =>
      actual == null ? plan!.equipment : actual!.step.fields['设备'] ?? '';
  late final List<FlowParam> params = actual == null
      ? plan!.params
      : executionParams(actual!.step, recipe ?? plan?.recipe);
  bool get hasRecipe =>
      equipment.isNotEmpty ||
      params.isNotEmpty ||
      recipe?.name.isNotEmpty == true;
  String get summary => [
    if (recipe?.name.isNotEmpty == true) recipe!.name,
    if (equipment.isNotEmpty) equipment,
    for (final p in params) '${p.name} ${p.value} ${p.unit}'.trim(),
    if (plan?.hint.isNotEmpty == true && actual == null) plan!.hint,
  ].join(' · ');
}

// The preview and the transaction use the very same rows, including repeated
// occurrences of a Step. Never infer a source template from a display name.
class SampleTemplates {
  final LabStore store;
  final SampleRoute route;
  SampleTemplates(this.store, this.route) : version = store.dataVersion {
    for (final stage in route.plan?.stages ?? const <FlowStage>[]) {
      for (final task in stage.tasks) {
        final e = route.current[task.id];
        if (route.state.skipped.containsKey(task.id) ||
            route.pendingRework.contains(task.id) ||
            e != null && route.issue(e)) {
          skipped++;
          continue;
        }
        rows.add(TemplateStep(stage, task, e));
      }
    }
    for (final e in route.active) {
      if (e.link.task.isEmpty && e.link.parent.isEmpty) {
        if (route.issue(e)) {
          skipped++;
          continue;
        }
        rows.add(TemplateStep(null, null, e));
      }
    }
  }
  final int version;
  final rows = <TemplateStep>[];
  int skipped = 0;
  FlowItem? get original {
    final item = store.libraryItem(route.plan?.sourceFlowId);
    return item?.kind == FlowKind.flow ? item : null;
  }

  FlowItem save(
    FlowKind kind,
    String name,
    List<TemplateStep> selected, {
    FlowItem? replace,
  }) {
    if (store.dataVersion != version) throw StateError('数据已变化，请重新打开回存预览。');
    if (name.trim().isEmpty) throw const FormatException('请填写模板名称。');
    if (selected.isEmpty ||
        !listEquals(rows.where(selected.toSet().contains).toList(), selected)) {
      throw const FormatException('请按顺序选择要保存的步骤。');
    }
    if ((kind == FlowKind.recipe || kind == FlowKind.step) &&
        selected.length != 1) {
      throw const FormatException('请只选择一步。');
    }
    if (kind == FlowKind.module &&
        rows.indexOf(selected.last) - rows.indexOf(selected.first) + 1 !=
            selected.length) {
      throw const FormatException('请选择连续的步骤。');
    }
    if (replace != null &&
        (kind != FlowKind.flow ||
            replace.id != original?.id ||
            replace.revision != original?.revision)) {
      throw StateError('原模板已变化，请重新确认。');
    }
    if (replace == null) store._checkLibraryName(kind, name);
    final changes = <String, FlowItem>{};
    final existing = <String, String>{
      for (final item in store._library.values)
        if (!item.deleted) jsonEncode(item._content): item.id,
    };
    String child(FlowItem item) {
      final key = jsonEncode(item._content);
      return existing.putIfAbsent(key, () {
        changes[item.id] = item;
        return item.id;
      });
    }

    FlowItem recipe(TemplateStep row, String title) => FlowItem(
      kind: FlowKind.recipe,
      name: title,
      equipment: row.equipment,
      params: row.params,
      category: row.recipe?.category ?? '',
      note: row.recipe?.note ?? '',
    );
    FlowItem step(TemplateStep row, String title) => FlowItem(
      kind: FlowKind.step,
      name: title,
      hint: row.plan?.hint ?? '',
      note: row.plan?.note ?? '',
      children: [
        if (row.hasRecipe)
          child(
            recipe(
              row,
              row.recipe?.name.isNotEmpty == true ? row.recipe!.name : row.name,
            ),
          ),
        for (final other in row.alternatives)
          child(
            FlowItem(
              kind: FlowKind.recipe,
              name: other.name.isEmpty ? row.name : other.name,
              params: other.params,
              category: other.category,
              equipment: other.equipment,
              note: other.note,
            ),
          ),
      ],
    );
    FlowItem module(List<TemplateStep> group, String title) => FlowItem(
      kind: FlowKind.module,
      name: title,
      children: [for (final row in group) child(step(row, row.name))],
    );
    final groups = <FlowStage?, List<TemplateStep>>{};
    for (final row in selected) {
      (groups[row.stage] ??= []).add(row);
    }
    final root = switch (kind) {
      FlowKind.recipe => recipe(selected.single, name),
      FlowKind.step => step(selected.single, name),
      FlowKind.module => module(selected, name),
      FlowKind.flow => FlowItem(
        kind: kind,
        name: name,
        id: replace?.id,
        lifecycle: replace?.lifecycle ?? TemplateState.active,
        lifecycleNote: replace?.lifecycleNote ?? '',
        extra: replace?.extra ?? const {},
        note: replace?.note ?? '',
        ancestors: [
          if (replace != null) ...[...replace.ancestors, replace.revision],
        ],
        children: [
          for (final group in groups.values)
            child(module(group, group.first.moduleName)),
        ],
      ),
    };
    changes[root.id] = root;
    store._commit([], local: true, libraryChanges: changes);
    return root;
  }
}
