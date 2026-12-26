import 'package:flutter/material.dart';
import 'model.dart';

typedef ExperimentGroup = ({String title, List<LabRecord> records});

List<ExperimentGroup> groupExperiments(
  Iterable<LabRecord> records, {
  required bool byProject,
}) {
  // The order of the keys also places the most recently started project first.
  final ordered = records.toList()
    ..sort((a, b) {
      final date = b.created.compareTo(a.created);
      return date == 0 ? a.id.compareTo(b.id) : date;
    });
  final groups = <String, List<LabRecord>>{};
  for (final record in ordered) {
    final date = record.created.toLocal();
    final project = record.project.trim();
    final key = byProject
        ? (project.isEmpty ? '未分类' : project)
        : '${date.year}年${date.month}月${date.day}日';
    (groups[key] ??= []).add(record);
  }
  return [
    for (final entry in groups.entries)
      (title: entry.key, records: entry.value),
  ];
}

class ExperimentViewToggle extends StatelessWidget {
  const ExperimentViewToggle({super.key, required this.store});
  final LabStore store;
  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 286),
    child: SegmentedButton<bool>(
      showSelectedIcon: false,
      expandedInsets: EdgeInsets.zero,
      style: SegmentedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        minimumSize: const Size(0, 40),
      ),
      segments: const [
        ButtonSegment(
          value: false,
          icon: Icon(Icons.calendar_month_outlined, size: 18),
          label: Text('按时间'),
        ),
        ButtonSegment(
          value: true,
          icon: Icon(Icons.folder_outlined, size: 18),
          label: Text('按项目'),
        ),
      ],
      selected: {store.byProject},
      onSelectionChanged: (values) {
        try {
          store.setByProject(values.single);
        } catch (_) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('无法保存显示方式，请检查本机存储。')));
        }
      },
    ),
  );
}
