import 'dart:convert';
import 'model.dart';

part 'sample_split.dart';
part 'flow_addition.dart';
part 'flow_results.dart';
part 'process_sheet.dart';

String flowDraftKey(
  String project,
  String sampleId,
  String taskId, {
  bool note = false,
}) => 'flow.' + jsonEncode([project, sampleId, taskId, note, false]);

String _key(String? value) {
  if (value == null) return newLabId();
  if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(value))
    throw const FormatException('方案编号无效。');
  return value;
}

class FlowParam {
  final String name, value, unit;
  const FlowParam(this.name, [this.value = '', this.unit = '']);
  String get label => unit.isEmpty ? name : '$name ($unit)';
  Map<String, String> toJson() => {'name': name, 'value': value, 'unit': unit};
  factory FlowParam.fromJson(Map<String, dynamic> j) =>
      FlowParam(j['name'], j['value'], j['unit']);

  bool get isBlank =>
      name.trim().isEmpty && value.trim().isEmpty && unit.trim().isEmpty;

  // Keep the original row numbers until the form has passed validation.
  static Map<int, String> nameErrors(
    List<FlowParam> rows, {
    bool ignoreBlank = false,
  }) {
    final errors = <int, String>{};
    final first = <String, int>{};
    for (final (i, row) in rows.indexed) {
      if (ignoreBlank && row.isBlank) continue;
      final label = row.label.trim();
      if (row.name.trim().isEmpty) {
        errors[i] = '请补填参数名';
      } else if (const {'实际参数', '异常', '设备'}.contains(label)) {
        errors[i] = '「$label」是专用字段，请换个参数名';
      } else if (first[label] case final index?) {
        errors[i] = '与第 ${index + 1} 行重复，请换个参数名';
      } else {
        first[label] = i;
      }
    }
    return errors;
  }

  static void validate(List<FlowParam> params) {
    final errors = nameErrors(params);
    if (errors.isNotEmpty) {
      final e = errors.entries.first;
      throw FormatException('第 ${e.key + 1} 行${e.value}');
    }
  }
}

// Recipe choices are snapshots. A later library edit must not change a
// sample's presets or the recipe associated with an earlier execution.
class TaskRecipe {
  final String name, equipment, note, category;
  final String? sourceId;
  final List<FlowParam> params;
  String get label => name.isEmpty ? '本片参数' : name;
  String get description => [
    equipment,
    for (final p in params) '${p.label} ${p.value}'.trim(),
    note,
  ].where((s) => s.isNotEmpty).join(' · ');
  bool get isEmpty =>
      name.isEmpty &&
      equipment.isEmpty &&
      params.isEmpty &&
      note.isEmpty &&
      category.isEmpty &&
      sourceId == null;
  bool sameSettings(TaskRecipe other) {
    if (name != other.name ||
        equipment != other.equipment ||
        note != other.note ||
        category != other.category ||
        params.length != other.params.length)
      return false;
    for (final (i, p) in params.indexed) {
      final q = other.params[i];
      if (p.name != q.name || p.unit != q.unit || p.value != q.value)
        return false;
    }
    return true;
  }

  TaskRecipe({
    this.name = '',
    this.equipment = '',
    this.note = '',
    this.category = '',
    this.sourceId,
    List<FlowParam> params = const [],
  }) : params = List.unmodifiable(params) {
    FlowParam.validate(params);
  }

  factory TaskRecipe.fromItem(FlowItem item, {String? source}) {
    if (item.kind != FlowKind.recipe) throw const FormatException('请选择配方。');
    return TaskRecipe(
      name: item.name,
      equipment: item.equipment,
      note: item.note,
      category: item.category,
      sourceId: source,
      params: item.params,
    );
  }

  Map<String, dynamic> toJson() => {
    if (equipment.isNotEmpty) 'equipment': equipment,
    if (name.isNotEmpty) 'recipeName': name,
    if (note.isNotEmpty) 'recipeNote': note,
    if (category.isNotEmpty) 'recipeCategory': category,
    if (sourceId != null) 'sourceRecipeId': sourceId,
    if (params.isNotEmpty) 'params': [for (final p in params) p.toJson()],
  };
  factory TaskRecipe.fromJson(Map<String, dynamic> j) => TaskRecipe(
    equipment: j['equipment'] ?? '',
    name: j['recipeName'] ?? '',
    note: j['recipeNote'] ?? '',
    category: j['recipeCategory'] ?? '',
    sourceId: j['sourceRecipeId'],
    params: [for (final p in j['params'] as List? ?? []) FlowParam.fromJson(p)],
  );
}

class FlowTask {
  final String id, name, hint, note;
  final String? sourceStepId;
  final String? sourceModuleId, sourceFlowId;
  final List<TaskRecipe> recipes;
  final int recipeIndex;
  FlowTask({
    String? id,
    required this.name,
    this.hint = '',
    this.note = '',
    this.sourceStepId,
    this.sourceModuleId,
    this.sourceFlowId,
    this.recipeIndex = 0,
    List<TaskRecipe>? recipes,
    String equipment = '',
    String recipeName = '',
    String recipeNote = '',
    String? sourceRecipeId,
    List<FlowParam> params = const [],
  }) : id = _key(id),
       recipes = List.unmodifiable(
         recipes ??
             [
               if (recipeName.isNotEmpty ||
                   recipeNote.isNotEmpty ||
                   equipment.isNotEmpty ||
                   sourceRecipeId != null ||
                   params.isNotEmpty)
                 TaskRecipe(
                   name: recipeName,
                   note: recipeNote,
                   equipment: equipment,
                   sourceId: sourceRecipeId,
                   params: params,
                 ),
             ],
       ) {
    if (recipeIndex < 0 ||
        recipeIndex != 0 && recipeIndex >= this.recipes.length ||
        this.recipes.any((r) => r.isEmpty)) {
      throw const FormatException('所选配方不在当前步骤中。');
    }
  }

  bool get hasRecipe => recipes.isNotEmpty;
  TaskRecipe? get recipe => hasRecipe ? recipes[recipeIndex] : null;
  String get recipeName => recipe?.name ?? '';
  String get recipeNote => recipe?.note ?? '';
  String? get sourceRecipeId => recipe?.sourceId;
  String get equipment => recipe?.equipment ?? '';
  List<FlowParam> get params => recipe?.params ?? const [];
  Map<String, String> get preset => {
    if (equipment.isNotEmpty) '设备': equipment,
    for (final p in params) p.label: p.value,
  };
  String get notes => [note, recipeNote].where((s) => s.isNotEmpty).join(' · ');
  FlowTask _withChoices(List<TaskRecipe> choices, int index) => FlowTask(
    id: id,
    name: name,
    hint: hint,
    note: note,
    sourceStepId: sourceStepId,
    sourceModuleId: sourceModuleId,
    sourceFlowId: sourceFlowId,
    recipes: choices,
    recipeIndex: index,
  );

