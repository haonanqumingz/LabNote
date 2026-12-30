import 'package:flutter/material.dart';
import 'actions.dart' show editStep;
import 'flow.dart';
import 'flow_editor.dart';
import 'flow_entry.dart';
import 'flow_library_page.dart';
import 'lab_platform.dart';
import 'management_menu.dart';
import 'media.dart' show previewFile;
import 'model.dart';
import 'project_form.dart';
import 'record_search.dart';
import 'report.dart' show SampleExportButton;
import 'sample_lineage.dart';
import 'sample_process_view.dart';
import 'sample_template_dialog.dart';
import 'step_files.dart';
import 'trash.dart' show deleteStep;

enum _PlanAction {
  edit,
  before,
  after,
  addRecipe,
  skip,
  remove,
  supplement,
  correct,
  redo,
}

class FlowDetail extends StatefulWidget {
  const FlowDetail({
    super.key,
    required this.store,
    required this.project,
    required this.sampleId,
    this.startEntry = false,
    this.showIssues = false,
    this.resumeNote = false,
    this.resumeRepair = false,
    this.resumeTask,
    this.draftKey,
  });
  final LabStore store;
  final String project, sampleId;
  final bool startEntry, showIssues, resumeNote, resumeRepair;
  final String? resumeTask, draftKey;
  @override
  State<FlowDetail> createState() => _FlowDetailState();
}

String _when(DateTime time) => time.toLocal().toString().substring(0, 16);

({String text, String detail, bool show})? _interval(
  SampleRoute route,
  FlowEvent e,
) {
  if (!LabPlatform.current.desktop) return null;
  final previous = route.previousProcess[e.key]?.step;
  if (previous == null) return null;
  final start = previous.time.toLocal(), end = e.step.time.toLocal();
  final duration = end.difference(start);
  final minutes = duration.inMinutes % 60;
  final elapsed = duration.inMinutes == 0
      ? '${duration.inSeconds} 秒'
      : [
          if (duration.inHours > 0) '${duration.inHours} 小时',
          if (minutes > 0) '$minutes 分钟',
        ].join(' ');
  final text = '距上次工艺记录 $elapsed';
  return (
    text: text,
    detail: '$text · ${previous.title}（${_when(start)}）',
    show:
        !DateUtils.isSameDay(start, end) ||
        duration > const Duration(hours: 12),
  );
}

String _info(LabStep s, String id, {TaskRecipe? recipe, String empty = ''}) {
  final info = [
    if (recipe != null && recipe.name.isNotEmpty) '使用配方 · ${recipe.name}',
    if (s.reading != null) ...[
      s.reading!.display,
      s.reading!.point,
      s.reading!.method,
    ] else
      for (final f in s.fields.entries)
        if (f.value.isNotEmpty && f.key != '异常')
          f.key == '实际参数' ? f.value : f.key + ' ' + f.value,
    s.noteFor(id),
    if (s.files.isNotEmpty) s.files.length.toString() + ' 个附件',
  ].where((s) => s.isNotEmpty).join(' · ');
  return info.isEmpty ? empty : info;
}

enum _ReworkScope { only, all, custom }

Future<({Set<String> keys, String reason})?> _chooseRework(
  BuildContext context,
  String sample,
  FlowPlan? plan,
  List<FlowEvent> rows,
  FlowStage? stage,
) {
  final first = rows.first;
  final positions = {
    for (final (i, s) in (plan?.stages ?? const <FlowStage>[]).indexed)
      for (final (j, t) in s.tasks.indexed)
        t.id: (number: '${i + 1}.${j + 1}', stage: s),
  };
  final initial = {
    first.key,
    if (stage != null)
      for (final e in rows)
        if (positions[e.link.task]?.stage == stage) e.key,
  };
  var scope = _ReworkScope.only;
  var selected = {...initial};
  var reason = '';
  final compact = MediaQuery.sizeOf(context).width < 620;
  return showDialog<({Set<String> keys, String reason})>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (context, change) {
        final colors = Theme.of(context).colorScheme;
        final visible = scope == _ReworkScope.only
            ? rows.where((e) => initial.contains(e.key))
            : rows;
        return AlertDialog(
          scrollable: true,
          insetPadding: EdgeInsets.all(compact ? 12 : 32),
          titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 4,
          ),
          title: Text(
            stage == null ? '返工 · ${first.step.title}' : '整段返工 · ${stage.name}',
          ),
          content: SizedBox(
            width: 480,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('只调整样品「$sample」。原始记录和附件保留，未选步骤的进度不变。'),
                if (rows.length > 1)
                  RadioGroup<_ReworkScope>(
                    groupValue: scope,
                    onChanged: (value) {
                      if (value == null) return;
                      change(() {
                        scope = value;
                        if (scope == _ReworkScope.only) selected = {...initial};
                        if (scope == _ReworkScope.all) {
                          selected = {for (final e in rows) e.key};
                        }
                      });
                    },
                    child: Column(
                      children: [
                        for (final (mode, label) in [
                          (
                            _ReworkScope.only,
                            stage == null ? '仅返工当前步骤' : '仅返工本阶段',
                          ),
                          if (initial.length < rows.length)
                            (
                              _ReworkScope.all,
                              stage == null ? '从当前步骤开始全部返工' : '从本阶段开始全部返工',
                            ),
                          (_ReworkScope.custom, '自定义返工范围'),
                        ])
                          RadioListTile<_ReworkScope>(
                            value: mode,
                            title: Text(label),
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                          ),
                      ],
                    ),
                  ),
                const SizedBox(height: 10),
                TextField(
                  key: const ValueKey('rework-reason'),
                  decoration: const InputDecoration(
                    labelText: '原因或观察（选填）',
                    hintText: '例如显影后发现图形不完整',
                  ),
                  minLines: 1,
                  maxLines: 3,
                  onChanged: (value) => reason = value,
                ),
                const SizedBox(height: 16),
                Text(
                  first.link.task.isEmpty ? '按实际时间列出已做工艺' : '按方案顺序列出已做工艺',
                  style: Theme.of(context).textTheme.labelMedium,
                ),
                for (final e in visible)
                  CheckboxListTile(
                    key: ValueKey(('rework', e.key)),
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: selected.contains(e.key),
                    onChanged: e == first
                        ? null
                        : (checked) => change(() {
                            scope = _ReworkScope.custom;
                            if (checked == true) {
                              selected.add(e.key);
                            } else {
                              selected.remove(e.key);
                            }
                          }),
                    title: Text(
                      [
                        if (positions[e.link.task] case final p?) p.number,
                        e.step.title,
                      ].join('　'),
                      style: TextStyle(
                        color: colors.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: Text(
                      [
                        if (e == first) '返工起点',
                        positions[e.link.task]?.stage.name ?? '方案外',
                        _when(e.step.time),
                      ].join(' · '),
                    ),
                  ),
              ],
            ),
          ),
          actionsPadding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
          actions: [
            Text(
              '已选 ${selected.length} 步',
              style: TextStyle(color: colors.primary),
            ),
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(c, (keys: selected, reason: reason)),
              child: const Text('确认返工'),
            ),
          ],
        );
      },
    ),
  );
}

class _FlowDetailState extends State<FlowDetail> {
  String get id => widget.sampleId;
  LabStore get store => widget.store;
  late int tab = widget.showIssues ? 3 : 0;

