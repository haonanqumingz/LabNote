import 'dart:convert';

import 'package:flutter/material.dart';

import 'model.dart';
import 'flow.dart';
import 'sample_picker.dart';

typedef _Entry = ({LabRecord record, LabStep step});

Iterable<_Entry> _entries(LabStore store) sync* {
  for (final record in store.records) {
    for (final step in record.steps) {
      if (step.instrument != null) yield (record: record, step: step);
    }
  }
}

bool _pending(_Entry item) =>
    item.step.instrument!.status == InstrumentStatus.pending;

String _date(DateTime time) => time.toLocal().toString().substring(0, 16);
String? _relatedName(LabRecord record, InstrumentInfo info) {
  if (info.stepId == null) return null;
  final index = record.steps.indexWhere((s) => s.id == info.stepId);
  if (index < 0) return '原步骤已移除';
  final related = record.steps[index];
  return related.title + ' · ' + _date(related.time);
}

class InstrumentInboxButton extends StatelessWidget {
  const InstrumentInboxButton({
    super.key,
    required this.store,
    required this.onNew,
  });
  final LabStore store;
  final Future<void> Function() onNew;

  Future<void> _new(BuildContext context) async {
    if (store.records.every(isComparisonGroup)) {
      await onNew();
      if (!context.mounted || store.current == null) return;
    }
    final records = store.records.where((r) => !isComparisonGroup(r)).toList();
    final record = records.length == 1
        ? records.first
        : await showDialog<LabRecord>(
            context: context,
            builder: (dialog) => SimpleDialog(
              title: const Text('选择要登记的实验'),
              children: [
                for (final r in records)
                  ListTile(
                    title: Text(r.title),
                    subtitle: Text(
                      [
                        r.sampleLabel,
                        r.batch,
                        _date(r.created),
                      ].where((s) => s.isNotEmpty).join(' · '),
                    ),
                    onTap: () => Navigator.pop(dialog, r),
                  ),
              ],
            ),
          );
    if (record != null && context.mounted)
      await editInstrument(context, store, record);
  }

  @override
  Widget build(BuildContext context) {
    final pending = _entries(store).where(_pending).length;
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: () => Navigator.of(
                context,
              ).push<void>(MaterialPageRoute(builder: (_) => _Inbox(store))),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 13,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.folder_outlined,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Wrap(
                        spacing: 12,
                        runSpacing: 3,
                        children: [
                          const Text(
                            '仪器数据',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                          Text(
                            '待归档 $pending',
                            style: TextStyle(
                              color: pending > 0
                                  ? theme.colorScheme.primary
                                  : theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right, size: 18),
                  ],
                ),
              ),
            ),
          ),
          TextButton.icon(
            onPressed: () => _new(context),
            icon: const Icon(Icons.add, size: 17),
            label: const Text('登记'),
          ),
          const SizedBox(width: 4),
        ],
      ),
    );
  }
}

class _Inbox extends StatefulWidget {
  const _Inbox(this.store);
  final LabStore store;
  @override
  State<_Inbox> createState() => _InboxState();
}

class _InboxState extends State<_Inbox> {
  late bool pendingOnly = _entries(widget.store).any(_pending);

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('仪器数据')),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListenableBuilder(
            listenable: widget.store,
            builder: (context, _) {
              final all = _entries(widget.store).toList()
                ..sort((a, b) => b.step.time.compareTo(a.step.time));
              final waiting = all.where(_pending).toList();
              final rows = pendingOnly ? waiting : all;
              return ListView.builder(
                padding: const EdgeInsets.all(16),
                itemCount: rows.length + 1,
                itemBuilder: (_, index) {
                  if (index == 0)
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SegmentedButton<bool>(
                          segments: [
                            ButtonSegment(
                              value: true,
                              label: Text('待归档 ' + waiting.length.toString()),
                            ),
                            ButtonSegment(
                              value: false,
                              label: Text('全部 ' + all.length.toString()),
                            ),
                          ],
                          selected: {pendingOnly},
                          onSelectionChanged: (choice) =>
                              setState(() => pendingOnly = choice.single),
                        ),
                        const SizedBox(height: 14),
                        const Text('原始文件留在电脑。用 U 盘带回文件后，在电脑的「数据归档」里核对并归档。'),
                        const SizedBox(height: 12),
                        if (rows.isEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 40),
                            child: Center(
                              child: Text(pendingOnly ? '暂无待归档数据' : '尚未登记仪器数据'),
                            ),
                          ),
                      ],
                    );
                  final (:record, :step) = rows[index - 1];
                  return Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            record.title,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          Text(
                            _date(step.time),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          const SizedBox(height: 6),
                          InstrumentSummary(
                            widget.store,
                            record,
                            step,
                            showDevice: true,
                          ),
                        ],
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ),
    ),
  );
}