  FlowTask selectRecipe(int index) => _withChoices(recipes, index);

  FlowTask removeRecipeAt(int index) {
    final choices = [...recipes]..removeAt(index);
    final selected = index < recipeIndex ? recipeIndex - 1 : recipeIndex;
    return _withChoices(
      choices,
      choices.isEmpty ? 0 : selected.clamp(0, choices.length - 1),
    );
  }

  FlowTask insertRecipe(TaskRecipe added, {bool before = false}) {
    if (recipes.any(added.sameSettings)) {
      throw const FormatException('本步已有相同配方，可直接选用。');
    }
    final at = !hasRecipe || before ? recipeIndex : recipeIndex + 1;
    final choices = [...recipes]..insert(at, added);
    return _withChoices(
      choices,
      hasRecipe && before ? recipeIndex + 1 : recipeIndex,
    );
  }

  // Editing/removing a recipe affects only the active choice.
  FlowTask withRecipe(FlowItem? item, {String? source}) {
    if (item == null) return hasRecipe ? removeRecipeAt(recipeIndex) : this;
    final updated = TaskRecipe.fromItem(item, source: source);
    final existing = recipes.indexWhere(updated.sameSettings);
    if (existing >= 0 && existing != recipeIndex) return selectRecipe(existing);
    final choices = [...recipes];
    if (hasRecipe) {
      choices[recipeIndex] = updated;
    } else {
      choices.add(updated);
    }
    return _withChoices(choices, recipeIndex);
  }

  String get summary =>
      [recipeName, details].where((v) => v.isNotEmpty).join(' · ');
  String get details => [
    hint,
    ...preset.entries.map((e) => '${e.key} ${e.value}'.trim()),
    notes,
  ].where((v) => v.isNotEmpty).join(' · ');

  // Keep the selected preset at the old keys, even for multi-recipe steps.
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'hint': hint,
    if (note.isNotEmpty) 'note': note,
    if (sourceStepId != null) 'sourceStepId': sourceStepId,
    if (sourceModuleId != null) 'sourceModuleId': sourceModuleId,
    if (sourceFlowId != null) 'sourceFlowId': sourceFlowId,
    ...?recipe?.toJson(),
    if (recipes.length > 1) ...{
      'recipeIndex': recipeIndex,
      'alternatives': [
        for (final (i, r) in recipes.indexed)
          if (i != recipeIndex) r.toJson(),
      ],
    },
  };

  factory FlowTask.fromJson(Map<String, dynamic> j) {
    final active = TaskRecipe.fromJson(j);
    final others = [
      for (final r in j['alternatives'] as List? ?? []) TaskRecipe.fromJson(r),
    ];
    final int index = j['recipeIndex'] ?? 0;
    if (index < 0 ||
        index > others.length ||
        others.isNotEmpty && active.isEmpty) {
      throw const FormatException('步骤配方数据不完整。');
    }
    if (!active.isEmpty) others.insert(index, active);
    return FlowTask(
      id: j['id'] as String,
      name: j['name'],
      hint: j['hint'] ?? '',
      note: j['note'] ?? '',
      sourceStepId: j['sourceStepId'],
      sourceModuleId: j['sourceModuleId'],
      sourceFlowId: j['sourceFlowId'],
      recipes: others,
      recipeIndex: index,
    );
  }
}

class FlowStage {
  final String id, name;
  final List<FlowTask> tasks;
  FlowStage({String? id, required this.name, required List<FlowTask> tasks})
    : id = _key(id),
      tasks = List.unmodifiable(tasks);
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'tasks': tasks.map((t) => t.toJson()).toList(),
  };
  factory FlowStage.fromJson(Map<String, dynamic> j) => FlowStage(
    id: j['id'] as String,
    name: j['name'],
    tasks: [for (final t in j['tasks'] as List) FlowTask.fromJson(t)],
  );
}

class FlowPlan {
  final String name;
  final List<FlowStage> stages;
  final String? sourceFlowId;
  FlowPlan({
    required this.name,
    required List<FlowStage> stages,
    this.sourceFlowId,
  }) : stages = List.unmodifiable(stages);
  FlowPlan withStages(List<FlowStage> stages) =>
      FlowPlan(name: name, stages: stages, sourceFlowId: sourceFlowId);
  late final List<FlowTask> tasks = List.unmodifiable(
    stages.expand((s) => s.tasks),
  );
  FlowStage stageOf(String id) =>
      stages.firstWhere((s) => s.tasks.any((t) => t.id == id));
  void validate() {
    if (name.trim().isEmpty ||
        stages.isEmpty ||
        stages.any((s) => s.name.trim().isEmpty || s.tasks.isEmpty) ||
        tasks.any((t) => t.name.trim().isEmpty) ||
        tasks.map((t) => t.id).toSet().length != tasks.length ||
        stages.map((s) => s.id).toSet().length != stages.length)
      throw const FormatException('请核对方案、阶段和步骤。');
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    if (sourceFlowId != null) 'sourceFlowId': sourceFlowId,
    'stages': stages.map((s) => s.toJson()).toList(),
  };
  factory FlowPlan.fromJson(Map<String, dynamic> j) => FlowPlan(
    name: j['name'],
    sourceFlowId: j['sourceFlowId'] == null ? null : _key(j['sourceFlowId']),
    stages: [for (final s in j['stages'] as List) FlowStage.fromJson(s)],
  )..validate();
}

