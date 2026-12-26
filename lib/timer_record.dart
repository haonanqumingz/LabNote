import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'model.dart';

String _time(Duration elapsed) => [
  elapsed.inHours,
  elapsed.inMinutes % 60,
  elapsed.inSeconds % 60,
].map((n) => n.toString().padLeft(2, '0')).join(':');

String _stamp(DateTime time) => time.toLocal().toString().split('.').first;

class _Draft {
  const _Draft(
    this.stepId,
    this.title,
    this.total,
    this.time,
    this.running,
    this.estimated,
  );
  final String stepId, title;
  final Duration total;
  // UTC start of this segment if running, or time of last pause otherwise.
  final DateTime time;
  final bool running, estimated;

  String encode() => jsonEncode({
    'step': stepId,
    'title': title,
    'us': total.inMicroseconds,
    'at': time.toUtc().toIso8601String(),
    'running': running,
    'estimated': estimated,
  });

  static _Draft? decode(String? text) {
    if (text == null) return null;
    try {
      final data = jsonDecode(text) as Map<String, dynamic>;
      final id = data['step'] as String, us = data['us'] as int;
      if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(id) || us < 0) return null;
      final date = DateTime.parse(data['at'] as String);
      if (!date.isUtc) return null;
      return _Draft(
        id,
        data['title'] as String,
        Duration(microseconds: us),
        date,
        data['running'] as bool,
        data['estimated'] as bool,
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  Duration? at(DateTime now) {
    if (!running) return total;
    final delta = now.difference(time);
    if (delta.isNegative ||
        total.inMicroseconds > 0x7fffffffffffffff - delta.inMicroseconds)
      return null;
    return total + delta;
  }
}

String timerDraftSummary(String raw) {
  final d = _Draft.decode(raw);
  if (d == null) return '无法读取计时草稿，原始内容已保留。';
  return d.title +
      ' · ' +
      (d.running ? '上次开始 ' + _stamp(d.time) : '已暂停 ' + _time(d.total));
}

Future<bool> _confirmDiscard(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('放弃这次计时？'),
        content: const Text('将清除本机未提交的计时，已保存的实验记录会保留。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('确认放弃'),
          ),
        ],
      ),
    ) ??
    false;

void _replace(LabStore store, String key, String? expected, String? next) {
  if (store.readDraft(key) != expected) throw StateError('计时已变化，请重新打开。');
  store.writeDraft(key, next);
}

Future<void> openTimerDraft(
  BuildContext context,
  LabStore store,
  String key,
) async {
  if (!key.startsWith('timer.')) return;
  final raw = store.readDraft(key);
  if (raw == null) return;
  final d = _Draft.decode(raw);
  final now = DateTime.now();
  final total = d?.at(now);
  final id = key.substring('timer.'.length);
  final message = [
    if (d == null) ...[
      '计时草稿无法读取，以下为原始内容。',
      raw,
    ] else ...[
      timerDraftSummary(raw),
      if (d.running) ...[
        '此前累计 ' + _time(d.total),
        total == null
            ? '设备时间异常，无法估算中断期间的时长。'
            : '截至 ' + _stamp(now) + ' 按设备时钟估算共 ' + _time(total) + '，请核对实际时长。',
      ] else if (d.estimated)
        '时长包含已核对的中断估算。',
    ],
    if (store.records.any((r) => r.id == id))
      '返回原实验的计时面板，可继续计时或提交结果。'
    else
      '原实验已删除。可复制信息自行核对，不会自动写入其他实验。',
  ].join('\n\n');
  await showDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('计时草稿'),
      scrollable: true,
      content: SelectableText(message),
      actions: [
        TextButton(
          onPressed: () async {
            if (!await _confirmDiscard(dialog) || !dialog.mounted) return;
            try {
              _replace(store, key, raw, null);
              Navigator.pop(dialog);
            } catch (_) {
              if (context.mounted)
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('未清除计时，请重新打开草稿箱检查。')),
                );
            }
          },
          child: const Text('放弃计时'),
        ),
        TextButton(
          onPressed: () async {
            try {
              await Clipboard.setData(ClipboardData(text: message));
              if (dialog.mounted) Navigator.pop(dialog);
              if (context.mounted)
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(const SnackBar(content: Text('已复制计时信息。')));
            } catch (_) {
              if (context.mounted)
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(const SnackBar(content: Text('请长按文字复制计时信息。')));
            }
          },
          child: const Text('复制'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('关闭'),
        ),
      ],
    ),
  );
}

