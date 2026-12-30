import 'dart:async' show StreamIterator;
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/auto_sync.dart';
import 'package:labnote/model.dart';
import 'package:labnote/sync_channel.dart';

Future<void> _loopback(
  Future<void> Function(Socket host, Socket mobile) run,
) async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final accepted = server.first;
  final client = await Socket.connect(server.address, server.port);
  final host = await accepted;
  try {
    await run(host, client);
  } finally {
    client.destroy();
    host.destroy();
    await server.close();
  }
}

Future<void> _sync(LabStore desktop, LabStore phone, SyncPair pair) =>
    _loopback((host, client) async {
      await Future.wait([
        hostSync(
          host,
          pair,
          storeSyncData(desktop, (_) async {}),
          pairing: false,
          approve: (_) async =>
              fail('An existing pair must not ask to re-pair'),
          progress: (_) {},
        ),
        phoneSync(
          client,
          pair,
          storeSyncData(phone, (_) async {}),
          pairing: false,
          progress: (_) {},
        ),
      ]);
    });

// A 0.1.0 peer omits syncVersion; 0.1.1 understands trash but not purges.
// Exercise both directions without adding a protocol downgrade to the app.
Future<void> _legacyHello(
  Socket socket,
  SyncPair pair, {
  required bool host,
  required int? version,
}) async {
  final random = Random.secure();
  final own = List.generate(16, (_) => random.nextInt(256));
  final stream = StreamIterator<Uint8List>(socket);
  socket.add(own);
  await socket.flush();
  final input = BytesBuilder();
  while (input.length < 16) {
    if (!await stream.moveNext()) fail('Missing peer challenge');
    input.add(stream.current);
  }
  final other = input.takeBytes().sublist(0, 16);
  String hex(List<int> bytes) => bytes
      .map((n) => n.toRadixString(16).padLeft(2, '0'))
      .join()
      .toUpperCase();
  final name = host ? 'host-hello' : 'mobile-hello';
  final aad =
      'LabNote/1/${hex(host ? own : other)}/${hex(host ? other : own)}/$name';
  final message = <String, Object>{
    if (version != null) 'syncVersion': version,
    if (host) 'allow': true,
    if (!host) 'pair': true,
    if (!host) 'check': '654321',
  };
  final key = SecretKey([
    for (int i = 0; i < pair.code.length; i += 2)
      int.parse(pair.code.substring(i, i + 2), radix: 16),
  ]);
  final box = await AesGcm.with128bits().encrypt(
    utf8.encode(jsonEncode(message)),
    secretKey: key,
    aad: utf8.encode(aad),
  );
  final bytes = box.concatenation();
  socket.add((ByteData(4)..setUint32(0, bytes.length)).buffer.asUint8List());
  socket.add(bytes);
  await socket.flush();
  // Drain the connection, allowing the new endpoint to close it first.
  while (await stream.moveNext()) {}
}

