import 'dart:collection';

import 'package:flutter/foundation.dart' show listEquals;

import 'model.dart';
import 'flow.dart';

class ProcessEntry {
  const ProcessEntry(
    this.record,
    this.step,
    this.label,
    this.position, {
    this.stage = '',
    this.recipeName = '',
    this.history = '',
    this.reason = '',
    this.issue = '',
  });
  final String stage, history, reason, issue, recipeName;
  String get title =>
      [stage, step.title].where((v) => v.isNotEmpty).join(' · ');
  final LabRecord record;
  final LabStep step;
  final String label;
  final int position;
  (String, String) get key => (record.id, step.id);

  String get scope => step.inherited
      ? record.splitLabel(step)
      : step.sampleIds.length > 1
      ? '共同'
      : '单片';

  String get summary {
    if (step.reading case final m?) {
      return [
        m.display,
        m.point,
        m.method,
      ].where((s) => s.isNotEmpty).join(' · ');
    }
    final values = [
      if (recipeName.isNotEmpty) '使用配方 · $recipeName',
      for (final f in step.fields.entries)
        if (f.value.trim().isNotEmpty) '${f.key} ${f.value}',
    ];
    if (values.isNotEmpty) return values.join(' · ');
    return step.note.isEmpty ? '未填参数' : step.note;
  }
}

/// Use the same project and identity as the open sample. Attachments and
/// instrument registrations have their own views and are not process steps.
List<ProcessEntry> processHistory(
  String sampleId,
  List<LabRecord> records, {
  bool full = false,
}) {
  final entries = <ProcessEntry>[];
  final books = {
    for (final r in records)
      if (r.flow != null && r.deletedAt == null) r.project: r,
  };
  for (final r in records) {
    if (r.deletedAt != null) continue;
    final sample = r.participants.where((p) => p.id == sampleId).firstOrNull;
    if (sample == null) continue;
    final book = books[r.project];
    final route = book?.flow?.routes[sampleId];
    final keys = {
      for (final s in r.steps)
        if (s.sampleIds.contains(sampleId)) s.id,
    };
    for (final (index, step) in r.steps.indexed) {
      if (!step.sampleIds.contains(sampleId) ||
          const {'photo', 'audio', 'instrument'}.contains(step.kind)) {
        continue;
      }
      final key = r == book ? step.id : r.id + '/' + step.id;
      final round = route?.roundOf(key);
      final link = route?.links[key];
      final orphan =
          link != null && link.parent.isNotEmpty && !keys.contains(link.parent);
      final removed = link?.removed == true;
      if (!full && (round != null || orphan || removed)) continue;
      final flag =
          route?.issues[key] ??
          (step.fields['异常'] == '待处理' || round?.start == key);
      entries.add(
        ProcessEntry(
          r,
          step,
          sample.label,
          index,
          stage: link?.stage ?? '',
          recipeName: link?.recipe?.name ?? '',
          history: [
            if (removed) '已从计划移除',
            if (orphan)
              '关联工艺已移除'
            else if (round != null)
              '第 ${route!.rounds.indexOf(round) + 1} 次返工前',
          ].join(' · '),
          reason: round?.reason ?? '',
          issue: flag
              ? '异常待处理'
              : route?.issues[key] == false
              ? '已处理'
              : '',
        ),
      );
    }
  }
  return entries..sort(_order);
}

// Preserve the notebook's insertion order for identical timestamps.
int _order(ProcessEntry a, ProcessEntry b) {
  var order = a.step.time.compareTo(b.step.time);
  if (order == 0) order = a.record.created.compareTo(b.record.created);
  if (order == 0) order = a.record.id.compareTo(b.record.id);
  return order != 0 ? order : a.position.compareTo(b.position);
}

