import 'package:flutter/material.dart';
import 'model.dart';
import 'project_form.dart';

Future<FlowItem?> saveSampleTemplate(
  BuildContext context,
  SampleTemplates data,
  String sample, {
  String? eventKey,
}) => showDialog<FlowItem>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _Capture(data, sample, eventKey),
);

enum _Mode { create, version, update }

class _Capture extends StatefulWidget {
  const _Capture(this.data, this.sample, this.eventKey);
  final SampleTemplates data;
  final String sample;
  final String? eventKey;
  @override
  State<_Capture> createState() => _CaptureState();
}

class _CaptureState extends State<_Capture> {
  SampleTemplates get data => widget.data;
  List<TemplateStep> get rows => data.rows;
  late final original = data.original;
  final name = TextEditingController();
  late FlowKind kind;
  _Mode mode = _Mode.create;
  bool pending = false;
  int start = -1, end = -1;
  String? error;

  @override
  void initState() {
    super.initState();
    pending = rows.every((r) => r.actual == null);
    kind = widget.eventKey == null ? FlowKind.flow : FlowKind.step;
    if (widget.eventKey != null) {
      start = end = rows.indexWhere((r) => r.actual?.key == widget.eventKey);
    }
    _suggest();
  }

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  void _suggest() {
    error = null;
    final source = original?.name ?? data.route.plan?.name ?? '探索流程';
    String base = switch (kind) {
      FlowKind.flow =>
        mode == _Mode.update
            ? source
            : mode == _Mode.version
            ? source.replaceFirst(RegExp(r'[- ]v\d+$'), '')
            : '$source-探索版',
      FlowKind.module => start < 0 ? '' : rows[start].moduleName,
      _ => start < 0 ? '' : rows[start].name,
    };
    if (mode != _Mode.update && base.isNotEmpty) {
      final names = data.store.library(kind).map((i) => i.name).toSet();
      var n = mode == _Mode.version ? 2 : 1;
      while (names.contains(n == 1 ? base : '$base-v$n')) {
        n++;
      }
      if (n > 1) base = '$base-v$n';
    }
    name.text = base;
  }

  bool _selected(int index) => kind == FlowKind.flow
      ? pending || rows[index].actual != null
      : index >= start && index <= end;

  void _select(int i) => setState(() {
    final suggest = name.text.isEmpty || kind != FlowKind.module;
    if (kind != FlowKind.module || start < 0) {
      start = end = i;
    } else if (i < start) {
      start = i;
    } else if (i > end) {
      end = i;
    } else if (start == end) {
      start = end = -1;
    } else if (i == start) {
      start++;
    } else if (i == end) {
      end--;
    } else {
      start = end = i;
    }
    error = null;
    if (suggest) _suggest();
  });

