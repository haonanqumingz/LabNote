import 'package:flutter/material.dart';
import 'flow.dart';
import 'model.dart';
import 'project_form.dart';

class _ChildRow {
  _ChildRow(this.label);
  String label;
  String location = '';
}

Future<bool> showSplitSample(
  BuildContext context,
  FlowWorkspace w,
  LabSample parent,
) async {
  final source = w.route(parent.id);
  final files = {for (final e in source.events) ...e.step.files};
  final rows = <_ChildRow>[];
  final labels = {for (final s in w.samples) s.label.toLowerCase()};
  void addChild() {
    for (var i = 0; ; i++) {
      final suffix = i < 26 ? String.fromCharCode(65 + i) : (i + 1).toString();
      final next = '${parent.label}-$suffix';
      if (!labels.contains(next.toLowerCase()) &&
          !rows.any(
            (row) => row.label.trim().toLowerCase() == next.toLowerCase(),
          )) {
        rows.add(_ChildRow(next));
        return;
      }
    }
  }

  addChild();
  addChild();
  Future<void> fillLabels(StateSetter change) async {
    var raw = '';
    final replacement = <_ChildRow>[];
    final accepted = await showProjectForm(
      context,
      title: '批量填写子片编号',
      submit: '应用编号',
      fields: (_) => [
        TextField(
          autofocus: true,
          minLines: 3,
          maxLines: 8,
          decoration: InputDecoration(
            labelText: '多个编号用逗号、顿号或换行分隔',
            hintText: '${parent.label}-A, ${parent.label}-B, ${parent.label}-C',
          ),
          onChanged: (v) => raw = v,
        ),
        const Text('用这批编号替换当前列表。相同编号保留已填位置，之后仍可逐片修改。'),
      ],
      save: () async {
        final input = raw
            .split(RegExp(r'[,，、;；\t\r\n]+'))
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList();
        w.checkSplitLabels(input);
        final locations = {
          for (final row in rows) row.label.trim(): row.location,
        };
        replacement.addAll(
          input.map((s) => _ChildRow(s)..location = locations[s] ?? ''),
        );
      },
    );
    if (accepted && context.mounted)
      change(() {
        rows
          ..clear()
          ..addAll(replacement);
      });
  }

  final saved = await showProjectForm(
    context,
    title: '从当前进度分片',
    submit: '确认分片',
    fields: (change) => [
      Container(
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(12),
        ),
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            Text(
              '母片 ${parent.label} · ${w.project}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (source.plan != null)
              Text('${source.plan!.name} · ${source.progressLabel}'),
            Text(
              '继承 ${source.events.length} 条记录 · ${files.length} 个附件 · ${source.rounds.length} 次返工',
            ),
            if (source.next case final next?)
              Text(
                '下一步 · ${source.plan!.stageOf(next.id).name} · ${next.name}',
              ),
          ],
        ),
      ),
      Row(
        children: [
          Expanded(
            child: Text(
              '子片 · ${rows.length} 片',
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          TextButton.icon(
            onPressed: () => fillLabels(change),
            icon: const Icon(Icons.paste_outlined, size: 17),
            label: const Text('批量填写编号'),
          ),
        ],
      ),
      for (final (index, row) in rows.indexed)
        Row(
          key: ObjectKey(row),
          children: [
            Expanded(
              child: TextFormField(
                initialValue: row.label,
                decoration: const InputDecoration(labelText: '子片编号'),
                onChanged: (v) => row.label = v,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextFormField(
                initialValue: row.location,
                decoration: const InputDecoration(labelText: '存放位置（选填）'),
                onChanged: (v) => row.location = v,
              ),
            ),
            IconButton(
              tooltip: '移除第 ${index + 1} 片',
              onPressed: rows.length > 1
                  ? () => change(() => rows.remove(row))
                  : null,
              icon: const Icon(Icons.remove_circle_outline),
            ),
          ],
        ),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () => change(addChild),
          icon: const Icon(Icons.add),
          label: const Text('添加子片'),
        ),
      ),
      const Text('分片前的记录只读，照片和录音共用原文件。草稿和回收站记录不带入。'),
      const Text('母片状态不变。各子片可独立修改后续方案或返工。'),
    ],
    save: () async {
      await w.splitSample(parent.id, [
        for (final row in rows) (label: row.label, location: row.location),
      ]);
    },
  );
  if (saved && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已从 ${parent.label} 创建 ${rows.length} 片子片，可在项目样品库查看。'),
      ),
    );
  }
  return saved;
}
