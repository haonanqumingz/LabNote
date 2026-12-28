import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';

import 'media.dart' show sampleCoverPng;
import 'mobile_wafer.dart';
import 'model.dart';
import 'sample_lineage.dart';

String _projectLabel(String? project) => project == null
    ? '全部项目'
    : project.isEmpty
    ? '未分组'
    : project;

/// Only the chosen specimen and its history are built while a card is open.
class DesktopSampleLibrary extends StatelessWidget {
  const DesktopSampleLibrary({
    super.key,
    required this.store,
    required this.project,
    required this.onProject,
    required this.onList,
    required this.query,
    required this.onSearch,
    required this.profiles,
    required this.selected,
    required this.onSelect,
    required this.history,
  });

  final LabStore store;
  final String? project;
  final ValueChanged<String?> onProject;
  final VoidCallback onList;
  final String query;
  final ValueChanged<String> onSearch;
  final List<SampleProfile> profiles;
  final SampleProfile? selected;
  final ValueChanged<String> onSelect;
  final Widget history;

  Widget _heading(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final projects = <String?>[
      null,
      ...{for (final r in store.records) r.project},
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 21, bottom: 18),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 14,
        runSpacing: 12,
        children: [
          PopupMenuButton<int>(
            tooltip: '切换项目',
            position: PopupMenuPosition.under,
            onSelected: (i) => onProject(projects[i]),
            itemBuilder: (_) => [
              for (final (i, name) in projects.indexed)
                CheckedPopupMenuItem(
                  value: i,
                  checked: name == project,
                  child: Text(_projectLabel(name), overflow: TextOverflow.ellipsis),
                ),
            ],
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    _projectLabel(project),
                    style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 5),
                const Icon(Icons.keyboard_arrow_down_rounded, size: 22),
                const SizedBox(width: 12),
                Text('${profiles.length} 片样品', style: theme.textTheme.bodySmall),
              ],
            ),
          ),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 240,
                child: TextFormField(
                  initialValue: query,
                  onChanged: onSearch,
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search, size: 19),
                    isDense: true,
                    filled: true,
                    hintText: '搜索样品、批次或材料',
                    hintStyle: theme.textTheme.bodySmall,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              OutlinedButton.icon(
                onPressed: onList,
                icon: const Icon(Icons.view_list_outlined, size: 18),
                label: const Text('实验列表'),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: colors.outlineVariant),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final names = <String>{}, duplicates = <String>{};
    for (final p in profiles) {
      if (!names.add(p.sample.label)) duplicates.add(p.sample.label);
    }
    if (selected case final entry?) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 22),
        child: CustomScrollView(
          key: ValueKey(('sample-details', entry.sample.id)),
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 18),
                child: _LibraryCard(
                  key: ValueKey(entry.sample.id),
                  store: store,
                  profile: entry,
                  duplicate: duplicates.contains(entry.sample.label),
                  position: profiles.indexOf(entry),
                  projectLabel: _projectLabel(project),
                ),
              ),
            ),
            history,
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 22),
      child: LayoutBuilder(
        builder: (context, size) {
          const gap = 18.0;
          final columns = ((size.maxWidth + gap) ~/ 330).clamp(1, 4);
          final rows = (profiles.length / columns).ceil();
          final cells = profiles.length.clamp(1, columns);
          final width = ((size.maxWidth + gap) / cells - gap).clamp(0.0, 540.0);
          Widget row(BuildContext context, int i) {
            return Padding(
              padding: const EdgeInsets.only(bottom: gap),
              child: Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final (offset, profile) in profiles.skip(i * columns).take(columns).indexed)
                    SizedBox(
                      width: width,
                      key: ValueKey(profile.sample.id),
                      child: _LibraryCard(
                        store: store,
                        profile: profile,
                        duplicate: duplicates.contains(profile.sample.label),
                        position: i * columns + offset,
                        onTap: () => onSelect(profile.sample.id),
                      ),
                    ),
                ],
              ),
            );
          }

          return CustomScrollView(
            key: PageStorageKey(('sample-gallery', project)),
            slivers: [
              SliverToBoxAdapter(child: _heading(context)),
              if (profiles.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 48),
                    child: Center(
                      child: Text(query.isNotEmpty ? '没有匹配的样品' : '暂无样品。新建或编辑实验，添加样品编号后即可在这里查看。'),
                    ),
                  ),
                ),
              SliverList.builder(itemBuilder: row, itemCount: rows),
            ],
          );
        },
      ),
    );
  }
}

class _LibraryCard extends StatefulWidget {
  const _LibraryCard({
    super.key,
    required this.store,
    required this.profile,
    required this.duplicate,
    required this.position,
    this.projectLabel,
    this.onTap,
  }) : assert((projectLabel == null) != (onTap == null));
  final LabStore store;
  final SampleProfile profile;
  final bool duplicate;
  final int position;
  final String? projectLabel;
  final VoidCallback? onTap;

  @override
  State<_LibraryCard> createState() => _LibraryCardState();
}