// Rounds refer to immutable executions. Restoring, deleting or hiding a row
// never copies its parameters or attachments to another sample or attempt.
class FlowRound {
  final List<String> keys;
  // Exact identities of later executions kept during this selective rework.
  final List<String>? retained;
  final String reason;
  final DateTime time;
  final String previousStatus, previousStatusNote, generatedStage;
  FlowRound(
    Iterable<String> entries,
    this.reason,
    this.time, {
    this.retained,
    this.previousStatus = '进行中',
    this.previousStatusNote = '',
    this.generatedStage = '',
  }) : keys = List.unmodifiable(entries) {
    if (keys.isEmpty) throw const FormatException('缺少返工起点。');
  }
  String get start => keys.first;
  Map<String, dynamic> toJson() => {
    'keys': keys,
    'previousStatus': previousStatus,
    if (previousStatusNote.isNotEmpty) 'previousStatusNote': previousStatusNote,
    'generatedStage': generatedStage,
    'reason': reason,
    'time': time.toUtc().toIso8601String(),
  };
  factory FlowRound.fromJson(Map<String, dynamic> j, {Map? retainedByStart}) =>
      FlowRound(
        List<String>.from(j['keys']),
        j['reason'],
        DateTime.parse(j['time']).toLocal(),
        retained: switch (retainedByStart?[j['keys'].first]) {
          final List kept => List<String>.unmodifiable(kept),
          _ => null,
        },
        previousStatus: j['previousStatus'] ?? '进行中',
        previousStatusNote: j['previousStatusNote'] ?? '',
        generatedStage: j['generatedStage'] ?? '',
      );
}

class FlowLink {
  final Map<String, dynamic> extra;
  final String task, stage, parent;
  // A removed step keeps its own attempt group, outside the live plan.
  // Reapplying the same template must never claim those old executions.
  final String archivedTask;
  final Set<String> archivedSources;
  bool get removed => archivedTask.isNotEmpty;
  String get attemptGroup => removed ? archivedTask : task;
  // A note belongs to a step without executing or locking that step.
  String? get noteTaskId => switch (extra['noteTaskId']) {
    final String id => id,
    _ => null,
  };
  final bool repair;
  final bool additive;
  final Set<String>? sumFields;
  final TaskRecipe? recipe;
  const FlowLink({
    this.additive = false,
    this.sumFields,
    this.extra = const {},
    this.recipe,
    this.task = '',
    this.archivedTask = '',
    this.archivedSources = const {},
    this.stage = '',
    this.parent = '',
    this.repair = false,
  });
  Map<String, dynamic> toJson() => {
    ...extra,
    'task': task,
    if (removed) 'archivedTask': archivedTask,
    if (archivedSources.isNotEmpty) 'archivedSources': archivedSources.toList(),
    'stage': stage,
    'parent': parent,
    'repair': repair,
    if (additive) 'additive': true,
    if (sumFields != null) 'sumFields': sumFields!.toList(),
    if (recipe != null) 'recipe': recipe!.toJson(),
  };
  factory FlowLink.fromJson(Map<String, dynamic> j) => FlowLink(
    extra: extraFields(j, const {
      'task',
      'archivedTask',
      'archivedSources',
      'stage',
      'parent',
      'repair',
      'additive',
      'sumFields',
      'recipe',
    }),
    task: j['task'],
    archivedTask: j['archivedTask'] == null ? '' : _key(j['archivedTask']),
    archivedSources: Set.unmodifiable(
      List<String>.from(j['archivedSources'] ?? const []),
    ),
    stage: j['stage'],
    parent: j['parent'],
    repair: j['repair'],
    additive: j['additive'] == true,
    sumFields: j['sumFields'] == null
        ? null
        : Set<String>.unmodifiable(List<String>.from(j['sumFields'])),
    recipe: j['recipe'] == null ? null : TaskRecipe.fromJson(j['recipe']),
  );
}

class FlowState {
  final SplitSnapshot? split;
  final Map<String, dynamic> extra;
  final Map<String, String> skipped;
  final Set<(String, String)> pinnedKeys;
  final String statusNote;
  final FlowPlan? plan;
  final String status;
  final List<FlowRound> rounds;
  final Map<String, FlowLink> links;
  final Map<String, bool> issues;
  FlowState({
    this.split,
    this.extra = const {},
    this.statusNote = '',
    Map<String, String> skipped = const {},
    Set<(String, String)> pinnedKeys = const {},
    this.plan,
    this.status = '进行中',
    this.links = const {},
    this.rounds = const [],
    this.issues = const {},
  }) : skipped = Map.unmodifiable(skipped),
       pinnedKeys = Set.unmodifiable(pinnedKeys);
  FlowState edit({
    Map<String, dynamic>? extra,
    FlowPlan? plan,
    bool clearPlan = false,
    String? status,
    String? statusNote,
    Map<String, String>? skipped,
    Set<(String, String)>? pinnedKeys,
    List<FlowRound>? rounds,
    Map<String, FlowLink>? links,
    Map<String, bool>? issues,
  }) => FlowState(
    split: split,
    extra: extra ?? this.extra,
    skipped: skipped ?? this.skipped,
    pinnedKeys: pinnedKeys ?? this.pinnedKeys,
    statusNote: statusNote ?? this.statusNote,
    plan: clearPlan ? null : plan ?? this.plan,
    status: status ?? this.status,
    rounds: List.unmodifiable(rounds ?? this.rounds),
    links: Map.unmodifiable(
      clearPlan || plan != null
          ? _linksForPlan(links ?? this.links, clearPlan ? null : plan)
          : links ?? this.links,
    ),
    issues: Map.unmodifiable(issues ?? this.issues),
  );

  // Keep notes in the timeline after a step is removed. Reusing a template
  // can reuse its task IDs and must not attach old notes to the new steps.
  Map<String, FlowLink> _linksForPlan(
    Map<String, FlowLink> links,
    FlowPlan? plan,
  ) {
    final ids = plan?.tasks.map((t) => t.id).toSet() ?? const <String>{};
    return links.map((key, link) {
      final id = link.noteTaskId;
      if (id == null || ids.contains(id)) return MapEntry(key, link);
      return MapEntry(
        key,
        FlowLink.fromJson(link.toJson()..remove('noteTaskId')),
      );
    });
  }

