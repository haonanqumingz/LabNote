import 'package:flutter/material.dart';

import 'flow.dart';
import 'flow_catalog.dart';
import 'flow_library_page.dart';
import 'lab_platform.dart';
import 'model.dart';
import 'sample_process.dart' show differingValues;

class RecipeChoices extends StatelessWidget {
  const RecipeChoices(
    this.task,
    this.onSelect, {
    this.menu,
    this.compact = false,
    super.key,
  });
  final FlowTask task;
  final ValueChanged<FlowTask> onSelect;
  final Widget Function(int)? menu;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (LabPlatform.current.desktop) {
      // AlertDialog queries intrinsic dimensions, which LayoutBuilder cannot provide.
      if (compact) return _rows(context, compact: true);
      return LayoutBuilder(
        builder: (context, constraints) =>
            _rows(context, compact: constraints.maxWidth < 650),
      );
    }
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          task.recipes.length > 1 ? '本步配方 · 单选' : '本步配方',
          style: Theme.of(context).textTheme.labelMedium,
        ),
        for (final (i, choice) in task.recipes.indexed)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: ChoiceChip(
                  key: ValueKey(('recipe-choice', task.id, i)),
                  label: Text(
                    task.recipes.where((r) => r.label == choice.label).length >
                            1
                        ? '${i + 1} · ${choice.label}'
                        : choice.label,
                    overflow: TextOverflow.ellipsis,
                  ),
                  tooltip: choice.description.isEmpty
                      ? choice.label
                      : choice.description,
                  selected: i == task.recipeIndex,
                  onSelected: (selected) {
                    if (selected) onSelect(task.selectRecipe(i));
                  },
                ),
              ),
              if (menu != null) menu!(i),
            ],
          ),
      ],
    );
  }

  Widget _rows(BuildContext context, {required bool compact}) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final notes = task.recipes.any((r) => r.note.isNotEmpty);
    final differentEquipment = task.recipes.any(
      (r) => r.equipment != task.recipes.first.equipment,
    );
    final labels = {
      for (final r in task.recipes)
        for (final p in r.params) p.name,
    };
    final differences = differingValues(
      task.recipes.map((r) => {for (final p in r.params) p.label: p.value}),
    );
    Widget cell(String value, bool changed) {
      if (!changed) return Text(value);
      return Semantics(
        label: '配方差异',
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xffffecab),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
            child: Text(
              value,
              style: const TextStyle(
                color: Color(0xff5c4008),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      );
    }

    Widget columns(Widget name, Widget equipment, Widget params, Widget note) =>
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(flex: 5, child: name),
            const SizedBox(width: 16),
            Expanded(flex: 4, child: equipment),
            const SizedBox(width: 16),
            Expanded(flex: 7, child: params),
            if (notes) ...[
              const SizedBox(width: 16),
              Expanded(flex: 5, child: note),
            ],
          ],
        );
    Widget row(int i, TaskRecipe r) {
      final selected = i == task.recipeIndex;
      final equipment = r.equipment.isEmpty ? '—' : r.equipment;
      final missing = labels.difference(r.params.map((p) => p.name).toSet());
      final title = Text(
        r.label,
        style: theme.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w600,
          color: selected ? colors.primary : colors.onSurface,
        ),
      );
      final params = Wrap(
        spacing: 15,
        runSpacing: 4,
        children: [
          for (final p in r.params)
            cell(
              '${p.name}  ${p.value.isEmpty ? "—" : p.value}${p.unit.isEmpty ? "" : " ${p.unit}"}',
              differences.contains(p.label),
            ),
          for (final name in missing) cell('$name  未设置', true),
          if (labels.isEmpty) const Text('未设置参数'),
        ],
      );
      return Material(
        color: selected
            ? colors.primary.withValues(alpha: .075)
            : colors.surface,
        child: Semantics(
          selected: selected,
          inMutuallyExclusiveGroup: true,
          child: InkWell(
            key: ValueKey(('recipe-choice', task.id, i)),
            onTap: () {
              if (!selected) onSelect(task.selectRecipe(i));
            },
            child: Row(
              children: [
                SizedBox(
                  width: 44,
                  child: Icon(
                    selected
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                    size: 19,
                    color: selected ? colors.primary : colors.outline,
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: compact
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 4,
                            children: [
                              title,
                              if (r.equipment.isNotEmpty || differentEquipment)
                                cell('设备 · $equipment', differentEquipment),
                              params,
                              if (r.note.isNotEmpty) Text('备注 · ${r.note}'),
                            ],
                          )
                        : columns(
                            title,
                            cell(equipment, differentEquipment),
                            params,
                            Text(r.note.isEmpty ? '—' : r.note),
                          ),
                  ),
                ),
                if (menu != null)
                  SizedBox(width: 48, child: menu!(i))
                else
                  const SizedBox(width: 12),
              ],
            ),
          ),
        ),
      );
    }

    return Material(
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: DefaultTextStyle.merge(
        style: theme.textTheme.bodyMedium,
        child: Column(
          children: [
            if (!compact)
              Padding(
                padding: EdgeInsets.fromLTRB(44, 9, menu == null ? 12 : 48, 9),
                child: DefaultTextStyle.merge(
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                  child: columns(
                    const Text('配方名称'),
                    const Text('设备'),
                    const Text('工艺参数'),
                    const Text('备注'),
                  ),
                ),
              ),
            for (final (i, recipe) in task.recipes.indexed) ...[
              if (i > 0 || !compact) const Divider(height: 1),
              row(i, recipe),
            ],
          ],
        ),
      ),
    );
  }
}

