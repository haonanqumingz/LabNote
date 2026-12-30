import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:labnote/drafts.dart';
import 'package:labnote/flow_entry.dart';
import 'package:labnote/lab_platform.dart';
import 'package:labnote/media.dart';
import 'package:labnote/model.dart';
import 'package:labnote/photo_time.dart';

// Minimal JPEG metadata fixture. Both IFDs and offsets use the selected byte order.
Uint8List jpeg(String stamp, {Endian order = Endian.little, String? zone}) {
  final data = ByteData(83);
  void short(int i, int n) => data.setUint16(i, n, order);
  void word(int i, int n) => data.setUint32(i, n, order);
  short(0, order == Endian.little ? 0x4949 : 0x4d4d);
  short(2, 42);
  word(4, 8);
  short(8, 1);
  short(10, 0x8769);
  short(12, 4);
  word(14, 1);
  word(18, 26);
  short(26, zone == null ? 1 : 2);
  void field(int at, int tag, int offset, String value) {
    short(at, tag);
    short(at + 2, 2);
    word(at + 4, value.length + 1);
    word(at + 8, offset);
    data.buffer.asUint8List().setAll(offset, value.codeUnits);
  }

  field(28, 0x9003, 56, stamp);
  if (zone != null) field(40, 0x9011, 76, zone);
  return Uint8List.fromList([
    255,
    216,
    255,
    224,
    0,
    4,
    1,
    2,
    255,
    225,
    0,
    91,
    ...'Exif'.codeUnits,
    0,
    0,
    ...data.buffer.asUint8List(),
    // One gray pixel, so the real thumbnail decoder also runs.
    ...base64Decode(
      '/9sAQwABAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEB/8AACwgAAQABAQERAP/EACYAAQAAAAAAAAAAAAAAAAAAAAAQAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQEAAD8AP//Z',
    ),
  ]);
}

class _Picker extends ImagePickerPlatform {
  final File source;
  final VoidCallback? onPick;
  _Picker(this.source, {this.onPick});

  @override
  Future<List<XFile>> getMultiImageWithOptions({
    MultiImagePickerOptions options = const MultiImagePickerOptions(),
  }) async {
    onPick?.call();
    return [XFile(source.path)];
  }

  @override
  Future<LostDataResponse> getLostData() async =>
      LostDataResponse(file: XFile(source.path));
}

