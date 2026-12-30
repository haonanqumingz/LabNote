import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'actions.dart' show openTemplates;
import 'flow.dart';
import 'flow_catalog.dart';
import 'flow_suggestions.dart';
import 'lab_platform.dart';
import 'model.dart';
import 'project_form.dart';
import 'template_usage.dart';

Widget _itemTitle(FlowItem item, [TextStyle? style]) {
  if (!LabPlatform.current.desktop || item.lifecycle == TemplateState.active)
    return Text(item.name, style: style);
  final golden = item.lifecycle == TemplateState.golden;
  return Wrap(
    spacing: 8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Text(
        item.name,
        style: golden
            ? style
            : (style ?? const TextStyle()).copyWith(color: Colors.grey),
      ),
      Text(
        golden ? '★ 稳定基线' : '已废弃',
        style: TextStyle(
          fontSize: 12,
          color: golden ? const Color(0xff997100) : Colors.grey,
        ),
      ),
    ],
  );
}

String _summary(LabStore store, FlowItem i) => [
  if (i.lifecycleNote.isNotEmpty) i.lifecycleNote,
  i.category,
  i.equipment,
  i.hint,
  for (final p in i.params) '${p.name} ${p.value} ${p.unit}'.trim(),
  if (i.children.isNotEmpty)
    i.children
        .map((id) => store.libraryItem(id)?.name ?? '引用已删除')
        .join(i.kind == FlowKind.step ? ' / ' : ' → '),
  i.note,
].where((s) => s.isNotEmpty).join(' · ');

Future<FlowItem?> editLibraryItem(
  BuildContext context,
  LabStore store,
  FlowKind kind, {
  FlowItem? previous,
  FlowItem? seed,
  bool localOnly = false,
}) => Navigator.push<FlowItem>(
  context,
  MaterialPageRoute(
    builder: (_) => _Editor(store, kind, previous, seed, localOnly),
  ),
);

