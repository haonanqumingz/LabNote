import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:record/record.dart';

import 'draft_destination.dart';
import 'lab_platform.dart';
import 'harmony_media.dart';
import 'model.dart';
import 'sample_picker.dart';

part 'photos.dart';

void _notice(BuildContext context, String text) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
}

File _pending(LabStore store) => File(p.join(store.rootPath, '.camera-target'));
bool _picking = false;

// The clipboard is accessed only after the user explicitly presses Paste.
Future<String> pasteFlowPhoto(LabStore store) async {
  const empty = FormatException('剪贴板没有可用图片，请复制图片后重试或选择添加照片。');
  File? file;
  Directory? scratch;
  try {
    if (LabPlatform.current == LabPlatform.android) {
      final path = await const MethodChannel(
        'org.labnote/clipboard',
      ).invokeMethod<String>('image');
      if (path == null || !p.basename(path).startsWith('labnote-paste-'))
        throw empty;
      file = File(path);
    } else if (Platform.isWindows) {
      scratch = await Directory.systemTemp.createTemp('labnote-paste-');
      file = File(p.join(scratch.path, 'clipboard.png'));
      final process = await Process.run(
        p.join(
          Platform.environment['SystemRoot']!,
          'System32',
          'WindowsPowerShell',
          'v1.0',
          'powershell.exe',
        ),
        [
          '-NoProfile',
          '-NonInteractive',
          '-STA',
          '-Command',
          r'''
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
$picture = [Windows.Forms.Clipboard]::GetImage()
if (!$picture) {exit 1}
try {$picture.Save($env:LABNOTE_PASTE, [Drawing.Imaging.ImageFormat]::Png)}
finally {$picture.Dispose()}
''',
        ],
        environment: {'LABNOTE_PASTE': file.path},
      );
      if (process.exitCode != 0) throw empty;
    } else {
      throw empty;
    }
    await _checkPhoto(file);
    return await store.importFile(file);
  } finally {
    if (file != null && await file.exists()) await file.delete();
    if (scratch != null) await scratch.delete();
  }
}

Future<void> _checkPhoto(File file) async {
  final ext = p.extension(file.path).toLowerCase();
  if (!const [
    '.jpg',
    '.jpeg',
    '.png',
    '.webp',
    '.heif',
    '.heic',
    '.gif',
    '.bmp',
  ].contains(ext)) {
    throw const FormatException('图片格式不支持，请选择 JPEG、PNG、HEIF 或 WebP 文件。');
  }
  if (await file.length() == 0) throw const FormatException('图片文件为空');
}

Future<void> _attachPhoto(LabStore store, String id, XFile photo) async {
  if (!store.records.any((r) => r.id == id)) throw StateError('未找到原实验');
  final file = File(photo.path);
  await _checkPhoto(file);
  final name = await store.importFile(file);
  await store.addStep(
    LabStep(title: '照片记录', kind: 'photo', files: [name]),
    recordId: id,
  );
}

/// Attach picks to the pending form. Android can stop the process while the
/// external picker is open, so record its destination before launching it.
Future<void> pickFlowPhotos(
  LabStore store,
  String draftKey, {
  required bool camera,
  required void Function(String) onAdded,
  List<String>? dropped,
}) async {
  if (_picking) throw StateError('正在处理其他照片，请稍后再试。');
  final android = LabPlatform.current == LabPlatform.android;
  if (android &&
      (!draftKey.startsWith('flow.') || store.readDraft(draftKey) == null)) {
    throw StateError('本机草稿未保存，请检查存储空间。');
  }
  final pending = _pending(store);
  HarmonyCapture? capture;
  _picking = true;
  try {
    if (android) await pending.writeAsString(draftKey, flush: true);
    final List<File> files;
    if (dropped != null) {
      if (!LabPlatform.current.desktop)
        throw const FormatException('当前设备不支持拖放。');
      // Validate the whole drop before importing anything into the draft.
      files = dropped.map(File.new).toList();
      for (final file in files) {
        if (await FileSystemEntity.type(file.path, followLinks: false) !=
            FileSystemEntityType.file) {
          throw const FormatException('请拖入照片文件，文件夹请在保存后通过「关联文件」添加。');
        }
        await _checkPhoto(file);
      }
    } else if (LabPlatform.current == LabPlatform.harmony) {
      capture = await HarmonyCapture.pick(gallery: !camera);
      files = capture?.files ?? [];
    } else if (camera) {
      final photo = await ImagePicker().pickImage(
        source: ImageSource.camera,
        requestFullMetadata: false,
      );
      files = [if (photo != null) File(photo.path)];
    } else {
      final photos = await ImagePicker().pickMultiImage(
        requestFullMetadata: false,
      );
      files = [for (final photo in photos) File(photo.path)];
    }
    for (final file in files) {
      if (dropped == null) await _checkPhoto(file);
      onAdded(await store.importFile(file));
    }
  } finally {
    if (android) await _clearPending(pending);
    _picking = false;
    await capture?.release();
  }
}

