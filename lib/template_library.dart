part of 'actions.dart';

Future<void> openTemplates(
  BuildContext context,
  LabStore store, {
  String? sampleId,
}) async {
  final recordId = store.current?.id;
  await Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => _TemplateLibrary(store, recordId, sampleId),
    ),
  );
}

class _TemplateLibrary extends StatelessWidget {
  const _TemplateLibrary(this.store, this.recordId, this.sampleId);
  final LabStore store;
  final String? recordId, sampleId;

  Future<void> _use(BuildContext context, String kind) async {
    if (store.current == null) {
      final created = await editExperiment(context, store);
      if (!context.mounted || !created || store.current == null) return;
    }
    if (!availableTemplates(store).containsKey(kind)) return;
    final saved = await editStep(
      context,
      store,
      kind: kind,
      sampleId: store.current?.id == recordId ? sampleId : null,
    );
    if (context.mounted && saved) Navigator.pop(context);
  }

  Future<void> _delete(
    BuildContext context,
    String id,
    List<String> original,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: const Text('删除模板？'),
        content: Text('将从模板库移除「${original.first}」。已保存的实验和测量数据会保留。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialog).colorScheme.error,
            ),
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
    if (!context.mounted || confirmed != true) return;
    try {
      if (!listEquals(store.customTemplates[id], original)) {
        throw StateError('模板已更新，请核对后再删除。');
      }
      await store.removeTemplate(id);
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e is StateError ? e.message : '未能删除模板，请重试。')),
      );
    }
  }

  Widget _tile(BuildContext context, String id, List<String> spec) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Icon(
      Icons.post_add_rounded,
      color: Theme.of(context).colorScheme.primary,
    ),
    title: Text(spec.first, maxLines: 2, overflow: TextOverflow.ellipsis),
    subtitle: Text(
      spec.skip(1).join('、'),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    ),
    onTap: () => _use(context, id),
    trailing: builtInTemplates.containsKey(id)
        ? const Icon(Icons.chevron_right)
        : PopupMenuButton<String>(
            tooltip: '管理${spec.first}',
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'edit', child: Text('编辑模板')),
              PopupMenuItem(value: 'delete', child: Text('删除模板')),
            ],
            onSelected: (choice) {
              if (choice == 'edit') {
                _editor(
                  context,
                  _TemplateEditor(store, id: id, original: spec),
                );
              } else {
                _delete(context, id, spec);
              }
            },
          ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('工艺模板')),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListenableBuilder(
              listenable: store,
              builder: (context, _) {
                final r = store.current;
                final custom = store.customTemplates;
                return ListView(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
                  children: [
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(
                        r == null
                            ? '可先创建模板。使用模板时会提示你新建实验。'
                            : '选择模板，为「${r.title}」添加一步记录。',
                        style: TextStyle(
                          color: theme.colorScheme.onPrimaryContainer,
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '我的模板',
                            style: theme.textTheme.titleMedium,
                          ),
                        ),
                        FilledButton.icon(
                          onPressed: () =>
                              _editor(context, _TemplateEditor(store)),
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('新建模板'),
                        ),
                      ],
                    ),
                    if (custom.isEmpty)
                      const Padding(
                        padding: EdgeInsets.only(top: 12),
                        child: Text('将常用的参数名称和单位存为模板，下次只填测量值。'),
                      ),
                    for (final e in custom.entries)
                      _tile(context, e.key, e.value),
                    const Divider(height: 32),
                    Text('内置模板', style: theme.textTheme.titleMedium),
                    for (final e in builtInTemplates.entries)
                      _tile(context, e.key, e.value),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _TemplateEditor extends StatefulWidget {
  const _TemplateEditor(this.store, {this.id, this.original});
  final LabStore store;
  final String? id;
  final List<String>? original;

  @override
  State<_TemplateEditor> createState() => _TemplateEditorState();
}

class _TemplateEditorState extends State<_TemplateEditor> {
  late final _title = TextEditingController(text: widget.original?.first);
  late final _fields = [
    for (final label in widget.original?.skip(1) ?? const [''])
      TextEditingController(text: label),
  ];
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    for (final field in _fields) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final name = _title.text.trim();
      final fields = _fields.map((f) => f.text.trim()).toList();
      final templates = availableTemplates(widget.store);
      if (widget.id != null &&
          !listEquals(templates[widget.id], widget.original)) {
        throw StateError('原模板已更新。请复制需要的内容，再重新打开。');
      }
      if (name.isEmpty ||
          templates.entries.any(
            (e) => e.key != widget.id && e.value.first == name,
          )) {
        throw const FormatException('请输入未使用的模板名称。');
      }
      if (fields.isEmpty ||
          fields.contains('') ||
          fields.toSet().length != fields.length) {
        throw const FormatException('请填写不重复的参数名称。');
      }
      await widget.store.saveTemplate(widget.id, name, fields);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = switch (e) {
          FormatException() => e.message,
          StateError() => e.message,
          _ => '模板保存失败，请检查本机存储后重试。',
        };
      });
    }
  }

  Widget _field(TextEditingController controller, String label, String hint) =>
      TextField(
        controller: controller,
        maxLength: 100,
        textInputAction: TextInputAction.next,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          counterText: '',
        ),
      );

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.id == null ? '新建模板' : '编辑模板',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              IconButton(
                tooltip: '取消',
                onPressed: _busy ? null : () => Navigator.pop(context, false),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          const Text('只需填写参数和单位。更改不会影响已保存的实验。'),
          const SizedBox(height: 16),
          _field(_title, '模板名称', '如 薄膜测厚'),
          for (final field in _fields)
            Padding(
              key: ObjectKey(field),
              padding: const EdgeInsets.only(top: 12),
              child: Row(
                children: [
                  Expanded(child: _field(field, '参数与单位', '如 厚度 (nm)')),
                  IconButton(
                    tooltip: '删除此行',
                    onPressed: _fields.length == 1
                        ? null
                        : () {
                            setState(() => _fields.remove(field));
                            field.dispose();
                          },
                    icon: const Icon(Icons.remove_circle_outline),
                  ),
                ],
              ),
            ),
          TextButton.icon(
            onPressed: () =>
                setState(() => _fields.add(TextEditingController())),
            icon: const Icon(Icons.add),
            label: const Text('添加参数'),
          ),
          if (_error != null)
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _busy ? null : _save,
            child: Text(_busy ? '保存中…' : '保存模板'),
          ),
        ],
      ),
    ),
  );
}
