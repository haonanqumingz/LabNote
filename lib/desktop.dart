import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'quick_search.dart';

import 'actions.dart';
import 'backup_page.dart';
import 'desktop_sample_library.dart';
import 'desktop_samples.dart';
import 'notebook_home.dart';
import 'flow.dart';
import 'management_menu.dart';
import 'flow_detail.dart';
import 'flow_projects.dart';
import 'help.dart';
import 'history.dart';
import 'instrument_desktop.dart';
import 'instrument_mobile.dart' show editInstrument;
import 'experiment_groups.dart';
import 'mobile_wafer.dart';
import 'model.dart';
import 'record_search.dart';
import 'report.dart';
import 'sample_lineage.dart';
import 'update_dialog.dart';

enum _Page {
  home,
  directory,
  record,
  experiments,
  samples,
  projects,
  comparison,
  templates,
  settings,
}

enum _Tab { steps, attachments, files }

String _date(DateTime value) {
  final d = value.toLocal();
  return '${d.year} 年 ${d.month} 月 ${d.day} 日';
}

String _clock(DateTime value) {
  final d = value.toLocal();
  return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

const _green = Color(0xff007964);
const _corners = BorderRadius.all(Radius.circular(9));
const _projectColors = [Color(0xff219980), Color(0xff8773ca), Color(0xffdc9637)];

/// The desktop shell shares the selected experiment and editor with Android.
class DesktopShell extends StatefulWidget {
  const DesktopShell({super.key, required this.store, this.guideOnLaunch = false});
  final LabStore store;
  final bool guideOnLaunch;

  @override
  State<DesktopShell> createState() => _DesktopShellState();
}

class _DesktopShellState extends State<DesktopShell> {
  final _scaffold = GlobalKey<ScaffoldState>();
  final _collapsed = <(bool, String)>{};
  _Page _page = _Page.home;
  _Tab _tab = _Tab.steps;
  String? _project;
  String? _sample;
  // The inspector can preview a sample even when the timeline shows all steps.
  String? _focusedId;
  String? _cardId;

  void _showSample(String? id) {
    setState(() {
      _cardId = id;
      _focusedId = id;
      if (_tab == _Tab.files) _tab = _Tab.steps;
    });
  }

  LabSample? _focused(LabRecord r) =>
      r.participants.where((p) => p.id == _focusedId).firstOrNull ?? r.participants.firstOrNull;
  String _query = '';
  String _libraryQuery = '';

  void _library() => _go(_Page.samples, project: _project ?? store.current?.project);

  void _expand(String? id) {
    setState(() {
      _sample = id;
      _query = '';
      _filter = RecordFilter.all;
      _collapsed.clear();
    });
  }

  RecordFilter _filter = RecordFilter.all;
  bool _json = false;
  String? _lastOpenId;

  LabStore get store => widget.store;
  bool get _dark => Theme.of(context).brightness == Brightness.dark;
  Color get _ink => _dark ? const Color(0xffeef6f5) : const Color(0xff152d31);
  Color get _muted => _dark ? const Color(0xffaac1c3) : const Color(0xff52686d);
  Color get _paper => _dark ? const Color(0xff192322) : Colors.white;
  Color get _base => _dark ? const Color(0xff111b1b) : const Color(0xfff4f7f7);
  Color get _rail => _dark ? const Color(0xff141e1e) : const Color(0xfff1f6f5);
  Color get _side => _dark ? const Color(0xff151f1f) : const Color(0xfff8faf9);
  Color get _line => _dark ? const Color(0xff334442) : const Color(0xffdfe8e7);
  Color get _accent => _dark ? const Color(0xff69dfc1) : const Color(0xff006e5b);
  Color get _tint => _dark ? const Color(0xff164437) : const Color(0xffdef4ec);
  TextStyle get _small => TextStyle(color: _muted, fontSize: 12);
  TextStyle get _heading => TextStyle(color: _ink, fontSize: 16, fontWeight: FontWeight.w600);

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_shortcut);
    _lastOpenId = store.current?.id;
    if (widget.guideOnLaunch) {
      offerIntroduction(context, store, desktop: true, onNew: () => _projects(create: true));
    }
  }

  bool _searching = false;
  Future<void> _search() async {
    if (_searching) return;
    _searching = true;
    try {
      await quickSearch(context, store);
    } finally {
      _searching = false;
    }
  }

  bool _shortcut(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.keyK ||
        !HardwareKeyboard.instance.isControlPressed) return false;
    _search();
    return true;
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_shortcut);
    super.dispose();
  }

  @override
  void didUpdateWidget(DesktopShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    final current = store.current;
    final selected = current?.id;
    if (_lastOpenId != selected || current?.participants.any((p) => p.id == _focusedId) != true) {
      _focusedId = null;
      _cardId = null;
    }
    if ((current?.participants.length ?? 0) < 2) _cardId = null;
    if (_sample != null &&
        !store.records.any(
          (r) =>
              (_project == null || r.project == _project) &&
              r.participants.any((p) => p.id == _sample),
        )) {
      _sample = null;
    }
    // A sync may remove the open experiment and select a different one.
    // Require a fresh choice before editing or adding steps to that fallback.
    if (_lastOpenId != null &&
        _lastOpenId != selected &&
        !store.records.any((r) => r.id == _lastOpenId)) {
      _lastOpenId = null;
      if (_page == _Page.record) {
        _page = selected == null ? _Page.record : _Page.experiments;
        _tab = _Tab.steps;
        _json = false;
      }
    }
    if (_page == _Page.record) _lastOpenId = selected;
  }

  void _go(
    _Page page, {
    _Tab tab = _Tab.steps,
    String? project,
    String? sample,
    bool json = false,
    bool fromHistory = false,
  }) {
    _scaffold.currentState?.closeDrawer();
    setState(() {
      if (page != _Page.record || _page != page || _lastOpenId != store.current?.id) {
        _focusedId = fromHistory ? _sample : null;
        // Global sample history opens the original, including pending attributions.
        _cardId = _project != null && (store.current?.participants.length ?? 0) > 1
            ? _focusedId
            : null;
      }
      _page = page;
      if (page == _Page.record) _lastOpenId = store.current?.id;
      _tab = tab;
      _project = project;
      _sample = sample;
      _libraryQuery = '';
      _query = '';
      _filter = RecordFilter.all;
      _collapsed.clear();
      _json = json;
    });
  }

  Future<void> _new([LabRecord? copyFrom]) async {
    _scaffold.currentState?.closeDrawer();
    final created = await editExperiment(context, store, copyFrom: copyFrom);
    if (mounted && created) _go(_Page.record);
  }

  Future<void> _projects({String? project, bool create = false}) async {
    _scaffold.currentState?.closeDrawer();
    if (create) {
      project = await createProject(context, store);
      if (!mounted || project == null) return;
    }
    _go(_Page.projects, project: project ?? store.current?.project);
  }

  void _openRecord(LabRecord r) {
    store.select(r.id);
    if (store.current?.id == r.id) _go(_Page.record);
  }

  Widget _mainPage() {
    if (_page == _Page.home || _page == _Page.directory)
      return NotebookHome(
        key: ValueKey(_page),
        projectsOnly: _page == _Page.directory,
        store: store,
        create: () => _projects(create: true),
        openProject: (name) => _projects(project: name),
        openRecord: _openRecord,
      );
    if (_page == _Page.settings)
      return NotebookSettings(
        store: store,
        desktop: true,
        openLegacy: () => _go(_Page.experiments),
        openInstrumentArchive: () => openInstrumentDesktop(context, store),
        openLocalArchive: store.current == null ? null : () => _go(_Page.record, tab: _Tab.files),
      );
    return FlowProjects(
      key: ValueKey((_page, _project)),
      store: store,
      initialProject: _project,
      embedded: true,
      onOpenBook: _openRecord,
      onProjectChanged: (project) => setState(() => _project = project),
      view: switch (_page) {
        _Page.comparison => ProjectView.comparison,
        _Page.templates => ProjectView.templates,
        _ => ProjectView.project,
      },
    );
  }

  Future<void> _add() async {
    final saved = await editStep(context, store, sampleId: _cardId);
    if (mounted && saved) _go(_Page.record);
  }

  Future<void> _addForSample(SampleProfile profile) async {
    final choices = profile.records;
    final sample = profile.sample;
    final target = choices.length == 1
        ? choices.single
        : await showDialog<LabRecord>(
            context: context,
            builder: (dialog) => SimpleDialog(
              title: Text('为 ${sample.label} 选择实验'),
              children: [
                for (final r in choices)
                  ListTile(
                    title: Text(r.title),
                    subtitle: Text([r.project, _date(r.created), _clock(r.created)].join(' · ')),
                    onTap: () => Navigator.pop(dialog, r),
                  ),
              ],
            ),
          );
    if (!mounted || target == null || _sample != sample.id) return;
    if (!store.records.any((r) => r.id == target.id && r.revision == target.revision)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('实验已变化，请重新选择。')));
      return;
    }
    final saved = await editStep(context, store, target: target, sampleId: sample.id);
    if (!mounted || !saved || _sample != sample.id) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('已保存到「${target.title}」')));
  }

  void _sync() {
    _scaffold.currentState?.closeDrawer();
    showSync(context, store);
  }

  void _trash() {
    _scaffold.currentState?.closeDrawer();
    openTrash(context, store);
  }

  void _backups() {
    _scaffold.currentState?.closeDrawer();
    openBackups(context, store);
  }

  Widget _deleteButton(LabRecord record, [LabStep? step]) {
    return IconButton(
      tooltip: step == null ? '删除实验' : '删除记录',
      visualDensity: VisualDensity.compact,
      color: _muted,
      hoverColor: Theme.of(context).colorScheme.errorContainer,
      icon: const Icon(Icons.delete_outline_rounded, size: 18),
      onPressed: () {
        if (step == null) {
          deleteExperiment(context, store, record);
        } else {
          deleteStep(context, store, record, step);
        }
      },
    );
  }

  Future<void> _openArchive(LabRecord record) async {
    final path = store.archivePath(record);
    try {
      if (!await Directory(path).exists()) {
        throw const FileSystemException('归档目录尚未生成');
      }
      // Explorer delegates folder navigation to an existing shell and may
      // return a nonzero status after successfully opening a directory.
      await Process.start('explorer.exe', [path], mode: ProcessStartMode.detached);
    } on IOException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('无法打开归档　$error')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final record = store.current;
    return LayoutBuilder(
      builder: (context, size) {
        final width = size.maxWidth;
        final drawer = width < 680;
        final main = const {
          _Page.home,
          _Page.directory,
          _Page.projects,
          _Page.comparison,
          _Page.templates,
          _Page.settings,
        }.contains(_page);
        final compact = width < 920;
        final inspector = _page == _Page.record && width >= 800;
        return Scaffold(
          key: _scaffold,
          backgroundColor: _paper,
          drawer: drawer ? Drawer(width: 240, child: _navigation(false)) : null,
          body: DefaultTextStyle(
            style: Theme.of(context).textTheme.bodyMedium!.copyWith(color: _ink),
            child: Column(
              children: [
                Container(
                  height: 46,
                  padding: const EdgeInsets.symmetric(horizontal: 17),
                  decoration: BoxDecoration(
                    color: _rail,
                    border: Border(bottom: BorderSide(color: _line)),
                  ),
                  child: Row(
                    children: [
                      const DecoratedBox(
                        decoration: BoxDecoration(color: _green, borderRadius: _corners),
                        child: Padding(
                          padding: EdgeInsets.all(4),
                          child: Icon(Icons.science_outlined, size: 20, color: Colors.white),
                        ),
                      ),
                      const SizedBox(width: 9),
                      if (width < 450)
                        const Expanded(
                          child: FittedBox(
                            alignment: Alignment.centerLeft,
                            fit: BoxFit.scaleDown,
                            child: Text(
                              'LabNote',
                              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18),
                            ),
                          ),
                        )
                      else ...[
                        const Text(
                          'LabNote',
                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18),
                        ),
                        SizedBox(height: 16, child: VerticalDivider(width: 25, color: _line)),
                        Expanded(
                          child: Text('实验记录本', style: _small, overflow: TextOverflow.ellipsis),
                        ),
                      ],
                      if (!compact)
                        TextButton.icon(
                          onPressed: _search,
                          icon: const Icon(Icons.search, size: 18),
                          label: const Text('搜索  Ctrl+K'),
                        ),
                      if (!drawer)
                        TextButton.icon(
                          onPressed: () => checkForUpdates(context),
                          icon: const Icon(Icons.system_update_alt, size: 18),
                          label: const Text('检查更新'),
                        ),
                      if (drawer)
                        IconButton(
                          tooltip: '检查更新',
                          onPressed: () => checkForUpdates(context),
                          icon: const Icon(Icons.system_update_alt),
                        ),
                      if (drawer)
                        IconButton(
                          tooltip: '使用手册',
                          onPressed: () => openManual(context, desktop: true),
                          icon: const Icon(Icons.help_outline),
                        )
                      else
                        TextButton.icon(
                          onPressed: () => openManual(context, desktop: true),
                          icon: const Icon(Icons.help_outline, size: 18),
                          label: const Text('使用手册'),
                        ),
                      if (drawer)
                        IconButton(
                          tooltip: '新建项目',
                          onPressed: () => _projects(create: true),
                          icon: const Icon(Icons.add),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: Row(
                    children: [
                      if (!drawer)
                        SizedBox(
                          width: compact
                              ? 66
                              : width > 1250
                              ? 217
                              : 181,
                          child: _navigation(compact),
                        ),
                      Expanded(
                        child: Column(
                          children: [
                            if (!main)
                              _toolbar(record, drawer)
                            else if (drawer)
                              Align(
                                alignment: Alignment.centerLeft,
                                child: IconButton(
                                  tooltip: '导航菜单',
                                  onPressed: () => _scaffold.currentState?.openDrawer(),
                                  icon: const Icon(Icons.menu),
                                ),
                              ),
                            Expanded(
                              child: main
                                  ? _mainPage()
                                  : Row(
                                      children: [
                                        Expanded(
                                          child: _page != _Page.record
                                              ? _collection()
                                              : record == null
                                              ? _empty()
                                              : _document(record),
                                        ),
                                        if (inspector && record != null)
                                          SizedBox(
                                            width: width > 1250 ? 260 : 219,
                                            child: _inspector(record),
                                          ),
                                      ],
                                    ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  height: 34,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: _side,
                    border: Border(top: BorderSide(color: _line)),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: _link(
                            Icons.sync_outlined,
                            store.syncDisplay,
                            _sync,
                            color: _accent,
                          ),
                        ),
                      ),
                      if (store.archiveError != null)
                        _link(
                          Icons.warning_amber_rounded,
                          '归档异常',
                          () => _go(_Page.record, tab: _Tab.files),
                          color: Theme.of(context).colorScheme.error,
                        )
                      else if (store.backupError)
                        _link(
                          Icons.warning_amber_rounded,
                          '备份失败',
                          _backups,
                          color: Theme.of(context).colorScheme.error,
                        )
                      else if (width > 520) ...[
                        Icon(Icons.storage_rounded, size: 15, color: _muted),
                        const SizedBox(width: 6),
                        Text('本地存储  ·  v$labNoteVersion', style: _small),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _link(IconData icon, String text, VoidCallback onTap, {Color? color}) {
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        borderRadius: _corners,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: color ?? _accent),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  text,
                  style: _small.copyWith(color: color ?? _ink),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _navigation(bool compact) {
    final projects = store.activeProjects.toList();
    final projectColors = {
      for (final r in store.records)
        if (r.flow != null && r.flow!.color != 0) r.project: Color(r.flow!.color),
    };
    Widget item(String text, IconData icon, VoidCallback tap, bool selected, {Color? dot}) {
      final fg = selected ? _accent : _ink;
      return Padding(
        padding: const EdgeInsets.only(bottom: 3),
        child: Tooltip(
          message: text,
          child: Material(
            color: selected ? Color.alphaBlend(_accent.withValues(alpha: .12), _rail) : _rail,
            borderRadius: _corners,
            child: InkWell(
              onTap: tap,
              borderRadius: _corners,
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: dot != null && !compact ? 1 : 11, horizontal: 10),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icon, size: dot == null ? 18 : 13, color: dot ?? fg),
                    if (!compact) ...[
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          text,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: fg,
                            fontSize: 13,
                            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                          ),
                        ),
                      ),
                      if (dot != null)
                        SizedBox.square(
                          dimension: 36,
                          child: ProjectMenu(
                            FlowWorkspace(store, text),
                            changed: (name) {
                              if (!mounted || _project != text) return;
                              if (name == null) {
                                _go(_Page.home);
                              } else {
                                _projects(project: name);
                              }
                            },
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: _rail,
        border: Border(right: BorderSide(color: _line)),
      ),
      padding: EdgeInsets.fromLTRB(compact ? 8 : 12, 18, compact ? 8 : 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ListView(
              primary: false,
              children: [
                Tooltip(
                  message: '新建项目',
                  child: FilledButton(
                    onPressed: () => _projects(create: true),
                    style: FilledButton.styleFrom(
                      backgroundColor: _green,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: const RoundedRectangleBorder(borderRadius: _corners),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.add, size: 18),
                        if (!compact) ...[
                          const SizedBox(width: 6),
                          const Flexible(child: Text('新建项目')),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                item('首页', Icons.home_outlined, () => _go(_Page.home), _page == _Page.home),
                item(
                  '项目',
                  Icons.folder_outlined,
                  () => _go(_Page.directory),
                  _page == _Page.directory,
                ),
                item(
                  '样品库',
                  Icons.layers_outlined,
                  () => _projects(project: _project),
                  _page == _Page.projects,
                ),
                item(
                  'Flow 库',
                  Icons.dashboard_customize_outlined,
                  () => _go(_Page.templates, project: _project),
                  _page == _Page.templates,
                ),
                item(
                  '样品对比',
                  Icons.compare_arrows,
                  () => _go(_Page.comparison, project: _project),
                  _page == _Page.comparison,
                ),
                if (projects.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  if (compact)
                    Divider(color: _line)
                  else
                    Padding(
                      padding: const EdgeInsets.fromLTRB(11, 0, 0, 8),
                      child: Text('我的项目', style: _small),
                    ),
                  for (var i = 0; i < projects.length; i++)
                    item(
                      projects[i],
                      Icons.square_rounded,
                      () => _projects(project: projects[i]),
                      _project == projects[i] && _page == _Page.projects,
                      dot: projectColors[projects[i]] ?? _projectColors[i % _projectColors.length],
                    ),
                ],
              ],
            ),
          ),
          Divider(color: _line),
          item('设置', Icons.settings_outlined, () => _go(_Page.settings), _page == _Page.settings),
        ],
      ),
    );
  }

  String get _title => switch (_page) {
    _Page.home => '首页',
    _Page.directory => '项目',
    _Page.projects => '项目',
    _Page.templates => 'Flow 库',
    _Page.comparison => '样品对比',
    _Page.settings => '设置',
    _Page.record => store.current?.project ?? '实验记录',
    _Page.samples => '样品库',
    _Page.experiments =>
      (_project == '' ? '未分组' : _project) ??
          (_sample == null
              ? '旧版与待归属记录'
              : store.sampleCatalog.where((s) => s.id == _sample).firstOrNull?.label ?? '样品履历'),
  };

  Widget _toolbar(LabRecord? r, bool drawer) {
    final narrow = MediaQuery.sizeOf(context).width < 510;
    return Container(
      constraints: const BoxConstraints(minHeight: 57),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: _line)),
      ),
      padding: EdgeInsets.symmetric(horizontal: narrow ? 7 : 18, vertical: 7),
      child: Row(
        children: [
          if (drawer)
            IconButton(
              tooltip: '导航菜单',
              onPressed: () => _scaffold.currentState?.openDrawer(),
              icon: const Icon(Icons.menu, size: 20),
            ),
          if (!narrow) ...[
            TextButton(
              onPressed: () => _go(_Page.settings),
              style: TextButton.styleFrom(
                minimumSize: Size.zero,
                padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 3),
              ),
              child: Text('数据管理', style: _small),
            ),
            Icon(Icons.chevron_right, color: _muted, size: 17),
            const SizedBox(width: 5),
          ],
          Expanded(
            child: Text(
              _title,
              style: const TextStyle(fontSize: 13),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (_page == _Page.experiments && _sample == null)
            IconButton(
              tooltip: '按样品浏览',
              icon: const Icon(Icons.layers_outlined),
              onPressed: _library,
            ),
          if (r != null && _page == _Page.record) ...[
            if (narrow)
              IconButton(
                tooltip: '编辑实验',
                onPressed: () => editExperiment(context, store, record: r),
                icon: const Icon(Icons.edit_outlined, size: 18),
              )
            else
              OutlinedButton.icon(
                onPressed: () => editExperiment(context, store, record: r),
                style: OutlinedButton.styleFrom(
                  foregroundColor: _ink,
                  side: BorderSide(color: _line),
                  padding: const EdgeInsets.symmetric(horizontal: 13),
                  shape: const RoundedRectangleBorder(borderRadius: _corners),
                ),
                icon: const Icon(Icons.edit_square, size: 16),
                label: const Text('编辑'),
              ),
            const SizedBox(width: 8),
            MenuAnchor(
              menuChildren: [
                MenuItemButton(
                  onPressed: () => openReport(context, store, r),
                  leadingIcon: const Icon(Icons.description_outlined),
                  child: const Text('实验报告'),
                ),
                MenuItemButton(
                  onPressed: () => _openArchive(r),
                  leadingIcon: const Icon(Icons.folder_open_outlined),
                  child: const Text('打开导出目录'),
                ),
                MenuItemButton(
                  onPressed: () => _go(_Page.record, tab: _Tab.files),
                  child: const Text('预览 Markdown'),
                ),
                MenuItemButton(
                  onPressed: () => _go(_Page.record, tab: _Tab.files, json: true),
                  child: const Text('预览 JSON'),
                ),
              ],
              builder: (context, controller, child) => FilledButton(
                onPressed: () => controller.isOpen ? controller.close() : controller.open(),
                style: FilledButton.styleFrom(
                  backgroundColor: _green,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 11),
                  shape: const RoundedRectangleBorder(borderRadius: _corners),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!narrow) ...[
                      const Icon(Icons.download_rounded, size: 17),
                      const SizedBox(width: 6),
                    ],
                    Text(_cardId != null && !narrow ? '导出整个实验' : '导出'),
                    const Icon(Icons.expand_more, size: 16),
                  ],
                ),
              ),
            ),
            _deleteButton(r),
          ] else if (_page == _Page.samples && _sample != null)
            TextButton.icon(
              onPressed: () => _expand(null),
              icon: const Icon(Icons.arrow_back, size: 16),
              label: const Text('返回样品库'),
            )
          else if (r != null && needsArchive(r) && r.id == _lastOpenId)
            TextButton.icon(
              onPressed: () => _go(_Page.record),
              icon: const Icon(Icons.arrow_back, size: 16),
              label: const Text('返回实验'),
            ),
        ],
      ),
    );
  }

  Widget _empty() => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(22),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(width: 148, height: 112, child: WaferArt()),
          Text(store.trash.isEmpty ? '从第一个项目开始' : '暂无记录', style: _heading),
          const SizedBox(height: 8),
          Text('新建项目后添加样品，或同步手机里的记录。', style: _small, textAlign: TextAlign.center),
          const SizedBox(height: 20),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              if (store.trash.isNotEmpty)
                OutlinedButton.icon(
                  onPressed: _trash,
                  icon: const Icon(Icons.restore_from_trash_outlined),
                  label: const Text('查看回收站'),
                ),
              FilledButton.icon(
                onPressed: () => _projects(create: true),
                icon: const Icon(Icons.create_new_folder_outlined),
                label: const Text('创建第一个项目'),
              ),
              OutlinedButton.icon(
                onPressed: _sync,
                icon: const Icon(Icons.smartphone),
                label: const Text('设备同步'),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _collection() {
    final active = _page == _Page.experiments && _sample == null
        ? store.records.where(needsArchive).toList()
        : store.records;
    final search = RecordSearch(_query);
    final library = _page == _Page.samples;
    final profiles = library || _sample != null
        ? SampleProfile.list(store, RecordSearch(_libraryQuery), project: _project)
        : const <SampleProfile>[];
    final profile = profiles.where((p) => p.sample.id == _sample).firstOrNull;
    final filterEmpty =
        (_project != null && !active.any((r) => r.project == _project)) ||
        (_sample != null && profile == null);
    final inProject = _project == null ? active : active.where((r) => r.project == _project);
    final records = (profile?.records ?? inProject).where((r) {
      if (_sample != null && !r.participants.any((p) => p.id == _sample)) return false;
      return _filter.accepts(r, sampleId: _sample) && search.matches(r, identity: profile?.sample);
    });
    final byProject = store.byProject;
    final rows = <(ExperimentGroup, LabRecord?)>[
      if (!library || profile != null)
        for (final group in groupExperiments(records, byProject: byProject)) ...[
          (group, null),
          if (!_collapsed.contains((byProject, group.title)))
            for (final record in group.records) (group, record),
        ],
    ];
    final count = rows.length;
    final list = SliverList.builder(
      key: ValueKey(_sample),
      itemCount: count + 1,
      itemBuilder: (context, i) {
        if (i == 0) {
          final searchField = TextFormField(
            initialValue: _query,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search, size: 19),
              hintText: library ? '在该样品的记录中搜索' : '搜索实验、样品、参数或随记',
              suffixIcon: FilterMenu(
                value: _filter,
                changed: (f) => setState(() {
                  _filter = f;
                  _collapsed.clear();
                }),
              ),
              hintStyle: _small,
              filled: true,
              fillColor: _base,
              isDense: true,
              border: const OutlineInputBorder(borderRadius: _corners, borderSide: BorderSide.none),
            ),
            onChanged: (value) => setState(() {
              _query = value.trim().toLowerCase();
              _collapsed.clear();
            }),
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    Text(
                      library ? '实验记录' : _title,
                      style: _heading.copyWith(fontSize: library ? 19 : 23),
                    ),
                    if (library && profile != null)
                      FilledButton.icon(
                        onPressed: () => _addForSample(profile),
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('添加记录'),
                      ),
                    if (library && profile != null && _project != null)
                      TextButton.icon(
                        onPressed: () => Navigator.of(context).push<void>(
                          MaterialPageRoute(
                            builder: (_) => FlowDetail(
                              store: store,
                              project: _project!,
                              sampleId: profile.sample.id,
                            ),
                          ),
                        ),
                        icon: const Icon(Icons.account_tree_outlined, size: 18),
                        label: const Text('工艺履历'),
                      ),
                    if (library) SizedBox(width: 270, child: searchField),
                    ExperimentViewToggle(store: store),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              if (!library && profile != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text('样品履历 · ' + profile.details, style: _small),
                ),
              if (!library && active.isNotEmpty && !filterEmpty)
                Padding(padding: const EdgeInsets.only(bottom: 10), child: searchField),
              if (_filter != RecordFilter.all)
                InputChip(
                  label: Text(_filter.label),
                  onDeleted: () => setState(() => _filter = RecordFilter.all),
                ),
              if (count == 0 &&
                  (_query.isNotEmpty || _filter != RecordFilter.all) &&
                  active.isNotEmpty &&
                  !filterEmpty)
                Text('没有符合条件的记录', style: _small)
              else if (count == 0) ...[
                Text(
                  _sample != null
                      ? '该样品暂无实验记录。'
                      : _project != null
                      ? '该项目暂无实验记录。'
                      : '暂无实验记录',
                  style: _small,
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (_project != null || _sample != null)
                      OutlinedButton(
                        onPressed: () => _go(_Page.experiments),
                        child: const Text('查看旧版记录'),
                      ),
                    if (store.trash.isNotEmpty)
                      OutlinedButton(onPressed: _trash, child: const Text('查看回收站')),
                    FilledButton.icon(
                      onPressed: () => _projects(create: true),
                      icon: const Icon(Icons.add),
                      label: const Text('新建项目'),
                    ),
                  ],
                ),
              ],
              if (!library) const SizedBox(height: 15),
            ],
          );
        }
        i--;
        final (group, r) = rows[i];
        if (r == null) return _groupHeader(group, byProject: byProject);
        if (profile != null) {
          void open({required bool filtered}) {
            store.select(r.id);
            if (store.current?.id == r.id) _go(_Page.record, fromHistory: filtered);
          }

          return SampleExperiment(
            key: ValueKey((r.id, profile.sample.id)),
            record: r,
            sampleId: profile.sample.id,
            onOpen: () => open(filtered: true),
            onPending: () => open(filtered: false),
          );
        }
        return _choice(
          r.title,
          [
            r.sampleLabel,
            if (r.batch.isNotEmpty) r.batch,
            if (byProject) _date(r.created) else r.project,
            _clock(r.created),
            '${r.steps.length} 条记录',
          ].where((s) => s.isNotEmpty).join(' · '),
          _node('note'),
          () {
            store.select(r.id);
            _go(_Page.record);
          },
          rowKey: ValueKey(('legacy', r.id)),
          trailing: _deleteButton(r),
        );
      },
    );
    if (library) {
      return DesktopSampleLibrary(
        store: store,
        project: _project,
        onProject: (value) => _go(_Page.samples, project: value),
        onList: () => _go(_Page.experiments, project: _project),
        query: _libraryQuery,
        onSearch: (value) => setState(() => _libraryQuery = value),
        profiles: profiles,
        selected: profile,
        onSelect: _expand,
        history: list,
      );
    }
    return CustomScrollView(
      key: ValueKey((_project, _sample)),
      slivers: [SliverPadding(padding: const EdgeInsets.all(23), sliver: list)],
    );
  }

  Widget _groupHeader(ExperimentGroup group, {required bool byProject}) {
    final key = (byProject, group.title);
    final collapsed = _collapsed.contains(key);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Semantics(
        header: true,
        expanded: !collapsed,
        child: Tooltip(
          message: '${collapsed ? '展开' : '收起'}${group.title}',
          child: Material(
            color: _base,
            borderRadius: _corners,
            child: InkWell(
              borderRadius: _corners,
              onTap: () => setState(() {
                if (collapsed) {
                  _collapsed.remove(key);
                } else {
                  _collapsed.add(key);
                }
              }),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
                child: Row(
                  children: [
                    Icon(
                      byProject ? Icons.folder_outlined : Icons.calendar_today_outlined,
                      color: _accent,
                      size: 17,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        group.title,
                        style: _heading.copyWith(fontSize: 14),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Text('${group.records.length} 次实验', style: _small),
                    const SizedBox(width: 8),
                    Icon(
                      collapsed ? Icons.chevron_right : Icons.expand_more,
                      size: 18,
                      color: _muted,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _choice(
    String title,
    String description,
    Widget leading,
    VoidCallback? onTap, {
    Widget? trailing,
    Key? rowKey,
  }) {
    return Column(
      children: [
        ListTile(
          key: rowKey,
          contentPadding: const EdgeInsets.symmetric(horizontal: 2),
          enabled: onTap != null,
          onTap: onTap,
          leading: leading,
          title: Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          subtitle: Text(description, style: _small),
          trailing: trailing ?? (onTap == null ? null : const Icon(Icons.chevron_right, size: 17)),
        ),
        Divider(height: 1, color: _line),
      ],
    );
  }

  Widget _document(LabRecord r) {
    final selected = r.participants.where((p) => p.id == _cardId).firstOrNull;
    final steps = selected == null
        ? r.steps
        : r.steps.where((s) => s.sampleIds.contains(selected.id)).toList();
    final mediaSteps = steps.where((step) => step.files.isNotEmpty).toList();
    final fileCount = mediaSteps.fold<int>(0, (count, step) => count + step.files.length);
    final narrow = MediaQuery.sizeOf(context).width < 535;
    final title = Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 6,
      children: [
        Text(
          r.title,
          style: _heading.copyWith(fontSize: narrow ? 22 : 26, fontWeight: FontWeight.w700),
        ),
        IconButton(
          icon: const Icon(Icons.history, size: 20),
          tooltip: '历史版本',
          onPressed: () => openHistory(context, store, r),
        ),
        IconButton(
          icon: const Icon(Icons.copy_outlined, size: 18),
          tooltip: '新建相似实验',
          onPressed: () => _new(r),
        ),
      ],
    );
    final intro = Wrap(
      spacing: 15,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final (icon, text) in [
          (Icons.calendar_today_outlined, _date(r.created)),
          (Icons.access_time_rounded, _clock(r.created)),
        ])
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: _muted),
              const SizedBox(width: 6),
              Text(text, style: _small),
            ],
          ),
        if (r.batch.isNotEmpty) Text('批次 ' + r.batch, style: _small),
        if (r.participants case [final sample])
          _link(
            Icons.layers_outlined,
            sample.label,
            () => _go(_Page.experiments, sample: sample.id),
            color: _muted,
          ),
      ],
    );
    final tabs = Container(
      width: double.infinity,
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: _line)),
      ),
      child: Wrap(
        spacing: narrow ? 14 : 24,
        children: [
          for (final (tab, label) in [
            (_Tab.steps, '实验记录'),
            (_Tab.attachments, '附件 $fileCount'),
            (_Tab.files, selected == null ? '本地文件' : '整个实验的文件'),
          ])
            Semantics(
              selected: _tab == tab,
              child: InkWell(
                onTap: () => _go(_Page.record, tab: tab),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        width: 2,
                        color: _tab == tab ? _accent : Colors.transparent,
                      ),
                    ),
                  ),
                  child: Text(
                    label,
                    style: TextStyle(
                      color: _tab == tab ? _accent : _muted,
                      fontSize: 14,
                      fontWeight: _tab == tab ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
              ),
            ),
          TextButton.icon(
            onPressed: () => openInstrumentDesktop(context, store, record: r),
            icon: const Icon(Icons.inventory_2_outlined, size: 18),
            label: Text(selected == null ? '仪器数据' : '本实验仪器数据'),
          ),
          if (_tab == _Tab.steps)
            TextButton.icon(
              onPressed: () =>
                  editStep(context, store, kind: 'measurement', sampleId: selected?.id),
              icon: const Icon(Icons.straighten_outlined, size: 18),
              label: const Text('逐片实测'),
            ),
        ],
      ),
    );
    return ListView.builder(
      key: ValueKey((r.id, _tab, _json, selected?.id)),
      padding: EdgeInsets.symmetric(vertical: 22, horizontal: narrow ? 14 : 25),
      itemCount:
          2 +
          switch (_tab) {
            _Tab.steps => steps.length,
            _Tab.attachments => mediaSteps.length,
            _Tab.files => 0,
          },
      itemBuilder: (context, i) {
        if (i == 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              title,
              const SizedBox(height: 7),
              intro,
              if (_tab == _Tab.steps && selected == null) ExperimentSummary(r),
              if (r.participants.length > 1)
                DesktopSampleCards(
                  records: [r],
                  selectedId: selected?.id,
                  onChanged: _showSample,
                  onHistory: selected == null || r.project.isEmpty
                      ? null
                      : () => _go(_Page.samples, project: r.project, sample: selected.id),
                )
              else
                const SizedBox(height: 8),
              tabs,
              const SizedBox(height: 18),
            ],
          );
        }
        if (_tab == _Tab.files) return _archive(r);
        if (_tab == _Tab.attachments) {
          if (i == 1) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => importPhotos(context, store, sampleId: selected?.id),
                    icon: const Icon(Icons.add_photo_alternate_outlined, size: 17),
                    label: const Text('添加照片'),
                  ),
                  if (fileCount == 0)
                    Text(
                      selected == null ? '这次实验还没有附件。' : '${selected.label} 还没有附件。',
                      style: _small,
                    ),
                ],
              ),
            );
          }
          final step = mediaSteps[i - 2];
          return Padding(
            padding: const EdgeInsets.only(bottom: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${step.title} · ${_date(step.time)} ${_clock(step.time)}', style: _small),
                StepScopeButton(store, r, step),
                const SizedBox(height: 7),
                _media(r, step.files),
              ],
            ),
          );
        }
        if (i <= steps.length) {
          final step = steps[i - 1];
          final day = !DateUtils.isSameDay(step.time.toLocal(), r.created.toLocal());
          return _milestone(r, step, i < steps.length, day);
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (steps.isEmpty) ...[
              if (selected != null)
                Text('${selected.label} 还没有实验记录。', style: _small)
              else if (r.deletedSteps.isNotEmpty)
                _link(Icons.restore_from_trash_outlined, '查看已删除的记录', _trash)
              else
                Text('还没有实验步骤，可以写随记或使用工艺模板。', style: _small),
              const SizedBox(height: 16),
            ],
            FilledButton.icon(
              onPressed: _add,
              icon: const Icon(Icons.add, size: 17),
              style: FilledButton.styleFrom(
                backgroundColor: _tint,
                foregroundColor: _accent,
                shape: const RoundedRectangleBorder(borderRadius: _corners),
              ),
              label: Text(selected == null ? '添加记录' : '为 ${selected.label} 添加记录'),
            ),
          ],
        );
      },
    );
  }

  Widget _node(String kind) {
    final (IconData icon, Color bg, Color fg) = switch (kind) {
      'coat' => (
        Icons.layers_outlined,
        _dark ? const Color(0xff3a2e51) : const Color(0xffefe9fb),
        _dark ? const Color(0xffcfbaff) : const Color(0xff7150ab),
      ),
      'expose' => (
        Icons.wb_sunny_outlined,
        _dark ? const Color(0xff473625) : const Color(0xfffff0d9),
        _dark ? const Color(0xffffc377) : const Color(0xff935209),
      ),
      'sample' => (Icons.layers_outlined, _tint, _accent),
      'photo' => (Icons.photo_camera_outlined, _tint, _accent),
      'instrument' => (Icons.inventory_2_outlined, _tint, _accent),
      'audio' => (Icons.mic_none, _tint, _accent),
      'measure' || 'measurement' => (Icons.straighten_outlined, _tint, _accent),
      'timer' => (Icons.timer_outlined, _tint, _accent),
      _ => (Icons.edit_note, _tint, _accent),
    };
    return Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
      child: Icon(icon, color: fg, size: 18),
    );
  }

  Widget _milestone(LabRecord record, LabStep step, bool more, bool showDate) {
    return Stack(
      children: [
        if (more)
          Positioned(left: 15.5, top: 30, bottom: 0, width: 1, child: ColoredBox(color: _line)),
        _node(step.kind),
        Padding(
          padding: const EdgeInsets.fromLTRB(43, 0, 0, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 12,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(step.title, style: _heading),
                        Text(
                          [if (showDate) _date(step.time), _clock(step.time)].join(' '),
                          style: _small,
                        ),
                      ],
                    ),
                  ),
                  if (!step.inherited && step.instrument?.registered != true)
                    IconButton(
                      tooltip: '编辑${step.title}',
                      visualDensity: VisualDensity.compact,
                      icon: Icon(Icons.edit_outlined, size: 17, color: _muted),
                      onPressed: () {
                        if (step.instrument != null) {
                          editInstrument(context, store, record, step: step);
                        } else {
                          editStep(context, store, step: step);
                        }
                      },
                    ),
                  if (!step.inherited) _deleteButton(record, step),
                ],
              ),
              if (step.instrument case final info?)
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  children: [
                    Text('适用样品 · ' + record.scopeLabel(step), style: _small),
                    TextButton.icon(
                      onPressed: () =>
                          openInstrumentDesktop(context, store, record: record, step: step),
                      icon: const Icon(Icons.inventory_2_outlined, size: 16),
                      label: Text(info.registered ? '查看归档' : '补充原件'),
                    ),
                  ],
                )
              else
                StepScopeButton(store, record, step),
              if (step.reading case final reading?)
                ReadingSummary(reading)
              else if (step.fields.isNotEmpty) ...[
                const SizedBox(height: 7),
                _fields(step.fields),
              ],
              if (record.allNotes(step).isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 7),
                  child: SelectableText(
                    record.allNotes(step),
                    style: TextStyle(color: _ink, height: 1.65, fontSize: 14),
                  ),
                ),
              if (step.files.isNotEmpty) ...[
                const SizedBox(height: 10),
                _media(record, step.files),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _fields(Map<String, String> fields) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(color: _base, borderRadius: _corners),
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: LayoutBuilder(
        builder: (context, size) {
          final cols = (size.maxWidth ~/ 103).clamp(1, fields.length > 3 ? 3 : fields.length);
          final values = fields.entries.toList();
          return Wrap(
            runSpacing: 12,
            children: [
              for (var i = 0; i < values.length; i++)
                Container(
                  width: size.maxWidth / cols,
                  decoration: i % cols == 0
                      ? null
                      : BoxDecoration(
                          border: Border(left: BorderSide(color: _line)),
                        ),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(values[i].key, style: _small),
                      const SizedBox(height: 3),
                      SelectableText(
                        values[i].value,
                        style: TextStyle(color: _ink, fontWeight: FontWeight.w600, fontSize: 14),
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _media(LabRecord record, List<String> files) {
    final pictures = files.where(_image).toList();
    return LayoutBuilder(
      builder: (context, size) {
        final cols = size.maxWidth > 345 && pictures.length > 1 ? 2 : 1;
        return Wrap(
          spacing: 12,
          runSpacing: 10,
          children: [
            for (final name in pictures)
              Tooltip(
                message: name,
                child: SizedBox(
                  width: ((size.maxWidth - (cols - 1) * 12) / cols).clamp(0.0, 480.0),
                  child: AspectRatio(
                    aspectRatio: 1.92,
                    child: Material(
                      clipBehavior: Clip.antiAlias,
                      borderRadius: _corners,
                      color: _base,
                      child: InkWell(
                        onTap: () => previewFile(context, store, name, record: record),
                        child: Image.file(
                          File(store.mediaPath(name)),
                          fit: BoxFit.cover,
                          cacheWidth: 640,
                          semanticLabel: '查看 $name',
                          errorBuilder: (context, error, stack) =>
                              Center(child: Text('图片无法预览', style: _small)),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            for (final name in files.where((s) => !_image(s)))
              Tooltip(
                message: name,
                child: _link(
                  Icons.play_circle_outline,
                  '播放录音 · ${name.substring(0, 8)}',
                  () => previewFile(context, store, name, record: record),
                ),
              ),
          ],
        );
      },
    );
  }

  bool _image(String name) => const {
    'jpg',
    'jpeg',
    'png',
    'webp',
    'gif',
    'heic',
    'heif',
    'bmp',
  }.contains(name.split('.').last.toLowerCase());

  Widget _inspector(LabRecord r) {
    final count = r.steps.fold<int>(0, (sum, step) => sum + step.files.length);
    final focus = _focused(r);
    final scoped = r.steps.where((s) => s.sampleIds.contains(focus?.id));
    final pending = r.steps.where((s) => s.sampleIds.isEmpty).length;
    void samples() => _go(_Page.experiments, sample: focus?.id);
    void files() => _go(_Page.record, tab: _Tab.files);
    Widget prop(String label, String value) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        children: [
          Text(label, style: _small),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              value,
              style: _small.copyWith(color: _ink),
              textAlign: TextAlign.right,
            ),
          ),
        ],
      ),
    );
    return Container(
      decoration: BoxDecoration(
        color: _side,
        border: Border(left: BorderSide(color: _line)),
      ),
      child: ListView(
        primary: false,
        padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 20),
        children: [
          Row(
            children: [
              Expanded(child: Text('关联样品', style: _heading.copyWith(fontSize: 14))),
              if (r.participants.length > 1)
                PopupMenuButton<String>(
                  tooltip: '切换关联样品',
                  icon: Icon(Icons.swap_horiz, size: 19, color: _accent),
                  onSelected: _showSample,
                  itemBuilder: (_) => [
                    for (final p in r.participants)
                      CheckedPopupMenuItem(
                        value: p.id,
                        checked: p.id == focus?.id,
                        child: Text([p.label, if (p.batch.isNotEmpty) p.batch].join(' · ')),
                      ),
                  ],
                ),
              IconButton(
                onPressed: _library,
                tooltip: '进入样品库',
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.north_east, color: _muted, size: 16),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Material(
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            child: Ink(
              decoration: const BoxDecoration(
                gradient: LinearGradient(colors: [Color(0xff075047), Color(0xff0d776b)]),
              ),
              child: InkWell(
                onTap: focus == null ? () => editExperiment(context, store, record: r) : samples,
                child: Stack(
                  alignment: Alignment.centerLeft,
                  children: [
                    const Positioned(right: -29, top: 1, bottom: 1, width: 133, child: WaferArt()),
                    Container(
                      alignment: Alignment.centerLeft,
                      constraints: const BoxConstraints(minHeight: 102),
                      padding: const EdgeInsets.fromLTRB(13, 14, 82, 14),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            focus?.label ?? '填写编号',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                              fontSize: 17,
                            ),
                          ),
                          const SizedBox(height: 3),
                          const Text(
                            '样品档案',
                            style: TextStyle(fontSize: 12, color: Color(0xffc8f1e4)),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (focus != null) ...[
            if (focus.material.isNotEmpty) prop('材料', focus.material),
            if (focus.batch.isNotEmpty) prop('批次', focus.batch),
            prop('本片步骤', scoped.length.toString() + ' 步'),
            prop(
              '本片实测',
              scoped.where((s) => s.reading?.value.isNotEmpty == true).length.toString() + ' 次',
            ),
          ],
          if (r.samples.length > 1) prop('本次样品', r.samples.length.toString() + ' 片'),
          if (pending > 0) prop('归属待确认', pending.toString() + ' 条'),
          Divider(height: 37, color: _line),
          Row(
            children: [
              Expanded(child: Text('本地归档', style: _heading.copyWith(fontSize: 14))),
              Icon(Icons.folder_open_outlined, color: _muted, size: 17),
            ],
          ),
          const SizedBox(height: 10),
          if (store.archiveError != null)
            Text(
              '文件可能尚未更新，请核对归档。',
              style: _small.copyWith(color: Theme.of(context).colorScheme.error),
            ),
          _link(Icons.folder_outlined, r.title, files),
          Container(
            margin: const EdgeInsets.only(left: 11),
            padding: const EdgeInsets.only(left: 9),
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: _line)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _link(Icons.description_outlined, '实验记录.md', files),
                _link(
                  Icons.data_object,
                  '实验参数.json',
                  () => _go(_Page.record, tab: _Tab.files, json: true),
                ),
                _link(Icons.perm_media_outlined, '原始附件 ($count)', () {
                  _showSample(null);
                  _go(_Page.record, tab: _Tab.attachments);
                }),
              ],
            ),
          ),
          const SizedBox(height: 14),
          OutlinedButton.icon(
            icon: const Icon(Icons.folder_open_outlined, size: 16),
            label: const Text('查看本地文件', style: TextStyle(fontSize: 12)),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              foregroundColor: _ink,
              side: BorderSide(color: _line),
              shape: const RoundedRectangleBorder(borderRadius: _corners),
            ),
            onPressed: files,
          ),
        ],
      ),
    );
  }

  Widget _archive(LabRecord r) {
    final path = store.archivePath(r);
    final name = _json ? '实验参数.json' : '实验记录.md';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (store.archiveError != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              store.archiveError!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        SelectableText(path, style: _small),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: () => _openArchive(r),
          icon: const Icon(Icons.folder_open, size: 17),
          label: const Text('在资源管理器中打开'),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 15,
          runSpacing: 6,
          children: [
            _link(
              Icons.description_outlined,
              '实验记录.md',
              () => _go(_Page.record, tab: _Tab.files),
              color: !_json ? _accent : _ink,
            ),
            _link(
              Icons.data_object,
              '实验参数.json',
              () => _go(_Page.record, tab: _Tab.files, json: true),
              color: _json ? _accent : _ink,
            ),
          ],
        ),
        if (r.steps.any((step) => step.files.isNotEmpty)) ...[
          Divider(height: 20, color: _line),
          for (final step in r.steps)
            for (final (i, file) in step.files.indexed)
              _link(
                _image(file) ? Icons.photo_outlined : Icons.play_circle_outline,
                '${step.title} · ${_clock(step.time)} · ${_image(file) ? "照片" : "录音"} ${i + 1}',
                () => previewFile(context, store, file, record: r),
              ),
        ],
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: _base, borderRadius: _corners),
          child: FutureBuilder<String>(
            future: File('$path${Platform.pathSeparator}$name').readAsString(),
            builder: (context, snapshot) {
              if (snapshot.hasError) return Text('无法读取 $name，请检查归档目录或重新保存实验。', style: _small);
              if (!snapshot.hasData) return const LinearProgressIndicator();
              return SelectableText(
                snapshot.data!,
                style: TextStyle(fontFamily: 'Consolas', color: _ink, fontSize: 13, height: 1.8),
              );
            },
          ),
        ),
      ],
    );
  }
}