class InstrumentSummary extends StatelessWidget {
  const InstrumentSummary(
    this.store,
    this.record,
    this.step, {
    super.key,
    this.showDevice = false,
  });
  final LabStore store;
  final LabRecord record;
  final LabStep step;
  final bool showDevice;
  @override
  Widget build(BuildContext context) {
    final info = step.instrument!;
    final related = _relatedName(record, info);
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => editInstrument(context, store, record, step: step),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      [
                        if (showDevice) info.device,
                        info.status.label,
                        if (info.registered)
                          info.files.length.toString() + ' 个文件',
                      ].join(' · '),
                      style: TextStyle(
                        color: theme.colorScheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Icon(
                    info.registered ? Icons.chevron_right : Icons.edit_outlined,
                    size: 18,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text('样品 · ' + record.scopeLabel(step)),
              if (related != null) Text('关联 · ' + related),
              if (info.registered)
                Text(
                  info.files.first.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                )
              else if (info.expectedName.isNotEmpty)
                Text(info.expectedName),
              if (info.location.isNotEmpty) Text(info.location),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> _viewFiles(BuildContext context, LabRecord record, LabStep step) {
  final info = step.instrument!;
  final related = _relatedName(record, info);
  return Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => Scaffold(
        appBar: AppBar(title: const Text('仪器文件清单')),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: ListView.builder(
                padding: const EdgeInsets.all(18),
                itemCount: info.files.length + 1,
                itemBuilder: (context, index) {
                  if (index == 0)
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          info.device + ' · ' + info.status.label,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 10),
                        Text(record.title + ' · ' + record.scopeLabel(step)),
                        if (related != null) Text('关联步骤　' + related),
                        if (info.archivedAt != null)
                          Text('核对时间　' + _date(info.archivedAt!)),
                        if (info.expectedName.isNotEmpty)
                          Text('登记文件名　' + info.expectedName),
                        if (info.location.isNotEmpty)
                          Text('存放提示　' + info.location),
                        if (step.note.isNotEmpty) SelectableText(step.note),
                        const SizedBox(height: 14),
                        Text(
                          info.status == InstrumentStatus.linked
                              ? '仅关联电脑上的原文件夹。移动或更改文件后，请在电脑上重新核对。'
                              : '原件已复制到归档电脑。此处只显示上次同步的清单。',
                        ),
                        const Divider(height: 28),
                        Text(
                          '共 ' + info.files.length.toString() + ' 个文件',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ],
                    );
                  final file = info.files[index - 1];
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.insert_drive_file_outlined),
                    title: SelectableText(file.name),
                    subtitle: Text(file.bytes.toString() + ' 字节'),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

String _draftKey(LabRecord record, LabStep? step) =>
    'instrument.' + record.id + '.' + (step?.id ?? 'new');

class _Registration {
  final String revision, source;
  final Map<String, String> inputs;
  String? related;
  List<String> scope;
  bool locationOnly;

  _Registration(LabRecord record, LabStep? step, LabStep? relatedStep)
    : revision = record.revision,
      source = record.title + ' · ' + record.sampleLabel,
      related = step?.instrument?.stepId ?? relatedStep?.id,
      scope = step?.sampleIds ?? _defaultScope(record, relatedStep),
      locationOnly = step?.instrument?.status == InstrumentStatus.location,
      inputs = {
        'device': step?.instrument?.device ?? '',
        'expectedName': step?.instrument?.expectedName ?? '',
        'location': step?.instrument?.location ?? '',
        'note': step?.note ?? '',
      };

  _Registration.fromJson(Map<String, dynamic> data)
    : revision = data['revision'],
      source = data['source'],
      inputs = Map<String, String>.from(data['inputs']),
      related = data['related'],
      scope = List<String>.from(data['scope']),
      locationOnly = data['locationOnly'] {
    if (!inputs.keys.toSet().containsAll([
      'device',
      'expectedName',
      'location',
      'note',
    ])) {
      throw const FormatException('草稿内容不完整。');
    }
  }

  String encode(LabRecord record, LabStep? step) => jsonEncode({
    'revision': revision,
    'source': [
      record.title,
      if (step != null) step.title,
      scope.isEmpty
          ? '样品待确认'
          : record.participants
                .where((s) => scope.contains(s.id))
                .map((s) => s.label)
                .join('、'),
      if (locationOnly) '仅记位置',
    ].join(' · '),
    'inputs': inputs,
    'related': related,
    'scope': scope,
    'locationOnly': locationOnly,
  });

  String get preview =>
      [source, ...inputs.values.where((s) => s.trim().isNotEmpty)].join('\n');
}

List<String> _defaultScope(LabRecord record, LabStep? related) {
  final ids =
      related?.sampleIds ?? record.participants.map((s) => s.id).toList();
  return ids.length == 1 ? ids : [];
}

Future<void> openInstrumentDraft(
  BuildContext context,
  LabStore store,
  String key,
) async {
  final parts = key.split('.');
  final record = store.records.where((r) => r.id == parts[1]).firstOrNull;
  final step = record?.steps.where((s) => s.id == parts.last).firstOrNull;
  if (record == null ||
      parts.length != 3 ||
      (parts.last != 'new' && step?.instrument?.registered != false)) {
    final raw = store.readDraft(key);
    if (raw != null && context.mounted)
      await _recover(context, store, key, raw, null);
    return;
  }
  await editInstrument(context, store, record, step: step);
}

Future<_Registration?> _recover(
  BuildContext context,
  LabStore store,
  String key,
  String raw,
  LabRecord? record,
) async {
  _Registration? draft;
  try {
    draft = _Registration.fromJson(jsonDecode(raw));
  } catch (_) {
    // A damaged draft remains available to copy or discard explicitly.
  }
  final attached = record != null && draft?.revision == record.revision;
  final action = await showDialog<String>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(attached ? '本机有仪器登记草稿' : '草稿的原记录已变更'),
      scrollable: true,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!attached) const Text('请复制需要的内容，再重新登记。为保护现有记录，此草稿不能直接保存。 \n'),
          SelectableText(draft?.preview ?? raw),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog, 'discard'),
          child: const Text('放弃草稿'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('返回'),
        ),
        if (attached)
          FilledButton(
            onPressed: () => Navigator.pop(dialog, 'restore'),
            child: const Text('继续填写'),
          ),
      ],
    ),
  );
  if (!context.mounted) return null;
  if (action == 'restore') return draft;
  if (action == 'discard') {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('确认删除这份草稿？'),
        content: const Text('只删除本机草稿，已保存的记录不受影响。删除后无法恢复草稿。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('删除草稿'),
          ),
        ],
      ),
    );
    if (confirmed == true && store.readDraft(key) == raw)
      store.writeDraft(key, null);
  }
  return null;
}

