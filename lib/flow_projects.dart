import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart' show ImagePicker, ImageSource;

import 'quick_search.dart' show quickSearchScope;
import 'flow.dart';
import 'flow_detail.dart';
import 'flow_editor.dart';
import 'flow_library_page.dart';
import 'harmony_media.dart';
import 'lab_platform.dart';
import 'management_menu.dart';
import 'media.dart' show sampleCoverPng;
import 'sample_cover.dart';
import 'model.dart';
import 'project_form.dart';
import 'sample_lineage.dart';
import 'sample_process_view.dart';
import 'update_dialog.dart';

enum ProjectView { project, catalog, comparison, templates }

const _statuses = ['进行中', '外发中', '暂停', '完成', '报废'];

typedef _Member = ({FlowWorkspace workspace, LabSample sample});

// Group visible cards by identity, even if a parent is filtered out or moved.
List<({String? heading, List<_Member> samples})> _sampleRows(
  LabStore store,
  List<FlowWorkspace> workspaces,
  List<_Member> visible,
  int columns,
  bool byMother,
) {
  final rows = <({String? heading, List<_Member> samples})>[];
  void cards(List<_Member> samples) {
    for (var i = 0; i < samples.length; i += columns) {
      rows.add((
        heading: null,
        samples: samples.skip(i).take(columns).toList(),
      ));
    }
  }

  if (!byMother) {
    cards(visible);
    return rows;
  }
  final catalog = {for (final s in store.sampleCatalog) s.id: s};
  final splits = {
    for (final workspace in workspaces)
      for (final entry in workspace.data.routes.entries)
        if (entry.value.split case final split?) entry.key: split,
  };
  final parents = {
    for (final s in catalog.values)
      if ((s.parentId ?? splits[s.id]?.parentId) case final parent?)
        s.id: parent,
  };
  final mothers = parents.values.toSet();
  final labels = {
    for (final split in splits.values) split.parentId: split.label,
  };
  final groups = <String?, List<_Member>>{};
  for (final s in visible) {
    var root = s.sample.id;
    final visited = <String>{};
    while (parents.containsKey(root) && visited.add(root)) {
      root = parents[root]!;
    }
    (groups[mothers.contains(root) ? root : null] ??= []).add(s);
  }
  for (final group in groups.entries) {
    final root = group.key;
    final label = root == null
        ? '独立样品'
        : '母片 · ${catalog[root]?.label ?? labels[root] ?? "来源未找到"}';
    rows.add((
      heading: '$label  ·  ${group.value.length} 片',
      samples: const <_Member>[],
    ));
    cards(group.value);
  }
  return rows;
}

String _projectName(String name) => name.isEmpty ? '未分组' : name;
String _metadata(LabSample s) => [
  if (s.material.isNotEmpty) s.material,
  if (s.batch.isNotEmpty) '批次 ${s.batch}',
  if (s.location.isNotEmpty) '位置 · ${s.location}',
].join(' · ');
String _counts(FlowPlan p) => '${p.stages.length} 个模块 · ${p.tasks.length} 步';
Future<String?> createProject(BuildContext context, LabStore store) async {
  var name = '', goal = '';
  var color = 0;
  final created = await showProjectForm(
    context,
    title: '新建项目',
    submit: '创建项目',
    fields: (change) => [
      TextField(
        autofocus: true,
        decoration: const InputDecoration(
          labelText: '项目名称',
          hintText: '例如 混合沟道 GAA',
        ),
        onChanged: (v) => name = v.trim(),
      ),
      TextField(
        decoration: const InputDecoration(labelText: '研究目的（选填）'),
        minLines: 2,
        maxLines: 5,
        onChanged: (v) => goal = v.trim(),
      ),
      projectColors(color, (v) => change(() => color = v)),
    ],
    save: () async {
      if (name.isEmpty) throw const FormatException('请填写项目名称。');
      if (store.records
          .map((r) => r.project)
          .any((p) => p.trim().toLowerCase() == name.toLowerCase())) {
        throw const FormatException('已有同名项目，请在顶部切换项目或换个名称。');
      }
      await FlowWorkspace(store, name).create(goal, color: color);
    },
  );
  return created ? name : null;
}

/// A project scopes its samples, plans and progress. A sample can have a different
/// route in another project, even when both records refer to the same wafer.
class FlowProjects extends StatefulWidget {
  const FlowProjects({
    super.key,
    required this.store,
    this.initialProject,
    this.onOpenBook,
    this.embedded = false,
    this.view = ProjectView.project,
    this.onProjectChanged,
  });

  final LabStore store;
  final String? initialProject;
  final ValueChanged<LabRecord>? onOpenBook;
  final bool embedded;
  final ProjectView view;
  final ValueChanged<String>? onProjectChanged;

  @override
  State<FlowProjects> createState() => _FlowProjectsState();
}

class _FlowProjectsState extends State<FlowProjects> {
  bool get _catalog => widget.view == ProjectView.catalog;
  late String? _project = _catalog ? null : widget.initialProject;
  final _expanded = <(String, String)>{};
  Set<String> get _expandedIds => _expanded.map((key) => key.$2).toSet();
  bool _listMode = false;
  String get _defaultFilter =>
      !_catalog && LabPlatform.current.desktop ? '活跃' : '全部';
  late String _cardStatus = _defaultFilter;
  String? _location;
  bool _byMother = false;
  final _search = TextEditingController();

  LabStore get store => widget.store;
  Set<String> get _projects => {
    ...store.activeProjects,
    if (_project != null && store.archivedProjects.contains(_project))
      _project!,
  };

