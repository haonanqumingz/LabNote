import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'device_files.dart';

/// The OHOS picker copies selected images into an isolated directory.
class HarmonyCapture {
  static const _channel = MethodChannel('org.labnote/capture');
  final List<File> files;
  HarmonyCapture._(this.files);

  static Future<String?> scan() => _channel.invokeMethod<String>('scan');

  static Future<HarmonyCapture?> pick({required bool gallery}) async {
    final cache = await DeviceFiles.current.cache();
    final paths = await _channel.invokeListMethod<String>(
      gallery ? 'gallery' : 'camera',
    );
    if (paths == null || paths.isEmpty) return null;
    final dir = File(paths.first).parent;
    if (!p.isAbsolute(dir.path) ||
        !RegExp(
          r'^labnote-capture-[a-fA-F0-9-]{36}$',
        ).hasMatch(p.basename(dir.path)) ||
        await FileSystemEntity.type(dir.path, followLinks: false) !=
            FileSystemEntityType.directory ||
        !p.equals(
          await dir.parent.resolveSymbolicLinks(),
          await cache.resolveSymbolicLinks(),
        )) {
      throw const FormatException('照片缓存目录无效，请重新选择。');
    }
    final files = <File>[];
    for (final path in paths) {
      if (!p.equals(p.dirname(path), dir.path) ||
          !RegExp(
            r'^[0-9]+\.(jpg|jpeg|heic|heif|png|webp|bmp|gif)$',
          ).hasMatch(p.basename(path)) ||
          await FileSystemEntity.type(path, followLinks: false) !=
              FileSystemEntityType.file) {
        throw const FormatException('照片缓存文件无效，请重新选择。');
      }
      files.add(File(path));
    }
    return HarmonyCapture._(files);
  }

  Future<void> release() async {
    // Do not recursively remove a picker directory or unrelated entries.
    try {
      final dir = files.first.parent;
      if (await FileSystemEntity.type(dir.path, followLinks: false) !=
          FileSystemEntityType.directory)
        return;
      for (final file in files) {
        await file.delete();
      }
      await dir.delete();
    } on FileSystemException {
      // The OS may also reclaim these cache files.
    }
  }
}

/// Only one recording sheet or playback dialog can own the native channel.
/// Stop playback and recording independently so disposing a preview cannot
/// discard an unfinished voice note.
class HarmonyAudio {
  static const _channel = MethodChannel('org.labnote/audio');
  static HarmonyAudio? _owner;
  final bool recorder;

  HarmonyAudio.recording(void Function() onInterrupted) : recorder = true {
    _bind((call) async {
      if (call.method == 'interrupted') onInterrupted();
    });
  }

  HarmonyAudio.playback({
    required void Function(Duration) onPosition,
    required void Function() onCompleted,
    required void Function(String) onError,
  }) : recorder = false {
    _bind((call) async {
      switch (call.method) {
        case 'position':
          onPosition(Duration(milliseconds: call.arguments as int));
        case 'completed':
          onCompleted();
        case 'playerError':
          onError(call.arguments as String? ?? '无法播放录音。');
      }
    });
  }

  void _bind(Future<void> Function(MethodCall) handler) {
    // Queue release before a new dialog can issue its first playback request.
    unawaited(_owner?.dispose());
    _owner = this;
    _channel.setMethodCallHandler(handler);
  }

  Future<bool> hasPermission() async =>
      await _channel.invokeMethod<bool>('hasPermission') ?? false;
  Future<void> start(String path) => _channel.invokeMethod<void>('start', path);
  Future<String?> stop() => _channel.invokeMethod<String>('stop');
  Future<void> cancel() => _channel.invokeMethod<void>('cancel');
  Future<void> play(String path) => _channel.invokeMethod<void>('play', path);
  Future<void> pause() => _channel.invokeMethod<void>('pause');
  Future<void> resume() => _channel.invokeMethod<void>('resume');

  Future<void> dispose() async {
    if (_owner != this) return;
    _owner = null;
    _channel.setMethodCallHandler(null);
    try {
      await _channel.invokeMethod<void>(
        recorder ? 'disposeRecorder' : 'stopPlayer',
      );
    } on PlatformException {
      // A detached ability may have already released the audio service.
    } on MissingPluginException {
      // The engine can be disposed before its last route.
    }
  }
}