// A stopwatch survives navigation within this shell. A new shell must ask
// before using wall-clock time for a segment that was never paused.
class TimerSessions {
  final _live = <String, ({String raw, Stopwatch watch})>{};

  void forget(String id) {
    _live.remove(id)?.watch.stop();
  }

  String label(LabStore store, String id) {
    try {
      final raw = store.readDraft('timer.' + id);
      if (raw == null) return '计时';
      if (_live[id]?.raw == raw) return '计时中';
      return _Draft.decode(raw)?.running == false ? '已暂停' : '待核对';
    } catch (_) {
      return '待核对';
    }
  }

  Future<bool> open(
    BuildContext context,
    LabStore store,
    LabRecord record,
  ) async {
    final key = 'timer.' + record.id;
    try {
      final raw = store.readDraft(key);
      final draft = _Draft.decode(raw);
      if (raw != null && draft == null) {
        await openTimerDraft(context, store, key);
        return false;
      }
      // A crash between saving the step and clearing its draft must not
      // produce a second step, even if the original is now in the trash.
      if (draft != null && record.allSteps.any((s) => s.id == draft.stepId)) {
        _replace(store, key, raw, null);
        forget(record.id);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('这次计时已提交过，无需重复记录。')));
        return false;
      }
      return await showModalBottomSheet<bool>(
            context: context,
            useSafeArea: true,
            showDragHandle: true,
            isScrollControlled: true,
            builder: (_) => _TimerSheet(
              store: store,
              record: record,
              raw: raw,
              sessions: this,
            ),
          ) ??
          false;
    } catch (_) {
      if (context.mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('打开本机计时失败，请重试。')));
      return false;
    }
  }
}

class _TimerSheet extends StatefulWidget {
  const _TimerSheet({
    required this.store,
    required this.record,
    required this.raw,
    required this.sessions,
  });
  final LabStore store;
  final LabRecord record;
  final String? raw;
  final TimerSessions sessions;

  @override
  State<_TimerSheet> createState() => _TimerSheetState();
}