/// Recovered photos belong to the original experiment or unsubmitted draft.
Future<void> recoverLostPhoto(BuildContext context, LabStore store) async {
  if (LabPlatform.current != LabPlatform.android || _picking) return;
  final pending = _pending(store);
  _picking = true;
  try {
    if (!await pending.exists()) return;
    final marker = await pending.readAsString();
    final result = await ImagePicker().retrieveLostData();
    if (result.exception != null) throw result.exception!;
    final files = result.files ?? [if (result.file != null) result.file!];
    if (files.isEmpty || !context.mounted) return;
    if (marker.startsWith('flow.')) {
      for (final photo in files) {
        final raw = store.readDraft(marker);
        if (raw == null) throw StateError('未找到原样品草稿，请重新选择照片。');
        final draft = jsonDecode(raw) as Map;
        if (draft['submitted'] != null) throw StateError('原草稿已提交，请核对后重新添加照片。');
        final file = File(photo.path);
        await _checkPhoto(file);
        final name = await store.importFile(file);
        if (store.readDraft(marker) != raw)
          throw StateError('原草稿已变化，请核对后重新添加照片。');
        draft['files'] = (Set<String>.from(draft['files'])..add(name)).toList();
        store.writeDraft(marker, jsonEncode(draft));
      }
      if (context.mounted) _notice(context, '照片已恢复至原样品草稿，请核对后保存。');
      return;
    }
    // Existing camera markers contain only the original experiment ID.
    if (marker.startsWith('gallery:')) {
      final id = marker.substring('gallery:'.length);
      final record = store.records.where((r) => r.id == id).firstOrNull;
      if (record == null) throw StateError('未找到原实验，请恢复实验后重新选择照片。');
      await _reviewPhotos(context, store, record, files);
      return;
    }
    for (final photo in files) {
      await _attachPhoto(store, marker, photo);
    }
    if (!result.isEmpty && context.mounted) {
      _notice(context, '已将上次拍摄的照片恢复到原实验。');
    }
  } catch (e) {
    if (context.mounted) _notice(context, '恢复照片失败：$e');
  } finally {
    await _clearPending(pending);
    _picking = false;
  }
}

Future<void> _clearPending(File file) async {
  try {
    if (await file.exists()) await file.delete();
  } on FileSystemException catch (e) {
    debugPrint('Cannot remove media staging file: ${e.osError}');
  }
}

Future<bool> importPhotos(
  BuildContext context,
  LabStore store, {
  String? sampleId,
}) => _pickPhotos(context, store, gallery: true, sampleId: sampleId);

Future<bool> capturePhoto(BuildContext context, LabStore store) =>
    _pickPhotos(context, store, gallery: false);

