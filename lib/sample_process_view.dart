import 'package:flutter/material.dart';

import 'model.dart';
import 'flow.dart';
import 'lab_platform.dart';
import 'project_form.dart';
import 'report.dart' show ComparisonExportButton, SampleExportButton;
import 'sample_lineage.dart';
import 'sample_process.dart';
import 'media.dart' show previewFile;
import 'compare_photos.dart';

String _when(LabStep step) => step.time.toLocal().toString().substring(0, 16);

class ProcessSummary extends StatelessWidget {
  const ProcessSummary({
    super.key,
    required this.store,
    required this.profile,
    required this.profiles,
    required this.expanded,
    this.mobile = false,
  });
  final LabStore store;
  final SampleProfile profile;
  final List<SampleProfile> profiles;
  final Set<String> expanded;
  final bool mobile;

  void compare(BuildContext context) {
    final others = profiles
        .where((p) => p.sample.id != profile.sample.id)
        .toList();
    final latest = expanded.where((id) => id != profile.sample.id).lastOrNull;
    final preferred = others.where((p) => p.sample.id == latest).firstOrNull;
    final initial = preferred ?? others.first;
    if (mobile) {
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => _Comparison(
            store: store,
            left: profile,
            others: others,
            initial: initial,
            mobile: true,
          ),
        ),
      );
      return;
    }
    showDialog<void>(
      context: context,
      builder: (_) => _Comparison(
        store: store,
        left: profile,
        others: others,
        initial: initial,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final entries = profile.process;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 1),
        ColoredBox(
          color: colors.primary.withValues(alpha: .05),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: mobile ? 6 : 12),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(
                    '共 ${entries.length} 条',
                    style: theme.textTheme.labelMedium,
                  ),
                ),
                if (profiles.length > 1)
                  TextButton.icon(
                    onPressed: () => compare(context),
                    style: mobile
                        ? TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                          )
                        : null,
                    icon: const Icon(Icons.compare_arrows_rounded, size: 18),
                    label: const Text('对比样品'),
                  ),
                if (entries.isNotEmpty)
                  SampleExportButton(store: store, profile: profile),
              ],
            ),
          ),
        ),
        if (entries.isEmpty)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('本片暂无已确认的工艺记录'),
          )
        else
          ConstrainedBox(
            // About five compact rows. Wrapped values still fit by scrolling.
            constraints: BoxConstraints(
              maxHeight: mobile
                  ? (MediaQuery.sizeOf(context).height * .32).clamp(
                      132.0,
                      252.0,
                    )
                  : 315,
            ),
            child: _ProcessList(
              key: PageStorageKey(('process-preview', profile.sample.id)),
              itemCount: entries.length,
              divider: const Divider(height: 1, indent: 52, endIndent: 16),
              itemBuilder: (_, i) => _step(context, i, entries[i]),
            ),
          ),
      ],
    );
  }

  Widget _step(BuildContext context, int i, ProcessEntry e) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Number(i),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        e.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _when(e.step).substring(5),
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Tooltip(
                  message:
                      '${_when(e.step)} · ${e.record.title} · ${e.scope}\n${e.step.title}　${e.summary}',
                  child: Text(
                    e.summary,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Each card or independent comparison column owns its scroll position.
class _ProcessList extends StatefulWidget {
  const _ProcessList({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.divider = const Divider(height: 1),
  });

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final Widget divider;

  @override
  State<_ProcessList> createState() => _ProcessListState();
}

class _ProcessListState extends State<_ProcessList> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: Scrollbar(
        controller: _scroll,
        thumbVisibility: true,
        interactive: true,
        thickness: 7,
        child: ListView.separated(
          controller: _scroll,
          primary: false,
          shrinkWrap: true,
          padding: EdgeInsets.zero,
          itemCount: widget.itemCount,
          itemBuilder: widget.itemBuilder,
          separatorBuilder: (_, _) => widget.divider,
        ),
      ),
    );
  }
}

class _Number extends StatelessWidget {
  const _Number(this.index);
  final int index;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      constraints: const BoxConstraints(minWidth: 25),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(7),
        color: theme.colorScheme.primary.withValues(alpha: .1),
      ),
      child: Text(
        '${index + 1}',
        textAlign: TextAlign.center,
        style: theme.textTheme.labelMedium?.copyWith(
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }
}