class _LibraryCardState extends State<_LibraryCard> {
  LabSample get sample => widget.profile.sample;
  late Uint8List? _cover = widget.store.sampleCover(sample.id);
  bool _busy = false;

  Future<void> _edit({bool remove = false}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      Uint8List? image;
      if (!remove) {
        final file = await FileSelectorPlatform.instance.openFile(
          acceptedTypeGroups: const [
            XTypeGroup(label: '样品图片', extensions: ['jpg', 'jpeg', 'png', 'webp', 'bmp', 'gif']),
          ],
          confirmButtonText: '设为封面',
        );
        if (file == null || !mounted) return;
        image = await sampleCoverPng(File(file.path));
      }
      if (!mounted) return;
      widget.store.setSampleCover(sample.id, image);
      _cover = image;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(remove ? '无法移除封面，请检查本机存储。' : '无法保存封面，请检查图片和本机存储。')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _coverButton() {
    final button = Material(
      color: Colors.white.withValues(alpha: .94),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              _busy ? Icons.hourglass_empty : Icons.add_photo_alternate_outlined,
              color: const Color(0xff153a35),
              size: 17,
            ),
            const SizedBox(width: 5),
            Text(
              _busy
                  ? '处理中'
                  : _cover == null
                  ? '设置封面'
                  : '编辑封面',
              style: const TextStyle(fontSize: 12, color: Color(0xff153a35)),
            ),
          ],
        ),
      ),
    );
    if (_cover == null) {
      return Tooltip(
        message: '为 ${sample.label} 选择本机图片',
        child: InkWell(onTap: _busy ? null : _edit, child: button),
      );
    }
    return PopupMenuButton<bool>(
      tooltip: '编辑 ${sample.label} 的封面',
      enabled: !_busy,
      position: PopupMenuPosition.under,
      onSelected: (remove) => _edit(remove: remove),
      itemBuilder: (_) => const [
        PopupMenuItem(value: false, child: Text('更换封面')),
        PopupMenuItem(value: true, child: Text('移除封面')),
      ],
      child: button,
    );
  }

  Widget _placeholder() {
    const backgrounds = [
      [Color(0xff064a46), Color(0xff159b83)],
      [Color(0xff263963), Color(0xff6879bd)],
      [Color(0xff10415c), Color(0xff3b97a3)],
      [Color(0xff483368), Color(0xff936cb5)],
    ];
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: backgrounds[widget.position % backgrounds.length],
        ),
      ),
      child: const Center(
        child: FractionallySizedBox(heightFactor: 1.02, widthFactor: .83, child: WaferArt()),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final details = [
      if (sample.material.isNotEmpty) sample.material,
      if (sample.batch.isNotEmpty) '批次 ${sample.batch}',
      if (widget.duplicate) '档案 ${sample.id.substring(0, 8)}',
    ].join(' · ');
    final image = _cover;
    final cover = ClipRect(
      child: image == null
          ? _placeholder()
          : Image.memory(image, fit: BoxFit.cover, errorBuilder: (_, _, _) => _placeholder()),
    );
    final name = Text(
      sample.label,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
    );
    const radius = BorderRadius.all(Radius.circular(15));
    if (widget.projectLabel case final project?) {
      final description = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          name,
          const SizedBox(height: 6),
          Text(
            [project, if (details.isNotEmpty) details].join(' · '),
            style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
          ),
        ],
      );
      return Material(
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        color: colors.primary.withValues(alpha: .06),
        child: LayoutBuilder(
          builder: (context, size) {
            if (size.maxWidth < 510) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Stack(
                    children: [
                      AspectRatio(aspectRatio: 3, child: cover),
                      Positioned(top: 10, right: 10, child: _coverButton()),
                    ],
                  ),
                  Padding(padding: const EdgeInsets.all(14), child: description),
                ],
              );
            }
            return Row(
              children: [
                SizedBox(width: (size.maxWidth * .26).clamp(172, 272), height: 116, child: cover),
                Expanded(
                  child: Padding(padding: const EdgeInsets.all(20), child: description),
                ),
                _coverButton(),
                const SizedBox(width: 18),
              ],
            );
          },
        ),
      );
    }
    return Material(
      clipBehavior: Clip.antiAlias,
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: Stack(
        children: [
          Tooltip(
            message: [sample.label, if (details.isNotEmpty) details].join(' · '),
            child: InkWell(
              key: ValueKey('sample-card-${sample.id}'),
              onTap: widget.onTap,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AspectRatio(aspectRatio: 2.55, child: cover),
                  Container(
                    constraints: const BoxConstraints(minHeight: 82),
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              name,
                              if (details.isNotEmpty)
                                Text(
                                  details,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '查看记录',
                          style: theme.textTheme.labelLarge?.copyWith(color: colors.primary),
                        ),
                        Icon(Icons.expand_more, color: colors.primary, size: 20),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned(top: 12, right: 12, child: _coverButton()),
        ],
      ),
    );
  }
}
