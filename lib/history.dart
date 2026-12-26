import 'package:flutter/material.dart';

import 'media.dart' show previewFile;
import 'model.dart';

String _time(DateTime value) {
  final t = value.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${t.year}年${t.month}月${t.day}日 ${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
}

String _summary(LabRecord r) {
  final files = r.steps.fold<int>(
    0,
    (count, step) => count + step.files.length,
  );
  return [
    if (r.samples.isNotEmpty) r.sampleLabel,
    '${r.steps.length} 条记录',
    if (files > 0) '$files 个附件',
    if (r.deletedAt != null) '当时在回收站',
  ].join(' · ');
}

Widget _center(Widget child) => SafeArea(
  child: Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 740),
      child: child,
    ),
  ),
);

Future<void> openHistory(
  BuildContext context,
  LabStore store,
  LabRecord record,
) async {
  final restored = await Navigator.of(context).push<bool>(
    MaterialPageRoute(
      builder: (page) => Scaffold(
        appBar: AppBar(title: const Text('历史版本')),
        body: _center(
          ListenableBuilder(
            listenable: store,
            builder: (_, _) {
              final current = store.records
                  .where((r) => r.id == record.id)
                  .firstOrNull;
              if (current == null)
                return const Center(child: Text('实验已删除，请先查看回收站。'));
              final versions = store.historyFor(record.id);
              return _list(page, store, current, versions);
            },
          ),
        ),
      ),
    ),
  );
  if (restored == true && context.mounted) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('已恢复，之前的版本仍可在历史版本中找到。')));
  }
}

Widget _list(
  BuildContext page,
  LabStore store,
  LabRecord current,
  List<LabRecord> versions,
) {
  final theme = Theme.of(page);
  return ListView.separated(
    padding: const EdgeInsets.all(16),
    itemCount: versions.length + 1,
    separatorBuilder: (_, _) => const Divider(height: 1),
    itemBuilder: (_, index) {
      if (index == 0) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '当前版本 · ${_time(current.updated)}',
              style: theme.textTheme.labelLarge,
            ),
            const SizedBox(height: 6),
            Text(current.title, style: theme.textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(_summary(current)),
            const SizedBox(height: 22),
            Text(
              versions.isEmpty
                  ? '暂无历史版本。下一次修改后，可在这里找回修改前的内容。'
                  : '选择旧版本查看内容，确认后才会恢复。',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
          ],
        );
      }
      final previous = versions[index - 1];
      return ListTile(
        contentPadding: const EdgeInsets.symmetric(vertical: 6),
        title: Text(_time(previous.updated)),
        subtitle: Text('${previous.title}\n${_summary(previous)}'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () async {
          final restored = await Navigator.of(page).push<bool>(
            MaterialPageRoute(
              builder: (preview) => _preview(preview, store, current, previous),
            ),
          );
          if (restored == true && page.mounted) Navigator.of(page).pop(true);
        },
      );
    },
  );
}

Widget _preview(
  BuildContext page,
  LabStore store,
  LabRecord current,
  LabRecord previous,
) {
  final theme = Theme.of(page);
  return Scaffold(
    appBar: AppBar(title: const Text('版本预览')),
    body: _center(
      ListenableBuilder(
        listenable: store,
        builder: (_, _) {
          // A purge can redact steps in place without changing the revision id.
          if (!store.records.contains(current)) {
            return const Center(child: Text('实验已更新，请返回历史版本列表重新选择。'));
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: previous.allSteps.length + 1,
                  separatorBuilder: (_, _) => const Divider(height: 30),
                  itemBuilder: (context, index) {
                    if (index != 0)
                      return _step(
                        context,
                        store,
                        previous,
                        previous.allSteps[index - 1],
                      );
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '保存于 ${_time(previous.updated)}',
                          style: theme.textTheme.labelLarge,
                        ),
                        const SizedBox(height: 8),
                        Text(previous.title, style: theme.textTheme.titleLarge),
                        Text(
                          '来源　' + previous.origin,
                          style: theme.textTheme.bodySmall,
                        ),
                        const SizedBox(height: 10),
                        if (previous.project.isNotEmpty)
                          Text('项目　${previous.project}'),
                        if (previous.samples.isNotEmpty)
                          Text('样品　${previous.sampleLabel}'),
                        if (previous.batch.isNotEmpty)
                          Text('批次　' + previous.batch),
                        if (previous.purpose.isNotEmpty)
                          Text('目的　' + previous.purpose),
                        if (previous.conclusion.isNotEmpty)
                          Text('结论　' + previous.conclusion),
                        if (previous.material.isNotEmpty)
                          Text('材料　${previous.material}'),
                        Text('开始　${_time(previous.created)}'),
                        Text(previous.done ? '已完成' : '进行中'),
                        if (previous.allSteps.isEmpty) const Text('此版本没有实验记录。'),
                      ],
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: FilledButton.icon(
                  onPressed: () => _confirm(page, store, current, previous),
                  icon: const Icon(Icons.restore),
                  label: const Text('恢复此版本'),
                ),
              ),
            ],
          );
        },
      ),
    ),
  );
}

Widget _step(
  BuildContext context,
  LabStore store,
  LabRecord previous,
  LabStep step,
) {
  final text = Theme.of(context).textTheme;
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(_time(step.time), style: text.bodySmall),
      const SizedBox(height: 4),
      Text(step.title, style: text.titleMedium),
      Text('适用样品　' + previous.scopeLabel(step)),
      if (step.deletedAt != null) const Text('此记录在该版本的回收站中。'),
      for (final field in step.fields.entries)
        Text('${field.key}　${field.value}'),
      if (step.note.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: SelectableText(step.note),
        ),
      if (step.files.isNotEmpty)
        Wrap(
          spacing: 8,
          children: [
            for (final (i, name) in step.files.indexed)
              _attachment(context, store, name, i + 1),
          ],
        ),
    ],
  );
}

Widget _attachment(
  BuildContext context,
  LabStore store,
  String name,
  int index,
) {
  final extension = name.split('.').last.toUpperCase();
  final audio = extension == 'M4A' || extension == 'WAV';
  return OutlinedButton.icon(
    onPressed: () => previewFile(context, store, name),
    icon: Icon(audio ? Icons.play_arrow : Icons.image_outlined, size: 18),
    label: Text('${audio ? '录音' : '照片'} $index · $extension'),
  );
}

Future<void> _confirm(
  BuildContext page,
  LabStore store,
  LabRecord current,
  LabRecord previous,
) async {
  final accepted = await showDialog<bool>(
    context: page,
    builder: (dialog) => AlertDialog(
      scrollable: true,
      title: const Text('恢复此版本？'),
      content: Text(
        '将恢复「${previous.title}」在 ${_time(previous.updated)} 保存的内容，包括当时的记录和附件。\n\n'
        '现在的版本会留在历史版本中，之后仍可找回。下次同步时，配对设备也会收到这次修改。',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog, false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialog, true),
          child: const Text('确认恢复'),
        ),
      ],
    ),
  );
  if (accepted != true || !page.mounted || !store.records.contains(current))
    return;
  try {
    await store.restoreVersion(current, previous);
    if (page.mounted) Navigator.pop(page, true);
  } catch (error) {
    if (!page.mounted) return;
    final message = error is StateError ? error.message : '恢复失败，请检查本机存储空间后重试。';
    ScaffoldMessenger.of(page).showSnackBar(SnackBar(content: Text(message)));
  }
}