Future<void> compareSelected(
  BuildContext context,
  LabStore store,
  List<SampleProfile> selected,
  List<SampleProfile> profiles,
) async {
  final page = _Comparison(
    store: store,
    mobile: LabPlatform.current.mobile,
    left: selected.first,
    initial: selected[1],
    others: profiles.where((p) => p != selected.first).toList(),
    additional: selected.skip(2).toList(),
  );
  if (LabPlatform.current.mobile) {
    await Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: (_) => page));
  } else {
    await showDialog<void>(context: context, builder: (_) => page);
  }
}

class _Comparison extends StatefulWidget {
  final LabStore store;
  const _Comparison({
    this.additional = const [],
    required this.store,
    required this.left,
    required this.others,
    required this.initial,
    this.mobile = false,
  });
  final SampleProfile left, initial;
  final List<SampleProfile> additional;
  final List<SampleProfile> others;
  final bool mobile;
  @override
  State<_Comparison> createState() => _ComparisonState();
}

class _ComparisonState extends State<_Comparison> {
  final _horizontal = ScrollController();
  late final _columns = [widget.left, widget.initial, ...widget.additional];
  late final _profiles = [widget.left, ...widget.others];
  bool _free = false, _onlyChanges = false;
  late SampleComparison _comparison = SampleComparison(_columns);

  Future<void> _saveGroup() async {
    final project = _columns.first.records.first.project;
    final members = <LabSample>[];
    final labels = <String>{};
    for (final item in _columns) {
      final sample = item.sample;
      final projectName = item.records.first.project;
      var label = projectName == project
          ? sample.label
          : (projectName.isEmpty ? '未分组' : projectName) + ' · ' + sample.label;
      final prefix = label;
      for (int n = 2; !labels.add(label.toLowerCase()); n++) {
        label = '$prefix ($n)';
      }
      members.add(label == sample.label ? sample : sample.edit(label: label));
    }
    String title = '', goal = '', conclusion = '';
    final ok = await showProjectForm(
      context,
      title: '保存对比结论',
      submit: '保存对比',
      fields: (_) => [
        Text('所属项目「' + (project.isEmpty ? '未分组' : project) + '」'),
        Text(members.map((s) => s.label).join('、')),
        TextField(
          decoration: const InputDecoration(labelText: '对比名称'),
          onChanged: (v) => title = v.trim(),
        ),
        TextField(
          decoration: const InputDecoration(labelText: '实验目的（选填）'),
          onChanged: (v) => goal = v.trim(),
        ),
        TextField(
          decoration: const InputDecoration(labelText: '对比结论'),
          minLines: 2,
          maxLines: 6,
          onChanged: (v) => conclusion = v.trim(),
        ),
      ],
      save: () async {
        if (title.isEmpty) throw const FormatException('请填写对比名称。');
        if (!widget.store.records.toSet().containsAll(
          _columns.expand((p) => p.records),
        ))
          throw StateError('样品已有变化，请重新打开对比。');
        await widget.store.save(
          LabRecord(
            title: comparisonPrefix + title,
            project: project,
            participants: members,
            purpose: goal,
            conclusion: conclusion,
          ),
        );
      },
    );
    if (mounted && ok)
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请在「样品对比 → 已保存的对比」查看。')));
  }

  @override
  void dispose() {
    _horizontal.dispose();
    super.dispose();
  }

  String? _metric;
  bool _descending = false;
  void _update(VoidCallback edit) {
    setState(() {
      edit();
      if (_metric case final field?) {
        if (!_columns.any((p) => p.keyResults.containsKey(field))) {
          _metric = null;
        } else {
          final sorted = sortByResult(_columns, field, descending: _descending);
          _columns.setAll(0, sorted);
        }
      }
      _comparison = SampleComparison(_columns, onlyChanges: _onlyChanges);
    });
  }

