part of 'flow.dart';

/// Provenance is captured once. Renaming or removing the parent must not
/// relabel the observations the child inherited.
class SplitSnapshot {
  final String parentId, label, project;
  final DateTime time;
  final int rounds;
  SplitSnapshot({
    required this.parentId,
    required this.label,
    required this.project,
    required this.time,
    required this.rounds,
  });

  Map<String, dynamic> toJson() => {
    'parentId': parentId,
    'label': label,
    'project': project,
    'time': time.toUtc().toIso8601String(),
    'rounds': rounds,
  };

  factory SplitSnapshot.fromJson(Map<String, dynamic> j) => SplitSnapshot(
    parentId: _key(j['parentId'] as String),
    label: j['label'],
    project: j['project'],
    time: DateTime.parse(j['time']).toLocal(),
    rounds: j['rounds'],
  );
}

typedef SplitChild = ({String label, String location});

extension SampleSplitting on FlowWorkspace {
  void checkSplitLabels(List<String> labels) {
    if (labels.isEmpty) throw const FormatException('请至少填写一个子片编号。');
    final seen = <String>{};
    for (final label in labels) {
      store.checkSampleLabel(this, label);
      if (!seen.add(label.toLowerCase())) {
        throw FormatException('子片编号「$label」重复，请修改。');
      }
    }
  }

  Future<List<LabSample>> splitSample(
    String parentId,
    List<SplitChild> children,
  ) async {
    if (store.dataVersion != version || data.archived) {
      throw StateError('项目已变化或已归档，请重新打开。');
    }
    final parent = samples.where((s) => s.id == parentId).firstOrNull;
    if (parent == null) throw StateError('母片已不在当前项目中。');
    checkSplitLabels([for (final row in children) row.label.trim()]);
    final source = route(parentId);
    final split = SplitSnapshot(
      parentId: parentId,
      label: parent.label,
      project: project,
      time: DateTime.now(),
      rounds: source.rounds.length,
    );
    final added = <LabSample>[];
    for (final row in children) {
      final label = row.label.trim();
      added.add(
        LabSample(
          label: label,
          parentId: parent.id,
          createdAt: split.time,
          material: parent.material,
          batch: parent.batch,
          location: row.location.trim(),
        ),
      );
    }

    // Only live, explicitly scoped observations are copied. Preserve detached
    // history keys and parents of orphaned readings, never resurrect trash.
    final keep = {
      ...source.byKey.keys,
      ...source.state.history.keys,
      for (final e in source.events)
        if (e.link.parent.isNotEmpty) e.link.parent,
    };
    final snapshot = FlowState(
      extra: source.state.extra,
      split: split,
      plan: source.plan,
      skipped: source.state.skipped,
      pinnedKeys: {
        for (final pin in source.state.pinnedKeys)
          if (keep.contains(pin.$1)) pin,
      },
      rounds: source.rounds,
      links: {
        for (final e in source.state.links.entries)
          if (keep.contains(e.key)) e.key: e.value,
      },
      issues: {
        for (final e in source.state.issues.entries)
          if (keep.contains(e.key)) e.key: e.value,
      },
    );
    final changed = <String, FlowState>{};
    final steps = <LabStep>[];
    for (final child in added) {
      // Keep task IDs stable in the independent plans. Execution IDs are new
      // even for shared steps, so a child can rework one without touching others.
      final keys = {for (final key in keep) key: newLabId()};
      changed[child.id] = snapshot.remapKeys((k) => keys[k]!);
      for (final event in source.events) {
        final step = event.step;
        final info = step.instrument;
        final parentStep = info?.stepId;
        final reference = parentStep == null
            ? null
            : keys[event.record == book
                  ? parentStep
                  : '${event.record.id}/$parentStep'];
        // Normal LabStep media references participate in the existing SQLite
        // index, sync, backup and purge scans. No file bytes are copied.
        steps.add(
          LabStep.fromJson({
            ...step.toJson(),
            'id': keys[event.key],
            'splitSource': '${event.record.id}/${step.id}',
            'sampleIds': [child.id],
            if (step.sampleNotes[parent.id] case final text?)
              'sampleNotes': {child.id: text},
            if (info != null && parentStep != null)
              'instrument': {...info.toJson(), 'stepId': reference},
          }),
        );
      }
    }
    await _write(added: added, changed: changed, append: steps);
    return added;
  }
}