Future<bool> _pickPhotos(
  BuildContext context,
  LabStore store, {
  required bool gallery,
  String? sampleId,
}) async {
  final r = store.current;
  if (r == null || _picking) return false;
  _picking = true;
  final marker = _pending(store);
  HarmonyCapture? captured;
  try {
    final source = LabPlatform.current.mobile && !gallery
        ? await showModalBottomSheet<ImageSource>(
            context: context,
            showDragHandle: true,
            builder: (sheet) => SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    leading: const Icon(Icons.camera_alt_outlined),
                    title: const Text('拍照'),
                    onTap: () => Navigator.pop(sheet, ImageSource.camera),
                  ),
                  ListTile(
                    leading: const Icon(Icons.photo_library_outlined),
                    title: const Text('从相册选择'),
                    onTap: () => Navigator.pop(sheet, ImageSource.gallery),
                  ),
                  const SizedBox(height: 12),
                ],
              ),
            ),
          )
        : ImageSource.gallery;
    if (source == null) return false;
    if (LabPlatform.current == LabPlatform.harmony) {
      captured = await HarmonyCapture.pick(
        gallery: source == ImageSource.gallery,
      );
      if (captured == null || !context.mounted) return false;
      final picked = [for (final file in captured.files) XFile(file.path)];
      if (source == ImageSource.camera &&
          picked.length == 1 &&
          r.participants.length == 1) {
        if (!_activeRecord(store, r)) throw StateError('实验已变更，请重新选择。');
        await _attachPhoto(store, r.id, picked.single);
        return true;
      }
      return await _reviewPhotos(context, store, r, picked, sampleId: sampleId);
    }
    if (source == ImageSource.gallery) {
      if (LabPlatform.current == LabPlatform.android)
        await marker.writeAsString('gallery:' + r.id, flush: true);
      final photos = await ImagePicker().pickMultiImage(
        requestFullMetadata: false,
      );
      if (photos.isEmpty || !context.mounted) return false;
      return await _reviewPhotos(context, store, r, photos, sampleId: sampleId);
    }
    if (LabPlatform.current == LabPlatform.android)
      await marker.writeAsString(r.id, flush: true);
    final photo = await ImagePicker().pickImage(
      source: source,
      requestFullMetadata: false,
    );
    if (photo == null) return false;
    if (r.participants.length > 1 && context.mounted) {
      return await _reviewPhotos(context, store, r, [photo]);
    }
    await _attachPhoto(store, r.id, photo);
    return true;
  } on PlatformException catch (e) {
    if (context.mounted)
      _notice(context, '无法打开相机或相册，请检查设备权限。${e.message ?? e.code}');
    return false;
  } catch (e) {
    if (context.mounted) _notice(context, '照片未保存：$e');
    return false;
  } finally {
    await captured?.release();
    if (LabPlatform.current == LabPlatform.android) await _clearPending(marker);
    _picking = false;
  }
}

String _duration(Duration d) =>
    '${d.inMinutes.toString().padLeft(2, '0')}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

bool _audioBusy = false;
String _audioKey(LabRecord r) => 'audio.${r.id}';

// Standalone recordings have their own draft. In a sample form the marker
// and the final attachment belong to that exact form, never store.current.
Map<String, dynamic> _entryDraft(LabStore store, String key) {
  final raw = store.readDraft(key);
  if (raw == null) throw StateError('原样品草稿已移除。');
  final draft = jsonDecode(raw) as Map<String, dynamic>;
  if (draft['submitted'] != null) throw StateError('这份记录已提交，请重新打开。');
  return draft;
}

String? _markerFor(LabStore store, String key) => key.startsWith('flow.')
    ? _entryDraft(store, key)['recording'] as String?
    : store.readDraft(key);

void _updateAudioDraft(
  LabStore store,
  String key,
  String? marker, {
  String? file,
}) {
  if (!key.startsWith('flow.')) {
    store.writeDraft(key, marker);
    return;
  }
  final draft = _entryDraft(store, key);
  if (marker == null) {
    draft.remove('recording');
  } else {
    draft['recording'] = marker;
  }
  if (file != null) {
    draft['files'] = (Set<String>.from(draft['files'])..add(file)).toList();
  }
  store.writeDraft(key, jsonEncode(draft));
}

Future<bool> _confirmDiscardAudio(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('放弃这段录音？'),
        content: const Text('这段录音尚未记入实验，放弃后将无法恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('返回'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('放弃录音'),
          ),
        ],
      ),
    ) ??
    false;