class _TimerSheetState extends State<_TimerSheet> {
  String get _id => widget.record.id;
  String get _key => 'timer.' + _id;
  late String? _raw = widget.raw;
  late _Draft? _draft = _Draft.decode(_raw);
  final _opened = DateTime.now();
  Stopwatch? _watch;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final live = widget.sessions._live[_id];
    if (live != null && live.raw == _raw) _watch = live.watch;
  }

  Duration get _elapsed =>
      (_draft?.total ?? Duration.zero) + (_watch?.elapsed ?? Duration.zero);

  bool _persist(bool running, {Duration? recovered, bool estimate = false}) {
    if (widget.store.current?.id != _id) {
      setState(() => _error = '当前实验已切换，请返回原实验继续计时。');
      return false;
    }
    final draft = _Draft(
      _draft?.stepId ?? LabStep(title: '计时记录').id,
      _draft?.title ?? widget.record.title + ' · ' + widget.record.sampleLabel,
      recovered ?? _elapsed,
      estimate ? _opened : DateTime.now(),
      running,
      estimate || (_draft?.estimated ?? false),
    );
    final raw = draft.encode();
    try {
      _replace(widget.store, _key, _raw, raw);
    } catch (_) {
      setState(() => _error = '本机计时未更新，请重新打开检查。');
      return false;
    }
    widget.sessions.forget(_id);
    _watch = running ? (Stopwatch()..start()) : null;
    if (_watch != null) widget.sessions._live[_id] = (raw: raw, watch: _watch!);
    setState(() {
      _draft = draft;
      _raw = raw;
      _error = null;
    });
    return true;
  }

  Future<void> _discard() async {
    if (!await _confirmDiscard(context) || !mounted) return;
    try {
      _replace(widget.store, _key, _raw, null);
      widget.sessions.forget(_id);
      Navigator.pop(context);
    } catch (_) {
      setState(() => _error = '未清除计时，请重新打开检查。');
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    final current = widget.store.current;
    if (current == null || current.id != _id) {
      setState(() => _error = '当前实验已切换，请返回原实验继续计时。');
      return;
    }
    if (_elapsed.inSeconds < 1) {
      setState(() => _error = '请至少计时一秒。');
      return;
    }
    if (_watch != null && !_persist(false)) return;
    final d = _draft!;
    setState(() => _saving = true);
    try {
      if (widget.store.readDraft(_key) != _raw ||
          current.allSteps.any((s) => s.id == d.stepId)) {
        throw StateError('记录已更新，请重新打开计时。');
      }
      final step = LabStep(
        id: d.stepId,
        title: '计时记录',
        kind: 'timer',
        time: d.time.toLocal(),
        fields: {'时长': _time(d.total)},
        note: d.estimated ? '含按设备时钟估算的中断时长，已手动核对。' : '',
      );
      await widget.store.save(current.edit(steps: [...current.allSteps, step]));
    } catch (e) {
      if (mounted)
        setState(() {
          _saving = false;
          _error = '保存失败：$e';
        });
      return;
    }
    try {
      _replace(widget.store, _key, _raw, null);
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('计时已提交，请重新打开计时面板检查本机草稿。')));
    }
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final d = _draft;
    final running = _watch != null;
    final interrupted = d != null && d.running && !running;
    final estimate = interrupted ? d.at(_opened) : null;
    return PopScope(
      canPop: !_saving,
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 0, 22, 25),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                interrupted ? '计时中断，请核对时长' : '实验计时',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              Text(
                d?.title ??
                    widget.record.title + ' · ' + widget.record.sampleLabel,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              if (interrupted) ...[
                Text(
                  '此前累计 ' + _time(d.total) + '\n上次开始 ' + _stamp(d.time),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                Text(
                  estimate == null
                      ? '设备时间异常，无法估算中断期间的时长。'
                      : '截至 ' +
                            _stamp(_opened) +
                            '，按设备时钟估算共 ' +
                            _time(estimate) +
                            '。设备时间发生变化或实验已提前结束时，估算可能有误。',
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: estimate == null
                      ? null
                      : () => _persist(
                          false,
                          recovered: estimate,
                          estimate: true,
                        ),
                  child: const Text('采用估算'),
                ),
                OutlinedButton(
                  onPressed: () => _persist(false, recovered: d.total),
                  child: const Text('仅保留此前累计'),
                ),
              ] else ...[
                StreamBuilder<int>(
                  stream: running
                      ? Stream.periodic(const Duration(seconds: 1), (i) => i)
                      : null,
                  builder: (_, _) => FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      _time(_elapsed),
                      style: const TextStyle(
                        fontSize: 46,
                        letterSpacing: 2,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  d?.estimated == true ? '含已核对的中断估算时长。' : '计时草稿仅存本机。中断后请核对时长。',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _saving ? null : () => _persist(!running),
                        child: Text(
                          running
                              ? '暂停'
                              : d == null
                              ? '开始'
                              : '继续',
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton(
                        onPressed: _saving ? null : _save,
                        child: const Text('记入实验'),
                      ),
                    ),
                  ],
                ),
              ],
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              if (d != null)
                TextButton(
                  onPressed: _saving ? null : _discard,
                  child: const Text('放弃计时'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
