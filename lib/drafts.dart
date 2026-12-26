import 'dart:convert';

import 'package:flutter/material.dart';

import 'actions.dart';
import 'instrument_mobile.dart' show openInstrumentDraft;
import 'model.dart';
import 'timer_record.dart' show openTimerDraft, timerDraftSummary;

Future<void> openDrafts(BuildContext context, LabStore store) async {
  ScaffoldMessenger.of(context).hideCurrentSnackBar();
  await Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => Scaffold(
        appBar: AppBar(title: const Text('本机草稿箱')),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: ListenableBuilder(
                listenable: store,
                builder: (_, _) => StatefulBuilder(
                  builder: (context, refresh) =>
                      _contents(context, store, refresh),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

Widget _contents(BuildContext context, LabStore store, StateSetter refresh) {
  final theme = Theme.of(context);
  final entries = store.drafts.entries
      .where(
        (e) =>
            e.key.startsWith('experiment.') ||
            e.key.startsWith('step.') ||
            e.key.startsWith('audio.') ||
            e.key.startsWith('instrument.') ||
            e.key.startsWith('timer.'),
      )
      .toList();
  if (entries.isEmpty) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.drafts_outlined,
            size: 46,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(height: 12),
          const Text('本机暂无草稿'),
        ],
      ),
    );
  }
  final records = {for (final r in store.records) r.id: r};
  Future<void> open(MapEntry<String, String> entry) async {
    final key = entry.key;
    try {
      if (store.readDraft(key) != entry.value) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('草稿已变化，请重新选择。')));
      } else if (key.startsWith('audio.')) {
        await openAudioDraft(context, store, key);
      } else if (key.startsWith('instrument.')) {
        await openInstrumentDraft(context, store, key);
      } else if (key.startsWith('timer.')) {
        await openTimerDraft(context, store, key);
      } else {
        await openFormDraft(context, store, key);
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('无法打开草稿，请检查本机存储。')));
      }
    } finally {
      // Draft writes do not notify the entire app while someone is typing.
      if (context.mounted) refresh(() {});
    }
  }

  return ListView.builder(
    padding: const EdgeInsets.all(16),
    itemCount: entries.length + 1,
    itemBuilder: (_, index) {
      if (index == 0) {
        return const Padding(
          padding: EdgeInsets.only(bottom: 12),
          child: Text('草稿仅保存在这台设备上。保存到实验后，记录才会参与同步。'),
        );
      }
      final entry = entries[index - 1];
      final key = entry.key, parts = key.split('.');
      final id = parts.first == 'experiment' ? parts.last : parts[1];
      final record = records[id];
      final (label, icon) = switch (parts.first) {
        'audio' => ('录音', Icons.mic_none),
        'timer' => ('计时', Icons.timer_outlined),
        'instrument' => ('仪器数据登记', Icons.folder_outlined),
        'step' when parts.last == 'measurement' => ('逐片测量', Icons.straighten),
        'step' => (parts.last == 'new' ? '新增步骤' : '编辑步骤', Icons.edit_note),
        _ when key == 'experiment.new' => ('新建实验', Icons.science_outlined),
        _ when parts[1] == 'copy' => ('相似实验', Icons.copy_outlined),
        _ => ('编辑实验', Icons.science_outlined),
      };
      final detached = record == null && key != 'experiment.new'
          ? '原实验已移除'
          : (parts.first == 'step' || parts.first == 'instrument') &&
                parts.last != 'new' &&
                parts.last != 'measurement' &&
                record?.steps.any((step) => step.id == parts.last) == false
          ? '原步骤已移除'
          : null;
      final description = _summary(entry, record);
      return Card(
        child: ListTile(
          leading: Icon(icon, color: theme.colorScheme.primary),
          title: Text(detached == null ? label : '$label · $detached'),
          subtitle: description.isEmpty
              ? null
              : Text(description, maxLines: 3, overflow: TextOverflow.ellipsis),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => open(entry),
        ),
      );
    },
  );
}

String _summary(MapEntry<String, String> entry, LabRecord? record) {
  final lines = [if (record != null) '${record.title} · ${record.sample}'];
  if (entry.key.startsWith('timer.')) {
    lines.add(timerDraftSummary(entry.value));
  } else {
    try {
      final data = jsonDecode(entry.value) as Map<String, dynamic>;
      if (record == null && data['source'] is String) lines.add(data['source']);
      if (entry.key.startsWith('audio.')) {
        final time = DateTime.tryParse('${data["started"]}');
        lines.add(
          time == null
              ? '打开检查录音文件'
              : time.toLocal().toString().split('.').first,
        );
      } else {
        final inputs = Map<String, String>.from(data['inputs']);
        final values = inputs.values
            .map((v) => v.trim())
            .where((v) => v.isNotEmpty)
            .take(2);
        if (values.isNotEmpty) lines.add(values.join(' · '));
      }
    } catch (_) {
      lines.add('草稿读取异常，点击查看');
    }
  }
  return lines.join('\n');
}
