import 'sample_cover.dart';
import 'sheet_order.dart';
import 'package:flutter/material.dart';
import 'actions.dart' show editStep;
import 'flow.dart';
import 'flow_editor.dart';
import 'flow_entry.dart';
import 'flow_library_page.dart';
import 'lab_platform.dart';
import 'quick_search.dart' show quickSearchScope;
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

enum _PlanAction { edit, skip, remove, redo, mark, capture }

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

Future<({Set<String> keys, String reason})?> _chooseRework(
  BuildContext context,
  String sample,
  List<FlowStage> modules,
  List<FlowEvent> rows,
  FlowStage? stage, {
  bool allowSupplement = false,
}) {
  final first = rows.first;
  final positions = {
    for (final (i, s) in modules.indexed)
      for (final (j, t) in s.tasks.indexed)
        t.id: (number: '${i + 1}.${j + 1}', stage: s),
  };
  final group = stage ?? positions[first.link.task]?.stage;
  final selected = {
    first.key,
    for (final e in rows)
      if (group != null && positions[e.link.task]?.stage == group) e.key,
  };
  var reason = '';
  return showDialog<({Set<String> keys, String reason})>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (context, change) => AlertDialog(
        scrollable: true,
        insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 24),
        title: Text('再做一次 · ${first.step.title}'),
        content: SizedBox(
          width: 470,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (allowSupplement)
                OutlinedButton.icon(
                  onPressed: () =>
                      Navigator.pop(c, (keys: <String>{}, reason: '')),
                  icon: const Icon(Icons.add),
                  label: const Text('补做一次（累加）'),
                ),
              const SizedBox(height: 8),
              Text('返工 · $sample\n勾选要重做的步骤，原记录按轮次保留。未勾选的步骤沿用原结果。'),
              if (rows.length > 1)
                Wrap(
                  children: [
                    TextButton(
                      onPressed: () => change(() {
                        selected
                          ..clear()
                          ..add(first.key);
                      }),
                      child: const Text('仅当前步骤'),
                    ),
                    TextButton(
                      onPressed: () =>
                          change(() => selected.addAll(rows.map((e) => e.key))),
                      child: const Text('全选后续'),
                    ),
                  ],
                ),
              for (final e in rows)
                CheckboxListTile(
                  key: ValueKey(('rework', e.key)),
                  dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    [
                      if (positions[e.link.task] case final p?) p.number,
                      e.step.title,
                    ].join('　'),
                  ),
                  subtitle: Text(
                    '${e == first ? '返工起点' : positions[e.link.task]?.stage.name ?? '流程外'} · ${_when(e.step.time)}',
                  ),
                  value: selected.contains(e.key),
                  onChanged: e == first
                      ? null
                      : (v) => change(() {
                          if (v == true) {
                            selected.add(e.key);
                          } else {
                            selected.remove(e.key);
                          }
                        }),
                ),
              TextField(
                key: const ValueKey('rework-reason'),
                decoration: const InputDecoration(labelText: '原因或观察（选填）'),
                onChanged: (v) => reason = v,
              ),
            ],
          ),
        ),
        actions: [
          Text('已选 ${selected.length} 步'),
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, (keys: selected, reason: reason)),
            child: const Text('确认再做'),
          ),
        ],
      ),
    ),
  );
}

class _FlowDetailState extends State<FlowDetail> {
  String get id => widget.sampleId;
  LabStore get store => widget.store;
  int tab = 0;