  late final Map<String, FlowRound> history = {
    for (final r in rounds)
      for (final k in r.keys) k: r,
  };
  FlowRound? roundOf(String key) =>
      history[links[key]?.parent.isNotEmpty == true ? links[key]!.parent : key];
  // Moving a sample and snapshotting a split both change record/step keys.
  // Keep linked readings, annotations and each rework round together.
  FlowState remapKeys(String Function(String) key) => edit(
    pinnedKeys: {for (final pin in pinnedKeys) (key(pin.$1), pin.$2)},
    links: {
      for (final e in links.entries)
        key(e.key): FlowLink(
          extra: e.value.extra,
          additive: e.value.additive,
          sumFields: e.value.sumFields,
          task: e.value.task,
          archivedTask: e.value.archivedTask,
          archivedSources: e.value.archivedSources,
          recipe: e.value.recipe,
          stage: e.value.stage,
          parent: e.value.parent.isEmpty ? '' : key(e.value.parent),
          repair: e.value.repair,
        ),
    },
    issues: {for (final e in issues.entries) key(e.key): e.value},
    rounds: [
      for (final r in rounds)
        FlowRound(
          r.keys.map(key),
          r.reason,
          r.time,
          retained: r.retained?.where(links.containsKey).map(key).toList(),
          previousStatus: r.previousStatus,
          previousStatusNote: r.previousStatusNote,
          generatedStage: r.generatedStage,
        ),
    ],
  );
  Iterable<String> plannedKeys(FlowRound round) =>
      round.keys.where((key) => links[key]?.task.isNotEmpty == true);
  Map<String, dynamic> toJson() {
    // Older readers require every key in 'rounds' to have a live task.
    // Keep the complete order and membership for history across deletions.
    final all = [for (final round in rounds) round.toJson()];
    final detached = history.keys.any((key) => links[key]?.removed == true);
    return {
      ...extra,
      if (split != null) 'splitSnapshot': split!.toJson(),
      'plan': plan?.toJson(),
      'status': status,
      if (statusNote.isNotEmpty) 'statusNote': statusNote,
      if (skipped.isNotEmpty) 'skipped': skipped,
      if (pinnedKeys.isNotEmpty)
        'pinnedKeys': [
          for (final pin in pinnedKeys) [pin.$1, pin.$2],
        ],
      'rounds': !detached
          ? all
          : [
              for (final (i, round) in rounds.indexed)
                if (plannedKeys(round).isNotEmpty)
                  {...all[i], 'keys': plannedKeys(round).toList()},
            ],
      if (detached) 'roundHistory': all,
      // v2.3.0 preserves unknown FlowState fields but rebuilds each FlowRound.
      if (rounds.any((r) => r.retained != null))
        'retainedByStart': {
          for (final r in rounds)
            if (r.retained != null) r.start: r.retained,
        },
      'links': links.map((k, v) => MapEntry(k, v.toJson())),
      'issues': issues,
    };
  }

  factory FlowState.fromJson(Map<String, dynamic> j) => FlowState(
    split: j['splitSnapshot'] == null
        ? null
        : SplitSnapshot.fromJson(j['splitSnapshot']),
    extra: extraFields(j, const {
      'splitSnapshot',
      'plan',
      'status',
      'statusNote',
      'skipped',
      'pinnedKeys',
      'rounds',
      'roundHistory',
      'retainedByStart',
      'links',
      'issues',
    }),
    statusNote: j['statusNote'] ?? '',
    skipped: Map<String, String>.from(j['skipped'] ?? const {}),
    pinnedKeys: {
      for (final p in j['pinnedKeys'] as List? ?? const [])
        ((p as List)[0] as String, p[1] as String),
    },
    plan: j['plan'] == null ? null : FlowPlan.fromJson(j['plan']),
    status: j['status'],
    rounds: List.unmodifiable([
      for (final item in (j['roundHistory'] ?? j['rounds']) as List)
        FlowRound.fromJson(item, retainedByStart: j['retainedByStart']),
    ]),
    links: Map.unmodifiable({
      for (final e in (j['links'] as Map).entries)
        e.key as String: FlowLink.fromJson(e.value),
    }),
    issues: Map<String, bool>.unmodifiable(j['issues']),
  );
}

class FlowBook {
  final List<FlowPlan> plans;
  final Map<String, FlowState> routes;
  final bool archived;
  final int color;
  const FlowBook({
    this.plans = const [],
    this.routes = const {},
    this.archived = false,
    this.color = 0,
  });
  FlowBook edit({
    List<FlowPlan>? plans,
    Map<String, FlowState>? routes,
    bool? archived,
    int? color,
  }) => FlowBook(
    plans: plans ?? this.plans,
    routes: Map.unmodifiable(routes ?? this.routes),
    archived: archived ?? this.archived,
    color: color ?? this.color,
  );
  void validate(List<LabSample> members, List<LabStep> steps) {
    final ids = members.map((s) => s.id).toSet();
    if (!ids.containsAll(routes.keys)) {
      throw const FormatException('方案中的样品不能直接从实验中移除。');
    }
    final byId = {for (final step in steps) step.id: step};
    for (final entry in routes.entries) {
      final state = entry.value;
      final tasks = state.plan?.tasks.map((t) => t.id).toSet() ?? <String>{};
      if (!tasks.containsAll(state.skipped.keys)) {
        throw const FormatException('跳过的步骤已不在计划中。');
      }
      final seen = <String>{};
      for (final round in state.rounds) {
        for (final key in round.keys) {
          if (!seen.add(key) ||
              state.links[key]?.attemptGroup.isNotEmpty != true) {
            throw const FormatException('返工历史与工艺步骤不一致。');
          }
        }
      }
      for (final link in state.links.entries) {
        final value = link.value;
        // A referenced step may have been purged or belong to a legacy record.
        final step = byId[link.key];
        if (value.additive &&
            (value.parent.isEmpty ||
                value.attemptGroup.isNotEmpty ||
                value.repair ||
                state.links[value.parent]?.parent.isNotEmpty == true ||
                state.links[value.parent]?.repair == true ||
                (step != null &&
                    (step.kind != 'process' || step.sampleIds.length != 1)))) {
          throw const FormatException('补做记录必须关联本样品的一次原工艺。');
        }
        if (value.removed && value.task.isNotEmpty ||
            state.skipped.containsKey(value.task) &&
                state.roundOf(link.key) == null ||
            (value.task.isNotEmpty && !tasks.contains(value.task)) ||
            (value.parent.isNotEmpty &&
                !state.links.containsKey(value.parent)) ||
            (step != null && !step.sampleIds.contains(entry.key))) {
          throw const FormatException('记录的样品和工艺归属不一致，请核对。');
        }
      }
    }
  }

  Map<String, dynamic> toJson() => {
    'plans': plans.map((p) => p.toJson()).toList(),
    'routes': routes.map((k, v) => MapEntry(k, v.toJson())),
    if (archived) 'archived': true,
    if (color != 0) 'color': color,
  };
  factory FlowBook.fromJson(Map<String, dynamic> j) => FlowBook(
    archived: j['archived'] ?? false,
    color: j['color'] ?? 0,
    plans: List.unmodifiable([
      for (final p in j['plans'] as List) FlowPlan.fromJson(p),
    ]),
    routes: Map.unmodifiable({
      for (final e in (j['routes'] as Map).entries)
        _key(e.key): FlowState.fromJson(e.value),
    }),
  );
}

