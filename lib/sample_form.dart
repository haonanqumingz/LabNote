part of 'actions.dart';

// prior stays tied to the identity in the version being edited. A change
// to an already-referenced identity needs a second, explicit confirmation.
typedef _Link = ({LabSample sample, String? prior});

class _SampleLinks extends StatelessWidget {
  const _SampleLinks({
    required this.store,
    required this.labels,
    required this.links,
    required this.batch,
    required this.material,
    required this.assign,
  });

  final LabStore store;
  final List<String> labels;
  final Map<String, _Link> links;
  final String batch, material;
  final void Function(String? oldLabel, LabSample sample) assign;

  Future<void> _choose(BuildContext context, [String? previous]) async {
    final picked = await chooseExistingSample(
      context,
      store,
      query: previous ?? '',
    );
    if (context.mounted && picked != null) assign(previous, picked);
  }

  Future<void> _rename(BuildContext context, LabSample sample) async {
    var next = sample.label;
    final name = await showDialog<String>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, refresh) {
          final candidate = next.trim();
          final duplicate = labels.contains(candidate);
          return AlertDialog(
            title: const Text('修改样品编号'),
            scrollable: true,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('保留同一片样品的履历和曾用编号。其他实验保留当时记录的编号。'),
                const SizedBox(height: 14),
                TextFormField(
                  initialValue: sample.label,
                  maxLength: 100,
                  decoration: InputDecoration(
                    labelText: '新编号',
                    errorText: duplicate && candidate != sample.label
                        ? '本次实验已使用该编号'
                        : null,
                  ),
                  onChanged: (value) => refresh(() => next = value),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed:
                    duplicate ||
                        candidate.isEmpty ||
                        candidate.contains(_separators)
                    ? null
                    : () => Navigator.pop(dialog, candidate),
                child: const Text('确认改名'),
              ),
            ],
          );
        },
      ),
    );
    if (context.mounted && name != null)
      assign(sample.label, sample.edit(label: name));
  }

  @override
  Widget build(BuildContext context) {
    final typed = labels.where((name) => name.isNotEmpty).toList();
    final existing = {for (final s in store.sampleCatalog) s.id: s};
    final chosen = [
      for (final name in typed)
        if (existing.containsKey(links[name]?.sample.id)) name,
    ];
    final duplicates = typed.where(
      (name) =>
          links[name] == null && existing.values.any((s) => s.label == name),
    );
    if (existing.isEmpty && links.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (existing.isNotEmpty)
          TextButton.icon(
            onPressed: () => _choose(context),
            icon: const Icon(Icons.layers_outlined, size: 18),
            label: const Text('从样品库选择'),
          ),
        if (chosen.isNotEmpty)
          Text(
            '沿用履历　' + chosen.join('、'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        if (duplicates.isNotEmpty)
          Text(
            '同名样品将独立新建。若为同一片，请从样品库选择。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        if (typed.isNotEmpty)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text(
              '核对样品身份 · ' + typed.length.toString() + ' 片',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            children: [for (final name in typed) _row(context, name, existing)],
          ),
      ],
    );
  }

  Widget _row(
    BuildContext context,
    String name,
    Map<String, LabSample> existing,
  ) {
    final p = links[name]?.sample;
    final linked = p != null && existing.containsKey(p.id);
    final info = linked
        ? [
            if (p.batch.isNotEmpty) p.batch,
            if (p.material.isNotEmpty) p.material,
            '档案 ' + p.id.substring(0, 8),
          ].join(' · ')
        : p?.parentId == null
        ? '新建独立样品'
        : '新建子片 · 母片 ' +
              (existing[p!.parentId]?.label ?? p.parentId!.substring(0, 8));
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(name),
      subtitle: Text(info),
      trailing: PopupMenuButton<String>(
        tooltip: '管理样品 ' + name,
        itemBuilder: (_) => [
          if (existing.isNotEmpty)
            const PopupMenuItem(value: 'reuse', child: Text('更换为已有样品')),
          if (p != null)
            const PopupMenuItem(value: 'rename', child: Text('改名并保留履历')),
          if (p != null)
            const PopupMenuItem(value: 'new', child: Text('新建独立样品')),
          if (!linked && existing.isNotEmpty)
            const PopupMenuItem(value: 'parent', child: Text('指定母片')),
        ],
        onSelected: (action) async {
          if (action == 'reuse') return _choose(context, name);
          if (action == 'rename') return _rename(context, p!);
          final parent = action == 'parent'
              ? await chooseExistingSample(context, store, parent: true)
              : null;
          if (!context.mounted || (action == 'parent' && parent == null))
            return;
          assign(
            name,
            LabSample(
              label: name,
              batch: batch,
              material: material,
              parentId: parent?.id,
            ),
          );
        },
      ),
    );
  }
}

final _separators = RegExp(r'[,，、;；\r\n]+');

Future<List<LabStep>?> _confirmSampleChanges(
  BuildContext context,
  LabRecord original,
  List<LabSample> chosen,
  Map<String, _Link> links,
) async {
  final retained = chosen.map((s) => s.id).toSet();
  final changes = <String, LabSample>{};
  final impacted = <LabStep>{};
  final lines = <String>[];
  String describe(LabSample s) => [
    s.label,
    if (s.batch.isNotEmpty) s.batch,
    s.id.substring(0, 8),
  ].join(' · ');
  for (final previous in original.participants) {
    if (retained.contains(previous.id)) continue;
    final steps = original.allSteps
        .where((s) => s.sampleIds.contains(previous.id))
        .toList();
    if (steps.isEmpty) continue;
    final target = chosen
        .where((s) => links[s.label]?.prior == previous.id)
        .firstOrNull;
    if (target == null) {
      final titles = steps.take(3).map((s) => s.title).join('、');
      throw FormatException(
        '「' +
            previous.label +
            '」仍用于 ' +
            steps.length.toString() +
            ' 条记录（' +
            titles +
            '）。请先更正步骤归属，包括回收站中的记录。如需改名，请在「核对样品身份」里修改。',
      );
    }
    changes[previous.id] = target;
    impacted.addAll(steps);
    lines.add(describe(previous) + ' → ' + describe(target));
  }
  if (changes.isEmpty) return original.allSteps;
  final confirm = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('确认更改样品归属？'),
      scrollable: true,
      content: Text(
        [
          '请核对档案编号。本次实验的以下记录将随样品转移。可在历史版本中查看原归属。',
          ...lines,
          '共 ' + impacted.length.toString() + ' 条记录',
          for (final s in impacted)
            [
              if (s.deletedAt != null) '回收站',
              s.title,
              if (s.reading != null) s.reading!.display,
              if (s.files.isNotEmpty) s.files.length.toString() + ' 个附件',
            ].join(' · '),
        ].join('\n\n'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog, false),
          child: const Text('返回核对'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialog, true),
          child: const Text('确认转移'),
        ),
      ],
    ),
  );
  if (confirm != true) return null;
  return [
    for (final s in original.allSteps)
      if (impacted.contains(s))
        s.withSamples(
          [for (final id in s.sampleIds) changes[id]?.id ?? id],
          sampleNotes: {
            for (final e in s.sampleNotes.entries)
              changes[e.key]?.id ?? e.key: e.value,
          },
        )
      else
        s,
  ];
}
