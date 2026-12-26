import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'actions.dart';
import 'backup_page.dart';
import 'drafts.dart';
import 'history.dart';
import 'instrument_mobile.dart';
import 'experiment_groups.dart';
import 'mobile_wafer.dart';
import 'lab_platform.dart';
import 'model.dart';
import 'record_search.dart';
import 'report.dart';
import 'sample_lineage.dart';
import 'timer_record.dart';

const _teal = Color(0xff007964);
const _radius = BorderRadius.all(Radius.circular(15));
const _heading = TextStyle(fontSize: 17, fontWeight: FontWeight.w600);
const _horizontal = EdgeInsets.symmetric(horizontal: 18);

enum _Tone {
  green(0xff006e5b, 0xffdef4ec, 0xff69dfc1, 0xff164437),
  blue(0xff205ab2, 0xffe5eeff, 0xffaac8ff, 0xff1d365b),
  amber(0xff935209, 0xfffff0d9, 0xffffc377, 0xff473625),
  lilac(0xff7150ab, 0xffefe9fb, 0xffcfbaff, 0xff3a2e51);

  const _Tone(this.ink, this.tint, this.lightInk, this.darkTint);
  final int ink, tint, lightInk, darkTint;
  Color fg(BuildContext c) => Color(_dark(c) ? lightInk : ink);
  Color bg(BuildContext c) => Color(_dark(c) ? darkTint : tint);
}

bool _dark(BuildContext c) => Theme.of(c).brightness == Brightness.dark;
Color _paper(BuildContext c) =>
    _dark(c) ? const Color(0xff192322) : Colors.white;
Color _base(BuildContext c) =>
    _dark(c) ? const Color(0xff111b1b) : const Color(0xfff4f7f7);
Color _muted(BuildContext c) =>
    _dark(c) ? const Color(0xffaac1c3) : const Color(0xff52686d);
TextStyle _sub(BuildContext c) => TextStyle(fontSize: 12, color: _muted(c));
String _pad(int value) => value.toString().padLeft(2, '0');
String _time(DateTime d) => '${_pad(d.hour)}:${_pad(d.minute)}';
String _date(DateTime d) =>
    '${d.year == DateTime.now().year ? '' : '${d.year} 年 '}${d.month} 月 ${d.day} 日';
String _elapsed(Duration value) =>
    '${_pad(value.inHours)}:${_pad(value.inMinutes % 60)}:${_pad(value.inSeconds % 60)}';
bool _isPhoto(String filename) => RegExp(
  r'[.](jpe?g|png|webp|heic|heif|gif|bmp)$',
  caseSensitive: false,
).hasMatch(filename);

PopupMenuItem<String> _deleteItem(BuildContext context, String label) {
  final color = Theme.of(context).colorScheme.error;
  return PopupMenuItem(
    value: 'delete',
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.delete_outline, size: 20, color: color),
        const SizedBox(width: 8),
        Flexible(
          child: Text(label, style: TextStyle(color: color)),
        ),
      ],
    ),
  );
}

class MobileShell extends StatefulWidget {
  const MobileShell({super.key, required this.store});
  final LabStore store;

  @override
  State<MobileShell> createState() => _MobileShellState();
}

class _MobileShellState extends State<MobileShell> {
  int _tab = 0;
  String? _detailId;
  String? _sampleId;
  String _query = '';
  RecordFilter _filter = RecordFilter.all;
  final _foldedProjects = <String>{};
  final _timers = TimerSessions();
  final _scroll = ScrollController(keepScrollOffset: false);

  LabStore get store => widget.store;

  @override
  void initState() {
    super.initState();
    if (LabPlatform.current.mobileMedia) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_recoverMedia());
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _recoverMedia() async {
    await recoverLostPhoto(context, store);
    if (mounted) await recoverAudioDraft(context, store);
  }

  @override
  void didUpdateWidget(MobileShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A sync can remove the open experiment and select another one.
    // Keep the user out of that experiment until they open it deliberately.
    if (_detailId != null && _detailId != store.current?.id) {
      _showRecords();
    }
  }

  void _showRecords() {
    if (_tab != 1 || _detailId != null) _query = '';
    _detailId = null;
    _sampleId = null;
    _filter = RecordFilter.all;
    _tab = 1;
  }

  Future<void> _delete(LabRecord record) async {
    if (await deleteExperiment(context, store, record) && mounted) {
      _timers.forget(record.id);
      setState(_showRecords);
    }
  }

