import 'package:flutter/material.dart';
import 'flow.dart';
import 'flow_detail.dart';
import 'model.dart';
import 'sample_lineage.dart';
import 'sample_process_view.dart';

typedef TemplateUse = ({
  SampleProfile profile,
  String project,
  String reason,
  DateTime when,
});

// Use saved identities, never infer that an identically named template ran.
// An equipment match alone is useful for troubleshooting, not proof of use.
List<TemplateUse> templateUses(LabStore store, FlowItem item) {
  final result = <TemplateUse>[];
  for (final project in store.records.map((r) => r.project).toSet()) {
    final w = FlowWorkspace(store, project);
    for (final sample in w.samples) {
      final r = w.route(sample.id);
      final tasks = {
        for (final t in r.plan?.tasks ?? const <FlowTask>[]) t.id: t,
      };
      bool matches(FlowTask? task) =>
          task != null &&
          switch (item.kind) {
            FlowKind.recipe => task.sourceRecipeId == item.id,
            FlowKind.step => task.sourceStepId == item.id,
            FlowKind.module => task.sourceModuleId == item.id,
            FlowKind.flow => task.sourceFlowId == item.id,
          };
      FlowEvent? hit, device;
      for (final e in r.events.reversed) {
        if (!e.isProcess) continue;
        if (item.kind == FlowKind.recipe
            ? e.link.recipe?.sourceId == item.id
            : e.link.archivedSources.contains(item.id) ||
                  matches(tasks[e.link.task])) {
          hit = e;
          break;
        }
        final equipment = e.step.fields['设备'] ?? e.link.recipe?.equipment;
        if (item.kind == FlowKind.recipe &&
            item.equipment.trim().isNotEmpty &&
            equipment?.trim() == item.equipment.trim())
          device ??= e;
      }
      final assigned =
          item.kind == FlowKind.flow && r.plan?.sourceFlowId == item.id;
      final planned = tasks.values.any((t) => matches(t) && !r.handled(t.id));
      if (hit == null && device == null && !planned && !assigned) continue;
      final reason = hit != null
          ? '${r.historical(hit) || hit.link.removed ? '历史执行' : '已执行'} · ${hit.step.title}'
          : assigned
          ? '已应用流程'
          : planned
          ? '仅计划'
          : '仅同设备 · ${item.equipment}';
      result.add((
        profile: SampleProfile(
          sample,
          w.records
              .where(
                (record) =>
                    !isComparisonGroup(record) &&
                    record.participants.any((p) => p.id == sample.id),
              )
              .toList(),
          sample.material,
        ),
        project: project,
        reason: reason,
        when:
            hit?.step.time ??
            (planned || assigned ? null : device?.step.time) ??
            w.addedAt(sample),
      ));
    }
  }
  return result..sort((a, b) => b.when.compareTo(a.when));
}

Future<void> showTemplateUsage(
  BuildContext context,
  LabStore store,
  FlowItem item,
) async {
  final uses = templateUses(store, item);
  final selected = <SampleProfile>{};
  final version = store.dataVersion;
  final action = await showDialog<Object>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 24),
        contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        title: Text(
          '使用过的样品 · ${item.name}',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        content: SizedBox(
          width: 560,
          height: 400,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('按执行时间倒序，未执行的样品显示添加日期。旧记录缺少来源时不按名称推断。'),
              const SizedBox(height: 8),
              Expanded(
                child: uses.isEmpty
                    ? const Center(child: Text('暂无匹配样品'))
                    : ListView.builder(
                        itemCount: uses.length,
                        itemBuilder: (_, i) {
                          final use = uses[i], p = use.profile;
                          final results = p.keyResults;
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            horizontalTitleGap: 6,
                            leading: Checkbox(
                              value: selected.contains(p),
                              onChanged: (v) => update(() {
                                if (v == true) {
                                  selected.add(p);
                                } else {
                                  selected.remove(p);
                                }
                              }),
                            ),
                            title: Text(
                              '${use.project.isEmpty ? '未分组' : use.project} / ${p.sample.label}',
                            ),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${use.reason} · ${use.when.toLocal().toString().substring(0, 10)}',
                                ),
                                if (results.isNotEmpty)
                                  Text(
                                    '当前关键结果 · ${results.entries.map((f) => "${f.key} ${f.value}").join("  ·  ")}',
                                    style: TextStyle(
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.primary,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                              ],
                            ),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => Navigator.pop(c, use),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('关闭'),
          ),
          FilledButton(
            onPressed: selected.length < 2
                ? null
                : () => Navigator.pop(c, 'compare'),
            child: Text('对比已选（${selected.length}）'),
          ),
        ],
      ),
    ),
  );
  if (!context.mounted || action == null) return;
  if (store.dataVersion != version) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('项目已更新，请重新查看。')));
    return;
  }
  if (action is TemplateUse) {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FlowDetail(
          store: store,
          project: action.project,
          sampleId: action.profile.sample.id,
        ),
      ),
    );
  } else {
    await compareSelected(context, store, selected.toList(), [
      for (final use in uses) use.profile,
    ]);
  }
}