  @override
  void initState() {
    super.initState();
    if (!_catalog && !_projects.contains(_project))
      _project = _projects.firstOrNull;
    if (widget.view == ProjectView.comparison &&
        (_project == null || FlowWorkspace(store, _project!).samples.isEmpty)) {
      _project =
          _projects
              .where((p) => FlowWorkspace(store, p).samples.isNotEmpty)
              .firstOrNull ??
          _project;
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _select(String? project) {
    if (!_catalog && project != null) widget.onProjectChanged?.call(project);
    setState(() {
      _project = project;
      _cardStatus = _defaultFilter;
      _location = null;
      _byMother = false;
      _expanded.clear();
      _search.clear();
    });
  }

  void _open(String project, LabSample sample) {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) =>
            FlowDetail(store: store, project: project, sampleId: sample.id),
      ),
    );
  }

  Future<void> _save(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(projectError(e))));
    }
  }

  Future<void> _create() async {
    final name = await createProject(context, store);
    if (mounted && name != null) _select(name);
  }

  Future<void> _add(FlowWorkspace workspace, {FlowPlan? plan}) async {
    var names = '', material = '', batch = '', location = '';
    String? parent;
    final libraryPlans = [
      for (final entry in store.library(FlowKind.flow))
        if (store.canImport(entry)) store.libraryPlan(entry),
    ];
    final plans = [...libraryPlans, ...workspace.plans];
    final added = await showProjectForm(
      context,
      title: '添加样品',
      submit: '确认添加',
      fields: (change) => [
        TextField(
          autofocus: true,
          minLines: 2,
          maxLines: 5,
          decoration: const InputDecoration(
            labelText: '样品编号',
            hintText: 'S01、S02、S03',
            helperText: '多个编号用逗号、顿号或换行分隔',
          ),
          onChanged: (v) => names = v,
        ),
        Row(
          children: [
            Expanded(
              child: TextField(
                decoration: const InputDecoration(labelText: '材料（选填）'),
                onChanged: (v) => material = v.trim(),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                decoration: const InputDecoration(labelText: '批次（选填）'),
                onChanged: (v) => batch = v.trim(),
              ),
            ),
          ],
        ),
        if (LabPlatform.current.desktop ||
            LabPlatform.current == LabPlatform.android)
          TextField(
            decoration: const InputDecoration(
              labelText: '存放位置（选填）',
              hintText: '例如 2 号氮气柜 A3',
            ),
            onChanged: (v) => location = v.trim(),
          ),
        DropdownButtonFormField<FlowPlan>(
          decoration: const InputDecoration(labelText: '流程（选填）'),
          isExpanded: true,
          initialValue: plan,
          hint: const Text('暂不设置，直接记录'),
          items: [
            const DropdownMenuItem(child: Text('暂不设置，直接记录')),
            for (final p in plans)
              DropdownMenuItem(
                value: p,
                child: Text(
                  libraryPlans.contains(p)
                      ? 'Flow 库 · ${p.name}'
                      : '本项目 · ${p.name}',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (v) => change(() => plan = v),
        ),
        if (plan case final p?)
          Text('${_counts(p)}\n${p.stages.map((s) => s.name).join(' → ')}'),
        if (workspace.samples.isNotEmpty)
          DropdownButtonFormField<String>(
            decoration: const InputDecoration(labelText: '来源母片（选填）'),
            isExpanded: true,
            hint: const Text('独立样品'),
            items: [
              const DropdownMenuItem(child: Text('独立样品')),
              for (final s in workspace.samples)
                DropdownMenuItem(
                  value: s.id,
                  child: Text(
                    _identity(workspace, s),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (v) => parent = v,
          ),
      ],
      save: () async {
        final labels = names
            .split(RegExp(r'[,，、;；\n\r]+'))
            .map((n) => n.trim())
            .where((n) => n.isNotEmpty);
        final existing = {
          for (final s in workspace.samples) s.label.toLowerCase(),
        };
        final samples = <LabSample>[];
        for (final label in labels) {
          if (!existing.add(label.toLowerCase())) {
            throw FormatException('编号 $label 重复，请检查本批和项目中已有的样品。');
          }
          samples.add(
            LabSample(
              label: label,
              material: material,
              batch: batch,
              location: location,
              parentId: parent,
            ),
          );
        }
        if (samples.isEmpty) throw const FormatException('请至少填写一个样品编号。');
        await workspace.addSamples(samples, plan: plan);
      },
    );
    if (mounted && added)
      setState(() {
        _cardStatus = _defaultFilter;
        _location = null;
        _search.clear();
      });
  }

  String _identity(FlowWorkspace w, LabSample s) {
    if (!w.samples.any((a) => a.label == s.label && a.id != s.id))
      return s.label;
    final meta = _metadata(s);
    return '${s.label} · ${meta.isEmpty ? '' : '$meta · '}档案 ${s.id.substring(0, 8)}';
  }

  Widget _choose(
    FlowWorkspace w,
    Set<String> selected,
    StateSetter change, {
    bool needPlan = false,
    bool ongoing = false,
  }) {
    final eligible = w.samples
        .where((s) => !ongoing || w.route(s.id).status == '进行中')
        .where((s) => !needPlan || w.route(s.id).plan == null)
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (eligible.length > 1)
          TextButton(
            onPressed: () => change(() {
              if (selected.length == eligible.length) {
                selected.clear();
              } else {
                selected.addAll(eligible.map((s) => s.id));
              }
            }),
            child: Text(selected.length == eligible.length ? '取消全选' : '全选'),
          ),
        for (final s in eligible)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: selected.contains(s.id),
            onChanged: (v) => change(() {
              if (v == true) {
                selected.add(s.id);
              } else {
                selected.remove(s.id);
              }
            }),
            title: Text(_identity(w, s)),
            subtitle: _metadata(s).isEmpty ? null : Text(_metadata(s)),
          ),
      ],
    );
  }

  Future<void> _batchEdit(FlowWorkspace w, bool location) async {
    final selected = <String>{};
    var status = '进行中', value = '';
    await showProjectForm(
      context,
      title: location ? '批量改存放位置' : '批量改状态',
      submit: '确认修改',
      fields: (change) => [
        if (!location)
          DropdownButtonFormField<String>(
            initialValue: status,
            items: [
              for (final s in _statuses)
                DropdownMenuItem(value: s, child: Text(s)),
            ],
            onChanged: (v) => change(() => status = v ?? status),
          ),
        TextField(
          decoration: InputDecoration(
            labelText: location ? '存放位置（留空清除）' : '状态说明（选填）',
          ),
          onChanged: (v) => value = v.trim(),
        ),
        Text('已选 ${selected.length} 片 · 仅修改当前项目'),
        _choose(w, selected, change),
      ],
      save: () async {
        if (selected.isEmpty) throw const FormatException('请先选择样品。');
        if (location) {
          store.batchLocation(w, selected, value);
        } else {
          await w.batchStatus(selected, status, value);
        }
      },
    );
  }

  Future<void> _batchAppend(FlowWorkspace w) async {
    final selected = <String>{};
    FlowItem? item;
    String? recipe;
    final saved = await showProjectForm(
      context,
      title: '批量追加工艺',
      submit: '确认追加',
      fields: (change) => [
        Wrap(
          spacing: 8,
          children: [
            for (final kind in [FlowKind.module, FlowKind.step])
              OutlinedButton(
                onPressed: () async {
                  final items = await chooseLibraryItems(
                    context,
                    store,
                    kind,
                    allowNew: false,
                  );
                  if (!mounted || items == null || items.isEmpty) return;
                  change(() {
                    item = items.single;
                    recipe = item!.children.firstOrNull;
                  });
                },
                child: Text(kind == FlowKind.step ? '选择 步骤' : '选择 模块'),
              ),
          ],
        ),
        if (item case final chosen?) ...[
          Text(
            chosen.kind == FlowKind.step
                ? '将「${chosen.name}」追加到最后一个阶段。空白样品会新建阶段。'
                : '在末尾追加「${chosen.name}」模块，共 ${chosen.children.length} 步。',
          ),
          if (chosen.kind == FlowKind.step && chosen.children.length > 1)
            DropdownButtonFormField<String>(
              key: ValueKey(chosen.id),
              initialValue: recipe,
              isExpanded: true,
              decoration: const InputDecoration(labelText: '本次配方'),
              items: [
                for (final key in chosen.children)
                  DropdownMenuItem(
                    value: key,
                    child: Text(store.libraryItem(key)?.name ?? '已删除'),
                  ),
              ],
              onChanged: (v) => change(() => recipe = v),
            ),
        ],
        Text('仅列出本项目进行中的样品，已选 ${selected.length} 片。各片可独立修改。'),
        _choose(w, selected, change, ongoing: true),
      ],
      save: () async {
        if (item == null) throw const FormatException('请先从 Flow 库选择模块或步骤。');
        if (selected.isEmpty) throw const FormatException('请至少选择一片样品。');
        await w.appendLibraryItem(
          item!,
          selected,
          recipeId: item!.kind == FlowKind.step ? recipe : null,
        );
      },
    );
    if (saved && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已为 ${selected.length} 片样品追加「${item!.name}」')),
      );
    }
  }

  Future<void> _apply(FlowWorkspace w, FlowPlan plan) async {
    final selected = <String>{};
    final applied = await showProjectForm(
      context,
      title: '应用到样品',
      submit: '确认应用',
      fields: (change) => [
        Text('${plan.name} · ${_counts(plan)}'),
        const Text('仅列出尚未设置方案的样品。应用后每片样品可独立调整。'),
        _choose(w, selected, change, needPlan: true),
      ],
      save: () async {
        if (selected.isEmpty) throw const FormatException('请选择样品。');
        await w.apply(plan, selected);
      },
    );
    if (mounted && applied) {
      setState(() {
        _search.clear();
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('已应用到 ${selected.length} 片样品')));
    }
  }

  Future<void> _plan(FlowWorkspace w, FlowPlan initial) async {
    final plan = await editFlowPlan(context, store, initial: initial);
    if (plan == null || !mounted) return;
    if (w.plans.any((p) => p != initial && p.name == plan.name)) {
      var name = plan.name;
      await showProjectForm(
        context,
        title: '已有同名方案，请换个名称',
        submit: '另存方案',
        fields: (_) => [
          TextFormField(
            initialValue: name,
            decoration: const InputDecoration(labelText: '方案名称'),
            onChanged: (v) => name = v.trim(),
          ),
        ],
        save: () => w.savePlan(
          FlowPlan(
            name: name,
            stages: plan.stages,
            sourceFlowId: plan.sourceFlowId,
          ),
          previous: initial,
        ),
      );
      return;
    }
    await _save(() => w.savePlan(plan, previous: initial));
  }

  Future<void> _group(String project, FlowWorkspace w, [LabRecord? old]) async {
    var name = old?.title.substring(comparisonPrefix.length) ?? '';
    var goal = old?.purpose ?? '';
    var result = old?.conclusion ?? '';
    final selected = old?.participants.map((s) => s.id).toSet() ?? <String>{};
    final other = (old?.participants ?? <LabSample>[])
        .where((p) => !w.samples.any((s) => s.id == p.id))
        .toList();
    await showProjectForm(
      context,
      title: old == null ? '新建对比' : '编辑对比',
      submit: '保存对比',
      fields: (change) => [
        TextFormField(
          initialValue: name,
          decoration: const InputDecoration(labelText: '对比名称'),
          onChanged: (v) => name = v.trim(),
        ),
        TextFormField(
          initialValue: goal,
          decoration: const InputDecoration(labelText: '实验目的（选填）'),
          maxLines: 3,
          minLines: 1,
          onChanged: (v) => goal = v.trim(),
        ),
        TextFormField(
          initialValue: result,
          decoration: const InputDecoration(labelText: '对比结论（选填）'),
          maxLines: 5,
          minLines: 2,
          onChanged: (v) => result = v.trim(),
        ),
        const Text('参与样品 · 同一样品可参与多次对比'),
        if (other.isNotEmpty)
          Text('保留其他项目的样品 · ' + other.map((s) => s.label).join('、')),
        _choose(w, selected, change),
      ],
      save: () async {
        if (name.isEmpty) throw const FormatException('请填写对比名称。');
        if (selected.isEmpty) throw const FormatException('请选择参与样品。');
        final participants = [
          ...w.samples.where((s) => selected.contains(s.id)),
          ...other,
        ];
        final title = '$comparisonPrefix$name';
        await store.save(
          old == null
              ? LabRecord(
                  title: title,
                  project: project,
                  participants: participants,
                  purpose: goal,
                  conclusion: result,
                )
              : old.edit(
                  title: title,
                  participants: participants,
                  purpose: goal,
                  conclusion: result,
                ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) => widget.embedded
      ? _content()
      : quickSearchScope(context, store, _content());

  Widget _content() => ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      if (widget.view == ProjectView.templates) return FlowLibraryPage(store);
      final projects = _projects;
      final archived = store.archivedProjects;
      final current = projects.contains(_project)
          ? _project
          : _catalog
          ? null
          : projects.firstOrNull;
      final workspace = current == null ? null : FlowWorkspace(store, current);
      final compact =
          MediaQuery.sizeOf(context).width < (widget.embedded ? 830 : 640);
      final comparison = widget.view == ProjectView.comparison;
      final title = comparison ? '样品对比' : '项目';
      return Scaffold(
        appBar: AppBar(
          titleSpacing: compact && !widget.embedded ? 4 : null,
          title: _catalog
              ? _catalogPicker(projects.toList(), current)
              : current == null
              ? Text(title)
              : DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: current,
                    isExpanded: true,
                    menuMaxHeight: 440,
                    items: [
                      for (final name in projects)
                        DropdownMenuItem(
                          value: name,
                          child: Text(
                            (archived.contains(name) ? '已归档 · ' : '') +
                                _projectName(name),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (name) {
                      if (name != null) _select(name);
                    },
                  ),
                ),
          actions: [
            if (widget.view == ProjectView.project && workspace != null)
              ProjectMenu(
                workspace,
                create: compact && !widget.embedded ? _create : null,
                openPlans: workspace.plans.isEmpty
                    ? null
                    : () => _plans(workspace),
                changed: (name) {
                  if (!mounted) return;
                  if (name != null) {
                    _select(name);
                  } else if (store.activeProjects.isNotEmpty) {
                    _select(store.activeProjects.first);
                  } else {
                    setState(() => _project = null);
                    if (!widget.embedded) Navigator.maybePop(context);
                  }
                },
              ),
            if (widget.view == ProjectView.project &&
                widget.onOpenBook != null &&
                workspace?.book != null)
              IconButton(
                tooltip: '项目记录与附件',
                onPressed: () => widget.onOpenBook!(workspace!.book!),
                icon: const Icon(Icons.folder_open_outlined),
              ),
            if (current != null && !widget.embedded && !comparison && !compact)
              TextButton.icon(
                onPressed: _create,
                icon: const Icon(Icons.create_new_folder_outlined),
                label: const Text('新建项目'),
              ),
            if (!widget.embedded &&
                (LabPlatform.current.desktop ||
                    LabPlatform.current == LabPlatform.android))
              if (compact)
                IconButton(
                  tooltip: '检查更新',
                  onPressed: () => checkForUpdates(context),
                  icon: const Icon(Icons.system_update_alt_outlined),
                )
              else
                TextButton.icon(
                  onPressed: () => checkForUpdates(context),
                  icon: const Icon(Icons.system_update_alt_outlined),
                  label: const Text('检查更新'),
                ),
            const SizedBox(width: 8),
          ],
        ),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1500),
              child: projects.isEmpty
                  ? _empty(
                      '从第一个项目开始',
                      '创建项目后，可以先添加样品，随时从 Flow 库选用流程。',
                      '新建项目',
                      _create,
                    )
                  : comparison
                  ? _groups(current!, workspace!)
                  : _samples(workspace, compact),
            ),
          ),
        ),
      );
    },
  );

  Widget _catalogPicker(List<String> projects, String? current) =>
      DropdownButtonHideUnderline(
        child: DropdownButton<int>(
          value: current == null ? -1 : projects.indexOf(current),
          isExpanded: true,
          menuMaxHeight: 440,
          items: [
            const DropdownMenuItem(value: -1, child: Text('全部项目')),
            for (final (i, name) in projects.indexed)
              DropdownMenuItem(
                value: i,
                child: Text(
                  _projectName(name),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (i) {
            if (i != null) _select(i < 0 ? null : projects[i]);
          },
        ),
      );

  Widget _empty(
    String title,
    String body,
    String action,
    VoidCallback onPressed,
  ) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.folder_open_outlined,
            color: Theme.of(context).colorScheme.primary,
            size: 48,
          ),
          const SizedBox(height: 16),
          Text(title, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 10),
          Text(body, textAlign: TextAlign.center),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: onPressed,
            icon: const Icon(Icons.add),
            label: Text(action),
          ),
        ],
      ),
    ),
  );

  Widget _addFirst(FlowWorkspace w) => _empty(
    '这个项目还没有样品',
    w.goal.isEmpty ? '可以一次添加多片样品，按需从 Flow 库选择流程。' : w.goal,
    '添加第一批样品',
    () => _add(w),
  );

  // Comparison is across projects. Keep a single candidate per physical ID
  // and restrict the open project's samples to this project's own history.
  Map<String, SampleProfile> _profiles(String project, FlowWorkspace w) {
    final members = {for (final s in w.samples) s.id: s};
    final records = <String, List<LabRecord>>{};
    final samples = {...members};
    for (final r in store.records) {
      if (isComparisonGroup(r)) continue;
      for (final s in r.participants) {
        if (members.containsKey(s.id) && r.project != project) continue;
        samples.putIfAbsent(s.id, () => s);
        records.putIfAbsent(s.id, () => []).add(r);
      }
    }
    return {
      for (final s in samples.values)
        s.id: SampleProfile(
          s,
          records[s.id] ?? [],
          [
            ...?records[s.id]?.map((r) => _projectName(r.project)).toSet(),
            if (_metadata(s).isNotEmpty) _metadata(s),
          ].join(' · '),
        ),
    };
  }

  Future<void> _compare(
    FlowWorkspace w,
    Map<String, SampleProfile> profiles,
    bool compact,
  ) async {
    final local = w.samples.map((s) => s.id);
    final left = _expandedIds.where(local.contains).firstOrNull ?? local.first;
    final right =
        _expandedIds
            .where((id) => id != left && profiles.containsKey(id))
            .firstOrNull ??
        profiles.keys.firstWhere((id) => id != left);
    final ids = [left, right];
    final chosen = await showProjectForm(
      context,
      title: '样品对比',
      submit: '开始对比',
      fields: (_) => [
        for (final i in [0, 1])
          DropdownButtonFormField<String>(
            isExpanded: true,
            decoration: InputDecoration(
              labelText: i == 0 ? '参照样品 · 本项目' : '对比样品 · 全部项目',
            ),
            initialValue: ids[i],
            items: [
              for (final id in i == 0 ? local : profiles.keys)
                DropdownMenuItem(
                  value: id,
                  child: Text(
                    '${profiles[id]!.sample.label} · ${profiles[id]!.details}',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (id) {
              if (id != null) ids[i] = id;
            },
          ),
        const Text('打开后还能继续加入其他项目的样品。'),
      ],
      save: () async {
        if (ids.first == ids.last) throw const FormatException('请选择两片不同的样品。');
      },
    );
    if (!mounted || !chosen) return;
    ProcessSummary(
      store: store,
      profile: profiles[ids.first]!,
      profiles: profiles.values.toList(),
      expanded: {ids.last},
      mobile: compact,
    ).compare(context);
  }

  Widget _samples(FlowWorkspace? w, bool compact) {
    if (!_catalog && w != null && w.samples.isEmpty) return _addFirst(w);
    final workspaces = w != null
        ? [w]
        : [for (final p in _projects) FlowWorkspace(store, p)];
    final all = [
      for (final workspace in workspaces)
        for (final sample in workspace.samples)
          (workspace: workspace, sample: sample),
    ];
    if (all.isEmpty) {
      return const Center(child: Text('暂无样品，请在项目中添加样品。'));
    }
    final q = _search.text.toLowerCase().trim();
    String status(_Member m) =>
        m.workspace.data.routes[m.sample.id]?.status ?? '进行中';
    bool matches(String status, String filter) => switch (filter) {
      '全部' => true,
      '活跃' => status == '进行中' || status == '外发中',
      _ => filter == status,
    };
    final places = all.map((m) => m.sample.location).toSet().toList()..sort();
    final location = places.contains(_location) ? _location : null;
    String placeLabel(String? v) => v == null
        ? '全部位置'
        : v.isEmpty
        ? '未填位置'
        : v;
    final filtered = all.where((m) {
      final s = m.sample;
      final route = m.workspace.data.routes[s.id];
      return (location == null || s.location == location) &&
          [
            if (_catalog) _projectName(m.workspace.project),
            s.label,
            ...s.aliases,
            s.batch,
            s.material,
            s.notes,
            s.location,
            route?.statusNote ?? '',
            route?.split?.label ?? '',
          ].any((v) => v.toLowerCase().contains(q));
    }).toList();
    final items = filtered
        .where((m) => matches(status(m), _cardStatus))
        .toList();
    final profiles = w == null ? null : _profiles(w.project, w);
    final editable = !_catalog && w != null && !w.data.archived;
    final filters = _defaultFilter == '活跃'
        ? ['全部', '活跃', ..._statuses]
        : ['全部', ..._statuses, '活跃'];
    return LayoutBuilder(
      builder: (context, box) {
        final pad = compact ? 12.0 : 22.0;
        final cols = _listMode
            ? 1
            : ((box.maxWidth - pad * 2 + 14) / 315).floor().clamp(1, 4);
        final rows = _sampleRows(store, workspaces, items, cols, _byMother);
        return ListView.builder(
          key: ValueKey(w?.project),
          padding: EdgeInsets.all(pad),
          itemCount: 1 + rows.length,
          itemBuilder: (_, row) {
            if (row == 0) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!_catalog && w != null && w.goal.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        w.goal,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${_catalog ? "样品库" : "样品列表"} · ${all.length} 片',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      if (!compact) SizedBox(width: 220, child: _searchBox()),
                      if (!_catalog &&
                          w != null &&
                          profiles != null &&
                          profiles.length > 1)
                        if (compact)
                          IconButton(
                            onPressed: () => _compare(w, profiles, compact),
                            tooltip: '样品对比',
                            icon: const Icon(Icons.compare_arrows),
                          )
                        else
                          TextButton.icon(
                            onPressed: () => _compare(w, profiles, compact),
                            label: const Text('样品对比'),
                            icon: const Icon(Icons.compare_arrows),
                          ),
                      const SizedBox(width: 6),
                      if (!_catalog && w != null)
                        FilledButton.icon(
                          onPressed: () => _add(w),
                          icon: const Icon(Icons.add),
                          label: const Text('添加样品'),
                        ),
                    ],
                  ),
                  if (compact) ...[const SizedBox(height: 10), _searchBox()],
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            spacing: 6,
                            children: [
                              for (final f in filters)
                                ChoiceChip(
                                  showCheckmark: false,
                                  label: Text(
                                    '${f == '活跃' ? '进行中和外发中' : f} · ${filtered.where((m) => matches(status(m), f)).length}',
                                  ),
                                  selected: _cardStatus == f,
                                  onSelected: (_) =>
                                      setState(() => _cardStatus = f),
                                ),
                            ],
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: _listMode ? '卡片' : '精简列表',
                        icon: Icon(
                          _listMode
                              ? Icons.grid_view_outlined
                              : Icons.view_list_outlined,
                        ),
                        onPressed: () => setState(() => _listMode = !_listMode),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (places.any((p) => p.isNotEmpty))
                        PopupMenuButton<int>(
                          tooltip: '筛选存放位置',
                          initialValue: location == null
                              ? -1
                              : places.indexOf(location),
                          onSelected: (i) => setState(
                            () => _location = i < 0 ? null : places[i],
                          ),
                          itemBuilder: (_) => [
                            const PopupMenuItem(value: -1, child: Text('全部位置')),
                            for (final (i, place) in places.indexed)
                              PopupMenuItem(
                                value: i,
                                child: Text(placeLabel(place)),
                              ),
                          ],
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.place_outlined, size: 18),
                                ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxWidth: compact ? 110 : 200,
                                  ),
                                  child: Text(
                                    placeLabel(location),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const Icon(Icons.arrow_drop_down, size: 18),
                              ],
                            ),
                          ),
                        ),
                      if (_byMother ||
                          all.any(
                            (m) =>
                                m.sample.parentId != null ||
                                m.workspace.data.routes[m.sample.id]?.split !=
                                    null,
                          ))
                        FilterChip(
                          label: const Text('按母片归组'),
                          selected: _byMother,
                          onSelected: (v) => setState(() => _byMother = v),
                        ),
                      if (editable &&
                          w.samples.any(
                            (s) => w.data.routes[s.id]?.plan == null,
                          ) &&
                          store.library(FlowKind.flow).isNotEmpty)
                        TextButton.icon(
                          icon: const Icon(Icons.library_add_outlined),
                          label: const Text('从 Flow 库套用'),
                          onPressed: () async {
                            final entries = await chooseLibraryItems(
                              context,
                              store,
                              FlowKind.flow,
                              allowNew: false,
                            );
                            if (!mounted || entries == null || entries.isEmpty)
                              return;
                            await _save(
                              () =>
                                  _apply(w, store.libraryPlan(entries.single)),
                            );
                          },
                        ),
                      if (editable)
                        PopupMenuButton<bool>(
                          tooltip: '批量修改',
                          onSelected: (v) => _batchEdit(w, v),
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: true, child: Text('批量改存放位置')),
                            PopupMenuItem(value: false, child: Text('批量改状态')),
                          ],
                          child: const Padding(
                            padding: EdgeInsets.all(10),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text('批量修改'),
                                Icon(Icons.expand_more, size: 17),
                              ],
                            ),
                          ),
                        ),
                      if (editable && all.any((m) => status(m) == '进行中'))
                        TextButton.icon(
                          onPressed: () => _batchAppend(w),
                          icon: const Icon(Icons.playlist_add),
                          label: const Text('批量追加工艺'),
                        ),
                    ],
                  ),
                  if (items.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(18),
                      child: TextButton(
                        onPressed: () => setState(() {
                          _location = null;
                          _cardStatus = '全部';
                          _search.clear();
                        }),
                        child: const Text('未找到匹配的样品，清除筛选'),
                      ),
                    ),
                  const SizedBox(height: 16),
                ],
              );
            }
            final line = rows[row - 1];
            if (line.heading case final title?) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 10, top: 6),
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              );
            }
            return Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 14,
                children: List.generate(cols, (col) {
                  if (col >= line.samples.length) return const Spacer();
                  final (workspace: workspace, sample: s) = line.samples[col];
                  final project = workspace.project;
                  final key = (project, s.id);
                  final open = _expanded.contains(key);
                  final title = _catalog
                      ? '${_identity(workspace, s)} · ${_projectName(project)}'
                      : _identity(workspace, s);
                  if (_listMode) {
                    return Expanded(
                      child: Card(
                        child: ListTile(
                          title: Text(title),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (s.location.isNotEmpty)
                                Text('位置 · ${s.location}'),
                              _Meter(route: workspace.route(s.id)),
                            ],
                          ),
                          trailing: _statusMenu(workspace, s),
                          onTap: () => _open(project, s),
                        ),
                      ),
                    );
                  }
                  final choices = open
                      ? profiles ?? _profiles(project, workspace)
                      : null;
                  return Expanded(
                    child: _SampleCard(
                      key: ValueKey((project, s.id)),
                      store: store,
                      workspace: workspace,
                      onManaged: (action) {
                        if (!mounted) return;
                        setState(() {
                          _expanded.remove(key);
                          if (action == SampleAction.split)
                            _cardStatus = _defaultFilter;
                          _location = null;
                          _search.clear();
                        });
                      },
                      sample: s,
                      title: title,
                      route: workspace.route(s.id),
                      position: workspace.samples.indexOf(s),
                      onOpen: () => _open(project, s),
                      status: _statusMenu(workspace, s),
                      onToggle: () => setState(() {
                        if (open) {
                          _expanded.remove(key);
                        } else {
                          _expanded.add(key);
                        }
                      }),
                      preview: choices == null
                          ? null
                          : ProcessSummary(
                              store: store,
                              profile: choices[s.id]!,
                              profiles: choices.values.toList(),
                              expanded: _expandedIds,
                              mobile: compact,
                            ),
                    ),
                  );
                }),
              ),
            );
          },
        );
      },
    );
  }

  Widget _searchBox() => TextField(
    controller: _search,
    decoration: const InputDecoration(
      prefixIcon: Icon(Icons.search),
      hintText: '搜样品、批次、位置',
      isDense: true,
      border: OutlineInputBorder(),
    ),
    onChanged: (_) => setState(() {}),
  );

  Future<void> _plans(FlowWorkspace w) async {
    final available = w.samples.any((s) => w.data.routes[s.id]?.plan == null);
    final choice = await showDialog<({FlowPlan plan, bool edit})>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('已有项目方案'),
        insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 20),
        contentPadding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
        content: SizedBox(
          width: 560,
          child: ListView(
            shrinkWrap: true,
            children: [
              const Text('仅保存在这个项目中。编辑后只影响后续套用，已有样品保持原样。'),
              for (final p in w.plans)
                Card(
                  child: ExpansionTile(
                    initiallyExpanded: p == w.plans.first,
                    title: Text(p.name),
                    subtitle: Text(_counts(p)),
                    expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                    childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    children: [
                      for (final (i, stage) in p.stages.indexed)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text('${i + 1}  ${stage.name}'),
                          subtitle: Text(
                            stage.tasks.map((t) => t.name).join(' → '),
                          ),
                        ),
                      Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 10,
                        children: [
                          TextButton(
                            onPressed: () =>
                                Navigator.pop(c, (plan: p, edit: true)),
                            child: const Text('编辑方案'),
                          ),
                          if (w.samples.isEmpty)
                            FilledButton(
                              onPressed: () =>
                                  Navigator.pop(c, (plan: p, edit: false)),
                              child: const Text('添加样品'),
                            )
                          else if (available)
                            FilledButton(
                              onPressed: () =>
                                  Navigator.pop(c, (plan: p, edit: false)),
                              child: const Text('应用到样品'),
                            )
                          else
                            const Text('所有样品都已有方案'),
                        ],
                      ),
                    ],
                  ),
                ),
            ],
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
    if (choice == null || !mounted) return;
    if (choice.edit) {
      await _plan(w, choice.plan);
    } else if (w.samples.isEmpty) {
      await _add(w, plan: choice.plan);
    } else {
      await _apply(w, choice.plan);
    }
  }

  Widget _groups(String project, FlowWorkspace w) {
    final profiles = _profiles(project, w);
    final projects = _projects;
    final groups = store.records.where(
      (r) => projects.contains(r.project) && isComparisonGroup(r),
    );
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('样品对比', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 8),
        Text(
          w.samples.isEmpty
              ? '请先选择有样品的项目。'
              : profiles.length < 2
              ? '再添加一片样品即可对比。'
              : '上方项目用于选择参照样品，可跨项目添加其他样品。',
        ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.icon(
            icon: const Icon(Icons.compare_arrows),
            label: const Text('选择样品'),
            onPressed: profiles.length < 2 || w.samples.isEmpty
                ? null
                : () => _compare(
                    w,
                    profiles,
                    MediaQuery.sizeOf(context).width < 640,
                  ),
          ),
        ),
        const Divider(height: 36),
        Row(
          children: [
            Expanded(
              child: Text(
                '已保存的对比',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            OutlinedButton.icon(
              onPressed: w.samples.isEmpty ? null : () => _group(project, w),
              icon: const Icon(Icons.add),
              label: const Text('记录结论'),
            ),
          ],
        ),
        if (groups.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text('暂无已保存的对比。选择样品进行对比后，可以保存结论。'),
          ),
        for (final r in groups)
          Card(
            child: ListTile(
              title: Text(r.title.substring(comparisonPrefix.length)),
              subtitle: Text(
                [
                  '${_projectName(r.project)} · ${r.participants.map((s) => s.label).join('、')}',
                  if (r.purpose.isNotEmpty) '目的　${r.purpose}',
                  if (r.conclusion.isNotEmpty) '结论　${r.conclusion}',
                ].join('\n'),
              ),
              trailing: const Icon(Icons.edit_outlined),
              onTap: () =>
                  _group(r.project, FlowWorkspace(store, r.project), r),
            ),
          ),
      ],
    );
  }

  Widget _statusMenu(FlowWorkspace w, LabSample s) {
    final value = w.route(s.id).status;
    return PopupMenuButton<String>(
      tooltip: '更改 ${s.label} 的状态',
      initialValue: value,
      onSelected: (v) async {
        if (v == '外发中' || v == '报废') {
          var note = v == value ? w.route(s.id).state.statusNote : '';
          await showProjectForm(
            context,
            title: '${s.label} · $v',
            submit: '保存状态',
            fields: (_) => [
              TextFormField(
                initialValue: note,
                autofocus: true,
                maxLines: 3,
                decoration: InputDecoration(
                  labelText: v == '外发中' ? '送测机构或说明（选填）' : '报废原因与发生步骤（选填）',
                  hintText: v == '外发中' ? '例如 电镜中心，等待取回' : '例如 3.2 刻蚀后发现碎片',
                  helperText: '说明随当前状态显示。切换状态后清空，工艺记录保留。',
                ),
                onChanged: (text) => note = text,
              ),
            ],
            save: () => w.setStatus(s.id, v, note: note),
          );
        } else if (v != value) {
          await _save(() => w.setStatus(s.id, v));
        }
      },
      itemBuilder: (_) => [
        for (final v in _statuses) PopupMenuItem(value: v, child: Text(v)),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              value,
              style: TextStyle(color: Theme.of(context).colorScheme.primary),
            ),
            const Icon(Icons.arrow_drop_down, size: 18),
          ],
        ),
      ),
    );
  }
}

