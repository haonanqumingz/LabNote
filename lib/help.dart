import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;

import 'mobile_wafer.dart';
import 'model.dart';
import 'sample_picker.dart';

void offerIntroduction(
  BuildContext context,
  LabStore store, {
  required bool desktop,
  required VoidCallback onNew,
}) {
  if (!store.needsIntroduction) return;
  WidgetsBinding.instance.addPostFrameCallback((_) async {
    if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) return;
    final create = await showDialog<bool>(
      context: context,
      builder: (_) => _Introduction(desktop: desktop),
    );
    if (!context.mounted) return;
    try {
      store.dismissIntroduction();
    } catch (_) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('未能保存引导设置，下次打开时可能再次显示。')));
    }
    if (create == true) onNew();
  });
}

class _Introduction extends StatefulWidget {
  const _Introduction({required this.desktop, this.replay = false});
  final bool desktop, replay;

  @override
  State<_Introduction> createState() => _IntroductionState();
}

class _IntroductionState extends State<_Introduction> {
  int page = 0;
  // Only the picker sees this example. It has no connection to the user's store.
  final example = LabRecord(
    title: '表面检查',
    participants: [
      LabSample(label: 'S01'),
      LabSample(label: 'S02'),
    ],
  );
  List<String> selected = [];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final desktop = widget.desktop;
    final first = page == 0;
    final last = page == 2;
    final (heading, body) = switch (page) {
      0 => ('记下第一条观察', '在「项目」页新建项目，添加 S01、S02。打开 S02，添加模块和步骤，展开步骤点「随记」写下观察。'),
      1 => ('这条记录属于哪片？', '先点 S02，试着记录单片检查。再点「全部 2 片」，看看共同清洗的记录会放在哪里。练习不会保存。'),
      _ => (
        '从样品接着记',
        desktop
            ? '打开 S02，在工艺单添加模块，展开模块后添加步骤。点开步骤直接填写，点「完成」记录时间。已做步骤可展开修改。'
            : '打开 S02，先添加模块，再在模块里添加步骤。点开步骤可填参数、拍照或录音，点「完成」记录时间。只记观察时点步骤里的「随记」。',
      ),
    };
    final sample = example.participants
        .where((s) => selected.contains(s.id))
        .firstOrNull;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      backgroundColor: colors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      child: SizedBox(
        width: 480,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '新手引导  ·  ${page + 1} / 3',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: colors.primary,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(widget.replay ? '关闭' : '跳过'),
                  ),
                ],
              ),
              LinearProgressIndicator(
                value: (page + 1) / 3,
                borderRadius: BorderRadius.circular(4),
              ),
              Flexible(
                child: SingleChildScrollView(
                  key: ValueKey(page),
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Semantics(
                        header: true,
                        liveRegion: true,
                        child: Text(
                          heading,
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(body, style: const TextStyle(height: 1.6)),
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: colors.primary.withValues(alpha: .075),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: first
                            ? Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      const SizedBox(
                                        width: 64,
                                        height: 54,
                                        child: WaferArt(),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              '薄膜工艺 · 表面检查',
                                              style:
                                                  theme.textTheme.titleMedium,
                                            ),
                                            Text(
                                              '样品 S02  ·  示例',
                                              style: TextStyle(
                                                color: colors.primary,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                  const Divider(height: 24),
                                  const Text('边缘有少量残留，明天复查。'),
                                ],
                              )
                            : last
                            ? Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '发现异常时',
                                    style: theme.textTheme.titleMedium,
                                  ),
                                  const SizedBox(height: 6),
                                  const Text(
                                    '点已做步骤的「⋮ → 再做一次」。默认勾选本模块已做的后续步骤，也可以选「仅当前步骤」。原始记录按轮次折叠，点开即可查看。',
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    desktop
                                        ? '记录保存在本机。右上角「使用手册」可查同步、导出和检查更新。'
                                        : '记录保存在本机。点「项目」页问号可查同步、导出和检查更新。',
                                    style: TextStyle(color: colors.primary),
                                  ),
                                ],
                              )
                            : Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  SampleScopePicker(
                                    record: example,
                                    selected: selected,
                                    onChanged: (ids) =>
                                        setState(() => selected = ids),
                                  ),
                                  if (sample != null)
                                    Semantics(
                                      liveRegion: true,
                                      child: Text(
                                        selected.length == 1
                                            ? '只在 ${sample.label} 的履历中显示。'
                                            : '两片的履历都会显示这条记录。',
                                        style: TextStyle(color: colors.primary),
                                      ),
                                    ),
                                ],
                              ),
                      ),
                    ],
                  ),
                ),
              ),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 4,
                children: [
                  if (!first)
                    TextButton(
                      onPressed: () => setState(() => page--),
                      child: const Text('上一步'),
                    ),
                  FilledButton(
                    onPressed: last
                        ? () => Navigator.pop(context, !widget.replay)
                        : () => setState(() => page++),
                    child: Text(
                      last ? (widget.replay ? '返回手册' : '新建项目') : '下一步',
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

Future<void> openManual(BuildContext context, {required bool desktop}) =>
    Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: (_) => _Manual(desktop: desktop)));

// Use the same numbered instructions as the standalone, readable manual.
typedef _Topic = ({String title, List<String> steps});

Future<List<_Topic>> _loadTopics() async {
  final source = await rootBundle.loadString('docs/manual.md');
  final topics = <_Topic>[];
  for (final section in source.split('\n## ').skip(1)) {
    final lines = section.trim().split('\n');
    final steps = [
      for (final line in lines.skip(1))
        if (line.trim().isNotEmpty)
          line.trim().replaceFirst(RegExp(r'^\d+\. '), ''),
    ];
    if (steps.isNotEmpty) topics.add((title: lines.first.trim(), steps: steps));
  }
  if (topics.isEmpty) throw const FormatException('手册中没有章节');
  return topics;
}

class _Manual extends StatefulWidget {
  const _Manual({required this.desktop});
  final bool desktop;

  @override
  State<_Manual> createState() => _ManualState();
}

class _ManualState extends State<_Manual> {
  final source = _loadTopics();
  final search = TextEditingController();
  String query = '';
  _Topic? selection;

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  void _filter(String value) => setState(() {
    query = value.trim().toLowerCase();
    selection = null;
  });

  void _replay() {
    FocusScope.of(context).unfocus();
    showDialog<bool>(
      context: context,
      builder: (_) => _Introduction(desktop: widget.desktop, replay: true),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('使用手册'),
      actions: [
        TextButton.icon(
          onPressed: _replay,
          icon: const Icon(Icons.replay, size: 18),
          label: const Text('重看新手引导'),
        ),
      ],
    ),
    body: SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1080),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              children: [
                TextField(
                  controller: search,
                  onChanged: _filter,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: '搜索样品、同步、误删…',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: query.isEmpty
                        ? null
                        : IconButton(
                            tooltip: '清空搜索',
                            icon: const Icon(Icons.close),
                            onPressed: () {
                              search.clear();
                              _filter('');
                            },
                          ),
                  ),
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: FutureBuilder(
                    future: source,
                    builder: (context, snapshot) {
                      if (snapshot.hasError)
                        return const Center(
                          child: Text('无法读取离线手册，请检查安装包是否完整。'),
                        );
                      if (!snapshot.hasData)
                        return const Center(child: CircularProgressIndicator());
                      final topics = snapshot.requireData
                          .where(
                            (topic) =>
                                topic.title.toLowerCase().contains(query) ||
                                topic.steps.any(
                                  (s) => s.toLowerCase().contains(query),
                                ),
                          )
                          .toList();
                      if (topics.isEmpty)
                        return const Center(
                          child: Text('没有找到相关内容，试试「样品」或「备份」。'),
                        );
                      return LayoutBuilder(
                        builder: (_, size) =>
                            _contents(topics, size.maxWidth >= 800),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Widget _contents(List<_Topic> topics, bool wide) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final chosen = selection ?? topics.first;
    final index = ListView.separated(
      key: ValueKey(query),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.only(bottom: 20),
      itemCount: topics.length,
      separatorBuilder: (_, _) =>
          Divider(height: 1, color: colors.outlineVariant),
      itemBuilder: (_, i) {
        final topic = topics[i];
        if (!wide) {
          return ExpansionTile(
            key: PageStorageKey((query, topic.title)),
            title: Text(topic.title),
            tilePadding: const EdgeInsets.symmetric(horizontal: 4),
            shape: const Border(),
            initiallyExpanded: topics.length == 1,
            onExpansionChanged: (_) => FocusScope.of(context).unfocus(),
            children: [_steps(topic)],
          );
        }
        return ListTile(
          selected: chosen == topic,
          selectedTileColor: colors.primary.withValues(alpha: .09),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          title: Text(topic.title, style: const TextStyle(fontSize: 14)),
          trailing: const Icon(Icons.chevron_right, size: 18),
          onTap: () => setState(() => selection = topic),
        );
      },
    );
    if (!wide) return index;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 350, child: index),
        const VerticalDivider(width: 32),
        Expanded(
          child: SingleChildScrollView(
            key: ValueKey(chosen.title),
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  chosen.title,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 22),
                _steps(chosen),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _steps(_Topic topic) => Column(
    children: [
      for (final (i, text) in topic.steps.indexed)
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                radius: 13,
                backgroundColor: Theme.of(context).colorScheme.primary,
                foregroundColor: Theme.of(context).colorScheme.onPrimary,
                child: Text('${i + 1}', style: const TextStyle(fontSize: 13)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  text,
                  style: const TextStyle(fontSize: 15, height: 1.7),
                ),
              ),
            ],
          ),
        ),
    ],
  );
}
