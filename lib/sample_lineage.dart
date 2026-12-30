import 'package:flutter/material.dart';

import 'actions.dart' show editStep;
import 'model.dart';
import 'flow.dart';
import 'record_search.dart';
import 'sample_picker.dart' show chooseStepSamples;
import 'sample_process.dart';

String _date(DateTime value) =>
    value.toLocal().toIso8601String().substring(0, 10);
String _time(DateTime value) =>
    value.toLocal().toIso8601String().substring(11, 16);

/// A search finds a physical sample. Its history includes all its experiments
/// in the requested project, or across projects when no project is specified.
class SampleProfile {
  SampleProfile(this.sample, this.records, this.details, {this.full = false});
  final bool full;
  final LabSample sample;
  final List<LabRecord> records;
  final String details;
  late final split = records
      .map((r) => r.flow?.routes[sample.id]?.split)
      .whereType<SplitSnapshot>()
      .firstOrNull;
  late final process = processHistory(sample.id, records, full: full);
  late final Map<String, String> keyResults = _results();
  Map<String, String> _results() {
    final result = <String, String>{};
    for (final book in records) {
      final state = book.flow?.routes[sample.id];
      if (state == null || state.pinnedKeys.isEmpty || book.deletedAt != null)
        continue;
      for (final entry in process) {
        if (entry.history.isNotEmpty || entry.record.project != book.project)
          continue;
        final key = entry.record.id == book.id
            ? entry.step.id
            : '${entry.record.id}/${entry.step.id}';
        final event = FlowEvent(
          key,
          entry.record,
          entry.step,
          state.links[key] ?? const FlowLink(),
        );
        for (final field in event.metrics.entries) {
          if (state.pinnedKeys.contains((key, field.key)))
            result[field.key] = field.value;
        }
      }
    }
    return result;
  }

  late final comparison = comparisonHistory(sample.id, records, process);
  late final skipped = comparison
      .where((row) => row.skipReason != null)
      .toList();
  bool get hasExport => process.isNotEmpty || skipped.isNotEmpty;

  String get latest =>
      '最近实验 · ' + records.first.title + ' · ' + _date(records.first.created);

  static List<SampleProfile> list(
    LabStore store,
    RecordSearch search, {
    String? project,
  }) {
    final groups = <String, List<LabRecord>>{};
    final catalog = <String, LabSample>{};
    for (final r in store.records) {
      if (isComparisonGroup(r)) continue;
      if (project != null && r.project != project) continue;
      for (final p in r.participants) {
        groups.putIfAbsent(p.id, () => []).add(r);
        catalog.putIfAbsent(p.id, () => p);
      }
    }
    final profiles = <SampleProfile>[];
    for (final sample in catalog.values) {
      final records = groups[sample.id];
      if (records == null ||
          !records.any((r) => search.matches(r, identity: sample)))
        continue;
      records.sort((a, b) => b.created.compareTo(a.created));
      final aliases = {
        ...sample.aliases,
        for (final r in records)
          for (final p in r.participants.where((p) => p.id == sample.id)) ...[
            p.label,
            ...p.aliases,
          ],
      }..remove(sample.label);
      final details = [
        if (sample.batch.isNotEmpty) '批次 ' + sample.batch,
        if (sample.material.isNotEmpty) sample.material,
        if (aliases.isNotEmpty) '曾用名 ' + aliases.join('、'),
        if (sample.parentId != null)
          '母片 ' + (catalog[sample.parentId]?.label ?? '档案未在库中'),
        '档案 ' + sample.id.substring(0, 8),
      ].join(' · ');
      profiles.add(SampleProfile(sample, records, details));
    }
    return profiles;
  }
}

/// The view and its export share the same frozen column order and row filter.
List<SampleProfile> sortByResult(
  List<SampleProfile> columns,
  String metric, {
  required bool descending,
}) {
  final positions = {for (final (i, p) in columns.indexed) p: i};
  final values = {
    for (final p in columns) p: double.tryParse(p.keyResults[metric] ?? ''),
  };
  return [...columns]..sort((a, b) {
    final x = values[a], y = values[b];
    if (x == null || y == null || x == y) {
      if (x == null && y != null) return 1;
      if (y == null && x != null) return -1;
      return positions[a]!.compareTo(positions[b]!);
    }
    return (descending ? -1 : 1) * x.compareTo(y);
  });
}

class SampleComparison {
  late final metrics = {for (final p in columns) ...p.keyResults.keys};
  bool get hasResultDifference => metrics.any(
    (key) => columns.map((p) => p.keyResults[key]).toSet().length > 1,
  );
  SampleComparison(List<SampleProfile> profiles, {this.onlyChanges = false})
    : columns = List.unmodifiable(profiles) {
    rows = alignComparison([for (final p in columns) p.comparison]);
    if (onlyChanges) rows.removeWhere((row) => !differentRow(entries(row)));
  }

  final List<SampleProfile> columns;
  final bool onlyChanges;
  late final List<List<int?>> rows;
  List<ComparisonEntry?> entries(List<int?> row) => [
    for (final (col, n) in row.indexed)
      n == null ? null : columns[col].comparison[n],
  ];
}

class SampleExperiment extends StatefulWidget {
  const SampleExperiment({
    super.key,
    required this.record,
    required this.sampleId,
    required this.onOpen,
    this.onPending,
  });
  final LabRecord record;
  final String sampleId;
  final VoidCallback onOpen;
  final VoidCallback? onPending;

  @override
  State<SampleExperiment> createState() => _SampleExperimentState();
}

