import 'package:flutter/material.dart';
import 'model.dart';

Future<bool> deleteExperiment(
  BuildContext context,
  LabStore store,
  LabRecord record,
) => _confirm(context, store, record, null);

Future<bool> deleteStep(
  BuildContext context,
  LabStore store,
  LabRecord record,
  LabStep step,
) => _confirm(context, store, record, step);

Future<bool> _confirm(
  BuildContext context,
  LabStore store,
  LabRecord record,
  LabStep? step,
) async {
  final agreed = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      scrollable: true,
      title: Text(
        step != null
            ? '删除这条记录？'
            : record.flow == null
            ? '删除实验？'
            : '移除项目方案和样品记录？',
      ),
      content: Text(
        step == null && record.flow != null
            ? '「${record.project}」的方案、样品进度、返工历史及 ${record.steps.length} 条记录将移入回收站。独立实验和分组仍保留。此操作会同步到配对设备。'
            : step == null
            ? '「${record.title}」和其中的 ${record.steps.length} 条记录将一起移入回收站。\n\n下次同步会更新配对设备。可随时恢复，电脑上已导出的文件会保留。'
            : '只移除「${record.title}」里的「${step.title}」，保留其他记录。\n\n此操作会同步到配对设备，可从回收站恢复。',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog, false),
          child: const Text('取消'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(dialog).colorScheme.error,
            foregroundColor: Theme.of(dialog).colorScheme.onError,
          ),
          onPressed: () => Navigator.pop(dialog, true),
          child: const Text('移入回收站'),
        ),
      ],
    ),
  );
  if (agreed != true || !context.mounted) return false;
  final messenger = ScaffoldMessenger.of(context);
  try {
    await store.setDeleted(record, true, step: step);
    if (messenger.mounted) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(step == null ? '实验已移入回收站' : '记录已移入回收站'),
            action: SnackBarAction(
              label: '撤销',
              onPressed: () {
                final updated = (step == null ? store.trash : store.records)
                    .where((r) => r.id == record.id)
                    .firstOrNull;
                if (updated != null) _restore(messenger, store, updated, step);
              },
            ),
          ),
        );
    }
    return true;
  } catch (error) {
    if (messenger.mounted) {
      messenger.showSnackBar(SnackBar(content: Text('删除未完成。$error')));
    }
    return false;
  }
}

Future<void> _restore(
  ScaffoldMessengerState messenger,
  LabStore store,
  LabRecord record,
  LabStep? step,
) async {
  String result;
  try {
    await store.setDeleted(record, false, step: step);
    result = record.trashBatch != null
        ? (record.sampleSource != null ? '样品已恢复到原项目' : '已恢复整个项目')
        : step == null
        ? '已恢复到实验列表'
        : '已恢复到原实验';
  } catch (error) {
    result = '恢复未完成。$error';
  }
  if (messenger.mounted) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(result)));
  }
}

Future<void> _clear(BuildContext context, LabStore store) async {
  final version = store.dataVersion;
  final count = store.trashCount;
  if (count == 0) return;
  final confirm = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('永久清空回收站？'),
      scrollable: true,
      content: Text(
        '将彻底删除回收站中的 $count 项内容、相关历史和不再使用的附件。下次同步也会清理配对设备中的对应内容。建议先完成两端同步并备份，以免丢失尚未同步的修改。\n\n此操作无法撤销。已有备份、电脑导出文件及已复制或关联的仪器原件会保留。新版会保留本机草稿和未提交的录音，可在草稿箱找回。',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog, false),
          child: const Text('取消'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(dialog).colorScheme.error,
            foregroundColor: Theme.of(dialog).colorScheme.onError,
          ),
          onPressed: () => Navigator.pop(dialog, true),
          child: const Text('确认永久删除'),
        ),
      ],
    ),
  );
  if (confirm != true || !context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  try {
    await store.emptyTrash(version);
    if (messenger.mounted)
      messenger.showSnackBar(const SnackBar(content: Text('回收站已清空')));
  } catch (_) {
    if (messenger.mounted)
      messenger.showSnackBar(
        const SnackBar(content: Text('未能清空，请重新检查回收站内容和本机存储。')),
      );
  }
}

Future<void> openTrash(BuildContext context, LabStore store) async {
  ScaffoldMessenger.of(context).hideCurrentSnackBar();
  await Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => Scaffold(
        appBar: AppBar(
          title: const Text('回收站'),
          actions: [
            ListenableBuilder(
              listenable: store,
              builder: (context, _) => store.trashCount == 0
                  ? const SizedBox.shrink()
                  : TextButton(
                      onPressed: () => _clear(context, store),
                      child: Text(
                        '清空回收站',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
            ),
          ],
        ),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: ListenableBuilder(
                listenable: store,
                builder: (context, _) => _contents(context, store),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

Widget _contents(BuildContext context, LabStore store) {
  final entries = <({LabRecord record, LabStep? step, DateTime when})>[
    for (final r in store.trashEntries)
      (record: r, step: null, when: r.deletedAt!),
    for (final r in store.records)
      for (final s in r.deletedSteps) (record: r, step: s, when: s.deletedAt!),
  ]..sort((a, b) => b.when.compareTo(a.when));
  final theme = Theme.of(context);
  if (entries.isEmpty) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.delete_outline,
            size: 46,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(height: 12),
          Text('回收站为空', style: theme.textTheme.titleMedium),
          const SizedBox(height: 6),
          const Text('删除的项目、样品、实验和单条记录会保留在这里。'),
        ],
      ),
    );
  }
  return ListView.separated(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    itemCount: entries.length + 1,
    separatorBuilder: (_, _) => const Divider(height: 1),
    itemBuilder: (context, i) {
      if (i == 0) {
        return const Padding(
          padding: EdgeInsets.only(bottom: 14),
          child: Text('这里的内容不会自动清空。恢复实验会带回附件，恢复单条记录会放回原来的位置。'),
        );
      }
      final item = entries[i - 1], record = item.record, step = item.step;
      final batch = record.trashBatch != null;
      final label = batch
          ? '${record.project} · ${store.trashGroup(record).fold<int>(0, (n, r) => n + r.steps.length)} 条记录'
          : step == null
          ? '实验 · ${record.sample} · ${record.steps.length} 条记录'
          : '记录 · ${record.title} · ${record.sample}';
      return ListTile(
        contentPadding: const EdgeInsets.symmetric(vertical: 6),
        title: Text(
          batch
              ? (record.sampleSource == null
                    ? '项目 · ${record.project}'
                    : '样品 · ${record.sample}')
              : step?.title ?? record.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text('$label\n${item.when.toString().substring(0, 16)} 删除'),
        trailing: TextButton(
          onPressed: () =>
              _restore(ScaffoldMessenger.of(context), store, record, step),
          child: const Text('恢复'),
        ),
      );
    },
  );
}
