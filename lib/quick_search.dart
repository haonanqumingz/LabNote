import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'lab_platform.dart';
import 'flow.dart';
import 'flow_detail.dart';
import 'flow_library_page.dart';
import 'flow_projects.dart';
import 'model.dart';

// Scope shortcuts to browsing routes so pushed forms and dialogs keep focus.
Widget quickSearchScope(
  BuildContext context,
  LabStore store,
  Widget child, {
  bool editing = false,
}) {
  if (!LabPlatform.current.desktop) return child;
  return CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.keyK, control: true): () {
        if (!editing && ModalRoute.of(context)?.isCurrent == true) {
          quickSearch(context, store);
        }
      },
    },
    child: Focus(autofocus: true, skipTraversal: true, child: child),
  );
}

typedef _Result = ({
  String title,
  String subtitle,
  String terms,
  VoidCallback open,
});

Future<void> quickSearch(BuildContext context, LabStore store) async {
  final nav = Navigator.of(context);
  final version = store.dataVersion;
  final results = <_Result>[];
  for (final project in store.activeProjects) {
    final w = FlowWorkspace(store, project);
    results.add((
      title: project,
      subtitle: '项目',
      terms: w.goal,
      open: () {
        nav.push(
          MaterialPageRoute(
            builder: (_) => FlowProjects(store: store, initialProject: project),
          ),
        );
      },
    ));
    for (final sample in w.samples) {
      results.add((
        title: sample.label,
        subtitle: '样品 · $project',
        terms: [
          ...sample.aliases,
          sample.location,
          sample.material,
          sample.batch,
        ].join(' '),
        open: () {
          nav.push(
            MaterialPageRoute(
              builder: (_) => FlowDetail(
                store: store,
                project: project,
                sampleId: sample.id,
              ),
            ),
          );
        },
      ));
    }
  }
  for (final kind in FlowKind.values) {
    for (final item in store.library(kind)) {
      results.add((
        title: item.name,
        subtitle: [
          kind.label,
          if (item.equipment.isNotEmpty) item.equipment,
        ].join(' · '),
        terms: [item.category, item.note, item.hint].join(' '),
        open: () {
          final current = store.libraryItem(item.id);
          if (current != null) {
            editLibraryItem(context, store, current.kind, previous: current);
          }
        },
      ));
    }
  }
  final result = await showDialog<_Result>(
    context: context,
    builder: (_) => _SearchDialog(results),
  );
  if (!context.mounted || result == null) return;
  if (version != store.dataVersion) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('搜索期间数据已更新，请重新搜索。')));
    return;
  }
  result.open();
}

class _SearchDialog extends StatefulWidget {
  const _SearchDialog(this.results);
  final List<_Result> results;
  @override
  State<_SearchDialog> createState() => _SearchDialogState();
}

class _SearchDialogState extends State<_SearchDialog> {
  static const extent = 72.0;
  final scroll = ScrollController();
  int selected = 0;
  String query = '';

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hits = widget.results
        .where(
          (r) => '${r.title} ${r.subtitle} ${r.terms}'.toLowerCase().contains(
            query,
          ),
        )
        .toList();
    void move(int delta) {
      if (hits.isEmpty) return;
      setState(() => selected = (selected + delta).clamp(0, hits.length - 1));
      if (!scroll.hasClients) return;
      final top = selected * extent;
      final bottom = top + extent - scroll.position.viewportDimension;
      if (top < scroll.offset) {
        scroll.jumpTo(top);
      } else if (bottom > scroll.offset) {
        scroll.jumpTo(bottom.clamp(0.0, scroll.position.maxScrollExtent));
      }
    }

    void open(int index) {
      if (index < hits.length && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context, hits[index]);
      }
    }

    return AlertDialog(
      title: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.enter): () => open(selected),
          const SingleActivator(LogicalKeyboardKey.numpadEnter): () =>
              open(selected),
          const SingleActivator(LogicalKeyboardKey.arrowUp): () => move(-1),
          const SingleActivator(LogicalKeyboardKey.arrowDown): () => move(1),
        },
        child: TextField(
          key: const ValueKey('quick-search'),
          autofocus: true,
          decoration: const InputDecoration(
            hintText: '搜索项目、样品、流程、模块、步骤或配方',
            prefixIcon: Icon(Icons.search),
          ),
          onChanged: (v) => setState(() {
            query = v.trim().toLowerCase();
            selected = 0;
            if (scroll.hasClients) scroll.jumpTo(0);
          }),
          onSubmitted: (_) => open(selected),
        ),
      ),
      content: SizedBox(
        width: 490,
        height: 360,
        child: hits.isEmpty
            ? const Center(child: Text('没有匹配结果'))
            : ListView.builder(
                controller: scroll,
                itemExtent: extent,
                itemCount: hits.length,
                itemBuilder: (_, index) {
                  final hit = hits[index];
                  return ListTile(
                    selected: index == selected,
                    selectedTileColor: Theme.of(
                      context,
                    ).colorScheme.primaryContainer,
                    title: Text(
                      hit.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      hit.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => open(index),
                  );
                },
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
      ],
    );
  }
}
