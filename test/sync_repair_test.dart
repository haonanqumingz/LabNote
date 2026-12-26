import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/auto_sync.dart';
import 'package:labnote/model.dart';
import 'package:labnote/sync_channel.dart';

Future<void> _until(bool Function() condition) async {
  final clock = Stopwatch()..start();
  while (!condition()) {
    if (clock.elapsed > const Duration(seconds: 10)) {
      fail('The sync state did not change in time');
    }
    await Future<void>.delayed(const Duration(milliseconds: 15));
  }
}

File _pairing(LabStore store) => File('${store.rootPath}/.labnote-pair.json');

void main() {
  late Directory temp;
  late LabStore phone, desktop;
  late String photo;
  const original = [0xff, 0xd8, 12, 34, 56, 0xff, 0xd9];

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('labnote-sync-repair-');
    desktop = await LabStore.open(Directory('${temp.path}/desktop'));
    phone = await LabStore.open(Directory('${temp.path}/phone'));
    final key = await SyncPair.create(InternetAddress('192.168.33.10'));
    for (final store in [desktop, phone]) {
      await store.setAutoSync(true);
      await _pairing(store).writeAsString(jsonEncode({'pair': key.qrText}));
    }
    final image = await File('${temp.path}/image.jpg').writeAsBytes(original);
    photo = await phone.importFile(image);
    await phone.save(
      LabRecord(
        title: '观察',
        sample: 'A1',
        steps: [
          LabStep(title: '照片', files: [photo]),
        ],
      ),
    );
  });

  tearDown(() async {
    desktop.dispose();
    phone.dispose();
    await temp.delete(recursive: true);
  });

  Future<void> exchange({bool missing = false}) async {
    final server = AutoSync.loopback(desktop, desktop: true, port: 0);
    AutoSync? client;
    try {
      server.start();
      await _until(() => server.listeningPort != null);
      expect(desktop.syncDisplay, '等待手机');
      client = AutoSync.loopback(
        phone,
        desktop: false,
        port: server.listeningPort!,
      )..start();
      for (final job in [server, client]) {
        await _until(() => job.status == '自动同步完成' || job.lastError != null);
        if (missing) {
          expect(job.lastError, contains('两端都缺少 1 个附件'));
        } else {
          expect(job.lastError, isNull);
        }
      }
    } finally {
      await client?.pause();
      client?.dispose();
      await server.pause();
      server.dispose();
    }
  }

  test(
    'either endpoint can repair a missing file without a revision change',
    () async {
      await exchange();
      final rev = phone.records.single.revision;
      for (final damaged in [desktop, phone]) {
        await damaged.mediaFile(photo).delete();
        await exchange();
        expect(await damaged.mediaFile(photo).readAsBytes(), original);
        expect(damaged.records.single.revision, rev);
        expect(damaged.syncDisplay, startsWith('上次'));
      }
      await phone.mediaFile(photo).delete();
      await phone.addStep(LabStep(title: '补录文字'));
      await exchange();
      expect(desktop.records.single.steps.last.title, '补录文字');
      expect(await phone.mediaFile(photo).readAsBytes(), original);
    },
  );

  test(
    'a missing file on both sides preserves each store and previous success until repair',
    () async {
      await exchange();
      final last = [desktop.lastSynced, phone.lastSynced];
      expect(last, everyElement(isNotNull));
      for (final store in [desktop, phone]) {
        await store.mediaFile(photo).delete();
      }
      await desktop.save(LabRecord(title: '电脑补充', sample: 'D'));
      await phone.save(LabRecord(title: '手机补充', sample: 'P'));
      await exchange(missing: true);
      expect([desktop.lastSynced, phone.lastSynced], last);
      expect(
        desktop.records.map((r) => r.sample),
        unorderedEquals(['A1', 'D']),
      );
      expect(phone.records.map((r) => r.sample), unorderedEquals(['A1', 'P']));
      for (final store in [desktop, phone]) {
        expect(store.syncDisplay, '缺少附件');
        expect(store.syncLabel, '待同步');
        expect(
          store.records.singleWhere((r) => r.sample == 'A1').steps.single.files,
          [photo],
        );
      }
      await desktop.importFile(File('${temp.path}/image.jpg'));
      await exchange();
      for (final store in [desktop, phone]) {
        expect(store.records, hasLength(3));
        expect(store.syncDisplay, startsWith('上次'));
        expect(await store.mediaFile(photo).readAsBytes(), original);
      }
    },
  );

  test(
    'desktop releases a stale listener and retries only its paired address',
    () async {
      var assigned = true;
      final before = await _pairing(desktop).readAsString();
      final checked = <String>{};
      final job = AutoSync.loopback(
        desktop,
        desktop: true,
        port: 0,
        interval: const Duration(milliseconds: 100),
        hasAddress: (ip) async {
          checked.add(ip.address);
          return assigned;
        },
      );
      try {
        job.start();
        await _until(() => job.listeningPort != null);
        assigned = false;
        await _until(() => desktop.syncDisplay == '检查地址');
        expect(job.listeningPort, isNull);
        assigned = true;
        await _until(() => job.listeningPort != null);
        expect(desktop.syncDisplay, '等待手机');
        expect(checked, {InternetAddress.loopbackIPv4.address});
        expect(await _pairing(desktop).readAsString(), before);
      } finally {
        await job.pause();
        job.dispose();
      }
    },
  );

  test(
    'failed reconnect and missing pairing never erase the last successful time',
    () async {
      await exchange();
      final previous = phone.lastSynced;
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = server.port;
      await server.close();
      final job = AutoSync.loopback(phone, desktop: false, port: port);
      try {
        job.start();
        await _until(() => phone.syncDisplay == '连接失败');
        expect(phone.lastSynced, previous);
        await job.pause();
        await phone.setAutoSync(false);
        await _pairing(phone).delete();
        job.start();
        await _until(() => phone.syncDisplay == '未配对');
        expect(phone.lastSynced, previous);
      } finally {
        await job.pause();
        job.dispose();
      }
    },
  );
  test(
    'Unsent drafts and private audio survive remote permanent deletion',
    () async {
      await exchange();
      final r = phone.current!;
      final id = r.id;
      final recording = File(phone.rootPath + '/recording-01.m4a')
        ..writeAsBytesSync([1, 2, 3]);
      final drafts = {
        'experiment.$id': 'note',
        'experiment.copy.$id': 'copy',
        'step.$id.new': 'unsent',
        'step.$id.' + r.steps.single.id: 'edited',
        'audio.$id': jsonEncode({'file': 'recording-01.m4a'}),
      };
      drafts.forEach(phone.writeDraft);
      await desktop.setDeleted(
        desktop.current!,
        true,
        step: desktop.current!.steps.single,
      );
      await desktop.emptyTrash(desktop.dataVersion);
      await exchange();
      final first = phone.readDraft('step.$id.' + r.steps.single.id);
      await desktop.setDeleted(desktop.current!, true);
      await desktop.emptyTrash(desktop.dataVersion);
      await exchange();
      final base = phone.rootPath;
      phone.dispose();
      phone = await LabStore.open(Directory(base));
      expect(phone.records, isEmpty);
      expect(recording.existsSync(), isTrue);
      expect(first, 'edited');
      for (final e in drafts.entries) {
        expect(phone.readDraft(e.key), e.value);
        expect(desktop.readDraft(e.key), isNull);
      }
      expect(jsonEncode(phone.backupData()), isNot(contains('unsent')));
    },
  );
  test(
    'A damaged file with the original name is replaced from the intact device',
    () async {
      await exchange();
      for (final recipient in [desktop, phone]) {
        await recipient
            .mediaFile(photo)
            .writeAsBytes(List.filled(original.length, 0));
        await exchange();
        expect(await recipient.mediaFile(photo).readAsBytes(), original);
        final saved =
            Directory(recipient.rootPath + '/damaged').listSync().single
                as File;
        expect(saved.readAsBytesSync(), List.filled(original.length, 0));
      }
    },
  );
  test(
    'Corrupt on both devices: keep records and the previous success until repaired',
    () async {
      await exchange();
      final last = [desktop.lastSynced, phone.lastSynced];
      for (final store in [desktop, phone]) {
        await store.mediaFile(photo).writeAsBytes([0, 1, 2, 3, 4, 5, 6]);
      }
      await phone.addStep(LabStep(title: '未传输'));
      await exchange(missing: true);
      expect([desktop.lastSynced, phone.lastSynced], last);
      expect(desktop.current!.steps, hasLength(1));
      expect(phone.current!.steps, hasLength(2));
      expect(phone.syncDisplay, '缺少附件');
      await desktop.importFile(File(temp.path + '/image.jpg'));
      await exchange();
      expect(await phone.mediaFile(photo).readAsBytes(), original);
      expect(desktop.current!.steps, hasLength(2));
    },
  );
  test(
    'History-only and trash media are checked before restoring a revision',
    () async {
      final old = phone.current!;
      await phone.save(old.edit(steps: []));
      final current = phone.current!;
      expect(phone.mediaLocations()[photo], contains('历史版本'));
      await phone.mediaFile(photo).writeAsBytes([1]);
      await expectLater(phone.restoreVersion(current, old), throwsStateError);
      expect(phone.current!.revision, current.revision);
      await phone.importFile(File(temp.path + '/image.jpg'));
      await phone.restoreVersion(current, old);
      await phone.setDeleted(phone.current!, true);
      expect(phone.mediaLocations()[photo], contains('回收站'));
    },
  );
  test('Reimporting an original repairs a truncated file', () async {
    await phone.mediaFile(photo).writeAsBytes([]);
    expect(await phone.importFile(File(temp.path + '/image.jpg')), photo);
    expect(await phone.mediaFile(photo).readAsBytes(), original);
  });
  test(
    'A previous successful exchange does not imply a link after unpairing',
    () async {
      await exchange();
      phone.setSyncStatus('未配对');
      expect(phone.lastSynced, isNotNull);
      expect(phone.syncLabel, '未配对');
    },
  );
}
