import 'package:flutter/material.dart';

import 'model.dart';

/// Records arrive newest edit first. Progress follows the actual step times,
/// including backdated entries, and only counts attributable, live steps.
class _Progress {
  _Progress(this.sample);
  final LabSample sample;
  int steps = 0;
  int readings = 0;
  LabStep? latest;

  void add(LabStep step) {
    steps++;
    if (step.reading?.value.isNotEmpty == true) readings++;
    if (latest == null || !step.time.isBefore(latest!.time)) latest = step;
  }
}

class DesktopSampleCards extends StatefulWidget {
  const DesktopSampleCards({
    super.key,
    required this.records,
    required this.selectedId,
    required this.onChanged,
    this.onHistory,
  });

  final Iterable<LabRecord> records;
  final String? selectedId;
  final ValueChanged<String?> onChanged;
  final VoidCallback? onHistory;

  @override
  State<DesktopSampleCards> createState() => _DesktopSampleCardsState();
}

class _DesktopSampleCardsState extends State<DesktopSampleCards> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final progress = <String, _Progress>{};
    for (final record in widget.records) {
      for (final p in record.participants) {
        progress.putIfAbsent(p.id, () => _Progress(p));
      }
      for (final step in record.steps) {
        for (final id in step.sampleIds) {
          progress[id]!.add(step);
        }
      }
    }
    if (progress.isEmpty) return const SizedBox.shrink();
    final names = <String, int>{};
    for (final item in progress.values) {
      names.update(item.sample.label, (n) => n + 1, ifAbsent: () => 1);
    }
    final theme = Theme.of(context);
    final active = progress[widget.selectedId];
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 10.0;
        final columns = ((constraints.maxWidth + gap) ~/ 228).clamp(1, 4);
        final count = progress.length;
        final width = (constraints.maxWidth + gap) / columns.clamp(1, count) - gap;
        final visible = progress.values.take(_expanded ? count : columns).toList();
        if (active != null && !visible.contains(active)) visible.last = active;

        Widget action(String label, VoidCallback? callback, {Key? key}) => TextButton(
          key: key,
          onPressed: callback,
          style: TextButton.styleFrom(
            visualDensity: VisualDensity.compact,
            minimumSize: const Size(0, 34),
            padding: const EdgeInsets.symmetric(horizontal: 7),
            textStyle: theme.textTheme.labelLarge?.copyWith(
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
            disabledForegroundColor: theme.colorScheme.primary,
            backgroundColor: callback == null
                ? theme.colorScheme.primary.withValues(alpha: .09)
                : null,
          ),
          child: Text(label),
        );
        return Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  Text(
                    '样品进度 · $count 片',
                    style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  Wrap(
                    spacing: 4,
                    children: [
                      if (count > columns)
                        action(_expanded ? '收起' : '展开全部', () {
                          setState(() => _expanded = !_expanded);
                        }),
                      if (active != null && widget.onHistory != null)
                        action('查看本项目履历', widget.onHistory),
                      action(
                        '全部记录',
                        widget.selectedId == null ? null : () => widget.onChanged(null),
                        key: const ValueKey('all-samples'),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final item in visible)
                    SizedBox(
                      width: width,
                      child: _card(item, names[item.sample.label]! > 1, item == active),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _card(_Progress item, bool duplicate, bool selected) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final p = item.sample;
    final last = item.latest;
    final name = [
      p.label,
      if (duplicate && p.batch.isNotEmpty) p.batch,
      if (duplicate) p.id.substring(0, 8),
    ].join(' · ');
    final stats = ['${item.steps} 步', '${item.readings} 次实测'].join(' · ');
    final recent = last == null ? '还没有记录' : '最近 · ${last.title}';
    final time = last?.time.toLocal().toIso8601String().replaceFirst('T', ' ').substring(0, 16);
    final small = theme.textTheme.bodySmall!.copyWith(color: colors.onSurfaceVariant);
    return Semantics(
      selected: selected,
      button: true,
      child: Tooltip(
        message: [name, stats, recent, ?time].join('\n'),
        child: Material(
          color: selected ? colors.primary.withValues(alpha: .08) : colors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(
              color: selected ? colors.primary : colors.outlineVariant.withValues(alpha: .7),
              width: selected ? 1.5 : 1,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey('sample-card-${p.id}'),
            onTap: () => widget.onChanged(p.id),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        selected ? Icons.check_circle : Icons.layers_outlined,
                        color: colors.primary,
                        size: 18,
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          name,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall!.copyWith(
                            color: selected ? colors.primary : colors.onSurface,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Icon(Icons.chevron_right, size: 16, color: colors.onSurfaceVariant),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text(
                    recent,
                    style: theme.textTheme.bodyMedium,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 3),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 10,
                    children: [
                      Text(stats, style: small),
                      if (time != null) Text(time.substring(5), style: small),
                    ],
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
