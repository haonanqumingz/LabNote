import 'dart:collection';

import 'model.dart';

class ProcessEntry {
  const ProcessEntry(
    this.record,
    this.step,
    this.label,
    this.position, {
    this.stage = '',
    this.history = '',
    this.reason = '',
    this.issue = '',
  });
  final String stage, history, reason, issue;
  String get title =>
      [stage, step.title].where((v) => v.isNotEmpty).join(' · ');
  final LabRecord record;
  final LabStep step;
  final String label;
  final int position;
  (String, String) get key => (record.id, step.id);

  String get scope => step.sampleIds.length > 1 ? '共同' : '单片';

  String get summary {
    if (step.reading case final m?) {
      return [
        m.display,
        m.point,
        m.method,
      ].where((s) => s.isNotEmpty).join(' · ');
    }
    final values = [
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
      if (!full && (round != null || orphan)) continue;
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
          history: orphan
              ? '关联工艺已移除'
              : round == null
              ? ''
              : '第 ' + (route!.rounds.indexOf(round) + 1).toString() + ' 次返工前',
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

/// Each row holds the original step index for each sample, or a gap.
/// Seed shared entries before aligning any column, including shared steps
/// that the first sample never took part in.
List<List<int?>> compareProcesses(List<List<ProcessEntry>> columns) {
  final seen = <(String, String)>{};
  final shared = <(String, String), ProcessEntry>{};
  for (final column in columns) {
    for (final e in column) {
      if (!seen.add(e.key)) shared[e.key] = e;
    }
  }
  var sequence = shared.values.toList()..sort(_order);
  List<int?> emptyRow() => List<int?>.filled(columns.length, null);
  var rows = [for (final _ in sequence) emptyRow()];
  for (final (col, entries) in columns.indexed) {
    final anchors = {
      for (final e in entries)
        if (shared.containsKey(e.key)) e.key,
    };
    final merged = <ProcessEntry>[];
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
  List<ProcessEntry> left,
  List<ProcessEntry> right,
  Set<(String, String)> anchors,
) {
  Iterable<Object> keys(List<ProcessEntry> entries) sync* {
    (String, String)? anchor;
    for (final entry in entries) {
      final step = entry.step;
      if (anchors.contains(entry.key)) {
        anchor = entry.key;
        yield anchor;
      } else {
        yield (anchor, entry.stage, step.title.trim(), step.reading?.metric);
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
          (skipLeft == skipRight && _order(left[i], right[j]) <= 0)) {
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