Future<FlowPlan?> editFlowPlan(
  BuildContext context,
  LabStore store, {
  FlowPlan? initial,
  Set<String> locked = const {},
  String? selectedTask,
  ({String label, int number})? moduleContext,
}) => Navigator.of(context).push<FlowPlan>(
  MaterialPageRoute(
    builder: (_) =>
        _FlowEditor(store, initial, locked, selectedTask, moduleContext),
  ),
);

Future<FlowTask?> editTaskRecipe(
  BuildContext context,
  LabStore store,
  FlowTask task, {
  bool choose = false,
}) async {
  if (choose) {
    final item = (await chooseLibraryItems(
      context,
      store,
      FlowKind.recipe,
      allowNew: false,
    ))?.single;
    return item == null ? null : task.withRecipe(item, source: item.id);
  }
  final item = await editLibraryItem(
    context,
    store,
    FlowKind.recipe,
    localOnly: true,
    seed: FlowItem(
      kind: FlowKind.recipe,
      name: task.recipeName.isNotEmpty
          ? task.recipeName
          : task.name.trim().isEmpty
          ? '本片参数'
          : task.name,
      params: task.params,
      equipment: task.equipment,
      note: task.recipeNote,
      category: task.recipe?.category ?? '',
    ),
  );
  return item == null
      ? null
      : task.withRecipe(item, source: task.sourceRecipeId);
}

// Empty fields are allowed while editing. A copied stage and its tasks get
// fresh identities when saved, even if they have exactly the same names.
class _Task {
  final String? id;
  String name, hint;
  FlowTask? original;
  _Task({this.id, this.name = '', this.hint = '', this.original});
}

class _Stage {
  final String? id;
  String name;
  final List<_Task> tasks;
  final header = GlobalKey();
  _Stage({this.id, required this.name, required this.tasks});

  factory _Stage.from(FlowStage stage, {bool reuse = false}) => _Stage(
    id: reuse ? null : stage.id,
    name: stage.name,
    tasks: [
      for (final t in stage.tasks)
        _Task(id: reuse ? null : t.id, name: t.name, hint: t.hint, original: t),
    ],
  );

  FlowStage build({String? templateName}) => FlowStage(
    id: templateName == null ? id : null,
    name: templateName ?? name.trim(),
    tasks: [
      for (final t in tasks)
        FlowTask(
          id: templateName == null ? t.id : null,
          name: t.name.trim(),
          hint: t.hint.trim(),
          note: t.original?.note ?? '',
          recipes: t.original?.recipes,
          recipeIndex: t.original?.recipeIndex ?? 0,
          sourceStepId: t.original?.sourceStepId,
          sourceModuleId: t.original?.sourceModuleId,
          sourceFlowId: t.original?.sourceFlowId,
        ),
    ],
  );

  bool get valid =>
      name.trim().isNotEmpty &&
      tasks.isNotEmpty &&
      tasks.every((t) => t.name.trim().isNotEmpty);
}

class _FlowEditor extends StatefulWidget {
  final LabStore store;
  final FlowPlan? initial;
  final Set<String> locked;
  final String? selectedTask;
  final ({String label, int number})? moduleContext;
  const _FlowEditor(
    this.store,
    this.initial,
    this.locked,
    this.selectedTask,
    this.moduleContext,
  );

  @override
  State<_FlowEditor> createState() => _FlowEditorState();
}