// Pending work is a view over the plan, never a synthetic LabStep. This also
// keeps comparison-only rows out of the timeline, reports and sync payload.
class ComparisonEntry {
  const ComparisonEntry(
    this.actual, {
    this.task,
    this.stage = '',
    required this.record,
    this.rework = false,
    this.skipReason,
  });
  final ProcessEntry? actual;
  final FlowTask? task;
  final String stage;
  final LabRecord record;
  final bool rework;
  final String? skipReason;
  String get name => task?.name ?? actual!.step.title;
  String get title => [stage, name].where((s) => s.isNotEmpty).join(' · ');
  String get status => skipReason != null
      ? (skipReason!.isEmpty ? '已跳过' : '已跳过（$skipReason）')
      : actual == null
      ? (rework ? '待返工' : '待做')
      : actual!.step.kind == 'note'
      ? '随记'
      : '已完成';
  String get note => skipReason != null ? '' : actual?.step.note ?? task!.notes;
  String get recipeName =>
      skipReason != null ? '' : actual?.recipeName ?? task!.recipeName;
  Map<String, String> get fields =>
      skipReason != null ? const {} : actual?.step.fields ?? task!.preset;
  // Shared executions are anchors only when ordered by actual time. Planned
  // steps are matched by position in the route even if executed out of order.
  (String, String)? get key => task == null ? actual?.key : null;
  factory ComparisonEntry.executed(ProcessEntry e) =>
      ComparisonEntry(e, record: e.record, stage: e.stage);
}

List<ComparisonEntry> comparisonHistory(
  String sampleId,
  List<LabRecord> records,
  List<ProcessEntry> history,
) {
  final rows = <ComparisonEntry>[];
  final used = <ProcessEntry>{};
  for (final book in records) {
    final state = book.flow?.routes[sampleId];
    final plan = state?.plan;
    if (plan == null || state == null) continue;
    final current = <String, ProcessEntry>{};
    for (final e in history) {
      if (e.record.project != book.project || e.history.isNotEmpty) continue;
      final key = e.record.id == book.id
          ? e.step.id
          : '${e.record.id}/${e.step.id}';
      final link = state.links[key];
      if (link != null && link.task.isNotEmpty && state.roundOf(key) == null)
        current[link.task] = e;
    }
    final pending = {
      for (final key in state.history.keys) state.links[key]?.task,
    };
    for (final stage in plan.stages) {
      for (final t in stage.tasks) {
        final actual = current[t.id];
        if (actual != null) used.add(actual);
        rows.add(
          ComparisonEntry(
            actual,
            task: t,
            stage: stage.name,
            record: actual?.record ?? book,
            skipReason: state.skipped[t.id],
            rework: pending.contains(t.id),
          ),
        );
      }
    }
  }
  rows.addAll(
    history.where((e) => !used.contains(e)).map(ComparisonEntry.executed),
  );
  return rows;
}

Set<String> differingFields(Iterable<ComparisonEntry> items) {
  return differingValues(items.map((i) => i.fields));
}

Set<String> differingValues(Iterable<Map<String, String>> values) {
  final fields = values.toList();
  return {
    for (final k in fields.expand((f) => f.keys).toSet())
      if (fields.any((f) => f[k] != fields.first[k])) k,
  };
}

enum ComparisonDetail { status, recipe, note, issue, hint, files }

// Missing steps differ in status only. Compare the other details only
// between samples that actually have this step.
Set<ComparisonDetail> differingDetails(List<ComparisonEntry?> row) {
  final first = row.nonNulls.firstOrNull;
  if (first == null) return const {};
  final changed = <ComparisonDetail>{};
  for (final entry in row) {
    if (entry?.status != first.status) changed.add(ComparisonDetail.status);
    if (entry == null || identical(entry, first)) continue;
    if (entry.recipeName != first.recipeName)
      changed.add(ComparisonDetail.recipe);
    if (entry.note != first.note) changed.add(ComparisonDetail.note);
    if ((entry.actual?.issue ?? '') != (first.actual?.issue ?? '')) {
      changed.add(ComparisonDetail.issue);
    }
    if (entry.task?.hint != first.task?.hint)
      changed.add(ComparisonDetail.hint);
    if (!listEquals(
      entry.actual?.step.files ?? const <String>[],
      first.actual?.step.files ?? const <String>[],
    )) {
      changed.add(ComparisonDetail.files);
    }
  }
  return changed;
}

