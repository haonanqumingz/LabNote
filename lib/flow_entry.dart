import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';

import 'package:flutter/material.dart';

import 'lab_platform.dart';
import 'media.dart'
    show pickFlowPhotos, pasteFlowPhoto, previewFile, recordAudio;
import 'model.dart';
import 'flow.dart';
import 'flow_suggestions.dart';
import 'photo_time.dart';
import 'project_form.dart' show revealFieldError;
import 'windows_file_drop.dart';

Widget inlineFlowEntry(
  FlowWorkspace w,
  String id,
  FlowTask task,
  VoidCallback close,
) {
  final route = w.route(id);
  return _Entry(
    key: ValueKey((w.project, id, task.id, jsonEncode(task.recipe?.toJson()))),
    store: w.store,
    samples: [
      for (final s in w.samples)
        if (s.id == id || w.matchingTask(id, s.id, task) != null) s,
    ],
    sampleId: id,
    project: w.project,
    stage: route.plan!.stageOf(task.id).name,
    task: task.name,
    taskId: task.id,
    hint: [task.hint, task.notes].where((v) => v.isNotEmpty).join(' · '),
    preset: task.preset,
    noteOnly: false,
    repair: false,
    previous: route.events
        .where((e) => e.link.task == task.id && e.isProcess)
        .lastOrNull
        ?.step,
    draftKey: flowDraftKey(w.project, id, task.id),
    inlineDone: (entries) async {
      if (entries != null) {
        await w.append(id, entries, task: task);
        clearFlowEntryDraft(w.store, entries.first.id);
      }
      close();
    },
  );
}

Widget inlineRecordedEntry(FlowWorkspace w, String sampleId, FlowEvent event) {
  final step = event.step;
  return _Entry(
    key: ValueKey(('actual', sampleId, step.id)),
    store: w.store,
    samples: [w.samples.firstWhere((s) => s.id == sampleId)],
    sampleId: sampleId,
    project: w.project,
    stage: event.link.stage,
    task: step.title,
    hint: '',
    preset: {...step.fields}
      ..remove('实际参数')
      ..remove('异常'),
    noteOnly: false,
    repair: false,
    previous: null,
    draftKey: flowDraftKey(w.project, sampleId, 'actual:' + event.key),
    existing: event,
  );
}

/// Compose a process (or note) and its per-sample readings. The caller binds the
/// returned steps to the plan and saves them together in a single revision.
typedef ExploreStep =
    Future<void> Function(
      FlowTask task,
      Set<String> samples,
      List<LabStep> entries,
    );

typedef AdditionEntry = ({
  AdditionSummary summary,
  Future<void> Function(LabStep, Set<String>) save,
});

Future<List<LabStep>?> composeFlowEntry(
  BuildContext context,
  LabStore store, {
  required List<LabSample> samples,
  required String sampleId,
  String project = '',
  String stage = '',
  String task = '',
  String taskId = '',
  String hint = '',
  Map<String, String> preset = const {},
  bool noteOnly = false,
  bool repair = false,
  LabStep? previous,
  ExploreStep? explore,
  AdditionEntry? addition,
}) {
  if (!samples.any((s) => s.id == sampleId)) {
    throw const FormatException('当前样品已不在可记录的范围内，请重新选择。');
  }
  final editor = _Entry(
    store: store,
    samples: samples,
    sampleId: sampleId,
    project: project,
    stage: stage,
    task: task,
    hint: hint,
    preset: preset,
    noteOnly: noteOnly,
    repair: repair,
    previous: previous,
    explore: explore,
    addition: addition,
    draftKey:
        'flow.' +
        jsonEncode([
          project,
          sampleId,
          taskId.isNotEmpty ? taskId : [stage, task],
          noteOnly,
          repair,
        ]),
  );
  if (MediaQuery.sizeOf(context).width < 620) {
    return showModalBottomSheet<List<LabStep>>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      enableDrag: false,
      isDismissible: false,
      builder: (c) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(c).bottom),
        child: editor,
      ),
    );
  }
  return showDialog<List<LabStep>>(
    context: context,
    barrierDismissible: false,
    builder: (_) => Dialog(child: SizedBox(width: 570, child: editor)),
  );
}

/// A dialog can close before an actual database write fails. Clear only the
/// matching submission after the caller has successfully saved the record.
void clearFlowEntryDraft(LabStore store, String stepId) {
  for (final draft in store.drafts.entries) {
    if (!draft.key.startsWith('flow.')) continue;
    try {
      final data = jsonDecode(draft.value);
      if (data is Map && data['submitted'] == stepId) {
        store.writeDraft(draft.key, null);
        return;
      }
    } on FormatException {
      // An unrelated unreadable draft must not prevent cleanup of this one.
    }
  }
}

class _Entry extends StatefulWidget {
  final FlowEvent? existing;
  final String taskId;
  final AdditionEntry? addition;
  final ExploreStep? explore;
  final Future<void> Function(List<LabStep>?)? inlineDone;
  final Map<String, String> preset;
  final LabStore store;
  final List<LabSample> samples;
  final String sampleId, project, stage, task, hint, draftKey;
  final bool noteOnly, repair;
  final LabStep? previous;
  const _Entry({
    super.key,
    this.inlineDone,
    this.existing,
    this.taskId = '',
    this.addition,
    this.explore,
    required this.store,
    required this.samples,
    required this.sampleId,
    required this.project,
    required this.stage,
    required this.task,
    required this.hint,
    required this.preset,
    required this.noteOnly,
    required this.repair,
    required this.previous,
    required this.draftKey,
  });

  @override
  State<_Entry> createState() => _EntryState();
}

