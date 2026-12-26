import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'model.dart';
import 'sync_channel.dart';

SyncData storeSyncData(
  LabStore store,
  Future<void> Function(SyncPair) remember,
) => SyncData(
  privateDirectory: Directory(store.rootPath),
  names: store.verifiedFileNames,
  mediaFile: store.mediaFile,
  snapshot: (skip) => store.snapshot(skipFiles: skip, metadataOnly: true),
  requiredFiles: LabStore.requiredSyncFiles,
  merge: (records, staged) => store.mergeSnapshot(records, stagedFiles: staged),
  storePair: remember,
  localEpoch: () => store.localEpoch,
  markSynced: (epoch, sent) => store.markSynced(
    epoch: epoch,
    revisions: {
      for (final r in sent['records'] as List)
        r['id'] as String: r['revision'] as String,
    },
  ),
);

/// One scheduler per store. Manual pairing owns its own socket while paused.
class AutoSync {
  AutoSync(this._store, {required this.desktop})
    : _interval = const Duration(seconds: 60),
      _hasAddress = _assignedLocally,
      _loopbackPort = null;

  // Exercise the real protocol without exposing a test listener on the LAN.
  @visibleForTesting
  AutoSync.loopback(
    this._store, {
    required this.desktop,
    required int port,
    Duration interval = const Duration(seconds: 60),
    Future<bool> Function(InternetAddress)? hasAddress,
  }) : _interval = interval,
       _hasAddress = hasAddress ?? ((_) async => true),
       _loopbackPort = port;

  final LabStore _store;
  final bool desktop;
  final Duration _interval;
  final Future<bool> Function(InternetAddress) _hasAddress;
  final int? _loopbackPort;
  Timer? _timer;
  ServerSocket? _listener;
  Socket? _session;
  Future<void>? _work;
  Future<void>? _stopping;
  bool _requested = false;
  bool _disposed = false;
  String _status = '自动同步未开启';
  String? _lastError;

  String get status => _status;
  String? get lastError => _lastError;
  File get _credentials => File('${_store.rootPath}/.labnote-pair.json');

  void _report(String detail, String? summary, {bool failed = false}) {
    if (_disposed) return;
    _status = detail;
    _lastError = failed ? detail : null;
    _store.setSyncStatus(summary);
  }

  @visibleForTesting
  int? get listeningPort => _listener?.port;

  bool get _active =>
      !_disposed && _requested && _stopping == null && _store.autoSyncEnabled;

  void start() {
    if (_disposed) return;
    if (!_store.autoSyncEnabled) {
      _status = '自动同步未开启';
      _lastError = null;
      if (_requested) unawaited(pause());
      if (_store.lastSynced != null) unawaited(_checkUnpaired());
      return;
    }
    _requested = true;
    if (_timer != null || _stopping != null) return;
    _timer = Timer.periodic(_interval, (_) => _poll());
    _poll();
  }

  Future<void> _checkUnpaired() async {
    // Defer notifying UI listeners until after the first build.
    final exists = await _credentials.exists();
    if (!_disposed && !_requested && !exists && !_store.autoSyncEnabled) {
      _store.setSyncStatus('未配对');
    }
  }

  /// Close the listening port first, then let any accepted transfer finish.
  /// A resume arriving during shutdown is deferred until the old session ends.
  Future<void> pause() {
    _requested = false;
    _timer?.cancel();
    _timer = null;
    return _stopping ??= _stop().whenComplete(() {
      _stopping = null;
      if (_requested && !_disposed) start();
    });
  }

  Future<void> _stop() async {
    final listener = _listener;
    _listener = null;
    await listener?.close();
    await _work;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _session?.destroy();
    unawaited(pause());
  }

  void _poll() {
    if (!_active) {
      if (_requested) unawaited(pause());
      return;
    }
    if (_work != null) return;
    final listener = _listener;
    if (listener != null) {
      // A successful exchange does not mean the phone is still connected.
      if (_status == '自动同步完成' || _status == '同步期间有新改动，待下次同步')
        _report('等待已配对手机', '等待手机');
      unawaited(_checkAddress(listener));
      return;
    }
    _run(_connect);
  }

