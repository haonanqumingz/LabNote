import 'package:flutter/material.dart';
import 'flow.dart';
import 'lab_platform.dart';
import 'model.dart';
import 'project_form.dart';
import 'sample_split_dialog.dart';
import 'report.dart' show exportHandoff;

const _colors = {
  0: '自动',
  0xff16806b: '青绿',
  0xff316daa: '蓝色',
  0xff8773ca: '紫色',
  0xffbd7720: '橙色',
  0xffbd5166: '玫红',
};

Widget projectColors(int selected, ValueChanged<int> choose) => Column(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    const Text('项目颜色'),
    Wrap(
      children: [
        for (final entry in _colors.entries)
          IconButton(
            tooltip: entry.value,
            isSelected: selected == entry.key,
            onPressed: () => choose(entry.key),
            icon: Icon(
              selected == entry.key
                  ? Icons.check_circle
                  : entry.key == 0
                  ? Icons.auto_awesome_outlined
                  : Icons.circle,
              color: entry.key == 0 ? null : Color(entry.key),
            ),
          ),
      ],
    ),
  ],
);

enum _Action { create, plans, edit, archive, delete, export }

class ProjectMenu extends StatelessWidget {
  final FlowWorkspace workspace;
  final ValueChanged<String?>? changed;
  final VoidCallback? create, openPlans;
  const ProjectMenu(
    this.workspace, {
    super.key,
    this.changed,
    this.create,
    this.openPlans,
  });
  static Map<_Action, String> _labels(FlowWorkspace w) => {
    _Action.edit: '编辑项目',
    if (LabPlatform.current.desktop) _Action.export: '导出项目交接包',
    _Action.archive: w.data.archived ? '取消归档' : '归档项目',
    _Action.delete: '删除项目',
  };

  static Future<void> longPress(BuildContext context, FlowWorkspace w) async {
    final action = await showModalBottomSheet<_Action>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(
                  w.project,
                  style: Theme.of(ctx).textTheme.titleMedium,
                ),
              ),
              for (final e in _labels(w).entries)
                ListTile(
                  title: Text(e.value),
                  onTap: () => Navigator.pop(ctx, e.key),
                ),
            ],
          ),
        ),
      ),
    );
    if (action != null && context.mounted) await _run(context, w, action, null);
  }

  @override
  Widget build(BuildContext context) => PopupMenuButton<_Action>(
    tooltip: '管理项目 ${workspace.project}',
    icon: const Icon(Icons.more_vert, size: 20),
    padding: EdgeInsets.zero,
    onSelected: (a) {
      if (a == _Action.create) {
        create?.call();
        return;
      }
      if (a == _Action.plans) {
        openPlans?.call();
        return;
      }
      _run(context, workspace, a, changed);
    },
    itemBuilder: (_) => [
      if (create != null)
        const PopupMenuItem(value: _Action.create, child: Text('新建项目')),
      if (openPlans != null)
        const PopupMenuItem(value: _Action.plans, child: Text('已有项目方案')),
      for (final e in _labels(workspace).entries)
        PopupMenuItem(
          value: e.key,
          child: Text(
            e.value,
            style: e.key == _Action.delete
                ? TextStyle(color: Theme.of(context).colorScheme.error)
                : null,
          ),
        ),
    ],
  );

  static Future<void> _run(
    BuildContext context,
    FlowWorkspace w,
    _Action action,
    ValueChanged<String?>? changed,
  ) async {
    if (action == _Action.export) {
      await exportHandoff(context, w);
      return;
    }
    var name = w.project, goal = w.goal, color = w.data.color;
    final archive = action == _Action.archive,
        delete = action == _Action.delete;
    final title = _labels(w)[action]!;
    final saved = await showProjectForm(
      context,
      title: title,
      submit: delete
          ? '移入回收站'
          : archive
          ? title
          : '保存修改',
      fields: (set) => [
        if (delete) ...[
          Text('「${w.project}」有 ${w.samples.length} 片样品，${_counts(w)}。'),
          const Text('项目方案、样品、返工历史、独立实验和分组将一起移入回收站。可以整组恢复。此操作会同步到配对设备。'),
        ] else if (archive)
          Text(
            w.data.archived
                ? '让「${w.project}」重新出现在项目列表中。'
                : '将「${w.project}」从日常列表和提醒中隐藏，所有记录保留。可在「项目」页的「已归档项目」中查看和取消归档。',
          )
        else ...[
          TextFormField(
            initialValue: name,
            autofocus: true,
            decoration: const InputDecoration(labelText: '项目名称'),
            onChanged: (s) => name = s,
          ),
          TextFormField(
            initialValue: goal,
            decoration: const InputDecoration(labelText: '研究目的（选填）'),
            minLines: 2,
            maxLines: 5,
            onChanged: (s) => goal = s,
          ),
          projectColors(color, (v) => set(() => color = v)),
          const Text('改名会同时更新这个项目下的样品、方案、实验和分组。'),
        ],
      ],
      save: () async {
        if (delete) {
          w.store.deleteProject(w);
        } else {
          w.store.editProject(
            w,
            name: name,
            goal: goal,
            color: color,
            archived: archive ? !w.data.archived : null,
          );
        }
      },
    );
    if (saved)
      changed?.call(
        delete || (archive && !w.data.archived) ? null : name.trim(),
      );
  }
}