enum _AudioAction { restore, saveAs, discard }

Future<void> openAudioDraft(
  BuildContext context,
  LabStore store,
  String key,
) async {
  if (!key.startsWith('audio.')) return;
  if (_audioBusy) {
    _notice(context, '请先完成当前录音操作。');
    return;
  }
  _audioBusy = true;
  try {
    final raw = store.readDraft(key);
    if (raw == null) return;
    final record = store.records.where((e) => _audioKey(e) == key).firstOrNull;
    await _reviewAudio(context, store, record, raw, key);
  } catch (e) {
    if (context.mounted) _notice(context, '未能处理录音，请重新检查草稿箱。$e');
  } finally {
    _audioBusy = false;
  }
}

// Check only app-created staging files linked to a particular experiment.
// An interrupted M4A container may be incomplete even if it contains bytes.
Future<bool> _reviewAudio(
  BuildContext context,
  LabStore store,
  LabRecord? r,
  String raw,
  String key,
) async {
  final inForm = key.startsWith('flow.');
  File? source;
  DateTime? started;
  int? seconds;
  String? original;
  List<String>? previousScope;
  try {
    final data = jsonDecode(raw);
    if (data is Map &&
        data['file'] is String &&
        RegExp(r'^recording-[0-9]+[.]m4a$').hasMatch(data['file'])) {
      if (data['source'] is String) original = data['source'];
      if (data['sampleIds'] is List)
        previousScope = List<String>.from(data['sampleIds']);
      final path = p.join(store.rootPath, data['file']);
      if (FileSystemEntity.typeSync(path, followLinks: false) ==
          FileSystemEntityType.file) {
        source = File(path);
      }
      started = DateTime.tryParse('${data["started"]}')?.toLocal();
      if (data['seconds'] is int && data['seconds'] >= 0)
        seconds = data['seconds'];
    }
  } on FormatException {
    // A corrupted marker can be dismissed without touching any unknown file.
  }
  final file = source, time = started;
  final available = file != null && file.lengthSync() > 0;
  final action = await showDialog<_AudioAction>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('发现未保存的录音'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (r != null)
            Text('${r.title} · ${r.sample}')
          else ...[
            if (original != null) Text(original),
            if (!inForm) const Text('原实验已移除，可将录音另存到其他实验。'),
          ],
          if (time != null) Text(time.toString().split('.').first),
          if (available) ...[
            const Text('录音可能不完整，请先试听。'),
            if (time == null && !inForm) const Text('原时间无效，另存将使用当前时间。'),
            TextButton.icon(
              onPressed: () => showDialog<void>(
                context: dialog,
                builder: (_) => _AudioPreview(file),
              ),
              icon: const Icon(Icons.play_arrow),
              label: const Text('试听'),
            ),
            if (!inForm)
              TextButton(
                onPressed: () => Navigator.pop(dialog, _AudioAction.saveAs),
                child: const Text('另存录音'),
              ),
          ] else
            const Text('未找到可读取的录音文件。可稍后重试，或放弃这段录音。'),
          TextButton(
            onPressed: () async {
              if (await _confirmDiscardAudio(dialog) && dialog.mounted) {
                Navigator.pop(dialog, _AudioAction.discard);
              }
            },
            child: const Text('放弃录音'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('稍后'),
        ),
        if (available && (inForm || time != null && r != null))
          FilledButton(
            onPressed: () => Navigator.pop(dialog, _AudioAction.restore),
            child: const Text('恢复录音'),
          ),
      ],
    ),
  );
  if (action == null || !context.mounted) return false;
  if (_markerFor(store, key) != raw) throw StateError('录音草稿已变化。');
  final save = action != _AudioAction.discard;
  if (inForm) {
    final name = save ? await store.importFile(file!) : null;
    if (_markerFor(store, key) != raw) throw StateError('录音草稿已变化。');
    _updateAudioDraft(store, key, null, file: name);
    if (file != null) await _clearPending(file);
    return save;
  }
  if (save) {
    final record = action == _AudioAction.restore
        ? r
        : await chooseDraftDestination(context, store, content: '录音');
    if (record == null) return false;
    List<String>? scope;
    if (record.participants.length > 1) {
      if (!context.mounted) return false;
      final valid = record.participants.map((s) => s.id).toSet();
      scope = await chooseStepSamples(
        context,
        record,
        initial: previousScope != null && valid.containsAll(previousScope)
            ? previousScope
            : [],
      );
      if (scope == null) return false;
    }
    if (file == null ||
        FileSystemEntity.typeSync(file.path, followLinks: false) !=
            FileSystemEntityType.file ||
        await file.length() == 0) {
      throw StateError('录音文件不可用');
    }
    final name = await store.importFile(file);
    if (store.readDraft(key) != raw) throw StateError('录音草稿已变化。');
    // The process may have exited between committing the step and cleanup.
    if (!record.allSteps.any(
      (s) =>
          s.kind == 'audio' &&
          (time == null || s.time.isAtSameMomentAs(time)) &&
          s.files.contains(name),
    )) {
      final step = LabStep(
        title: '语音记录',
        kind: 'audio',
        sampleIds: scope,
        time: time,
        fields: {
          if (seconds != null) '录音时长': _duration(Duration(seconds: seconds)),
          '来源': time == null ? '中断恢复，原时间无效' : '中断恢复',
        },
        files: [name],
      );
      await store.save(
        record.edit(steps: [...record.allSteps, step], done: false),
      );
    }
  }
  if (file != null && store.readDraft(key) == raw) await _clearPending(file);
  if (store.readDraft(key) == raw) store.writeDraft(key, null);
  if (save && context.mounted)
    _notice(context, action == _AudioAction.restore ? '录音已保存到原实验。' : '录音已另存。');
  return save;
}