class FlowEvent {
  final String key;
  final LabRecord record;
  final LabStep step;
  final FlowLink link;
  FlowEvent(this.key, this.record, this.step, this.link);
  bool get isProcess =>
      !const {
        'note',
        'photo',
        'audio',
        'instrument',
        'measurement',
      }.contains(step.kind) &&
      !link.repair;
}

class SampleRoute {
  final FlowState state;
  final List<FlowEvent> events;
  SampleRoute(this.state, this.events);
  FlowPlan? get plan => state.plan;
  String get status => state.status;
  List<FlowRound> get rounds => state.rounds;
  bool historical(FlowEvent e) => state.roundOf(e.key) != null;
  bool issue(FlowEvent e) =>
      state.issues[e.key] ??
      (e.step.fields['异常'] == '待处理' || state.history[e.key]?.start == e.key);
  late final sheet = ProcessSheet(this);
  late final byKey = {for (final e in events) e.key: e};
  // Events are already ordered by actual time. A rework or a removed
  // plan step still happened on this sample. Notes and timers did not.
  late final Map<String, FlowEvent> previousProcess = () {
    final result = <String, FlowEvent>{};
    FlowEvent? previous;
    for (final e in events) {
      if (e.step.kind != 'process') continue;
      if (previous != null) result[e.key] = previous;
      previous = e;
    }
    return result;
  }();
  late final Set<String> attachedFiles = () {
    final parents = {
      for (final e in events)
        if (e.isProcess || e.link.repair) (e.record.id, e.step.id),
    };
    return {
      for (final e in events)
        if (e.step.instrument?.registered == true &&
            parents.contains((e.record.id, e.step.instrument!.stepId)))
          e.key,
    };
  }();
  late final Map<(String, String), int> fileCounts = () {
    final counts = <(String, String), int>{};
    for (final key in attachedFiles) {
      final e = byKey[key]!;
      final info = e.step.instrument!;
      final parent = (e.record.id, info.stepId!);
      counts[parent] = (counts[parent] ?? 0) + info.files.length;
    }
    return counts;
  }();
  late final active = events
      .where(
        (e) =>
            !historical(e) &&
            e.isProcess &&
            !e.link.removed &&
            !e.link.additive,
      )
      .toList();
  late final additions = groupAdditions(state, events.map((e) => e.step));
  AdditionSummary summaryFor(FlowEvent e) =>
      AdditionSummary(e.step, additions[e.key] ?? const [], state);
  late final current = {
    for (final e in active)
      if (e.link.task.isNotEmpty) e.link.task: e,
  };
  late final Set<String> pendingRework = {
    for (final key in state.history.keys)
      if (state.links[key]?.task case final task?)
        if (task.isNotEmpty && !handled(task)) task,
  };
  late final locked = {
    ...state.skipped.keys,
    for (final l in state.links.values)
      if (l.task.isNotEmpty) l.task,
  };
  int count(FlowStage stage) =>
      stage.tasks.where((t) => current.containsKey(t.id)).length;
  int get doneCount => current.length;
  int get handledCount => doneCount + state.skipped.length;
  bool handled(String taskId) =>
      current.containsKey(taskId) || state.skipped.containsKey(taskId);
  String get progressLabel => state.skipped.isEmpty
      ? '步骤 $doneCount/${plan!.tasks.length}'
      : '已处理 $handledCount/${plan!.tasks.length} · 已做 $doneCount · 跳过 ${state.skipped.length}';
  int get stageCount =>
      plan?.stages.where((s) => s.tasks.every((t) => handled(t.id))).length ??
      0;
  FlowTask? taskById(String taskId) =>
      plan?.tasks.where((t) => t.id == taskId).firstOrNull;

  FlowTask? pendingTask(String taskId) {
    if (status != '进行中' || handled(taskId)) return null;
    return taskById(taskId);
  }

  FlowTask? get next => plan?.tasks.where((t) => !handled(t.id)).firstOrNull;
  String get nextLabel {
    if (status != '进行中') return status;
    final t = next;
    if (t == null)
      return plan == null
          ? '自由记录'
          : state.skipped.isEmpty
          ? '方案已完成'
          : '方案已处理完';
    return plan!.stageOf(t.id).name + ' · ' + t.name;
  }

  List<FlowEvent> affected(FlowEvent start) {
    final index = events.indexWhere((e) => e.key == start.key);
    if (index < 0 ||
        !active.contains(events[index]) ||
        events[index].link.parent.isNotEmpty ||
        events[index].link.task != start.link.task ||
        (start.link.task.isNotEmpty &&
            current[start.link.task]?.key != start.key))
      throw StateError('该步骤已不是当前工艺。');
    final later = events
        .skip(index)
        .where(
          (e) =>
              !e.link.removed &&
              !historical(e) &&
              e.link.parent.isEmpty &&
              e.isProcess,
        );
    if (start.link.task.isEmpty) return later.toList();
    // A late entry for an earlier task must not invalidate an unrelated
    // earlier step. Free-form operations have only their actual time.
    final tasks = plan!.tasks.skipWhile((t) => t.id != start.link.task);
    return [
      for (final t in tasks)
        if (current[t.id] case final event?) event,
      ...later.where((e) => e.link.task.isEmpty),
    ];
  }

  bool get canUndo =>
      rounds.length > (state.split?.rounds ?? 0) &&
      !rounds.last.keys.any((key) => state.links[key]?.removed == true) &&
      !rounds.last.keys.any((key) => handled(state.links[key]?.task ?? '')) &&
      !events.any((e) => e.step.enteredAt.isAfter(rounds.last.time));
}

const comparisonPrefix = '实验分组 · ';
bool isComparisonGroup(LabRecord record) =>
    record.flow == null &&
    record.title.startsWith(comparisonPrefix) &&
    record.allSteps.isEmpty;