void main() {
  test('只读取 JPEG 原始拍摄时间，无时区按本地时间，异常元数据不提供建议', () {
    const stamp = '2024:02:29 14:23:09';
    expect(jpegOriginalTime(jpeg(stamp)), DateTime(2024, 2, 29, 14, 23, 9));
    expect(
      jpegOriginalTime(jpeg(stamp, order: Endian.big, zone: '+08:00'))?.toUtc(),
      DateTime.utc(2024, 2, 29, 6, 23, 9),
    );
    expect(
      jpegOriginalTime(jpeg(stamp, zone: '-05:30'))?.toUtc(),
      DateTime.utc(2024, 2, 29, 19, 53, 9),
    );
    expect(jpegOriginalTime(jpeg('2025:02:29 14:23:09')), isNull);
    expect(jpegOriginalTime(jpeg(stamp, zone: '+45:60')), isNull);
    final raw = jpeg(stamp);
    for (int n = 0; n < 18 + 83; n++) {
      expect(jpegOriginalTime(Uint8List.sublistView(raw, 0, n)), isNull);
    }
    // Corrupt an offset and swap DateTimeOriginal for DateTimeDigitized.
    expect(jpegOriginalTime(jpeg(stamp)..[54] = 255), isNull);
    expect(jpegOriginalTime(jpeg(stamp)..[46] = 4), isNull);
  });
  late Directory dir;
  late LabStore store;
  final a = LabSample(label: 'S01'), b = LabSample(label: 'S02');
  List<LabStep>? result;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('labnote-flow-entry-');
    store = await LabStore.open(dir);
    result = null;
  });

  tearDown(() async {
    store.dispose();
    await dir.delete(recursive: true);
  });

  Future<void> tap(WidgetTester t, String text) async {
    final target = find.text(text).last;
    await t.ensureVisible(target);
    await t.pumpAndSettle();
    await t.tap(target);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  }

  Future<void> mount(
    WidgetTester t, {
    bool desktop = false,
    String project = '薄膜',
    LabStep? previous,
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = desktop
        ? const Size(1120, 750)
        : const Size(320, 640);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetViewInsets);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(
              children: [
                TextButton(
                  onPressed: () => openDrafts(context, store),
                  child: const Text('草稿箱'),
                ),
                for (final mode in ['一层', '二层', '补救', '随记', '自由'])
                  TextButton(
                    onPressed: () async {
                      final planned = mode.endsWith('层');
                      result = await composeFlowEntry(
                        context,
                        store,
                        samples: [a, b],
                        sampleId: a.id,
                        project: project,
                        stage: '光刻',
                        task: planned ? '匀胶' : '',
                        taskId: planned ? mode : '',
                        hint: planned ? '转速和时长' : '',
                        noteOnly: mode == '随记',
                        repair: mode == '补救',
                        previous: previous,
                      );
                    },
                    child: Text(mode),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Finder field(String key) => find.byKey(ValueKey('flow-$key'));
  Future<void> type(WidgetTester t, String key, String value) async {
    await t.ensureVisible(field(key));
    await t.pumpAndSettle();
    await t.enterText(field(key), value);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  }

  testWidgets('共用工艺按样品附加读数，保留零、负值和异常标记，不直接写实验', (t) async {
    final old = LabRecord(
      title: '原记录',
      project: '薄膜',
      participants: [a],
      steps: [
        LabStep(
          title: '偏差',
          kind: 'measurement',
          sampleIds: [a.id],
          reading: LabReading(
            metric: '偏差',
            method: '台阶仪',
            point: '中心',
            value: '1',
            unit: 'nm',
            repeat: 2,
          ),
        ),
      ],
    );
    await store.save(old);
    await mount(t, desktop: true);
    await tap(t, '一层');
    await tap(t, 'S02');
    await type(t, 'actual', '3000 rpm');
    await type(t, 'note', '核查边缘');
    await tap(t, '附加读数（选填）');
    await type(t, 'metric', '偏差');
    await type(t, 'unit', 'nm');
    await type(t, 'method', '台阶仪');
    await type(t, 'point', '中心');
    await type(t, a.id, '0');
    await type(t, b.id, 'NaN');
    await tap(t, '保存记录');
    expect(result, isNull);
    expect(find.textContaining('S02 的有效读数'), findsOneWidget);
    await type(t, b.id, '-0.30');
    await tap(t, '发现异常，稍后处理');
    await tap(t, '保存记录');
    final data = result!;
    expect(store.current!.revision, old.revision);
    expect(data, hasLength(3));
    expect(data.first.kind, 'process');
    expect(data.first.title, '匀胶');
    expect(data.first.sampleIds, [a.id, b.id]);
    expect(data.first.fields, {'实际参数': '3000 rpm', '异常': '待处理'});
    expect(data.first.note, '核查边缘');
    expect(data[1].sampleIds, [a.id]);
    expect(data[1].reading!.value, '0');
    expect(data[1].reading!.repeat, 3);
    expect(data[2].sampleIds, [b.id]);
    expect(data[2].time, data.first.time);
    expect(data[2].reading!.value, '-0.30');
    expect(data[2].reading!.repeat, 1);
    expect(data[2].reading!.point, '中心');
    expect(data[2].reading!.method, '台阶仪');
    expect(data[2].reading!.unit, 'nm');
    expect(store.drafts, isNotEmpty);
    clearFlowEntryDraft(store, data.first.id);
    expect(store.drafts, isEmpty);
  });

  testWidgets('窄屏可带入上次参数，同名步骤草稿隔离，返回与提交失败后均可恢复', (t) async {
    await mount(
      t,
      previous: LabStep(title: '匀胶', fields: {'实际参数': '30 s'}),
    );
    await tap(t, '一层');
    await tap(t, '带入上次参数');
    await tap(t, 'S02');
    t.view.viewInsets = const FakeViewPadding(bottom: 320);
    await t.pumpAndSettle();
    await type(t, 'note', '检查');
    t.view.resetViewInsets();
    await t.pumpAndSettle();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(result, isNull);
    await tap(t, '二层');
    expect(find.textContaining('已恢复'), findsNothing);
    await type(t, 'actual', '60 s');
    await tap(t, '保留草稿');
    await tap(t, '一层');
    expect(find.text('30 s'), findsOneWidget);
    expect(find.text('检查'), findsOneWidget);
    await tap(t, '保存记录');
    final pending = result!.first;
    expect(pending.sampleIds, [a.id, b.id]);
    await tap(t, '一层');
    expect(find.textContaining('已恢复'), findsOneWidget);
    await type(t, 'actual', '33 s');
    await tap(t, '保存记录');
    clearFlowEntryDraft(store, pending.id);
    expect(store.drafts, hasLength(2));
    clearFlowEntryDraft(store, result!.first.id);
    expect(store.drafts, hasLength(1));
    await tap(t, '二层');
    expect(find.text('60 s'), findsOneWidget);
    await t.tap(find.byTooltip('放弃草稿'));
    await t.pumpAndSettle();
    await tap(t, '放弃草稿');
    expect(store.drafts, isEmpty);
  });

  testWidgets('窄屏补救、计划改存随记、随记和自由工艺', (t) async {
    await mount(t);
    await tap(t, '补救');
    await tap(t, '去胶清洗');
    await type(t, 'actual', '已清洗');
    await tap(t, '保存记录');
    expect(result!.single.kind, 'process');
    expect(result!.single.title, '去胶清洗');
    await tap(t, '一层');
    await type(t, 'note', '设备排队');
    await tap(t, '改存为随记');
    expect(result!.single.kind, 'note');
    expect(result!.single.note, '设备排队');
    await tap(t, '随记');
    expect(field('actual'), findsNothing);
    await type(t, 'note', '完成检查');
    await tap(t, '保存记录');
    expect(result!.single.kind, 'note');
    await tap(t, '自由');
    await type(t, 'title', '检查');
    await type(t, 'actual', '符合预期');
    await tap(t, '保存记录');
    expect(result!.single.title, '检查');
    expect(result!.single.kind, 'process');
    expect(result!.single.sampleIds, [a.id]);
  });

  testWidgets('普通草稿与样品草稿共同显示，样品草稿指引回原表单', (t) async {
    await mount(t);
    store.writeDraft(
      'experiment.new',
      jsonEncode({
        'inputs': {'title': '原实验'},
      }),
    );
    await tap(t, '一层');
    await type(t, 'actual', '实测转速');
    await tap(t, '保留草稿');
    await tap(t, '草稿箱');
    expect(find.text('新建实验'), findsOneWidget);
    expect(find.textContaining('薄膜 · S01 · 光刻 · 匀胶'), findsOneWidget);
    await tap(t, '样品记录草稿');
    expect(find.textContaining('在样品库打开原样品'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await tap(t, '关闭');
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await tap(t, '一层');
    expect(find.text('实测转速'), findsOneWidget);
    await tap(t, '保存记录');
    clearFlowEntryDraft(store, result!.first.id);
    expect(store.drafts.keys, ['experiment.new']);
  });

  testWidgets('旧样品参加多个项目时自由工艺草稿相互独立', (t) async {
    await mount(t);
    await tap(t, '自由');
    await type(t, 'title', '薄膜检查');
    await tap(t, '保留草稿');
    await mount(t, project: '涂层');
    await tap(t, '自由');
    expect(find.text('薄膜检查'), findsNothing);
    await type(t, 'title', '涂层检查');
    await tap(t, '保留草稿');
    expect(store.drafts, hasLength(2));
    await mount(t);
    await tap(t, '自由');
    expect(find.text('薄膜检查'), findsOneWidget);
    expect(find.text('涂层检查'), findsNothing);
  });

  testWidgets('Windows 选入和拖入照片只建议原始时间，移除、采用、恢复与连续补录', (t) async {
    LabPlatform.debugOverride = LabPlatform.windows;
    final picker = ImagePickerPlatform.instance;
    const drops = MethodChannel('org.labnote/step-files');
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(drops, (call) async => null);
    addTearDown(() {
      messenger.setMockMethodCallHandler(drops, null);
      LabPlatform.debugOverride = null;
      ImagePickerPlatform.instance = picker;
      PaintingBinding.instance.imageCache.clear();
    });
    final first = File('${dir.path}/a.JPG')
      ..writeAsBytesSync(jpeg('2023:01:04 14:23:09'));
    final second = File('${dir.path}/b.jpeg')
      ..writeAsBytesSync(jpeg('2023:01:05 09:12:00'));
    final future = File('${dir.path}/c.jpg')
      ..writeAsBytesSync(jpeg('2999:01:05 09:12:00'));
    ImagePickerPlatform.instance = _Picker(first);
    Future<void> until(bool Function() check) async {
      for (var i = 0; i < 120 && !check(); i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await t.pump(const Duration(milliseconds: 20));
      }
      await t.pumpAndSettle();
      expect(check(), isTrue);
    }

    await mount(t, desktop: true);
    await tap(t, '随记');
    await t.ensureVisible(find.text('添加照片'));
    await t.pumpAndSettle();
    await t.tap(find.text('添加照片'));
    const firstChoice = '采用照片时间 · 2023-01-04 14:23:09';
    await until(() => find.text(firstChoice).evaluate().isNotEmpty);
    expect(find.text('保存时自动记录'), findsOneWidget);
    await tap(t, '保留草稿');
    await tap(t, '随记');
    await until(() => find.text(firstChoice).evaluate().isNotEmpty);
    await t.tap(find.byTooltip('移除照片'));
    await t.pumpAndSettle();
    expect(find.text(firstChoice), findsNothing);
    unawaited(
      messenger.handlePlatformMessage(
        drops.name,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('drop', [second.path, first.path, future.path]),
        ),
        (_) {},
      ),
    );
    const pick = '采用照片 2 时间 · 2023-01-04 14:23:09';
    await until(
      () =>
          find.text(pick).evaluate().isNotEmpty &&
          find.byTooltip('移除照片').evaluate().length == 3,
    );
    expect(find.textContaining('采用照片'), findsNWidgets(2));
    expect(find.text('保存时自动记录'), findsOneWidget);
    await tap(t, pick);
    expect(find.text('2023-01-04 14:23:09'), findsOneWidget);
    await tap(t, '保留草稿');
    await tap(t, '随记');
    await until(() => find.text(pick).evaluate().isNotEmpty);
    expect(find.text('2023-01-04 14:23:09'), findsOneWidget);
    await t.tap(find.text('保存记录'));
    await until(() => result != null);
    expect(result!.first.time, DateTime(2023, 1, 4, 14, 23, 9));
    expect(
      store.mediaFile(result!.first.files[1]).readAsBytesSync(),
      first.readAsBytesSync(),
    );
    await tap(t, '随记');
    await until(() => find.text(pick).evaluate().isNotEmpty);
    await tap(t, '实际时间');
    await tap(t, 'OK');
    await tap(t, 'OK');
    await tap(t, '保留草稿');
    await tap(t, '一层');
    expect(find.text('保存时自动记录'), findsOneWidget);
    await tap(t, '沿用上次日期 · 2023-01-04');
    expect(find.byType(DatePickerDialog), findsNothing);
    expect(find.byType(TimePickerDialog), findsOneWidget);
    await tap(t, 'OK');
    expect(find.textContaining('2023-01-04 '), findsOneWidget);
    await t.tap(find.byTooltip('还原时间'));
    await t.pumpAndSettle();
    expect(find.text('保存时自动记录'), findsOneWidget);
  });

  testWidgets('照片原件可由草稿恢复，补记时间与原件保留到保存', (t) async {
    final original = ImagePickerPlatform.instance;
    final photo = File(dir.path + '/picked.png')
      ..writeAsBytesSync(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
        ),
      );
    ImagePickerPlatform.instance = _Picker(photo);
    addTearDown(() {
      ImagePickerPlatform.instance = original;
      PaintingBinding.instance.imageCache.clear();
    });
    Future<void> waitFor(bool Function() done) async {
      for (var i = 0; i < 120 && !done(); i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await t.pump(const Duration(milliseconds: 20));
      }
      expect(done(), isTrue);
      await t.pumpAndSettle();
    }

    await mount(t);
    await tap(t, '随记');
    await tap(t, '实际时间');
    await tap(t, 'OK');
    await tap(t, 'OK');
    await t.ensureVisible(find.text('添加照片'));
    await t.pumpAndSettle();
    await t.tap(find.text('添加照片'));
    await waitFor(() => find.byTooltip('移除照片').evaluate().isNotEmpty);
    await tap(t, '保留草稿');
    await tap(t, '随记');
    expect(find.byTooltip('移除照片'), findsOneWidget);
    expect(find.text('保存时自动记录'), findsNothing);
    await t.tap(find.text('保存记录'));
    await waitFor(() => result != null);
    final saved = result!.single;
    expect(saved.time.second, 0);
    expect(saved.kind, 'note');
    expect(
      store.mediaFile(saved.files.single).readAsBytesSync(),
      photo.readAsBytesSync(),
    );
  });

  testWidgets('手机工艺和随记提供录音，电脑保留照片入口', (t) async {
    final old = LabPlatform.debugOverride;
    addTearDown(() => LabPlatform.debugOverride = old);
    LabPlatform.debugOverride = LabPlatform.android;
    await mount(t);
    for (final mode in ['一层', '随记']) {
      await tap(t, mode);
      expect(find.text('录音'), findsOneWidget);
      expect(find.text('计时'), findsNothing);
      expect(find.text('登记仪器数据'), findsNothing);
      await tap(t, '取消');
    }
    LabPlatform.debugOverride = LabPlatform.windows;
    await mount(t, desktop: true);
    await tap(t, '一层');
    expect(find.text('录音'), findsNothing);
    expect(find.text('添加照片'), findsOneWidget);
  });

  testWidgets('Android 快捷录音随原草稿保存，不写入其他实验，支持中断恢复', (t) async {
    final old = LabPlatform.debugOverride;
    LabPlatform.debugOverride = LabPlatform.android;
    const channel = MethodChannel('com.llfbandit.record/messages');
    final messenger = t.binding.defaultBinaryMessenger;
    late File clip;
    var allowed = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'create':
          final events = MethodChannel(
            'com.llfbandit.record/events/${call.arguments['recorderId']}',
          );
          messenger.setMockMethodCallHandler(events, (_) async => null);
          addTearDown(() => messenger.setMockMethodCallHandler(events, null));
        case 'hasPermission':
          return allowed;
        case 'start':
          clip = File(call.arguments['path']);
          expect(store.drafts.keys.single, startsWith('flow.'));
          expect(store.drafts.values.single, contains('recording-'));
          clip.writeAsBytesSync([1, 2, 3, 4]);
        case 'stop':
          return clip.path;
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      LabPlatform.debugOverride = old;
    });
    await store.save(LabRecord(title: '另一项目', sample: 'S00'));
    await mount(t);
    await tap(t, '一层');
    await tap(t, '录音');
    await tap(t, '开始录音');
    expect(find.textContaining('麦克风'), findsOneWidget);
    allowed = true;
    await tap(t, '开始录音');
    Future<void> finish(String label, bool Function() ready) async {
      final f = find.text(label).last;
      await t.ensureVisible(f);
      await t.pumpAndSettle();
      await t.tap(f);
      for (int i = 0; i < 120 && !ready(); i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await t.pump(const Duration(milliseconds: 50));
      }
      await t.pumpAndSettle();
      expect(ready(), isTrue);
    }

    // File cleanup can finish before the recorder returns to the step editor.
    await finish('停止并添加', () => find.text('试听录音 1').evaluate().isNotEmpty);
    expect(clip.existsSync(), isFalse);
    expect(find.text('试听录音 1'), findsOneWidget);
    expect(store.current!.steps, isEmpty);
    await tap(t, '保留草稿');
    final key = store.drafts.keys.single;
    final draft = jsonDecode(store.readDraft(key)!) as Map;
    expect(draft['recording'], isNull);
    final interrupted = File('${dir.path}/recording-77.m4a')
      ..writeAsBytesSync([5, 6, 7]);
    draft['recording'] = jsonEncode({
      'file': 'recording-77.m4a',
      'started': DateTime.now().toIso8601String(),
    });
    store.writeDraft(key, jsonEncode(draft));
    await tap(t, '一层');
    await tap(t, '保存记录');
    expect(result, isNull);
    await tap(t, '恢复录音');
    await finish('恢复录音', () => find.text('试听录音 2').evaluate().isNotEmpty);
    expect(interrupted.existsSync(), isFalse);
    expect(find.text('试听录音 2'), findsOneWidget);
    await finish('保存记录', () => store.readDraft(key)!.contains('submitted'));
    expect(result!.single.files, hasLength(2));
    expect(result!.single.sampleIds, [a.id]);
    expect(result!.single.files.every(isAudioFile), isTrue);
    expect(store.current!.steps, isEmpty);
    expect(t.takeException(), isNull);
  });

  testWidgets('Android 照片恢复只回原样品草稿，保留旧实验拍照恢复', (t) async {
    final old = LabRecord(title: '原实验', sample: '旧样品');
    await store.save(old);
    await mount(t);
    await tap(t, '一层');
    await type(t, 'actual', '转速待复核');
    await tap(t, '保留草稿');
    final key = store.drafts.keys.single;
    final marker = File(dir.path + '/.camera-target');
    final photo = File(dir.path + '/source.jpg')
      ..writeAsBytesSync([255, 216, 255, 217]);
    final original = ImagePickerPlatform.instance;
    final platform = LabPlatform.debugOverride;
    LabPlatform.debugOverride = LabPlatform.android;
    String? target, name;
    ImagePickerPlatform.instance = _Picker(
      photo,
      onPick: () => target = marker.readAsStringSync(),
    );
    addTearDown(() {
      ImagePickerPlatform.instance = original;
      LabPlatform.debugOverride = platform;
    });
    await t.runAsync(
      () => pickFlowPhotos(store, key, camera: false, onAdded: (v) => name = v),
    );
    expect(target, key);
    expect(name, isNotNull);
    expect(marker.existsSync(), isFalse);
    final context = t.element(find.byType(Scaffold));
    Future<void> recover(String target) async {
      marker.writeAsStringSync(target);
      await t.runAsync(() => recoverLostPhoto(context, store));
      expect(marker.existsSync(), isFalse);
    }

    await recover(target!);
    await recover(target!);
    final draft = jsonDecode(store.readDraft(key)!);
    expect(draft['files'], [name]);
    expect(draft['text']['actual'], '转速待复核');
    await recover('flow.missing');
    expect(store.current!.steps, isEmpty);
    expect(store.drafts.keys, [key]);
    await recover(old.id);
    expect(store.current!.steps.single.files, [name]);
    expect(store.current!.steps.single.kind, 'photo');
  });
}