class _Meter extends StatelessWidget {
  const _Meter({required this.route});
  final SampleRoute route;

  @override
  Widget build(BuildContext context) {
    final p = route.plan;
    final issues = route.sheet.unresolved.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        if (p != null) ...[
          Text(
            '${p.name} · 模块 ${route.stageCount}/${route.sheet.modules.length} · ${route.progressLabel}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          LinearProgressIndicator(
            value: route.handledCount / p.tasks.length,
            borderRadius: BorderRadius.circular(4),
          ),
        ],
        Text(
          route.state.statusNote.isNotEmpty
              ? route.state.statusNote
              : route.status == '进行中' && route.next != null
              ? '下一步 · ${route.nextLabel}'
              : route.nextLabel,
        ),
        if (issues > 0)
          Text(
            '$issues 处异常待处理',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    );
  }
}

class _SampleCard extends StatefulWidget {
  const _SampleCard({
    super.key,
    required this.store,
    required this.workspace,
    required this.onManaged,
    required this.sample,
    required this.title,
    required this.route,
    required this.position,
    required this.onOpen,
    required this.onToggle,
    required this.status,
    required this.preview,
  });
  final LabStore store;
  final FlowWorkspace workspace;
  final ValueChanged<SampleAction> onManaged;
  final LabSample sample;
  final String title;
  final SampleRoute route;
  final int position;
  final VoidCallback onOpen, onToggle;
  final Widget status;
  final Widget? preview;