class _SampleExperimentState extends State<SampleExperiment> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final r = widget.record;
    final participant = r.participants.firstWhere(
      (p) => p.id == widget.sampleId,
    );
    final included = r.steps
        .where((s) => s.sampleIds.contains(widget.sampleId))
        .toList();
    final pending = r.steps.where((s) => s.sampleIds.isEmpty).length;
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final subtle = theme.textTheme.bodySmall;
    final muted = theme.colorScheme.onSurfaceVariant;
    final limit = _expanded ? included.length : 5;
    final details = [
      _date(r.created),
      if (r.project.isNotEmpty) r.project,
      '当时编号 ' + participant.label,
      if (participant.batch.isNotEmpty) participant.batch,
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        shape: RoundedRectangleBorder(
          side: BorderSide(color: theme.colorScheme.outlineVariant),
          borderRadius: BorderRadius.circular(14),
        ),
        clipBehavior: Clip.antiAlias,
        color: theme.colorScheme.surface,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              onTap: widget.onOpen,
              title: Text(
                r.title,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(details, style: subtle),
              trailing: const Icon(Icons.arrow_forward_ios, size: 16),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (included.isEmpty) Text('本片暂无已确认的记录', style: subtle),
                  for (final s in included.take(limit))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                DateUtils.isSameDay(r.created, s.time)
                                    ? _time(s.time)
                                    : _date(s.time) + ' ' + _time(s.time),
                                style: subtle,
                              ),
                              Text(
                                s.title,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                s.sampleIds.length > 1 ? r.scopeLabel(s) : '单片',
                                style: subtle?.copyWith(color: accent),
                              ),
                            ],
                          ),
                          if (s.reading case final reading?)
                            ReadingSummary(reading)
                          else if (s.fields.isNotEmpty)
                            Text(
                              s.fields.entries
                                  .map((f) => f.key + ' ' + f.value)
                                  .join(' · '),
                              style: subtle,
                            ),
                          if (s.noteFor(widget.sampleId).isNotEmpty)
                            Text(
                              s.noteFor(widget.sampleId),
                              style: TextStyle(color: muted),
                              maxLines: 4,
                              overflow: TextOverflow.ellipsis,
                            ),
                          if (s.files.isNotEmpty)
                            Text(
                              '附件 ' + s.files.length.toString() + ' 份 · 打开实验查看',
                              style: subtle,
                            ),
                        ],
                      ),
                    ),
                  if (included.length > 5)
                    TextButton(
                      onPressed: () => setState(() => _expanded = !_expanded),
                      child: Text(
                        _expanded
                            ? '收起'
                            : '展开全部 ' + included.length.toString() + ' 条记录',
                      ),
                    ),
                  if (pending > 0)
                    TextButton.icon(
                      onPressed: widget.onPending ?? widget.onOpen,
                      style: TextButton.styleFrom(
                        alignment: Alignment.centerLeft,
                        padding: EdgeInsets.zero,
                      ),
                      icon: const Icon(Icons.help_outline, size: 16),
                      label: Text('另有 $pending 条归属待确认，未计入本片'),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ReadingSummary extends StatelessWidget {
  const ReadingSummary(this.reading, {super.key});
  final LabReading reading;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Wrap(
        spacing: 10,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            reading.metric + '  ' + reading.display,
            style: t.textTheme.titleMedium?.copyWith(
              color: t.colorScheme.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
          Text(
            [
              if (reading.method.isNotEmpty) reading.method,
              if (reading.point.isNotEmpty) '测点 ' + reading.point,
              '第 ' + reading.repeat.toString() + ' 次',
            ].join(' · '),
            style: t.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

/// All step types can be reassigned without modifying their content. Reading
/// edits go through the dedicated editor because they require exactly one ID.
class StepScopeButton extends StatelessWidget {
  const StepScopeButton(this.store, this.record, this.step, {super.key});
  final LabStore store;
  final LabRecord record;
  final LabStep step;

  Future<void> _edit(BuildContext context) async {
    if (store.current?.revision != record.revision ||
        store.current?.id != record.id)
      return;
    if (step.reading != null) {
      await editStep(context, store, step: step);
      return;
    }
    if (record.participants.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请先编辑实验并填写样品。')));
      return;
    }
    final ids = await chooseStepSamples(
      context,
      record,
      initial: step.sampleIds,
    );
    if (ids == null ||
        !context.mounted ||
        (ids.length == step.sampleIds.length &&
            ids.every(step.sampleIds.contains)))
      return;
    try {
      if (store.current?.revision != record.revision ||
          store.current?.id != record.id) {
        throw StateError('实验已更新，请重新选择样品。');
      }
      final updated = step.withSamples(ids);
      await store.save(
        record.edit(
          steps: [
            for (final s in record.allSteps)
              if (s.id == step.id) updated else s,
          ],
        ),
      );
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已更新归属 · ' + record.scopeLabel(updated))),
      );
    } catch (e) {
      if (!context.mounted) return;
      final message = switch (e) {
        FormatException() => e.message,
        StateError() => e.message,
        _ => '未能更新归属，请检查本机存储。',
      };
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (step.inherited) return Text(record.scopeLabel(step));
    final pending = step.sampleIds.isEmpty;
    final color = pending ? theme.colorScheme.error : theme.colorScheme.primary;
    return Align(
      alignment: Alignment.centerLeft,
      child: Tooltip(
        message: '更正样品归属：' + step.title,
        child: TextButton(
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            minimumSize: const Size(0, 32),
            visualDensity: VisualDensity.compact,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
            backgroundColor: color.withValues(alpha: .065),
            foregroundColor: color,
          ),
          onPressed: () => _edit(context),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                pending ? Icons.help_outline : Icons.layers_outlined,
                size: 15,
              ),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  (pending ? '样品归属' : '') + record.scopeLabel(step),
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              const Icon(Icons.expand_more, size: 16),
            ],
          ),
        ),
      ),
    );
  }
}