bool differentRow(List<ComparisonEntry?> row) =>
    differingDetails(row).isNotEmpty ||
    differingFields(row.nonNulls).isNotEmpty;

int _compareOrder(ComparisonEntry a, ComparisonEntry b) {
  if (a.task != null || b.task != null)
    return a.task == null
        ? 1
        : b.task == null
        ? -1
        : 0;
  return _order(a.actual!, b.actual!);
}

List<List<int?>> compareProcesses(List<List<ProcessEntry>> columns) =>
    alignComparison([
      for (final column in columns)
        column.map(ComparisonEntry.executed).toList(),
    ]);

/// Each row holds the original step index for each sample, or a gap.
/// Seed shared entries before aligning any column, including shared steps
/// that the first sample never took part in.
List<List<int?>> alignComparison(List<List<ComparisonEntry>> columns) {
  final seen = <(String, String)>{};
  final shared = <(String, String), ComparisonEntry>{};
  for (final column in columns) {
    for (final e in column) {
      if (e.key case final key?) {
        if (!seen.add(key)) shared[key] = e;
      }
    }
  }
  var sequence = shared.values.toList()..sort(_compareOrder);
  List<int?> emptyRow() => List<int?>.filled(columns.length, null);
  var rows = [for (final _ in sequence) emptyRow()];
  for (final (col, entries) in columns.indexed) {
    final anchors = {
      for (final e in entries)
        if (shared.containsKey(e.key)) e.key!,
    };
    final merged = <ComparisonEntry>[];
    final aligned = <List<int?>>[];
    for (final (i, j) in _align(sequence, entries, anchors)) {
      final row = i == null ? emptyRow() : rows[i];
      row[col] = j;
      aligned.add(row);
      merged.add(i == null ? entries[j!] : sequence[i]);
    }
    sequence = merged;
    rows = aligned;
  }
  return rows;
}

List<(int?, int?)> _align(
  List<ComparisonEntry> left,
  List<ComparisonEntry> right,
  Set<(String, String)> anchors,
) {
  Iterable<Object> keys(List<ComparisonEntry> entries) sync* {
    (String, String)? anchor;
    for (final entry in entries) {
      if (anchors.contains(entry.key)) {
        anchor = entry.key!;
        yield anchor;
      } else {
        yield (
          anchor,
          entry.stage,
          entry.name.trim(),
          entry.actual?.step.reading?.metric,
        );
      }
    }
  }

  Map<Object, Queue<int>> positions(List<Object> sequence) {
    final result = <Object, Queue<int>>{};
    for (final (i, key) in sequence.indexed) {
      result.putIfAbsent(key, Queue<int>.new).add(i);
    }
    return result;
  }

  // Compare the next match in both directions. Looking ahead on one side
  // alone can skip a near match and pair with a repeat in the next cycle.
  final a = keys(left).toList(), b = keys(right).toList();
  final inLeft = positions(a), inRight = positions(b);
  final absent = a.length + b.length + 1;
  int gap(Queue<int>? matches, int start) {
    if (matches == null) return absent;
    while (matches.isNotEmpty && matches.first < start) {
      matches.removeFirst();
    }
    return matches.isEmpty ? absent : matches.first - start;
  }

  final pairs = <(int?, int?)>[];
  var i = 0, j = 0;
  while (i < a.length && j < b.length) {
    if (a[i] == b[j]) {
      pairs.add((i++, j++));
    } else {
      final skipLeft = gap(inLeft[b[j]], i);
      final skipRight = gap(inRight[a[i]], j);
      if (skipLeft < skipRight ||
          (skipLeft == skipRight && _compareOrder(left[i], right[j]) <= 0)) {
        pairs.add((i++, null));
      } else {
        pairs.add((null, j++));
      }
    }
  }
  while (i < a.length) {
    pairs.add((i++, null));
  }
  while (j < b.length) {
    pairs.add((null, j++));
  }
  return pairs;
}