String _counts(FlowWorkspace w, [LabSample? sample]) {
  final steps = w.records
      .expand((r) => r.steps)
      .where((s) => sample == null || s.sampleIds.contains(sample.id));
  final files = {for (final step in steps) ...step.files};
  final originals = steps.fold<int>(
    0,
    (n, s) => n + (s.instrument?.files.length ?? 0),
  );
  return '${steps.length} 条记录、${files.length} 个附件' +
      (originals == 0 ? '' : '、$originals 个关联原件');
}

enum SampleAction {
  edit,
  location,
  cover,
  removeCover,
  copy,
  split,
  move,
  delete,
}

Future<bool> manageSample(
  BuildContext context,
  FlowWorkspace w,
  LabSample sample,
  SampleAction action,
) async {
  if (action == SampleAction.split) return showSplitSample(context, w, sample);
  final split = w.route(sample.id).state.split;
  var label = sample.label,
      material = sample.material,
      batch = sample.batch,
      location = sample.location,
      notes = sample.notes;
  var parent = sample.parentId;
  final store = w.store;
  if (action == SampleAction.location) {
    return showProjectForm(
      context,
      title: '${sample.label} · 存放位置',
      submit: '保存位置',
      fields: (_) => [
        TextFormField(
          initialValue: location,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: '存放位置（选填）',
            hintText: '例如 2 号氮气柜 A3',
          ),
          onChanged: (v) => location = v.trim(),
        ),
      ],
      save: () async => store.editSample(w, sample.edit(location: location)),
    );
  }
  final candidates = store.activeProjects.where((p) => p != w.project).toList();
  String? target;
  final parents = {
    for (final s in w.samples)
      if (s.id != sample.id) s.id: s.label,
  };
  if (parent != null && !parents.containsKey(parent)) {
    parents[parent] =
        store.sampleCatalog.where((s) => s.id == parent).firstOrNull?.label ??
        '原母片（未在库中）';
  }
  final copy = action == SampleAction.copy;
  final move = action == SampleAction.move;
  final delete = action == SampleAction.delete;
  if (copy) label = '';
  return showProjectForm(
    context,
    title: delete
        ? '删除样品'
        : move
        ? '移动到其他项目'
        : copy
        ? '复制样品方案'
        : '编辑样品',
    submit: delete
        ? '移入回收站'
        : move
        ? '确认移动'
        : copy
        ? '创建样品'
        : '保存修改',
    fields: (change) => [
      if (delete || move) ...[
        Text('「${w.project}」中的 ${sample.label} 有${_counts(w, sample)}。'),
        if (move)
          if (candidates.isEmpty)
            const Text('请先新建一个目标项目，或取消目标项目的归档。')
          else
            DropdownButtonFormField<String>(
              decoration: const InputDecoration(labelText: '目标项目'),
              isExpanded: true,
              items: [
                for (final name in candidates)
                  DropdownMenuItem(
                    value: name,
                    child: Text(name, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (v) => target = v,
            )
        else
          const Text('这片样品及其履历将移入回收站，可以恢复。此操作会同步到配对设备。'),
        Text(
          move
              ? '方案、进度、返工和附件会随样品移动。共同记录会在两个项目中各自保留，之后独立编辑。'
              : '其他样品仍保留共同记录。已保存的对比结论和电脑原件不受影响。',
        ),
      ] else ...[
        if (copy)
          Text('沿用 ${sample.label} 的工艺方案、材料、批次和母片，新样品的进度从零开始。不会复制记录、附件和封面。'),
        TextFormField(
          initialValue: label,
          autofocus: true,
          decoration: InputDecoration(labelText: copy ? '新样品编号' : '样品编号'),
          onChanged: (v) => label = v.trim(),
        ),
        if (!copy) ...[
          Text(
            '改名保留原有履历${sample.aliases.isEmpty ? '' : '，曾用编号：${sample.aliases.join('、')}'}。',
          ),
          TextFormField(
            initialValue: material,
            decoration: const InputDecoration(labelText: '材料'),
            onChanged: (v) => material = v.trim(),
          ),
          TextFormField(
            initialValue: batch,
            decoration: const InputDecoration(labelText: '批次'),
            onChanged: (v) => batch = v.trim(),
          ),
          if (split != null)
            Text('分片来源 · ${split.project} / ${split.label}（分片时编号）')
          else
            DropdownButtonFormField<String>(
              initialValue: parent ?? '',
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: '来源母片',
                helperText: '同一片样品在各项目共用母片信息',
              ),
              items: [
                const DropdownMenuItem(value: '', child: Text('独立样品')),
                for (final p in parents.entries)
                  DropdownMenuItem(
                    value: p.key,
                    child: Text(p.value, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (v) => parent = v == '' ? null : v,
            ),
          TextFormField(
            initialValue: notes,
            decoration: const InputDecoration(labelText: '备注'),
            minLines: 2,
            maxLines: 5,
            onChanged: (v) => notes = v.trim(),
          ),
          if (LabPlatform.current.desktop ||
              LabPlatform.current == LabPlatform.android)
            TextFormField(
              initialValue: location,
              decoration: const InputDecoration(labelText: '存放位置（选填）'),
              onChanged: (v) => location = v.trim(),
            ),
        ],
      ],
    ],
    save: () async {
      if (delete) {
        store.deleteSample(w, sample);
      } else if (move) {
        if (target == null) throw StateError('请先选择目标项目。');
        store.moveSample(w, sample, target!);
      } else if (copy) {
        await store.copySamplePlan(w, sample, label);
      } else {
        store.editSample(
          w,
          sample.edit(
            label: label,
            material: material,
            batch: batch,
            location: location,
            notes: notes,
            parentId: parent,
            clearParent: parent == null,
          ),
        );
      }
    },
  );
}