/// Also available through the original experiment's record button after deferral.
Future<void> recoverAudioDraft(BuildContext context, LabStore store) async {
  if (_audioBusy) return;
  _audioBusy = true;
  try {
    for (final r in store.records) {
      if (!context.mounted) return;
      final raw = store.readDraft(_audioKey(r));
      if (raw != null) await _reviewAudio(context, store, r, raw, _audioKey(r));
    }
  } catch (e) {
    if (context.mounted) _notice(context, '未能处理录音，请从原实验的语音入口重试。$e');
  } finally {
    _audioBusy = false;
  }
}

typedef EntryAudioTarget = ({String key, String label, List<String> samples});

Future<bool> recordAudio(
  BuildContext context,
  LabStore store, {
  EntryAudioTarget? entry,
}) async {
  final r = entry == null ? store.current : null;
  if ((entry == null && r == null) || _audioBusy) return false;
  final key = entry?.key ?? _audioKey(r!);
  _audioBusy = true;
  try {
    final raw = _markerFor(store, key);
    if (raw != null) return await _reviewAudio(context, store, r, raw, key);
    return await showModalBottomSheet<bool>(
          context: context,
          useSafeArea: true,
          enableDrag: false,
          isDismissible: false,
          isScrollControlled: true,
          builder: (_) => _Recording(store, r, entry),
        ) ??
        false;
  } catch (e) {
    if (context.mounted) _notice(context, '未能处理录音，请稍后重试。$e');
    return false;
  } finally {
    _audioBusy = false;
  }
}

class _Recording extends StatefulWidget {
  const _Recording(this.store, this.record, this.entry);
  final LabStore store;
  final LabRecord? record;
  final EntryAudioTarget? entry;
  @override
  State<_Recording> createState() => _RecordingState();
}

class _RecordingState extends State<_Recording> {
  AudioRecorder? _recorder;
  HarmonyAudio? _harmony;
  bool _interrupted = false;

  @override
  void initState() {
    super.initState();
    if (LabPlatform.current == LabPlatform.harmony) {
      _harmony = HarmonyAudio.recording(_keepInterrupted);
    } else {
      _recorder = AudioRecorder();
    }
  }

