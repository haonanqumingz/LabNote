import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/model.dart';
import 'package:labnote/flow.dart';
import 'package:labnote/sync.dart';
import 'package:labnote/sync_channel.dart';

class _Store {
  final Set<String> records;
  final files = <String, File>{};
  final Directory folder = Directory.systemTemp.createTempSync(
    'labnote-sync-test-',
  );
  SyncPair? pair;
  int marked = 0;
  int sent = 0;
  bool failImport = false;

  _Store(String first) : records = {first} {
    addTearDown(() async {
      for (final file in files.values) {
        if (await file.exists()) await file.delete();
      }
      // A leftover staging directory must fail this test.
      await folder.delete();
    });
  }

  String add(List<int> bytes, String ext) {
    final name = '${sha256.convert(bytes)}.$ext';
    files[name] = File('${folder.path}/$name')..writeAsBytesSync(bytes);
    return name;
  }

  SyncData get io => SyncData(
    privateDirectory: folder,
    names: () => files.keys.toSet(),
    mediaFile: (name) {
      sent++;
      return files[name]!;
    },
    snapshot: (skip) async {
      expect(skip, files.keys.toSet());
      return {'records': records.toList()};
    },
    merge: (value, staged) async {
      if (failImport) throw const SyncError('导入失败');
      final before = records.length;
      records.addAll((value['records'] as List).cast<String>());
      for (final item in staged.entries) {
        files[item.key] = await item.value.rename('${folder.path}/${item.key}');
      }
      return records.length - before;
    },
    storePair: (value) async {
      pair = value;
    },
    localEpoch: () => 0,
    markSynced: (_, _) async {
      marked++;
    },
  );
}

Future<List<int>> _exchange(
  SyncData desk,
  SyncData phone,
  SyncPair hostPair, {
  SyncPair? mobilePair,
  bool pairing = true,
  bool allow = true,
  void Function(String)? report,
}) async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final incoming = server.first;
  final client = await Socket.connect(server.address, server.port);
  final socket = await incoming;
  String? check;
  final log = <String>[];
  void notify(String message) {
    log.add(message);
    report?.call(message);
  }

  try {
    final result = await Future.wait([
      hostSync(
        socket,
        hostPair,
        desk,
        pairing: pairing,
        progress: notify,
        approve: (v) async {
          check = v;
          return allow;
        },
      ),
      phoneSync(
        client,
        mobilePair ?? hostPair,
        phone,
        pairing: pairing,
        progress: notify,
      ),
    ]);
    if (pairing) {
      expect(check, matches(RegExp(r'^\d{6}$')));
      expect(log.any((v) => v.contains(check!)), isTrue);
    } else {
      expect(check, isNull);
    }
    return result;
  } finally {
    socket.destroy();
    client.destroy();
    await server.close();
  }
}

