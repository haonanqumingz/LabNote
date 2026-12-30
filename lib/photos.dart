part of 'media.dart';

Future<bool> _reviewPhotos(
  BuildContext context,
  LabStore store,
  LabRecord record,
  List<XFile> picked, {
  String? sampleId,
}) async {
  return await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => _PhotoReview(
            store,
            record,
            picked.map((item) => item.path).toSet().map(File.new).toList(),
            initialSampleScope(record, sampleId: sampleId),
          ),
        ),
      ) ??
      false;
}

// Match the selected revision, not just the current tab. A sync can happen
// while a native picker or a drawing is open.
bool _activeRecord(LabStore store, LabRecord record) => store.records.any(
  (r) => r.id == record.id && r.revision == record.revision,
);

bool _canAnnotate(LabStore store, LabRecord record, String name) =>
    _activeRecord(store, record) &&
    record.steps.any((step) => !step.inherited && step.files.contains(name));

class _PhotoReview extends StatefulWidget {
  const _PhotoReview(this.store, this.record, this.files, this.initialScope);
  final LabStore store;
  final LabRecord record;
  final List<File> files;
  final List<String> initialScope;
  @override
  State<_PhotoReview> createState() => _PhotoReviewState();
}

class _PhotoReviewState extends State<_PhotoReview> {
  late final _photos = [...widget.files];
  late List<String> _scope = widget.initialScope;
  String _note = '';
  String? _error;
  bool _busy = false;
  Future<void> _save() async {
    if (_busy || _photos.isEmpty) return;
    final store = widget.store, record = widget.record;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (!_activeRecord(store, record)) throw StateError('实验已变更，请返回后重新选择照片。');
      for (final file in _photos) {
        await _checkPhoto(file);
      }
      final names = <String>[];
      for (final file in _photos) {
        names.add(await store.importFile(file));
      }
      final step = LabStep(
        title: '照片记录',
        kind: 'photo',
        files: names,
        sampleIds: _scope,
        note: _note.trim(),
      );
      await store.save(
        record.edit(steps: [...record.allSteps, step], done: false),
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = switch (error) {
          FormatException() => error.message,
          StateError() => error.message,
          _ => '未能保存照片，请确认照片可读取并检查存储空间。',
        };
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      appBar: AppBar(
        title: Text('导入照片 · ' + _photos.length.toString()),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton(
              onPressed: _busy || _photos.isEmpty ? null : _save,
              child: Text(_busy ? '保存中' : '保存'),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.all(16),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.record.title +
                              ' · ' +
                              widget.record.sampleLabel,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 6),
                        const Text('所选照片将保存在同一条记录中。'),
                        if (widget.record.participants.length > 1)
                          AbsorbPointer(
                            absorbing: _busy,
                            child: SampleScopePicker(
                              record: widget.record,
                              selected: _scope,
                              onChanged: (ids) => setState(() => _scope = ids),
                            ),
                          ),
                        const SizedBox(height: 14),
                        TextField(
                          enabled: !_busy,
                          minLines: 1,
                          maxLines: 4,
                          decoration: const InputDecoration(
                            labelText: '照片说明',
                            hintText: '如 1 号样品，显微镜下的表面形貌',
                          ),
                          onChanged: (v) => _note = v,
                        ),
                        if (_error != null)
                          Text(
                            _error!,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        if (_photos.isEmpty) const Text('已移除全部照片，返回后可重新选择。'),
                      ],
                    ),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  sliver: SliverGrid.builder(
                    itemCount: _photos.length,
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 180,
                          crossAxisSpacing: 8,
                          mainAxisSpacing: 8,
                        ),
                    itemBuilder: (context, index) {
                      final file = _photos[index];
                      return ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            ColoredBox(
                              color: Theme.of(
                                context,
                              ).colorScheme.surfaceContainerHighest,
                            ),
                            Image(
                              image: ResizeImage(
                                FileImage(file),
                                width: 320,
                                height: 320,
                                policy: ResizeImagePolicy.fit,
                              ),
                              fit: BoxFit.contain,
                              errorBuilder: (_, _, _) =>
                                  const Center(child: Text('无法预览')),
                            ),
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              child: ColoredBox(
                                color: Colors.black54,
                                child: Padding(
                                  padding: const EdgeInsets.all(6),
                                  child: Text(
                                    p.basename(file.path),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            Positioned(
                              right: 0,
                              top: 0,
                              child: IconButton.filled(
                                style: IconButton.styleFrom(
                                  backgroundColor: Colors.black54,
                                  foregroundColor: Colors.white,
                                ),
                                tooltip: '移除第' + (index + 1).toString() + '张',
                                onPressed: _busy
                                    ? null
                                    : () => setState(() {
                                        _photos.removeAt(index);
                                        _error = null;
                                      }),
                                icon: const Icon(Icons.close),
                              ),
                            ),
                          ],
                        ),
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
}

enum _Tool {
  ink('手绘', Icons.gesture),
  arrow('箭头', Icons.north_east),
  text('文字', Icons.title),
  move('缩放和移动', Icons.zoom_in);

  const _Tool(this.label, this.icon);
  final String label;
  final IconData icon;
}

const _palette = {
  '红色': Color(0xffff4545),
  '黄色': Color(0xffffd935),
  '蓝色': Color(0xff28bcff),
  '白色': Colors.white,
  '黑色': Colors.black,
};

class _Mark {
  _Mark(this.tool, this.color, Offset start, {this.text}) : points = [start];
  final _Tool tool;
  final Color color;
  final String? text;
  final List<Offset> points;
}

// All marks live in decoded image coordinates. Display and export use the
// same renderer, independent of screen size, zoom and device pixel ratio.
class _Marks extends CustomPainter {
  _Marks(this.source, this.marks);
  final Size source;
  final List<_Mark> marks;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / source.width, size.height / source.height);
    canvas.clipRect(Offset.zero & source);
    final unit = math.min(source.longestSide / 320, source.shortestSide / 70);
    for (final mark in marks) {
      final points = mark.points;
      final pen = Paint()
        ..color = mark.color
        ..strokeWidth = 2.6 * unit
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      if (mark.text != null) {
        final label = TextPainter(
          textDirection: TextDirection.ltr,
          text: TextSpan(
            text: mark.text,
            style: TextStyle(
              color: mark.color,
              fontWeight: FontWeight.bold,
              fontSize: 14 * unit,
            ),
          ),
        )..layout(maxWidth: source.width - 8 * unit);
        final box = Rect.fromLTWH(
          points.first.dx.clamp(
            0.0,
            math.max(0.0, source.width - label.width - 8 * unit),
          ),
          points.first.dy.clamp(
            0.0,
            math.max(0.0, source.height - label.height - 6 * unit),
          ),
          label.width + 8 * unit,
          label.height + 6 * unit,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(box, Radius.circular(3 * unit)),
          Paint()
            ..color = mark.color == Colors.black
                ? Colors.white70
                : Colors.black54,
        );
        label.paint(canvas, box.topLeft + Offset(4 * unit, 3 * unit));
        label.dispose();
      } else if (points.length == 1) {
        canvas.drawCircle(points.first, pen.strokeWidth / 2, pen);
      } else if (mark.tool == _Tool.ink) {
        canvas.drawPath(
          Path()..addPolygon(points, false),
          pen..style = PaintingStyle.stroke,
        );
      } else {
        final delta = points.first - points.last;
        canvas.drawLine(points.first, points.last, pen);
        final length = math.min(12 * unit, delta.distance * 0.45);
        for (final a in [-0.50, 0.50]) {
          canvas.drawLine(
            points.last,
            points.last + Offset.fromDirection(delta.direction + a, length),
            pen,
          );
        }
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Marks oldDelegate) => true;
}

/// Keep just a bounded display copy. The original and its metadata stay outside the notebook.
Future<Uint8List> sampleCoverPng(File file) async {
  await _checkPhoto(file);
  final image = await _readImage(file, maxEdge: 960);
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) throw const FormatException('无法生成封面。');
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    image.dispose();
  }
}

Future<ui.Image> _readImage(File file, {int maxEdge = 2048}) async {
  final buffer = await ui.ImmutableBuffer.fromFilePath(file.path);
  try {
    final info = await ui.ImageDescriptor.encoded(buffer);
    try {
      // Keep full-resolution measurements in the original. The illustration
      // is a bounded, flattened copy, including for a 50 MP phone image.
      final factor = math.min(1.0, maxEdge / math.max(info.width, info.height));
      final codec = await info.instantiateCodec(
        targetWidth: math.max(1, (info.width * factor).round()),
        targetHeight: math.max(1, (info.height * factor).round()),
      );
      try {
        return (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
    } finally {
      info.dispose();
    }
  } finally {
    buffer.dispose();
  }
}

class _Annotate extends StatefulWidget {
  const _Annotate(this.store, this.record, this.name);
  final LabStore store;
  final LabRecord record;
  final String name;

  @override
  State<_Annotate> createState() => _AnnotateState();
}

class _AnnotateState extends State<_Annotate> {
  ui.Image? _image;
  final _marks = <_Mark>[];
  _Mark? _draft;
  Color _color = _palette.values.first;
  _Tool _tool = _Tool.arrow;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final image = await _readImage(widget.store.mediaFile(widget.name));
      if (mounted) {
        setState(() => _image = image);
      } else {
        image.dispose();
      }
    } catch (_) {
      if (mounted) setState(() => _error = '这张图片无法解码，请使用其他图片。');
    }
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  Future<String?> _prompt({required bool label}) async {
    String value = '';
    return showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(label ? '添加文字' : '另存标注图'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!label) ...[
              Text(widget.record.title),
              const Text('保存为一条新的照片记录，原图会保留。标注图为静态 PNG，长边最多 2048 像素。'),
              const SizedBox(height: 12),
            ],
            TextField(
              autofocus: true,
              maxLines: label ? 1 : 4,
              minLines: 1,
              maxLength: label ? 36 : null,
              decoration: InputDecoration(labelText: label ? '标注文字' : '照片说明'),
              onChanged: (text) => value = text,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, value.trim()),
            child: Text(label ? '添加' : '保存为新记录'),
          ),
        ],
      ),
    );
  }

  Future<void> _save() async {
    if (_busy || _marks.isEmpty || _image == null) return;
    final note = await _prompt(label: false);
    if (note == null || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final store = widget.store, record = widget.record;
    try {
      if (!_canAnnotate(store, record, widget.name))
        throw StateError('原实验已更新，请重新打开照片。');
      final image = _image!;
      final size = Size(image.width.toDouble(), image.height.toDouble());
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder)..drawImage(image, Offset.zero, Paint());
      _Marks(size, _marks).paint(canvas, size);
      final picture = recorder.endRecording();
      final ByteData? data;
      try {
        final copy = await picture.toImage(image.width, image.height);
        try {
          data = await copy.toByteData(format: ui.ImageByteFormat.png);
        } finally {
          copy.dispose();
        }
      } finally {
        picture.dispose();
      }
      if (data == null) throw StateError('无法导出标注图。');
      final staging = await Directory(store.rootPath).createTemp('annotation-');
      final file = File(p.join(staging.path, 'drawing.png'));
      final String name;
      try {
        await file.writeAsBytes(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        );
        name = await store.importFile(file);
      } finally {
        await _clearPending(file);
        try {
          await staging.delete();
        } on FileSystemException catch (e) {
          debugPrint('Cannot remove empty staging directory: ' + e.toString());
        }
      }
      final sources = record.steps.where(
        (s) => !s.inherited && s.files.contains(widget.name),
      );
      final step = LabStep(
        title: '照片标注',
        sourceFile: widget.name,
        sampleIds: sources.length == 1 ? sources.single.sampleIds : [],
        kind: 'photo',
        files: [name],
        note: note,
        fields: {'原图编号': widget.name.substring(0, 12)},
      );
      await store.save(record.edit(steps: [...record.allSteps, step]));
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted)
        setState(() {
          _error = error is StateError ? error.message : '未能保存标注图，请检查存储空间。';
          _busy = false;
        });
    }
  }

  Widget _canvas(ui.Image image, Size area) {
    final pixels = Size(image.width.toDouble(), image.height.toDouble());
    final size = applyBoxFit(BoxFit.contain, pixels, area).destination;
    final draw = _tool == _Tool.arrow || _tool == _Tool.ink;
    Offset pos(Offset p) => Offset(
      p.dx.clamp(0.0, size.width) * pixels.width / size.width,
      p.dy.clamp(0.0, size.height) * pixels.height / size.height,
    );
    return InteractiveViewer(
      minScale: 1,
      maxScale: 10,
      panEnabled: _tool == _Tool.move,
      scaleEnabled: _tool == _Tool.move,
      child: Center(
        child: SizedBox.fromSize(
          size: size,
          child: GestureDetector(
            key: const ValueKey('photo-canvas'),
            dragStartBehavior: DragStartBehavior.down,
            onPanStart: !draw
                ? null
                : (d) => setState(
                    () => _draft = _Mark(_tool, _color, pos(d.localPosition)),
                  ),
            onPanUpdate: !draw
                ? null
                : (d) =>
                      setState(() => _draft?.points.add(pos(d.localPosition))),
            onPanCancel: !draw ? null : () => setState(() => _draft = null),
            onPanEnd: !draw
                ? null
                : (_) => setState(() {
                    if ((_draft?.points.length ?? 0) > 1) _marks.add(_draft!);
                    _draft = null;
                  }),
            onTapUp: _tool != _Tool.text
                ? null
                : (d) async {
                    final point = pos(d.localPosition);
                    final text = await _prompt(label: true);
                    if (text != null && text.isNotEmpty && mounted) {
                      setState(
                        () =>
                            _marks.add(_Mark(_tool, _color, point, text: text)),
                      );
                    }
                  },
            child: CustomPaint(
              foregroundPainter: _Marks(pixels, [
                ..._marks,
                if (_draft != null) _draft!,
              ]),
              child: RawImage(image: image, fit: BoxFit.fill),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    return PopScope<bool>(
      canPop: !_busy && _marks.isEmpty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || _busy || _marks.isEmpty) return;
        final discard = await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: const Text('放弃未保存的标注？'),
            content: const Text('此次绘制的内容将丢失，原图会保留。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: const Text('继续标注'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: const Text('放弃标注'),
              ),
            ],
          ),
        );
        if (mounted && discard == true) Navigator.pop(context, false);
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('照片标注'),
          actions: [
            IconButton(
              tooltip: '撤销',
              onPressed: _busy || _marks.isEmpty
                  ? null
                  : () => setState(() => _marks.removeLast()),
              icon: const Icon(Icons.undo),
            ),
            TextButton(
              onPressed: _busy || _marks.isEmpty ? null : _save,
              child: Text(_busy ? '保存中' : '另存'),
            ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: ColoredBox(
                  color: Colors.black,
                  child: IgnorePointer(
                    ignoring: _busy,
                    child: LayoutBuilder(
                      builder: (_, box) => image == null
                          ? Center(
                              child: _error == null
                                  ? const CircularProgressIndicator()
                                  : null,
                            )
                          : _canvas(image, box.biggest),
                    ),
                  ),
                ),
              ),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              if (image != null && _error == null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(switch (_tool) {
                    _Tool.ink => '在照片上拖动手绘',
                    _Tool.arrow => '从起点拖到箭头指向的位置',
                    _Tool.text => '点击照片选择文字位置',
                    _Tool.move => '双指或滚轮缩放，拖动平移',
                  }, style: Theme.of(context).textTheme.bodySmall),
                ),
              if (image != null)
                Wrap(
                  alignment: WrapAlignment.center,
                  children: [
                    for (final tool in _Tool.values)
                      IconButton(
                        tooltip: tool.label,
                        isSelected: _tool == tool,
                        style: IconButton.styleFrom(
                          backgroundColor: tool == _tool
                              ? Theme.of(context).colorScheme.primaryContainer
                              : null,
                        ),
                        onPressed: _busy
                            ? null
                            : () => setState(() => _tool = tool),
                        icon: Icon(tool.icon),
                      ),
                    PopupMenuButton<Color>(
                      enabled: !_busy,
                      tooltip: '颜色',
                      icon: Icon(
                        Icons.palette,
                        color: _color,
                        shadows: const [
                          Shadow(blurRadius: 3, color: Colors.black54),
                        ],
                      ),
                      onSelected: (v) => setState(() => _color = v),
                      itemBuilder: (_) => [
                        for (final item in _palette.entries)
                          PopupMenuItem(
                            value: item.value,
                            child: Row(
                              children: [
                                Icon(
                                  Icons.circle,
                                  color: item.value,
                                  shadows: const [
                                    Shadow(
                                      blurRadius: 3,
                                      color: Colors.black54,
                                    ),
                                  ],
                                ),
                                const SizedBox(width: 10),
                                Text(item.key),
                              ],
                            ),
                          ),
                      ],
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
