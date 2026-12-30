part of 'flow.dart';

// Pin the source, not a copy of the value. Exclude inactive attempts,
// removed steps and dependent readings whose parent was recycled.
extension ResultRoute on SampleRoute {
  bool eligibleResult(FlowEvent e) =>
      !historical(e) &&
      !e.link.removed &&
      (e.link.parent.isEmpty ||
          (byKey[e.link.parent] != null &&
              !byKey[e.link.parent]!.link.removed));

  Map<String, String> get keyResults => {
    for (final pin in state.pinnedKeys)
      if (byKey[pin.$1] case final event?)
        if (eligibleResult(event) && event.metrics.containsKey(pin.$2))
          pin.$2: event.metrics[pin.$2]!,
  };
}

extension ResultFields on FlowEvent {
  Map<String, String> get metrics {
    final reading = step.reading;
    if (reading != null)
      return {
        if (reading.value.trim().isNotEmpty)
          '${reading.metric} (${reading.unit})': reading.value,
      };
    if (!isProcess) return const {};
    final result = <String, String>{};
    for (final f in step.fields.entries) {
      if (double.tryParse(f.value)?.isFinite == true) {
        result[f.key] = f.value;
      } else if (_Quantity.parse(f.value) case final value?) {
        if (value.unit.isNotEmpty)
          result['${f.key} (${value.unit})'] = value.display.split(' ').first;
      }
    }
    return result;
  }
}

extension ResultWorkspace on FlowWorkspace {
  Future<void> pinResult(
    String sample,
    String key,
    String field,
    bool pinned,
  ) async {
    final r = route(sample);
    final event = r.byKey[key];
    if (data.archived ||
        event == null ||
        !r.eligibleResult(event) ||
        !event.metrics.containsKey(field)) {
      throw StateError('这条记录已变化，请重新打开样品。');
    }
    final pins = {...r.state.pinnedKeys};
    if (pinned) {
      pins.removeWhere((e) => e.$2 == field);
      pins.add((key, field));
    } else {
      pins.remove((key, field));
    }
    await _write(changed: {sample: r.state.edit(pinnedKeys: pins)});
  }

  Future<void> setSampleNote(
    String sample,
    FlowEvent event,
    String text,
  ) async {
    final step = event.step, record = event.record;
    if (data.archived ||
        !records.contains(record) ||
        !store.records.contains(record) ||
        step.inherited ||
        !step.sampleIds.contains(sample) ||
        !record.steps.contains(step)) {
      throw StateError('记录已变化或只读，请重新打开记录。');
    }
    final updated = step.withSamples(
      step.sampleIds,
      sampleNotes: {...step.sampleNotes, sample: text},
    );
    await store.save(
      record.edit(
        steps: [for (final s in record.allSteps) s.id == step.id ? updated : s],
      ),
    );
  }

  Future<void> captionPhoto(
    FlowEvent event,
    String file,
    String caption,
  ) async {
    final step = event.step, record = event.record;
    if (data.archived ||
        !records.contains(record) ||
        !store.records.contains(record) ||
        step.inherited ||
        !step.files.contains(file) ||
        !record.steps.contains(step) ||
        isAudioFile(file)) {
      throw StateError('图片已变化或只读，请重新打开记录。');
    }
    final changed = LabStep.fromJson({
      ...step.toJson(),
      'fileNotes': {...step.fileNotes, file: caption},
    });
    await store.save(
      record.edit(
        steps: [for (final s in record.allSteps) s.id == step.id ? changed : s],
      ),
    );
  }
}