  void _back() => setState(() {
    if (_detailId != null) {
      _detailId = null;
    } else if (_sampleId != null) {
      _sampleId = null;
    } else {
      _tab = 0;
    }
    _query = '';
  });

  void _openSample(String id) => setState(() {
    _detailId = null;
    _sampleId = id;
    _tab = 2;
    _query = '';
    _filter = RecordFilter.all;
  });

  void _open(LabRecord r) {
    store.select(r.id);
    if (store.current?.id == r.id) setState(() => _detailId = r.id);
  }

  Future<void> _new([LabRecord? copyFrom]) async {
    if (await editExperiment(context, store, copyFrom: copyFrom) && mounted) {
      setState(() => _detailId = store.current?.id);
    }
  }

  Future<void> _toggle() async {
    try {
      await store.toggleDone();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('未能更新实验状态：$e')));
      }
    }
  }

  Future<void> _quick(String kind) async {
    if (kind == 'templates') {
      final previous = store.current;
      await openTemplates(context, store);
      if (mounted &&
          store.current != null &&
          previous?.revision != store.current!.revision) {
        setState(() => _detailId = store.current!.id);
      }
      return;
    }
    if (store.current == null || (store.current!.done && kind != 'timer')) {
      await _new();
      if (!mounted || store.current == null || store.current!.done) return;
    }
    final id = store.current!.id;
    final added = switch (kind) {
      'photo' => await capturePhoto(context, store),
      'audio' => await recordAudio(context, store),
      'timer' => await _timer(),
      _ => await editStep(
        context,
        store,
        kind: kind,
        sampleId:
            kind == 'measurement' &&
                store.current!.participants.any((p) => p.id == _sampleId)
            ? _sampleId
            : null,
      ),
    };
    if (!mounted || !added || store.current?.id != id) return;
    setState(() => _detailId = id);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<bool> _timer() async {
    final added = await _timers.open(context, store, store.current!);
    if (mounted) setState(() {});
    return added;
  }

  @override
  Widget build(BuildContext context) {
    final record = store.current;
    final detail = record != null && record.id == _detailId;
    final heading = detail
        ? '实验记录'
        : _tab == 1
        ? '全部实验'
        : _sampleId != null
        ? '样品履历'
        : '样品库';
    return PopScope(
      canPop: !detail && _tab == 0,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _back();
      },
      child: Scaffold(
        backgroundColor: _base(context),
        appBar: AppBar(
          backgroundColor: _base(context),
          scrolledUnderElevation: 0,
          automaticallyImplyLeading: false,
          leading: detail || _tab != 0
              ? IconButton(
                  tooltip: '返回',
                  onPressed: _back,
                  icon: const Icon(Icons.arrow_back_ios_new, size: 20),
                )
              : null,
          centerTitle: detail || _tab != 0,
          title: detail || _tab != 0
              ? Text(heading, style: _heading)
              : const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: _teal,
                        borderRadius: BorderRadius.all(Radius.circular(10)),
                      ),
                      child: Padding(
                        padding: EdgeInsets.all(4),
                        child: Icon(
                          Icons.science_outlined,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'LabNote',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 21,
                          letterSpacing: -.55,
                        ),
                      ),
                    ),
                  ],
                ),
          actions: [
            if (detail)
              IconButton(
                tooltip: '登记仪器数据',
                icon: const Icon(Icons.note_add_outlined),
                onPressed: () => editInstrument(context, store, record),
              ),
            if (detail)
              PopupMenuButton<String>(
                tooltip: '实验操作',
                icon: const Icon(Icons.more_vert),
                onSelected: (key) {
                  if (store.current?.id != record.id) return;
                  switch (key) {
                    case 'edit':
                      editExperiment(context, store, record: record);
                    case 'copy':
                      _new(record);
                    case 'report':
                      openReport(context, store, record);
                    case 'templates':
                      openTemplates(context, store);
                    case 'photos':
                      importPhotos(context, store);
                    case 'toggle':
                      _toggle();
                    case 'sync':
                      showSync(context, store);
                    case 'trash':
                      openTrash(context, store);
                    case 'history':
                      openHistory(context, store, record);
                    case 'delete':
                      _delete(record);
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'edit', child: Text('编辑实验信息')),
                  PopupMenuItem(
                    value: 'toggle',
                    child: Text(record.done ? '继续实验' : '结束实验'),
                  ),
                  const PopupMenuItem(value: 'photos', child: Text('从相册导入')),
                  const PopupMenuItem(value: 'templates', child: Text('工艺模板')),
                  const PopupMenuItem(value: 'copy', child: Text('新建相似实验')),
                  const PopupMenuItem(value: 'report', child: Text('实验报告')),
                  const PopupMenuItem(value: 'sync', child: Text('设备同步')),
                  const PopupMenuItem(value: 'history', child: Text('历史版本')),
                  const PopupMenuItem(value: 'trash', child: Text('回收站')),
                  _deleteItem(context, '删除实验'),
                ],
              )
            else if (_tab == 0)
              TextButton(
                onPressed: () => showSync(context, store),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: MediaQuery.sizeOf(context).width * .38,
                  ),
                  child: _Badge(
                    store.syncDisplay,
                    icon: Icons.sync,
                    tone: store.syncDisplay.startsWith('上次')
                        ? _Tone.green
                        : _Tone.amber,
                  ),
                ),
              )
            else ...[
              if (_tab == 1)
                TextButton.icon(
                  onPressed: () => openTrash(context, store),
                  icon: const Icon(Icons.delete_outline, size: 19),
                  label: const Text('回收站'),
                ),
              IconButton(
                tooltip: '新建实验',
                onPressed: _new,
                icon: const Icon(Icons.add),
              ),
            ],
          ],
        ),
        body: SafeArea(
          top: false,
          bottom: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: detail
                  ? _timeline(record)
                  : _tab == 0
                  ? _home()
                  : _library(_tab == 2),
            ),
          ),
        ),
        bottomNavigationBar: detail ? _dock(record) : _navigation(),
      ),
    );
  }

  Widget _navigation() => NavigationBar(
    selectedIndex: _tab,
    height: 69,
    indicatorColor: _Tone.green.bg(context),
    backgroundColor: _paper(context),
    elevation: 0,
    onDestinationSelected: (value) {
      if (value == 1 && _tab == 1) return;
      if (value == 4) {
        openBackups(context, store);
        return;
      }
      if (value == 3) {
        showSync(context, store);
        return;
      }
      setState(() {
        _query = '';
        _filter = RecordFilter.all;
        _sampleId = null;
        _tab = value;
      });
    },
    destinations: const [
      NavigationDestination(icon: Icon(Icons.home_outlined), label: '首页'),
      NavigationDestination(icon: Icon(Icons.menu_book_outlined), label: '实验'),
      NavigationDestination(icon: Icon(Icons.layers_outlined), label: '样品'),
      NavigationDestination(icon: Icon(Icons.sync), label: '同步'),
      NavigationDestination(icon: Icon(Icons.backup_outlined), label: '备份'),
    ],
  );

  Widget _home() {
    final today = DateTime.now();
    final active = store.current;
    final recent = store.records.where((e) => e.id != active?.id).take(3);
    return ListView(
      key: const PageStorageKey('home'),
      padding: const EdgeInsets.fromLTRB(18, 7, 18, 18),
      children: [
        Row(
          children: [
            Expanded(
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 10,
                children: [
                  const Text(
                    '今天',
                    style: TextStyle(fontSize: 23, fontWeight: FontWeight.bold),
                  ),
                  Text(
                    '${_date(today)}  周${"一二三四五六日"[today.weekday - 1]}',
                    style: _sub(context),
                  ),
                ],
              ),
            ),
            FilledButton.icon(
              icon: const Icon(Icons.add, size: 18),
              style: FilledButton.styleFrom(
                backgroundColor: _teal,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 15),
              ),
              onPressed: _new,
              label: const Text('新实验'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        GestureDetector(
          excludeFromSemantics: true,
          behavior: HitTestBehavior.opaque,
          onTap: active == null ? _new : () => _open(active),
          child: _Cover(
            record: active,
            onTap: active == null ? _new : () => _open(active),
          ),
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            const Expanded(child: Text('快速记录', style: _heading)),
            TextButton.icon(
              onPressed: () => openDrafts(context, store),
              icon: const Icon(Icons.drafts_outlined, size: 18),
              label: const Text('草稿箱'),
            ),
          ],
        ),
        Row(
          children: [
            if (LabPlatform.current != LabPlatform.harmony) ...[
              _shortcut(Icons.camera_alt_outlined, '拍照', 'photo', _Tone.green),
              _shortcut(Icons.mic_none_outlined, '语音', 'audio', _Tone.blue),
            ],
            _shortcut(Icons.edit_outlined, '随记', 'note', _Tone.amber),
            _shortcut(Icons.dashboard_outlined, '模板', 'templates', _Tone.lilac),
          ],
        ),
        const SizedBox(height: 9),
        InstrumentInboxButton(store: store, onNew: _new),
        Row(
          children: [
            const Expanded(child: Text('最近实验', style: _heading)),
            TextButton(
              onPressed: () => setState(() {
                _tab = 1;
                _filter = RecordFilter.all;
                _query = '';
              }),
              child: Row(
                children: [
                  Text('全部', style: _sub(context)),
                  Icon(Icons.chevron_right, size: 17, color: _muted(context)),
                ],
              ),
            ),
          ],
        ),
        Material(
          color: _paper(context),
          borderRadius: _radius,
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              if (recent.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(22),
                  child: Text(
                    active == null ? '新建第一项实验，开始本地记录' : '其他实验会显示在这里',
                    textAlign: TextAlign.center,
                    style: _sub(context),
                  ),
                ),
              for (final r in recent) ...[
                if (r != recent.first) const Divider(height: 1, indent: 68),
                _recordRow(r),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _shortcut(IconData icon, String label, String kind, _Tone tone) =>
      Expanded(
        child: InkWell(
          borderRadius: _radius,
          onTap: () => _quick(kind),
          child: Column(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: tone.bg(context),
                  borderRadius: _radius,
                ),
                child: Icon(icon, color: tone.fg(context)),
              ),
              const SizedBox(height: 6),
              Text(label, style: const TextStyle(fontSize: 13)),
            ],
          ),
        ),
      );

  Widget _recordRow(LabRecord r, {bool dateGrouped = false}) {
    final photo = r.steps.expand((e) => e.files).where(_isPhoto).firstOrNull;
    final icon = ColoredBox(
      color: _Tone.blue.bg(context),
      child: Icon(Icons.science_outlined, color: _Tone.blue.fg(context)),
    );
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
      horizontalTitleGap: 11,
      onTap: () => _open(r),
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: SizedBox.square(
          dimension: 44,
          child: photo == null
              ? icon
              : Image.file(
                  File(store.mediaPath(photo)),
                  fit: BoxFit.cover,
                  cacheWidth: 160,
                  errorBuilder: (_, _, _) => icon,
                ),
        ),
      ),
      title: Text(
        r.title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            [
              r.sampleLabel,
              if (r.batch.isNotEmpty) r.batch,
              dateGrouped
                  ? _time(r.created.toLocal())
                  : _date(r.created.toLocal()),
              r.done ? '已完成' : '进行中',
            ].where((s) => s.isNotEmpty).join(' · '),
            style: _sub(context),
          ),
          if (dateGrouped)
            Text(
              r.project.isEmpty ? '未分类' : r.project,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _sub(context),
            ),
        ],
      ),
      trailing: PopupMenuButton<String>(
        key: ValueKey(r.id),
        tooltip: '实验操作：${r.title}',
        icon: const Icon(Icons.more_vert),
        onSelected: (key) {
          if (key == 'copy') {
            _new(r);
          } else if (key == 'delete') {
            _delete(r);
          } else {
            _open(r);
          }
        },
        itemBuilder: (_) => [
          const PopupMenuItem(value: 'open', child: Text('打开实验')),
          const PopupMenuItem(value: 'copy', child: Text('新建相似实验')),
          _deleteItem(context, '删除实验'),
        ],
      ),
    );
  }

  Widget _experimentList(List<LabRecord> records, String match) {
    final byProject = store.byProject;
    final groups = groupExperiments(records, byProject: byProject);
    // Keep rows lazy even when one project contains many photos.
    final rows = <(ExperimentGroup, LabRecord?)>[
      for (final group in groups) ...[
        (group, null),
        if (!byProject || !_foldedProjects.contains(group.title))
          for (final record in group.records) (group, record),
      ],
    ];
    return ListView.builder(
      key: ValueKey((byProject, match)),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
      itemCount: rows.length,
      itemBuilder: (_, index) {
        final (group, record) = rows[index];
        if (record == null) return _groupHeading(group, byProject);
        return Padding(
          key: ValueKey(record.id),
          padding: const EdgeInsets.only(bottom: 8),
          child: Material(
            borderRadius: _radius,
            color: _paper(context),
            clipBehavior: Clip.antiAlias,
            child: _recordRow(record, dateGrouped: !byProject),
          ),
        );
      },
    );
  }

  Widget _groupHeading(ExperimentGroup group, bool byProject) {
    final folded = _foldedProjects.contains(group.title);
    return Semantics(
      header: true,
      expanded: byProject ? !folded : null,
      child: InkWell(
        borderRadius: _radius,
        onTap: byProject
            ? () => setState(() {
                if (folded) {
                  _foldedProjects.remove(group.title);
                } else {
                  _foldedProjects.add(group.title);
                }
              })
            : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              Icon(
                byProject
                    ? Icons.folder_outlined
                    : Icons.calendar_today_outlined,
                size: 19,
                color: _Tone.green.fg(context),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  group.title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 15,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text('${group.records.length} 项实验', style: _sub(context)),
              if (byProject)
                Icon(folded ? Icons.expand_more : Icons.expand_less, size: 21),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sampleHistory(String id) {
    final profile = SampleProfile.list(
      store,
      RecordSearch(''),
    ).where((p) => p.sample.id == id).firstOrNull;
    if (profile == null) {
      return Center(
        child: TextButton(onPressed: _back, child: const Text('该样品已移除，返回样品库')),
      );
    }
    return ListView.builder(
      key: PageStorageKey('history-' + id),
      padding: _horizontal,
      itemCount: profile.records.length + 1,
      itemBuilder: (context, i) {
        if (i == 0)
          return Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  profile.sample.label,
                  style: _heading.copyWith(fontSize: 22),
                ),
                const SizedBox(height: 6),
                Text(profile.details, style: _sub(context)),
                const SizedBox(height: 6),
                Text(
                  profile.records.length.toString() + ' 项实验 · 点实验名称查看完整记录',
                  style: _sub(context),
                ),
              ],
            ),
          );
        final r = profile.records[i - 1];
        return SampleExperiment(
          key: ValueKey((r.id, id)),
          record: r,
          sampleId: id,
          onOpen: () => _open(r),
        );
      },
    );
  }

  Widget _library(bool samples) {
    if (samples && _sampleId != null) return _sampleHistory(_sampleId!);
    final match = _query.trim().toLowerCase();
    final search = RecordSearch(match);
    final records = samples
        ? const <LabRecord>[]
        : store.records
              .where((r) => _filter.accepts(r) && search.matches(r))
              .toList();
    final profiles = samples
        ? SampleProfile.list(store, search)
        : const <SampleProfile>[];
    return Column(
      children: [
        Padding(
          padding: _horizontal.add(const EdgeInsets.only(bottom: 14)),
          child: TextField(
            key: ValueKey(_tab),
            onChanged: (v) => setState(() {
              _query = v;
              if (!samples) _foldedProjects.clear();
            }),
            decoration: InputDecoration(
              filled: true,
              fillColor: _paper(context),
              hintText: samples ? '搜索样品、批次或项目' : '搜索实验、样品、参数或随记',
              suffixIcon: samples
                  ? null
                  : FilterMenu(
                      value: _filter,
                      changed: (f) => setState(() {
                        _filter = f;
                        _foldedProjects.clear();
                      }),
                    ),
              prefixIcon: const Icon(Icons.search),
              border: const OutlineInputBorder(
                borderRadius: _radius,
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ),
        if (!samples && _filter != RecordFilter.all)
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: _horizontal,
              child: InputChip(
                label: Text(_filter.label),
                onDeleted: () => setState(() => _filter = RecordFilter.all),
              ),
            ),
          ),
        if (!samples)
          Padding(
            padding: _horizontal,
            child: ExperimentViewToggle(store: store),
          ),
        Expanded(
          child: (samples ? profiles.isEmpty : records.isEmpty)
              ? Center(
                  child: Text(
                    store.records.isEmpty
                        ? '暂无实验，请点击右上角新建'
                        : samples
                        ? '没有找到匹配的样品'
                        : '没有找到匹配的实验',
                  ),
                )
              : !samples
              ? _experimentList(records, match)
              : ListView.separated(
                  key: PageStorageKey('library-$_tab-$match'),
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
                  itemCount: profiles.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 9),
                  itemBuilder: (_, i) {
                    final profile = profiles[i];
                    return Material(
                      key: ValueKey(profile.sample.id),
                      borderRadius: _radius,
                      color: _paper(context),
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 5,
                        ),
                        onTap: () => _openSample(profile.sample.id),
                        title: Wrap(
                          spacing: 10,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              profile.sample.label,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              profile.records.length.toString() + ' 项实验',
                              style: _sub(context),
                            ),
                          ],
                        ),
                        subtitle: Text(
                          profile.details + '\n' + profile.latest,
                          style: _sub(context),
                        ),
                        leading: const Icon(Icons.layers_outlined),
                        trailing: const Icon(Icons.chevron_right, size: 18),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _timeline(LabRecord r) => ListView.builder(
    controller: _scroll,
    key: ValueKey(r.id),
    padding: const EdgeInsets.fromLTRB(17, 10, 17, 16),
    itemCount: r.steps.length + 2,
    itemBuilder: (context, i) {
      if (i == 0) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    r.title,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 22,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                _Badge(r.done ? '已完成' : '进行中'),
              ],
            ),
            const SizedBox(height: 9),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 7,
              runSpacing: 5,
              children: [
                Icon(Icons.layers_outlined, size: 16, color: _muted(context)),
                if (r.participants.isEmpty) Text('未填样品', style: _sub(context)),
                for (final sample in r.participants)
                  Tooltip(
                    message: '查看样品履历：' + sample.label,
                    child: InkWell(
                      onTap: () => _openSample(sample.id),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: 6,
                          horizontal: 2,
                        ),
                        child: Text(
                          sample.label,
                          style: _sub(
                            context,
                          ).copyWith(color: _Tone.green.fg(context)),
                        ),
                      ),
                    ),
                  ),
                Icon(
                  Icons.calendar_today_outlined,
                  size: 14,
                  color: _muted(context),
                ),
                Text(
                  _date(r.created.toLocal()) + ' ' + _time(r.created.toLocal()),
                  style: _sub(context),
                ),
                if (r.batch.isNotEmpty)
                  Text('批次 ' + r.batch, style: _sub(context)),
                if (r.project.isNotEmpty && r.project != '未分类')
                  Text(r.project, style: _sub(context)),
                if (r.material.isNotEmpty)
                  Text(r.material, style: _sub(context)),
                Text('·  ${r.steps.length} 个步骤', style: _sub(context)),
              ],
            ),
            ExperimentSummary(r),
            const SizedBox(height: 17),
            if (r.steps.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 32),
                child: Text('暂无步骤', textAlign: TextAlign.center),
              ),
          ],
        );
      }
      if (i > r.steps.length) {
        return TextButton.icon(
          onPressed: () => showSync(context, store),
          icon: Icon(Icons.save_outlined, color: _muted(context), size: 16),
          label: Text('已存本机 · ${store.syncDisplay}', style: _sub(context)),
        );
      }
      final step = r.steps[i - 1];
      return _TimelineEntry(
        key: ValueKey(step.id),
        store: store,
        record: r,
        step: step,
        last: i == r.steps.length,
      );
    },
  );

  Widget _dock(LabRecord r) {
    final timerLabel = _timers.label(store, r.id);
    Widget item(IconData icon, String label, String kind) => Expanded(
      flex: 2,
      child: InkWell(
        borderRadius: _radius,
        onTap: () => _quick(kind),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 50),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 22),
              const SizedBox(height: 3),
              Text(label, style: const TextStyle(fontSize: 12)),
            ],
          ),
        ),
      ),
    );
    return Material(
      color: _paper(context),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.symmetric(vertical: 9, horizontal: 12),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Row(
              children: [
                if (!r.done) ...[
                  if (LabPlatform.current != LabPlatform.harmony) ...[
                    item(Icons.camera_alt_outlined, '拍照', 'photo'),
                    item(Icons.mic_none_outlined, '语音', 'audio'),
                  ],
                  item(Icons.straighten_outlined, '实测', 'measurement'),
                ],
                if (!r.done || timerLabel != '计时') ...[
                  item(Icons.timer_outlined, timerLabel, 'timer'),
                  const SizedBox(width: 6),
                ],
                Expanded(
                  flex: 5,
                  child: FilledButton.icon(
                    icon: Icon(r.done ? Icons.refresh : Icons.add),
                    label: Text(r.done ? '继续实验' : '记一步'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 48),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      shape: const RoundedRectangleBorder(
                        borderRadius: _radius,
                      ),
                      backgroundColor: _teal,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: r.done ? _toggle : () => _quick('note'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.label, {this.icon, this.tone = _Tone.green});
  final String label;
  final IconData? icon;
  final _Tone tone;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: tone.bg(context),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, color: tone.fg(context), size: 15),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: tone.fg(context),
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _Cover extends StatelessWidget {
  const _Cover({required this.record, required this.onTap});
  final LabRecord? record;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final r = record;
    final active = r != null && !r.done;
    final info = r == null
        ? '照片、语音和工艺参数'
        : [r.sampleLabel, r.project].where((s) => s.isNotEmpty).join(' · ');
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: const BoxDecoration(
        borderRadius: BorderRadius.all(Radius.circular(18)),
        gradient: LinearGradient(
          begin: Alignment(-1, -.6),
          end: Alignment(1, .6),
          colors: [Color(0xff075047), Color(0xff086356), Color(0xff188c84)],
          stops: [0, .58, 1],
        ),
      ),
      child: Stack(
        children: [
          const Positioned.fill(
            child: FractionallySizedBox(
              widthFactor: .6,
              heightFactor: 1.15,
              alignment: Alignment(1.6, .5),
              child: WaferArt(),
            ),
          ),
          FractionallySizedBox(
            widthFactor: .62,
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(17, 17, 4, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DefaultTextStyle.merge(
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xffd8f9ed),
                    ),
                    child: Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        const Icon(
                          Icons.circle,
                          size: 8,
                          color: Color(0xff85efc3),
                        ),
                        Text(
                          r == null
                              ? '本地实验记录本'
                              : active
                              ? '进行中'
                              : '已完成',
                        ),
                        if (active)
                          StreamBuilder<int>(
                            stream: Stream.periodic(
                              const Duration(seconds: 1),
                              (i) => i,
                            ),
                            builder: (_, _) {
                              final age = DateTime.now().difference(r.created);
                              return Text(
                                age.isNegative
                                    ? _date(r.created.toLocal())
                                    : _elapsed(age),
                              );
                            },
                          )
                        else if (r != null)
                          Text(_date(r.created.toLocal())),
                      ],
                    ),
                  ),
                  const SizedBox(height: 11),
                  Text(
                    r?.title ?? '第一项实验',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 20,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    info,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xffdbf5ef),
                    ),
                  ),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      foregroundColor: const Color(0xff075749),
                      backgroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 13),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(11),
                      ),
                    ),
                    onPressed: onTap,
                    iconAlignment: IconAlignment.end,
                    icon: const Icon(Icons.arrow_forward, size: 17),
                    label: Text(
                      r == null
                          ? '开始记录'
                          : active
                          ? '继续记录'
                          : '查看记录',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TimelineEntry extends StatefulWidget {
  const _TimelineEntry({
    super.key,
    required this.store,
    required this.record,
    required this.step,
    required this.last,
  });
  final LabStore store;
  final LabRecord record;
  final LabStep step;
  final bool last;

  @override
  State<_TimelineEntry> createState() => _TimelineEntryState();
}

class _TimelineEntryState extends State<_TimelineEntry> {
  bool _folded = false;

  @override
  Widget build(BuildContext context) {
    final step = widget.step;
    final (icon, tone) = switch (step.kind) {
      'photo' => (Icons.camera_alt_outlined, _Tone.green),
      'audio' => (Icons.mic_none, _Tone.blue),
      'timer' => (Icons.timer_outlined, _Tone.amber),
      'instrument' => (Icons.folder_outlined, _Tone.blue),
      'coat' => (Icons.layers_outlined, _Tone.lilac),
      'expose' => (Icons.light_mode_outlined, _Tone.amber),
      'measure' || 'measurement' => (Icons.straighten, _Tone.blue),
      _ => (Icons.edit_note, _Tone.green),
    };
    final time = step.time.toLocal();
    final sameDay = DateUtils.isSameDay(widget.record.created.toLocal(), time);
    return Stack(
      children: [
        if (!widget.last)
          Positioned(
            top: 34,
            left: 14,
            bottom: 0,
            child: Container(
              width: 1,
              color: _Tone.green.fg(context).withValues(alpha: .28),
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(top: 9),
          child: CircleAvatar(
            radius: 15,
            backgroundColor: tone.bg(context),
            child: Icon(icon, size: 17, color: tone.fg(context)),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 39, bottom: 11),
          child: Material(
            borderRadius: _radius,
            color: _paper(context),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        onTap: () => setState(() => _folded = !_folded),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 48),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(12, 8, 0, 8),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Wrap(
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    spacing: 9,
                                    children: [
                                      Text(
                                        step.title,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                          fontSize: 15,
                                        ),
                                      ),
                                      Text(
                                        sameDay
                                            ? _time(time)
                                            : '${_date(time)} ${_time(time)}',
                                        style: _sub(context),
                                      ),
                                    ],
                                  ),
                                ),
                                Icon(
                                  _folded
                                      ? Icons.expand_more
                                      : Icons.expand_less,
                                  size: 19,
                                  color: _muted(context),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    PopupMenuButton<String>(
                      tooltip: '记录操作：${step.title}',
                      icon: Icon(Icons.more_vert, color: _muted(context)),
                      onSelected: (key) {
                        if (widget.store.current?.id != widget.record.id)
                          return;
                        if (key == 'delete') {
                          deleteStep(
                            context,
                            widget.store,
                            widget.record,
                            step,
                          );
                        } else if (key == 'instrument') {
                          editInstrument(
                            context,
                            widget.store,
                            widget.record,
                            related: step,
                          );
                        } else if (step.instrument != null) {
                          editInstrument(
                            context,
                            widget.store,
                            widget.record,
                            step: step,
                          );
                        } else {
                          editStep(context, widget.store, step: step);
                        }
                      },
                      itemBuilder: (_) => [
                        if (step.instrument != null)
                          PopupMenuItem(
                            value: 'edit',
                            child: Text(
                              step.instrument!.registered ? '查看文件清单' : '更正登记',
                            ),
                          )
                        else ...[
                          const PopupMenuItem(
                            value: 'edit',
                            child: Text('编辑记录'),
                          ),
                          const PopupMenuItem(
                            value: 'instrument',
                            child: Text('登记仪器数据'),
                          ),
                        ],
                        _deleteItem(context, '删除记录'),
                      ],
                    ),
                  ],
                ),
                if (!_folded)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 13),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (step.instrument != null)
                          InstrumentSummary(widget.store, widget.record, step)
                        else
                          StepScopeButton(widget.store, widget.record, step),
                        if (step.reading case final reading?)
                          ReadingSummary(reading)
                        else if (step.fields.isNotEmpty &&
                            step.instrument == null)
                          _parameters(),
                        if (step.note.isNotEmpty) ...[
                          if (step.fields.isNotEmpty) const SizedBox(height: 8),
                          Text(
                            step.note,
                            style: TextStyle(
                              fontSize: 14,
                              height: 1.55,
                              color: _muted(context),
                            ),
                          ),
                        ],
                        if (step.files.isNotEmpty) ...[
                          if (step.fields.isNotEmpty || step.note.isNotEmpty)
                            const SizedBox(height: 10),
                          _attachments(),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _parameters() => Container(
    padding: const EdgeInsets.symmetric(vertical: 9),
    decoration: BoxDecoration(
      color: _base(context),
      borderRadius: BorderRadius.circular(9),
    ),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final fields = widget.step.fields;
        final count = fields.length.clamp(1, 3);
        final n =
            (constraints.maxWidth / MediaQuery.textScalerOf(context).scale(76))
                .floor()
                .clamp(1, count);
        return Wrap(
          runSpacing: 9,
          alignment: WrapAlignment.center,
          children: [
            for (final entry in fields.entries)
              SizedBox(
                width: constraints.maxWidth / n,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Column(
                    children: [
                      Text(
                        entry.key,
                        textAlign: TextAlign.center,
                        style: _sub(context),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        entry.value,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    ),
  );

  Widget _attachments() {
    final photos = widget.step.files.where(_isPhoto);
    final others = widget.step.files.where((file) => !_isPhoto(file));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (photos.isNotEmpty)
          LayoutBuilder(
            builder: (_, limits) {
              final width = photos.length == 1
                  ? limits.maxWidth
                  : (limits.maxWidth - 8) / 2;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final name in photos)
                    Semantics(
                      button: true,
                      label: '查看照片 $name',
                      child: InkWell(
                        onTap: () => previewFile(
                          context,
                          widget.store,
                          name,
                          record: widget.record,
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(9),
                          child: SizedBox(
                            width: width,
                            height: width / 1.65,
                            child: Image.file(
                              File(widget.store.mediaPath(name)),
                              cacheWidth: 640,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => const Center(
                                child: Icon(Icons.broken_image_outlined),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        for (final name in others)
          OutlinedButton.icon(
            onPressed: () =>
                previewFile(context, widget.store, name, record: widget.record),
            icon: Icon(
              widget.step.kind == 'audio'
                  ? Icons.play_circle_outline
                  : Icons.attachment,
            ),
            label: Text(
              widget.step.kind == 'audio' ? '播放录音' : name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
    );
  }
}