  void _keepInterrupted() {
    if (!mounted || _marker == null) return;
    _watch.stop();
    setState(() {
      _interrupted = true;
      _error = '录音已中断，已保留草稿。请从语音入口试听后再保存。';
    });
  }

  late final String _key = widget.entry?.key ?? _audioKey(widget.record!);
  late final String _label =
      widget.entry?.label ??
      '${widget.record!.title} · ${widget.record!.sample}';
  late List<String> _scope =
      widget.entry?.samples ??
      (widget.record!.participants.length == 1
          ? [widget.record!.participants.single.id]
          : []);
  final _watch = Stopwatch();
  DateTime? _started;
  late File _stage;
  File? _recorded;
  String? _marker;
  bool _busy = false;
  String? _error;

  void _checkMarker() {
    if (_markerFor(widget.store, _key) != _marker) {
      throw StateError('录音草稿已变化，请在草稿箱中核对。');
    }
  }

  void _writeMarker(DateTime? started, {int? seconds}) {
    _checkMarker();
    final value = started == null
        ? null
        : jsonEncode({
            'file': p.basename(_stage.path),
            'sampleIds': _scope,
            'source': _label,
            'started': started.toUtc().toIso8601String(),
            if (seconds != null) 'seconds': seconds,
          });
    _updateAudioDraft(widget.store, _key, value);
    _marker = value;
  }

  @override
  void dispose() {
    _watch.stop();
    unawaited(_harmony?.dispose() ?? _recorder!.dispose());
    super.dispose();
  }

  Future<void> _start() async {
    if (!await (_harmony?.hasPermission() ?? _recorder!.hasPermission())) {
      throw StateError('请在系统设置中允许 LabNote 使用麦克风。');
    }
    if (!mounted) return;
    if (_markerFor(widget.store, _key) != null) {
      throw StateError('请退出后重新打开语音，先处理上次的录音。');
    }
    final started = DateTime.now();
    final name = 'recording-${started.microsecondsSinceEpoch}.m4a';
    _stage = File(p.join(widget.store.rootPath, name));
    if (_stage.existsSync()) throw StateError('临时文件已存在，请重试。');
    // Write the association before handing control to the native recorder.
    _writeMarker(started);
    try {
      if (_harmony != null) {
        await _harmony!.start(_stage.path);
      } else {
        await _recorder!.start(
          const RecordConfig(encoder: AudioEncoder.aacLc, numChannels: 1),
          path: _stage.path,
        );
      }
      if (!mounted) return;
      _started = started;
      if (!_interrupted) _watch.start();
    } catch (_) {
      if (!_stage.existsSync() || _stage.lengthSync() == 0) {
        await _clearPending(_stage);
        _writeMarker(null);
      } else {
        _started = started;
        _keepInterrupted();
      }
      rethrow;
    }
  }

  Future<void> _save() async {
    if (_recorded == null) {
      String? path;
      try {
        path = await (_harmony?.stop() ?? _recorder!.stop());
      } catch (_) {
        _keepInterrupted();
        rethrow;
      }
      if (_interrupted || path == null || !p.equals(path, _stage.path)) {
        _keepInterrupted();
        return;
      }
      _watch.stop();
      if (!_stage.existsSync() || _stage.lengthSync() == 0) {
        await _clearPending(_stage);
        _writeMarker(null);
        _started = null;
        _watch.reset();
        throw StateError('没有收到有效录音，请检查麦克风后重试。');
      }
      _recorded = _stage;
    }
    _writeMarker(_started!, seconds: _watch.elapsed.inSeconds);
    final file = await widget.store.importFile(_recorded!);
    _checkMarker();
    if (widget.entry != null) {
      _updateAudioDraft(widget.store, _key, null, file: file);
      await _clearPending(_recorded!);
      if (mounted) Navigator.pop(context, true);
      return;
    }
    await widget.store.addStep(
      LabStep(
        title: '语音记录',
        kind: 'audio',
        sampleIds: _scope,
        time: _started,
        fields: {'录音时长': _duration(_watch.elapsed)},
        files: [file],
      ),
      recordId: widget.record!.id,
    );
    // Only remove the staging recording after the media and step are committed.
    try {
      _checkMarker();
      await _clearPending(_recorded!);
      _writeMarker(null);
    } catch (_) {
      if (mounted) _notice(context, '录音已保存，未能清除本机草稿标记。');
    }
    if (mounted) Navigator.pop(context, true);
  }