class _FlowEditorState extends State<_FlowEditor> {
  late final _name = TextEditingController(text: widget.initial?.name);
  late final _stages = [
    for (final s in widget.initial?.stages ?? const <FlowStage>[])
      _Stage.from(s),
  ];
  late _Stage? _open =
      _stages.where((s) => !s.tasks.every(_done)).firstOrNull ??
      _stages.firstOrNull;
  final _selectedKey = GlobalKey();
  @override
  void initState() {
    super.initState();
    if (widget.selectedTask == null) return;
    _open =
        _stages
            .where((s) => s.tasks.any((t) => t.id == widget.selectedTask))
            .firstOrNull ??
        _open;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final selected = _selectedKey.currentContext;
      if (selected != null) Scrollable.ensureVisible(selected, alignment: .25);
    });
  }

  bool _changed = false;
  bool _savingTemplate = false;

  bool _done(_Task t) => widget.locked.contains(t.id);
  bool _fixed(_Stage s) => s.tasks.any(_done);

  Future<void> _parameters(_Task task, {bool choose = false}) async {
    final edited = await editTaskRecipe(
      context,
      widget.store,
      task.original ?? FlowTask(id: task.id, name: task.name),
      choose: choose,
    );
    if (edited != null && mounted) _update(() => task.original = edited);
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _update(VoidCallback action) => setState(() {
    action();
    _changed = true;
  });

  void _reveal(_Stage stage) {
    _open = stage;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final header = stage.header.currentContext;
      if (header != null) Scrollable.ensureVisible(header);
    });
  }

  void _insert(List<_Stage> added, {int? index, String? title}) => _update(() {
    _stages.insertAll(index ?? _stages.length, added);
    if (_name.text.trim().isEmpty && title != null) _name.text = title;
    _reveal(added.first);
  });

  void _copy(_Stage s) {
    final copy = _Stage(
      name: '${s.name.trim()}（副本）',
      tasks: [
        for (final t in s.tasks)
          _Task(name: t.name, hint: t.hint, original: t.original),
      ],
    );
    final index = _stages.indexOf(s) + 1;
    _insert([copy], index: _stages.skip(index).any(_fixed) ? null : index);
  }

  void _notice(String message) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));

  Future<void> _cancel() async {
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('放弃未保存的修改？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('继续编辑'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('放弃修改'),
          ),
        ],
      ),
    );
    if (discard == true && mounted) Navigator.pop(context);
  }

  void _save() {
    if (_name.text.trim().isEmpty) {
      _notice('请填写方案名称');
      return;
    }
    if (_stages.isEmpty) {
      _notice('请先添加工艺阶段');
      return;
    }
    for (final stage in _stages) {
      if (!stage.valid) {
        setState(() => _reveal(stage));
        _notice('请填写阶段名称和各步骤名称');
        return;
      }
    }
    try {
      Navigator.pop(
        context,
        FlowPlan(
          name: _name.text.trim(),
          sourceFlowId: widget.initial?.sourceFlowId,
          stages: [for (final s in _stages) s.build()],
        )..validate(),
      );
    } on FormatException catch (error) {
      _notice(error.message);
    }
  }

  Future<void> _saveTemplate(_Stage stage) async {
    if (!stage.valid) {
      _notice('请填写阶段名称和各步骤名称');
      return;
    }
    String name = stage.name.trim();
    final chosen = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('存为阶段模板'),
        content: TextFormField(
          initialValue: name,
          decoration: const InputDecoration(labelText: '模板名称'),
          onChanged: (v) => name = v.trim(),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, name),
            child: const Text('保存模板'),
          ),
        ],
      ),
    );
    if (!mounted || chosen == null) return;
    if (chosen.isEmpty ||
        widget.store.flowTemplates.any((s) => s.name == chosen)) {
      _notice(chosen.isEmpty ? '请填写模板名称' : '已有同名阶段模板，请换个名字保存');
      return;
    }
    setState(() => _savingTemplate = true);
    try {
      await widget.store.saveFlowTemplate(stage.build(templateName: chosen));
      if (mounted) _notice('已保存「$chosen」，可从模板添加到其他方案');
    } catch (error) {
      if (mounted) _notice('模板保存失败，$error');
    } finally {
      if (mounted) setState(() => _savingTemplate = false);
    }
  }

  Future<void> _templates() async {
    final devices = deviceTemplates();
    final own = widget.store.flowTemplates;
    final stages = [...own, ...stageTemplates()];
    final empty = _stages.isEmpty;
    final picked = await Navigator.push<FlowPlan>(
      context,
      MaterialPageRoute(
        builder: (ctx) {
          final stageList = ListView(
            children: [
              for (final stage in stages)
                ListTile(
                  title: Text(
                    '${stage.name} · ${stage.tasks.length} 步${own.contains(stage) ? " · 我的模板" : ""}',
                  ),
                  subtitle: Text(stage.tasks.map((t) => t.name).join(' → ')),
                  trailing: const Icon(Icons.add),
                  onTap: () => Navigator.pop(
                    ctx,
                    FlowPlan(name: '${stage.name}方案', stages: [stage]),
                  ),
                ),
            ],
          );
          if (!empty)
            return Scaffold(
              appBar: AppBar(title: const Text('添加工艺阶段')),
              body: SafeArea(child: stageList),
            );
          return DefaultTabController(
            length: 2,
            child: Scaffold(
              appBar: AppBar(
                title: const Text('工艺模板库'),
                bottom: TabBar(
                  tabs: [
                    Tab(text: '器件方案 · ${devices.length}'),
                    Tab(text: '工艺阶段 · ${stages.length}'),
                  ],
                ),
              ),
              body: SafeArea(
                child: TabBarView(
                  children: [
                    ListView(
                      children: [
                        for (final plan in devices)
                          ListTile(
                            title: Text(plan.name),
                            subtitle: Text(
                              plan.stages.map((s) => s.name).join(' → '),
                            ),
                            trailing: const Icon(Icons.add),
                            onTap: () => Navigator.pop(ctx, plan),
                          ),
                      ],
                    ),
                    stageList,
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    if (picked == null || !mounted) return;
    _insert([
      for (final s in picked.stages) _Stage.from(s, reuse: true),
    ], title: picked.name);
  }

  @override
  Widget build(BuildContext context) {
    final count = _stages.fold(0, (n, s) => n + s.tasks.length);
    final local = widget.moduleContext != null;
    return PopScope<FlowPlan>(
      canPop: !_changed,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _cancel();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            local
                ? '本片 Module'
                : widget.initial == null
                ? '设计器件流程'
                : '编辑方案',
          ),
          actions: [
            TextButton(
              onPressed: _savingTemplate ? null : _save,
              child: Text(local ? '保存到本片' : '保存方案'),
            ),
          ],
        ),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 900),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (local) ...[
                      Text(
                        widget.moduleContext!.label,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const Text('只改这片样品的计划，保留原始记录。'),
                    ] else ...[
                      TextFormField(
                        controller: _name,
                        decoration: const InputDecoration(
                          labelText: '方案名称',
                          hintText: '如底栅薄膜晶体管',
                        ),
                        onChanged: (_) {
                          if (!_changed) _update(() {});
                        },
                      ),
                      const SizedBox(height: 12),
                      Text(
                        '${_stages.length} 个阶段 · $count 个小步骤',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ],
                    if (widget.locked.isNotEmpty)
                      const Text('可改名称和计划参数，原始记录保留。移除已执行的计划项请用样品工艺履历的三点菜单。'),
                    if (!local)
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          OutlinedButton.icon(
                            onPressed: _templates,
                            icon: const Icon(Icons.layers_outlined),
                            label: const Text('从模板添加'),
                          ),
                          TextButton.icon(
                            onPressed: () => _insert([
                              _Stage(name: '', tasks: [_Task()]),
                            ]),
                            icon: const Icon(Icons.add),
                            label: const Text('自定义阶段'),
                          ),
                        ],
                      ),
                    if (_stages.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 18),
                        child: Text('选择整套器件方案，也可以用工艺阶段自由组合。'),
                      ),
                    for (final (i, stage) in _stages.indexed)
                      _stageCard(i, stage),
                    if (!local && _stages.length > 1)
                      OutlinedButton.icon(
                        onPressed: _templates,
                        icon: const Icon(Icons.add),
                        label: const Text('添加工艺阶段'),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _tools<T>(
    String label,
    List<T> items,
    int index,
    bool Function(T) locked,
  ) {
    final item = items[index];
    if (locked(item))
      return const Row(
        mainAxisSize: MainAxisSize.min,
        children: [Icon(Icons.check_circle_outline, size: 16), Text(' 已执行')],
      );
    void move(int to) => _update(() {
      items.insert(to, items.removeAt(index));
      if (item is _Stage) _reveal(item);
    });
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: '$label上移',
          onPressed: index == 0 || locked(items[index - 1])
              ? null
              : () => move(index - 1),
          icon: const Icon(Icons.arrow_upward),
        ),
        IconButton(
          tooltip: '$label下移',
          onPressed: index == items.length - 1 || locked(items[index + 1])
              ? null
              : () => move(index + 1),
          icon: const Icon(Icons.arrow_downward),
        ),
        IconButton(
          tooltip: '删除$label',
          onPressed: item is _Task && items.length == 1
              ? null
              : () => _update(() {
                  items.removeAt(index);
                  if (_open == item) _open = null;
                }),
          icon: const Icon(Icons.close),
        ),
      ],
    );
  }

  Widget _stageCard(int i, _Stage stage) {
    final number = widget.moduleContext?.number ?? i + 1;
    final expanded = _open == stage;
    final name = stage.name.trim().isEmpty ? '未命名阶段' : stage.name;
    return Card(
      key: ObjectKey(stage),
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            key: stage.header,
            title: Text(
              '$number　$name',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            subtitle: Text('${stage.tasks.length} 步'),
            trailing: Icon(expanded ? Icons.expand_less : Icons.expand_more),
            onTap: () => setState(() => _open = expanded ? null : stage),
          ),
          if (expanded)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _fields(
                    TextFormField(
                      initialValue: stage.name,
                      decoration: const InputDecoration(
                        labelText: '阶段名称',
                        hintText: '如栅极光刻',
                      ),
                      onChanged: (v) => _update(() => stage.name = v),
                    ),
                    widget.moduleContext != null
                        ? null
                        : Align(
                            alignment: Alignment.centerRight,
                            child: _tools('阶段', _stages, i, _fixed),
                          ),
                  ),
                  for (final (j, t) in stage.tasks.indexed)
                    Column(
                      key: t.id != null && t.id == widget.selectedTask
                          ? _selectedKey
                          : ObjectKey(t),
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Divider(height: 24),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              '$number.${j + 1}',
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                            _tools('步骤', stage.tasks, j, _done),
                          ],
                        ),
                        const SizedBox(height: 6),
                        _fields(
                          TextFormField(
                            initialValue: t.name,
                            decoration: const InputDecoration(
                              labelText: '步骤名称',
                            ),
                            onChanged: (v) => _update(() => t.name = v),
                          ),
                          TextFormField(
                            initialValue: t.hint,
                            decoration: const InputDecoration(
                              labelText: '记录字段或计划参数',
                            ),
                            maxLines: null,
                            onChanged: (v) => _update(() => t.hint = v),
                          ),
                        ),
                        if ((t.original?.recipes.length ?? 0) > 1)
                          RecipeChoices(
                            t.original!,
                            (task) => _update(() => t.original = task),
                          ),
                        if (t.original?.summary.isNotEmpty == true &&
                            (!LabPlatform.current.desktop ||
                                t.original!.recipes.length <= 1))
                          Text(t.original!.summary)
                        else if (t.original?.note.isNotEmpty == true)
                          Text(t.original!.note),
                        Wrap(
                          children: [
                            TextButton.icon(
                              onPressed: () => _parameters(t),
                              icon: const Icon(Icons.tune, size: 17),
                              label: const Text('调整计划参数'),
                            ),
                            TextButton(
                              onPressed: () => _parameters(t, choose: true),
                              child: Text(
                                t.original?.hasRecipe == true
                                    ? '替换当前 Recipe'
                                    : '选择 Recipe',
                              ),
                            ),
                            if (t.original?.hasRecipe == true)
                              TextButton(
                                onPressed: () => _update(
                                  () =>
                                      t.original = t.original!.withRecipe(null),
                                ),
                                child: const Text('移除 Recipe'),
                              ),
                          ],
                        ),
                      ],
                    ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 4,
                    children: [
                      TextButton.icon(
                        onPressed: () =>
                            _update(() => stage.tasks.add(_Task())),
                        icon: const Icon(Icons.add),
                        label: const Text('添加小步骤'),
                      ),
                      if (widget.moduleContext == null)
                        TextButton(
                          onPressed: () => _copy(stage),
                          child: const Text('复制阶段'),
                        ),
                      if (widget.moduleContext == null)
                        TextButton(
                          onPressed: _savingTemplate
                              ? null
                              : () => _saveTemplate(stage),
                          child: const Text('存为阶段模板'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _fields(Widget first, Widget? second) => LayoutBuilder(
    builder: (_, size) {
      if (second == null) return first;
      if (size.maxWidth < 500) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [first, const SizedBox(height: 10), second],
        );
      }
      return Row(
        children: [
          Expanded(child: first),
          const SizedBox(width: 12),
          Expanded(child: second),
        ],
      );
    },
  );
}