  Future<void> _add() async {
    final remaining = _profiles.where((p) => !_columns.contains(p)).toList();
    final selected = <SampleProfile>{};
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, refresh) {
          return AlertDialog(
            title: const Text('添加对比样品'),
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 24,
            ),
            contentPadding: const EdgeInsets.symmetric(vertical: 10),
            content: SizedBox(
              width: 440,
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: remaining.length,
                itemBuilder: (_, i) {
                  final p = remaining[i];
                  return CheckboxListTile(
                    value: selected.contains(p),
                    title: Text(p.sample.label),
                    subtitle: Text('${p.process.length} 条 · ${p.details}'),
                    onChanged: (v) => refresh(() {
                      if (v == true) {
                        selected.add(p);
                      } else {
                        selected.remove(p);
                      }
                    }),
                  );
                },
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: selected.isEmpty
                    ? null
                    : () => Navigator.pop(dialog, true),
                child: Text('添加（${selected.length}）'),
              ),
            ],
          );
        },
      ),
    );
    if (!mounted || ok != true) return;
    _update(() => _columns.addAll(selected));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _horizontal.hasClients) {
        _horizontal.animateTo(
          _horizontal.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  String _label(SampleProfile p) {
    final s = p.sample;
    return [
      s.label,
      if (s.batch.isNotEmpty) '批次 ${s.batch}',
      '档案 ${s.id.substring(0, 8)}',
      if (p.records.first.project.isNotEmpty) p.records.first.project,
    ].join(' · ');
  }

  Widget _header(SampleProfile p) {
    final theme = Theme.of(context);
    final change =
        _columns.length == 2 && p == _columns.last && _profiles.length > 2;
    final content = Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                p.sample.label,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: theme.colorScheme.primary,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                {
                  if (p.records.first.project.isNotEmpty)
                    p.records.first.project,
                  '${p.comparison.length} 条',
                  if (!widget.mobile) ...p.details.split(' · '),
                }.join(' · '),
                style: theme.textTheme.bodySmall,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              if (p.keyResults.isNotEmpty)
                Tooltip(
                  message: p.keyResults.entries
                      .map((e) => '${e.key}  ${e.value}')
                      .join('\n'),
                  child: Text(
                    [
                      for (final key in {
                        _metric,
                        ...p.keyResults.keys,
                      }.nonNulls)
                        if (p.keyResults.containsKey(key))
                          '★ $key  ${p.keyResults[key]}',
                    ].join(' · '),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
          ),
        ),
        if (change) const Icon(Icons.expand_more),
        if (_columns.length > 2)
          IconButton(
            tooltip: '从对比中移除 ${p.sample.label}',
            onPressed: () => _update(() => _columns.remove(p)),
            icon: const Icon(Icons.close, size: 18),
          ),
      ],
    );
    return Expanded(
      child: Padding(
        padding: EdgeInsets.all(widget.mobile ? 10 : 14),
        child: change
            ? PopupMenuButton<SampleProfile>(
                tooltip: '更换对比样品',
                position: PopupMenuPosition.under,
                onSelected: (p) => _update(() => _columns[1] = p),
                itemBuilder: (_) => [
                  for (final other in _profiles.where(
                    (p) => p != _columns.first,
                  ))
                    CheckedPopupMenuItem(
                      value: other,
                      checked: other == p,
                      child: Text(_label(other)),
                    ),
                ],
                child: content,
              )
            : Tooltip(message: _label(p), child: content),
      ),
    );
  }

  Widget _cell(
    SampleProfile profile,
    int? index,
    Set<String> differences, {
    List<int?>? aligned,
  }) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    if (index == null) {
      return Expanded(
        child: Padding(
          padding: EdgeInsets.all(widget.mobile ? 10 : 18),
          child: Text('—  无对应记录', style: muted),
        ),
      );
    }
    final entry = profile.comparison[index];
    final step = entry.actual?.step;
    final source = [
      entry.status,
      if (step != null) _when(step) else if (entry.skipReason == null) '计划参数',
      if (entry.record.project.isNotEmpty) entry.record.project,
      if (entry.actual != null) entry.actual!.scope,
      if (entry.actual?.issue.isNotEmpty == true) entry.actual!.issue,
    ].join(' · ');
    final accent = theme.brightness == Brightness.dark
        ? Colors.amber.shade200
        : Colors.brown.shade800;
    return Expanded(
      child: Padding(
        padding: EdgeInsets.all(widget.mobile ? 10 : 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _Number(index),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    entry.title,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 5),
            Text(source, style: muted),
            if (entry.recipeName.isNotEmpty)
              Text(
                '${entry.actual == null ? "计划配方" : "使用配方"} · ${entry.recipeName}',
                style: muted,
              ),
            if (entry.task?.hint.isNotEmpty == true)
              Text('计划 · ${entry.task!.hint}', style: muted),
            if (entry.fields.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 5,
                children: [
                  for (final f in entry.fields.entries)
                    Builder(
                      builder: (_) {
                        final changed = differences.contains(f.key);
                        return Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: changed
                                ? Colors.amber.withValues(alpha: .22)
                                : theme.colorScheme.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            '${f.key}  ${f.value.isEmpty ? "未填写" : f.value}',
                            style: changed
                                ? TextStyle(
                                    color: accent,
                                    fontWeight: FontWeight.w600,
                                  )
                                : null,
                          ),
                        );
                      },
                    ),
                ],
              ),
            ],
            if (entry.note.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(entry.note),
              ),
            if (step != null && step.files.isNotEmpty)
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final file in step.files.where((f) => !isAudioFile(f)))
                    InkWell(
                      onTap: () {
                        if (!widget.mobile && aligned != null) {
                          final photos = <PhotoColumn>[
                            for (final (i, v) in aligned.indexed)
                              if (v != null)
                                if (_columns[i].comparison[v].actual?.step
                                    case final s?)
                                  if (s.files.any((f) => !isAudioFile(f)))
                                    (
                                      label:
                                          '${_columns[i].records.first.project} / ${_columns[i].sample.label}',
                                      step: s,
                                    ),
                          ];
                          if (photos.length > 1) {
                            comparePhotos(context, widget.store, photos, file);
                            return;
                          }
                        }
                        previewFile(
                          context,
                          widget.store,
                          file,
                          caption: step.fileNotes[file],
                          record: step.inherited ? null : entry.record,
                        );
                      },
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: Image.file(
                              widget.store.mediaFile(file),
                              width: 64,
                              height: 56,
                              fit: BoxFit.cover,
                              cacheWidth: 180,
                              semanticLabel: '查看${profile.sample.label}的照片',
                              errorBuilder: (_, _, _) =>
                                  const Icon(Icons.broken_image_outlined),
                            ),
                          ),
                          if (step.fileNotes[file] case final caption?)
                            SizedBox(
                              width: 92,
                              child: Text(
                                caption,
                                textAlign: TextAlign.center,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: muted,
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _divided(Widget row) => Stack(
    children: [
      row,
      Positioned.fill(
        child: IgnorePointer(
          child: Row(
            children: [
              for (var col = 0; col < _columns.length; col++) ...[
                if (col > 0) const VerticalDivider(width: 1),
                const Spacer(),
              ],
            ],
          ),
        ),
      ),
    ],
  );

  Widget _row(int index) {
    final row = _comparison.rows[index];
    final differences = differingFields(_comparison.entries(row).nonNulls);
    return _divided(
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (col, p) in _columns.indexed)
            _cell(p, row[col], differences, aligned: row),
        ],
      ),
    );
  }

  Widget _freeColumns(ThemeData theme) {
    final desktop = LabPlatform.current.desktop;
    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final p in _columns)
          Expanded(
            key: ValueKey(('free', p.sample.id)),
            child: desktop && p.comparison.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(18),
                    child: Text(
                      '暂无工艺计划或记录',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  )
                : _ProcessList(
                    itemCount: p.comparison.length,
                    itemBuilder: (_, i) => Row(children: [_cell(p, i, {})]),
                  ),
          ),
      ],
    );
    return desktop ? _divided(row) : row;
  }

  Widget _table(BuildContext context, BoxConstraints space) {
    final theme = Theme.of(context);
    final visible = (space.maxWidth ~/ (widget.mobile ? 180 : 246)).clamp(
      2,
      _columns.length,
    );
    final width = space.maxWidth * (_columns.length / visible);
    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: Scrollbar(
        controller: _horizontal,
        thumbVisibility: true,
        interactive: true,
        child: SingleChildScrollView(
          controller: _horizontal,
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: width,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ColoredBox(
                  color: theme.colorScheme.primary.withValues(alpha: .08),
                  child: Row(children: [for (final p in _columns) _header(p)]),
                ),
                if (_free)
                  Flexible(child: _freeColumns(theme))
                else if (_comparison.rows.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(
                      _comparison.hasResultDifference
                          ? '仅关键结果有差异，请查看列头。'
                          : _onlyChanges
                          ? '没有发现差异。'
                          : '所选样品暂无工艺计划或记录。',
                    ),
                  )
                else
                  Flexible(
                    child: _ProcessList(
                      key: ValueKey(_columns.map((p) => p.sample.id).join(',')),
                      itemCount: _comparison.rows.length,
                      itemBuilder: (_, i) => _row(i),
                    ),
                  ),
                if (width > space.maxWidth) const SizedBox(height: 12),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final add = TextButton.icon(
      onPressed: _columns.length < _profiles.length ? _add : null,
      icon: const Icon(Icons.add, size: 18),
      label: const Text('添加样品'),
    );
    final content = Column(
      mainAxisSize: widget.mobile ? MainAxisSize.max : MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(14, widget.mobile ? 0 : 8, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!widget.mobile)
                      Text(
                        '样品工艺对比',
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    Text(
                      _free ? '每列独立滚动' : '${_columns.length} 片 · 黄色标出参数差异',
                      style: theme.textTheme.bodySmall,
                    ),
                    if (widget.mobile && _columns.length > 2)
                      Text('左右滑动查看更多样品', style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
              IconButton(
                tooltip: '保存对比结论',
                onPressed: _saveGroup,
                icon: const Icon(Icons.bookmark_add_outlined),
              ),
              add,
              if (!widget.mobile)
                IconButton(
                  tooltip: '关闭对比',
                  onPressed: Navigator.of(context).pop,
                  icon: const Icon(Icons.close),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: Wrap(
            spacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (!widget.mobile && _comparison.metrics.isNotEmpty)
                PopupMenuButton<String>(
                  tooltip: '按关键结果排序',
                  onSelected: (field) => _update(() {
                    _descending = _metric == field ? !_descending : true;
                    _metric = field;
                  }),
                  itemBuilder: (_) => [
                    for (final metric in _comparison.metrics)
                      PopupMenuItem(
                        value: metric,
                        enabled: _columns.any(
                          (p) =>
                              double.tryParse(
                                p.keyResults[metric] ?? '',
                              )?.isFinite ==
                              true,
                        ),
                        child: Text(
                          '$metric · ${_metric == metric && _descending ? "升序" : "降序"}',
                        ),
                      ),
                  ],
                  child: Chip(
                    avatar: Icon(
                      _metric == null
                          ? Icons.sort
                          : _descending
                          ? Icons.arrow_downward
                          : Icons.arrow_upward,
                      size: 16,
                    ),
                    label: Text(_metric ?? '按关键结果排序'),
                  ),
                ),
              for (final mode in [false, true])
                ChoiceChip(
                  label: Text(mode ? '自由滑动' : '自动对齐'),
                  showCheckmark: false,
                  selected: _free == mode,
                  onSelected: (_) => _update(() {
                    _free = mode;
                    _onlyChanges = false;
                  }),
                ),
              if (!_free)
                FilterChip(
                  label: const Text('仅看差异'),
                  selected: _onlyChanges,
                  onSelected: (v) => _update(() => _onlyChanges = v),
                ),
              if (LabPlatform.current.desktop)
                ComparisonExportButton(
                  store: widget.store,
                  comparison: _comparison,
                  free: _free,
                ),
            ],
          ),
        ),
        Flexible(child: LayoutBuilder(builder: _table)),
      ],
    );
    if (widget.mobile) {
      return Scaffold(
        appBar: AppBar(title: const Text('样品工艺对比')),
        body: SafeArea(child: content),
      );
    }
    return Dialog(
      backgroundColor: theme.colorScheme.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: _columns.length > 2 ? 1560 : 960,
          maxHeight: 760,
        ),
        child: content,
      ),
    );
  }
}