  Future<void> _discard() async {
    if (_started != null) {
      final confirm = await _confirmDiscardAudio(context);
      if (!mounted || !confirm) return;
      _checkMarker();
      if (_recorded != null) {
        if (await _recorded!.exists()) await _recorded!.delete();
      } else {
        await (_harmony?.cancel() ?? _recorder!.cancel());
      }
      _writeMarker(null);
    }
    if (mounted) Navigator.pop(context, false);
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await operation();
    } catch (e) {
      _error = '录音操作失败：$e';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = _watch.isRunning;
    return PopScope(
      canPop: !_busy && _started == null,
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('语音记录', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 6),
              Text(widget.record?.title ?? _label, textAlign: TextAlign.center),
              if (widget.record != null &&
                  widget.record!.participants.length > 1)
                AbsorbPointer(
                  absorbing: _busy || _started != null,
                  child: SampleScopePicker(
                    record: widget.record!,
                    selected: _scope,
                    onChanged: (ids) => setState(() => _scope = ids),
                  ),
                ),
              const SizedBox(height: 18),
              Icon(
                Icons.mic,
                size: 38,
                color: active
                    ? Theme.of(context).colorScheme.error
                    : Theme.of(context).colorScheme.primary,
              ),
              StreamBuilder<int>(
                stream: active
                    ? Stream.periodic(const Duration(seconds: 1), (i) => i)
                    : null,
                builder: (_, _) => Text(
                  _duration(_watch.elapsed),
                  style: Theme.of(context).textTheme.displaySmall,
                ),
              ),
              const SizedBox(height: 14),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                )
              else
                Text(
                  active
                      ? '正在录音，请保持应用在前台。'
                      : widget.entry == null
                      ? '录音将保存到本机。'
                      : '停止后加入当前记录，保存记录后随样品同步。',
                ),
              const SizedBox(height: 12),
              if (!_interrupted)
                FilledButton.icon(
                  onPressed: _busy
                      ? null
                      : () => _run(_started == null ? _start : _save),
                  icon: Icon(
                    active
                        ? Icons.stop
                        : _recorded != null
                        ? Icons.save_outlined
                        : Icons.mic_none,
                  ),
                  label: Text(
                    active
                        ? (widget.entry == null ? '停止并保存' : '停止并添加')
                        : _recorded != null
                        ? '重试保存'
                        : '开始录音',
                  ),
                ),
              TextButton(
                onPressed: _busy ? null : () => _run(_discard),
                child: Text(_started == null ? '取消' : '放弃录音'),
              ),
              if (_interrupted || _recorded != null)
                TextButton(
                  onPressed: _busy ? null : () => Navigator.pop(context, false),
                  child: const Text('保留录音，稍后处理'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> previewFile(
  BuildContext context,
  LabStore store,
  String fileName, {
  LabRecord? record,
  String? caption,
}) async {
  final file = File(store.mediaPath(fileName));
  final available = await file.exists();
  if (!context.mounted) return;
  if (!available) {
    _notice(context, '附件不在本机，请检查同步状态。');
    return;
  }
  if (isAudioFile(fileName)) {
    await showDialog<void>(
      context: context,
      builder: (_) => _AudioPreview(file),
    );
    return;
  }
  final editable = record != null && _canAnnotate(store, record, fileName);
  final saved = await showDialog<bool>(
    context: context,
    builder: (dialog) => Dialog.fullscreen(
      backgroundColor: Colors.black,
      child: SafeArea(
        child: Stack(
          fit: StackFit.expand,
          children: [
            InteractiveViewer(
              maxScale: 10,
              child: Image(
                image: ResizeImage(
                  FileImage(file),
                  width: 2560,
                  height: 2560,
                  policy: ResizeImagePolicy.fit,
                ),
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => const Center(
                  child: Text(
                    '设备无法解码这张图片，原文件仍然保留。',
                    style: TextStyle(color: Colors.white),
                  ),
                ),
              ),
            ),
            if (caption != null && caption.isNotEmpty)
              Positioned(
                left: 16,
                right: 16,
                bottom: 14,
                child: Center(
                  child: ColoredBox(
                    color: Colors.black87,
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Text(
                        caption,
                        style: const TextStyle(color: Colors.white),
                      ),
                    ),
                  ),
                ),
              ),
            if (editable)
              Positioned(
                top: 10,
                left: 12,
                child: FilledButton.icon(
                  onPressed: () async {
                    final saved = await Navigator.of(dialog).push<bool>(
                      MaterialPageRoute(
                        builder: (_) => _Annotate(store, record, fileName),
                      ),
                    );
                    if (saved == true && dialog.mounted)
                      Navigator.pop(dialog, true);
                  },
                  icon: const Icon(Icons.draw_outlined),
                  label: const Text('标注照片'),
                ),
              ),
            Positioned(
              top: 10,
              right: 12,
              child: IconButton.filled(
                tooltip: '关闭照片',
                onPressed: () => Navigator.pop(dialog),
                icon: const Icon(Icons.close),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  if (saved == true && context.mounted) _notice(context, '标注图已另存为新记录，原图已保留。');
}

class _AudioPreview extends StatefulWidget {
  const _AudioPreview(this.file);
  final File file;
  @override
  State<_AudioPreview> createState() => _AudioPreviewState();
}

class _AudioPreviewState extends State<_AudioPreview> {
  AudioPlayer? _player;
  HarmonyAudio? _harmony;
  String? _error;
  bool _busy = false;
  Duration _position = Duration.zero;
  PlayerState _state = PlayerState.stopped;

  @override
  void initState() {
    super.initState();
    if (LabPlatform.current == LabPlatform.harmony) {
      _harmony = HarmonyAudio.playback(
        onPosition: (d) {
          if (mounted) setState(() => _position = d);
        },
        onCompleted: () {
          if (mounted)
            setState(() {
              _state = PlayerState.completed;
              _position = Duration.zero;
            });
        },
        onError: (message) {
          if (mounted)
            setState(() {
              _state = PlayerState.stopped;
              _error = message;
            });
        },
      );
    } else {
      _player = AudioPlayer();
    }
  }

  @override
  void dispose() {
    unawaited(_harmony?.dispose() ?? _player!.dispose());
    super.dispose();
  }

  Future<void> _toggle() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final state = _player?.state ?? _state;
      if (state == PlayerState.playing) {
        await (_harmony?.pause() ?? _player!.pause());
        _state = PlayerState.paused;
      } else if (state == PlayerState.paused) {
        await (_harmony?.resume() ?? _player!.resume());
        _state = PlayerState.playing;
      } else {
        await (_harmony?.play(widget.file.path) ??
            _player!.play(DeviceFileSource(widget.file.path)));
        _state = PlayerState.playing;
      }
    } catch (e) {
      _state = PlayerState.stopped;
      _position = Duration.zero;
      _error = '无法播放录音：$e';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('语音记录'),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        StreamBuilder<Duration>(
          stream: _player?.onPositionChanged,
          builder: (_, snap) => Text(
            _duration(snap.data ?? _position),
            style: Theme.of(context).textTheme.headlineMedium,
          ),
        ),
        const SizedBox(height: 12),
        StreamBuilder<PlayerState>(
          stream: _player?.onPlayerStateChanged,
          builder: (_, snap) {
            final playing =
                (snap.data ?? _player?.state ?? _state) == PlayerState.playing;
            return FilledButton.icon(
              onPressed: _busy ? null : _toggle,
              icon: Icon(playing ? Icons.pause : Icons.play_arrow),
              label: Text(playing ? '暂停' : '播放'),
            );
          },
        ),
        if (_error != null)
          Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('关闭'),
      ),
    ],
  );
}