Future<List<FlowItem>?> chooseLibraryItems(
  BuildContext context,
  LabStore store,
  FlowKind kind, {
  bool multiple = false,
  bool sampleOnly = false,
  bool allowNew = true,
}) async {
  final chosen = <FlowItem>[];
  var hideDeprecated = false;
  var query = '';
  return showDialog<List<FlowItem>>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (ctx, change) {
        final all = store.library(kind);
        final list = all
            .where(
              (i) => !hideDeprecated || i.lifecycle != TemplateState.deprecated,
            )
            .where(
              (i) => '${i.name} ${_summary(store, i)}'.toLowerCase().contains(
                query,
              ),
            )
            .toList();
        return AlertDialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 18,
          ),
          title: Text('选择 ${kind.label}'),
          content: SizedBox(
            width: 460,
            height: MediaQuery.sizeOf(ctx).height * .48,
            child: Column(
              children: [
                if (LabPlatform.current.desktop &&
                    all.any((i) => i.lifecycle == TemplateState.deprecated))
                  CheckboxListTile(
                    value: hideDeprecated,
                    title: const Text('隐藏已废弃'),
                    dense: true,
                    onChanged: (v) => change(() => hideDeprecated = v == true),
                  ),
                TextField(
                  decoration: InputDecoration(
                    isDense: true,
                    prefixIcon: const Icon(Icons.search),
                    hintText: '搜索${kind.description}',
                  ),
                  onChanged: (v) =>
                      change(() => query = v.toLowerCase().trim()),
                ),
                Expanded(
                  child: list.isEmpty
                      ? Center(
                          child: Text(allowNew ? '暂无匹配条目，可直接新建' : '暂无匹配条目'),
                        )
                      : ListView.builder(
                          itemCount: list.length,
                          itemBuilder: (_, n) {
                            final i = list[n], selected = chosen.contains(i);
                            return ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: _itemTitle(i),
                              subtitle: Text(
                                _summary(store, i),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              leading: multiple
                                  ? Icon(
                                      selected
                                          ? Icons.check_box
                                          : Icons.check_box_outline_blank,
                                    )
                                  : null,
                              selected: selected,
                              onTap: () {
                                if (!multiple) {
                                  Navigator.pop(c, [i]);
                                  return;
                                }
                                change(() {
                                  if (selected) {
                                    chosen.remove(i);
                                  } else {
                                    chosen.add(i);
                                  }
                                });
                              },
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('取消'),
            ),
            if (allowNew && sampleOnly)
              TextButton(
                // A local creation is distinct from cancelling the chooser.
                onPressed: () => Navigator.pop(c, <FlowItem>[]),
                child: Text('本片新建 ${kind.label}'),
              )
            else if (allowNew)
              TextButton(
                onPressed: () async {
                  final item = await editLibraryItem(ctx, store, kind);
                  if (item != null && c.mounted)
                    Navigator.pop(c, [...chosen, item]);
                },
                child: Text('新建 ${kind.label}'),
              ),
            if (multiple)
              FilledButton(
                onPressed: chosen.isEmpty
                    ? null
                    : () => Navigator.pop(c, chosen),
                child: Text('添加 (${chosen.length})'),
              ),
          ],
        );
      },
    ),
  );
}

class FlowLibraryPage extends StatelessWidget {
  const FlowLibraryPage(this.store, {super.key});
  final LabStore store;
  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 4,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('Flow 库'),
        actions: [
          TextButton.icon(
            onPressed: () => openTemplates(context, store),
            icon: const Icon(Icons.history, size: 18),
            label: const Text('单步工艺模板'),
          ),
        ],
        bottom: TabBar(
          labelPadding: const EdgeInsets.symmetric(horizontal: 4),
          tabs: [for (final k in FlowKind.values) Tab(text: k.label)],
        ),
      ),
      body: SafeArea(
        child: TabBarView(
          children: [
            for (final k in FlowKind.values) _Items(store, k, key: ValueKey(k)),
          ],
        ),
      ),
    ),
  );
}

class _Items extends StatefulWidget {
  const _Items(this.store, this.kind, {super.key});
  final LabStore store;
  final FlowKind kind;
  @override
  State<_Items> createState() => _ItemsState();
}

class _ItemsState extends State<_Items> {
  String query = '';
  String? equipment, category;
  bool hideDeprecated = false;
  LabStore get store => widget.store;
  FlowKind get kind => widget.kind;
  Future<void> _remove(FlowItem item) async {
    await showProjectForm(
      context,
      title: '删除「${item.name}」？',
      submit: '删除',
      fields: (_) => [const Text('已导入样品的方案和工艺记录会保留。')],
      save: () async => store.removeLibraryItem(item),
    );
  }

