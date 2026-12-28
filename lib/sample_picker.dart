import 'package:flutter/material.dart';
import 'model.dart';

List<String> initialSampleScope(LabRecord? record, {String? sampleId}) {
  final samples = record?.participants ?? const <LabSample>[];
  if (sampleId != null && samples.any((s) => s.id == sampleId)) {
    return [sampleId];
  }
  return samples.length == 1 ? [samples.single.id] : [];
}

/// An empty list deliberately means that attribution has not been confirmed.
class SampleScopePicker extends StatelessWidget {
  const SampleScopePicker({
    super.key,
    required this.record,
    required this.selected,
    required this.onChanged,
    this.single = false,
    this.allowedIds,
  });

  final LabRecord record;
  final List<String> selected;
  final ValueChanged<List<String>> onChanged;
  final bool single;
  final List<String>? allowedIds;

  @override
  Widget build(BuildContext context) {
    final samples = record.participants
        .where((s) => allowedIds?.contains(s.id) ?? true)
        .toList();
    final all = samples.map((p) => p.id).toList();
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            single ? '本次测量的样品 *' : '适用样品',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 2,
            children: [
              if (!single && samples.length > 1)
                ChoiceChip(
                  label: Text('全部 ' + samples.length.toString() + ' 片'),
                  selected: selected.length == samples.length,
                  onSelected: (_) => onChanged(all),
                ),
              for (final s in samples)
                FilterChip(
                  label: Text(s.label, overflow: TextOverflow.ellipsis),
                  selected: selected.contains(s.id),
                  onSelected: (value) => onChanged(
                    single
                        ? [s.id]
                        : [
                            for (final id in all)
                              if (id == s.id ? value : selected.contains(id))
                                id,
                          ],
                  ),
                ),
              if (!single)
                ChoiceChip(
                  label: const Text('待确认'),
                  selected: selected.isEmpty,
                  onSelected: (_) => onChanged([]),
                ),
            ],
          ),
          if (!single && selected.isEmpty)
            Text(
              '暂存到本次实验，确认归属后再计入样品履历。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ),
    );
  }
}

Future<List<String>?> chooseStepSamples(
  BuildContext context,
  LabRecord record, {
  List<String>? initial,
}) {
  var selected =
      initial ??
      (record.participants.length == 1
          ? [record.participants.single.id]
          : <String>[]);
  return showDialog<List<String>>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (context, refresh) => AlertDialog(
        title: const Text('选择归属'),
        scrollable: true,
        content: SizedBox(
          width: 400,
          child: SampleScopePicker(
            record: record,
            selected: selected,
            onChanged: (ids) => refresh(() => selected = ids),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, selected),
            child: const Text('确认归属'),
          ),
        ],
      ),
    ),
  );
}

Future<LabSample?> chooseExistingSample(
  BuildContext context,
  LabStore store, {
  String query = '',
  bool parent = false,
}) {
  final catalog = store.sampleCatalog;
  final latest = <String, LabRecord>{};
  for (final r in store.records) {
    for (final p in r.participants) {
      latest.putIfAbsent(p.id, () => r);
    }
  }
  var filter = query;
  return showDialog<LabSample>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (context, refresh) {
        final shown = catalog.where((sample) {
          final r = latest[sample.id];
          final haystack = [
            sample.label,
            ...sample.aliases,
            sample.batch,
            sample.material,
            sample.id,
            r?.title,
            r?.batch,
            r?.material,
            r?.project,
          ].join(' ').toLowerCase();
          return filter
              .toLowerCase()
              .trim()
              .split(RegExp(r'\s+'))
              .every(haystack.contains);
        }).toList();
        return Dialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 18,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 490, maxHeight: 620),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 8, 6, 2),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          parent ? '选择母片' : '沿用已有样品',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      IconButton(
                        tooltip: '取消',
                        onPressed: () => Navigator.pop(dialog),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                  child: TextFormField(
                    initialValue: query,
                    decoration: const InputDecoration(
                      hintText: '搜索编号、批次或材料',
                      prefixIcon: Icon(Icons.search),
                    ),
                    onChanged: (value) => refresh(() => filter = value),
                  ),
                ),
                Flexible(
                  child: shown.isEmpty
                      ? const SingleChildScrollView(
                          padding: EdgeInsets.all(16),
                          child: Text('未找到样品。可返回实验窗口输入编号，新建一片。'),
                        )
                      : ListView.separated(
                          shrinkWrap: true,
                          itemCount: shown.length,
                          separatorBuilder: (_, _) => const Divider(height: 1),
                          itemBuilder: (context, i) {
                            final s = shown[i], r = latest[s.id];
                            final info = [
                              if (s.batch.isNotEmpty) s.batch,
                              if (s.material.isNotEmpty) s.material,
                              '档案 ' + s.id.substring(0, 8),
                            ].join(' · ');
                            return ListTile(
                              title: Text(s.label),
                              subtitle: Text(
                                [
                                  info,
                                  if (s.aliases.isNotEmpty)
                                    '曾用编号　' + s.aliases.join('、'),
                                  if (r != null)
                                    '最近实验　' +
                                        r.title +
                                        ' · ' +
                                        r.created
                                            .toLocal()
                                            .toString()
                                            .substring(0, 10),
                                ].join('\n'),
                              ),
                              isThreeLine: true,
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => Navigator.pop(dialog, s),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}