  @override
  void initState() {
    super.initState();
    if (widget.draftKey != null &&
        widget.resumeTask != null &&
        !widget.resumeNote) {
      final r = FlowWorkspace(store, widget.project).route(id);
      final task = widget.resumeTask!;
      final actual = task.startsWith('actual:') ? task.substring(7) : null;
      final key = actual != null
          ? r.sheet.activeTaskFor(actual)
          : r.pendingTask(task)?.id;
      if (key != null && r.plan?.tasks.any((t) => t.id == key) == true) {
        expanded[r.plan!.stageOf(key).id] = true;
        _insertedTaskId = key;
        _inline = actual != null && r.byKey[actual]!.link.additive ? task : key;
        _scrollToTarget();
        return;
      }
    }
    if (widget.draftKey == null) {
      final route = FlowWorkspace(store, widget.project).route(id);
      final target = widget.showIssues
          ? route.plan?.tasks
                .where((t) => route.sheet.abnormal(t.id))
                .firstOrNull
          : route.next;
      if (target != null) {
        expanded[route.plan!.stageOf(target.id).id] = true;
        _insertedTaskId = target.id;
        if (widget.startEntry || widget.showIssues) _inline = target.id;
        _scrollToTarget();
      }
      if (widget.showIssues && target == null) tab = 2;
      if (target != null || !widget.startEntry) return;
    }
    if (widget.startEntry)
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final w = FlowWorkspace(store, widget.project);
        final route = w.route(id);
        if (!w.samples.any((s) => s.id == id)) return;
        final task = widget.resumeTask == null
            ? (widget.draftKey == null ? route.next : null)
            : widget.resumeNote
            ? route.taskById(widget.resumeTask!)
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
        if (widget.resumeNote && w.data.archived) return;
        if (widget.resumeNote && task != null) {
          _inline = task.id;
          _revealStep(route.plan!.stageOf(task.id), task);
        }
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
    final previous = task == null || note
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
                      : w.matchingTask(id, s.id, task, note: note) != null)))
            s,
      ],
      sampleId: id,
      stage: stage,
      task: task?.name ?? '',
      taskId: task?.id ?? '',
      hint: note ? '' : task?.summary ?? '',
      preset: repair || note ? const {} : task?.preset ?? const {},
      noteOnly: note,
      repair: repair,
      previous: previous,
    );
    if (result == null) return;
    // Inline changes to an existing execution can finish saving under the note dialog.
    final target = note && task != null ? FlowWorkspace(store, w.project) : w;
    if (target.data.archived) throw StateError('项目已归档，随记草稿保留在本机。');
    await target.append(id, result, task: task, repair: repair);
    clearFlowEntryDraft(store, result.first.id);
    if (!mounted) return;
    setState(() {
      if ((result.first.kind == 'note' && task == null) || repair)
        tab = 2;
      else {
        tab = 0;
      }
    });
    if (scrolling.hasClients && (tab != 0 || task == null)) scrolling.jumpTo(0);
  });

  Future<void> _order(FlowWorkspace w, [FlowStage? stage]) => _guard(() async {
    final r = w.route(id);
    final names = stage == null
        ? {for (final s in r.sheet.modules) s.id: s.name}
        : {for (final t in stage.tasks) t.id: t.name};
    if (names.length < 2)
      throw FormatException(stage == null ? '至少需要两个模块。' : '本模块至少需要两个步骤。');
    final order = await orderSheetItems(
      context,
      title: stage == null ? '调整模块顺序' : '调整步骤顺序 · ${stage.name}',
      names: names,
      modules: stage == null,
    );
    if (order == null || !mounted) return;
    await w.reorderSheet(id, order, moduleId: stage?.id);
    if (mounted)
      setState(() {
        tab = 0;
        if (stage != null) expanded[stage.id] = true;
      });
  });

  Future<void> _newModule(FlowWorkspace w) => _guard(() async {
    final stages = w.route(id).sheet.modules;
    var pos = stages.length;
    var name = '';
    FlowStage? library;
    late FlowStage inserted;
    final ok = await showProjectForm(
      context,
      title: '添加模块',
      submit: '确认添加',
      fields: (change) => [
        if (stages.isNotEmpty)
          DropdownButtonFormField<int>(
            initialValue: pos,
            isExpanded: true,
            decoration: const InputDecoration(labelText: '插入位置'),
            menuMaxHeight: 360,
            items: [
              const DropdownMenuItem(value: 0, child: Text('放在最前面')),
              for (final (i, s) in stages.indexed)
                DropdownMenuItem(
                  value: i + 1,
                  child: Text(
                    '在 ${i + 1} ${s.name} 后',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (v) {
              if (v != null) change(() => pos = v);
            },
          ),
        TextFormField(
          key: ValueKey(library?.id),
          initialValue: name,
          decoration: const InputDecoration(labelText: '模块名称'),
          onChanged: (v) => name = v.trim(),
        ),
        if (library != null)
          Text(library!.tasks.map((t) => t.name).join(' → '))
        else
          const Text('创建空模块后，展开模块添加步骤。'),
        Wrap(
          children: [
            OutlinedButton.icon(
              icon: const Icon(Icons.library_books_outlined),
              label: const Text('从库里选模块'),
              onPressed: () async {
                final items = await chooseLibraryItems(
                  context,
                  store,
                  FlowKind.module,
                  allowNew: false,
                );
                if (items == null || items.isEmpty || !mounted) return;
                final picked = store.libraryPlan(items.single).stages.single;
                change(() {
                  library = picked;
                  name = picked.name;
                });
              },
            ),
            if (library != null)
              TextButton(
                onPressed: () => change(() {
                  library = null;
                  name = '';
                }),
                child: const Text('改为空模块'),
              ),
          ],
        ),
      ],
      save: () async {
        inserted = FlowStage(name: name, tasks: library?.tasks ?? const []);
        await w.insertModule(id, pos, inserted);
      },
    );
    if (ok && mounted) {
      setState(() {
        tab = 0;
        expanded[inserted.id] = true;
        _focusModule = inserted.id;
      });
      _scrollToTarget();
    }
  });

  Future<void> _renameModule(FlowWorkspace w, FlowStage stage) async {
    var name = stage.name;
    await showProjectForm(
      context,
      title: '编辑模块',
      submit: '保存',
      fields: (_) => [
        TextFormField(
          initialValue: name,
          decoration: const InputDecoration(labelText: '模块名称'),
          onChanged: (v) => name = v.trim(),
        ),
      ],
      save: () async {
        if (stage.tasks.isEmpty)
          return w.editEmptyModule(id, stage.id, name: name);
        final plan = w.route(id).plan!;
        await w.customize(
          id,
          plan.withStages([
            for (final s in plan.stages)
              s.id == stage.id
                  ? FlowStage(id: s.id, name: name, tasks: s.tasks)
                  : s,
          ]),
        );
      },
    );
  }

  Future<void> _mark(FlowWorkspace w, FlowTask task, FlowEvent? event) async {
    var reason = event == null
        ? w.route(id).sheet.pendingReason(task.id)
        : event.link.extra['issueReason'] as String? ?? '';
    await showProjectForm(
      context,
      title: '标记异常 · ${task.name}',
      submit: '标记异常',
      fields: (_) => [
        TextFormField(
          initialValue: reason,
          autofocus: true,
          decoration: const InputDecoration(labelText: '异常原因'),
          onChanged: (v) => reason = v.trim(),
        ),
        const Text('只标记当前样品，后续步骤保持原样。'),
      ],
      save: () async {
        if (reason.isEmpty) throw const FormatException('请写明异常原因。');
        if (event == null) {
          await w.markPending(id, task.id, reason);
        } else {
          await w.flag(id, event, true, reason: reason);
        }
      },
    );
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
    if (added && mounted) {
      setState(() => _expandedRecipes.putIfAbsent(task.id, GlobalKey.new));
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
        PopupMenuItem(value: _PlanAction.edit, child: Text('编辑配方')),
        PopupMenuItem(value: _PlanAction.remove, child: Text('删除配方')),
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
          title: '删除配方「${recipe.label}」？',
          submit: '确认删除配方',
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
    final kind = task == null ? '模块' : '步骤';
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
        Text('这是「${stage.name}」中最后一步，空模块会一并移除。'),
        if (hasHistory) const Text('移除后不再计入进度。已有记录、附件和返工历史保留在时间线，导出时可选「完整履历」。'),
        if (blocksUndo) const Text('涉及最近一次返工。删除后将无法撤销该轮返工。'),
        const Text('只修改这片样品，其他样品、项目方案和 Flow 库保持原样。'),
      ],
      save: () => stage.tasks.isEmpty
          ? w.editEmptyModule(id, stage.id)
          : task != null && !hasHistory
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
    final r = w.route(id);
    final execution = r.current[task?.id];
    return PopupMenuButton<_PlanAction>(
      key: ValueKey(('sample-menu', task?.id ?? stage.id)),
      tooltip: '调整本片${task == null ? "模块" : "步骤"}：${task?.name ?? stage.name}',
      icon: const Icon(Icons.more_vert),
      padding: EdgeInsets.zero,
      onSelected: (value) => _guard(() async {
        switch (value) {
          case _PlanAction.edit:
            await _renameModule(w, stage);
          case _PlanAction.redo:
            await _redo(w, execution!);
          case _PlanAction.mark:
            await _mark(w, task!, execution);
          case _PlanAction.capture:
            await _capture(w, eventKey: execution!.key);
          case _PlanAction.remove:
            await _removePlanItem(w, stage, task);
          case _PlanAction.skip:
            if (task == null) return;
            if (r.state.skipped.containsKey(task.id)) {
              await w.setSkipped(id, task.id, null);
              return;
            }
            var reason = '';
            await showProjectForm(
              context,
              title: '跳过「${task.name}」？',
              submit: '确认跳过',
              fields: (_) => [
                const Text('仅标记本片，保留计划，可恢复为待做。'),
                TextField(
                  autofocus: true,
                  decoration: const InputDecoration(labelText: '跳过原因（选填）'),
                  onChanged: (v) => reason = v,
                ),
              ],
              save: () => w.setSkipped(id, task.id, reason),
            );
        }
      }),
      itemBuilder: (_) => [
        if (task == null)
          const PopupMenuItem(value: _PlanAction.edit, child: Text('编辑模块'))
        else ...[
          if (execution != null)
            const PopupMenuItem(value: _PlanAction.redo, child: Text('再做一次')),
          if (!r.state.skipped.containsKey(task.id))
            const PopupMenuItem(value: _PlanAction.mark, child: Text('标记异常')),
          if (execution == null && r.status == '进行中')
            PopupMenuItem(
              value: _PlanAction.skip,
              child: Text(
                r.state.skipped.containsKey(task.id) ? '恢复待做' : '跳过此步',
              ),
            ),
          if (execution != null)
            const PopupMenuItem(
              value: _PlanAction.capture,
              child: Text('存回 Flow 库'),
            ),
        ],
        PopupMenuItem(
          value: _PlanAction.remove,
          child: Text(
            task == null ? '删除模块' : '删除',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      ],
    );
  }

  Future<void> _addTask(
    FlowWorkspace w,
    FlowStage stage,
    int index, {
    FlowTask? selected,
    int? at,
    bool editing = false,
  }) async {
    final route = w.route(id);
    final plan = route.plan;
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
      title: editing ? '编辑步骤' : '添加步骤',
      submit: editing ? '保存到本片' : '确认添加',
      fields: (change) => [
        Text('$label · ${stage.name}'),
        if (editing) ...[
          Text('仅修改本片 $index.${position + 1} 的计划。原始记录、其他样品和 Flow 库保持不变。'),
          if (tasks.length > 1 && !route.locked.contains(draft.id))
            DropdownButtonFormField<int>(
              decoration: const InputDecoration(labelText: '在本模块的位置'),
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
              const DropdownMenuItem(value: 0, child: Text('放在模块最前面')),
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
                    ? '，位于模块末尾'
                    : '，「${tasks[position].name}」顺延为 $index.${position + 2}'),
            style: TextStyle(color: Theme.of(context).colorScheme.primary),
          ),
        ],
        TextFormField(
          key: ValueKey(draft.id),
          initialValue: name,
          autofocus: !editing && MediaQuery.sizeOf(context).width >= 620,
          decoration: const InputDecoration(
            labelText: '步骤名称',
            hintText: '例如 显微复检',
          ),
          onChanged: (v) => name = v.trim(),
        ),
        TextFormField(
          key: ValueKey(('hint', draft.id)),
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
        if (!editing)
          TextButton.icon(
            icon: const Icon(Icons.library_books_outlined),
            label: const Text('从库里选步骤'),
            onPressed: () async {
              final items = await chooseLibraryItems(
                context,
                store,
                FlowKind.step,
                allowNew: false,
              );
              if (!mounted || items == null || items.isEmpty) return;
              final chosen = store.libraryPlan(items.single).tasks.single;
              change(() {
                draft = chosen;
                name = chosen.name;
                hint = chosen.hint;
                note = chosen.note;
              });
            },
          ),
        if (editing) ...[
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
                if (draft.recipeName.isNotEmpty) '配方 · ${draft.recipeName}',
                for (final p in draft.preset.entries) '${p.key} ${p.value}',
                if (draft.recipeNote.isNotEmpty) draft.recipeNote,
              ].join(' · '),
            ),
          Wrap(
            children: [
              TextButton(
                onPressed: () => parameters(change),
                child: Text(draft.hasRecipe ? '调整计划参数' : '本片新建配方'),
              ),
              TextButton(
                onPressed: () => parameters(change, choose: true),
                child: Text(draft.hasRecipe ? '替换当前配方' : '选择配方'),
              ),
              if (draft.hasRecipe)
                TextButton(
                  onPressed: () => change(() => draft = draft.withRecipe(null)),
                  child: const Text('移除配方'),
                ),
            ],
          ),
        ],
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
        if (!editing) {
          await w.insertTask(id, stage.id, position, inserted);
          return;
        }
        await w.customize(
          id,
          FlowPlan(
            name: plan!.name,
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
      _focusModule = null;
    });
    _scrollToTarget();
  }

  Future<void> _redo(FlowWorkspace w, FlowEvent event, {FlowStage? stage}) =>
      _guard(() async {
        final route = w.route(id);
        final rows = route.affected(event);
        final sample = w.samples.firstWhere((s) => s.id == id);
        final choice = await _chooseRework(
          context,
          sample.label,
          route.sheet.modules,
          rows,
          stage,
          allowSupplement: _canAdd(w, event),
        );
        if (choice == null || !mounted) return;
        if (choice.keys.isEmpty) {
          await _supplement(w, event);
          return;
        }
        await w.rework(id, event, choice.reason, selectedKeys: choice.keys);
        if (mounted) {
          final updated = FlowWorkspace(store, widget.project).route(id);
          final tasks = choice.keys
              .map((key) => updated.state.links[key]?.task)
              .toSet();
          setState(() {
            tab = 0;
            expanded.clear();
            _inline = null;
            _visibleHistory.clear();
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
    final actions = <String, String>{
      if (!w.data.archived) ...{
        if (!s.inherited && s.instrument == null) 'edit': '更正记录',
        if (!s.inherited &&
            (s.sampleIds.length > 1 || s.sampleNotes.containsKey(id)))
          'sample-note': '编辑本片备注',
        'flag': r.issue(e) ? '标为已处理' : '标记异常',
        if (r.active.contains(e)) 'redo': '再做一次',
      },
      if (e.link.attemptGroup.isNotEmpty) 'compare': '历次对比',
      if (e.isProcess || e.link.repair) 'recipe': '另存为新配方',
      if (LabPlatform.current.desktop &&
          e.isProcess &&
          !e.link.additive &&
          !e.link.removed &&
          !r.historical(e) &&
          !r.issue(e))
        'step': '另存为新步骤',
      if (!w.data.archived && !s.inherited) 'delete': '移到回收站',
    };
    (String, String)? pin;
    String? image;
    final action = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Row(
          children: [
            Expanded(
              child: Text(e.link.additive ? '补做 · ${s.title}' : s.title),
            ),
            if (!w.data.archived && results.isNotEmpty)
              PopupMenuButton<(String, String)>(
                tooltip: '设置关键结果',
                icon: Icon(
                  results.any((m) => pins.contains((m.$1, m.$2)))
                      ? Icons.star
                      : Icons.star_outline,
                ),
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
              ),
            if (actions.isNotEmpty)
              PopupMenuButton<String>(
                tooltip: '记录操作',
                icon: const Icon(Icons.more_vert),
                onSelected: (key) => Navigator.pop(c, key),
                itemBuilder: (_) => [
                  for (final item in actions.entries)
                    PopupMenuItem(
                      value: item.key,
                      child: Text(
                        item.value,
                        style: item.key == 'delete'
                            ? TextStyle(color: Theme.of(c).colorScheme.error)
                            : null,
                      ),
                    ),
                ],
              ),
          ],
        ),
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
          () => latest.pinResult(id, key.$1, key.$2, !pins.contains(key)),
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
          await _guard(() => latest.captionPhoto(current, file, updated));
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
        final route = latest.route(id);
        final parent = route.byKey[current.link.parent];
        final task = parent == null ? null : route.taskById(parent.link.task);
        if (current.link.additive && task != null && !route.issue(current)) {
          await _guard(() => _mark(latest, task, current));
        } else {
          await _guard(() => latest.flag(id, current, !route.issue(current)));
        }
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

  Widget _row(
    FlowWorkspace w,
    FlowEvent e, {
    String number = '',
    bool timeline = false,
  }) {
    final r = w.route(id), s = e.step;
    final colors = Theme.of(context).colorScheme;
    final issue = r.issue(e);
    final historical = r.historical(e);
    final summary = _info(s, id, recipe: e.link.recipe);
    final gap = _interval(r, e);
    Widget description = Text(
      [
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
    return ListTile(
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
      trailing: const Icon(Icons.chevron_right, size: 18),
      onTap: () => _open(w, e),
    );
  }

  final _visibleHistory = <String>{};
  String? _focusModule;
  final _moduleKey = GlobalKey();
  void _scrollToTarget() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = _focusModule != null
          ? _moduleKey.currentContext
          : _insertedRow.currentContext;
      if (target != null)
        Scrollable.ensureVisible(
          target,
          alignment: .24,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        );
    });
  }

  void _toggleHistory(String key) {
    setState(() {
      if (!_visibleHistory.remove(key)) _visibleHistory.add(key);
    });
  }

  Widget _historyLine(
    FlowWorkspace w,
    FlowEvent e,
    String number,
    String label, {
    bool failed = false,
  }) {
    final colors = Theme.of(context).colorScheme;
    final reason = e.link.extra['issueReason'];
    return Material(
      color: colors.surfaceContainerLow,
      child: ListTile(
        dense: true,
        leading: Icon(
          failed ? Icons.cancel : Icons.history,
          color: failed ? colors.error : colors.outline,
          size: 20,
        ),
        title: Text(
          '$number　${e.step.title} · $label',
          style: TextStyle(
            color: failed ? colors.error : null,
            fontWeight: FontWeight.w600,
          ),
        ),
        subtitle: Text(
          [
            _when(e.step.time),
            if (reason is String && reason.isNotEmpty) reason,
            _info(e.step, id, recipe: e.link.recipe),
          ].where((s) => s.isNotEmpty).join(' · '),
        ),
        onTap: () => _open(w, e),
      ),
    );
  }

  Widget _past(FlowWorkspace w, FlowRound round, FlowPlan plan) {
    final r = w.route(id);
    final events = [
      for (final key in round.keys)
        if (r.byKey[key] case final e?) e,
    ];
    final colors = Theme.of(context).colorScheme;
    final open = _visibleHistory.contains(round.start);
    String number(FlowEvent e) {
      final i = plan.stages.indexWhere(
        (s) => s.tasks.any((t) => t.id == e.link.task),
      );
      if (i < 0) return '原记录';
      final stage = plan.stages[i];
      return '${r.sheet.modules.indexOf(stage) + 1}.${stage.tasks.indexWhere((t) => t.id == e.link.task) + 1}';
    }

    final start = r.byKey[round.start];
    final later = events.where((e) => e != start).toList();
    final no = r.rounds.indexOf(round) + 1;
    return Container(
      key: ValueKey(('old-round', round.start)),
      margin: const EdgeInsets.fromLTRB(10, 8, 10, 2),
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(width: 3, color: colors.error.withValues(alpha: .5)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (start != null) ...[
            _historyLine(
              w,
              start,
              number(start),
              '异常 · 第 $no 轮返工前${round.reason.isEmpty ? "" : " · ${round.reason}"}',
              failed: true,
            ),
            ..._supplements(w, start, number(start)),
          ],
          if (later.isNotEmpty)
            TextButton.icon(
              key: ValueKey(('fold-round', round.start)),
              style: TextButton.styleFrom(alignment: Alignment.centerLeft),
              onPressed: () => _toggleHistory(round.start),
              icon: Icon(open ? Icons.expand_less : Icons.expand_more),
              label: Text(
                '返工前已做 · ${later.map(number).join("、")}（${later.length} 步）',
              ),
            ),
          if (open)
            for (final e in later) ...[
              _historyLine(
                w,
                e,
                number(e),
                '第 $no 轮返工前',
                failed: r.issue(e) || e.link.extra['reportedIssue'] == true,
              ),
              ..._supplements(w, e, number(e)),
            ],
        ],
      ),
    );
  }

  Widget _confirmRecovery(FlowWorkspace w, String taskId) => TextButton.icon(
    onPressed: () => _guard(() => w.confirmRecovery(id, taskId)),
    icon: const Icon(Icons.verified_outlined),
    label: const Text('已复查，确认恢复正常'),
  );

  Widget _recorded(FlowWorkspace w, FlowEvent e, {Widget? noteButton}) {
    final s = e.step;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                e.link.additive ? '本次补做' : '实际记录',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              TextButton(
                key: ValueKey((
                  'step-record',
                  e.link.additive ? e.key : e.link.task,
                )),
                onPressed: () => _open(w, e),
                child: const Text('记录详情与附件'),
              ),
              ?noteButton,
            ],
          ),
        ),
        if (!w.data.archived &&
            !s.inherited &&
            s.sampleIds.length == 1 &&
            s.instrument == null &&
            s.reading == null)
          inlineRecordedEntry(w, id, e)
        else
          Padding(
            padding: const EdgeInsets.all(14),
            child: Text(
              [
                if (s.inherited) '分片前的记录只读',
                if (s.sampleIds.length > 1) '共同记录，请在详情中核对影响范围后更正。',
                _info(s, id, recipe: e.link.recipe),
              ].join('\n'),
            ),
          ),
      ],
    );
  }

  // Keep every addition with the execution it supplemented, including those
  // inside a collapsed earlier round. Never assign it a new plan number.
  List<Widget> _supplements(FlowWorkspace w, FlowEvent base, String number) {
    final r = w.route(id);
    final rows = r.sheet.supplements[base.key];
    if (rows == null) return const [];
    final history = r.historical(base);
    final task = base.link.task;
    final colors = Theme.of(context).colorScheme;
    final total = r
        .summaryFor(base)
        .totals
        .entries
        .map((f) => '${f.key} 累计 ${f.value}')
        .join(' · ');
    final result = <Widget>[];
    for (final (i, e) in rows.indexed) {
      final key = 'actual:${e.key}';
      final open = !history && _inline == key;
      final last = e == rows.last;
      final confirm = !history && last && r.sheet.canConfirm(task);
      final recovered = !history && last && r.sheet.recovered(task);
      final failed = r.issue(e);
      final color = failed
          ? colors.error
          : history
          ? colors.onSurfaceVariant
          : colors.primary;
      result.add(
        Container(
          key: ValueKey(('supplement-entry', e.key)),
          margin: const EdgeInsets.only(left: 22, right: 8, bottom: 3),
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(color: color.withValues(alpha: .42), width: 2),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ListTile(
                key: ValueKey(('supplement', e.key)),
                tileColor: color.withValues(alpha: .045),
                dense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                minLeadingWidth: 18,
                horizontalTitleGap: 8,
                leading: Icon(
                  failed
                      ? Icons.cancel
                      : history
                      ? Icons.history
                      : Icons.check_circle,
                  size: 18,
                  color: color,
                ),
                title: Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '$number　${e.step.title} · 第 ${i + 1} 次补做',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: color,
                      ),
                    ),
                    Text(
                      _when(e.step.time).substring(5),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (failed)
                      Text('异常', style: TextStyle(color: colors.error)),
                    if (confirm)
                      const Text(
                        '待复查',
                        style: TextStyle(color: Color(0xff96600b)),
                      ),
                    if (recovered)
                      Text('已恢复', style: TextStyle(color: colors.primary)),
                    if (e.step.inherited) Text(e.record.splitLabel(e.step)),
                  ],
                ),
                subtitle: Text(
                  [
                    if (failed && e.link.extra['issueReason'] is String)
                      e.link.extra['issueReason'] as String,
                    _info(e.step, id),
                    if (last) total,
                  ].where((s) => s.isNotEmpty).join(' · '),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: Icon(
                  history
                      ? Icons.chevron_right
                      : open
                      ? Icons.expand_less
                      : Icons.expand_more,
                  size: 18,
                ),
                onTap: () {
                  if (history) {
                    _open(w, e);
                  } else {
                    setState(() => _inline = open ? null : key);
                  }
                },
              ),
              if (open && confirm && !w.data.archived)
                _confirmRecovery(w, task),
              if (open) _recorded(w, e),
            ],
          ),
        ),
      );
    }
    return result;
  }

  Widget _taskRow(
    FlowWorkspace w,
    FlowStage stage,
    int index,
    int position,
    FlowTask task,
  ) {
    final r = w.route(id),
        sheet = r.sheet,
        colors = Theme.of(context).colorScheme;
    final key = task.id;
    final current = r.current[key];
    final attempts =
        sheet.attempts[key]?.where((e) => !e.link.additive).toList() ??
        const <FlowEvent>[];
    final hasSupplements =
        current != null && sheet.supplements.containsKey(current.key);
    final skipped = r.state.skipped[key];
    final failed =
        sheet.pendingReason(key).isNotEmpty ||
        (current != null && r.issue(current));
    final recovered = !hasSupplements && sheet.recovered(key);
    final confirm = !hasSupplements && sheet.canConfirm(key);
    final next = r.next?.id == key && r.status == '进行中';
    final lastRound = r.rounds
        .where((round) => round.keys.any((k) => r.state.links[k]?.task == key))
        .lastOrNull;
    final rework = lastRound != null;
    final isRoot = rework && r.state.links[lastRound.start]?.task == key;
    final retained = current == null ? null : sheet.retainedBefore(current);
    final anchor = retained == null ? null : r.byKey[retained.start];
    final open = _inline == key;
    final historyOpen = _visibleHistory.contains(key);
    final notes = sheet.notes[key] ?? const <FlowEvent>[];
    Widget addNote() => TextButton.icon(
      onPressed: () => _compose(w, task: task, note: true),
      icon: const Icon(Icons.note_add_outlined, size: 17),
      label: const Text('随记'),
    );
    final number = '$index.${position + 1}';
    final canWrite = !w.data.archived && skipped == null;
    final color = failed
        ? colors.error
        : skipped != null || current == null
        ? colors.outline
        : const Color(0xff007965);
    final icon = failed
        ? Icons.cancel
        : skipped != null
        ? Icons.skip_next_outlined
        : current == null
        ? Icons.radio_button_unchecked
        : Icons.check_circle;
    final reasons = [
      sheet.pendingReason(key),
      if (current != null && r.issue(current))
        if (current.link.extra['issueReason'] case final String reason) reason,
    ].where((s) => s.isNotEmpty).toSet();
    void toggle() => setState(() {
      _inline = open ? null : key;
    });
    Widget tag(String text, {Color? tint}) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: (tint ?? colors.primary).withValues(alpha: .11),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          color: tint ?? colors.primary,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
    return Column(
      key: key == _insertedTaskId
          ? _insertedRow
          : ValueKey(('sheet-step', key)),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: next
              ? colors.primaryContainer.withValues(alpha: .23)
              : colors.surface,
          child: Row(
            children: [
              Expanded(
                child: InkWell(
                  key: ValueKey(('record-task', key)),
                  onTap: toggle,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 14, 2, 14),
                    child: Row(
                      children: [
                        Icon(
                          icon,
                          color: color,
                          size: 21,
                          semanticLabel: failed
                              ? '异常'
                              : skipped != null
                              ? '已跳过'
                              : current == null
                              ? '待做'
                              : recovered
                              ? '已恢复'
                              : '已完成',
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Wrap(
                            spacing: 9,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                '$number　${task.name}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (rework && skipped == null)
                                tag(
                                  current == null
                                      ? (isRoot ? '待返工' : '待重做')
                                      : (isRoot ? '返工' : '已重做'),
                                ),
                              if (recovered) tag('已恢复'),
                              if (confirm)
                                tag('待复查', tint: const Color(0xff96600b)),
                              if (retained != null)
                                tag(
                                  '${anchor?.step.title ?? "上一步"}返工前完成',
                                  tint: const Color(0xff96600b),
                                ),
                              if (skipped != null)
                                Text(
                                  skipped.isEmpty ? '已跳过' : '已跳过 · $skipped',
                                ),
                              if (next) tag('下一步'),
                              if (notes.isNotEmpty) tag('${notes.length} 条随记'),
                              if (current != null)
                                if (r.fileCounts[(
                                      current.record.id,
                                      current.step.id,
                                    )]
                                    case final int count)
                                  tag('关联 $count 个文件'),
                              if (current != null)
                                Text(
                                  _when(current.step.time).substring(5),
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              if (current != null && current.step.inherited)
                                tag(current.record.splitLabel(current.step)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (attempts.length > 1)
                TextButton(
                  key: ValueKey(('attempts', key)),
                  onPressed: () => _toggleHistory(key),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    minimumSize: const Size(44, 36),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('${attempts.length} 次'),
                      Icon(
                        historyOpen ? Icons.expand_less : Icons.expand_more,
                        size: 16,
                      ),
                    ],
                  ),
                ),
              if (!w.data.archived) _sampleMenu(w, stage, index, task),
            ],
          ),
        ),
        if (open) ...[
          if (failed)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 6),
              child: Text(
                reasons.isEmpty ? '异常 · 待复查' : reasons.join(' · '),
                style: TextStyle(color: colors.error),
              ),
            ),
          if (canWrite && confirm) _confirmRecovery(w, key),
          if (skipped != null && !w.data.archived)
            Align(alignment: Alignment.centerLeft, child: addNote()),
          if (current == null && skipped == null) ...[
            if (canWrite)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (task.hasRecipe) Text('预设参数 · ${task.recipe!.label}'),
                    if (task.recipes.length == 1) _recipeMenu(w, task, 0),
                    if (task.recipes.length > 1)
                      TextButton(
                        key: ValueKey(('recipe-toggle', key)),
                        onPressed: () => setState(() {
                          if (_expandedRecipes.remove(key) == null)
                            _expandedRecipes[key] = GlobalKey();
                        }),
                        child: const Text('换配方 / 对比'),
                      ),
                    TextButton(
                      onPressed: () => _guard(() => _insertRecipe(w, task)),
                      child: Text(task.hasRecipe ? '添加配方' : '选择或添加配方'),
                    ),
                    TextButton(
                      onPressed: () => _guard(
                        () => _addTask(
                          w,
                          stage,
                          index,
                          selected: task,
                          at: position,
                          editing: true,
                        ),
                      ),
                      child: const Text('编辑步骤'),
                    ),
                    addNote(),
                  ],
                ),
              ),
            if (task.recipes.length > 1 && _expandedRecipes.containsKey(key))
              Padding(
                padding: const EdgeInsets.all(12),
                child: RecipeChoices(
                  task,
                  (v) => _guard(() => _setRecipe(w, v)),
                  compact: MediaQuery.sizeOf(context).width < 650,
                  menu: (i) => _recipeMenu(w, task, i),
                ),
              ),
            if (canWrite && r.status == '进行中')
              inlineFlowEntry(w, id, task, () {
                if (mounted) setState(() => _inline = null);
              })
            else
              Padding(
                padding: const EdgeInsets.all(14),
                child: Text(task.summary),
              ),
          ] else if (current != null)
            _recorded(
              w,
              current,
              noteButton: w.data.archived ? null : addNote(),
            ),
          for (final note in notes.reversed) _row(w, note),
        ],
        if (current != null) ..._supplements(w, current, number),
        if (historyOpen && attempts.length > 1)
          for (final (i, e) in attempts.indexed.toList().reversed)
            if (e != current || !open)
              _historyLine(
                w,
                e,
                number,
                '第 ${i + 1} 次 · ${r.historical(e)
                    ? "返工前"
                    : e == current
                    ? "当前"
                    : "原工艺"}',
                failed: r.issue(e) || e.link.extra['reportedIssue'] == true,
              ),
      ],
    );
  }

  Widget _stage(FlowWorkspace w, FlowStage stage, int index) {
    final r = w.route(id);
    final now = stage.tasks.contains(r.next);
    final open = expanded[stage.id] ?? (now || r.sheet.modules.length == 1);
    final count = stage.tasks.where((t) => r.handled(t.id)).length;
    final errors = stage.tasks.where((t) => r.sheet.abnormal(t.id)).length;
    final colors = Theme.of(context).colorScheme;
    return Card(
      key: _focusModule == stage.id
          ? _moduleKey
          : ValueKey(('sheet-module', stage.id)),
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 12),
      color: colors.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: now ? colors.primary : colors.outlineVariant),
        borderRadius: BorderRadius.circular(13),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            key: ValueKey(('module', stage.id)),
            dense: true,
            tileColor: now
                ? colors.primaryContainer.withValues(alpha: .45)
                : colors.surfaceContainerLow,
            contentPadding: const EdgeInsets.only(left: 14, right: 10),
            leading: Text(index.toString().padLeft(2, '0')),
            title: Text(
              stage.name,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: !open && errors > 0
                ? Text('$errors 处异常', style: TextStyle(color: colors.error))
                : null,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  stage.tasks.isEmpty
                      ? '暂无步骤'
                      : '$count / ${stage.tasks.length} 步',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (!w.data.archived) _sampleMenu(w, stage, index),
                Icon(open ? Icons.expand_less : Icons.expand_more, size: 18),
              ],
            ),
            onTap: () => setState(() => expanded[stage.id] = !open),
          ),
          if (open) ...[
            for (final (i, t) in stage.tasks.indexed) ...[
              const Divider(height: 1),
              for (final round in r.rounds.where(
                (v) =>
                    r.state.links[r.state.plannedKeys(v).firstOrNull]?.task ==
                    t.id,
              ))
                _past(w, round, r.plan!),
              _taskRow(w, stage, index, i, t),
            ],
            if (!w.data.archived) ...[
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    TextButton.icon(
                      key: ValueKey(('add-step', stage.id)),
                      onPressed: () => _guard(() => _addTask(w, stage, index)),
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('添加步骤'),
                    ),
                    if (stage.tasks.length > 1)
                      TextButton.icon(
                        key: ValueKey(('order-steps', stage.id)),
                        onPressed: () => _order(w, stage),
                        icon: const Icon(Icons.swap_vert, size: 18),
                        label: const Text('调整步骤顺序'),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _options(FlowWorkspace w) {
    final r = w.route(id);
    return PopupMenuButton<String>(
      tooltip: '更多',
      child: const Padding(
        padding: EdgeInsets.all(9),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [Text('更多'), Icon(Icons.expand_more, size: 17)],
        ),
      ),
      itemBuilder: (_) => [
        PopupMenuItem(value: 'time', child: Text(tab == 2 ? '按流程' : '按时间')),
        if (r.plan != null || r.active.isNotEmpty)
          const PopupMenuItem(value: 'save', child: Text('存回 Flow 库')),
        if (!w.data.archived) ...[
          if (r.rounds.isNotEmpty && r.status == '进行中')
            const PopupMenuItem(value: 'repair', child: Text('记录补救措施')),
          if (r.canUndo)
            const PopupMenuItem(value: 'undo', child: Text('撤销上次再做')),
        ],
      ],
      onSelected: (v) => _guard(() async {
        switch (v) {
          case 'time':
            setState(() {
              tab = tab == 2 ? 0 : 2;
              query = '';
              _inline = null;
            });
          case 'save':
            await _capture(w);
          case 'repair':
            await _compose(w, repair: true);
          case 'undo':
            await w.undo(id);
        }
      }),
    );
  }

  Widget _heading(FlowWorkspace w) {
    final modules = w.route(id).sheet.modules;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: [
          if (MediaQuery.sizeOf(context).width > 520)
            Text(
              tab == 2 ? '工艺记录 · 按时间' : '工艺记录',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (!w.data.archived && tab == 0) ...[
                TextButton.icon(
                  onPressed: () => _newModule(w),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('添加模块'),
                ),
                if (modules.length > 1)
                  TextButton(
                    onPressed: () => _order(w),
                    child: const Text('调整模块顺序'),
                  ),
              ],
              if (tab == 2)
                TextButton(
                  onPressed: () => setState(() => tab = 0),
                  child: const Text('按流程'),
                ),
              _options(w),
            ],
          ),
        ],
      ),
    );
  }

  Widget _cover(FlowWorkspace w, LabSample sample) {
    final r = w.route(id), modules = r.sheet.modules;
    final next = r.next;
    final m = modules.indexWhere((s) => s.tasks.contains(next));
    final colors = Theme.of(context).colorScheme;
    final compact = MediaQuery.sizeOf(context).width < 580;
    final image = store.sampleCover(id);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: colors.primaryContainer.withValues(alpha: .32),
        borderRadius: BorderRadius.circular(14),
      ),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: compact ? 84 : 180,
              height: compact ? 102 : 112,
              child: SampleCover(
                image: image,
                position: w.samples.indexOf(sample),
              ),
            ),
            Expanded(
              child: Padding(
                padding: EdgeInsets.all(compact ? 10 : 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  spacing: 5,
                  children: [
                    Wrap(
                      spacing: 12,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          sample.label,
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.bold),
                        ),
                        Text(
                          '共 ${modules.length} 个模块 · 已完成 ${r.stageCount} 个',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                    if (m >= 0)
                      Text(
                        '当前第 ${m + 1} 个模块 · ${modules[m].name}',
                        style: TextStyle(
                          color: colors.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    if (r.plan != null)
                      LinearProgressIndicator(
                        value: r.handledCount / r.plan!.tasks.length,
                        borderRadius: BorderRadius.circular(6),
                      ),
                    Text(
                      [
                        if (r.plan != null)
                          r.state.skipped.isEmpty
                              ? '已做 ${r.doneCount} / ${r.plan!.tasks.length} 步'
                              : r.progressLabel,
                        if (next != null && m >= 0 && r.status == '进行中')
                          '下一步　${m + 1}.${modules[m].tasks.indexOf(next) + 1} ${next.name}'
                        else if (r.status != '进行中')
                          r.status
                        else if (r.plan == null)
                          '从添加模块开始'
                        else
                          '已处理完',
                      ].join('　'),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (r.state.split case final split?)
                      Text(
                        '分片来源 · ${split.project} / ${split.label}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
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
          !r.sheet.notes.containsKey(e.link.noteTaskId) &&
          !e.link.removed &&
          e.link.parent.isEmpty &&
          !r.historical(e) &&
          !r.attachedFiles.contains(e.key),
    );
    return [
      for (final (i, stage) in r.sheet.modules.indexed) _stage(w, stage, i + 1),
      if (tab == 0 && free.isNotEmpty) ...[
        if (plan != null)
          Text('方案外记录', style: Theme.of(context).textTheme.titleMedium),
        for (final e in free) _row(w, e),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) =>
      quickSearchScope(context, store, _content(), editing: _inline != null);

  Widget _content() => ListenableBuilder(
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

      final mobile = MediaQuery.sizeOf(context).width < 620;
      final profile = SampleProfile(
        sample,
        w.records.where((v) => v.participants.any((s) => s.id == id)).toList(),
        widget.project,
      );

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
              child: SingleChildScrollView(
                controller: scrolling,
                padding: EdgeInsets.all(mobile ? 12 : 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _cover(w, sample),
                    _heading(w),
                    ..._body(w),
                    const SizedBox(height: 54),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