class _EntryState extends State<_Entry> with WindowsFileDrop {
  bool get _inline => widget.inlineDone != null || widget.existing != null;
  LabStep? _base;
  Timer? _timer;
  bool _dirty = false;
  String? _conflict;
  bool _saving = false;
  void _schedule() {
    if (widget.existing == null || _conflict != null || _draftError != null)
      return;
    _dirty = true;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 450), _flush);
  }

  Future<void> _flush({bool closing = false}) async {
    if (!mounted ||
        !_dirty ||
        _saving ||
        _busy ||
        _conflict != null ||
        _draftError != null ||
        _recording != null)
      return;
    if (_time != null && _time!.isAfter(DateTime.now())) {
      if (!closing) setState(() => _error = '实际时间不能晚于现在。');
      return;
    }
    _timer?.cancel();
    final base = _base!;
    final store = widget.store;
    final draft = widget.draftKey;
    final event = widget.existing!;
    final rec = store.records.where((r) => r.id == event.record.id).firstOrNull;
    final step = rec?.steps.where((s) => s.id == base.id).firstOrNull;
    if (rec == null ||
        step == null ||
        step.inherited ||
        step.sampleIds.length != 1 ||
        !step.sampleIds.contains(widget.sampleId) ||
        jsonEncode(step.toJson()) != jsonEncode(base.toJson())) {
      if (!closing) setState(() => _conflict = '原记录已变化，未覆盖新数据，本机输入已保留。');
      return;
    }
    final next = LabStep.fromJson({
      ...base.toJson(),
      'note': _field('note').text,
      'time': (_time ?? base.time).toUtc().toIso8601String(),
      'fields': {
        ...base.fields,
        for (final f in _fields.entries)
          if (f.key.startsWith('preset:') &&
              (base.fields.containsKey(f.key.substring(7)) ||
                  f.value.text.isNotEmpty))
            f.key.substring(7): f.value.text,
        if (base.fields.containsKey('实际参数') || _value('actual').isNotEmpty)
          '实际参数': _field('actual').text,
      },
      'files': _files.toList(),
      'fileNotes': {for (final file in _files) file: _value('caption:$file')},
    });
    _dirty = false;
    _saving = true;
    try {
      final before = store.readDraft(draft);
      // A card may be collapsed while Flutter is rebuilding the sheet.
      if (closing) await Future<void>.microtask(() {});
      if (jsonEncode(base.toJson()) != jsonEncode(next.toJson())) {
        await store.save(
          rec.edit(
            steps: [for (final s in rec.allSteps) s.id == next.id ? next : s],
          ),
        );
        _base = next;
      }
      if (!_dirty && store.readDraft(draft) == before)
        store.writeDraft(draft, null);
      if (mounted)
        setState(() {
          _hasDraft = _dirty;
          _error = null;
        });
    } catch (e) {
      if (mounted)
        setState(() {
          _dirty = true;
          _error = '未保存更正，已保留本机输入。$e';
        });
    } finally {
      _saving = false;
    }
  }

  static final _manualDay = Expando<DateTime>();
  final _photoTimes = <String, DateTime>{};
  final _paramRows = <int>[0];
  final _rowKeys = <int, GlobalKey>{};
  final _titleKey = GlobalKey();
  bool _showParamIssues = false, _checkTitle = false;
  int _nextRow = 1;
  final _fields = <String, TextEditingController>{};
  final _focus = <String, FocusNode>{};
  late final _suggestions = FlowSuggestions(widget.store);
  final _chosen = <String>{};
  final _files = <String>{};
  DateTime? _time;
  String? _error, _draftError, _recording;
  bool _warning = false, _busy = false, _hasDraft = false, _restored = false;
  bool _readingsOpen = false;
  final _sum = <String>{};
  String get _action => widget.addition != null
      ? '补做一次（累加）'
      : widget.noteOnly
      ? '现场随记'
      : widget.repair
      ? '记录补救措施'
      : widget.previous != null
      ? '记录重做步骤'
      : '记录工艺';
  late final String _origin = [
    widget.project,
    widget.samples.firstWhere((s) => s.id == widget.sampleId).label,
    widget.stage,
    widget.task,
    _action,
  ].where((v) => v.isNotEmpty).join(' · ');

  TextEditingController _field(String key) =>
      _fields.putIfAbsent(key, () => TextEditingController());
  String _value(String key) => _fields[key]?.text.trim() ?? '';
  List<LabSample> get _samples =>
      widget.samples.where((s) => _chosen.contains(s.id)).toList();
  bool get _hasReading => [
    'metric',
    'unit',
    'point',
    'method',
    ..._chosen,
  ].any((key) => _value(key).isNotEmpty);

  @override
  void initState() {
    super.initState();
    _chosen.add(widget.sampleId);
    _sum.addAll(widget.addition?.summary.defaults ?? const <String>{});
    final raw = widget.store.readDraft(widget.draftKey);
    _base = widget.existing?.step;
    if (_base case final base?) {
      if (raw == null) {
        _time = base.time;
        _files.addAll(base.files);
        for (final f in base.files)
          _field('caption:$f').text = base.fileNotes[f] ?? '';
        _field('note').text = base.note;
        _field('actual').text = base.fields['实际参数'] ?? '';
      }
    }
    if (raw == null) {
      for (final e in widget.preset.entries) {
        _field('preset:' + e.key).text = e.value;
      }
      return;
    }
    try {
      final draft = jsonDecode(raw) as Map;
      // The app could have exited after saving but before clearing the draft.
      final submitted = draft['submitted'];
      if (submitted != null &&
          widget.store.records.any(
            (r) => r.allSteps.any((s) => s.id == submitted),
          )) {
        widget.store.writeDraft(widget.draftKey, null);
        return;
      }
      if (_base != null && draft['original'] != jsonEncode(_base!.toJson())) {
        _conflict = '这条记录在其他地方修改过，已保留未提交的本机输入。';
        return;
      }
      final data = Map<String, String>.from(draft['text']);
      if (widget.addition != null && draft['sumFields'] is List) {
        _sum
          ..clear()
          ..addAll(List<String>.from(draft['sumFields']));
      }
      if (widget.explore != null && draft['paramRows'] is List) {
        _paramRows
          ..clear()
          ..addAll(List<int>.from(draft['paramRows']));
        for (final row in _paramRows) {
          if (row >= _nextRow) _nextRow = row + 1;
        }
      }
      final files = Set<String>.from(draft['files']);
      for (final file in files) {
        widget.store.mediaPath(file);
      }
      final ids = Set<String>.from(draft['samples']);
      _time = DateTime.tryParse(draft['time'] ?? '')?.toLocal();
      _warning = draft['warning'] == true;
      _chosen.addAll(widget.samples.map((s) => s.id).where(ids.contains));
      if (!_chosen.containsAll(ids)) {
        _error = '部分样品已不适用，请核对本次记录的样品。';
      }
      _files.addAll(files);
      if (LabPlatform.current.desktop ||
          LabPlatform.current == LabPlatform.android) {
        for (final name in files) {
          _suggestPhotoTime(name);
        }
      }
      _recording = draft['recording'] as String?;
      for (final entry in data.entries) {
        _field(entry.key).text = entry.value;
      }
      _readingsOpen = _hasReading;
      _hasDraft = _restored = true;
      _schedule();
    } catch (_) {
      _draftError = '原草稿无法读取，已保留原文。';
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    if (_dirty) unawaited(_flush(closing: true));
    for (final node in _focus.values) {
      node.dispose();
    }
    for (final field in _fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  void _draft([String? submitted]) {
    if (_conflict != null || (_draftError != null && !_hasDraft)) return;
    _hasDraft = true;
    try {
      widget.store.writeDraft(
        widget.draftKey,
        jsonEncode({
          'origin': _origin,
          if (_base != null) 'original': jsonEncode(_base!.toJson()),
          if (widget.addition != null) 'sumFields': _sum.toList(),
          if (widget.explore != null) 'paramRows': _paramRows,
          'labels': {for (final s in _samples) s.id: s.label},
          'text': {
            for (final e in _fields.entries)
              if (e.value.text.isNotEmpty || e.key.startsWith('preset:'))
                e.key: e.value.text,
          },
          'samples': _chosen.toList(),
          'time': _time?.toUtc().toIso8601String(),
          'warning': _warning,
          'files': _files.toList(),
          if (_recording != null) 'recording': _recording,
          if (submitted != null) 'submitted': submitted,
        }),
      );
      _draftError = null;
    } catch (_) {
      _draftError = '本机草稿写入失败，请先保存记录或检查存储空间。';
    }
  }

  void _change(VoidCallback mutation) => setState(() {
    _error = null;
    mutation();
    _draft();
    _schedule();
  });

  Future<void> _discard() async {
    final discard = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('放弃本次记录？'),
        content: const Text('这份本机草稿将被删除，已保存的记录不受影响。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('继续填写'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('放弃草稿'),
          ),
        ],
      ),
    );
    if (discard != true || !mounted) return;
    try {
      widget.store.writeDraft(widget.draftKey, null);
      await _finish(null);
    } catch (_) {
      setState(() => _error = '清除草稿失败，请稍后重试。');
    }
  }

  Future<void> _pickTime({DateTime? reuse}) async {
    FocusScope.of(context).unfocus();
    final now = DateTime.now();
    final current = _time ?? now;
    final day =
        reuse ??
        await showDatePicker(
          context: context,
          initialDate: current,
          firstDate: DateTime(1900),
          lastDate: current.isAfter(now) ? current : now,
          helpText: '实际日期',
        );
    if (!mounted || day == null) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(current),
      helpText: '实际时间',
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (!mounted || time == null) return;
    if (LabPlatform.current.desktop ||
        LabPlatform.current == LabPlatform.android)
      _manualDay[widget.store] = day;
    _change(
      () => _time = DateTime(
        day.year,
        day.month,
        day.day,
        time.hour,
        time.minute,
      ),
    );
  }

  Future<void> _suggestPhotoTime(String name) async {
    final value = await photoTime(widget.store.mediaFile(name));
    if (mounted &&
        _files.contains(name) &&
        value != null &&
        !value.isAfter(DateTime.now())) {
      setState(() => _photoTimes[name] = value);
    }
  }

  void _onPhoto(String name) {
    if (!mounted) return;
    _change(() => _files.add(name));
    if (LabPlatform.current.desktop ||
        LabPlatform.current == LabPlatform.android)
      _suggestPhotoTime(name);
  }

  @override
  Future<void> onFilesDropped(List<String> paths) => _photos(dropped: paths);

  Future<void> _photos({bool camera = false, List<String>? dropped}) async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    setState(() => _busy = true);
    final android = LabPlatform.current == LabPlatform.android;
    final empty = !_hasDraft;
    try {
      if (android) {
        _draft();
        if (_draftError != null) return;
      }
      await pickFlowPhotos(
        widget.store,
        widget.draftKey,
        camera: camera,
        onAdded: _onPhoto,
        dropped: dropped,
      );
      if (android && mounted && !_dirty && empty && _files.isEmpty) {
        widget.store.writeDraft(widget.draftKey, null);
        _hasDraft = false;
      }
    } catch (e) {
      if (mounted) setState(() => _error = '无法添加照片，请检查文件和访问权限。$e');
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        if (_dirty) _schedule();
      }
    }
  }

  Future<void> _paste() async {
    setState(() => _busy = true);
    try {
      final name = await pasteFlowPhoto(widget.store);
      _onPhoto(name);
    } catch (e) {
      if (mounted)
        setState(
          () => _error = e is FormatException ? e.message : '粘贴失败，请使用添加照片。',
        );
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        if (_dirty) _schedule();
      }
    }
  }

  Future<void> _record() async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    _timer?.cancel();
    final empty = !_hasDraft;
    try {
      setState(_draft);
      if (_draftError != null) return;
      await recordAudio(
        context,
        widget.store,
        entry: (
          key: widget.draftKey,
          label: [
            widget.project,
            _samples.map((s) => s.label).join('、'),
            widget.stage,
            widget.task,
            _action,
          ].where((s) => s.isNotEmpty).join(' · '),
          samples: _chosen.toList(),
        ),
      );
      if (!mounted) return;
      final raw = widget.store.readDraft(widget.draftKey);
      if (raw == null) throw StateError('样品草稿已变化，请重新打开。');
      final draft = jsonDecode(raw) as Map;
      final recordings = draft['recording'] as String?;
      final files = List<String>.from(draft['files']);
      final clear = empty && recordings == null && files.isEmpty;
      if (clear) widget.store.writeDraft(widget.draftKey, null);
      setState(() {
        _recording = recordings;
        _files.addAll(files);
        _hasDraft = !clear;
        _error = null;
        if (!clear && widget.existing != null) _dirty = true;
      });
    } catch (e) {
      if (mounted) setState(() => _error = '录音未添加，请检查草稿。$e');
    } finally {
      if (mounted && _dirty) _schedule();
    }
  }

  List<LabStep> _readings(DateTime time) {
    if (!_hasReading) return [];
    final metric = _value('metric'),
        unit = _value('unit'),
        point = _value('point'),
        method = _value('method');
    if (metric.isEmpty || unit.isEmpty) {
      throw const FormatException('附加读数需要填写指标和单位。');
    }
    final next = <String, int>{};
    for (final record in widget.store.records) {
      if (widget.project.isNotEmpty && record.project != widget.project)
        continue;
      for (final step in record.steps) {
        final r = step.reading;
        if (r != null &&
            r.metric == metric &&
            r.point == point &&
            r.method == method) {
          final id = step.sampleIds.single;
          if (r.repeat >= (next[id] ?? 1)) next[id] = r.repeat + 1;
        }
      }
    }
    return _samples.map((s) {
      final raw = _value(s.id);
      if (double.tryParse(raw)?.isFinite != true) {
        throw FormatException('请填写 ' + s.label + ' 的有效读数，零值请填 0。');
      }
      return LabStep(
        kind: 'measurement',
        title: metric,
        time: time,
        sampleIds: [s.id],
        reading: LabReading(
          metric: metric,
          unit: unit,
          point: point,
          method: method,
          repeat: next[s.id] ?? 1,
          value: raw,
        ),
      );
    }).toList();
  }

  Future<void> _finish(List<LabStep>? steps) async {
    if (widget.inlineDone != null) {
      await widget.inlineDone!(steps);
    } else {
      Navigator.pop(context, steps);
    }
  }

  List<FlowParam> get _exploreParams => [
    for (final i in _paramRows)
      FlowParam(
        _value('temp-$i-name'),
        _value('temp-$i-value'),
        _value('temp-$i-unit'),
      ),
  ];

  Future<void> _save({bool asNote = false, bool pending = false}) async {
    if (_recording != null) {
      setState(() => _error = '有一段未完成的录音，请先点「恢复录音」核对。');
      return;
    }
    FocusScope.of(context).unfocus();
    final rows = widget.explore == null ? const <FlowParam>[] : _exploreParams;
    if (widget.explore != null) {
      final issues = FlowParam.nameErrors(rows, ignoreBlank: true);
      final missingTitle = !asNote && _value('title').isEmpty;
      if (missingTitle || issues.isNotEmpty) {
        setState(() {
          _showParamIssues = true;
          _checkTitle = !asNote;
          _error = null;
        });
        revealFieldError(
          missingTitle ? _titleKey : _rowKeys[_paramRows[issues.keys.first]]!,
        );
        return;
      }
    }
    setState(() => _busy = true);
    try {
      final note = widget.noteOnly || asNote;
      final title = widget.task.isEmpty || widget.repair
          ? _value('title')
          : widget.task;
      final actual = _value('actual'), text = _value('note');
      final sampleNotes = {
        for (final s in _samples)
          if (_value('sample-note:${s.id}').isNotEmpty)
            s.id: _value('sample-note:${s.id}'),
      };
      final temporary = widget.explore == null
          ? null
          : FlowTask(
              name: title,
              equipment: _value('equipment'),
              params: rows.where((p) => !p.isBlank).toList(),
              hint: pending ? actual : '',
              note: pending ? text : '',
            );
      final values = {
        ...?temporary?.preset,
        for (final e in _fields.entries)
          if (e.key.startsWith('preset:') &&
              (widget.addition == null || e.value.text.trim().isNotEmpty) &&
              (!note ||
                  widget.preset[e.key.substring(7)] != e.value.text.trim()))
            e.key.substring(7): e.value.text.trim(),
      };
      if (pending) {
        if (sampleNotes.isNotEmpty) {
          throw const FormatException('单片备注会随本次记录保存。如需仅添加待做步骤，请先清空单片备注。');
        }
        if (_hasReading || _warning || _time != null || _files.isNotEmpty) {
          throw const FormatException('已有附件、读数、异常或实际时间，请完成并记录，或保留草稿后继续。');
        }
        await widget.explore!(temporary!, _chosen, const []);
        widget.store.writeDraft(widget.draftKey, null);
        if (mounted) await _finish(null);
        return;
      }
      final time = _time ?? DateTime.now();
      if (time.isAfter(DateTime.now())) {
        throw const FormatException('实际时间不能晚于现在。');
      }
      if (!note && title.isEmpty) throw const FormatException('请填写工艺名称。');
      if (asNote && _hasReading) {
        throw const FormatException('附加读数需随工艺保存，请先清空读数再改存为随记。');
      }
      final readings = note ? <LabStep>[] : _readings(time);
      if ((!_inline || note) &&
          (temporary == null || note) &&
          !values.values.any((v) => v.isNotEmpty) &&
          actual.isEmpty &&
          text.isEmpty &&
          sampleNotes.isEmpty &&
          readings.isEmpty &&
          _files.isEmpty) {
        throw FormatException(note ? '请填写随记或添加附件。' : '请填写实际参数或本次完成情况。');
      }
      for (final file in _files) {
        if (!await widget.store.mediaIsValid(file)) {
          throw const FormatException('附件丢失或损坏，请重新添加或移除该附件。');
        }
      }
      if (!mounted) return;
      final first = LabStep(
        title: note ? (title.isEmpty ? '现场随记' : '$title · 随记') : title,
        kind: note ? 'note' : 'process',
        note: text,
        sampleNotes: sampleNotes,
        time: time,
        sampleIds: _chosen.toList(),
        files: _files.toList(),
        fileNotes: {for (final f in _files) f: _value('caption:$f')},
        fields: {
          ...values,
          if (actual.isNotEmpty) '实际参数': actual,
          if (_warning) '异常': '待处理',
        },
      );
      _draft(first.id);
      if (widget.addition case final addition?) {
        await addition.save(first, _sum);
        clearFlowEntryDraft(widget.store, first.id);
        if (mounted) await _finish(null);
        return;
      }
      if (temporary != null && !note) {
        await widget.explore!(temporary, _chosen, [first, ...readings]);
        clearFlowEntryDraft(widget.store, first.id);
        if (mounted) await _finish(null);
        return;
      }
      await _finish([first, ...readings]);
    } on FormatException catch (e) {
      if (mounted)
        setState(() {
          _error = e.message;
          _busy = false;
        });
    } catch (e) {
      if (mounted)
        setState(() {
          _error = '请检查记录后重试。$e';
          _busy = false;
        });
    }
  }

  Widget _additionalField(String key, AdditionSummary summary) {
    final base = summary.base.fields[key];
    final text = _value('preset:$key');
    final checked = _sum.contains(key);
    final preview = checked && text.isNotEmpty
        ? summary.preview(key, text)
        : null;
    return Row(
      children: [
        Expanded(
          child: _input(
            'preset:$key',
            '$key · 原值 ${base ?? "未填"}',
            hint: checked ? '仅填本次新增量' : '本次实际值（选填）',
          ),
        ),
        if (AdditionSummary.numeric(base)) ...[
          const SizedBox(width: 8),
          FilterChip(
            label: Text(preview == null ? '累计' : '累计 $preview'),
            selected: checked,
            onSelected: (yes) => _change(() {
              if (yes) {
                _sum.add(key);
              } else {
                _sum.remove(key);
              }
            }),
          ),
        ],
      ],
    );
  }

  Widget _input(
    String key,
    String label, {
    String? hint,
    int lines = 1,
    bool number = false,
    SuggestionKind? suggest,
    String? issue,
  }) {
    final decoration = InputDecoration(
      labelText: label,
      errorText: issue,
      errorMaxLines: 8,
      hintText: hint,
      border: const OutlineInputBorder(),
      alignLabelWithHint: true,
    );
    if (LabPlatform.current.desktop && suggest != null) {
      return suggestedField(
        suggestions: _suggestions,
        kind: suggest,
        fieldKey: ValueKey('flow-$key'),
        controller: _field(key),
        focusNode: _focus.putIfAbsent(key, FocusNode.new),
        decoration: decoration,
        onChanged: (_) => _change(() {}),
      );
    }
    return TextField(
      key: ValueKey('flow-$key'),
      controller: _field(key),
      minLines: lines,
      maxLines: lines == 1 ? 1 : lines + 3,
      keyboardType: number
          ? const TextInputType.numberWithOptions(signed: true, decimal: true)
          : null,
      decoration: decoration,
      onChanged: (_) => _change(() {}),
    );
  }

  Widget _owners() {
    final all = _chosen.length == widget.samples.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(child: Text('适用样品')),
            if (widget.samples.length > 1)
              TextButton(
                onPressed: () => _change(() {
                  if (all) {
                    _chosen.retainAll([widget.sampleId]);
                  } else {
                    _chosen.addAll(widget.samples.map((s) => s.id));
                  }
                }),
                child: Text(all ? '仅当前样品' : '全选'),
              ),
          ],
        ),
        Wrap(
          spacing: 8,
          children: [
            for (final s in widget.samples)
              FilterChip(
                label: Text(s.label, overflow: TextOverflow.ellipsis),
                tooltip: s.id == widget.sampleId ? '当前样品' : s.label,
                selected: _chosen.contains(s.id),
                onSelected: s.id == widget.sampleId
                    ? null
                    : (v) => _change(() {
                        if (v) {
                          _chosen.add(s.id);
                        } else {
                          _chosen.remove(s.id);
                        }
                      }),
              ),
          ],
        ),
      ],
    );
  }

  Widget _readingFields() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.straighten_outlined),
        title: Text(_hasReading ? '附加读数' : '附加读数（选填）'),
        trailing: Icon(_readingsOpen ? Icons.expand_less : Icons.expand_more),
        onTap: () => setState(() => _readingsOpen = !_readingsOpen),
      ),
      if (_readingsOpen)
        Column(
          spacing: 12,
          children: [
            Row(
              spacing: 10,
              children: [
                Expanded(flex: 3, child: _input('metric', '指标', hint: '如膜厚')),
                Expanded(
                  flex: 2,
                  child: _input(
                    'unit',
                    '单位',
                    hint: '如 nm',
                    suggest: SuggestionKind.unit,
                  ),
                ),
              ],
            ),
            for (final s in _samples)
              _input(s.id, s.label + ' · 读数', number: true),
            _input('point', '测点或位置（选填）', hint: '如中心'),
            _input('method', '测量方法（选填）', hint: '如台阶仪'),
          ],
        ),
    ],
  );

  Widget _attachments(List<String> photos) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      if (LabPlatform.current.mobile)
        OutlinedButton.icon(
          onPressed: () => _photos(camera: true),
          icon: const Icon(Icons.camera_alt_outlined),
          label: const Text('拍照'),
        ),
      OutlinedButton.icon(
        onPressed: _photos,
        icon: const Icon(Icons.add_photo_alternate_outlined),
        label: const Text('添加照片'),
      ),
      if (LabPlatform.current == LabPlatform.android ||
          LabPlatform.current.desktop)
        OutlinedButton.icon(
          onPressed: _paste,
          icon: const Icon(Icons.content_paste),
          label: const Text('粘贴图片'),
        ),
      if (LabPlatform.current.mobile)
        OutlinedButton.icon(
          onPressed: _record,
          icon: const Icon(Icons.mic_none_outlined),
          label: Text(_recording == null ? '录音' : '恢复录音'),
        ),
      for (final (i, audio) in _files.where(isAudioFile).indexed)
        InputChip(
          avatar: const Icon(Icons.play_arrow_rounded),
          label: Text('试听录音 ${i + 1}'),
          onPressed: () => previewFile(context, widget.store, audio),
          deleteButtonTooltipMessage: '移除录音',
          onDeleted: () => _change(() => _files.remove(audio)),
        ),
      for (final (index, file) in photos.indexed)
        SizedBox(
          width: 96,
          height: 80,
          child: Stack(
            fit: StackFit.expand,
            children: [
              InkWell(
                onTap: () => previewFile(context, widget.store, file),
                child: Image.file(
                  widget.store.mediaFile(file),
                  semanticLabel: '预览照片',
                  fit: BoxFit.cover,
                  cacheWidth: 260,
                  errorBuilder: (_, _, _) =>
                      const Icon(Icons.broken_image_outlined),
                ),
              ),
              if (_photoTimes.isNotEmpty && photos.length > 1)
                Positioned(
                  bottom: 3,
                  left: 3,
                  child: IgnorePointer(
                    child: CircleAvatar(
                      radius: 10,
                      backgroundColor: Colors.black87,
                      foregroundColor: Colors.white,
                      child: Text(
                        '${index + 1}',
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                ),
              Align(
                alignment: Alignment.topRight,
                child: IconButton.filledTonal(
                  tooltip: '移除照片',
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () => _change(() {
                    _files.remove(file);
                    _photoTimes.remove(file);
                  }),
                ),
              ),
            ],
          ),
        ),
    ],
  );

  Widget _cardFields(List<String> photos) {
    final actual = widget.existing != null;
    final error = _conflict ?? _draftError ?? _error;
    final keys = {
      ...widget.preset.keys,
      ..._fields.keys
          .where((k) => k.startsWith('preset:'))
          .map((k) => k.substring(7)),
    }..remove('设备');
    final wide = MediaQuery.sizeOf(context).width >= 680;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): () {
          if (actual) {
            _flush();
          } else {
            _change(() {});
          }
        },
        const SingleActivator(LogicalKeyboardKey.enter, control: true): () {
          if (actual) {
            _flush();
          } else {
            _change(() {});
          }
        },
        if (LabPlatform.current.desktop)
          const SingleActivator(
            LogicalKeyboardKey.keyV,
            control: true,
          ): () async {
            final text = await Clipboard.getData(Clipboard.kTextPlain);
            if (!mounted) return;
            if (text?.text?.isNotEmpty == true) {
              final focus = FocusManager.instance.primaryFocus?.context;
              if (focus != null)
                Actions.maybeInvoke(
                  focus,
                  const PasteTextIntent(SelectionChangedCause.keyboard),
                );
            } else if (!_busy) {
              await _paste();
            }
          },
      },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [
            if (_conflict == null) ...[
              if (!actual && widget.samples.length > 1)
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: Text('适用样品 · ${_chosen.length} 片'),
                  children: [_owners()],
                ),
              if (!actual && widget.hint.isNotEmpty) Text(widget.hint),
              if (wide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _input(
                        'preset:设备',
                        '设备',
                        suggest: SuggestionKind.equipment,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(child: _input('actual', '实际参数或完成情况')),
                  ],
                )
              else ...[
                _input('preset:设备', '设备', suggest: SuggestionKind.equipment),
                _input('actual', '实际参数或完成情况', lines: 2),
              ],
              for (final key in keys) _input('preset:$key', key),
              _input(
                'note',
                _chosen.length > 1 ? '共同备注（选填）' : '备注（选填）',
                lines: 2,
              ),
              if (!actual && _chosen.length > 1)
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: const Text('单片备注（选填）'),
                  children: [
                    for (final s in _samples)
                      KeyedSubtree(
                        key: ValueKey(('sample-note', s.id)),
                        child: _input(
                          'sample-note:${s.id}',
                          '${s.label} · 单片备注',
                          lines: 2,
                        ),
                      ),
                  ],
                ),
              _attachments(photos),
              if (LabPlatform.current.desktop)
                for (final (i, file) in photos.indexed)
                  _input('caption:$file', '图 ${i + 1} 图注（选填）'),
              if (!actual) _readingFields(),
              if (!actual && _warning)
                CheckboxListTile(
                  title: const Text('发现异常，稍后处理'),
                  value: _warning,
                  onChanged: (v) => _change(() => _warning = v == true),
                ),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  TextButton.icon(
                    onPressed: _pickTime,
                    icon: const Icon(Icons.schedule, size: 17),
                    label: Text(
                      _time == null
                          ? '完成时记下时间'
                          : _time.toString().substring(0, 16),
                    ),
                  ),
                  for (final t in _photoTimes.values)
                    ActionChip(
                      label: Text('采用照片时间 ${t.toString().substring(0, 16)}'),
                      onPressed: () => _change(() => _time = t),
                    ),
                  if (!actual)
                    if (_manualDay[widget.store] case final last?)
                      ActionChip(
                        label: const Text('沿用上次日期'),
                        onPressed: () => _pickTime(reuse: last),
                      ),
                  if (!actual && _hasDraft)
                    IconButton(
                      tooltip: '放弃草稿',
                      onPressed: _discard,
                      icon: const Icon(Icons.delete_outline),
                    ),
                ],
              ),
            ],
            if (error != null)
              Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (_busy) const LinearProgressIndicator(),
            Row(
              children: [
                Expanded(
                  child: Text(
                    error != null
                        ? ''
                        : actual
                        ? (_dirty ? '保存中…' : '已自动保存')
                        : _hasDraft
                        ? '已自动保存到本机，完成后同步'
                        : '',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                if (!actual)
                  FilledButton(
                    key: ValueKey(('finish-task', widget.taskId)),
                    onPressed: _busy || _draftError != null ? null : _save,
                    child: const Text('完成'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final previous = widget.previous?.fields['实际参数'] ?? '';
    final time = _time;
    final lastDay =
        LabPlatform.current.desktop ||
            LabPlatform.current == LabPlatform.android
        ? _manualDay[widget.store]
        : null;
    final reuseDay = DateUtils.isSameDay(lastDay, time ?? DateTime.now())
        ? null
        : lastDay;
    final photos = _files.where((file) => !isAudioFile(file)).toList();
    if (_inline) return _cardFields(photos);
    final issues = _showParamIssues
        ? FlowParam.nameErrors(_exploreParams, ignoreBlank: true)
        : const <int, String>{};
    final error = _error ?? _draftError;
    return PopScope(
      canPop: !_busy && _draftError == null,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  child: IgnorePointer(
                    ignoring: _busy,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 12,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                _action,
                                style: Theme.of(context).textTheme.titleLarge,
                              ),
                            ),
                            if (_hasDraft || _draftError != null)
                              IconButton(
                                icon: const Icon(Icons.delete_outline),
                                tooltip: '放弃草稿',
                                onPressed: _discard,
                              ),
                          ],
                        ),
                        if (_restored) const Text('已恢复上次未保存的本机草稿，请核对后保存。'),
                        if (widget.project.isNotEmpty ||
                            widget.stage.isNotEmpty ||
                            widget.task.isNotEmpty)
                          Text(
                            [
                              widget.project,
                              widget.stage,
                              widget.task,
                            ].where((s) => s.isNotEmpty).join('  ›  '),
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        if (widget.hint.isNotEmpty)
                          Text('计划要求 · ' + widget.hint),
                        _owners(),
                        if (widget.noteOnly)
                          const Text('随记只追加履历，不推进工艺进度。')
                        else ...[
                          if (widget.task.isEmpty || widget.repair)
                            KeyedSubtree(
                              key: _titleKey,
                              child: _input(
                                'title',
                                '工艺名称',
                                hint: '如匀胶、去胶清洗',
                                issue: _checkTitle && _value('title').isEmpty
                                    ? '请填写工艺名称'
                                    : null,
                              ),
                            ),
                          if (widget.explore != null) ...[
                            _input(
                              'equipment',
                              '设备（选填）',
                              hint: '如匀胶机 #1',
                              suggest: SuggestionKind.equipment,
                            ),
                            for (final (position, i) in _paramRows.indexed)
                              Row(
                                key: _rowKeys.putIfAbsent(i, GlobalKey.new),
                                crossAxisAlignment: CrossAxisAlignment.start,
                                spacing: 6,
                                children: [
                                  Expanded(
                                    flex: 4,
                                    child: _input(
                                      'temp-$i-name',
                                      '参数名',
                                      issue: issues[position],
                                      suggest: SuggestionKind.parameter,
                                    ),
                                  ),
                                  Expanded(
                                    flex: 3,
                                    child: _input('temp-$i-value', '数值'),
                                  ),
                                  Expanded(
                                    flex: 3,
                                    child: _input(
                                      'temp-$i-unit',
                                      '单位',
                                      suggest: SuggestionKind.unit,
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: '移除参数',
                                    icon: const Icon(Icons.close),
                                    onPressed: () => _change(() {
                                      _paramRows.remove(i);
                                      _rowKeys.remove(i);
                                      for (final k in [
                                        'name',
                                        'value',
                                        'unit',
                                      ]) {
                                        _fields.remove('temp-$i-$k')?.dispose();
                                        _focus.remove('temp-$i-$k')?.dispose();
                                      }
                                    }),
                                  ),
                                ],
                              ),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton.icon(
                                icon: const Icon(Icons.add),
                                label: const Text('添加参数'),
                                onPressed: () =>
                                    _change(() => _paramRows.add(_nextRow++)),
                              ),
                            ),
                          ],
                          if (widget.repair) ...[
                            Wrap(
                              spacing: 6,
                              children: [
                                for (final name in ['去胶清洗', '去胶', '表面检查'])
                                  ActionChip(
                                    label: Text(name),
                                    onPressed: () => _change(
                                      () => _field('title').text = name,
                                    ),
                                  ),
                              ],
                            ),
                            const Text('补救措施按实际时间追加，保留下一步待重做的步骤。'),
                          ],
                          if (previous.isNotEmpty) ...[
                            Text('上次 · $previous'),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton.icon(
                                onPressed: () => _change(
                                  () => _field('actual').text = previous,
                                ),
                                icon: const Icon(Icons.content_copy, size: 18),
                                label: const Text('带入上次参数'),
                              ),
                            ),
                          ],
                          if (widget.addition case final addition?) ...[
                            if (addition.summary.steps.isNotEmpty)
                              Text(addition.summary.label),
                            const Text(
                              '仅填写本次新增量。勾选「累计」的同单位数值会相加，其他参数单独保留。只记在当前样品，进度不变。',
                            ),
                          ] else if (widget.preset.isNotEmpty)
                            const Text('已带入计划值，请核对实际参数'),
                          for (final key in {
                            ...widget.preset.keys,
                            ..._fields.keys
                                .where((s) => s.startsWith('preset:'))
                                .map((s) => s.substring(7)),
                          })
                            if (widget.addition case final addition?)
                              _additionalField(key, addition.summary)
                            else
                              _input(
                                'preset:' + key,
                                key,
                                suggest: key == '设备'
                                    ? SuggestionKind.equipment
                                    : null,
                              ),
                          _input(
                            'actual',
                            widget.explore == null
                                ? '实际参数或完成情况'
                                : '补充参数或操作说明（选填）',
                            hint: '填写实际值或操作结果',
                            lines: 2,
                          ),
                          if (widget.addition == null) _readingFields(),
                        ],
                        _input(
                          'note',
                          _chosen.length > 1
                              ? '共同备注（选填）'
                              : widget.noteOnly
                              ? '随记内容'
                              : '备注（选填）',
                          hint: '记录现象、备注或补充说明',
                          lines: widget.noteOnly ? 4 : 2,
                        ),
                        if (_chosen.length > 1 ||
                            _samples.any(
                              (s) => _value('sample-note:${s.id}').isNotEmpty,
                            ))
                          ExpansionTile(
                            tilePadding: EdgeInsets.zero,
                            title: const Text('单片备注（选填）'),
                            initiallyExpanded: _samples.any(
                              (s) => _value('sample-note:${s.id}').isNotEmpty,
                            ),
                            children: [
                              for (final s in _samples)
                                KeyedSubtree(
                                  key: ValueKey(('sample-note', s.id)),
                                  child: _input(
                                    'sample-note:${s.id}',
                                    '${s.label} · 单片备注',
                                    hint: '如炉管入口侧',
                                    lines: 2,
                                  ),
                                ),
                            ],
                          ),
                        _attachments(photos),
                        if (LabPlatform.current.desktop)
                          for (final (i, f) in photos.indexed)
                            _input(
                              'caption:$f',
                              '图 ${i + 1} 图注（选填）',
                              hint: '如中心区域 · 50×',
                            ),
                        if (dropsEnabled)
                          Text(
                            '可将照片拖入此窗口。',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        CheckboxListTile(
                          controlAffinity: ListTileControlAffinity.leading,
                          contentPadding: EdgeInsets.zero,
                          title: const Text('发现异常，稍后处理'),
                          value: _warning,
                          onChanged: (v) => _change(() => _warning = v == true),
                        ),
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.schedule),
                          title: const Text('实际时间'),
                          subtitle: Text(
                            time == null
                                ? '保存时自动记录'
                                : time.toString().substring(
                                    0,
                                    time.second != 0 ? 19 : 16,
                                  ),
                          ),
                          onTap: _pickTime,
                          trailing: time == null
                              ? const Icon(Icons.chevron_right)
                              : IconButton(
                                  tooltip: '还原时间',
                                  icon: const Icon(Icons.undo),
                                  onPressed: () => _change(() => _time = null),
                                ),
                        ),
                        if (_photoTimes.isNotEmpty || reuseDay != null)
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            children: [
                              if (reuseDay != null)
                                ActionChip(
                                  avatar: const Icon(Icons.history, size: 17),
                                  label: Text(
                                    '沿用上次日期 · ${reuseDay.toString().substring(0, 10)}',
                                  ),
                                  onPressed: () => _pickTime(reuse: reuseDay),
                                ),
                              for (final (index, name) in photos.indexed)
                                if (_photoTimes[name] case final taken?)
                                  ActionChip(
                                    avatar: const Icon(
                                      Icons.photo_outlined,
                                      size: 17,
                                    ),
                                    label: Text(
                                      '采用照片${photos.length > 1 ? " ${index + 1} " : ""}时间 · ${taken.toString().substring(0, 19)}',
                                      softWrap: true,
                                    ),
                                    onPressed: time == taken
                                        ? null
                                        : () => _change(() => _time = taken),
                                  ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              const Divider(),
              if (error != null)
                Text(
                  error,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              if (_busy) const LinearProgressIndicator(),
              if (widget.explore != null)
                const Text('追加到样品末尾的「探索工艺」。存为待做只加计划，完成时才记时间。'),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 4,
                children: [
                  TextButton(
                    onPressed: _busy
                        ? null
                        : _draftError != null
                        ? _discard
                        : () => _finish(null),
                    child: Text(
                      _draftError != null
                          ? '放弃'
                          : _hasDraft
                          ? '保留草稿'
                          : '取消',
                    ),
                  ),
                  if (!widget.noteOnly && widget.addition == null)
                    TextButton(
                      onPressed: _busy ? null : () => _save(asNote: true),
                      child: const Text('改存为随记'),
                    ),
                  if (widget.explore != null)
                    OutlinedButton(
                      onPressed: _busy ? null : () => _save(pending: true),
                      child: const Text('存为待做'),
                    ),
                  FilledButton(
                    onPressed: _busy ? null : _save,
                    child: Text(
                      widget.addition != null
                          ? '保存补做'
                          : widget.explore == null
                          ? '保存记录'
                          : '完成并记录',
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
