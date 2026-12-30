import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as digest;
import 'package:cryptography/cryptography.dart';

const syncPort = 48536;
const syncLimit = 32 * 1024 * 1024;
// The encrypted greetings negotiate record semantics. Pairing credentials,
// challenges and the encrypted frame format remain compatible with 0.1.0.
// v8 peers exchange independent Flow library revisions and plan snapshots.
const _syncVersion = 8;
const _incompatibleVersion = SyncError(
  '同步版本不兼容，请将手机和电脑两端都升级到 LabNote 2.1.0 或更新版本后再同步。',
  status: '请升级两端',
);
// Limits apply per direction. Rows are decoded a page at a time, never as
// one unbounded JSON string. Nothing is merged until all pages have arrived.
const _controlLimit = 1024 * 1024;
const _metadataLimit = 128 * 1024 * 1024;
const _recordsPerPage = 64;
const _filesPerPage = 1024;
const _chunkSize = 1024 * 1024;
const _maxSessionFiles = 4 * 1024 * 1024 * 1024;
const _timeLimit = Duration(minutes: 2);
final _aes = AesGcm.with128bits();
final _mediaName = RegExp(
  r'^[0-9a-f]{64}\.(jpg|jpeg|png|webp|heic|heif|gif|bmp|m4a|wav)$',
);

class SyncError implements Exception {
  final String message;
  final String status;
  const SyncError(this.message, {this.status = '同步未完成'});
  @override
  String toString() => message;
}