class FlowWorkspace {
  final LabStore store;
  final String project;
  final List<LabRecord> records;
  final int version;
  FlowWorkspace(this.store, this.project)
    : version = store.dataVersion,
      records = store.records.where((r) => r.project == project).toList();
  late final LabRecord? book = records.where((r) => r.flow != null).firstOrNull;
  late final FlowBook data = book?.flow ?? const FlowBook();
  String get goal => book?.purpose ?? '';
  DateTime addedAt(LabSample s) =>
      s.createdAt ??
      (records
              .where((r) => r.participants.any((m) => m.id == s.id))
              .map((r) => r.created)
              .toList()
            ..sort())
          .first;
  List<FlowPlan> get plans => data.plans;
  late final List<LabSample> samples = {
    for (final r in records.reversed)
      if (!isComparisonGroup(r))
        for (final s in r.participants) s.id: s,
  }.values.toList();
  final _routes = <String, SampleRoute>{};
  SampleRoute route(String sampleId) =>
      _routes.putIfAbsent(sampleId, () => _buildRoute(sampleId));
  SampleRoute _buildRoute(String sampleId) {
    final state = data.routes[sampleId] ?? FlowState();
    final all = <FlowEvent>[];
    for (final r in records) {
      for (final s in r.steps) {
        if (!s.sampleIds.contains(sampleId)) continue;
        final key = r == book ? s.id : r.id + '/' + s.id;
        all.add(FlowEvent(key, r, s, state.links[key] ?? const FlowLink()));
      }
    }
    final ordered = all.indexed.toList()
      ..sort((a, b) {
        final cmp = a.$2.step.time.compareTo(b.$2.step.time);
        return cmp != 0 ? cmp : a.$1.compareTo(b.$1);
      });
    return SampleRoute(state, [for (final e in ordered) e.$2]);
  }

  Future<void> _write({
    String? goal,
    int? color,
    List<FlowPlan>? plans,
    Map<String, FlowState> changed = const {},
    List<LabSample> added = const [],
    List<LabStep> append = const [],
  }) async {
    if (project.trim().isEmpty) throw StateError('请填写项目名。');
    final latest = store.records.where((r) => r.project == project).toList();
    if (latest.where((r) => r.flow != null).length > 1 ||
        latest.length != records.length ||
        !records.toSet().containsAll(latest))
      throw StateError('项目数据已变化，请返回项目后重试。');
    final flow = data.edit(
      color: color,
      plans: List.unmodifiable(plans ?? data.plans),
      routes: Map.unmodifiable({...data.routes, ...changed}),
    );
    final members = {
      for (final s in book?.participants ?? <LabSample>[]) s.id: s,
      for (final s in added) s.id: s,
    };
    for (final id in changed.keys) {
      members.putIfAbsent(
        id,
        () => samples.firstWhere(
          (s) => s.id == id,
          orElse: () => throw StateError('样品已不存在。'),
        ),
      );
    }
    if (members.values.map((s) => s.label).toSet().length != members.length)
      throw StateError('项目中有同名的不同样品，请先区分编号。');
    final updated =
        book?.edit(
          flow: flow,
          purpose: goal,
          participants: members.values.toList(),
          steps: [...book!.allSteps, ...append],
        ) ??
        LabRecord(
          title: '项目 · ' + project,
          project: project,
          purpose: goal ?? '',
          participants: members.values.toList(),
          flow: flow,
          steps: append,
        );
    await store.save(updated);
  }

  Future<void> create(String goal, {int color = 0}) async {
    if (records.isNotEmpty || store.records.any((r) => r.project == project))
      throw StateError('项目名称已存在。');
    await _write(goal: goal, color: color);
  }

  List<FlowPlan> _include(FlowPlan plan) {
    plan.validate();
    return plans.any((p) => p.name == plan.name) ? plans : [...plans, plan];
  }

  Future<void> addSamples(List<LabSample> list, {FlowPlan? plan}) async {
    if (list.isEmpty ||
        list.any(
          (s) => samples.any((v) => v.label == s.label || v.id == s.id),
        ) ||
        list.map((s) => s.id).toSet().length != list.length)
      throw StateError('请核对样品编号，避免重复添加。');
    await _write(
      added: list,
      plans: plan == null ? null : _include(plan),
      changed: {for (final s in list) s.id: FlowState(plan: plan)},
    );
  }

  Future<void> savePlan(FlowPlan plan, {FlowPlan? previous}) async {
    plan.validate();
    if (plans.any((p) => p != previous && p.name == plan.name))
      throw StateError('请使用不同的方案名。');
    await _write(
      plans: [
        for (final p in plans)
          if (p != previous) p,
        plan,
      ],
    );
  }

  Future<void> apply(FlowPlan plan, Set<String> ids) async {
    if (ids.isEmpty) throw StateError('请选择样品。');
    final changed = <String, FlowState>{};
    for (final id in ids) {
      final r = route(id);
      if (r.locked.isNotEmpty) throw StateError('已有工艺记录，请在样品中调整后续方案。');
      changed[id] = r.state.edit(plan: plan);
    }
    await _write(plans: _include(plan), changed: changed);
  }

  Future<void> customize(String id, FlowPlan plan) async {
    plan.validate();
    final r = route(id);
    if (r.plan?.sourceFlowId != null && plan.sourceFlowId == null) {
      plan = FlowPlan(
        name: plan.name,
        stages: plan.stages,
        sourceFlowId: r.plan!.sourceFlowId,
      );
    }
    final frozen = r.locked;
    final kept = {for (final t in plan.tasks) t.id: t};
    for (final old in r.plan?.tasks ?? const <FlowTask>[]) {
      final updated = kept[old.id];
      if (updated == null ||
          updated.recipe != old.recipe &&
              jsonEncode(updated.recipe?.toJson()) !=
                  jsonEncode(old.recipe?.toJson())) {
        _checkDraft(id, old.id, removing: updated == null);
      }
    }
    String signature(FlowPlan p) => jsonEncode([
      for (final t in p.tasks)
        if (frozen.contains(t.id)) [p.stageOf(t.id).id, t.id],
    ]);
    if (r.plan != null && signature(r.plan!) != signature(plan))
      throw StateError('已记录的步骤不能直接移动。要移除计划项，请使用样品工艺履历的三点菜单。');
    await _write(changed: {id: r.state.edit(plan: plan)});
  }

  void _checkDraft(String id, String taskId, {bool removing = false}) {
    if (store.readDraft(flowDraftKey(project, id, taskId)) != null ||
        removing &&
            store.readDraft(flowDraftKey(project, id, taskId, note: true)) !=
                null) {
      throw const FormatException('这一步有未保存的草稿，请先保存记录或放弃草稿。');
    }
  }

  Future<void> removePending(String id, String taskId) async {
    final r = route(id);
    if (r.plan == null || r.locked.contains(taskId)) {
      throw StateError('这一步已有履历或已变化，不能删除。');
    }
    await removeFromPlan(id, r.plan!.stageOf(taskId).id, taskId: taskId);
  }

