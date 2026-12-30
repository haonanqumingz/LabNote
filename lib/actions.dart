import 'dart:convert';

import 'package:flutter/foundation.dart' show listEquals, mapEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'draft_destination.dart';
import 'model.dart';
import 'sample_picker.dart';
import 'sync.dart';
export 'media.dart';
export 'trash.dart' show deleteExperiment, deleteStep, openTrash;

part 'template_library.dart';
part 'sample_form.dart';

Future<void> showSync(BuildContext context, LabStore store) =>
    openSync(context, store);

Future<bool> _editor(BuildContext context, Widget child) async {
  if (MediaQuery.sizeOf(context).width < 620) {
    return await showModalBottomSheet<bool>(
          context: context,
          useSafeArea: true,
          isScrollControlled: true,
          showDragHandle: true,
          builder: (c) => Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(c).bottom),
            child: child,
          ),
        ) ??
        false;
  }
  return await showDialog<bool>(
        context: context,
        builder: (c) => Dialog(child: SizedBox(width: 490, child: child)),
      ) ??
      false;
}

Future<bool> editExperiment(
  BuildContext context,
  LabStore store, {
  LabRecord? record,
  LabRecord? copyFrom,
}) {
  assert(record == null || copyFrom == null);
  return _editor(
    context,
    _Form(store: store, record: record, copyFrom: copyFrom, experiment: true),
  );
}

Future<bool> editStep(
  BuildContext context,
  LabStore store, {
  LabStep? step,
  LabRecord? target,
  String kind = 'note',
  String? sampleId,
}) {
  if (step?.instrument != null || kind == 'instrument')
    return Future.value(false);
  final record = target ?? store.current;
  if (record == null) return editExperiment(context, store);
  return _editor(
    context,
    _Form(
      store: store,
      record: record,
      step: step,
      kind: step?.kind ?? kind,
      sampleId: sampleId,
    ),
  );
}

/// Reopen the original editor even if a different experiment is selected.
/// A detached draft can only be copied, saved separately or discarded.
Future<bool> openFormDraft(BuildContext context, LabStore store, String key) {
  if (key == 'experiment.new') return editExperiment(context, store);
  final parts = key.split('.');
  final experiment = parts.first == 'experiment';
  final copy = experiment && parts.length == 3 && parts[1] == 'copy';
  final id = experiment ? parts.last : parts[1];
  final record = store.records.where((r) => r.id == id).firstOrNull;
  final step = experiment
      ? null
      : record?.steps.where((s) => s.id == parts.last).firstOrNull;
  if (step?.instrument != null) return Future.value(false);
  final attached =
      record != null &&
      (experiment
          ? parts.length == 2 || copy
          : parts.length == 3 &&
                (parts.last == 'new' ||
                    parts.last == 'measurement' ||
                    step != null));
  return _editor(
    context,
    _Form(
      store: store,
      detachedKey: attached ? null : key,
      record: copy ? null : record,
      copyFrom: copy ? record : null,
      experiment: experiment,
      step: step,
      kind:
          step?.kind ?? (parts.last == 'measurement' ? 'measurement' : 'note'),
    ),
  );
}

const builtInTemplates = <String, List<String>>{
  'coat': ['匀胶', '光刻胶', '主转速 (rpm)', '时间 (s)'],
  'expose': ['曝光与显影', '掩膜版', '曝光时间 (s)', '显影时间 (s)'],
  'measure': ['台阶仪测量', '测量位置', '台阶高度 (nm)'],
  'bake': ['烘烤', '温度 (℃)', '时间 (min)'],
  'clean': ['清洗', '清洗介质', '时间 (min)', '温度 (℃)'],
};

Map<String, List<String>> availableTemplates(LabStore store) => {
  ...builtInTemplates,
  ...store.customTemplates,
};

class _Form extends StatefulWidget {
  const _Form({
    required this.store,
    this.record,
    this.copyFrom,
    this.step,
    this.sampleId,
    this.detachedKey,
    this.kind = 'note',
    this.experiment = false,
  });
  final LabStore store;
  final LabRecord? record;
  final LabRecord? copyFrom;
  final LabStep? step;
  final String? sampleId;
  final String? detachedKey;
  final String kind;
  final bool experiment;
  @override
  State<_Form> createState() => _FormState();
}

class _FormState extends State<_Form> {
  final _inputs = <String, TextEditingController>{};
  late final Map<String, List<String>> _all;
  final _newKeys = <TextEditingController>[];
  final _newValues = <TextEditingController>[];
  late String _kind;
  String _lastTemplate = 'coat';
  late Map<String, String> _initial;
  final _scroll = ScrollController();
  final _links = <String, _Link>{};
  bool _changedLinks = false;
  late List<String> _scope, _initialScope;
  bool _notMeasured = false, _initialNotMeasured = false;
  bool _manualRepeat = false;
  LabRecord? _continued;
  String? _lastMeasurement;
  LabRecord? get _record => _continued ?? widget.record;
  bool get _measurement => !widget.experiment && _kind == 'measurement';
  String? _pending;
  String? _lastSaved;
  String? _draftError;
  bool _hasDraft = false;
  bool _busy = false;
  String? _error;
  DateTime? _enteredTime;
  DateTime? get _originalTime =>
      widget.experiment ? widget.record?.created : widget.step?.time;
  String get _draftKey {
    if (widget.detachedKey != null) return widget.detachedKey!;
    if (widget.copyFrom != null)
      return 'experiment.copy.${widget.copyFrom!.id}';
    return widget.experiment
        ? 'experiment.${widget.record?.id ?? "new"}'
        : 'step.${widget.record!.id}.${widget.step?.id ?? (widget.kind == "measurement" ? "measurement" : "new")}';
  }