// Never resolve user input or a scanned link through DNS.
bool privateAddress(InternetAddress address) {
  final b = address.rawAddress;
  return b.length == 4 &&
      (b[0] == 10 ||
          (b[0] == 192 && b[1] == 168) ||
          (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
          (b[0] == 169 && b[1] == 254));
}

InternetAddress parseAddress(String input) {
  final ip = InternetAddress.tryParse(input.trim());
  if (ip == null || !privateAddress(ip)) {
    throw const SyncError('请填写电脑显示的局域网 IPv4 地址。');
  }
  return ip;
}

String _hex(List<int> b) =>
    b.map((v) => v.toRadixString(16).padLeft(2, '0')).join().toUpperCase();

class SyncPair {
  final InternetAddress address;
  final String code;
  const SyncPair._(this.address, this.code);
  factory SyncPair.manual(String address, String code) {
    final value = code.toUpperCase().replaceAll(RegExp(r'[\s-]'), '');
    if (!RegExp('^[0-9A-F]{32}\$').hasMatch(value)) {
      throw const SyncError('配对码应为电脑显示的 32 位数字和字母。');
    }
    return SyncPair._(parseAddress(address), value);
  }
  factory SyncPair.parse(String qrText) {
    final parts = qrText.split('|');
    if (parts.length != 3 || parts.first != 'LABNOTE-1') {
      throw const SyncError('请扫描 LabNote 电脑端显示的二维码。');
    }
    return SyncPair.manual(parts[1], parts[2]);
  }
  static Future<SyncPair> create(InternetAddress address) async {
    final secret = await _aes.newSecretKey();
    return SyncPair._(address, _hex(await secret.extractBytes()));
  }

  String get qrText => 'LABNOTE-1|${address.address}|$code';
  String get grouped =>
      RegExp('.{4}').allMatches(code).map((m) => m[0]).join(' ');
  SecretKey get _secret => SecretKey([
    for (int j = 0; j < code.length; j += 2)
      int.parse(code.substring(j, j + 2), radix: 16),
  ]);
}

typedef SyncMap = Map<String, dynamic>;

class SyncData {
  final Directory privateDirectory;
  final FutureOr<Set<String>> Function() names;
  final File Function(String) mediaFile;
  final Future<SyncMap> Function(Set<String>) snapshot;
  final Set<String> Function(SyncMap, SyncMap)? requiredFiles;
  final Future<int> Function(SyncMap, Map<String, File>) merge;
  final Future<void> Function(SyncPair) storePair;
  final int Function() localEpoch;
  final Future<void> Function(int epoch, SyncMap sent) markSynced;
  const SyncData({
    required this.privateDirectory,
    required this.names,
    required this.mediaFile,
    required this.snapshot,
    this.requiredFiles,
    required this.merge,
    required this.storePair,
    required this.localEpoch,
    required this.markSynced,
  });
}

Set<String> _files(SyncMap msg) {
  final values = msg['files'];
  if (values is! List ||
      values.any((v) => v is! String || !_mediaName.hasMatch(v))) {
    throw const SyncError('附件索引无效，请检查两端软件版本。');
  }
  final names = values.cast<String>().toSet();
  if (values.length != names.length) throw const SyncError('附件索引包含重复名称。');
  return names;
}

Future<Uint8List> _pack(SyncMap value, int max) {
  return Isolate.run(() {
    final bytes = utf8.encode(jsonEncode(value));
    if (bytes.length > max) {
      throw SyncError(
        max == syncLimit ? '单批实验数据超过 32 MiB，请检查超大记录。' : '同步控制消息过大，请核对两端软件版本。',
      );
    }
    return bytes;
  });
}

Future<SyncMap> _unpack(Uint8List bytes) {
  return Isolate.run(() {
    final value = jsonDecode(utf8.decode(bytes));
    if (value is! SyncMap) throw const SyncError('同步数据不是有效记录。');
    return value;
  });
}

// A frame is a four-byte length followed by the library's nonce, ciphertext
// and authentication tag. Each connection contributes two independent fresh
// challenges. Authenticate the session and the direction/step with every frame.
class _Channel {
  final Socket socket;
  final StreamIterator<Uint8List> input;
  final SecretKey key;
  late final String session;
  Uint8List _rest = Uint8List(0);
  _Channel(this.socket, this.key) : input = StreamIterator(socket);

  Future<Uint8List> _read(int length) async {
    final bytes = Uint8List(length);
    int pos = 0;
    while (pos < length) {
      if (_rest.isEmpty) {
        if (!await input.moveNext()) {
          throw const SyncError('另一台设备已断开，请检查两端提示后重试。');
        }
        _rest = input.current;
      }
      final count = min(length - pos, _rest.length);
      bytes.setRange(pos, pos + count, _rest);
      _rest = Uint8List.sublistView(_rest, count);
      pos += count;
    }
    return bytes;
  }

  Future<void> connect(bool host) async {
    final random = Random.secure();
    final nonce = List.generate(16, (_) => random.nextInt(256));
    socket.add(nonce);
    await socket.flush().timeout(const Duration(seconds: 10));
    final other = await _read(16).timeout(const Duration(seconds: 10));
    session =
        'LabNote/1/${_hex(host ? nonce : other)}/${_hex(host ? other : nonce)}';
  }

  Future<void> send(
    String step,
    SyncMap data, {
    int max = _controlLimit,
  }) async {
    final plain = await _pack(data, max);
    await writeFrame(step, plain);
  }

  Future<void> writeFrame(String step, Uint8List bytes) async {
    final cipher = await _seal(bytes, key, '$session/$step');
    socket.add((ByteData(4)..setUint32(0, cipher.length)).buffer.asUint8List());
    socket.add(cipher);
    await socket.flush().timeout(_timeLimit);
  }

  Future<SyncMap> receive(
    String step, {
    int max = _controlLimit,
    Duration timeout = _timeLimit,
  }) async {
    return _unpack(await readFrame(step, max, timeout: timeout));
  }

  Future<Uint8List> readFrame(
    String step,
    int max, {
    Duration timeout = _timeLimit,
  }) async {
    final length = ByteData.sublistView(
      await _read(4).timeout(timeout),
    ).getUint32(0);
    const overhead = 12 + 16;
    if (length < overhead || length > max + overhead) {
      throw const SyncError('接收数据长度异常，已终止传输。');
    }
    final payload = await _read(length).timeout(timeout);
    return _open(payload, key, '$session/$step');
  }

  void close() {
    socket.destroy();
    unawaited(input.cancel());
  }
}

// CPU-intensive file transfers must not block the UI isolate.
Future<Uint8List> _seal(Uint8List bytes, SecretKey key, String context) {
  return Isolate.run(() async {
    final box = await _aes.encrypt(
      bytes,
      secretKey: key,
      aad: utf8.encode(context),
    );
    return box.concatenation();
  });
}

Future<Uint8List> _open(Uint8List bytes, SecretKey key, String context) {
  return Isolate.run(() async {
    final box = SecretBox.fromConcatenation(
      bytes,
      nonceLength: 12,
      macLength: 16,
    );
    try {
      return Uint8List.fromList(
        await _aes.decrypt(box, secretKey: key, aad: utf8.encode(context)),
      );
    } on SecretBoxAuthenticationError {
      throw const SyncError('配对码不匹配或数据校验失败，请重新配对。');
    }
  });
}

// A version receipt commits to the precise sequence of authenticated
// settings, record and file-index pages. It also covers templates and purge
// markers, which can change without a record revision.
class _Pages {
  _Pages(this.channel, this.sender, this.progress);

  final _Channel channel;
  final String sender;
  final void Function(String message) progress;
  final _hashes = BytesBuilder();
  int _remaining = _metadataLimit;
  String get receipt => digest.sha256.convert(_hashes.takeBytes()).toString();

  Future<void> _remember(Uint8List bytes) async {
    if (bytes.length > _remaining) {
      throw const SyncError('实验数据与附件索引合计超过 128 MiB，本次未同步。');
    }
    _remaining -= bytes.length;
    _hashes.add(await Isolate.run(() => digest.sha256.convert(bytes).bytes));
  }

  Future<void> _send(String section, SyncMap contents) async {
    final bytes = await _pack(contents, syncLimit);
    await _remember(bytes);
    await channel.writeFrame('$sender/$section', bytes);
  }

  Future<SyncMap> _receive(String section) async {
    final bytes = await channel.readFrame(
      '$sender/$section',
      min(syncLimit, _remaining),
    );
    await _remember(bytes);
    return _unpack(bytes);
  }

  void _report(bool outgoing, bool files, int processed, int total) {
    final action = outgoing ? '发送' : '接收';
    final kind = files ? '附件索引' : '实验记录';
    progress('正在$action$kind $processed/$total');
  }

  Future<void> send(SyncMap snapshot, Set<String> files) async {
    final rows = snapshot['records'] as List;
    final names = files.toList();
    await _send('header', {
      'meta': {...snapshot}..remove('records'),
      'records': rows.length,
      'files': names.length,
    });
    for (var i = 0; i < rows.length; i += _recordsPerPage) {
      final end = min(i + _recordsPerPage, rows.length);
      await _send('records/$i', {'records': rows.sublist(i, end)});
      _report(true, false, end, rows.length);
    }
    for (var i = 0; i < names.length; i += _filesPerPage) {
      final end = min(i + _filesPerPage, names.length);
      await _send('files/$i', {'files': names.sublist(i, end)});
      _report(true, true, end, names.length);
    }
  }

  Future<(SyncMap, Set<String>)> receive() async {
    final header = await _receive('header');
    final meta = header['meta'],
        rowCount = header['records'],
        nameCount = header['files'];
    if (meta is! SyncMap ||
        meta.containsKey('records') ||
        rowCount is! int ||
        rowCount < 0 ||
        rowCount > _metadataLimit ||
        nameCount is! int ||
        nameCount < 0 ||
        nameCount > _metadataLimit ~/ 68) {
      throw const SyncError('同步批次信息无效，请重新同步。');
    }
    final rows = <dynamic>[];
    while (rows.length < rowCount) {
      final page = (await _receive(
        'records/' + rows.length.toString(),
      ))['records'];
      if (page is! List ||
          page.length != min(_recordsPerPage, rowCount - rows.length)) {
        throw const SyncError('实验记录批次不完整，请重新同步。');
      }
      rows.addAll(page);
      _report(false, false, rows.length, rowCount);
    }
    final files = <String>{};
    while (files.length < nameCount) {
      final page = _files(await _receive('files/' + files.length.toString()));
      if (page.length != min(_filesPerPage, nameCount - files.length) ||
          page.any(files.contains)) {
        throw const SyncError('附件索引批次不完整或有重复，请重新同步。');
      }
      files.addAll(page);
      _report(false, true, files.length, nameCount);
    }
    return (meta..['records'] = rows, files);
  }
}

typedef _Transfer = ({
  SyncMap incoming,
  String received,
  String sent,
  Future<void> Function() confirm,
});

void _checkReceipt(SyncMap message, String expected) {
  if (message['receipt'] != expected) {
    throw const SyncError('未收到对应版本的回执，请重新同步。', status: '待核对');
  }
}

// File names are their content hashes. Both peers can therefore agree on the
// exact transfer order without resolving any paths chosen by the other side.
Future<_Transfer> _transfer(
  _Channel ch,
  SyncData data,
  bool host,
  Directory stagedDir,
  Map<String, File> staged,
  void Function(String message) progress,
) async {
  final own = host ? 'desktop' : 'mobile', remote = host ? 'mobile' : 'desktop';
  // Capture the index and metadata together, before waiting on the peer.
  progress('正在检查本机附件…');
  final local = await data.names();
  final epoch = data.localEpoch();
  final records = await data.snapshot(local);
  final sending = _Pages(ch, own, progress),
      receiving = _Pages(ch, remote, progress);
  if (!host) await sending.send(records, local);
  final (incoming, peer) = await receiving.receive();
  if (host) await sending.send(records, local);
  progress('正在核对实验记录和附件…');
  final available = local.union(peer);
  final needed = data.requiredFiles?.call(records, incoming) ?? available;
  final missing = needed.difference(available);
  if (missing.isNotEmpty) {
    // Let the other side finish reading the metadata and reach the same
    // decision before either store is modified.
    await ch.socket.close().timeout(const Duration(seconds: 10));
    throw SyncError(
      '两端都缺少 ${missing.length} 个附件（文件丢失或内容损坏），本次未同步。原记录已保留，请从备份找回附件后重试。',
      status: '缺少附件',
    );
  }
  final outbound = needed.difference(peer).toList()..sort();
  final inbound = needed.difference(local).toList()..sort();

  Future<void> send() async {
    var total = 0;
    for (int i = 0; i < outbound.length; i++) {
      final name = outbound[i];
      final file = data.mediaFile(name);
      final bytes = await file.length();
      total += bytes;
      if (bytes <= 0 || total > _maxSessionFiles) {
        throw const SyncError('附件内容为空或本次新增附件超过 4 GiB。');
      }
      await ch.send('$own-size/$name', {'size': bytes});
      final reader = await file.open();
      try {
        for (var offset = 0; offset < bytes; offset += _chunkSize) {
          progress(
            '正在发送附件 ${i + 1}/${outbound.length} · ${offset * 100 ~/ bytes}%',
          );
          final count = min(_chunkSize, bytes - offset);
          final part = await reader.read(count);
          if (part.length != count) throw const SyncError('附件大小有变化，请稍后重试。');
          await ch.writeFrame('$own-file/$name/$offset', part);
        }
      } finally {
        await reader.close();
      }
    }
  }

  Future<void> receive() async {
    var total = 0;
    for (int i = 0; i < inbound.length; i++) {
      final name = inbound[i];
      final bytes = (await ch.receive('$remote-size/$name'))['size'];
      if (bytes is! int || bytes <= 0 || bytes > _maxSessionFiles - total) {
        throw const SyncError('附件长度异常或本次新增附件超过 4 GiB。');
      }
      total += bytes;
      final file = File('${stagedDir.path}/$name');
      await file.create(exclusive: true);
      staged[name] = file;
      final writer = await file.open(mode: FileMode.write);
      try {
        for (var offset = 0; offset < bytes; offset += _chunkSize) {
          progress(
            '正在接收附件 ${i + 1}/${inbound.length} · ${offset * 100 ~/ bytes}%',
          );
          final count = min(_chunkSize, bytes - offset);
          final part = await ch.readFrame('$remote-file/$name/$offset', count);
          if (part.length != count) throw const SyncError('附件传输不完整。');
          await writer.writeFrom(part);
        }
        await writer.flush();
      } finally {
        await writer.close();
      }
      final sum = await digest.sha256.bind(file.openRead()).first;
      if (sum.toString() != name.substring(0, 64)) {
        throw const SyncError('附件完整性校验失败，已取消导入。');
      }
    }
  }

  if (!host) await send();
  await receive();
  // Sending the metadata first means an empty download no longer proves
  // that the desktop accepted the upload. Always await its authenticated
  // verification before the phone can import anything.
  if (host) {
    await send();
    await ch.send('desktop-verified', {'ok': true});
  } else if ((await ch.receive('desktop-verified'))['ok'] != true) {
    throw const SyncError('电脑尚未确认附件完整，已取消导入。');
  }
  return (
    incoming: incoming,
    received: receiving.receipt,
    sent: sending.receipt,
    confirm: () => data.markSynced(epoch, records),
  );
}

Future<(int, _Transfer)> _exchange(
  _Channel channel,
  SyncData data,
  bool host,
  void Function(String message) progress,
) async {
  final dir = await data.privateDirectory.createTemp('.sync-');
  final staged = <String, File>{};
  try {
    final transfer = await _transfer(
      channel,
      data,
      host,
      dir,
      staged,
      progress,
    );
    if (host) {
      _checkReceipt(await channel.receive('mobile-imported'), transfer.sent);
    }
    progress('正在合并记录和附件…');
    final count = await data.merge(transfer.incoming, Map.unmodifiable(staged));
    if (!host)
      await channel.send('mobile-imported', {'receipt': transfer.received});
    return (count, transfer);
  } finally {
    for (final file in staged.values) {
      if (await file.exists()) await file.delete();
    }
    await dir.delete();
  }
}

/// The host accepts one session at a time. A displayed code is temporary.
/// A separate pairing key is saved only after successful import on both ends.
Future<int> hostSync(
  Socket socket,
  SyncPair pair,
  SyncData data, {
  required bool pairing,
  required Future<bool> Function(String check) approve,
  required void Function(String message) progress,
}) async {
  final ch = _Channel(socket, pair._secret);
  try {
    await ch.connect(true);
    final hello = await ch.receive(
      'mobile-hello',
      timeout: const Duration(seconds: 12),
    );
    if (hello['syncVersion'] != _syncVersion) {
      await ch.send('host-hello', {
        'syncVersion': _syncVersion,
        'allow': false,
      });
      throw _incompatibleVersion;
    }
    if (hello['pair'] != pairing) throw const SyncError('请在两端选择相同的配对方式。');
    final check = hello['check'];
    if (check is! String || !RegExp(r'^\d{6}$').hasMatch(check)) {
      throw const SyncError('手机识别码无效。');
    }
    final allow = !pairing || await approve(check).timeout(_timeLimit);
    await ch.send('host-hello', {'syncVersion': _syncVersion, 'allow': allow});
    if (!allow) throw const SyncError('已拒绝配对，没有传输实验记录。');
    final (count, transfer) = await _exchange(ch, data, true, progress);
    final linked = pairing ? await SyncPair.create(pair.address) : pair;
    await ch.send('host-imported', {
      'receipt': transfer.received,
      if (pairing) 'key': linked.code,
    });
    _checkReceipt(await ch.receive('mobile-saved'), transfer.received);
    await data.storePair(linked);
    await transfer.confirm();
    await ch.send('complete', {'receipt': transfer.sent});
    await socket.close().timeout(const Duration(seconds: 10));
    return count;
  } finally {
    ch.close();
  }
}

Future<int> phoneSync(
  Socket socket,
  SyncPair pair,
  SyncData data, {
  required bool pairing,
  required void Function(String message) progress,
}) async {
  final ch = _Channel(socket, pair._secret);
  try {
    await ch.connect(false);
    final check = Random.secure().nextInt(1000000).toString().padLeft(6, '0');
    await ch.send('mobile-hello', {
      'syncVersion': _syncVersion,
      'pair': pairing,
      'check': check,
    });
    if (pairing) progress('核对码  $check  ·  请在电脑上确认');
    final ack = await ch.receive('host-hello');
    if (ack['syncVersion'] != _syncVersion) throw _incompatibleVersion;
    if (ack['allow'] != true) throw const SyncError('电脑拒绝了本次配对。');
    final (count, transfer) = await _exchange(ch, data, false, progress);
    progress('等待电脑确认合并结果…');
    final reply = await ch.receive('host-imported');
    _checkReceipt(reply, transfer.sent);
    final linked = pairing
        ? SyncPair.manual(pair.address.address, reply['key'] as String)
        : pair;
    await data.storePair(linked);
    await ch.send('mobile-saved', {'receipt': transfer.sent});
    _checkReceipt(await ch.receive('complete'), transfer.received);
    await transfer.confirm();
    return count;
  } finally {
    ch.close();
  }
}