  // Removing a plan item is distinct from sending an actual record to trash.
  // Check all drafts before committing the new plan and links in one revision.
  Future<void> removeFromPlan(
    String id,
    String stageId, {
    String? taskId,
  }) async {
    final r = route(id), plan = r.plan;
    final stage = plan?.stages.where((s) => s.id == stageId).firstOrNull;
    if (plan == null || stage == null) throw StateError('模块已变化，请重新选择。');
    final removed = {
      for (final t in stage.tasks)
        if (taskId == null || t.id == taskId) t.id,
    };
    if (removed.isEmpty) throw StateError('步骤已变化，请重新选择。');
    for (final key in removed) {
      if (r.state.skipped.containsKey(key))
        throw StateError('请先将跳过的步骤恢复为待做，再移除。');
      _checkDraft(id, key, removing: true);
    }
    final kept = stage.tasks.where((t) => !removed.contains(t.id)).toList();
    final stages = [
      for (final s in plan.stages)
        if (s.id != stageId)
          s
        else if (kept.isNotEmpty)
          FlowStage(id: s.id, name: s.name, tasks: kept),
    ];
    final groups = <String, String>{};
    final links = {...r.state.links};
    for (final entry in r.state.links.entries) {
      final link = entry.value;
      if (!removed.contains(link.task)) continue;
      final source = stage.tasks.firstWhere((t) => t.id == link.task);
      links[entry.key] = FlowLink(
        extra: link.extra,
        additive: link.additive,
        sumFields: link.sumFields,
        archivedTask: groups.putIfAbsent(link.task, newLabId),
        archivedSources: Set.unmodifiable(
          [
            source.sourceStepId,
            source.sourceModuleId,
            source.sourceFlowId,
          ].nonNulls,
        ),
        stage: link.stage,
        parent: link.parent,
        recipe: link.recipe,
        repair: link.repair,
      );
    }
    await _write(
      changed: {
        id: r.state.edit(
          clearPlan: stages.isEmpty,
          plan: stages.isEmpty ? null : plan.withStages(stages),
          links: links,
        ),
      },
    );
  }

  Future<void> setStatus(String id, String status, {String note = ''}) =>
      _write(
        changed: {
          id: route(id).state.edit(status: status, statusNote: note.trim()),
        },
      );

  // Null restores the task. Empty text means a skip without a reason.
  Future<void> setSkipped(String id, String taskId, String? reason) async {
    final r = route(id);
    final skips = {...r.state.skipped};
    if (r.status != '进行中') throw StateError('请先将样品切换到进行中。');
    if (reason == null) {
      if (skips.remove(taskId) == null) throw StateError('跳过状态已变化。');
    } else {
      if (r.pendingTask(taskId) == null) throw StateError('只能跳过尚未执行的步骤。');
      if (r.state.links.entries.any(
        (e) => e.value.task == taskId && r.state.roundOf(e.key) == null,
      )) {
        throw StateError('此步骤仍有关联记录，请先核对回收站。');
      }
      _checkDraft(id, taskId);
      skips[taskId] = reason.trim();
    }
    await _write(changed: {id: r.state.edit(skipped: skips)});
  }

  Future<void> appendLibraryItem(
    FlowItem item,
    Set<String> ids, {
    String? recipeId,
  }) async {
    if (ids.isEmpty || !samples.map((s) => s.id).toSet().containsAll(ids)) {
      throw StateError('请核对本项目中的样品。');
    }
    if (item.kind != FlowKind.module && item.kind != FlowKind.step) {
      throw StateError('请从库中选择模块或步骤。');
    }
    if (store.dataVersion != version || data.archived) {
      throw StateError('数据已变化或项目已归档，请重新选择。');
    }
    final changes = <String, FlowState>{};
    for (final id in ids) {
      final r = route(id);
      if (r.status != '进行中') throw StateError('只能向进行中的样品追加工艺。');
      // Each import allocates fresh module/task identities, even on repeat.
      final addition = store.libraryPlan(item, recipeId: recipeId);
      final stages = [...?r.plan?.stages];
      if (item.kind == FlowKind.step && stages.isNotEmpty) {
        final last = stages.removeLast();
        stages.add(
          FlowStage(
            id: last.id,
            name: last.name,
            tasks: [...last.tasks, ...addition.tasks],
          ),
        );
      } else {
        stages.addAll(addition.stages);
      }
      final plan = r.plan?.withStages(stages) ?? addition;
      plan.validate();
      changes[id] = r.state.edit(plan: plan);
    }
    await _write(changed: changes);
  }

  Future<void> flag(String id, FlowEvent event, bool value, {String? reason}) {
    final r = route(id);
    return _write(
      changed: {
        id: r.state.edit(
          issues: {...r.state.issues, event.key: value},
          links: {
            ...r.state.links,
            event.key: FlowLink.fromJson({
              ...event.link.toJson(),
              if (value) 'reportedIssue': true,
              if (reason != null) 'issueReason': reason.trim(),
            }),
          },
        ),
      },
    );
  }

  // A shared record must link to the chosen task on each sample. Independent
  // copies of a plan may use different IDs, so require an unambiguous match.
  FlowTask? matchingTask(
    String sourceId,
    String sampleId,
    FlowTask task, {
    bool note = false,
  }) {
    FlowTask? eligible(SampleRoute r, String id) =>
        note ? r.taskById(id) : r.pendingTask(id);
    final source = route(sourceId);
    final selected = eligible(source, task.id);
    if (selected == null || selected.name != task.name) return null;
    if (sourceId == sampleId) return selected;
    final target = route(sampleId);
    final plan = target.plan;
    if (plan == null || target.status != '进行中') return null;
    final stage = source.plan!.stageOf(task.id).name;
    bool matches(FlowPlan p, FlowTask t) =>
        t.name == task.name && p.stageOf(t.id).name == stage;
    final exact = plan.tasks.where((t) => t.id == task.id).firstOrNull;
    if (exact != null) {
      return matches(plan, exact) ? eligible(target, exact.id) : null;
    }
    final candidates = plan.tasks.where((t) => matches(plan, t)).toList();
    if (candidates.length != 1 ||
        source.plan!.tasks.where((t) => matches(source.plan!, t)).length != 1) {
      return null;
    }
    return eligible(target, candidates.single.id);
  }

