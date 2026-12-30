import 'package:flutter/material.dart';

Future<List<String>?> orderSheetItems(
  BuildContext context, {
  required String title,
  required Map<String, String> names,
  required bool modules,
}) {
  final ids = names.keys.toList();
  return showDialog<List<String>>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (context, change) {
        void move(int from, int to) => change(() {
          final key = ids.removeAt(from);
          ids.insert(to, key);
        });
        return AlertDialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 24,
          ),
          contentPadding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          title: Text(title),
          content: SizedBox(
            width: 540,
            height: MediaQuery.sizeOf(context).height * .55,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(modules ? '模块内的步骤和记录一起移动，实际时间不变。' : '仅调整本模块，记录和附件跟随原步骤。'),
                const Divider(),
                Expanded(
                  child: ReorderableListView.builder(
                    buildDefaultDragHandles: false,
                    itemCount: ids.length,
                    onReorderItem: move,
                    itemBuilder: (_, i) => Row(
                      key: ValueKey(ids[i]),
                      children: [
                        ReorderableDragStartListener(
                          index: i,
                          child: const Padding(
                            padding: EdgeInsets.all(8),
                            child: Icon(Icons.drag_indicator),
                          ),
                        ),
                        Expanded(child: Text('${i + 1}　${names[ids[i]]}')),
                        IconButton(
                          tooltip: '上移 ${names[ids[i]]}',
                          onPressed: i > 0 ? () => move(i, i - 1) : null,
                          icon: const Icon(Icons.arrow_upward, size: 19),
                        ),
                        IconButton(
                          tooltip: '下移 ${names[ids[i]]}',
                          onPressed: i < ids.length - 1
                              ? () => move(i, i + 1)
                              : null,
                          icon: const Icon(Icons.arrow_downward, size: 19),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, ids),
              child: const Text('保存顺序'),
            ),
          ],
        );
      },
    ),
  );
}
