import 'package:flutter/material.dart';

import 'model.dart';
import 'flow.dart';

/// A new experiment is only created when its recovered step can be saved too.
Future<LabRecord?> chooseDraftDestination(
  BuildContext context,
  LabStore store, {
  required String content,
}) {
  final records = store.records.where((r) => !isComparisonGroup(r)).toList();
  LabRecord? selected;
  var create = records.isEmpty;
  var title = '', sample = '';
  return showDialog<LabRecord>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) {
        final ready = create
            ? title.trim().isNotEmpty && sample.trim().isNotEmpty
            : selected != null;
        return AlertDialog(
          title: Text('另存$content'),
          scrollable: true,
          content: SizedBox(
            width: 400,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('保存后会新增一条记录，并清除此草稿。'),
                if (records.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue: create ? 'new' : selected?.id,
                    decoration: const InputDecoration(labelText: '保存到哪个实验？'),
                    items: [
                      const DropdownMenuItem(
                        value: 'new',
                        child: Text('＋ 新建实验'),
                      ),
                      for (final r in records)
                        DropdownMenuItem(
                          value: r.id,
                          child: Text(
                            '${r.sampleLabel} · ${r.title}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (id) => update(() {
                      create = id == 'new';
                      selected = records.where((r) => r.id == id).firstOrNull;
                    }),
                  ),
                ],
                if (create) ...[
                  const SizedBox(height: 12),
                  TextFormField(
                    initialValue: title,
                    maxLength: 100,
                    decoration: const InputDecoration(
                      labelText: '实验名称 *',
                      counterText: '',
                    ),
                    onChanged: (v) => update(() => title = v),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    initialValue: sample,
                    maxLength: 100,
                    decoration: const InputDecoration(
                      labelText: '样品编号 *',
                      counterText: '',
                    ),
                    onChanged: (v) => update(() => sample = v),
                  ),
                ] else if (selected case final record?) ...[
                  const SizedBox(height: 12),
                  Text(
                    '${record.title} · ${record.sampleLabel}（${record.project}）',
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: !ready
                  ? null
                  : () => Navigator.pop(
                      context,
                      create
                          ? LabRecord(
                              title: title.trim(),
                              sample: sample.trim(),
                            )
                          : selected,
                    ),
              child: const Text('确认保存'),
            ),
          ],
        );
      },
    ),
  );
}