/// Registration metadata is shared between platforms. File access stays on Windows.
Future<bool> editInstrument(
  BuildContext context,
  LabStore store,
  LabRecord record, {
  LabStep? step,
  LabStep? related,
}) async {
  // Use the current step itself, even if a caller kept an older snapshot.
  final target = record.steps.where((item) => item.id == step?.id).firstOrNull;
  if (!store.records.any(
        (r) => r.id == record.id && r.revision == record.revision,
      ) ||
      (step != null && target?.instrument == null) ||
      (related != null &&
          !record.steps.any(
            (s) => s.id == related.id && s.instrument == null,
          ))) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('实验已变化，请重新打开。')));
    return false;
  }
  if (target?.instrument?.registered == true) {
    await _viewFiles(context, record, target!);
    return false;
  }
  final key = _draftKey(record, target);
  try {
    final raw = store.readDraft(key);
    final form = raw == null
        ? _Registration(record, target, related)
        : await _recover(context, store, key, raw, record);
    if (!context.mounted || form == null) return false;
    return await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            fullscreenDialog: true,
            builder: (_) =>
                _RegistrationEditor(store, record, target, form, raw),
          ),
        ) ??
        false;
  } catch (_) {
    if (context.mounted)
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('无法打开仪器登记，请检查本机存储。')));
    return false;
  }
}