  Future<void> _save(List<TemplateStep> selected) async {
    if (mode == _Mode.update) {
      final source = original!;
      final oldNames = source.children.map(
        (id) => data.store.libraryItem(id)?.name ?? '已删除',
      );
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('更新原模板「${source.name}」？'),
          scrollable: true,
          content: SizedBox(
            width: 480,
            child: Text(
              '库内模块：${oldNames.join(" → ")}\n'
              '本次将用预览中的 ${selected.length} 步替换原路线，未选入的步骤将从原模板中移除。\n'
              '已有样品和其他模板不变。建议优先另存为新版本。',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('返回核对'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('确认更新原模板'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    try {
      final saved = data.save(
        kind,
        name.text,
        selected,
        replace: mode == _Mode.update ? original : null,
      );
      Navigator.pop(context, saved);
    } catch (e) {
      setState(() => error = projectError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final selected = [
      for (final (i, row) in rows.indexed)
        if (_selected(i)) row,
    ];
    final count = selected.where((e) => e.actual != null).length;
    final theme = Theme.of(context);
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 750, maxHeight: 740),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              Text(
                '回存到 Flow 库 · ${widget.sample}',
                style: theme.textTheme.titleLarge,
              ),
              Wrap(
                spacing: 8,
                children: [
                  for (final k in FlowKind.values)
                    ChoiceChip(
                      label: Text(k.label),
                      selected: kind == k,
                      onSelected: (_) => setState(() {
                        if (kind == k) return;
                        kind = k;
                        mode = _Mode.create;
                        start = end = k == FlowKind.module
                            ? -1
                            : rows.indexWhere((r) => r.actual != null);
                        if (start < 0 &&
                            k != FlowKind.module &&
                            rows.isNotEmpty)
                          start = end = 0;
                        _suggest();
                      }),
                    ),
                ],
              ),
              if (kind == FlowKind.flow && original != null)
                DropdownButtonFormField<_Mode>(
                  initialValue: mode,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    isDense: true,
                    labelText: '保存方式',
                  ),
                  items: [
                    const DropdownMenuItem(
                      value: _Mode.create,
                      child: Text('另存为 Flow'),
                    ),
                    const DropdownMenuItem(
                      value: _Mode.version,
                      child: Text('另存为新版本 Flow'),
                    ),
                    DropdownMenuItem(
                      value: _Mode.update,
                      child: Text(
                        '更新原模板 · ${original!.name}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                  onChanged: (m) => setState(() {
                    mode = m!;
                    _suggest();
                  }),
                ),
              TextField(
                key: const ValueKey('template-name'),
                controller: name,
                readOnly: mode == _Mode.update,
                decoration: InputDecoration(
                  labelText: '${kind.label} 名称',
                  isDense: true,
                  border: const OutlineInputBorder(),
                ),
              ),
              if (kind == FlowKind.flow && rows.any((e) => e.actual == null))
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: pending,
                  title: const Text('同时保存待做步骤的计划参数'),
                  onChanged: (v) => setState(() => pending = v!),
                ),
              Text(switch (kind) {
                FlowKind.flow => '按本片计划顺序保存。方案外工艺按时间列在末尾。',
                FlowKind.module => '勾选起点和终点，自动选中中间步骤。再点中间一步可重新选择。',
                _ => '选择一个步骤，核对下方参数。',
              }),
              Expanded(
                child: Material(
                  color: theme.colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(12),
                  clipBehavior: Clip.antiAlias,
                  child: ListView.builder(
                    itemCount: rows.length,
                    itemBuilder: (_, i) {
                      final row = rows[i], active = _selected(i);
                      return ListTile(
                        key: ValueKey(('save-row', i)),
                        dense: true,
                        selected: active,
                        selectedTileColor: theme.colorScheme.primaryContainer
                            .withValues(alpha: .4),
                        leading: kind == FlowKind.flow
                            ? Icon(
                                active
                                    ? Icons.check_circle_outline
                                    : Icons.remove_circle_outline,
                              )
                            : Icon(
                                active
                                    ? Icons.check_box
                                    : Icons.check_box_outline_blank,
                              ),
                        title: Text(
                          '${i + 1}   ${row.moduleName} · ${row.name}',
                        ),
                        subtitle:
                            row.summary.isEmpty && row.alternatives.isEmpty
                            ? null
                            : Text(
                                [
                                  if (row.summary.isNotEmpty) row.summary,
                                  if (kind != FlowKind.recipe &&
                                      row.alternatives.isNotEmpty)
                                    '另含候选配方 · ${row.alternatives.map((r) => r.label).join("、")}',
                                ].join('\n'),
                              ),
                        trailing: Text(
                          row.actual == null ? '待做 · 计划值' : '已完成 · 记录值',
                        ),
                        onTap: kind == FlowKind.flow ? null : () => _select(i),
                      );
                    },
                  ),
                ),
              ),
              Text(
                '已选 ${selected.length} 步 · 记录 $count 步 · 计划 ${selected.length - count} 步',
                style: theme.textTheme.titleSmall,
              ),
              Text(
                '不带入样品信息、附件、现场备注和返工历史。${data.skipped > 0 ? "已排除 ${data.skipped} 个跳过、待返工或异常步骤。" : ""}',
                style: theme.textTheme.bodySmall,
              ),
              if (error != null)
                Text(error!, style: TextStyle(color: theme.colorScheme.error)),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: 10),
                  FilledButton(
                    onPressed: selected.isEmpty ? null : () => _save(selected),
                    child: Text(
                      mode == _Mode.update
                          ? '核对更新'
                          : kind == FlowKind.module
                          ? '打包存为 Module'
                          : '保存 ${kind.label}',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