  @override
  State<_SampleCard> createState() => _SampleCardState();
}

class _SampleCardState extends State<_SampleCard> {
  bool _busy = false;
  late var _cover = widget.store.sampleCover(widget.sample.id);

  Future<void> _editCover(bool remove) async {
    if (_busy) return;
    setState(() => _busy = true);
    HarmonyCapture? capture;
    try {
      String? path;
      if (!remove) {
        switch (LabPlatform.current) {
          case LabPlatform.harmony:
            capture = await HarmonyCapture.pick(gallery: true);
            path = capture?.files.first.path;
          case LabPlatform.android:
            path = (await ImagePicker().pickImage(
              source: ImageSource.gallery,
            ))?.path;
          default:
            path = (await FileSelectorPlatform.instance.openFile(
              acceptedTypeGroups: const [
                XTypeGroup(
                  label: '样品图片',
                  extensions: ['jpg', 'jpeg', 'png', 'webp', 'bmp', 'gif'],
                ),
              ],
              confirmButtonText: '设为封面',
            ))?.path;
        }
        if (path == null) return;
      }
      final image = path == null ? null : await sampleCoverPng(File(path));
      if (!mounted) return;
      widget.store.setSampleCover(widget.sample.id, image);
      _cover = image;
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('无法保存样品封面，请检查图片和本机存储。')));
    } finally {
      await capture?.release();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final metadata = [
      if (widget.route.state.split case final split?) '母片 ${split.label}',
      _metadata(widget.sample),
    ].where((v) => v.isNotEmpty).join(' · ');
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: widget.onOpen,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: 112,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      SampleCover(image: _cover, position: widget.position),
                      Positioned(
                        right: 9,
                        top: 9,
                        child: Material(
                          color: Theme.of(context).colorScheme.surface,
                          shape: const CircleBorder(),
                          child: PopupMenuButton<SampleAction>(
                            enabled: !_busy,
                            tooltip: '管理样品 ${widget.sample.label}',
                            icon: const Icon(Icons.more_vert),
                            onSelected: (action) async {
                              if (action == SampleAction.cover ||
                                  action == SampleAction.removeCover) {
                                await _editCover(
                                  action == SampleAction.removeCover,
                                );
                                return;
                              }
                              final saved = await manageSample(
                                context,
                                widget.workspace,
                                widget.sample,
                                action,
                              );
                              if (saved && mounted) widget.onManaged(action);
                            },
                            itemBuilder: (_) => [
                              if (!widget.workspace.data.archived)
                                const PopupMenuItem(
                                  value: SampleAction.location,
                                  child: Text('更改存放位置'),
                                ),
                              const PopupMenuItem(
                                value: SampleAction.edit,
                                child: Text('编辑样品'),
                              ),
                              PopupMenuItem(
                                value: SampleAction.cover,
                                child: Text(_cover == null ? '设置封面' : '更换封面'),
                              ),
                              if (_cover != null)
                                const PopupMenuItem(
                                  value: SampleAction.removeCover,
                                  child: Text('移除封面'),
                                ),
                              if ((LabPlatform.current.desktop ||
                                      LabPlatform.current ==
                                          LabPlatform.android) &&
                                  !widget.workspace.data.archived)
                                const PopupMenuItem(
                                  value: SampleAction.split,
                                  child: Text('从当前进度分片'),
                                ),
                              PopupMenuItem(
                                value: SampleAction.copy,
                                enabled: widget.route.plan != null,
                                child: const Text('复制样品方案'),
                              ),
                              const PopupMenuItem(
                                value: SampleAction.move,
                                child: Text('移动到其他项目'),
                              ),
                              PopupMenuItem(
                                value: SampleAction.delete,
                                child: Text(
                                  '删除样品',
                                  style: TextStyle(
                                    color: Theme.of(context).colorScheme.error,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              widget.title,
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                          ),
                          widget.status,
                        ],
                      ),
                      if (metadata.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            metadata,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                      if (widget.route.keyResults.isNotEmpty)
                        Text(
                          '★ ' +
                              widget.route.keyResults.entries
                                  .map((e) => '${e.key}  ${e.value}')
                                  .join('  ·  '),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      _Meter(route: widget.route),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              children: [
                if (widget.route.next != null && widget.route.status == '进行中')
                  TextButton.icon(
                    icon: const Icon(Icons.add, size: 17),
                    label: const Text('记录下一步'),
                    onPressed: () => Navigator.push<void>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => FlowDetail(
                          store: widget.store,
                          project: widget.workspace.project,
                          sampleId: widget.sample.id,
                          startEntry: true,
                        ),
                      ),
                    ),
                  )
                else
                  TextButton(
                    onPressed: widget.onOpen,
                    child: const Text('查看记录'),
                  ),
                TextButton.icon(
                  onPressed: widget.onToggle,
                  iconAlignment: IconAlignment.end,
                  icon: Icon(
                    widget.preview != null
                        ? Icons.expand_less
                        : Icons.expand_more,
                  ),
                  label: Text(widget.preview != null ? '收起工艺' : '展开工艺'),
                ),
              ],
            ),
          ),
          if (widget.preview != null) widget.preview!,
        ],
      ),
    );
  }
}