class _RegistrationEditor extends StatefulWidget {
  const _RegistrationEditor(
    this.store,
    this.record,
    this.step,
    this.form,
    this.raw,
  );
  final LabStore store;
  final LabRecord record;
  final LabStep? step;
  final _Registration form;
  final String? raw;

  @override
  State<_RegistrationEditor> createState() => _RegistrationEditorState();
}

class _RegistrationEditorState extends State<_RegistrationEditor> {
  late final _key = _draftKey(widget.record, widget.step);
  late String? _lastSaved = widget.raw;
  _Registration get form => widget.form;
  LabStep? get _source => widget.record.steps
      .where((s) => s.id == form.related && s.instrument == null)
      .firstOrNull;
  String? error;
  bool saving = false;
  bool draftFailed = false;

  void _checkDraft() {
    if (widget.store.readDraft(_key) != _lastSaved)
      throw const FormatException('本机草稿已变化，请先复制内容，再重新打开草稿箱。');
  }

  void _change() {
    if (saving) return;
    String? problem;
    try {
      _checkDraft();
      final raw = form.encode(widget.record, _source);
      widget.store.writeDraft(_key, raw);
      _lastSaved = raw;
    } on FormatException catch (e) {
      problem = e.message;
    } catch (_) {
      problem = '无法暂存草稿，请检查本机存储。';
    }
    setState(() {
      error = problem;
      draftFailed = problem != null;
    });
  }