void main() {
  late Directory sandbox;
  late SyncPair pair;
  late LabStore desktop, phone;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('labnote-delete-sync-');
    desktop = await LabStore.open(Directory('${sandbox.path}/computer'));
    phone = await LabStore.open(Directory('${sandbox.path}/mobile'));
    pair = await SyncPair.create(InternetAddress('192.168.1.22'));
  });
  tearDown(() async {
    desktop.dispose();
    phone.dispose();
    await sandbox.delete(recursive: true);
  });

  const original = [0xff, 0xd8, 0x19, 0x27, 0xff, 0xd9];
  Future<String> photoRecord() async {
    final image = await File(
      '${sandbox.path}/image.jpg',
    ).writeAsBytes(original);
    final name = await phone.importFile(image);
    await phone.save(
      LabRecord(
        title: '光刻记录',
        sample: 'A1',
        steps: [
          LabStep(title: '曝光'),
          LabStep(title: '显微观察', files: [name]),
          LabStep(title: '复查'),
        ],
      ),
    );
    return name;
  }

  test('step tombstone travels with the photo and restores in place', () async {
    final image = await photoRecord();
    final fresh = phone.records.single;
    final before = await phone.snapshot();
    expect(before['schema'], notebookSchema);
    await phone.setDeleted(fresh, true, step: fresh.steps[1]);
    // The destination has never seen the photo before the step was removed.
    await _sync(desktop, phone, pair);
    final hidden = desktop.records.single;
    expect(hidden.steps.map((s) => s.title), ['曝光', '复查']);
    expect(hidden.deletedSteps.single.id, fresh.steps[1].id);
    expect(await desktop.mediaFile(image).readAsBytes(), original);
    expect(await desktop.mergeSnapshot(before), 0);
    await _sync(desktop, phone, pair);
    expect(phone.records.single.deletedSteps, hasLength(1));
    await desktop.setDeleted(hidden, false, step: hidden.deletedSteps.single);
    await _sync(desktop, phone, pair);
    for (final store in [desktop, phone]) {
      final restored = store.records.single;
      expect(restored.deletedSteps, isEmpty);
      expect(restored.steps.map((s) => s.id), fresh.steps.map((s) => s.id));
      expect(restored.steps[1].files.single, image);
      expect(await store.mediaFile(image).readAsBytes(), original);
    }
  });

  test(
    'a stale offline replica cannot resurrect a deleted record or undo a restore',
    () async {
      final image = await photoRecord();
      final id = phone.records.single.id;
      final replica = await LabStore.open(Directory('${sandbox.path}/offline'));
      try {
        await _sync(replica, phone, pair);
        await phone.setDeleted(phone.records.single, true);
        await _sync(desktop, phone, pair);
        final deleted = await desktop.snapshot();
        // The offline computer still holds the earlier undeleted version.
        await _sync(replica, phone, pair);
        for (final store in [desktop, phone, replica]) {
          expect(store.records, isEmpty);
          expect(store.trash.single.id, id);
          expect(await store.mediaFile(image).readAsBytes(), original);
        }
        await desktop.setDeleted(desktop.trash.single, false);
        await _sync(desktop, phone, pair);
        await _sync(replica, phone, pair);
        expect(await phone.mergeSnapshot(deleted), 0);
        await _sync(desktop, phone, pair);
        for (final store in [desktop, phone, replica]) {
          expect(store.trash, isEmpty);
          expect(store.records.single.id, id);
          expect(store.records.single.steps[1].files.single, image);
          expect(await store.mediaFile(image).readAsBytes(), original);
        }
      } finally {
        replica.dispose();
      }
    },
  );

  test(
    'An offline photo, new fields and template survive remote clearing over the real transport',
    () async {
      await desktop.save(
        LabRecord(title: '照片', sample: 'A', otherSamples: ['B'], batch: 'B-1'),
      );
      await _sync(desktop, phone, pair);
      expect(phone.current!.samples, ['A', 'B']);
      await desktop.setDeleted(desktop.current!, true);
      await desktop.emptyTrash(desktop.dataVersion);
      await phone.saveTemplate(null, '测量', ['单位']);
      final file = File(sandbox.path + '/new.png')..writeAsBytesSync(original);
      final name = await phone.importFile(file);
      await phone.addStep(LabStep(title: '新增照片', files: [name]));
      await _sync(desktop, phone, pair);
      for (final store in [desktop, phone]) {
        expect(store.records.single.title, contains('冲突副本'));
        expect(store.records.single.batch, 'B-1');
        expect(store.customTemplates.values.single, ['测量', '单位']);
        expect(store.mediaFile(name).readAsBytesSync(), original);
      }
      await _sync(desktop, phone, pair);
      expect(desktop.records.single.toJson(), phone.records.single.toJson());
    },
  );

  for (final wholeRecord in [false, true]) {
    test(
      'permanently deleted ${wholeRecord ? 'record' : 'step'} survives repeated sync with stale peers',
      () async {
        final name = await photoRecord();
        final before = await phone.snapshot();
        await _sync(desktop, phone, pair);
        final deleting = wholeRecord ? phone : desktop;
        final stale = wholeRecord ? desktop : phone;
        final record = deleting.records.single;
        await deleting.setDeleted(
          record,
          true,
          step: wholeRecord ? null : record.steps[1],
        );
        await deleting.emptyTrash(deleting.dataVersion);
        // The stale peer is missing the original file. Its reference has
        // been permanently removed and must not prevent a sync.
        await stale.mediaFile(name).delete();
        await _sync(desktop, phone, pair);
        await stale.mergeSnapshot(before);
        await _sync(desktop, phone, pair);
        for (final store in [desktop, phone]) {
          expect(store.trashCount, 0);
          expect(store.fileNames, isEmpty);
          if (wholeRecord) {
            expect(store.records, isEmpty);
          } else {
            expect(store.records.single.allSteps.map((s) => s.title), [
              '曝光',
              '复查',
            ]);
          }
          expect((await store.snapshot())['purged'], [
            wholeRecord ? record.id : '${record.id}/${record.steps[1].id}',
          ]);
        }
      },
    );
  }

  for (final version in <int?>[null, 2, 3, 4, 5, 6, 7, 8]) {
    for (final oldHost in [true, false]) {
      test(
        'reject ${version == null
            ? '0.1.0'
            : version == 2
            ? '0.1.1'
            : version == 3
            ? '0.2.0'
            : version == 4
            ? '1.0.x'
            : version == 7
            ? '2.0.x'
            : '1.1.0'} ${oldHost ? 'desktop' : 'phone'} before pairing or data access',
        () async {
          final stage = Directory('${sandbox.path}/must-not-create');
          Never unexpected() =>
              fail('Legacy session accessed data or accepted trust');
          final guarded = SyncData(
            privateDirectory: stage,
            names: unexpected,
            mediaFile: (_) => unexpected(),
            snapshot: (_) => unexpected(),
            merge: (_, _) => unexpected(),
            storePair: (_) => unexpected(),
            localEpoch: unexpected,
            markSynced: (_, _) => unexpected(),
          );
          await _loopback((host, mobile) async {
            final current = oldHost
                ? phoneSync(
                    mobile,
                    pair,
                    guarded,
                    pairing: true,
                    progress: (_) {},
                  )
                : hostSync(
                    host,
                    pair,
                    guarded,
                    pairing: true,
                    approve: (_) => unexpected(),
                    progress: (_) {},
                  );
            await Future.wait([
              expectLater(
                current,
                throwsA(
                  isA<SyncError>().having(
                    (e) => e.message,
                    'message',
                    contains('2.3.0'),
                  ),
                ),
              ),
              _legacyHello(
                oldHost ? host : mobile,
                pair,
                host: oldHost,
                version: version,
              ),
            ]);
          });
          expect(await stage.exists(), isFalse);
        },
      );
    }
  }
}