  // A field name and unit can occur in several unrelated templates.
  String _field(String? label) => jsonEncode([_kind, label]);
  Map<String, String> get _values => {
    for (final e in _inputs.entries) e.key: e.value.text,
  };
  Map<String, String> get _filled => {
    for (final e in _inputs.entries)
      if (e.value.text.isNotEmpty) e.key: e.value.text,
  };
  String _value(String key) => _inputs[key]?.text.trim() ?? '';
  TextEditingController _get(String key, [String initial = '']) =>
      _inputs.putIfAbsent(key, () => TextEditingController(text: initial));
  @override
  void initState() {
    super.initState();
    _kind = widget.kind;
    _all = widget.experiment ? const {} : availableTemplates(widget.store);
    _enteredTime = _originalTime;
    if (_kind != 'note') _lastTemplate = _kind;
    final r = widget.record, s = widget.step;
    final participants = r?.participants ?? <LabSample>[];
    _scope = _initialScope =
        s?.sampleIds ?? initialSampleScope(r, sampleId: widget.sampleId);
    if (widget.experiment) {
      for (final p in participants) {
        _links[p.label] = (sample: p, prior: p.id);
      }
      final source = r ?? widget.copyFrom;
      _get('title', source?.title ?? '');
      _get('project', source?.project ?? '');
      _get('material', source?.material ?? '');
      _get('purpose', source?.purpose ?? '');
      _get('sample', r?.sample ?? '');
      _get('otherSamples', r?.otherSamples.join('、') ?? '');
      _get('batch', r?.batch ?? '');
      _get('conclusion', r?.conclusion ?? '');
    } else if (_measurement) {
      final m = s?.reading;
      _get('metric', m?.metric ?? '');
      _get('method', m?.method ?? '');
      _get('point', m?.point ?? '');
      _get('repeat', m?.repeat.toString() ?? '1');
      _get('value', m?.value ?? '');
      _get('unit', m?.unit ?? '');
      _get(_field(null), s?.note ?? '');
      _notMeasured = _initialNotMeasured = m?.value.isEmpty ?? false;
    } else {
      _get(_field(null), s?.note ?? '');
      _get('step', s?.title ?? '');
      if (s != null) {
        for (final f in s.fields.entries) {
          _get(_field(f.key), f.value);
        }
      }
    }
    _initial = _filled;
    try {
      _lastSaved = _pending = widget.store.readDraft(_draftKey);
    } catch (_) {
      _draftError = '无法读取本机草稿，请检查本机存储。';
    }
  }

  void _checkDraft() {
    if (widget.store.readDraft(_draftKey) != _lastSaved) {
      throw const FormatException('草稿已变化，请先复制内容，再重新打开草稿箱。');
    }
  }

  void _writeDraft(String? value) {
    _checkDraft();
    widget.store.writeDraft(_draftKey, value);
    _lastSaved = value;
  }

  void _saveDraft() {
    if (_busy || _pending != null) return;
    final dirty =
        _changedLinks ||
        !listEquals(_scope, _initialScope) ||
        _notMeasured != _initialNotMeasured ||
        _enteredTime != _originalTime ||
        !mapEquals(_initial, _filled) ||
        [..._newKeys, ..._newValues].any((c) => c.text.isNotEmpty);
    if (!dirty && !_hasDraft && _draftError == null) return;
    try {
      final source = _record ?? widget.copyFrom;
      final value = dirty
          ? jsonEncode({
              'revision': _record?.revision,
              if (widget.experiment && _changedLinks)
                'links': [
                  for (final link in _links.values)
                    {'sample': link.sample.toJson(), 'prior': link.prior},
                ],
              if (!widget.experiment) ...{
                'scope': _scope,
                'scopeLabels': [
                  for (final p in _record!.participants)
                    if (_scope.contains(p.id)) p.label,
                ],
              },
              if (_measurement) ...{
                'unmeasured': _notMeasured,
                'manualRepeat': _manualRepeat,
              },
              if (source != null)
                'source': '${source.title} · ${source.sample}',
              if (_enteredTime != null)
                'time': _enteredTime!.toUtc().toIso8601String(),
              'kind': _kind,
              'lastTemplate': _lastTemplate,
              'inputs': _values,
              if (!widget.experiment && widget.step == null)
                'templates': {
                  for (final e in _all.entries)
                    if (e.key.startsWith('custom:') &&
                        _inputs.containsKey(jsonEncode([e.key, null])))
                      e.key: e.value,
                },
              'pairs': [
                for (var i = 0; i < _newKeys.length; i++)
                  [_newKeys[i].text, _newValues[i].text],
              ],
            })
          : null;
      _writeDraft(value);
      if (dirty != _hasDraft || _draftError != null) {
        setState(() {
          _hasDraft = dirty;
          _draftError = null;
        });
      }
    } on FormatException catch (error) {
      setState(() => _draftError = error.message);
    } catch (_) {
      setState(() => _draftError = '本机草稿保存失败，请先复制内容或保存记录后再退出。');
    }
  }

