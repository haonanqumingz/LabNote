import 'sample_cover.dart';
import 'sample_lineage.dart';
import 'sample_process_view.dart';
import 'package:flutter/material.dart';

import 'actions.dart';
import 'backup_page.dart';
import 'drafts.dart';
import 'help.dart';
import 'lab_platform.dart';
import 'update_dialog.dart';
import 'flow.dart';
import 'flow_detail.dart';
import 'model.dart';
import 'management_menu.dart';
import 'record_search.dart';

// A project book can have an unattributed import. Keep that record accessible
// for assigning its samples without treating the whole project as an old run.
bool needsArchive(LabRecord r) =>
    r.steps.any((s) => s.sampleIds.isEmpty) ||
    (r.flow == null && !isComparisonGroup(r));

class PendingDrafts extends StatelessWidget {
  const PendingDrafts({super.key, required this.store});
  final LabStore store;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: store.draftChanges,
    builder: (context, _, _) {
      final count = pendingDrafts(store).length;
      if (count == 0) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Material(
          color: Theme.of(context).colorScheme.secondaryContainer,
          borderRadius: BorderRadius.circular(14),
          child: ListTile(
            leading: const Icon(Icons.edit_note),
            title: Text('有 $count 条记录未保存'),
            subtitle: const Text('仅保存在本机，点此继续填写'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => openDrafts(context, store),
          ),
        ),
      );
    },
  );
}

class NotebookHome extends StatefulWidget {
  const NotebookHome({
    super.key,
    required this.store,
    required this.create,
    required this.openProject,
    required this.openRecord,
    this.mobile = false,
  });
  final LabStore store;
  final VoidCallback create;
  final ValueChanged<String> openProject;
  final ValueChanged<LabRecord> openRecord;
  final bool mobile;
  @override
  State<NotebookHome> createState() => _NotebookHomeState();
}

