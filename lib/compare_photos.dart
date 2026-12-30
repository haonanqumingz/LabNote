import 'package:flutter/material.dart';
import 'model.dart';

typedef PhotoColumn = ({String label, LabStep step});

Future<void> comparePhotos(
  BuildContext context,
  LabStore store,
  List<PhotoColumn> columns,
  String selected,
) async {
  final images = [
    for (final column in columns)
      column.step.files.where((f) => !isAudioFile(f)).toList(),
  ];
  final positions = [
    for (final files in images)
      files.contains(selected) ? files.indexOf(selected) : 0,
  ];
  await showDialog<void>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (context, update) {
        Widget panel(int i) {
          final column = columns[i], files = images[i];
          final pos = positions[i], file = files[pos];
          return Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                Text(
                  column.label,
                  style: Theme.of(c).textTheme.titleMedium,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: ColoredBox(
                    color: Colors.black,
                    child: InteractiveViewer(
                      key: ValueKey((i, file)),
                      maxScale: 12,
                      child: SizedBox.expand(
                        child: Image(
                          image: ResizeImage(
                            FileImage(store.mediaFile(file)),
                            width: 2560,
                            height: 2560,
                            policy: ResizeImagePolicy.fit,
                          ),
                          fit: BoxFit.contain,
                          errorBuilder: (_, _, _) => const Center(
                            child: Text(
                              '图片不在本机或无法读取',
                              style: TextStyle(color: Colors.white),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Row(
                  children: [
                    if (files.length > 1)
                      IconButton(
                        tooltip: '上一张',
                        onPressed: pos == 0
                            ? null
                            : () => update(() => positions[i]--),
                        icon: const Icon(Icons.chevron_left),
                      ),
                    Expanded(
                      child: Text(
                        '${pos + 1}/${files.length}  ${column.step.fileNotes[file] ?? "未填图注"}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                      ),
                    ),
                    if (files.length > 1)
                      IconButton(
                        tooltip: '下一张',
                        onPressed: pos == files.length - 1
                            ? null
                            : () => update(() => positions[i]++),
                        icon: const Icon(Icons.chevron_right),
                      ),
                  ],
                ),
              ],
            ),
          );
        }

        return Dialog.fullscreen(
          child: Scaffold(
            appBar: AppBar(
              title: Text('并排看图 · ${columns.first.step.title}'),
              leading: CloseButton(onPressed: () => Navigator.pop(c)),
            ),
            body: LayoutBuilder(
              builder: (_, space) {
                final width = (space.maxWidth / columns.length).clamp(
                  space.maxWidth < 320 ? space.maxWidth : 320.0,
                  space.maxWidth,
                );
                return ListView.builder(
                  scrollDirection: Axis.horizontal,
                  itemExtent: width,
                  itemCount: columns.length,
                  itemBuilder: (_, i) => panel(i),
                );
              },
            ),
          ),
        );
      },
    ),
  );
}