  void _chooseKind(String kind) {
    setState(() {
      _kind = kind;
      if (kind != 'note') _lastTemplate = kind;
      if (kind == 'new' && _newKeys.isEmpty) _addPair();
    });
    _saveDraft();
  }

  Future<void> _discardDraft() async {
    final discard = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('确定丢弃草稿？'),
        content: const Text('只清除这次未保存的输入，已保存的实验不受影响。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('返回'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('确认丢弃'),
          ),
        ],
      ),
    );
    if (!mounted || discard != true) return;
    try {
      _writeDraft(null);
      if (_pending == null || widget.detachedKey != null) {
        Navigator.pop(context, false);
      } else {
        setState(() {
          _pending = null;
          _draftError = null;
        });
      }
    } on FormatException catch (error) {
      setState(() => _draftError = error.message);
    } catch (_) {
      setState(() => _draftError = '草稿未能清除，请检查本机存储。');
    }
  }

  Future<void> _copyPreview(String text) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) setState(() => _draftError = null);
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('已复制草稿内容')));
    } catch (_) {
      if (mounted) setState(() => _draftError = '复制失败，可长按下方文字选取内容。');
    }
  }

  Future<void> _saveAsNote(String preview, DateTime? time) async {
    final target = await chooseDraftDestination(
      context,
      widget.store,
      content: '随记',
    );
    if (!mounted || target == null) return;
    setState(() => _busy = true);
    try {
      _checkDraft();
      final note = LabStep(title: '草稿恢复', note: preview, time: time);
      await widget.store.save(
        target.edit(steps: [...target.allSteps, note], done: false),
      );
      _finish();
    } catch (e) {
      if (mounted)
        setState(() {
          _busy = false;
          _draftError = e is FormatException ? e.message : '另存失败，草稿仍保留。$e';
        });
    }
  }

  Widget _resumeDraft(String raw) {
    VoidCallback? resume;
    String? warning;
    String preview;
    DateTime? noteTime;
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final kind = data['kind'] as String;
      final last = data['lastTemplate'] as String;
      final values = Map<String, String>.from(data['inputs']);
      // A legacy draft without sample IDs predates the current card selection.
      final scope = List<String>.from(
        data['scope'] ?? widget.step?.sampleIds ?? initialSampleScope(_record),
      );
      final restoredLinks = <String, _Link>{};
      if (data['links'] != null) {
        for (final item in data['links'] as List) {
          final p = LabSample.fromJson(item['sample']);
          restoredLinks[p.label] = (sample: p, prior: item['prior'] as String?);
        }
      }
      final labels = List<String>.from(data['scopeLabels'] ?? const []);
      final unmeasured = data['unmeasured'] as bool? ?? _initialNotMeasured;
      final manualRepeat = data['manualRepeat'] as bool? ?? false;
      final time = data['time'] == null
          ? _originalTime
          : DateTime.parse(data['time'] as String).toLocal();
      noteTime = time;
      final rows = [
        for (final row in data['pairs'] as List)
          (row[0] as String, row[1] as String),
      ];
      const names = {
        'title': '实验名称',
        'sample': '样品编号',
        'otherSamples': '其他样品编号',
        'batch': '批次',
        'purpose': '实验目的',
        'conclusion': '实验结论',
        'project': '所属项目',
        'material': '材料',
        'step': '步骤名称',
        'firstNote': '第一条记录',
        'customTitle': '模板名称',
        'metric': '指标',
        'method': '方法',
        'point': '测点',
        'repeat': '重复序号',
        'value': '原始读数',
        'unit': '单位',
      };
      // Template fields can change independently of this experiment's revision.
      final templates = _all;
      final oldTemplates =
          data['templates'] as Map<String, dynamic>? ?? const {};
      var missingField = false;
      String caption(String key) {
        if (names.containsKey(key)) return names[key]!;
        final field = jsonDecode(key) as List;
        final type = field.first as String;
        final options = templates[type];
        final original = oldTemplates[type] as List?;
        if (original != null && !listEquals(original, options)) {
          missingField = true;
        }
        if (type == 'measurement') return '测量备注';
        if (type != 'note' &&
            type != 'new' &&
            (options == null ||
                (field.last != null &&
                    !options.skip(1).contains(field.last)))) {
          missingField = true;
        }
        final template =
            original?.first ??
            options?.first ??
            (type == 'new'
                ? '自定义模板'
                : type == 'note'
                ? '随记'
                : widget.step?.title ?? type);
        return '$template · ${field.last ?? "观察"}';
      }

      preview = [
        if (data['source'] case final String source) '原实验　$source',
        if (data.containsKey('scopeLabels'))
          '适用样品　' + (labels.isEmpty ? '待确认' : labels.join('、')),
        for (final choice in restoredLinks.values)
          '样品　' +
              choice.sample.label +
              ' · 档案 ' +
              choice.sample.id.substring(0, 8),
        if (unmeasured) '原始读数　未测',
        if (time != null) '时间　${_timestamp(time)}',
        for (final e in values.entries)
          if (e.value.isNotEmpty) '${caption(e.key)}　${e.value}',
        for (final pair in rows) '${pair.$1}　${pair.$2}',
      ].join(String.fromCharCode(10));
      if (widget.detachedKey != null) {
        warning = '原实验或步骤已移除。可复制内容或另存为随记。';
      } else if (data['revision'] != widget.record?.revision) {
        warning = '原实验已更新。请核对最新记录，可复制内容或另存为随记。';
      } else if (!widget.experiment &&
          (scope.any((id) => !_record!.participants.any((p) => p.id == id)) ||
              (kind == 'measurement') != _measurement)) {
        warning = '样品或记录类型已变更，请先复制草稿内容。';
      } else if (!widget.experiment &&
          !_measurement &&
          widget.step == null &&
          (missingField ||
              (kind != 'note' &&
                  kind != 'new' &&
                  !templates.containsKey(kind)))) {
        warning = '原模板已变更，请先复制草稿内容。';
      } else {
        resume = () {
          try {
            _checkDraft();
          } catch (_) {
            setState(() => _draftError = '草稿已变化或读取失败，请重新打开草稿箱。');
            return;
          }
          setState(() {
            _kind = kind;
            _scope = scope;
            _notMeasured = unmeasured;
            _manualRepeat = manualRepeat;
            if (data['links'] != null) {
              _links
                ..clear()
                ..addAll(restoredLinks);
              _changedLinks = true;
            }
            _enteredTime = time;
            _lastTemplate = last == 'new' || _all.containsKey(last)
                ? last
                : 'coat';
            for (final e in values.entries) {
              _get(e.key).text = e.value;
            }
            for (final pair in rows) {
              _addPair();
              _newKeys.last.text = pair.$1;
              _newValues.last.text = pair.$2;
            }
            _pending = null;
            _hasDraft = true;
          });
        };
      }
    } catch (_) {
      warning = '草稿未能完整读取，请先复制以下内容。';
      preview = raw;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('本机有未保存的草稿', style: TextStyle(fontWeight: FontWeight.w600)),
        if (warning != null) Text(warning),
        const SizedBox(height: 10),
        if (resume != null)
          FilledButton(onPressed: resume, child: const Text('继续填写')),
        Wrap(
          children: [
            TextButton(
              onPressed: _busy ? null : () => _copyPreview(preview),
              child: const Text('复制内容'),
            ),
            if (preview.trim().isNotEmpty)
              TextButton(
                onPressed: _busy ? null : () => _saveAsNote(preview, noteTime),
                child: const Text('另存为随记'),
              ),
            TextButton(
              onPressed: _busy ? null : _discardDraft,
              child: const Text('丢弃草稿'),
            ),
          ],
        ),
        const Divider(),
        SelectableText(preview),
      ],
    );
  }

  @override
  void dispose() {
    _scroll.dispose();
    for (final c in [..._inputs.values, ..._newKeys, ..._newValues]) {
      c.dispose();
    }
    super.dispose();
  }

  Widget _input(
    String key,
    String caption, {
    String? hint,
    int lines = 1,
    TextEditingController? controller,
  }) => Padding(
    padding: const EdgeInsets.only(top: 13),
    child: TextField(
      controller: controller ?? _get(key),
      onChanged: (_) {
        if (widget.experiment && ['sample', 'otherSamples'].contains(key))
          setState(() {});
        if (_measurement) {
          if (key == 'repeat') _manualRepeat = true;
          if (['metric', 'method', 'point'].contains(key)) _updateRepeat();
        }
        _saveDraft();
      },
      minLines: lines,
      maxLines: lines == 1 ? 1 : 6,
      maxLength: lines == 1 ? 100 : 10000,
      textInputAction: lines == 1
          ? TextInputAction.next
          : TextInputAction.newline,
      decoration: InputDecoration(
        labelText: caption,
        hintText: hint,
        counterText: '',
        alignLabelWithHint: true,
      ),
    ),
  );

  void _addPair() {
    _newKeys.add(TextEditingController());
    _newValues.add(TextEditingController());
  }

  String _timestamp(DateTime time) =>
      time.toLocal().toString().substring(0, 16);

  void _setTime(DateTime? time) {
    setState(() => _enteredTime = time);
    _saveDraft();
  }

  Future<void> _pickTime() async {
    FocusScope.of(context).unfocus();
    final now = DateTime.now();
    final current = _enteredTime?.toLocal() ?? now;
    final date = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(current.year < 1900 ? current.year : 1900),
      lastDate: current.isAfter(now) ? current : now,
      helpText: widget.experiment ? '实验日期' : '步骤日期',
    );
    if (!mounted || date == null) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(current),
      helpText: widget.experiment ? '实验时间' : '步骤时间',
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (!mounted || time == null) return;
    _setTime(DateTime(date.year, date.month, date.day, time.hour, time.minute));
  }

  Widget _timePicker() => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: const Icon(Icons.schedule),
    title: Text(widget.experiment ? '实验时间' : '步骤时间'),
    subtitle: Text(
      _enteredTime == null ? '保存时自动记录' : _timestamp(_enteredTime!),
    ),
    onTap: _busy ? null : _pickTime,
    trailing: _enteredTime != _originalTime
        ? IconButton(
            onPressed: _busy ? null : () => _setTime(_originalTime),
            icon: const Icon(Icons.undo),
            tooltip: '还原时间',
          )
        : const Icon(Icons.chevron_right),
  );

  Widget _additionalFields(
    String title,
    List<String> names,
    List<Widget> children,
  ) => ExpansionTile(
    tilePadding: EdgeInsets.zero,
    childrenPadding: const EdgeInsets.only(bottom: 8),
    initiallyExpanded: names.any((s) => _value(s).isNotEmpty),
    title: Text(title, style: Theme.of(context).textTheme.bodyMedium),
    children: children,
  );

  Widget _customFields() => Column(
    children: [
      _input('customTitle', '模板名称', hint: '如 四探针测量'),
      for (var i = 0; i < _newKeys.length; i++)
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(child: _input('', '参数与单位', controller: _newKeys[i])),
            const SizedBox(width: 8),
            Expanded(child: _input('', '本次实测值', controller: _newValues[i])),
            IconButton(
              tooltip: '删除此行',
              onPressed: () {
                setState(() {
                  _newKeys.removeAt(i).dispose();
                  _newValues.removeAt(i).dispose();
                });
                _saveDraft();
              },
              icon: const Icon(Icons.remove_circle_outline),
            ),
          ],
        ),
      TextButton.icon(
        onPressed: () {
          setState(_addPair);
          _saveDraft();
        },
        icon: const Icon(Icons.add),
        label: const Text('添加参数'),
      ),
      const Text('模板只保留字段名称，实测值保存在本次记录。', style: TextStyle(fontSize: 12)),
    ],
  );
  List<String> get _labels {
    final primary = _value('sample');
    return [
      primary,
      ..._value('otherSamples')
          .split(_separators)
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty && s != primary)
          .toSet(),
    ];
  }

  void _assignSample(String? previous, LabSample sample) {
    if (_busy) return;
    final labels = _labels;
    final old =
        previous ?? (labels.contains(sample.label) ? sample.label : null);
    if (labels.any(
      (name) =>
          name != old &&
          (name == sample.label || _links[name]?.sample.id == sample.id),
    )) {
      setState(() => _draftError = '这片样品或编号已在本次实验中，请核对后再选择。');
      return;
    }
    if ((old == null ? labels.first.isNotEmpty : labels.indexOf(old) > 0) &&
        sample.label.contains(_separators)) {
      setState(() => _draftError = '附加编号不能包含分隔符，请将它放在主样品栏。');
      return;
    }
    setState(() {
      _draftError = null;
      final source = _links.remove(old);
      if (old != null && labels.contains(old)) {
        labels[labels.indexOf(old)] = sample.label;
      } else if (labels.first.isEmpty) {
        labels[0] = sample.label;
        if (_value('material').isEmpty) _get('material').text = sample.material;
        if (_value('batch').isEmpty) _get('batch').text = sample.batch;
      } else {
        labels.add(sample.label);
      }
      _get('sample').text = labels.first;
      _get('otherSamples').text = labels.skip(1).join('、');
      _links[sample.label] = (sample: sample, prior: source?.prior);
      _changedLinks = true;
    });
    _saveDraft();
  }

  void _selectScope(List<String> ids) {
    if (_busy) return;
    setState(() {
      _scope = ids;
      _manualRepeat = false;
      if (_measurement) _updateRepeat();
    });
    _saveDraft();
  }

  Iterable<int> get _otherRepeats sync* {
    if (_scope.length != 1) return;
    for (final step in _record!.steps) {
      final m = step.reading;
      if (m != null &&
          step.id != widget.step?.id &&
          step.sampleIds.single == _scope.single &&
          m.metric == _value('metric') &&
          m.method == _value('method') &&
          m.point == _value('point')) {
        yield m.repeat;
      }
    }
  }

  void _updateRepeat() {
    if (_manualRepeat || widget.step != null) return;
    var next = 1;
    for (final n in _otherRepeats) {
      if (n >= next && n < 0x7fffffffffffffff) next = n + 1;
    }
    _get('repeat').text = next.toString();
  }

  Future<void> _saveMeasurement(LabRecord record, bool again) async {
    final original = widget.step;
    if (_scope.length != 1) throw const FormatException('请选择本次测量的一片样品。');
    final metric = _value('metric'),
        method = _value('method'),
        point = _value('point'),
        unit = _value('unit'),
        raw = _value('value');
    if (metric.isEmpty || method.isEmpty || point.isEmpty || unit.isEmpty) {
      throw const FormatException('请填写指标、方法、测点和单位。');
    }
    final repeat = int.tryParse(_value('repeat'), radix: 10);
    if (repeat == null || repeat < 1)
      throw const FormatException('重复序号需要填写正整数。');
    if (_otherRepeats.contains(repeat)) {
      throw const FormatException('该样品在同一测点已有这个重复序号，请核对或使用下一个序号。');
    }
    if (_notMeasured && raw.isNotEmpty) {
      throw const FormatException('已有读数，请清除读数或取消未测。');
    }
    if (!_notMeasured && double.tryParse(raw)?.isFinite != true) {
      throw const FormatException('请填写有效读数，零值请填 0。未测时请勾选「此测点未测」。');
    }
    final measurement = LabReading(
      metric: metric,
      method: method,
      point: point,
      repeat: repeat,
      value: raw,
      unit: unit,
    );
    final step = LabStep(
      id: original?.id,
      extra: original?.extra ?? const {},
      fileNotes: original?.fileNotes ?? const {},
      sampleNotes: original?.sampleNotes ?? const {},
      kind: 'measurement',
      title: metric,
      reading: measurement,
      time: _enteredTime,
      enteredAt: original?.enteredAt,
      sourceFile: original?.sourceFile,
      note: _value(_field(null)),
      files: original?.files ?? const [],
      sampleIds: _scope,
    );
    final updated = original == null
        ? record.edit(steps: [...record.allSteps, step], done: false)
        : record.edit(
            steps: [
              for (final s in record.allSteps) s.id == original.id ? step : s,
            ],
          );
    await widget.store.save(updated);
    if (!again || !mounted) {
      _finish();
      return;
    }
    try {
      _writeDraft(null);
    } catch (_) {
      _finish();
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _continued = updated;
      _lastMeasurement =
          '已保存　' +
          updated.scopeLabel(step) +
          ' · ' +
          point +
          ' · 第 ' +
          repeat.toString() +
          ' 次 · ' +
          measurement.display;
      _get('value').clear();
      _get(_field(null)).clear();
      _initialScope = _scope;
      _initialNotMeasured = _notMeasured = false;
      _manualRepeat = false;
      _enteredTime = null;
      _updateRepeat();
      _initial = _filled;
      _busy = false;
      _hasDraft = false;
      _draftError = null;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  List<String> get _keys {
    final step = widget.step;
    if (step == null) return _all[_kind]?.skip(1).toList() ?? [];
    return [
      if (step.kind == 'process' && !step.fields.containsKey('实际参数')) '实际参数',
      ...step.fields.keys,
    ];
  }

  Future<void> _submit({bool again = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final r = _record, store = widget.store;
    try {
      _checkDraft();
      if (widget.step != null &&
          !r!.steps.any(
            (s) =>
                s.id == widget.step!.id &&
                jsonEncode(s.toJson()) == jsonEncode(widget.step!.toJson()),
          )) {
        throw const FormatException('原步骤已更新，请核对后重新打开。');
      }
      if (widget.experiment) {
        final t = _value('title'),
            sample = _value('sample'),
            project = _value('project').isEmpty ? '未分类' : _value('project'),
            material = _value('material');
        if (t.isEmpty || sample.isEmpty)
          throw const FormatException('请填写实验名称和样品编号。');
        final batch = _value('batch');
        final participants = <LabSample>[];
        final catalog = {for (final p in store.sampleCatalog) p.id: p};
        for (final label in _labels) {
          final choice = _links[label];
          final p = choice?.sample;
          if (p == null) {
            participants.add(
              LabSample(label: label, batch: batch, material: material),
            );
          } else {
            // A shared physical specimen keeps its own provenance even if
            // this experiment belongs to a different process batch.
            final current = r?.participants
                .where((v) => v.id == p.id)
                .firstOrNull;
            if (current != null) {
              participants.add(
                p.edit(
                  batch: current.batch == r!.batch ? batch : p.batch,
                  material: current.material == r.material
                      ? material
                      : p.material,
                ),
              );
            } else if (catalog.containsKey(p.id)) {
              participants.add(p);
            } else {
              participants.add(p.edit(batch: batch, material: material));
            }
          }
        }
        if (participants.map((p) => p.id).toSet().length !=
            participants.length) {
          throw const FormatException('同一片样品不能以两个编号参加同一次实验。');
        }
        final steps = r == null
            ? <LabStep>[]
            : await _confirmSampleChanges(context, r, participants, _links);
        if (!mounted) return;
        if (steps == null) {
          setState(() => _busy = false);
          return;
        }
        final firstNote = _value('firstNote');
        final created = _enteredTime ?? DateTime.now();
        if (r == null && firstNote.isNotEmpty) {
          final ids = participants.length == 1
              ? [participants.single.id]
              : await chooseStepSamples(
                  context,
                  LabRecord(title: t, participants: participants),
                );
          if (!mounted) return;
          if (ids == null) {
            setState(() => _busy = false);
            return;
          }
          steps.add(
            LabStep(
              title: '现场随记',
              note: firstNote,
              sampleIds: ids,
              time: created,
            ),
          );
        }
        _checkDraft();
        await store.save(
          r == null
              ? LabRecord(
                  title: t,
                  steps: steps,
                  participants: participants,
                  batch: batch,
                  purpose: _value('purpose'),
                  conclusion: _value('conclusion'),
                  created: created,
                  project: project,
                  material: material,
                )
              : r.edit(
                  title: t,
                  participants: participants,
                  steps: steps,
                  batch: batch,
                  purpose: _value('purpose'),
                  conclusion: _value('conclusion'),
                  created: _enteredTime,
                  project: project,
                  material: material,
                ),
        );
      } else if (_measurement) {
        await _saveMeasurement(r!, again);
        return;
      } else {
        final original = widget.step;
        String title = _value('step'), kind = _kind;
        final note = _value(_field(null));
        final fields = <String, String>{};
        if (kind == 'new') {
          title = _value('customTitle');
          if (title.isEmpty ||
              availableTemplates(store).values.any((t) => t.first == title))
            throw const FormatException('请输入未使用的模板名称。');
          for (int i = 0; i < _newKeys.length; i++) {
            final key = _newKeys[i].text.trim();
            if (key.isEmpty || fields.containsKey(key))
              throw const FormatException('请填写不重复的参数名称。');
            fields[key] = _newValues[i].text.trim();
          }
          if (fields.isEmpty) throw const FormatException('请至少添加一个参数。');
          kind = 'custom:${newTemplateId()}';
        } else {
          if (original == null &&
              kind.startsWith('custom:') &&
              !listEquals(_all[kind], store.customTemplates[kind])) {
            throw const FormatException('原模板已变更，请先复制需要的内容，再重新打开模板库。');
          }
          if (original == null && _all.containsKey(kind))
            title = _all[kind]!.first;
          for (final key in _keys) {
            final value = _value(_field(key));
            if (original != null &&
                value.isEmpty &&
                !original.fields.containsKey(key))
              continue;
            fields[key] = value;
          }
        }
        // Older title-only steps may still need their sample scope confirmed.
        final titleOnly =
            original != null &&
            original.note.isEmpty &&
            !original.fields.values.any((s) => s.isNotEmpty);
        if (note.isEmpty &&
            !titleOnly &&
            !fields.values.any((s) => s.isNotEmpty) &&
            original?.files.isNotEmpty != true) {
          throw const FormatException('请填写观察内容或至少一个实测值。');
        }
        if (title.isEmpty) title = '现场随记';
        final item = LabStep(
          id: original?.id,
          extra: original?.extra ?? const {},
          fileNotes: original?.fileNotes ?? const {},
          sampleNotes: original?.sampleNotes ?? const {},
          time: _enteredTime,
          title: title,
          kind: kind,
          note: note,
          fields: fields,
          files: original?.files ?? [],
          sampleIds: _scope,
          enteredAt: original?.enteredAt,
          sourceFile: original?.sourceFile,
        );
        if (original == null) {
          await store.save(r!.edit(steps: [...r.allSteps, item], done: false));
        } else {
          await store.save(
            r!.edit(
              steps: r.allSteps
                  .map((e) => e.id == original.id ? item : e)
                  .toList(),
            ),
          );
        }
      }
      _finish();
    } catch (e) {
      if (mounted)
        setState(() {
          _busy = false;
          _error = e is FormatException ? e.message : '保存失败，未清空输入。$e';
        });
    }
  }

  void _finish() {
    // Saving succeeded. Never offer a duplicate submission if cleanup fails.
    try {
      _writeDraft(null);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('记录已保存，未能清除旧草稿，请勿重复提交。')));
      }
    }
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final edit = widget.step != null, exp = widget.experiment;
    final heading = widget.detachedKey != null
        ? '查看草稿'
        : exp
        ? (widget.copyFrom != null
              ? '新建相似实验'
              : widget.record == null
              ? '新建实验'
              : '编辑实验')
        : _measurement
        ? (edit ? '更正读数' : '逐片测量')
        : (edit ? '编辑步骤' : '记一步');
    final projects = widget.store.records.map((r) => r.project).toSet().take(4);
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(21, 16, 21, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    heading,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: _busy ? null : () => Navigator.pop(context, false),
                  tooltip: '取消',
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            if (_draftError != null)
              Text(
                _draftError!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (_pending != null)
              _resumeDraft(_pending!)
            else ...[
              if (_hasDraft && _draftError == null)
                Row(
                  children: [
                    const Expanded(
                      child: Text('草稿已存本机', style: TextStyle(fontSize: 12)),
                    ),
                    TextButton(
                      onPressed: _busy ? null : _discardDraft,
                      child: const Text('丢弃草稿'),
                    ),
                  ],
                ),
              if (exp) ...[
                if (widget.copyFrom != null)
                  const Text('沿用原实验的名称、项目、材料和目的。请填写本次的样品编号。'),
                _input('title', '实验名称 *', hint: '如 SOI 光刻实验'),
                _input('sample', '样品编号 *', hint: '如 SOI-03'),
                if (widget.record == null)
                  _input(
                    'firstNote',
                    '第一条记录（选填）',
                    hint: '直接写下这次的操作或观察…',
                    lines: 2,
                  ),
                _additionalFields(
                  '更多样品与批次',
                  const ['otherSamples', 'batch'],
                  [
                    _input(
                      'otherSamples',
                      '其他样品编号',
                      hint: '逗号、顿号或换行分隔',
                      lines: 2,
                    ),
                    _input('batch', '批次', hint: '如 B-101'),
                  ],
                ),
                _SampleLinks(
                  store: widget.store,
                  labels: _labels,
                  links: _links,
                  batch: _value('batch'),
                  material: _value('material'),
                  assign: _assignSample,
                ),
                _input('project', '所属项目', hint: '如 PN 结器件制备'),
                if (projects.isNotEmpty)
                  Wrap(
                    spacing: 7,
                    children: [
                      for (final t in projects)
                        ActionChip(
                          label: Text(t),
                          onPressed: () {
                            _get('project').text = t;
                            _saveDraft();
                          },
                        ),
                    ],
                  ),
                _input('material', '材料', hint: '如 SOI、SOSiC'),
                _additionalFields(
                  '实验目的与结论',
                  const ['purpose', 'conclusion'],
                  [
                    _input('purpose', '实验目的', hint: '本次想验证什么？', lines: 2),
                    _input('conclusion', '实验结论', hint: '结果、原因及下一步', lines: 2),
                  ],
                ),
              ] else if (_measurement) ...[
                if (_lastMeasurement != null)
                  Text(
                    _lastMeasurement!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                if (edit && _record!.flow != null)
                  Text('关联样品 · ' + _record!.scopeLabel(widget.step!))
                else
                  SampleScopePicker(
                    record: _record!,
                    selected: _scope,
                    single: true,
                    onChanged: _selectScope,
                  ),
                _input('metric', '指标 *', hint: '如 膜厚'),
                _input('method', '方法 *', hint: '如 椭偏法'),
                _input('point', '测点 *', hint: '如 中心'),
                _input('repeat', '重复序号 *', hint: '同一测点的第几次测量'),
                if (!_notMeasured || _value('value').isNotEmpty)
                  _input('value', '原始读数 *', hint: '如 0、121.0 或 1.2e-3'),
                _input('unit', '单位 *', hint: '如 nm'),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _notMeasured,
                  title: const Text('此测点未测'),
                  subtitle: const Text('零值请填写 0。未测将保留空值。'),
                  onChanged: (v) {
                    setState(() => _notMeasured = v ?? false);
                    _saveDraft();
                  },
                ),
                _input(_field(null), '测量备注', lines: 2),
              ] else ...[
                if (!edit)
                  Text(
                    '保存到「${_record!.title}」',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                if (edit && _record!.flow != null)
                  Text(
                    '关联样品 · ' +
                        _record!.scopeLabel(widget.step!) +
                        (widget.step!.sampleIds.length > 1
                            ? '\n修改将同步到以上所有样品。'
                            : ''),
                  )
                else
                  SampleScopePicker(
                    record: _record!,
                    selected: _scope,
                    onChanged: _selectScope,
                  ),
                if (!edit) ...[
                  const SizedBox(height: 8),
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(value: false, label: Text('自由随记')),
                      ButtonSegment(value: true, label: Text('工艺模板')),
                    ],
                    selected: {_kind != 'note'},
                    onSelectionChanged: (s) =>
                        _chooseKind(s.first ? _lastTemplate : 'note'),
                  ),
                  if (_kind != 'note')
                    Padding(
                      padding: const EdgeInsets.only(top: 15),
                      child: DropdownButtonFormField<String>(
                        initialValue: _kind,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: '选择模板'),
                        items: [
                          for (final e in _all.entries)
                            DropdownMenuItem(
                              value: e.key,
                              child: Text(
                                e.value.first,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          const DropdownMenuItem(
                            value: 'new',
                            child: Text('＋ 自定义模板'),
                          ),
                        ],
                        onChanged: (v) => _chooseKind(v ?? 'coat'),
                      ),
                    ),
                ],
                if (edit || _kind == 'note')
                  _input('step', '步骤名称', hint: '现场随记'),
                if (_kind == 'new') _customFields(),
                for (final key in _keys)
                  _input(_field(key), key, lines: key == '实际参数' ? 2 : 1),
                _input(_field(null), '现场观察', hint: '记录现象、问题或临时调整…', lines: 3),
              ],
              _timePicker(),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              const SizedBox(height: 20),
              if (_measurement && !edit) ...[
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _submit(again: true),
                  icon: const Icon(Icons.add),
                  label: const Text('保存并继续测量'),
                ),
                const SizedBox(height: 8),
              ],
              FilledButton.icon(
                onPressed: _busy ? null : _submit,
                icon: const Icon(Icons.check, size: 19),
                label: Text(_busy ? '保存中…' : '保存记录'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
