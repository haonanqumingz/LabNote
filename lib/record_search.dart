import 'package:flutter/material.dart';
import 'model.dart';

enum RecordFilter {
  all('不限'),
  media('有附件'),
  conflict('冲突副本');

  const RecordFilter(this.label);
  final String label;

  bool accepts(LabRecord r, {String? sampleId}) => switch (this) {
    all => true,
    media => r.steps.any(
      (s) =>
          (s.files.isNotEmpty || s.instrument?.registered == true) &&
          (sampleId == null || s.sampleIds.contains(sampleId)),
    ),
    conflict => r.title.contains('（冲突副本）'),
  };
}

class RecordSearch {
  RecordSearch(String query)
    : terms = query
          .trim()
          .toLowerCase()
          .split(RegExp(r'\s+'))
          .where((term) => term.isNotEmpty)
          .toList();
  final List<String> terms;

  bool matches(LabRecord r, {String? sample, LabSample? identity}) {
    if (terms.isEmpty) return true;
    final participants = r.participants.where(
      (p) => identity != null
          ? p.id == identity.id
          : sample == null || p.label == sample,
    );
    final participant = participants.firstOrNull;
    final single = identity != null || sample != null;
    if (single && participant == null) return false;
    final haystack = [
      r.title,
      r.project,
      if (identity != null) ...[identity.label, ...identity.aliases],
      for (final p in participants) ...[
        p.label,
        ...p.aliases,
        p.batch,
        p.material,
        p.location,
        r.flow?.routes[p.id]?.split?.label ?? '',
        p.notes,
      ],
      r.batch,
      r.material,
      if (!single) ...[r.purpose, r.conclusion],
      r.created.toLocal().toIso8601String().substring(0, 10),
      for (final s in r.steps)
        if (!single || s.sampleIds.contains(participant!.id)) ...[
          s.title,
          single ? s.noteFor(participant!.id) : r.allNotes(s),
          if (s.reading != null) s.reading!.display,
          if (s.instrument != null) ...s.instrument!.files.map((f) => f.name),
          for (final f in s.fields.entries) ...[f.key, f.value],
        ],
    ].join('\n').toLowerCase();
    return terms.every(haystack.contains);
  }
}

class FilterMenu extends StatelessWidget {
  const FilterMenu({super.key, required this.value, required this.changed});
  final RecordFilter value;
  final ValueChanged<RecordFilter> changed;
  @override
  Widget build(BuildContext context) {
    final active = value != RecordFilter.all;
    return PopupMenuButton<RecordFilter>(
      tooltip: '筛选实验',
      initialValue: value,
      onSelected: changed,
      icon: Badge(
        isLabelVisible: active,
        child: Icon(
          Icons.tune_rounded,
          color: active ? Theme.of(context).colorScheme.primary : null,
        ),
      ),
      itemBuilder: (context) => [
        for (final filter in RecordFilter.values)
          CheckedPopupMenuItem(
            value: filter,
            checked: filter == value,
            child: Text(filter.label),
          ),
      ],
    );
  }
}

class ExperimentSummary extends StatelessWidget {
  const ExperimentSummary(this.record, {super.key});
  final LabRecord record;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (record.purpose.isEmpty && record.conclusion.isEmpty)
      return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 4),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: theme.colorScheme.primary.withValues(alpha: .055),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final pair in [
                ('实验目的', record.purpose),
                ('实验结论', record.conclusion),
              ])
                if (pair.$2.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    child: SelectableText.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: pair.$1 + '　',
                            style: TextStyle(
                              color: theme.colorScheme.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          TextSpan(text: pair.$2),
                        ],
                      ),
                      style: const TextStyle(fontSize: 14, height: 1.5),
                    ),
                  ),
            ],
          ),
        ),
      ),
    );
  }
}