  @override
  void initState() {
    super.initState();
    if (widget.startEntry)
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final w = FlowWorkspace(store, widget.project);
        final route = w.route(id);
        if (!w.samples.any((s) => s.id == id)) return;
        final task = widget.resumeTask == null
            ? (widget.draftKey == null ? route.next : null)
            : route.pendingTask(widget.resumeTask!);
        if (widget.draftKey != null &&
            store.readDraft(widget.draftKey!) == null)
          return;
        if (widget.resumeTask?.startsWith(additionDraftPrefix) == true) {
          final root = route
              .byKey[widget.resumeTask!.substring(additionDraftPrefix.length)];
          if (root != null) _supplement(w, root);
          return;
        }
        if (widget.resumeTask != null && task == null) return;
        if (!widget.resumeNote && route.status != '进行中') return;
        _compose(
          w,
          task: task,
          note: widget.resumeNote,
          repair: widget.resumeRepair,
        );
      });
  }

  String query = '';
  final expanded = <String, bool>{};
  final _expandedRecipes = <String, GlobalKey>{};
  final scrolling = ScrollController();
  final _insertedRow = GlobalKey();
  String? _insertedTaskId;
  String? _inline;
  bool _completing = false;
  @override
  void dispose() {
    scrolling.dispose();
    super.dispose();
  }

  Future<void> _guard(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e is FormatException ? e.message : '$e')),
        );
    }
  }

  bool _canAdd(FlowWorkspace w, FlowEvent e) =>
      (LabPlatform.current.desktop ||
          LabPlatform.current == LabPlatform.android) &&
      !w.data.archived &&
      w.route(id).canSupplement(e);

  Future<void> _supplement(FlowWorkspace w, FlowEvent e) => _guard(() async {
    if (!_canAdd(w, e)) return;
    await composeFlowEntry(
      context,
      store,
      samples: [w.samples.firstWhere((s) => s.id == id)],
      sampleId: id,
      project: w.project,
      stage: e.link.stage,
      task: e.step.title,
      taskId: additionDraftPrefix + e.key,
      preset: {
        for (final key in e.step.fields.keys)
          if (key != '实际参数' && key != '异常') key: '',
      },
      addition: (
        summary: w.route(id).summaryFor(e),
        save: (step, fields) => w.supplement(id, e, step, sumFields: fields),
      ),
    );
  });

  Future<void> _compose(
    FlowWorkspace w, {
    FlowTask? task,
    bool note = false,
    bool repair = false,
  }) => _guard(() async {
    final r = w.route(id);
    final stage = task == null ? '' : r.plan!.stageOf(task.id).name;
    final previous = task == null
        ? null
        : r.events
              .where((e) => e.link.task == task.id && e.isProcess)
              .lastOrNull
              ?.step;
    final result = await composeFlowEntry(
      context,
      store,
      explore:
          LabPlatform.current == LabPlatform.windows &&
              task == null &&
              !note &&
              !repair
          ? (temporary, samples, entries) async {
              await w.explore(temporary, samples, entries);
              if (!mounted) return;
              final updated = FlowWorkspace(store, w.project).route(id);
              tab = 0;
              _revealStep(updated.plan!.stageOf(temporary.id), temporary);
            }
          : null,
      project: w.project,
      samples: [
        for (final s in w.samples)
          if (s.id == id ||
              (!repair &&
                  (task == null
                      ? w.route(s.id).status == '进行中'
                      : w.matchingTask(id, s.id, task) != null)))
            s,
      ],
      sampleId: id,
      stage: stage,
      task: task?.name ?? '',
      taskId: task?.id ?? '',
      hint: task?.summary ?? '',
      preset: repair || note ? const {} : task?.preset ?? const {},
      noteOnly: note,
      repair: repair,
      previous: previous,
    );
    if (result == null) return;
    await w.append(id, result, task: task, repair: repair);
    clearFlowEntryDraft(store, result.first.id);
    if (!mounted) return;
    setState(() {
      if (result.first.kind == 'note' || repair)
        tab = 2;
      else {
        tab = 0;
        if (task != null) expanded[r.plan!.stageOf(task.id).id] = true;
      }
    });
    if (scrolling.hasClients && (tab != 0 || task == null)) scrolling.jumpTo(0);
  });

  Future<void> _edit(FlowWorkspace w, [FlowTask? selected]) => _guard(() async {
    final r = w.route(id);
    final plan = await editFlowPlan(
      context,
      store,
      initial: r.plan,
      locked: r.locked,
      selectedTask: selected?.id,
    );
    if (plan == null) return;
    await w.customize(id, plan);
    if (mounted)
      setState(() {
        tab = 0;
        expanded.clear();
      });
  });

  Future<void> _complete(FlowWorkspace w, FlowTask task) => _guard(() async {
    if (_completing) return;
    if (store.readDraft(flowDraftKey(w.project, id, task.id)) != null) {
      await _compose(w, task: task);
      return;
    }
    _completing = true;
    try {
      await w.append(id, [
        LabStep(
          kind: 'process',
          title: task.name,
          sampleIds: [id],
          fields: task.preset,
        ),
      ], task: task);
    } finally {
      _completing = false;
    }
  });

  Future<FlowPlan?> _libraryPlan(FlowItem item) async {
    String? recipe;
    if (item.kind == FlowKind.step && item.children.length > 1) {
      recipe = await showDialog<String>(
        context: context,
        builder: (c) => SimpleDialog(
          title: const Text('选择本次配方'),
          children: [
            for (final key in item.children)
              ListTile(
                title: Text(store.libraryItem(key)?.name ?? '已删除'),
                subtitle: Text(store.libraryItem(key)?.equipment ?? ''),
                onTap: () => Navigator.pop(c, key),
              ),
          ],
        ),
      );
      if (recipe == null || !mounted) return null;
    }
    return store.libraryPlan(item, recipeId: recipe);
  }

  Future<void> _module(
    FlowWorkspace w,
    FlowStage anchor,
    int index, {
    bool? after,
  }) async {
    final r = w.route(id), plan = r.plan!;
    final stages = [...plan.stages];
    final label = w.samples.firstWhere((s) => s.id == id).label;
    var stage = anchor;
    if (after != null) {
      final parts = await chooseLibraryItems(
        context,
        store,
        FlowKind.module,
        sampleOnly: true,
      );
      if (parts == null || !mounted) return;
      stage = parts.isEmpty
          ? FlowStage(
              name: '',
              tasks: [FlowTask(name: '')],
            )
          : store.libraryPlan(parts.single).stages.single;
    }
    final changed = await editFlowPlan(
      context,
      store,
      initial: FlowPlan(name: plan.name, stages: [stage]),
      locked: {
        for (final t in stage.tasks)
          if (r.locked.contains(t.id) ||
              store.readDraft(flowDraftKey(w.project, id, t.id)) != null)
            t.id,
      },
      moduleContext: (
        number: after == true ? index + 1 : index,
        label: after == null
            ? '$label · 编辑 $index ${anchor.name}'
            : '$label · 在 $index「${anchor.name}」${after ? "后" : "前"}插入',
      ),
    );
    if (changed == null || !mounted) return;
    final edited = changed.stages.single;
    if (after == null) {
      stages[index - 1] = edited;
    } else {
      stages.insert(after ? index : index - 1, edited);
    }
    await w.customize(id, FlowPlan(name: plan.name, stages: stages));
    if (!mounted) return;
    // Inserting a new "next" step should not collapse the user's current module.
    if (after != null &&
        (anchor.tasks.contains(r.next) || plan.stages.length == 1)) {
      expanded.putIfAbsent(anchor.id, () => true);
    }
    _revealStep(edited, edited.tasks.first);
  }

  Future<void> _insertStep(
    FlowWorkspace w,
    FlowStage stage,
    int index,
    int position,
  ) async {
    final parts = await chooseLibraryItems(
      context,
      store,
      FlowKind.step,
      sampleOnly: true,
    );
    if (parts == null || !mounted) return;
    FlowTask? task;
    if (parts.isNotEmpty) {
      task = (await _libraryPlan(parts.single))?.tasks.single;
      if (task == null || !mounted) return;
    }
    await _addTask(w, stage, index, selected: task, at: position);
  }

  Future<void> _setRecipe(FlowWorkspace w, FlowTask updated) {
    final plan = w.route(id).plan!;
    final stage = plan.stageOf(updated.id);
    return w.customize(
      id,
      plan.withStages([
        for (final s in plan.stages)
          if (s == stage)
            FlowStage(
              id: s.id,
              name: s.name,
              tasks: [
                for (final t in s.tasks) t.id == updated.id ? updated : t,
              ],
            )
          else
            s,
      ]),
    );
  }

  Future<void> _insertRecipe(FlowWorkspace w, FlowTask task) async {
    final items = await chooseLibraryItems(
      context,
      store,
      FlowKind.recipe,
      sampleOnly: true,
    );
    if (items == null || !mounted) return;
    final item =
        items.firstOrNull ??
        await editLibraryItem(context, store, FlowKind.recipe, localOnly: true);
    if (item == null || !mounted) return;
    final recipe = TaskRecipe.fromItem(item, source: items.firstOrNull?.id);
    var before = false;
    final completed = w.route(id).current.containsKey(task.id);
    final added = await showProjectForm(
      context,
      title: '为「${task.name}」添加配方',
      submit: '添加到本步',
      fields: (change) => [
        Text(recipe.label, style: Theme.of(context).textTheme.titleMedium),
        if (recipe.description.isNotEmpty) Text(recipe.description),
        if (task.hasRecipe) ...[
          Text('当前配方 · ${task.recipe!.label}'),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: true, label: Text('放在当前配方前')),
              ButtonSegment(value: false, label: Text('放在当前配方后')),
            ],
            selected: {before},
            onSelectionChanged: (v) => change(() => before = v.single),
          ),
        ],
        Text(
          completed
              ? '只修改本片计划，已完成的记录保持原样。'
              : task.hasRecipe
              ? '保留当前选择。记录前可切换配方，完成时只记一步。'
              : '这将成为本步的首个配方，步骤数保持不变。',
        ),
      ],
      save: () => _setRecipe(w, task.insertRecipe(recipe, before: before)),
    );
    if (added && mounted && LabPlatform.current.desktop) {
      _showRecipes(task.id);
    }
  }

  Widget _recipeMenu(FlowWorkspace w, FlowTask task, int index) {
    final recipe = task.recipes[index];
    return PopupMenuButton<_PlanAction>(
      key: ValueKey(('recipe-menu', task.id, index)),
      tooltip: '编辑或删除配方 · ${recipe.label}',
      icon: const Icon(Icons.more_horiz, size: 19),
      padding: EdgeInsets.zero,
      itemBuilder: (_) => const [
        PopupMenuItem(value: _PlanAction.edit, child: Text('编辑 Recipe')),
        PopupMenuItem(value: _PlanAction.remove, child: Text('删除 Recipe')),
      ],
      onSelected: (action) => _guard(() async {
        if (action == _PlanAction.edit) {
          final edited = await editTaskRecipe(
            context,
            store,
            task.selectRecipe(index),
          );
          if (!mounted || edited == null) return;
          if (edited.recipeIndex != index)
            throw const FormatException('本步已有相同配方，请修改名称或参数。');
          await _setRecipe(w, edited.selectRecipe(task.recipeIndex));
          return;
        }
        final updated = task.removeRecipeAt(index);
        await showProjectForm(
          context,
          title: '删除 Recipe「${recipe.label}」？',
          submit: '确认删除 Recipe',
          fields: (_) => [
            Text('仅从本片的「${task.name}」中删除这套配方。步骤、实测记录和 Flow 库都保留。'),
            if (recipe.description.isNotEmpty) Text(recipe.description),
            Text(
              updated.hasRecipe
                  ? '删除后选用 · ${updated.recipe!.label}'
                  : '删除后本步将不预设配方。',
            ),
          ],
          save: () => _setRecipe(w, updated),
        );
      }),
    );
  }

  Future<void> _removePlanItem(
    FlowWorkspace w,
    FlowStage stage,
    FlowTask? task,
  ) async {
    final route = w.route(id);
    final kind = task == null ? 'Module' : 'Step';
    final tasks = task == null ? stage.tasks : [task];
    final hasHistory = tasks.any((t) => route.locked.contains(t.id));
    final blocksUndo =
        route.canUndo &&
        route.rounds.last.keys.any(
          (key) => tasks.any((t) => route.state.links[key]?.task == t.id),
        );
    final removed = await showProjectForm(
      context,
      title: '删除 $kind「${task?.name ?? stage.name}」？',
      submit: '确认删除 $kind',
      fields: (_) => [
        if (task == null)
          Text('将从本片计划移除 ${tasks.length} 步，包括已完成的 ${route.count(stage)} 步。'),
        if (task != null && stage.tasks.length == 1)
          Text('这是「${stage.name}」中最后一步，空模块会一并移除。'),
        if (hasHistory) const Text('移除后不再计入进度。已有记录、附件和返工历史保留在时间线，导出时可选「完整履历」。'),
        if (blocksUndo) const Text('涉及最近一次返工。删除后将无法撤销该轮返工。'),
        const Text('只修改这片样品，其他样品、项目方案和 Flow 库保持原样。'),
      ],
      save: () => task != null && !hasHistory
          ? w.removePending(id, task.id)
          : w.removeFromPlan(id, stage.id, taskId: task?.id),
    );
    if (!mounted || !removed) return;
    setState(() {
      if (tasks.any((t) => t.id == _inline)) _inline = null;
      for (final t in tasks) {
        _expandedRecipes.remove(t.id);
      }
      if (tasks.any((t) => t.id == _insertedTaskId)) _insertedTaskId = null;
      if (task == null || stage.tasks.length == 1) expanded.remove(stage.id);
    });
  }

  Widget _sampleMenu(
    FlowWorkspace w,
    FlowStage stage,
    int index, [
    FlowTask? task,
  ]) {
    final module = task == null;
    final route = w.route(id);
    final execution = tab == 0 ? route.current[task?.id] : null;
    PopupMenuItem<_PlanAction> heading(String label) => PopupMenuItem(
      enabled: false,
      height: 32,
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    );
    return PopupMenuButton<_PlanAction>(
      key: ValueKey(('sample-menu', task?.id ?? stage.id)),
      tooltip: '调整本片${module ? "阶段" : "步骤"}：${task?.name ?? stage.name}',
      icon: const Icon(Icons.more_vert),
      onSelected: (value) => _guard(() async {
        if (value == _PlanAction.correct && execution != null) {
          await _correct(execution);
        } else if (value == _PlanAction.redo && execution != null) {
          await _redo(w, execution);
        } else if (value == _PlanAction.supplement && execution != null) {
          await _supplement(w, execution);
        } else if (value == _PlanAction.remove) {
          await _removePlanItem(w, stage, task);
        } else if (task == null) {
          await _module(
            w,
            stage,
            index,
            after: value == _PlanAction.edit
                ? null
                : value == _PlanAction.after,
          );
        } else if (value == _PlanAction.skip) {
          var reason = '';
          final saved = await showProjectForm(
            context,
            title: '跳过「${task.name}」？',
            submit: '确认跳过',
            fields: (_) => [
              const Text('只标记本片。跳过的步骤计入已处理，不生成实验记录。可随时恢复。'),
              TextField(
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: '跳过原因（选填）',
                  hintText: '例如 对照组省略此步',
                ),
                onChanged: (v) => reason = v,
              ),
            ],
            save: () => w.setSkipped(id, task.id, reason),
          );
          if (saved && mounted)
            setState(() {
              expanded[stage.id] = true;
              _expandedRecipes.remove(task.id);
            });
        } else if (value == _PlanAction.addRecipe) {
          await _insertRecipe(w, task);
        } else if (value == _PlanAction.edit) {
          await _addTask(
            w,
            stage,
            index,
            selected: task,
            at: stage.tasks.indexOf(task),
            editing: true,
          );
        } else {
          final after = value == _PlanAction.after;
          await _insertStep(
            w,
            stage,
            index,
            stage.tasks.indexOf(task) + (after ? 1 : 0),
          );
        }
      }),
      itemBuilder: (_) => [
        if (execution != null && route.active.contains(execution)) ...[
          heading('处理已做记录'),
          if (!execution.step.inherited && execution.step.instrument == null)
            const PopupMenuItem(
              value: _PlanAction.correct,
              child: Text('更正记录'),
            ),
          if (_canAdd(w, execution))
            const PopupMenuItem(
              value: _PlanAction.supplement,
              child: Text('补做一次（累加）'),
            ),
          const PopupMenuItem(value: _PlanAction.redo, child: Text('从这步返工')),
          const PopupMenuDivider(),
        ] else if (tab == 0 &&
            task != null &&
            route.status == '进行中' &&
            _inline != task.id &&
            route.pendingTask(task.id) != null) ...[
          const PopupMenuItem(value: _PlanAction.skip, child: Text('跳过此步')),
          const PopupMenuDivider(),
        ],
        heading('调整计划'),
        PopupMenuItem(
          value: _PlanAction.edit,
          child: Text(module ? '编辑本片 Module' : '编辑 Step / Recipe'),
        ),
        PopupMenuItem(
          value: _PlanAction.before,
          child: Text(module ? '在前面插入 Module' : '在前面插入 Step'),
        ),
        PopupMenuItem(
          value: _PlanAction.after,
          child: Text(module ? '在后面插入 Module' : '在后面插入 Step'),
        ),
        if (!module) ...const [
          PopupMenuDivider(),
          PopupMenuItem(
            value: _PlanAction.addRecipe,
            child: Text('添加候选 Recipe'),
          ),
        ],
        if (LabPlatform.current.desktop) ...[
          const PopupMenuDivider(),
          PopupMenuItem(
            value: _PlanAction.remove,
            child: Text(
              module ? '删除 Module' : '删除 Step',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        ],
      ],
    );
  }

  Future<void> _import(FlowWorkspace w) => _guard(() async {
    final appendTemporary =
        LabPlatform.current.desktop && w.route(id).status == '进行中';
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('添加工艺步骤'),
        children: [
          for (final k in [FlowKind.flow, FlowKind.module, FlowKind.step])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, k.name),
              child: Text('从库中添加 ${k.label} · ${k.description}'),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'temp'),
            child: Text(appendTemporary ? '新建临时步骤（追加到末尾）' : '新建临时步骤'),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'temp' && appendTemporary) {
      await _compose(w);
      return;
    }
    final p = w.route(id).plan, stages = p?.stages ?? <FlowStage>[];
    FlowPlan? added;
    if (choice != 'temp') {
      final items = await chooseLibraryItems(
        context,
        store,
        FlowKind.values.byName(choice),
      );
      if (items == null || !mounted) return;
      added = await _libraryPlan(items.single);
      if (added == null || !mounted) return;
    }
    final single = choice == 'temp' || choice == 'step';
    var pos = stages.length;
    if (single && stages.isNotEmpty) {
      final index = await showDialog<int>(
        context: context,
        builder: (c) => SimpleDialog(
          title: const Text('添加到哪个阶段？'),
          children: [
            for (final (i, s) in stages.indexed)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(c, i),
                child: Text('${i + 1}　${s.name}'),
              ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(c, stages.length),
              child: const Text('新建阶段'),
            ),
          ],
        ),
      );
      if (index == null || !mounted) return;
      if (index < stages.length) {
        await _addTask(
          w,
          stages[index],
          index + 1,
          selected: added?.tasks.single,
        );
        return;
      }
    }
    var stageName = '补充工艺', stepName = '';
    late FlowStage first;
    final ok = await showProjectForm(
      context,
      title: added?.name ?? '新建临时步骤',
      submit: '加入本片',
      fields: (change) => [
        if (single)
          TextFormField(
            initialValue: stageName,
            decoration: const InputDecoration(labelText: '阶段名称'),
            onChanged: (v) => stageName = v.trim(),
          ),
        if (added == null)
          TextField(
            decoration: const InputDecoration(labelText: '步骤名称'),
            onChanged: (v) => stepName = v.trim(),
          )
        else
          Text(
            added.stages
                .map(
                  (s) =>
                      s.name + ' · ' + s.tasks.map((t) => t.name).join(' → '),
                )
                .join('\n'),
          ),
        if (stages.isNotEmpty)
          DropdownButtonFormField<int>(
            isExpanded: true,
            initialValue: pos,
            decoration: const InputDecoration(labelText: '插入位置'),
            items: [
              const DropdownMenuItem(value: 0, child: Text('最前面')),
              for (final (i, s) in stages.indexed)
                DropdownMenuItem(
                  value: i + 1,
                  child: Text(
                    '在 ${i + 1} ${s.name} 后',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (i) {
              if (i != null) change(() => pos = i);
            },
          ),
        const Text('仅修改这片样品，之后可以在方案中调整顺序。'),
      ],
      save: () async {
        final extra = single
            ? [
                FlowStage(
                  name: stageName,
                  tasks: [added?.tasks.single ?? FlowTask(name: stepName)],
                ),
              ]
            : added!.stages;
        first = extra.first;
        await w.customize(
          id,
          FlowPlan(
            name: p?.name ?? added?.name ?? '本片工艺',
            sourceFlowId: p == null ? added?.sourceFlowId : p.sourceFlowId,
            stages: [...stages]..insertAll(pos, extra),
          ),
        );
      },
    );
    if (ok && mounted)
      setState(() {
        tab = 0;
        expanded[first.id] = true;
        _insertedTaskId = first.tasks.first.id;
      });
  });

  Future<void> _addTask(
    FlowWorkspace w,
    FlowStage stage,
    int index, {
    FlowTask? selected,
    int? at,
    bool editing = false,
  }) async {
    final route = w.route(id);
    final plan = route.plan!;
    final label = w.samples.firstWhere((s) => s.id == id).label;
    final tasks = stage.tasks;
    final lastDone = tasks.lastIndexWhere(
      (t) => route.current.containsKey(t.id),
    );
    var position = at ?? (lastDone < 0 ? tasks.length : lastDone + 1);
    var name = selected?.name ?? '', hint = selected?.hint ?? '';
    var note = selected?.note ?? '';
    var draft = selected ?? FlowTask(name: '');
    Future<void> parameters(StateSetter change, {bool choose = false}) async {
      final result = await editTaskRecipe(
        context,
        store,
        FlowTask.fromJson({...draft.toJson(), 'name': name}),
        choose: choose,
      );
      if (result != null && mounted) change(() => draft = result);
    }

    late FlowTask inserted;
    final added = await showProjectForm(
      context,
      title: editing ? '编辑 Step / Recipe' : '添加步骤',
      submit: editing ? '保存到本片' : '确认添加',
      fields: (change) => [
        Text('$label · ${stage.name}'),
        if (editing) ...[
          Text('仅修改本片 $index.${position + 1} 的计划。原始记录、其他样品和 Flow 库保持不变。'),
          if (LabPlatform.current.desktop &&
              tasks.length > 1 &&
              !route.locked.contains(draft.id))
            DropdownButtonFormField<int>(
              decoration: const InputDecoration(labelText: '在本阶段的位置'),
              initialValue: position,
              isExpanded: true,
              menuMaxHeight: 360,
              items: [
                for (final i in Iterable<int>.generate(tasks.length))
                  DropdownMenuItem(
                    value: i,
                    child: Text('移至 $index.${i + 1}${i == at ? "（原位置）" : ""}'),
                  ),
              ],
              onChanged: (i) {
                if (i != null) change(() => position = i);
              },
            ),
        ] else ...[
          DropdownButtonFormField<int>(
            decoration: const InputDecoration(labelText: '插入位置'),
            isExpanded: true,
            menuMaxHeight: 360,
            initialValue: position,
            items: [
              const DropdownMenuItem(value: 0, child: Text('放在阶段最前面')),
              for (final (i, task) in tasks.indexed)
                DropdownMenuItem(
                  value: i + 1,
                  child: Text(
                    '在 $index.${i + 1} ${task.name}后',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (value) {
              if (value != null) change(() => position = value);
            },
          ),
          Text(
            '新增为 $index.${position + 1}' +
                (position == tasks.length
                    ? '，位于阶段末尾'
                    : '，「${tasks[position].name}」顺延为 $index.${position + 2}'),
            style: TextStyle(color: Theme.of(context).colorScheme.primary),
          ),
        ],
        TextFormField(
          initialValue: name,
          autofocus: !editing && MediaQuery.sizeOf(context).width >= 620,
          decoration: const InputDecoration(
            labelText: '步骤名称',
            hintText: '例如 显微复检',
          ),
          onChanged: (v) => name = v.trim(),
        ),
        TextFormField(
          initialValue: hint,
          decoration: const InputDecoration(labelText: '记录字段或计划参数（选填）'),
          minLines: 1,
          maxLines: 4,
          onChanged: (v) => hint = v.trim(),
        ),
        if (editing || note.isNotEmpty)
          TextFormField(
            initialValue: note,
            decoration: const InputDecoration(labelText: '步骤备注（选填）'),
            maxLines: 3,
            minLines: 1,
            onChanged: (v) => note = v.trim(),
          ),
        if (draft.recipes.length > 1)
          RecipeChoices(
            draft,
            (task) => change(() => draft = task),
            compact: true,
          ),
        if (draft.hasRecipe &&
            (!LabPlatform.current.desktop || draft.recipes.length == 1))
          Text(
            [
              if (draft.recipeName.isNotEmpty) 'Recipe · ${draft.recipeName}',
              for (final p in draft.preset.entries) '${p.key} ${p.value}',
              if (draft.recipeNote.isNotEmpty) draft.recipeNote,
            ].join(' · '),
          ),
        Wrap(
          children: [
            TextButton(
              onPressed: () => parameters(change),
              child: Text(draft.hasRecipe ? '调整计划参数' : '本片新建 Recipe'),
            ),
            TextButton(
              onPressed: () => parameters(change, choose: true),
              child: Text(draft.hasRecipe ? '替换当前 Recipe' : '选择 Recipe'),
            ),
            if (draft.hasRecipe)
              TextButton(
                onPressed: () => change(() => draft = draft.withRecipe(null)),
                child: const Text('移除 Recipe'),
              ),
          ],
        ),
        if (editing &&
            store.readDraft(flowDraftKey(w.project, id, draft.id)) != null)
          const Text('这一步已有草稿。如需切换或修改配方，请先保存记录或放弃草稿。'),
        if (!editing)
          Text(
            route.status == '进行中'
                ? '仅添加到当前样品，保存实际记录后才计入进度。'
                : '仅添加到当前样品。样品状态为「${route.status}」，切回「进行中」后可记录。',
          ),
      ],
      save: () async {
        if (name.isEmpty) throw const FormatException('请填写步骤名称。');
        inserted = FlowTask.fromJson({
          ...draft.toJson(),
          'id': editing ? tasks[at!].id : newLabId(),
          'name': name,
          'hint': hint,
          'note': note,
        });
        final updated = FlowStage(
          id: stage.id,
          name: stage.name,
          tasks: [
            for (final (i, t) in tasks.indexed)
              if (!editing || i != at) t,
          ]..insert(position, inserted),
        );
        await w.customize(
          id,
          FlowPlan(
            name: plan.name,
            stages: [
              for (final s in plan.stages) s.id == stage.id ? updated : s,
            ],
          ),
        );
      },
    );
    if (!mounted || !added) return;
    _revealStep(stage, inserted);
  }

  void _revealStep(FlowStage stage, FlowTask inserted) {
    setState(() {
      expanded[stage.id] = true;
      _insertedTaskId = inserted.id;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = _insertedRow.currentContext;
      if (row != null) {
        Scrollable.ensureVisible(
          row,
          alignment: .5,
          duration: const Duration(milliseconds: 180),
        );
      }
    });
  }

  Future<void> _redo(FlowWorkspace w, FlowEvent event, {FlowStage? stage}) =>
      _guard(() async {
        final route = w.route(id);
        final rows = route.affected(event);
        final sample = w.samples.firstWhere((s) => s.id == id);
        final choice = await _chooseRework(
          context,
          sample.label,
          route.plan,
          rows,
          stage,
        );
        if (choice == null || !mounted) return;
        await w.rework(id, event, choice.reason, selectedKeys: choice.keys);
        if (mounted) {
          final updated = FlowWorkspace(store, widget.project).route(id);
          final tasks = choice.keys
              .map((key) => updated.state.links[key]?.task)
              .toSet();
          setState(() {
            tab = 0;
            expanded.clear();
            for (final s in updated.plan?.stages ?? const <FlowStage>[]) {
              if (s.tasks.any((t) => tasks.contains(t.id))) {
                expanded[s.id] = true;
              }
            }
          });
        }
      });

  void _attempts(SampleRoute r, String task) {
    final rows = r.events.where(
      (e) => e.link.attemptGroup == task && e.isProcess,
    );
    showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('历次对比 · ' + rows.first.step.title),
        content: SizedBox(
          width: 510,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (i, e) in rows.indexed) ...[
                  Text(
                    '第 ' +
                        (i + 1).toString() +
                        ' 次 · ' +
                        (r.historical(e)
                            ? '历史'
                            : e.link.removed
                            ? '已从计划移除'
                            : '当前') +
                        '  ' +
                        _when(e.step.time),
                    style: Theme.of(c).textTheme.titleSmall,
                  ),
                  SelectableText(
                    _info(e.step, id, recipe: e.link.recipe, empty: '未填参数'),
                  ),
                  if (r.additions.containsKey(e.key))
                    Text(r.summaryFor(e).label),
                  for (final a in r.events.where((a) => a.link.parent == e.key))
                    Text(
                      (a.link.additive
                              ? '补做 · ${_when(a.step.time)}'
                              : a.step.title) +
                          ' · ' +
                          _info(a.step, id),
                    ),
                  if (r.state.roundOf(e.key) case final round?)
                    Text(
                      '返工原因 · ' + (round.reason.isEmpty ? '未填写' : round.reason),
                    ),
                  const Divider(height: 26),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  Future<void> _capture(FlowWorkspace w, {String? eventKey}) =>
      _guard(() async {
        final data = SampleTemplates(store, w.route(id));
        if (data.rows.isEmpty ||
            eventKey != null &&
                !data.rows.any((r) => r.actual?.key == eventKey)) {
          throw const FormatException('没有可回存的工艺。请先记录一步，或处理异常和待返工项。');
        }
        final label = w.samples.firstWhere((s) => s.id == id).label;
        final item = await saveSampleTemplate(
          context,
          data,
          label,
          eventKey: eventKey,
        );
        if (item != null && mounted)
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('已保存到 Flow 库 · ${item.kind.label}「${item.name}」'),
            ),
          );
      });

  Future<void> _open(FlowWorkspace w, FlowEvent e) async {
    final r = w.route(id), s = e.step;
    final pins = r.state.pinnedKeys;
    final results = [
      for (final event in [
        e,
        ...r.events.where(
          (a) => a.link.parent == e.key && a.step.reading != null,
        ),
      ])
        if (r.eligibleResult(event))
          for (final f in event.metrics.entries) (event.key, f.key, f.value),
    ];
    (String, String)? pin;
    String? image;
    final action = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(e.link.additive ? '补做 · ${s.title}' : s.title),
        content: SizedBox(
          width: 490,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  [
                    e.link.stage,
                    _when(s.time),
                    e.record.scopeLabel(s),
                  ].where((v) => v.isNotEmpty).join(' · '),
                ),
                if (_interval(r, e) case final gap?) Text(gap.detail),
                if (s.inherited) const Text('分片前的记录只读。可在本片添加随记或单独返工。'),
                if (s.sampleIds.length > 1)
                  const Text('更正或删除共同记录会同时影响这些样品。返工和异常标记只作用于当前样品。'),
                const Divider(height: 22),
                SelectableText(
                  _info(s, id, recipe: e.link.recipe, empty: '未填参数'),
                ),
                if (!w.data.archived && results.isNotEmpty)
                  PopupMenuButton<(String, String)>(
                    onSelected: (value) {
                      pin = value;
                      Navigator.pop(c, 'pin');
                    },
                    itemBuilder: (_) => [
                      for (final item in results)
                        CheckedPopupMenuItem(
                          value: (item.$1, item.$2),
                          checked: pins.contains((item.$1, item.$2)),
                          child: Text('${item.$2} · ${item.$3}'),
                        ),
                    ],
                    child: const Padding(
                      padding: EdgeInsets.symmetric(vertical: 10),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.star_outline, size: 18),
                          Text('  设置关键结果 ▾'),
                        ],
                      ),
                    ),
                  ),
                if (r.additions.containsKey(e.key))
                  Text(
                    r.summaryFor(e).label,
                    style: Theme.of(c).textTheme.titleSmall,
                  ),
                for (final child in r.events.where(
                  (a) => a.link.parent == e.key,
                ))
                  if (child.link.additive)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('补做 · ${_when(child.step.time)}'),
                      subtitle: Text(_info(child.step, id)),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => _open(w, child),
                    )
                  else
                    SelectableText(
                      child.step.title + ' · ' + _info(child.step, id),
                    ),
                for (final (i, f) in s.files.indexed) ...[
                  TextButton.icon(
                    onPressed: () => previewFile(
                      c,
                      store,
                      f,
                      record: s.inherited ? null : e.record,
                      caption: s.fileNotes[f],
                    ),
                    icon: Icon(
                      isAudioFile(f) ? Icons.play_arrow : Icons.attach_file,
                    ),
                    label: Text(
                      (isAudioFile(f) ? '播放录音 ' : '查看附件 ') + (i + 1).toString(),
                    ),
                  ),
                  if (s.fileNotes[f] case final note?) Text(note),
                  if (LabPlatform.current.desktop &&
                      !s.inherited &&
                      !w.data.archived &&
                      !isAudioFile(f))
                    TextButton(
                      onPressed: () {
                        image = f;
                        Navigator.pop(c, 'caption');
                      },
                      child: Text(s.fileNotes.containsKey(f) ? '编辑图注' : '添加图注'),
                    ),
                ],
                if (e.isProcess || e.link.repair)
                  TextButton(
                    onPressed: () => Navigator.pop(c, 'recipe'),
                    child: const Text('另存为新 Recipe'),
                  ),
                if (LabPlatform.current.desktop &&
                    e.isProcess &&
                    !e.link.additive &&
                    !e.link.removed &&
                    !r.historical(e) &&
                    !r.issue(e))
                  TextButton(
                    onPressed: () => Navigator.pop(c, 'step'),
                    child: const Text('另存为新 Step'),
                  ),
                if (e.isProcess || e.link.repair)
                  StepFiles(
                    store: store,
                    recordId: e.record.id,
                    stepId: s.id,
                    sampleId: id,
                  ),
                if (r.state.roundOf(e.key) case final round?)
                  Text(
                    '历史 · ' + (round.reason.isEmpty ? '返工前记录' : round.reason),
                  ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(c, 'flag'),
                      child: Text(r.issue(e) ? '标为已处理' : '标记异常'),
                    ),
                    if (_canAdd(w, e))
                      TextButton(
                        onPressed: () => Navigator.pop(c, 'supplement'),
                        child: const Text('补做一次（累加）'),
                      ),
                    if (r.active.contains(e))
                      TextButton(
                        onPressed: () => Navigator.pop(c, 'redo'),
                        child: const Text('从这步返工'),
                      ),
                    if (e.link.attemptGroup.isNotEmpty)
                      TextButton(
                        onPressed: () => Navigator.pop(c, 'compare'),
                        child: const Text('历次对比'),
                      ),
                    if (!s.inherited &&
                        !w.data.archived &&
                        (s.sampleIds.length > 1 ||
                            s.sampleNotes.containsKey(id)))
                      TextButton(
                        onPressed: () => Navigator.pop(c, 'sample-note'),
                        child: const Text('编辑本片备注'),
                      ),
                    if (!s.inherited && s.instrument == null)
                      TextButton(
                        onPressed: () => Navigator.pop(c, 'edit'),
                        child: const Text('更正记录'),
                      ),
                    if (!s.inherited)
                      TextButton(
                        onPressed: () => Navigator.pop(c, 'delete'),
                        child: const Text('移到回收站'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
    if (!mounted || action == null) return;
    // Adding/removing a file creates a new revision while this dialog is open.
    final latest = FlowWorkspace(store, widget.project);
    final current = latest.route(id).byKey[e.key];
    if (current == null) return;
    switch (action) {
      case 'pin':
        final key = pin!;
        await _guard(
          () => w.pinResult(id, key.$1, key.$2, !pins.contains(key)),
        );
      case 'sample-note':
        var text = current.step.sampleNotes[id] ?? '';
        await showProjectForm(
          context,
          title: '${latest.samples.firstWhere((s) => s.id == id).label} · 单片备注',
          submit: '保存备注',
          fields: (_) => [
            TextFormField(
              autofocus: true,
              initialValue: text,
              maxLines: 3,
              decoration: const InputDecoration(labelText: '只修改本片，清空即移除'),
              onChanged: (value) => text = value,
            ),
          ],
          save: () => latest.setSampleNote(id, current, text),
        );
      case 'caption':
        final file = image!;
        var caption = s.fileNotes[file] ?? '';
        final updated = await showDialog<String>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('图片图注'),
            content: SizedBox(
              width: 400,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Image.file(
                    store.mediaFile(file),
                    height: 190,
                    errorBuilder: (_, _, _) => const Text('原图不在本机'),
                  ),
                  TextFormField(
                    autofocus: true,
                    initialValue: caption,
                    maxLength: 200,
                    onChanged: (v) => caption = v,
                    decoration: const InputDecoration(
                      labelText: '图注',
                      hintText: '如边缘区域 · 50×',
                    ),
                  ),
                  if (s.sampleIds.length > 1) const Text('此图注会显示在所有共用本记录的样品中。'),
                ],
              ),
            ),
            scrollable: true,
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(c, caption),
                child: const Text('保存图注'),
              ),
            ],
          ),
        );
        if (updated != null)
          await _guard(() => w.captionPhoto(e, file, updated));
      case 'supplement':
        await _supplement(latest, current);
      case 'step':
        await _capture(latest, eventKey: current.key);
      case 'recipe':
        final task = latest
            .route(id)
            .plan
            ?.tasks
            .where((t) => t.id == current.link.task)
            .firstOrNull;
        final values = current.step.fields;
        final saved = await editLibraryItem(
          context,
          store,
          FlowKind.recipe,
          seed: FlowItem(
            kind: FlowKind.recipe,
            name: current.step.title,
            equipment: values['设备'] ?? '',
            category: current.link.recipe?.category ?? '',
            note: current.step.note,
            params: executionParams(
              current.step,
              current.link.recipe ?? task?.recipe,
            ),
          ),
        );
        if (saved != null && mounted)
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('已保存配方 · ${saved.name}')));
      case 'flag':
        await _guard(() => latest.flag(id, current, !r.issue(e)));
      case 'redo':
        await _redo(latest, current);
      case 'compare':
        _attempts(latest.route(id), current.link.attemptGroup);
      case 'edit':
        await _correct(current);
      case 'delete':
        await deleteStep(context, store, current.record, current.step);
    }
  }

  Future<bool> _correct(FlowEvent e) =>
      editStep(context, store, target: e.record, step: e.step, sampleId: id);

  void _showRecipes(String taskId) {
    final key = _expandedRecipes[taskId] ?? GlobalKey();
    setState(() => _expandedRecipes[taskId] = key);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = key.currentContext;
      if (!mounted || row == null || !scrolling.hasClients) return;
      // Reveal rows below the fold. Keep the Step heading in view for long lists.
      final fits = row.size!.height <= scrolling.position.viewportDimension;
      Scrollable.ensureVisible(
        row,
        duration: const Duration(milliseconds: 180),
        alignmentPolicy: fits
            ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
            : ScrollPositionAlignmentPolicy.explicit,
      );
    });
  }

  Widget _stepTile(
    FlowWorkspace w, {
    Key? key,
    Widget? leading,
    FlowTask? recipeTask,
    required Widget title,
    required Widget subtitle,
    required Widget trailing,
    required VoidCallback? onTap,
    bool inPlan = true,
  }) {
    // Leave the whole line available to measurements on a phone.
    final narrow = inPlan && MediaQuery.sizeOf(context).width < 550;
    if (recipeTask != null &&
        recipeTask.hasRecipe &&
        LabPlatform.current.desktop) {
      final open = _expandedRecipes.containsKey(recipeTask.id);
      title = Wrap(
        spacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          title,
          Semantics(
            expanded: open,
            child: Row(
              key: ValueKey(('recipe-toggle', recipeTask.id)),
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${recipeTask.recipes.length} 套配方',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
                Icon(
                  open ? Icons.expand_less : Icons.expand_more,
                  size: 18,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ],
            ),
          ),
        ],
      );
      onTap = () {
        if (open) {
          setState(() => _expandedRecipes.remove(recipeTask.id));
        } else {
          _showRecipes(recipeTask.id);
        }
      };
    }
    final tile = ListTile(
      key: key,
      minVerticalPadding: 10,
      contentPadding: inPlan
          ? const EdgeInsets.symmetric(horizontal: 10)
          : null,
      leading: narrow ? null : leading,
      title: narrow
          ? Row(
              children: [
                Expanded(child: title),
                trailing,
              ],
            )
          : title,
      subtitle: subtitle,
      trailing: narrow ? null : trailing,
      onTap: onTap,
    );
    return recipeTask == null ? tile : _withRecipes(w, recipeTask, tile);
  }

  Widget _row(
    FlowWorkspace w,
    FlowEvent e, {
    String number = '',
    bool timeline = false,
    Widget? planMenu,
  }) {
    final r = w.route(id), s = e.step;
    final colors = Theme.of(context).colorScheme;
    final issue = r.issue(e);
    final historical = r.historical(e);
    final summary = _info(s, id, recipe: e.link.recipe);
    final task = number.isEmpty
        ? null
        : r.plan?.tasks.where((t) => t.id == e.link.task).firstOrNull;
    final expandable =
        LabPlatform.current.desktop &&
        planMenu != null &&
        task?.hasRecipe == true;
    final gap = _interval(r, e);
    Widget description = Text(
      [
        if (task != null && task.name != s.title) '方案 · ${task.name}',
        if (task != null && !historical) '已完成',
        if (r.additions.containsKey(e.key)) r.summaryFor(e).label,
        if (s.inherited) e.record.splitLabel(s),
        _when(s.time),
        if (s.sampleIds.length > 1) '共同',
        if (r.fileCounts[(e.record.id, s.id)] case final count?)
          '关联 $count 个文件',
        if (summary.isNotEmpty) summary,
      ].join(' · '),
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
    );
    if (gap != null) {
      description = Tooltip(
        message: gap.detail,
        child: gap.show
            ? Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  description,
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      gap.text,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              )
            : description,
      );
    }
    return _stepTile(
      w,
      inPlan: planMenu != null,
      recipeTask: expandable ? task : null,
      key: planMenu != null && task?.id == _insertedTaskId && task != null
          ? _insertedRow
          : null,
      leading: Icon(
        issue
            ? Icons.error_outline
            : historical
            ? Icons.history
            : e.isProcess
            ? Icons.check_circle_outline
            : Icons.notes_rounded,
        color: issue
            ? colors.error
            : historical
            ? colors.outline
            : colors.primary,
      ),
      title: Text(
        [
          number,
          if (timeline && e.link.stage.isNotEmpty) e.link.stage,
          s.title,
          if (issue) '异常',
          if (historical) '历史',
          if (e.link.removed) '已从计划移除',
          if (e.link.repair) '补救',
          if (e.link.additive) '补做',
        ].where((s) => s.isNotEmpty).join(' · '),
        style: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: issue ? colors.error : null,
        ),
      ),
      subtitle: description,
      trailing: r.active.contains(e)
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (expandable)
                  TextButton(
                    key: ValueKey(('step-record', e.link.task)),
                    onPressed: () => _open(w, e),
                    child: const Text('查看记录'),
                  ),
                if (!timeline &&
                    !s.inherited &&
                    (planMenu == null || LabPlatform.current.desktop))
                  IconButton(
                    tooltip: '修改记录：${s.title}',
                    onPressed: () => _correct(e),
                    icon: const Icon(Icons.edit_outlined),
                  ),
                if (planMenu == null)
                  IconButton(
                    tooltip: '从这步返工',
                    onPressed: () => _redo(w, e),
                    icon: const Icon(Icons.replay_rounded),
                  ),
                if (planMenu != null) planMenu,
              ],
            )
          : const Icon(Icons.chevron_right, size: 18),
      onTap: () => _open(w, e),
    );
  }

  Widget _past(FlowWorkspace w, FlowRound round, String number) {
    final r = w.route(id);
    final keys = r.state.plannedKeys(round);
    final start = r.byKey[keys.first];
    final children = keys
        .skip(1)
        .map((k) => r.byKey[k])
        .whereType<FlowEvent>()
        .toList();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (start != null) _row(w, start, number: number),
            Padding(
              padding: const EdgeInsets.only(left: 16, right: 12, bottom: 8),
              child: Text(
                '第 ' +
                    (r.rounds.indexOf(round) + 1).toString() +
                    ' 次返工 · ' +
                    (round.reason.isEmpty ? '未填写原因' : round.reason),
              ),
            ),
            if (children.isNotEmpty)
              ExpansionTile(
                key: PageStorageKey(('history', round.start)),
                title: Text(
                  '返工前 · 折叠的 ' + children.length.toString() + ' 步',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                subtitle: Text(
                  children.map((e) => e.step.title).join(' → '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                children: [
                  for (final e in children) _row(w, e, timeline: true),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _withRecipes(FlowWorkspace w, FlowTask task, Widget step) {
    final key = _expandedRecipes[task.id];
    if (key == null || !task.hasRecipe || !LabPlatform.current.desktop)
      return step;
    return Column(
      key: key,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        step,
        if (w.route(id).current.containsKey(task.id))
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Text('计划配方 · 修改选择不会改写已完成的记录'),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
          child: RecipeChoices(
            task,
            (updated) => _guard(() => _setRecipe(w, updated)),
            menu: (i) => _recipeMenu(w, task, i),
          ),
        ),
      ],
    );
  }

  Widget _stage(FlowWorkspace w, FlowStage stage, int index) {
    final r = w.route(id);
    final skipped = stage.tasks
        .where((t) => r.state.skipped.containsKey(t.id))
        .length;
    final count = r.count(stage) + skipped;
    final total = stage.tasks.length;
    final pending = stage.tasks
        .where((t) => r.pendingRework.contains(t.id))
        .length;
    final now = stage.tasks.contains(r.next);
    final open =
        expanded[stage.id] ?? (now || tab == 1 || r.plan!.stages.length == 1);
    final colors = Theme.of(context).colorScheme;
    final first = stage.tasks
        .map((t) => r.current[t.id])
        .whereType<FlowEvent>()
        .firstOrNull;
    return Card(
      elevation: 0,
      color: colors.surface,
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        side: BorderSide(color: now ? colors.primary : colors.outlineVariant),
        borderRadius: BorderRadius.circular(14),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          ListTile(
            tileColor: now
                ? colors.primaryContainer.withValues(alpha: .38)
                : colors.surfaceContainerLow,
            leading: CircleAvatar(
              radius: 17,
              backgroundColor: now ? colors.primary : colors.surface,
              foregroundColor: colors.primary,
              child: count == total
                  ? const Icon(Icons.done, size: 18)
                  : Text(
                      index.toString().padLeft(2, '0'),
                      style: TextStyle(
                        fontSize: 13,
                        color: now ? colors.onPrimary : colors.primary,
                      ),
                    ),
            ),
            title: Text(
              stage.name,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              (now
                      ? '当前阶段'
                      : count == total
                      ? (skipped > 0 ? '已处理完' : '已完成')
                      : count > 0
                      ? (skipped > 0 ? '已处理' : '已记录')
                      : '待进行') +
                  ' · $count / $total 步' +
                  (skipped > 0 ? ' · 跳过 $skipped' : '') +
                  (pending == 0 ? '' : ' · $pending 步待返工'),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _sampleMenu(w, stage, index),
                Icon(open ? Icons.expand_less : Icons.expand_more),
              ],
            ),
            onTap: () => setState(() => expanded[stage.id] = !open),
          ),
          if (open) ...[
            for (final (i, t) in stage.tasks.indexed) ...[
              if (i > 0) const Divider(height: 1, indent: 18, endIndent: 18),
              if (tab == 0)
                for (final round in r.rounds.where(
                  (v) =>
                      r.state.links[r.state.plannedKeys(v).firstOrNull]?.task ==
                      t.id,
                ))
                  _past(w, round, '$index.' + (i + 1).toString()),
              if (r.state.skipped[t.id] case final reason?)
                _stepTile(
                  w,
                  leading: const Icon(Icons.skip_next_outlined),
                  title: Text('$index.${i + 1}　${t.name}'),
                  subtitle: Text(reason.isEmpty ? '已跳过' : '已跳过 · $reason'),
                  trailing: r.status == '进行中'
                      ? TextButton(
                          onPressed: () =>
                              _guard(() => w.setSkipped(id, t.id, null)),
                          child: Text(
                            r.state.history.keys.any(
                                  (key) => r.state.links[key]?.task == t.id,
                                )
                                ? '恢复待返工'
                                : '恢复待做',
                          ),
                        )
                      : const SizedBox.shrink(),
                  onTap: null,
                )
              else if (tab == 0 && r.current[t.id] != null)
                _row(
                  w,
                  r.current[t.id]!,
                  number: '$index.' + (i + 1).toString(),
                  planMenu: _sampleMenu(w, stage, index, t),
                )
              else
                _stepTile(
                  w,
                  key: t.id == _insertedTaskId ? _insertedRow : null,
                  recipeTask: t,
                  title: Text(
                    '$index.' + (i + 1).toString() + '　' + t.name,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: r.next == t
                          ? FontWeight.bold
                          : FontWeight.normal,
                    ),
                  ),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (t.hasRecipe && LabPlatform.current.desktop) ...[
                        if (t.hint.isNotEmpty || t.note.isNotEmpty)
                          Text(
                            [
                              t.hint,
                              t.note,
                            ].where((s) => s.isNotEmpty).join(' · '),
                          ),
                        if (!_expandedRecipes.containsKey(t.id))
                          Text(
                            '已选 · ${t.recipe!.label}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                      ] else if (t.summary.isNotEmpty)
                        Text(
                          t.summary,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                      if (tab == 0)
                        Text(
                          r.pendingRework.contains(t.id) ? '待返工' : '待做',
                          style: TextStyle(
                            color: r.pendingRework.contains(t.id)
                                ? colors.error
                                : colors.primary,
                          ),
                        ),
                    ],
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (tab == 0 && r.status == '进行中') ...[
                        TextButton(
                          key: ValueKey(('record-task', t.id)),
                          onPressed: () => setState(
                            () => _inline = _inline == t.id ? null : t.id,
                          ),
                          child: Text(_inline == t.id ? '收起' : '记录'),
                        ),
                        if (_inline != t.id)
                          Tooltip(
                            message: '按计划参数完成，自动记录当前时间',
                            child: FilledButton.tonal(
                              key: ValueKey(('finish-task', t.id)),
                              style: FilledButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                                minimumSize: const Size(48, 36),
                              ),
                              onPressed: () => _complete(w, t),
                              child: const Text('完成'),
                            ),
                          ),
                      ],
                      _sampleMenu(w, stage, index, t),
                    ],
                  ),
                  onTap: tab == 1
                      ? () => _edit(w, t)
                      : r.status == '进行中'
                      ? () {
                          if (_inline == t.id) {
                            setState(() => _inline = null);
                          } else {
                            _compose(w, task: t);
                          }
                        }
                      : null,
                ),
              if (tab == 0 &&
                  _inline == t.id &&
                  !r.handled(t.id) &&
                  r.status == '进行中')
                SizedBox(
                  height: 480,
                  child: inlineFlowEntry(w, id, t, () {
                    if (mounted) setState(() => _inline = null);
                  }),
                ),
            ],
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    TextButton.icon(
                      onPressed: () => _addTask(w, stage, index),
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('添加步骤'),
                    ),
                    if (first != null && tab == 0)
                      TextButton.icon(
                        onPressed: () => _redo(w, first, stage: stage),
                        icon: const Icon(Icons.refresh, size: 18),
                        label: const Text('整段返工'),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _body(FlowWorkspace w) {
    final r = w.route(id);
    if (tab > 1) {
      final rows = r.events.reversed.where(
        (e) =>
            (tab == 2 || r.issue(e)) &&
            [
              e.step.title,
              _info(e.step, id, recipe: e.link.recipe),
              e.link.stage,
              r.state.roundOf(e.key)?.reason ?? '',
            ].join(' ').toLowerCase().contains(query.toLowerCase()),
      );
      return [
        TextField(
          key: ValueKey(tab),
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: '搜索工艺、参数、随记或返工原因',
          ),
          onChanged: (v) => setState(() => query = v.trim()),
        ),
        if (rows.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              query.isNotEmpty
                  ? '没有匹配的记录'
                  : tab == 3
                  ? '暂无待处理的异常'
                  : '还没有记录',
            ),
          ),
        for (final e in rows) _row(w, e, timeline: true),
      ];
    }
    final plan = r.plan;
    final free = r.events.where(
      (e) =>
          e.link.task.isEmpty &&
          !e.link.removed &&
          e.link.parent.isEmpty &&
          !r.historical(e) &&
          !r.attachedFiles.contains(e.key),
    );
    return [
      Wrap(
        spacing: 8,
        children: [
          if (LabPlatform.current.desktop && r.status == '进行中')
            TextButton.icon(
              onPressed: () => _compose(w),
              icon: const Icon(Icons.add),
              label: const Text('临时 Step（追加到末尾）'),
            ),
          TextButton.icon(
            onPressed: () => _import(w),
            icon: const Icon(Icons.playlist_add),
            label: const Text('添加工艺步骤'),
          ),
        ],
      ),
      if (tab == 1 || plan == null)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                plan == null ? '可直接记工艺，也可以先选器件方案。' : '改动只应用到本片。已执行过的小步骤保留原记录。',
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => _edit(w),
                icon: const Icon(Icons.account_tree_outlined),
                label: Text(plan == null ? '选择或新建方案' : '调整本片方案'),
              ),
              if (tab == 1 && plan == null)
                for (final p in w.plans)
                  ListTile(
                    title: Text(p.name),
                    subtitle: Text(p.stages.map((s) => s.name).join(' → ')),
                    trailing: const Icon(Icons.add),
                    onTap: () => _guard(() async {
                      await w.apply(p, {id});
                      if (mounted) setState(() => tab = 0);
                    }),
                  ),
            ],
          ),
        ),
      if (plan != null && tab == 0 && r.status == '进行中' && r.next != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(
            LabPlatform.current.desktop
                ? '点「记录」或「完成」记下工艺。点步骤可查看候选配方，右侧三点菜单可跳过或插入步骤。'
                : '点「记录」填实测，点「完成」按计划保存。点已做步骤查看详情，右侧 ⋮ 可跳过、补做或调整计划。',
          ),
        ),
      if (plan != null)
        for (final (i, stage) in plan.stages.indexed) _stage(w, stage, i + 1),
      if (tab == 0 && free.isNotEmpty) ...[
        if (plan != null)
          Text('方案外记录', style: Theme.of(context).textTheme.titleMedium),
        for (final e in free) _row(w, e),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      final w = FlowWorkspace(store, widget.project);
      final sample = w.samples.where((s) => s.id == id).firstOrNull;
      if (sample == null)
        return Scaffold(
          appBar: AppBar(),
          body: const Center(child: Text('样品已移出项目，请返回样品库。')),
        );
      final r = w.route(id);
      final colors = Theme.of(context).colorScheme;
      final plan = r.plan;
      final mobile = MediaQuery.sizeOf(context).width < 620;
      final profile = SampleProfile(
        sample,
        w.records.where((v) => v.participants.any((s) => s.id == id)).toList(),
        widget.project,
      );
      final count = r.events.where(r.issue).length;
      return Scaffold(
        appBar: AppBar(
          title: mobile
              ? Tooltip(
                  message: '${widget.project}  /  ${sample.label}',
                  child: Text(
                    '${sample.label}  /  ${widget.project}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                )
              : Text('${widget.project}  /  ${sample.label}'),
          actions: [
            IconButton(
              tooltip: '对比样品',
              icon: const Icon(Icons.compare_arrows),
              onPressed: () {
                final profiles = SampleProfile.list(store, RecordSearch(''));
                if (!profiles.any((p) => p.sample.id != id)) {
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(const SnackBar(content: Text('请先添加另一片样品。')));
                  return;
                }
                ProcessSummary(
                  store: store,
                  profile: profile,
                  profiles: profiles,
                  expanded: {},
                  mobile: mobile,
                ).compare(context);
              },
            ),
            if (LabPlatform.current.desktop &&
                (plan != null || r.active.isNotEmpty))
              if (mobile)
                IconButton(
                  tooltip: '回存到 Flow 库',
                  onPressed: () => _capture(w),
                  icon: const Icon(Icons.library_add_outlined),
                )
              else
                TextButton.icon(
                  onPressed: () => _capture(w),
                  icon: const Icon(Icons.library_add_outlined),
                  label: const Text('回存到 Flow 库'),
                ),
            if (profile.hasExport ||
                r.rounds.isNotEmpty ||
                r.events.any((e) => e.link.removed))
              SampleExportButton(store: store, profile: profile),
          ],
        ),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1050),
              child: ListView(
                controller: scrolling,
                padding: EdgeInsets.all(mobile ? 12 : 24),
                children: [
                  Container(
                    decoration: BoxDecoration(
                      color: colors.primaryContainer.withValues(alpha: .42),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                [
                                  sample.label,
                                  sample.material,
                                  sample.batch,
                                ].where((s) => s.isNotEmpty).join(' · '),
                                style: Theme.of(context).textTheme.titleLarge,
                              ),
                            ),
                            if (LabPlatform.current.desktop && !w.data.archived)
                              IconButton(
                                tooltip: '从当前进度分片',
                                onPressed: () => manageSample(
                                  context,
                                  w,
                                  sample,
                                  SampleAction.split,
                                ),
                                icon: const Icon(Icons.call_split, size: 20),
                              ),
                            IconButton(
                              tooltip: '编辑样品',
                              onPressed: () => manageSample(
                                context,
                                w,
                                sample,
                                SampleAction.edit,
                              ),
                              icon: const Icon(Icons.edit_outlined, size: 19),
                            ),
                          ],
                        ),
                        if (r.state.split case final split?)
                          Text(
                            '分片来源 · ${split.project} / ${split.label} · ${_when(split.time)} · 继承 ${r.events.where((e) => e.step.inherited).length} 条记录',
                          ),
                        if (sample.location.isNotEmpty)
                          Text('位置 · ${sample.location}'),
                        if (r.keyResults.isNotEmpty)
                          Wrap(
                            spacing: 12,
                            children: [
                              for (final f in r.keyResults.entries)
                                Text(
                                  '★ ${f.key}  ${f.value}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                            ],
                          ),
                        if (r.state.statusNote.isNotEmpty)
                          Text(r.state.statusNote),
                        if (sample.notes.isNotEmpty) Text(sample.notes),
                        if (r.state.split == null)
                          Text(
                            '添加于 ${_when(w.addedAt(sample))}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        const SizedBox(height: 8),
                        if (plan != null) ...[
                          Text(
                            plan.name +
                                '　阶段 ' +
                                r.stageCount.toString() +
                                ' / ' +
                                plan.stages.length.toString() +
                                (r.state.skipped.isEmpty
                                    ? '　已做 ${r.doneCount} / ${plan.tasks.length} 步'
                                    : '　${r.progressLabel}'),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            child: LinearProgressIndicator(
                              value: r.handledCount / plan.tasks.length,
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                        ],
                        Text(
                          (r.next == null || r.status != '进行中'
                                  ? ''
                                  : '下一步 · ') +
                              r.nextLabel,
                          style: TextStyle(
                            color: colors.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            if (r.status == '进行中')
                              FilledButton.icon(
                                onPressed: () => _compose(w, task: r.next),
                                icon: const Icon(Icons.add, size: 18),
                                label: Text(r.next == null ? '记录工艺' : '记录下一步'),
                              ),
                            TextButton.icon(
                              onPressed: () => _compose(w, note: true),
                              icon: const Icon(Icons.edit_note),
                              label: const Text('随记'),
                            ),
                            if (r.rounds.any(
                                  (round) =>
                                      r.state.plannedKeys(round).isNotEmpty,
                                ) &&
                                r.status == '进行中')
                              TextButton(
                                onPressed: () => _compose(w, repair: true),
                                child: const Text('添加补救工艺'),
                              ),
                            if (r.canUndo)
                              TextButton(
                                onPressed: () => _guard(() => w.undo(id)),
                                child: const Text('撤销本次返工'),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Wrap(
                      spacing: 4,
                      children: [
                        for (final (i, name) in [
                          '工艺履历',
                          '方案与模板',
                          '时间线',
                          count > 0 ? '异常 $count' : '异常',
                        ].indexed)
                          ChoiceChip(
                            showCheckmark: false,
                            label: Text(name),
                            selected: i == tab,
                            onSelected: (_) => setState(() {
                              tab = i;
                              expanded.clear();
                              query = '';
                            }),
                          ),
                      ],
                    ),
                  ),
                  ..._body(w),
                  const SizedBox(height: 54),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}