void main() {
  final privateIp = InternetAddress('192.168.20.7');
  test(
    'QR and manual input accept only a private numeric address and full key',
    () async {
      final invite = await SyncPair.create(privateIp);
      expect(SyncPair.parse(invite.qrText).address.address, privateIp.address);
      expect(
        SyncPair.manual(privateIp.address, invite.grouped.toLowerCase()).code,
        invite.code,
      );
      for (final host in [
        'example.com',
        '127.0.0.1',
        '8.8.8.8',
        '172.32.0.1',
        '::1',
      ]) {
        expect(
          () => SyncPair.manual(host, invite.code),
          throwsA(isA<SyncError>()),
        );
      }
      expect(
        () => SyncPair.manual(privateIp.address, '123456'),
        throwsA(isA<SyncError>()),
      );
      expect(
        () => SyncPair.parse('https://example.org'),
        throwsA(isA<SyncError>()),
      );
    },
  );

  test(
    'loopback exchanges more than 24 MiB of files, persists a new key, skips received files and confirms both imports',
    () async {
      final invite = await SyncPair.create(privateIp);
      final desktop = _Store('电脑备注');
      final phone = _Store('手机记录');
      final size = 12 * 1024 * 1024 + 23;
      desktop.add([11, 2, 3, 5], 'jpg');
      final audio = phone.add(Uint8List(size)..last = 229, 'm4a');
      final photo = phone.add(Uint8List(size)..first = 157, 'png');
      expect(await _exchange(desktop.io, phone.io, invite), [1, 1]);
      expect(desktop.records, phone.records);
      expect(desktop.files.keys.toSet(), phone.files.keys.toSet());
      for (final file in [audio, photo]) {
        expect(await desktop.files[file]!.length(), size);
        final hash = await sha256.bind(desktop.files[file]!.openRead()).first;
        expect(hash.toString(), file.split('.').first);
      }
      expect(desktop.pair!.code, isNot(invite.code));
      expect(phone.pair!.code, desktop.pair!.code);
      expect(
        await _exchange(
          desktop.io,
          phone.io,
          desktop.pair!,
          pairing: false,
          mobilePair: phone.pair,
        ),
        [0, 0],
      );
      expect([desktop.sent, phone.sent], [1, 2]);
      expect([desktop.marked, phone.marked], [2, 2]);
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  for (final reason in [
    'incorrect code',
    'rejected',
    'invalid snapshot',
    'corrupt media',
  ]) {
    test('no sync success or new trust after $reason', () async {
      final desktop = _Store('d');
      final phone = _Store('p');
      final image = phone.add([1, 2, 3], 'jpg');
      if (reason == 'corrupt media') {
        await phone.files[image]!.writeAsBytes([4, 5, 6]);
      }
      final invite = await SyncPair.create(privateIp);
      phone.failImport = reason == 'invalid snapshot';
      final clientKey = reason == 'incorrect code'
          ? await SyncPair.create(privateIp)
          : invite;
      await expectLater(
        _exchange(
          desktop.io,
          phone.io,
          invite,
          mobilePair: clientKey,
          allow: reason != 'rejected',
        ),
        throwsA(isA<SyncError>()),
      );
      expect(desktop.records, {'d'});
      expect(phone.records, {'p'});
      expect([desktop.marked, phone.marked], [0, 0]);
      expect([desktop.pair, phone.pair], [null, null]);
    });
  }

  test(
    'multiple metadata and index pages arrive once, without copying shared files',
    () async {
      final pair = await SyncPair.create(privateIp);
      final volume = await Directory.systemTemp.createTemp('labnote-wire-');
      addTearDown(() => volume.delete(recursive: true));
      final rows = List.generate(
        131,
        (index) => {'title': '第 $index 项', 'revision': index},
      );
      final common = {
        for (int i = 0; i < 15000; i++)
          i.toRadixString(16).padLeft(64, '0') + '.jpg',
      };
      int committed = 0, marked = 0;
      SyncData endpoint(bool phone) => SyncData(
        privateDirectory: volume,
        names: () => common,
        mediaFile: (_) => fail('No attachment should be retransmitted'),
        snapshot: (_) async => {
          'records': phone ? rows : [],
          'other': [1, 2],
        },
        merge: (value, files) async {
          expect(files, isEmpty);
          expect(value['other'], [1, 2]);
          expect(value['records'], phone ? isEmpty : equals(rows));
          committed++;
          return (value['records'] as List).length;
        },
        storePair: (_) async {},
        localEpoch: () => 7,
        markSynced: (epoch, sent) async {
          expect(epoch, 7);
          expect(sent['records'], phone ? equals(rows) : isEmpty);
          marked++;
        },
      );
      final log = <String>[];
      expect(
        await _exchange(
          endpoint(false),
          endpoint(true),
          pair,
          pairing: false,
          report: log.add,
        ),
        [131, 0],
      );
      expect(committed, 2);
      expect(marked, 2);
      expect(
        log,
        containsAllInOrder([
          '正在接收实验记录 64/131',
          '正在接收实验记录 128/131',
          '正在接收实验记录 131/131',
        ]),
      );
      expect(
        log,
        containsAllInOrder(['正在接收附件索引 1024/15000', '正在接收附件索引 15000/15000']),
      );
      committed = 0;
      marked = 0;
      await expectLater(
        _exchange(
          endpoint(false),
          endpoint(true),
          pair,
          pairing: false,
          report: (message) {
            if (message == '正在发送实验记录 64/131') throw const SyncError('模拟中途断开');
          },
        ),
        throwsA(anyOf(isA<SyncError>(), isA<SocketException>())),
      );
      expect(committed, 0);
      expect(marked, 0);
      expect(volume.listSync(), isEmpty);
    },
  );

  group('version-bound receipts', () {
    late Directory root;
    late LabStore desktop, phone;
    late SyncPair pair;
    setUp(() async {
      root = await Directory.systemTemp.createTemp('labnote-receipt-');
      desktop = await LabStore.open(Directory(root.path + '/desktop'));
      phone = await LabStore.open(Directory(root.path + '/phone'));
      pair = await SyncPair.create(privateIp);
      final a = LabSample(label: 'SOI-03', batch: 'A1');
      final b = LabSample(label: 'SOI-04', batch: 'A1');
      await phone.save(
        LabRecord(
          title: '逐片实测',
          participants: [a, b],
          steps: [
            LabStep(title: '共同处理', sampleIds: [a.id, b.id]),
            LabStep(
              title: '读数',
              kind: 'measurement',
              sampleIds: [b.id],
              reading: LabReading(
                metric: '膜厚',
                method: '台阶仪',
                point: 'P01',
                repeat: 2,
                value: '120.00',
                unit: 'nm',
              ),
            ),
          ],
        ),
      );
    });
    tearDown(() async {
      desktop.dispose();
      phone.dispose();
      await root.delete(recursive: true);
    });
    Future<List<int>> exchange({
      Future<void> Function(SyncPair)? saveDesktop,
      Future<void> Function(SyncPair)? savePhone,
    }) => _exchange(
      storeSyncData(desktop, saveDesktop ?? (_) async {}),
      storeSyncData(phone, savePhone ?? (_) async {}),
      pair,
      pairing: false,
    );

    test('v9 手机现场记录同炉备注、位置、跳过，电脑更正后双向一致', () async {
      const project = '现场记录';
      final a = LabSample(label: 'A', location: '柜 1'),
          b = LabSample(label: 'B');
      final task = FlowTask(name: '退火'), skip = FlowTask(name: '检查');
      FlowWorkspace w(LabStore db) => FlowWorkspace(db, project);
      await w(desktop).addSamples(
        [a, b],
        plan: FlowPlan(
          name: '方案',
          stages: [
            FlowStage(name: '热处理', tasks: [task, skip]),
          ],
        ),
      );
      await exchange();
      final incoming = w(phone);
      phone.editSample(
        incoming,
        incoming.samples.firstWhere((s) => s.id == a.id).edit(location: '柜 2'),
      );
      await w(phone).append(a.id, [
        LabStep(
          title: task.name,
          kind: 'process',
          sampleIds: [a.id, b.id],
          note: '同炉',
          sampleNotes: {a.id: '左', b.id: '右'},
        ),
      ], task: w(phone).route(a.id).next!);
      await w(phone).setSkipped(b.id, skip.id, '对照');
      await w(phone).setStatus(b.id, '外发中', note: '电镜室');
      await exchange();
      final received = w(desktop);
      expect(received.samples.firstWhere((s) => s.id == a.id).location, '柜 2');
      expect(received.route(b.id).state.statusNote, '电镜室');
      expect(received.route(b.id).state.skipped[skip.id], '对照');
      final event = received.route(a.id).events.single;
      expect(event.step.sampleNotes, {a.id: '左', b.id: '右'});
      await received.setSampleNote(a.id, event, '左侧入口');
      await exchange();
      final saved = w(phone).route(b.id).events.single.step;
      expect(saved.noteFor(b.id), '同炉\n单片备注 · 右');
      expect(saved.sampleNotes[a.id], '左侧入口');
      expect(await exchange(), [0, 0]);
    });

    test('同步保留同一步的多个候选和本次执行的配方', () async {
      final sample = LabSample(label: 'S1');
      final task = FlowTask(
        name: '匀胶',
        recipes: [
          TaskRecipe(name: '备选', equipment: 'A'),
          TaskRecipe(name: '选中', equipment: 'B'),
        ],
        recipeIndex: 1,
      );
      await FlowWorkspace(desktop, '新项目').addSamples([sample]);
      await FlowWorkspace(desktop, '新项目').explore(task, {sample.id}, []);
      await exchange();
      final w = FlowWorkspace(phone, '新项目');
      final received = w.route(sample.id).next!;
      expect(received.toJson(), task.toJson());
      await w.append(sample.id, [
        LabStep(
          kind: 'process',
          title: received.name,
          sampleIds: [sample.id],
          fields: received.preset,
        ),
      ], task: received);
      await exchange();
      final route = FlowWorkspace(desktop, '新项目').route(sample.id);
      expect(route.doneCount, 1);
      expect(route.events.single.link.recipe!.name, '选中');
      expect(route.events.single.step.fields, {'设备': 'B'});
      expect(route.plan!.tasks.single.toJson(), task.toJson());
      expect(await exchange(), [0, 0]);
      await FlowWorkspace(
        desktop,
        '新项目',
      ).rework(sample.id, route.events.single, '调整转速');
      await FlowWorkspace(
        desktop,
        '新项目',
      ).removeFromPlan(sample.id, route.plan!.stages.single.id);
      await exchange();
      final updated = FlowWorkspace(phone, '新项目').route(sample.id);
      expect(updated.plan, isNull);
      expect(updated.pendingRework, isEmpty);
      expect(updated.events.single.link.removed, isTrue);
      expect(updated.events.single.step.fields, {'设备': 'B'});
      expect(updated.rounds.single.reason, '调整转速');
      expect(await exchange(), [0, 0]);
    });

    test('两端同步独立配方，删除和重连不影响已分配的工艺参数', () async {
      final recipe = desktop.saveLibraryItem(
        FlowItem(
          kind: FlowKind.recipe,
          name: '配方 A',
          equipment: 'A',
          params: const [FlowParam('时间', '30.0', 's')],
        ),
      );
      await exchange();
      final step = phone.saveLibraryItem(
        FlowItem(kind: FlowKind.step, name: '测试工艺', children: [recipe.id]),
      );
      final sample = LabSample(label: 'S1');
      await FlowWorkspace(
        phone,
        '新项目',
      ).addSamples([sample], plan: phone.libraryPlan(step));
      await exchange();
      desktop.removeLibraryItem(desktop.libraryItem(step.id)!);
      desktop.removeLibraryItem(desktop.libraryItem(recipe.id)!);
      await exchange();
      expect(await exchange(), [0, 0]);
      for (final side in [desktop, phone]) {
        expect(side.library(FlowKind.recipe), isEmpty);
        final w = FlowWorkspace(side, '新项目');
        expect(w.route(sample.id).plan!.tasks.single.preset['时间 (s)'], '30.0');
        expect(w.samples.single.createdAt, sample.createdAt);
      }
    });

    test(
      'losing the final receipt then retrying does not duplicate a reading or history',
      () async {
        final sent = phone.current!;
        var bothImported = false;
        await expectLater(
          exchange(
            saveDesktop: (_) async {
              bothImported =
                  desktop.records.length == 1 && phone.records.length == 1;
              throw const SyncError('模拟回执前断开');
            },
          ),
          throwsA(anyOf(isA<SyncError>(), isA<SocketException>())),
        );
        expect(bothImported, isTrue);
        expect(phone.hasPendingSync, isTrue);
        expect(phone.lastSynced, isNull);
        expect(phone.acknowledgedRevision(sent.id), isNull);
        expect(desktop.current!.toJson(), sent.toJson());
        expect(await exchange(), [0, 0]);
        for (final store in [desktop, phone]) {
          expect(store.records.single.steps.last.reading!.value, '120.00');
          expect(store.historyFor(sent.id), isEmpty);
          expect(store.acknowledgedRevision(sent.id), sent.revision);
        }
        phone.dispose();
        phone = await LabStore.open(Directory(root.path + '/phone'));
        expect(phone.acknowledgedRevision(sent.id), sent.revision);
        expect(phone.hasPendingSync, isFalse);
      },
    );

    test(
      'a receipt acknowledges only the snapshot sent even if a second snapshot is taken',
      () async {
        final sent = phone.current!;
        await exchange(
          savePhone: (_) async {
            await phone.addStep(LabStep(title: '同步中追加'));
            await phone.snapshot(metadataOnly: true);
          },
        );
        expect(desktop.current!.revision, sent.revision);
        expect(phone.current!.revision, isNot(sent.revision));
        expect(phone.acknowledgedRevision(sent.id), sent.revision);
        expect(phone.hasPendingSync, isTrue);
        expect(phone.lastSynced, isNull);
        await exchange();
        expect(phone.acknowledgedRevision(sent.id), phone.current!.revision);
        expect(desktop.current!.toJson(), phone.current!.toJson());
        expect(phone.hasPendingSync, isFalse);
      },
    );

    test(
      'independent additions converge into a single record and survive a replay',
      () async {
        await exchange();
        await desktop.addStep(LabStep(title: '电脑新增'));
        await phone.addStep(LabStep(title: '手机新增'));
        await exchange();
        expect(
          desktop.records.single.steps.map((s) => s.title),
          unorderedEquals(['共同处理', '读数', '电脑新增', '手机新增']),
        );
        expect(phone.records.single.toJson(), desktop.records.single.toJson());
        expect(await exchange(), [0, 0]);
        expect(phone.current!.steps, hasLength(4));
      },
    );
  });

  test(
    'two real stores converge after concurrent edits; photo and conflict survive reopening',
    () async {
      final sandbox = await Directory.systemTemp.createTemp('labnote-stores-');
      final computer = Directory('${sandbox.path}/desktop');
      final mobile = Directory('${sandbox.path}/phone');
      final desktop = await LabStore.open(computer);
      var phone = await LabStore.open(mobile);
      addTearDown(() async {
        desktop.dispose();
        phone.dispose();
        for (final dir in [computer, mobile]) {
          final media = Directory('${dir.path}/media');
          await for (final f in media.list()) {
            if (f is File) await f.delete();
          }
          await media.delete();
          await File('${dir.path}/labnote.db').delete();
          await dir.delete();
        }
        await sandbox.delete();
      });
      const content = [0xff, 0xd8, 0xff, 0xd9];
      final photo = await File(
        '${sandbox.path}/test.jpg',
      ).writeAsBytes(content);
      final name = await phone.importFile(photo);
      await photo.delete();
      await phone.save(
        LabRecord(
          title: '曝光',
          sample: 'SOI-03',
          steps: [
            LabStep(title: '观察', files: [name]),
          ],
        ),
      );
      late SyncPair desktopKey;
      late SyncPair phoneKey;
      final deskData = storeSyncData(desktop, (v) async {
        desktopKey = v;
      });
      final phoneData = storeSyncData(phone, (v) async {
        phoneKey = v;
      });
      expect(
        await _exchange(deskData, phoneData, await SyncPair.create(privateIp)),
        [1, 0],
      );
      expect(await desktop.mediaFile(name).readAsBytes(), content);
      for (final store in [desktop, phone]) {
        final record = store.current!;
        final corrected = LabStep.fromJson({
          ...record.steps.single.toJson(),
          'title': store == desktop ? '电脑补充' : '手机补充',
        });
        await store.save(record.edit(steps: [corrected]));
      }
      await _exchange(
        deskData,
        phoneData,
        desktopKey,
        mobilePair: phoneKey,
        pairing: false,
      );
      expect(_lastStepTitles(desktop), {'电脑补充', '手机补充'});
      expect(
        desktop.records.where((r) => r.title.contains('冲突副本')),
        hasLength(1),
      );
      expect(
        desktop.records.map((r) => r.steps.single.id).toSet(),
        hasLength(1),
      );
      expect(
        await _exchange(
          deskData,
          phoneData,
          desktopKey,
          mobilePair: phoneKey,
          pairing: false,
        ),
        [0, 0],
      );
      phone.dispose();
      phone = await LabStore.open(mobile);
      expect(_lastStepTitles(phone), _lastStepTitles(desktop));
      expect(phone.syncLabel, '已同步');
      expect(
        phone.records.map((r) => r.id).toSet(),
        desktop.records.map((r) => r.id).toSet(),
      );
    },
  );
}

Set<String> _lastStepTitles(LabStore store) =>
    store.records.map((r) => r.steps.last.title).toSet();