class _NotebookHomeState extends State<NotebookHome> {
  final query = TextEditingController();
  final _openCards = <(String, String)>{};
  @override
  void dispose() {
    query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final records = store.records;
    final archived = store.archivedProjects;
    final projects = <String, FlowWorkspace>{};
    for (final r in records) {
      if (r.project.trim().isEmpty || archived.contains(r.project)) continue;
      projects.putIfAbsent(r.project, () => FlowWorkspace(store, r.project));
    }
    final search = RecordSearch(query.text);
    final searching = search.terms.isNotEmpty;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final recent = <(FlowWorkspace, LabSample, SampleRoute, DateTime)>[];
    final matchingProjects = <FlowWorkspace>[];
    // Older notebooks allow no project. Keep them in their original editor
    // because recording a planned step requires a named project.
    final old = [
      for (final record in records)
        if (record.project.trim().isEmpty &&
            needsArchive(record) &&
            (searching ? search.matches(record) : projects.isEmpty))
          record,
    ];
    for (final w in projects.values) {
      if (!searching ||
          search.terms.every(
            (t) =>
                w.project.toLowerCase().contains(t) ||
                w.goal.toLowerCase().contains(t),
          ))
        matchingProjects.add(w);
      if (searching)
        old.addAll(
          w.records.where((r) => needsArchive(r) && search.matches(r)),
        );
      for (final sample in w.samples) {
        final r = w.route(sample.id);
        if (searching) {
          if (!w.records.any(
                (record) => search.matches(record, identity: sample),
              ) &&
              !search.terms.every(
                (t) => [
                  r.plan?.name ?? '',
                  r.nextLabel,
                  r.state.statusNote,
                  ...r.state.skipped.values,
                  ...r.events.map((e) => e.link.stage),
                  ...r.rounds.map((e) => e.reason),
                ].join(' ').toLowerCase().contains(t),
              ))
            continue;
        } else if (r.status != '进行中') {
          continue;
        }
        final last = r.events.isEmpty
            ? w.records
                  .firstWhere(
                    (v) => v.participants.any((p) => p.id == sample.id),
                  )
                  .created
            : r.events
                  .map((e) => e.step.enteredAt)
                  .reduce((a, b) => a.isAfter(b) ? a : b);
        recent.add((w, sample, r, last));
      }
    }
    recent.sort((a, b) => b.$4.compareTo(a.$4));
    final shown = searching
        ? recent
        : recent.take(widget.mobile ? 3 : 6).toList();
    final pending = recent
        .where((v) => v.$3.sheet.unresolved.isNotEmpty)
        .toList();
    void detail(
      FlowWorkspace w,
      LabSample s, {
      bool quick = false,
      bool issues = false,
    }) => Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => FlowDetail(
          store: store,
          project: w.project,
          sampleId: s.id,
          startEntry: quick,
          showIssues: issues,
        ),
      ),
    );
    Widget heading(String title) => Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 10),
      child: Text(
        title,
        style: theme.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.bold,
        ),
      ),
    );
    Widget sampleTile((FlowWorkspace, LabSample, SampleRoute, DateTime) item) {
      final (w, s, r, _) = item;
      final issues = r.sheet.unresolved.length;
      final token = (w.project, s.id);
      final peek = _openCards.contains(token);
      final plan = r.plan;
      final done = r.handledCount;
      final total = plan?.tasks.length ?? 0;
      final status = r.status;
      return Card(
        elevation: 0,
        margin: const EdgeInsets.only(bottom: 10),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: colors.outlineVariant),
        ),
        color: colors.surfaceContainerLow,
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            InkWell(
              onTap: () => detail(w, s),
              child: SizedBox(
                height: 104,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    SampleCover(
                      image: store.sampleCover(s.id),
                      position: w.samples.indexOf(s),
                    ),
                    Positioned(
                      left: 10,
                      top: 9,
                      right: 10,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            vertical: 3,
                            horizontal: 8,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black45,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            w.project,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            InkWell(
              onTap: () => detail(w, s),
              child: Padding(
                padding: const EdgeInsets.all(15),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            s.label,
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (w.data.routes.containsKey(s.id))
                          Flexible(
                            child: Text(
                              status,
                              style: theme.textTheme.bodySmall,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        const Icon(Icons.chevron_right, size: 18),
                      ],
                    ),
                    const SizedBox(height: 6),
                    if (total > 0) ...[
                      Text(
                        plan!.name +
                            (r.state.skipped.isEmpty
                                ? '   $done / $total 步'
                                : ' · ${r.progressLabel}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        child: LinearProgressIndicator(
                          value: done / total,
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                    ],
                    if (s.location.isNotEmpty) Text('位置 · ${s.location}'),
                    if (r.state.statusNote.isNotEmpty) Text(r.state.statusNote),
                    Text(
                      (r.next != null && status == '进行中' ? '下一步 · ' : '') +
                          r.nextLabel,
                      style: TextStyle(
                        color: colors.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (issues > 0)
                      TextButton.icon(
                        onPressed: () => detail(w, s, issues: true),
                        style: TextButton.styleFrom(
                          foregroundColor: colors.error,
                        ),
                        icon: const Icon(Icons.error_outline, size: 17),
                        label: Text('$issues 项异常待处理'),
                      ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                children: [
                  if (status == '进行中')
                    FilledButton.tonalIcon(
                      onPressed: () => detail(w, s, quick: r.next != null),
                      icon: const Icon(Icons.add, size: 17),
                      label: Text(r.next != null ? '记录下一步' : '查看工艺单'),
                    ),
                  TextButton.icon(
                    onPressed: () => setState(() {
                      if (!_openCards.remove(token)) _openCards.add(token);
                    }),
                    iconAlignment: IconAlignment.end,
                    icon: Icon(peek ? Icons.expand_less : Icons.expand_more),
                    label: Text(peek ? '收起工艺' : '展开工艺'),
                  ),
                ],
              ),
            ),
            if (peek)
              ProcessSummary(
                store: store,
                profile: SampleProfile(
                  s,
                  w.records
                      .where((e) => e.participants.any((p) => p.id == s.id))
                      .toList(),
                  w.project,
                ),
                profiles: SampleProfile.list(store, RecordSearch('')),
                expanded: {for (final k in _openCards) k.$2},
                mobile: widget.mobile,
              ),
          ],
        ),
      );
    }

    const label = '项目总览';
    return SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: widget.mobile ? 760 : 1260),
          child: ListView(
            key: PageStorageKey(label),
            padding: EdgeInsets.fromLTRB(
              widget.mobile ? 16 : 24,
              14,
              widget.mobile ? 16 : 24,
              36,
            ),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  if (widget.mobile)
                    FilledButton.icon(
                      onPressed: widget.create,
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('新建项目'),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              PendingDrafts(store: store),
              if (records.isNotEmpty)
                TextField(
                  controller: query,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: '搜索项目、样品、工艺或参数',
                    prefixIcon: const Icon(Icons.search),
                    isDense: true,
                    suffixIcon: searching
                        ? IconButton(
                            tooltip: '清空搜索',
                            onPressed: () => setState(query.clear),
                            icon: const Icon(Icons.close),
                          )
                        : null,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              if (records.isEmpty) ...[
                const SizedBox(height: 48),
                Icon(
                  Icons.create_new_folder_outlined,
                  size: 52,
                  color: colors.primary,
                ),
                const SizedBox(height: 12),
                Text(
                  '从第一个项目开始',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleLarge,
                ),
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text(
                    '添加样品后可以直接记录工艺，也可以先设计方案。',
                    textAlign: TextAlign.center,
                  ),
                ),
                if (!widget.mobile)
                  Center(
                    child: FilledButton(
                      onPressed: widget.create,
                      child: const Text('创建第一个项目'),
                    ),
                  ),
              ],
              if (searching &&
                  recent.isEmpty &&
                  matchingProjects.isEmpty &&
                  old.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 30),
                  child: Text('没有匹配的项目、样品或记录'),
                ),
              if (!searching && pending.any((v) => !shown.contains(v))) ...[
                heading('异常提醒'),
                for (final item in pending.where((v) => !shown.contains(v)))
                  ListTile(
                    leading: Icon(Icons.error_outline, color: colors.error),
                    title: Text(item.$2.label + ' · ' + item.$1.project),
                    subtitle: Text(
                      item.$3.events
                              .where(item.$3.issue)
                              .lastOrNull
                              ?.step
                              .title ??
                          "待复查",
                    ),
                    onTap: () => detail(item.$1, item.$2, issues: true),
                  ),
              ],
              if (shown.isNotEmpty) ...[
                heading(searching ? '匹配的样品' : '最近使用'),
                LayoutBuilder(
                  builder: (_, box) {
                    if (widget.mobile && !searching && shown.length > 1) {
                      return SingleChildScrollView(
                        key: const PageStorageKey('recent-samples'),
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 12,
                          children: [
                            for (final item in shown)
                              SizedBox(
                                width: (box.maxWidth - 28).clamp(260.0, 360.0),
                                child: sampleTile(item),
                              ),
                          ],
                        ),
                      );
                    }
                    final cols = (box.maxWidth / 330).floor().clamp(1, 3);
                    return Wrap(
                      spacing: 12,
                      children: [
                        for (final item in shown)
                          SizedBox(
                            width: (box.maxWidth - 12 * (cols - 1)) / cols,
                            child: sampleTile(item),
                          ),
                      ],
                    );
                  },
                ),
              ],
              if (matchingProjects.isNotEmpty) ...[
                heading(searching ? '匹配的项目' : '我的项目'),
                for (final w in matchingProjects)
                  ListTile(
                    key: ValueKey(('project', w.project)),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                    leading: Icon(
                      Icons.folder_outlined,
                      color: w.data.color == 0
                          ? colors.primary
                          : Color(w.data.color),
                    ),
                    title: Tooltip(
                      triggerMode: TooltipTriggerMode.manual,
                      message: w.project.isEmpty ? '未分组' : w.project,
                      child: Text(w.project.isEmpty ? '未分组' : w.project),
                    ),
                    subtitle: w.goal.isEmpty
                        ? null
                        : Text(
                            w.goal,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(w.samples.length.toString() + ' 片'),
                        ProjectMenu(w),
                      ],
                    ),
                    onTap: () => widget.openProject(w.project),
                    onLongPress: () => ProjectMenu.longPress(context, w),
                  ),
              ],
              if (archived.isNotEmpty && !searching)
                ExpansionTile(
                  key: const PageStorageKey('archived-projects'),
                  leading: const Icon(Icons.inventory_2_outlined),
                  title: const Text('已归档项目'),
                  children: [
                    for (final name in archived)
                      ListTile(
                        title: Text(name),
                        onTap: () => widget.openProject(name),
                        trailing: ProjectMenu(FlowWorkspace(store, name)),
                        onLongPress: () => ProjectMenu.longPress(
                          context,
                          FlowWorkspace(store, name),
                        ),
                      ),
                  ],
                ),
              if (old.isNotEmpty) ...[
                heading('旧版与待归属记录'),
                for (final r in old)
                  ListTile(
                    title: Text(r.title),
                    subtitle: Text(
                      [
                        if (r.project.isNotEmpty) r.project,
                        r.sampleLabel,
                      ].join(' · '),
                    ),
                    onTap: () => widget.openRecord(r),
                    trailing: const Icon(Icons.chevron_right),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class NotebookSettings extends StatelessWidget {
  const NotebookSettings({
    super.key,
    required this.store,
    required this.desktop,
    required this.openLegacy,
    this.openTemplates,
    this.instrument,
    this.openInstrumentArchive,
    this.openLocalArchive,
  });
  final LabStore store;
  final bool desktop;
  final VoidCallback openLegacy;
  final VoidCallback? openTemplates;
  final Widget? instrument;
  final VoidCallback? openInstrumentArchive, openLocalArchive;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget row(
      IconData icon,
      String label,
      VoidCallback action, {
      String? note,
    }) => ListTile(
      leading: Icon(icon, color: theme.colorScheme.primary),
      title: Text(label),
      subtitle: note == null ? null : Text(note),
      trailing: const Icon(Icons.chevron_right, size: 18),
      onTap: action,
    );
    return SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 16),
            children: [
              Text(
                desktop ? '设置' : 'LabNote  v$labNoteVersion',
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 10),
              if (!desktop) PendingDrafts(store: store),
              const Divider(),
              Text('数据管理', style: theme.textTheme.titleSmall),
              if (instrument != null) instrument!,
              if (openInstrumentArchive != null)
                row(Icons.inventory_2_outlined, '数据归档', openInstrumentArchive!),
              if (openLocalArchive != null)
                row(
                  Icons.folder_open_outlined,
                  '本地归档',
                  openLocalArchive!,
                  note: store.current?.title,
                ),
              if (store.records.any(needsArchive))
                row(Icons.history, '旧版与待归属记录', openLegacy),
              if (openTemplates != null &&
                  (store.customTemplates.isNotEmpty ||
                      store.records.any(needsArchive)))
                row(Icons.history_edu_outlined, '旧版单步模板', openTemplates!),
              row(
                Icons.sync,
                '设备同步',
                () => showSync(context, store),
                note: store.syncDisplay,
              ),
              row(
                Icons.backup_outlined,
                '备份与恢复',
                () => openBackups(context, store),
              ),
              row(Icons.delete_outline, '回收站', () => openTrash(context, store)),
              const Divider(),
              if (LabPlatform.current.desktop ||
                  LabPlatform.current == LabPlatform.android)
                row(
                  Icons.system_update_alt,
                  '检查更新',
                  () => checkForUpdates(context),
                  note: '当前版本 v$labNoteVersion',
                ),
              row(
                Icons.help_outline,
                '使用手册',
                () => openManual(context, desktop: desktop),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
