import 'package:flutter/material.dart';
import 'flow.dart';
import 'flow_detail.dart';
import 'flow_library_page.dart';
import 'flow_projects.dart';
import 'model.dart';

typedef _Result = ({
  String title,
  String subtitle,
  String terms,
  VoidCallback open,
});

Future<void> quickSearch(BuildContext context, LabStore store) async {
  final nav = Navigator.of(context);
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
  for (final recipe in store.library(FlowKind.recipe)) {
    results.add((
      title: recipe.name,
      subtitle: '配方 · ${recipe.equipment}',
      terms: recipe.category,
      open: () {
        final current = store.libraryItem(recipe.id);
        if (current != null)
          editLibraryItem(context, store, FlowKind.recipe, previous: current);
      },
    ));
  }
  var query = '';
  final result = await showDialog<_Result>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, change) {
        final hits = results
            .where(
              (r) => '${r.title} ${r.subtitle} ${r.terms}'
                  .toLowerCase()
                  .contains(query),
            )
            .toList();
        return AlertDialog(
          title: TextField(
            autofocus: true,
            decoration: const InputDecoration(
              hintText: '搜索样品、项目或配方',
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: (v) => change(() => query = v.trim().toLowerCase()),
            onSubmitted: (_) {
              if (hits.isNotEmpty) Navigator.pop(c, hits.first);
            },
          ),
          content: SizedBox(
            width: 490,
            height: 360,
            child: hits.isEmpty
                ? const Center(child: Text('没有匹配结果'))
                : ListView.builder(
                    itemCount: hits.length,
                    itemBuilder: (_, index) {
                      final hit = hits[index];
                      return ListTile(
                        title: Text(hit.title),
                        subtitle: Text(hit.subtitle),
                        onTap: () => Navigator.pop(c, hit),
                      );
                    },
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('取消'),
            ),
          ],
        );
      },
    ),
  );
  if (context.mounted) result?.open();
}