  static Future<bool> _assignedLocally(InternetAddress ip) async {
    final adapters = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLinkLocal: true,
    );
    return adapters
        .expand((a) => a.addresses)
        .any((v) => v.address == ip.address);
  }

  void _addressMissing() =>
      _report('原电脑地址已不可用，请检查网络并刷新地址。', '检查地址', failed: true);

  // A Windows listener can outlive its network adapter. Retry the saved
  // address only; changing addresses requires a manual authenticated sync.
  Future<void> _checkAddress(ServerSocket listener) async {
    try {
      if (await _hasAddress(listener.address)) return;
    } on SocketException {
      // Failed enumeration alone is not a reason to close a working socket.
      return;
    }
    if (!_active || _listener != listener || _work != null) return;
    _listener = null;
    _run(() async {
      await listener.close();
      _addressMissing();
    });
  }

  void _run(Future<void> Function() task) {
    _work = Future<void>.sync(task)
        .catchError((Object error) {
          if (_disposed) return;
          final (detail, summary) = switch (error) {
            SocketException() || TimeoutException() => ('等待局域网重连', '连接失败'),
            SyncError() => ('自动同步未完成，${error.message}', error.status),
            _ => ('自动同步未完成，请手动检查', '同步未完成'),
          };
          _report(detail, summary, failed: true);
        })
        .whenComplete(() => _work = null);
  }

  Future<void> _connect() async {
    final file = _credentials;
    if (!await file.exists()) {
      _report('请先配对设备', '未配对', failed: true);
      return;
    }
    final SyncPair pair;
    try {
      final json = jsonDecode(await file.readAsString()) as Map;
      // Parsing also rejects DNS names and non-private addresses.
      pair = SyncPair.parse(json['pair'] as String);
    } catch (_) {
      _report('配对信息无效，请重新配对', '请重新配对', failed: true);
      return;
    }
    if (!_active) return;
    final ip = _loopbackPort == null
        ? pair.address
        : InternetAddress.loopbackIPv4;
    final port = _loopbackPort ?? syncPort;
    if (!desktop) {
      _report('正在连接电脑', '连接电脑中');
      final socket = await Socket.connect(
        ip,
        port,
        timeout: const Duration(seconds: 6),
      );
      if (!_active) {
        socket.destroy();
        return;
      }
      await _sync(socket, pair);
      return;
    }

    if (!await _hasAddress(ip)) {
      if (_active) _addressMissing();
      return;
    }
    if (!_active) return;
    final server = await ServerSocket.bind(ip, port);
    if (!_active) {
      await server.close();
      return;
    }
    _listener = server;
    _report('等待已配对手机', '等待手机');
    void disconnected() {
      if (_listener != server) return;
      _listener = null;
      _report('等待局域网重连', '连接失败', failed: true);
      unawaited(server.close());
    }

    server.listen(
      (socket) {
        final allowed = _loopbackPort == null
            ? privateAddress(socket.remoteAddress)
            : socket.remoteAddress.isLoopback;
        if (_listener != server || !_active || _work != null || !allowed) {
          socket.destroy();
          return;
        }
        _run(() => _sync(socket, pair));
      },
      onError: (Object _) => disconnected(),
      onDone: disconnected,
    );
  }

  Future<void> _sync(Socket socket, SyncPair pair) async {
    _session = socket;
    _report('正在自动同步', '同步中');
    final data = storeSyncData(_store, (_) async {});
    try {
      if (desktop) {
        await hostSync(
          socket,
          pair,
          data,
          pairing: false,
          approve: (_) async => false,
          progress: (_) {},
        );
      } else {
        await phoneSync(socket, pair, data, pairing: false, progress: (_) {});
      }
      _report(_store.hasPendingSync ? '同步期间有新改动，待下次同步' : '自动同步完成', null);
    } finally {
      _session = null;
    }
  }
}
