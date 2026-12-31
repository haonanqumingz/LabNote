import 'dart:convert';

import 'package:flutter/material.dart';

import 'actions.dart';
import 'flow.dart';
import 'flow_detail.dart';
import 'lab_platform.dart';
import 'instrument_mobile.dart' show openInstrumentDraft;
import 'model.dart';
import 'timer_record.dart' show openTimerDraft, timerDraftSummary;

List<MapEntry<String, String>> pendingDrafts(LabStore store) => store
    .drafts
    .entries
    .where(
      (e) =>
          e.key.startsWith('experiment.') ||
          e.key.startsWith('flow.') ||
          e.key.startsWith('step.') ||
          e.key.startsWith('audio.') ||
          e.key.startsWith('instrument.') ||
          e.key.startsWith('timer.'),
    )
    .toList();

FlowDetail? _continuation(LabStore store, String key, String raw) {
  try {
    final values = jsonDecode(key.substring(5)) as List;
    final data = jsonDecode(raw) as Map;
    if (values.length != 5 ||
        data['text'] is! Map ||
        data['samples'] is! List ||
        data['files'] is! List)
      return null;
    final project = values[0] as String, id = values[1] as String;
    final task = values[2] is String ? values[2] as String : null;
    if (task == null && jsonEncode(values[2]) != jsonEncode(['', '']))
      return null;
    final w = FlowWorkspace(store, project);
    final r = w.route(id);
    final note = values[3] as bool;
    final addition = task?.startsWith(additionDraftPrefix) == true;
    final editing = task?.startsWith('actual:') == true;
    if (editing) {
      final event = r.byKey[task!.substring(7)];
      if (event == null ||
          w.data.archived ||
          event.step.inherited ||
          event.step.sampleIds.length != 1 ||
          !r.current.containsKey(event.link.task) ||
          r.sheet.attempts[event.link.task]?.last.key != event.key)
        return null;
    }
    if (addition) {
      final root = r.byKey[task!.substring(additionDraftPrefix.length)];
      if ((!LabPlatform.current.desktop &&
              LabPlatform.current != LabPlatform.android) ||
          w.data.archived ||
          root == null ||
          !r.canSupplement(root))
        return null;
    }
    if (!w.samples.any((s) => s.id == id) ||
        (task != null &&
            !addition &&
            !editing &&
            (note ? r.taskById(task) : r.pendingTask(task)) == null) ||
        (note && w.data.archived) ||
        (!editing && !note && r.status != '进行中'))
      return null;
    return FlowDetail(
      store: store,
      project: project,
      sampleId: id,
      startEntry: true,
      resumeTask: task,
      resumeNote: note,
      resumeRepair: values[4] as bool,
      draftKey: key,
    );
  } on FormatException {
    return null;
  } on TypeError {
    return null;
  }
}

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
  final entries = pendingDrafts(store);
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
      } else if (key.startsWith('flow.')) {
        final page = _continuation(store, key, entry.value);
        if (page != null) {
          await Navigator.of(
            context,
          ).push<void>(MaterialPageRoute(builder: (_) => page));
          if (context.mounted) refresh(() {});
          return;
        }
        // Stale or unreadable drafts remain available for manual recovery.
        await showDialog<void>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('样品记录草稿'),
            scrollable: true,
            content: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('在样品库打开原样品，选择相同步骤或记录方式，即可继续填写。若步骤已删除，可复制以下内容。'),
                const SizedBox(height: 12),
                SelectableText(_flowSummary(entry.value)),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c),
                child: const Text('关闭'),
              ),
            ],
          ),
        );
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
      if (entry.key.startsWith('flow.')) {
        return Card(
          child: ListTile(
            leading: Icon(
              Icons.layers_outlined,
              color: theme.colorScheme.primary,
            ),
            title: const Text('样品记录草稿'),
            subtitle: Text(
              _flowSummary(entry.value),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Icon(Icons.info_outline),
            onTap: () => open(entry),
          ),
        );
      }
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

String _flowSummary(String raw) {
  try {
    final data = jsonDecode(raw) as Map;
    final inputs = Map<String, String>.from(data['text']);
    final labels = Map<String, String>.from(data['labels']);
    final time = DateTime.tryParse(data['time'] ?? '')?.toLocal();
    final files = List<String>.from(data['files']);
    final audio = files.where(isAudioFile).length;
    return [
      data['origin'] as String,
      if (labels.length > 1) '共同 · ' + labels.values.join('、'),
      if (time != null) time.toString().split('.').first,
      if (data['warning'] == true) '异常 · 待处理',
      for (final k in [
        'title',
        'actual',
        'note',
        'metric',
        'unit',
        'point',
        'method',
      ])
        if (inputs.containsKey(k)) inputs[k]!,
      for (final s in labels.entries)
        if (inputs.containsKey(s.key)) s.value + ' · ' + inputs[s.key]!,
      if (files.length > audio) '照片 ${files.length - audio} 张',
      if (audio > 0) '录音 $audio 段',
      if (data['recording'] != null) '有一段待恢复的录音',
    ].join('\n');
  } catch (_) {
    return '草稿内容暂时无法读取，原文已保留。';
  }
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