  // Commit the new task together with its first execution. A pending task
  // needs only the plan update and never generates an experiment record.
  Future<void> explore(
    FlowTask task,
    Set<String> targets,
    List<LabStep> entries,
  ) async {
    if (targets.isEmpty ||
        !samples.map((s) => s.id).toSet().containsAll(targets) ||
        entries.isNotEmpty &&
            (entries.first.kind != 'process' ||
                entries.first.title != task.name ||
                entries.first.sampleIds.length != targets.length ||
                !targets.containsAll(entries.first.sampleIds) ||
                entries
                    .skip(1)
                    .any(
                      (s) =>
                          s.reading == null ||
                          !targets.contains(s.sampleIds.single),
                    ))) {
      throw StateError('请核对本次工艺和样品。');
    }
    final changed = <String, FlowState>{};
    for (final target in targets) {
      final current = route(target);
      if (current.status != '进行中') throw StateError('请先切换到进行中。');
      final base = current.plan;
      final stages = [...?base?.stages];
      const label = '探索工艺';
      final previous = stages.lastOrNull?.name == label
          ? stages.removeLast()
          : null;
      stages.add(
        FlowStage(
          id: previous?.id,
          name: label,
          tasks: [...?previous?.tasks, task],
        ),
      );
      final plan =
          base?.withStages(stages) ?? FlowPlan(name: '本片工艺', stages: stages);
      plan.validate();
      final links = {...current.state.links};
      for (final s in entries.where((e) => e.sampleIds.contains(target))) {
        links[s.id] = FlowLink(
          task: task.id,
          stage: label,
          recipe: s == entries.first ? task.recipe : null,
          parent: s == entries.first ? '' : entries.first.id,
        );
      }
      changed[target] = current.state.edit(plan: plan, links: links);
    }
    await _write(changed: changed, append: entries);
  }

  Future<void> append(
    String id,
    List<LabStep> entries, {
    FlowTask? task,
    bool repair = false,
  }) async {
    final first = entries.first;
    if (!first.sampleIds.contains(id) ||
        entries
            .skip(1)
            .any(
              (s) =>
                  s.reading == null ||
                  !first.sampleIds.contains(s.sampleIds.single),
            ))
      throw StateError('请核对记录的样品。');
    final changed = <String, FlowState>{};
    final execution = task != null && first.kind == 'process' && !repair;
    final note = task != null && first.kind == 'note' && !repair;
    if (task != null && matchingTask(id, id, task, note: note) == null) {
      throw StateError('这一步已记录或方案已变化，请重新核对。');
    }
    final stage = task == null ? '' : route(id).plan!.stageOf(task.id).name;
    for (final key in first.sampleIds) {
      final r = route(key);
      final matched = execution || note
          ? matchingTask(id, key, task, note: note)
          : null;
      if ((execution || note) && matched == null) {
        throw StateError('所选样品没有唯一匹配的步骤，请重新核对。');
      }
      final pending = execution ? r.sheet.pendingReason(matched!.id) : '';
      final links = {...r.state.links};
      for (final s in entries.where((s) => s.sampleIds.contains(key))) {
        links[s.id] = FlowLink(
          extra: {
            if (note && s == first) 'noteTaskId': matched!.id,
            if (pending.isNotEmpty && s == first) ...{
              'issueReason': pending,
              'reportedIssue': true,
            },
          },
          task: execution ? matched!.id : '',
          recipe: execution && s == first ? task.recipe : null,
          stage: stage,
          parent: s == first ? '' : first.id,
          repair: repair,
        );
      }
      changed[key] = r.state.edit(
        links: links,
        issues: pending.isEmpty ? null : {...r.state.issues, first.id: true},
        extra: pending.isEmpty
            ? null
            : {
                ...r.state.extra,
                'pendingIssues': {
                  for (final t in r.plan!.tasks)
                    if (t.id != matched!.id &&
                        r.sheet.pendingReason(t.id).isNotEmpty)
                      t.id: r.sheet.pendingReason(t.id),
                },
              },
      );
    }
    await _write(changed: changed, append: entries);
  }

  Future<void> rework(
    String id,
    FlowEvent start,
    String reason, {
    Set<String>? selectedKeys,
  }) async {
    final r = route(id);
    final candidates = r.affected(start);
    // Keep plan order even when the user checks steps in a different order.
    final affected = selectedKeys == null
        ? candidates
        : candidates.where((e) => selectedKeys.contains(e.key)).toList();
    if (affected.isEmpty ||
        affected.first.key != start.key ||
        (selectedKeys != null && affected.length != selectedKeys.length)) {
      throw StateError('返工范围已变化，请重新选择步骤。');
    }
    final links = {...r.state.links};
    var plan = r.plan;
    final free = affected.where((e) => e.link.task.isEmpty).toList();
    String generatedStage = '';
    if (free.isNotEmpty) {
      final tasks = [for (final e in free) FlowTask(name: e.step.title)];
      final stage = FlowStage(name: '临时工艺', tasks: tasks);
      generatedStage = stage.id;
      for (final (i, e) in free.indexed) {
        links[e.key] = FlowLink(
          extra: e.link.extra,
          task: tasks[i].id,
          stage: stage.name,
        );
      }
      plan = FlowPlan(
        name: plan?.name ?? '返工方案',
        sourceFlowId: plan?.sourceFlowId,
        stages: [...?plan?.stages, stage],
      );
    }
    final round = FlowRound(
      affected.map((e) => e.key),
      reason.trim(),
      DateTime.now(),
      retained: [
        for (final e in candidates)
          if (!affected.contains(e)) e.key,
      ],
      previousStatus: r.status,
      previousStatusNote: r.state.statusNote,
      generatedStage: generatedStage,
    );
    await _write(
      changed: {
        id: r.state.edit(
          status: '进行中',
          statusNote: '',
          plan: plan,
          links: links,
          rounds: [...r.rounds, round],
        ),
      },
    );
  }

  Future<void> undo(String id) async {
    final r = route(id);
    if (!r.canUndo) throw StateError('返工后已添加记录，不能直接撤销。');
    final last = r.rounds.last;
    final links = {...r.state.links};
    var plan = r.plan;
    if (last.generatedStage.isNotEmpty && plan != null) {
      final generated = plan.stages
          .where((s) => s.id == last.generatedStage)
          .firstOrNull;
      if (generated != null &&
          generated.tasks.every((t) => r.locked.contains(t.id))) {
        final tasks = generated.tasks.map((t) => t.id).toSet();
        for (final entry in links.entries.toList()) {
          if (tasks.contains(entry.value.task))
            links[entry.key] = FlowLink(extra: entry.value.extra);
        }
        final kept = plan.stages.where((s) => s != generated).toList();
        plan = kept.isEmpty ? null : plan.withStages(kept);
      }
    }
    await _write(
      changed: {
        id: r.state.edit(
          plan: plan,
          clearPlan: plan == null,
          status: r.status == '进行中' ? last.previousStatus : r.status,
          statusNote: r.status == '进行中'
              ? last.previousStatusNote
              : r.state.statusNote,
          links: links,
          rounds: r.rounds.take(r.rounds.length - 1).toList(),
        ),
      },
    );
  }
}
