import 'package:flutter/material.dart';

import 'model.dart';

enum SuggestionKind { equipment, parameter, unit }

// Build once when a form needs suggestions. Only names and units, never
// parameter values, filenames, free text, or draft content.
class FlowSuggestions {
  final _choices = <SuggestionKind, List<String>>{};

  FlowSuggestions(LabStore store) {
    final terms = {
      for (final kind in SuggestionKind.values) kind: <String, int>{},
    };
    void add(SuggestionKind kind, String value, {bool used = false}) {
      final term = value.trim();
      if (term.isEmpty) return;
      final counts = terms[kind]!;
      counts[term] = (counts[term] ?? 0) + (used ? 1 : 0);
    }

    final recent = [
      for (final record in store.records)
        for (final step in record.steps)
          if (!step.inherited &&
              (step.kind == 'process' || step.reading != null))
            step,
    ]..sort((a, b) => b.enteredAt.compareTo(a.enteredAt));
    final suffix = RegExp(r'^(.+) \(([^()]+)\)$');
    for (final step in recent.take(200)) {
      if (step.reading case final reading?) {
        add(SuggestionKind.unit, reading.unit, used: true);
        continue;
      }
      for (final entry in step.fields.entries) {
        final label = entry.key.trim();
        if (label == '设备') {
          add(SuggestionKind.equipment, entry.value, used: true);
        } else if (label != '异常' && label != '实际参数') {
          final parts = suffix.firstMatch(label);
          add(SuggestionKind.parameter, parts?[1] ?? label, used: true);
          if (parts != null) add(SuggestionKind.unit, parts[2]!, used: true);
        }
      }
    }
    for (final seed in ['掩膜版', '耗材批次', '环境温湿度']) {
      add(SuggestionKind.parameter, seed);
    }
    for (final item in store.library(FlowKind.recipe)) {
      add(SuggestionKind.equipment, item.equipment);
      for (final param in item.params) {
        add(SuggestionKind.parameter, param.name);
        add(SuggestionKind.unit, param.unit);
      }
    }
    // Insertion order breaks ties in favour of the most recent use.
    for (final entry in terms.entries) {
      final groups = <int, List<String>>{};
      for (final term in entry.value.entries) {
        (groups[term.value] ??= []).add(term.key);
      }
      final ranks = groups.keys.toList()..sort((a, b) => b.compareTo(a));
      _choices[entry.key] = [for (final count in ranks) ...groups[count]!];
    }
  }

  Iterable<String> matches(SuggestionKind kind, String input) {
    final query = input.trim().toLowerCase();
    return _choices[kind]!
        .where((v) => v != input && v.toLowerCase().contains(query))
        .take(8);
  }
}

Widget suggestedField({
  required FlowSuggestions suggestions,
  required SuggestionKind kind,
  required InputDecoration decoration,
  required ValueChanged<String> onChanged,
  String initial = '',
  Key? fieldKey,
  TextEditingController? controller,
  FocusNode? focusNode,
}) => Autocomplete<String>(
  textEditingController: controller,
  focusNode: focusNode,
  initialValue: controller == null ? TextEditingValue(text: initial) : null,
  optionsViewOpenDirection: OptionsViewOpenDirection.mostSpace,
  optionsMaxHeight: 196,
  optionsBuilder: (value) => suggestions.matches(kind, value.text),
  onSelected: onChanged,
  fieldViewBuilder: (_, text, focus, submit) => TextFormField(
    key: fieldKey,
    controller: text,
    focusNode: focus,
    decoration: decoration,
    onChanged: onChanged,
    onFieldSubmitted: (_) => submit(),
  ),
);