  Future<void> _save() async {
    if (saving) return;
    setState(() => saving = true);
    final record = widget.record, previous = widget.step;
    try {
      _checkDraft();
      if (!widget.store.records.any(
        (r) => r.id == record.id && r.revision == form.revision,
      )) {
        throw const FormatException('实验已变更，请先复制内容，再打开最新实验核对。');
      }
      if (form.related != null && _source == null) {
        throw const FormatException('原步骤已移除，请重新选择关联步骤。');
      }
      final note = form.inputs['note']!.trim();
      if (RegExp(
        r'([a-zA-Z]:[/\\]|\\\\|^/|file://)',
        caseSensitive: false,
        multiLine: true,
      ).hasMatch(note)) {
        throw const FormatException('备注会参与同步，请去掉电脑文件路径。');
      }
      final info = InstrumentInfo(
        device: form.inputs['device']!.trim(),
        expectedName: form.inputs['expectedName']!.trim(),
        location: form.inputs['location']!.trim(),
        status: form.locationOnly
            ? InstrumentStatus.location
            : InstrumentStatus.pending,
        stepId: form.related,
      );
      final updated = LabStep(
        id: previous?.id,
        time: previous?.time,
        enteredAt: previous?.enteredAt,
        kind: 'instrument',
        title: info.device + ' · 仪器数据',
        instrument: info,
        note: note,
        sampleIds: form.scope,
      );
      await widget.store.save(
        record.edit(
          steps: [
            for (final s in record.allSteps)
              if (s.id == previous?.id) updated else s,
            if (previous == null) updated,
          ],
        ),
      );
    } catch (e) {
      if (mounted)
        setState(() {
          saving = false;
          error = e is FormatException ? e.message : '未能保存，请核对实验是否已更新或检查存储空间。';
        });
      return;
    }
    try {
      if (widget.store.readDraft(_key) == _lastSaved)
        widget.store.writeDraft(_key, null);
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('登记已保存，本机草稿未能清除。')));
    }
    if (mounted) Navigator.pop(context, true);
  }

  Widget _field(String key, String label, String hint, {int lines = 1}) =>
      Padding(
        padding: const EdgeInsets.only(top: 14),
        child: TextFormField(
          key: ValueKey('instrument.' + key),
          initialValue: form.inputs[key],
          minLines: lines,
          maxLines: lines,
          textInputAction: lines == 1
              ? TextInputAction.next
              : TextInputAction.newline,
          decoration: InputDecoration(
            labelText: label,
            hintText: hint,
            border: const OutlineInputBorder(),
          ),
          onChanged: (value) {
            form.inputs[key] = value;
            _change();
          },
        ),
      );

  @override
  Widget build(BuildContext context) {
    final record = widget.record;
    final source = _source;
    final theme = Theme.of(context);
    return PopScope<bool>(
      canPop: !saving && !draftFailed,
      onPopInvokedWithResult: (popped, _) async {
        if (popped || !draftFailed || saving) return;
        final close = await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: const Text('草稿未保存'),
            content: const Text('退出会丢失最新填写的内容，建议先复制文字。仍要退出吗？'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: const Text('继续填写'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: const Text('退出'),
              ),
            ],
          ),
        );
        if (context.mounted && close == true) Navigator.pop(context);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.step == null ? '登记仪器数据' : '更正登记'),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: FilledButton(
                onPressed: saving ? null : _save,
                child: const Text('保存登记'),
              ),
            ),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 580),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (error != null)
                    Semantics(
                      liveRegion: true,
                      child: ColoredBox(
                        color: theme.colorScheme.errorContainer,
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(
                            error!,
                            style: TextStyle(
                              color: theme.colorScheme.onErrorContainer,
                            ),
                          ),
                        ),
                      ),
                    ),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(record.title, style: theme.textTheme.titleLarge),
                          Text(
                            [
                              record.project,
                              if (record.batch.isNotEmpty) record.batch,
                              _date(record.created),
                            ].join(' · '),
                            style: theme.textTheme.bodySmall,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            '只同步登记信息。原件用 U 盘带回电脑，在「数据归档」中复制或关联。',
                            style: theme.textTheme.bodyMedium,
                          ),
                          _field('device', '仪器名称 *', '例如 台阶仪'),
                          _field(
                            'expectedName',
                            '原始文件名（选填）',
                            '例如 A01.csv，只填文件名',
                          ),
                          SwitchListTile.adaptive(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('仅记位置'),
                            subtitle: Text(
                              form.locationOnly ? '保存存放提示，无需提醒归档' : '加入待归档清单',
                            ),
                            value: form.locationOnly,
                            onChanged: (value) {
                              form.locationOnly = value;
                              _change();
                            },
                          ),
                          _field(
                            'location',
                            form.locationOnly ? '存放位置 *' : '存放位置（选填）',
                            '例如 3 号仪器电脑，请勿粘贴路径',
                          ),
                          const SizedBox(height: 16),
                          DropdownButtonFormField<String>(
                            initialValue: form.related ?? '',
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: '关联步骤',
                              border: OutlineInputBorder(),
                            ),
                            items: [
                              const DropdownMenuItem(
                                value: '',
                                child: Text('仅关联本次实验'),
                              ),
                              if (form.related != null && source == null)
                                DropdownMenuItem(
                                  value: form.related,
                                  enabled: false,
                                  child: const Text('原步骤已移除，请重新选择'),
                                ),
                              for (final (index, s) in record.steps.indexed)
                                if (s.instrument == null)
                                  DropdownMenuItem(
                                    value: s.id,
                                    child: Text(
                                      (index + 1).toString() +
                                          ' · ' +
                                          s.title +
                                          ' · ' +
                                          record.scopeLabel(s),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                            ],
                            onChanged: (id) {
                              if (id == null || id == (form.related ?? ''))
                                return;
                              form.related = id.isEmpty ? null : id;
                              form.scope = _defaultScope(record, _source);
                              _change();
                            },
                          ),
                          SampleScopePicker(
                            record: record,
                            selected: form.scope,
                            allowedIds: source?.sampleIds,
                            onChanged: (ids) {
                              form.scope = ids;
                              _change();
                            },
                          ),
                          if (source != null && source.sampleIds.isEmpty)
                            const Text('关联步骤尚未确认样品，确认后可再更正登记。'),
                          _field('note', '备注（选填）', '例如 曲线与显微图在同一文件夹', lines: 3),
                          const SizedBox(height: 12),
                          Text(
                            draftFailed
                                ? '草稿未保存，请先复制内容。'
                                : '填写内容自动暂存到本机草稿箱，保存登记后可同步。',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