  Future<void> _preset() async {
    final module = kind == FlowKind.module;
    final options = module
        ? [
            for (final s in stageTemplates())
              FlowPlan(name: s.name, stages: [s]),
          ]
        : deviceTemplates();
    final p = await showDialog<FlowPlan>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('导入内置模板'),
        children: [
          for (final plan in options)
            ListTile(
              title: Text(plan.name),
              subtitle: Text(
                module
                    ? plan.tasks.map((t) => t.name).join(' → ')
                    : plan.stages.map((s) => s.name).join(' → '),
              ),
              onTap: () => Navigator.pop(c, plan),
            ),
        ],
      ),
    );
    if (p == null || !mounted) return;
    try {
      final saved = store.importPreset(p, moduleOnly: module);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已导入 ${saved.name} · ${p.tasks.length} 步')),
      );
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(projectError(e))));
    }
  }

  Widget filter(
    String title,
    Iterable<String> values,
    String? selected,
    ValueChanged<String?> changed,
  ) {
    final options = values.where((v) => v.isNotEmpty).toSet().toList()..sort();
    return DropdownButton<String>(
      isExpanded: true,
      value: options.contains(selected) ? selected : null,
      hint: Text('全部$title'),
      items: [
        DropdownMenuItem(value: null, child: Text('全部$title')),
        for (final v in options)
          DropdownMenuItem(
            value: v,
            child: Text(v, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: changed,
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      final all = store.library(kind);
      final byEquipment =
          equipment != null && all.any((i) => i.equipment == equipment);
      final byCategory =
          category != null && all.any((i) => i.category == category);
      final visible = all
          .where(
            (i) => !hideDeprecated || i.lifecycle != TemplateState.deprecated,
          )
          .where(
            (i) =>
                (!byEquipment || i.equipment == equipment) &&
                (!byCategory || i.category == category) &&
                '${i.name} ${_summary(store, i)}'.toLowerCase().contains(query),
          )
          .toList();
      final theme = Theme.of(context);
      return Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1050),
          child: ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: visible.length + 1,
            itemBuilder: (context, index) {
              if (index == 0)
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${kind.description} · ${all.length}',
                            style: theme.textTheme.titleMedium,
                          ),
                        ),
                        FilledButton.icon(
                          onPressed: () =>
                              editLibraryItem(context, store, kind),
                          icon: const Icon(Icons.add, size: 18),
                          label: Text('新建 ${kind.label}'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(switch (kind) {
                      FlowKind.flow => '按顺序组合模块，导入后各片样品可独立调整。',
                      FlowKind.module => '用步骤组成可重复使用的工艺模块。',
                      FlowKind.step => '给步骤选择一个或多个配方，第一个为默认配方。',
                      FlowKind.recipe => '按设备、类别查找工艺参数。修改只影响之后的导入。',
                    }, style: theme.textTheme.bodySmall),
                    if (kind == FlowKind.flow || kind == FlowKind.module)
                      TextButton.icon(
                        onPressed: _preset,
                        icon: const Icon(Icons.download_outlined),
                        label: const Text('导入内置模板'),
                      ),
                    const SizedBox(height: 8),
                    TextField(
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search),
                        hintText: '搜索${kind.description}、参数或备注',
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                      onChanged: (v) =>
                          setState(() => query = v.trim().toLowerCase()),
                    ),
                    if (LabPlatform.current.desktop &&
                        all.any((i) => i.lifecycle == TemplateState.deprecated))
                      FilterChip(
                        label: const Text('隐藏已废弃'),
                        selected: hideDeprecated,
                        onSelected: (v) => setState(() => hideDeprecated = v),
                      ),
                    if (kind == FlowKind.recipe)
                      Row(
                        spacing: 16,
                        children: [
                          Expanded(
                            child: filter(
                              '设备',
                              all.map((i) => i.equipment),
                              equipment,
                              (v) => setState(() => equipment = v),
                            ),
                          ),
                          Expanded(
                            child: filter(
                              '类别',
                              all.map((i) => i.category),
                              category,
                              (v) => setState(() => category = v),
                            ),
                          ),
                        ],
                      ),
                    const SizedBox(height: 12),
                    if (visible.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 48),
                        child: Center(
                          child: Text(
                            all.isEmpty
                                ? '还没有${kind.description}，点右上角新建'
                                : '没有匹配的条目',
                          ),
                        ),
                      ),
                  ],
                );
              final i = visible[index - 1];
              return Card(
                color: theme.colorScheme.surface,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: theme.colorScheme.outlineVariant),
                ),
                child: ListTile(
                  leading: CircleAvatar(
                    radius: 18,
                    backgroundColor: theme.colorScheme.primary.withValues(
                      alpha: .09,
                    ),
                    child: Icon(
                      switch (kind) {
                        FlowKind.flow => Icons.account_tree_outlined,
                        FlowKind.module => Icons.layers_outlined,
                        FlowKind.step => Icons.checklist_outlined,
                        FlowKind.recipe => Icons.tune,
                      },
                      size: 18,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 6,
                  ),
                  title: _itemTitle(i, theme.textTheme.titleMedium),
                  subtitle: Text(
                    _summary(store, i),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () =>
                      editLibraryItem(context, store, kind, previous: i),
                  trailing: PopupMenuButton<String>(
                    tooltip: '管理 ${i.name}',
                    onSelected: (v) {
                      if (v == 'usage') {
                        showTemplateUsage(context, store, i);
                      } else if (v == 'delete') {
                        _remove(i);
                      } else {
                        editLibraryItem(
                          context,
                          store,
                          kind,
                          previous: v == 'edit' ? i : null,
                          seed: v == 'copy' ? store.libraryCopySeed(i) : null,
                        );
                      }
                    },
                    itemBuilder: (_) => [
                      if (LabPlatform.current.desktop ||
                          LabPlatform.current == LabPlatform.android)
                        const PopupMenuItem(
                          value: 'usage',
                          child: Text('使用过的样品'),
                        ),
                      const PopupMenuItem(value: 'edit', child: Text('编辑')),
                      const PopupMenuItem(value: 'copy', child: Text('复制为新条目')),
                      const PopupMenuItem(value: 'delete', child: Text('删除')),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      );
    },
  );
}

class _Editor extends StatefulWidget {
  const _Editor(
    this.store,
    this.kind,
    this.previous,
    this.seed,
    this.localOnly,
  );
  final bool localOnly;
  final LabStore store;
  final FlowKind kind;
  final FlowItem? previous, seed;
  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  late final suggestions = FlowSuggestions(widget.store);
  FlowKind get kind => widget.kind;
  FlowItem? get base => widget.previous ?? widget.seed;
  late TemplateState lifecycle =
      widget.previous?.lifecycle ?? TemplateState.active;
  late String lifecycleNote = widget.previous?.lifecycleNote ?? '';
  late String name = base?.name ?? '',
      note = base?.note ?? '',
      equipment = base?.equipment ?? '',
      category = base?.category ?? '';
  late final params = [
    for (final p in base?.params ?? <FlowParam>[]) _Param(p),
  ];
  late final parts = [
    for (final id in base?.children ?? <String>[]) (key: UniqueKey(), id: id),
  ];
  bool createStep = false;
  bool inlineRecipe = false;
  final generated = <String, FlowItem>{};

  Future<void> _chooseRecipes() async {
    final items = await chooseLibraryItems(
      context,
      widget.store,
      FlowKind.recipe,
      multiple: true,
      allowNew: false,
    );
    if (!mounted || items == null) return;
    _change(() {
      final steps = [
        ...widget.store.library(FlowKind.step),
        ...generated.values,
      ];
      for (final recipe in items) {
        var step = steps
            .where(
              (s) =>
                  s.children.length == 1 &&
                  s.defaultRecipeId == recipe.id &&
                  s.name == recipe.name,
            )
            .firstOrNull;
        if (step == null) {
          var title = recipe.name;
          for (var n = 2; steps.any((s) => s.name == title); n++) {
            title = '${recipe.name}（$n）';
          }
          step = FlowItem(
            kind: FlowKind.step,
            name: title,
            children: [recipe.id],
          );
          steps.add(step);
          generated[step.id] = step;
        }
        parts.add((key: UniqueKey(), id: step.id));
      }
    });
  }

  void _newParameter([int? after]) {
    final row = _Param(const FlowParam(''));
    _change(
      () => params.insert(after == null ? params.length : after + 1, row),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = row.key.currentContext;
      if (c == null) return;
      final inputs = FocusScope.of(c).traversalDescendants;
      final first = inputs
          .where(
            (node) =>
                node.context?.findAncestorWidgetOfExactType<Row>()?.key ==
                row.key,
          )
          .firstOrNull;
      first?.requestFocus();
      Scrollable.ensureVisible(c);
    });
  }

  final _nameKey = GlobalKey();
  bool _showIssues = false;
  String? get _nameIssue {
    if (name.trim().isEmpty) return '请填写${kind.description}名称';
    if (widget.localOnly ||
        !LabPlatform.current.desktop ||
        name.trim() == widget.previous?.name)
      return null;
    return widget.store.libraryNameError(kind, name);
  }

  List<FlowParam> get _rows => [for (final p in params) p.value];
  String? error;
  bool changed = false;
  void _change(VoidCallback fn) => setState(() {
    changed = true;
    error = null;
    fn();
  });
  void _save() {
    FocusScope.of(context).unfocus();
    final rows = kind == FlowKind.step && !inlineRecipe
        ? const <FlowParam>[]
        : _rows;
    final issues = FlowParam.nameErrors(rows, ignoreBlank: true);
    final invalidName = _nameIssue != null;
    if (invalidName || issues.isNotEmpty) {
      setState(() {
        _showIssues = true;
        error = null;
      });
      revealFieldError(invalidName ? _nameKey : params[issues.keys.first].key);
      return;
    }
    try {
      final additions = <FlowItem>[
        for (final e in generated.values)
          if (parts.any((p) => p.id == e.id)) e,
      ];
      final values = rows.where((p) => !p.isBlank);
      final recipe = inlineRecipe
          ? FlowItem(
              kind: FlowKind.recipe,
              name: name,
              equipment: equipment.trim(),
              category: category.trim(),
              params: values,
            )
          : null;
      if (recipe != null) additions.add(recipe);
      final item = FlowItem(
        id: widget.previous?.id,
        lifecycle: lifecycle,
        lifecycleNote: lifecycleNote.trim(),
        kind: kind,
        name: name,
        note: note.trim(),
        hint: base?.hint ?? '',
        category: kind == FlowKind.recipe ? category.trim() : '',
        equipment: kind == FlowKind.recipe ? equipment.trim() : '',
        params: kind == FlowKind.recipe ? values : const [],
        children: [if (recipe != null) recipe.id, ...parts.map((p) => p.id)],
      );
      if (createStep)
        additions.add(
          FlowItem(kind: FlowKind.step, name: item.name, children: [item.id]),
        );
      final saved = widget.localOnly
          ? item
          : widget.store.saveLibraryItem(
              item,
              previous: widget.previous,
              created: additions,
            );
      Navigator.pop(context, saved);
    } catch (e) {
      setState(() => error = projectError(e));
    }
  }

  Future<void> _add(bool create) async {
    final child = kind.child!;
    final list = <FlowItem>[];
    if (create) {
      final i = await editLibraryItem(context, widget.store, child);
      if (i != null) list.add(i);
    } else {
      list.addAll(
        await chooseLibraryItems(
              context,
              widget.store,
              child,
              multiple: true,
            ) ??
            [],
      );
    }
    if (!mounted || list.isEmpty) return;
    _change(() {
      for (final i in list) {
        if (child == FlowKind.recipe && parts.any((p) => p.id == i.id))
          continue;
        parts.add((key: UniqueKey(), id: i.id));
      }
    });
  }

  Widget field(
    String label,
    String initial,
    ValueChanged<String> update, {
    int lines = 1,
    SuggestionKind? suggest,
    String? issue,
  }) {
    final decoration = InputDecoration(
      labelText: label,
      errorText: issue,
      errorMaxLines: 8,
      isDense: true,
      border: const OutlineInputBorder(),
    );
    void onChanged(String v) {
      changed = true;
      update(v);
      if (_showIssues || error != null) setState(() => error = null);
    }

    if (LabPlatform.current.desktop && suggest != null) {
      return suggestedField(
        suggestions: suggestions,
        kind: suggest,
        decoration: decoration,
        initial: initial,
        onChanged: onChanged,
      );
    }
    return TextFormField(
      initialValue: initial,
      maxLines: lines,
      decoration: decoration,
      onChanged: onChanged,
    );
  }

  @override
  Widget build(BuildContext context) {
    final child = kind.child;
    final issues = _showIssues
        ? FlowParam.nameErrors(_rows, ignoreBlank: true)
        : const <int, String>{};
    final message = error == null
        ? null
        : Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): _save,
        const SingleActivator(LogicalKeyboardKey.enter, control: true): _save,
      },
      child: PopScope<FlowItem>(
        canPop: !changed,
        onPopInvokedWithResult: (didPop, _) async {
          if (didPop || !changed) return;
          final discard = await showDialog<bool>(
            context: context,
            builder: (c) => AlertDialog(
              title: const Text('放弃未保存的修改？'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(c),
                  child: const Text('继续编辑'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(c, true),
                  child: const Text('放弃'),
                ),
              ],
            ),
          );
          if (discard == true && context.mounted) Navigator.pop(context);
        },
        child: Scaffold(
          bottomNavigationBar: LabPlatform.current.desktop && message != null
              ? Padding(
                  padding: const EdgeInsets.all(12),
                  child: Semantics(liveRegion: true, child: message),
                )
              : null,
          appBar: AppBar(
            title: Text(
              widget.localOnly
                  ? '调整计划参数'
                  : '${widget.previous == null ? "新建" : "编辑"} ${kind.label}',
            ),
            actions: [TextButton(onPressed: _save, child: const Text('保存'))],
          ),
          body: SafeArea(
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 780),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    spacing: 14,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (widget.localOnly) const Text('只改当前方案，库内配方与已有记录保持原样。'),
                      KeyedSubtree(
                        key: _nameKey,
                        child: field(
                          '${kind.description}名称',
                          name,
                          (v) => name = v,
                          issue: _showIssues ? _nameIssue : null,
                        ),
                      ),
                      if (LabPlatform.current.desktop &&
                          !widget.localOnly &&
                          (kind == FlowKind.recipe || kind == FlowKind.flow))
                        Wrap(
                          spacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            for (final state in TemplateState.values)
                              ChoiceChip(
                                label: Text(state.label),
                                selected: lifecycle == state,
                                onSelected: (_) =>
                                    _change(() => lifecycle = state),
                              ),
                            if (widget.previous != null)
                              TextButton.icon(
                                icon: const Icon(Icons.manage_search),
                                onPressed: () => showTemplateUsage(
                                  context,
                                  widget.store,
                                  widget.previous!,
                                ),
                                label: const Text('使用过的样品'),
                              ),
                          ],
                        ),
                      if (LabPlatform.current.desktop &&
                          !widget.localOnly &&
                          (lifecycle != TemplateState.active ||
                              lifecycleNote.isNotEmpty))
                        field(
                          '状态说明（选填）',
                          lifecycleNote,
                          (v) => lifecycleNote = v,
                        ),
                      if (base?.hint.isNotEmpty == true) Text(base!.hint),
                      if (kind == FlowKind.recipe &&
                          widget.previous == null &&
                          !widget.localOnly)
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('同时创建同名步骤'),
                          value: createStep,
                          onChanged: (v) =>
                              _change(() => createStep = v == true),
                        ),
                      if (kind == FlowKind.step)
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('直接填写参数'),
                          subtitle: const Text('保存时生成同名配方，作为这个步骤的默认配方'),
                          value: inlineRecipe,
                          onChanged: (v) => _change(() {
                            inlineRecipe = v == true;
                            if (inlineRecipe && params.isEmpty)
                              params.add(_Param(const FlowParam('')));
                          }),
                        ),
                      if (child == null || inlineRecipe) ...[
                        field(
                          '设备',
                          equipment,
                          (v) => equipment = v,
                          suggest: SuggestionKind.equipment,
                        ),
                        if (!widget.localOnly)
                          field('工艺类别', category, (v) => category = v),
                        for (final (i, p) in params.indexed)
                          CallbackShortcuts(
                            key: ValueKey(p),
                            bindings: {
                              const SingleActivator(
                                LogicalKeyboardKey.enter,
                              ): () =>
                                  _newParameter(i),
                            },
                            child: Row(
                              key: p.key,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              spacing: 6,
                              children: [
                                Expanded(
                                  flex: 4,
                                  child: field(
                                    '参数名',
                                    p.name,
                                    (v) => p.name = v,
                                    issue: issues[i],
                                    suggest: SuggestionKind.parameter,
                                  ),
                                ),
                                Expanded(
                                  flex: 3,
                                  child: field('数值', p.text, (v) => p.text = v),
                                ),
                                Expanded(
                                  flex: 3,
                                  child: field(
                                    '单位',
                                    p.unit,
                                    (v) => p.unit = v,
                                    suggest: SuggestionKind.unit,
                                  ),
                                ),
                                IconButton(
                                  tooltip: '移除参数',
                                  onPressed: () =>
                                      _change(() => params.remove(p)),
                                  icon: const Icon(Icons.remove_circle_outline),
                                ),
                              ],
                            ),
                          ),
                        OutlinedButton.icon(
                          onPressed: () => _newParameter(),
                          icon: const Icon(Icons.add),
                          label: const Text('添加参数'),
                        ),
                        if (widget.localOnly)
                          field('工艺类别', category, (v) => category = v),
                      ],
                      if (child != null) ...[
                        if (kind == FlowKind.module)
                          OutlinedButton.icon(
                            onPressed: _chooseRecipes,
                            icon: const Icon(Icons.add),
                            label: const Text('直接选配方'),
                          ),
                        Text(
                          kind == FlowKind.step
                              ? '候选配方 · 第一项为默认，可不选'
                              : '拖动手柄调整顺序，允许重复添加',
                        ),
                        ReorderableListView.builder(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          buildDefaultDragHandles: false,
                          itemCount: parts.length,
                          onReorderItem: (a, b) => _change(() {
                            parts.insert(b, parts.removeAt(a));
                          }),
                          itemBuilder: (_, i) {
                            final part = parts[i],
                                entry =
                                    generated[part.id] ??
                                    widget.store.libraryItem(part.id);
                            return ListTile(
                              key: part.key,
                              contentPadding: EdgeInsets.zero,
                              leading: ReorderableDragStartListener(
                                index: i,
                                child: const Padding(
                                  padding: EdgeInsets.all(8),
                                  child: Icon(Icons.drag_handle),
                                ),
                              ),
                              title: Text(
                                '${i == 0 && kind == FlowKind.step ? "默认" : i + 1}　${entry?.name ?? "引用已删除"}',
                              ),
                              subtitle: entry == null
                                  ? null
                                  : Text(
                                      _summary(widget.store, entry),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                              trailing: IconButton(
                                tooltip: '移除引用',
                                onPressed: () =>
                                    _change(() => parts.removeAt(i)),
                                icon: const Icon(Icons.close),
                              ),
                            );
                          },
                        ),
                        Wrap(
                          spacing: 8,
                          children: [
                            OutlinedButton(
                              onPressed: () => _add(false),
                              child: Text('选择 ${child.label}'),
                            ),
                            TextButton.icon(
                              onPressed: () => _add(true),
                              icon: const Icon(Icons.add),
                              label: Text('新建 ${child.label}'),
                            ),
                          ],
                        ),
                      ],
                      field('备注', note, (v) => note = v, lines: 3),
                      if (!LabPlatform.current.desktop && message != null)
                        message,
                      FilledButton(
                        onPressed: _save,
                        child: Text(
                          widget.localOnly ? '应用到步骤' : '保存 ${kind.label}',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Param {
  final key = GlobalKey();
  String name, text, unit;
  _Param(FlowParam p) : name = p.name, text = p.value, unit = p.unit;
  FlowParam get value => FlowParam(name.trim(), text.trim(), unit.trim());
}
