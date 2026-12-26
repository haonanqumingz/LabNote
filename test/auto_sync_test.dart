import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/auto_sync.dart';
import 'package:labnote/model.dart';
import 'package:labnote/sync_channel.dart';

Future<void> _until(bool Function() condition) async {
  final elapsed = Stopwatch()..start();
  while (!condition()) {
    if (elapsed.elapsed > const Duration(seconds: 10)) {
      fail('Automatic synchronization did not reach the expected state');
    }
    await Future<void>.delayed(const Duration(milliseconds: 15));
  }
}

File _credentials(LabStore store) =>
    File('${store.rootPath}/.labnote-pair.json');

void main() {
  late Directory sandbox;
  late LabStore desktop, phone;
  late SyncPair pair;
  final schedulers = <AutoSync>[];
  final local = InternetAddress.loopbackIPv4;

  AutoSync schedule(
    LabStore store, {
    int port = 0,
    Duration interval = const Duration(seconds: 60),
  }) {
    final job = AutoSync.loopback(
      store,
      desktop: store == desktop,
      port: port,
      interval: interval,
    );
    schedulers.add(job);
    return job;
  }

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('labnote_autosync_');
    desktop = await LabStore.open(Directory('${sandbox.path}/desktop'));
    phone = await LabStore.open(Directory('${sandbox.path}/phone'));
    pair = await SyncPair.create(InternetAddress('192.168.15.83'));
    for (final store in [desktop, phone]) {
      await store.setAutoSync(true);
      await _credentials(
        store,
      ).writeAsString(jsonEncode({'pair': pair.qrText}));
    }
  });

  tearDown(() async {
    for (final job in schedulers) {
      await job.pause();
      job.dispose();
    }
    schedulers.clear();
    desktop.dispose();
    phone.dispose();
    await sandbox.delete(recursive: true);
  });

  test(
    'disabled, missing and non-private pairings never start a listener',
    () async {
      await desktop.setAutoSync(false);
      final job = schedule(desktop)..start();
      expect(job.status, '自动同步未开启');
      expect(job.listeningPort, isNull);
      await job.pause();
      await _credentials(desktop).delete();
      await desktop.setAutoSync(true);
      job.start();
      await _until(() => job.status == '请先配对设备');
      expect(job.listeningPort, isNull);
      await job.pause();
      await _credentials(
        desktop,
      ).writeAsString(jsonEncode({'pair': 'LABNOTE-1|8.8.8.8|${pair.code}'}));
      job.start();
      await _until(() => job.status == '配对信息无效，请重新配对');
      expect(job.listeningPort, isNull);
    },
  );

  test(
    'a failed bind retries; repeated starts reuse one port and pause releases it',
    () async {
      final block = await ServerSocket.bind(local, 0);
      final port = block.port;
      final job = schedule(
        desktop,
        port: port,
        interval: const Duration(milliseconds: 120),
      );
      try {
        job.start();
        await _until(() => job.status == '等待局域网重连');
      } finally {
        await block.close();
      }
      await _until(() => job.listeningPort == port);
      job.start();
      job.start();
      expect(job.listeningPort, port);
      await job.pause();
      final manual = await ServerSocket.bind(local, port);
      try {
        await Future<void>.delayed(const Duration(milliseconds: 180));
        expect(job.listeningPort, isNull);
      } finally {
        await manual.close();
      }
      job.start();
      await _until(() => job.listeningPort == port);
      await desktop.setAutoSync(false);
      job.start();
      await job.pause();
      expect(job.listeningPort, isNull);
    },
  );

  test(
    'paired schedulers exchange both stores, run periodically and preserve credentials',
    () async {
      await desktop.save(LabRecord(title: '电脑实验', sample: 'D1'));
      await phone.save(LabRecord(title: '手机实验', sample: 'A1'));
      final before = await _credentials(phone).readAsString();
      final host = schedule(desktop)..start();
      await _until(() => host.listeningPort != null);
      final client = schedule(
        phone,
        port: host.listeningPort!,
        interval: const Duration(milliseconds: 250),
      );
      client.start();
      client.start();
      await _until(
        () => desktop.records.length == 2 && phone.records.length == 2,
      );
      await phone.save(LabRecord(title: '后续实验', sample: 'A2'));
      await _until(() => desktop.records.length == 3);
      await client.pause();
      await host.pause();
      expect(phone.syncLabel, '已同步');
      expect(desktop.syncLabel, '已同步');
      expect(
        phone.records.map((r) => r.id).toSet(),
        desktop.records.map((r) => r.id).toSet(),
      );
      expect(await _credentials(phone).readAsString(), before);
      expect(await _credentials(desktop).readAsString(), before);
    },
  );

  test(
    'automatic listener refuses a new pairing and drains one in-flight exchange before resuming',
    () async {
      final host = schedule(desktop)..start();
      await _until(() => host.listeningPort != null);
      final data = storeSyncData(phone, (_) async {});
      final wrong = await Socket.connect(local, host.listeningPort!);
      await expectLater(
        phoneSync(wrong, pair, data, pairing: true, progress: (_) {}),
        throwsA(anyOf(isA<SyncError>(), isA<SocketException>())),
      );
      await _until(() => host.status.contains('未完成'));
      expect(desktop.records, isEmpty);
      await phone.save(LabRecord(title: '仅在配对成功后传输', sample: 'S1'));
      final socket = await Socket.connect(local, host.listeningPort!);
      try {
        await _until(() => host.status == '正在自动同步');
        var drained = false;
        final pausing = host.pause().then((_) {
          drained = true;
        });
        host.start();
        host.start();
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(drained, isFalse);
        expect(host.listeningPort, isNull);
        await phoneSync(socket, pair, data, pairing: false, progress: (_) {});
        await pausing;
        await _until(() => host.listeningPort != null);
        expect(desktop.records.single.sample, 'S1');
      } finally {
        socket.destroy();
      }
    },
  );
}
