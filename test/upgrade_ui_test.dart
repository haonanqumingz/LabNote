import 'dart:io';
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/backup.dart';
import 'package:labnote/main.dart' as app;
import 'package:labnote/model.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _Local extends PathProviderPlatform {
  _Local(this.path);
  final String path;
  @override
  Future<String?> getApplicationSupportPath() async => path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path + '/docs';
}

class _Picker extends FileSelectorPlatform {
  XFile? result;
  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async => result;
}

void main() {
  late Directory base;
  late File backup;
  late String name;
  late _Picker picker;
  setUp(() async {
    base = await Directory.systemTemp.createTemp('v5-isolated-app-');
    final path = PathProviderPlatform.instance,
        selector = FileSelectorPlatform.instance;
    PathProviderPlatform.instance = _Local(base.path);
    FileSelectorPlatform.instance = picker = _Picker();
    addTearDown(() async {
      PathProviderPlatform.instance = path;
      FileSelectorPlatform.instance = selector;
      await base.delete(recursive: true);
    });
    final old = await LabStore.open(Directory(base.path + '/notebook'));
    name = await old.importFile(
      await File(base.path + '/voice.m4a').writeAsBytes([1, 3, 5]),
    );
    await old.save(
      LabRecord(
        title: '启动验证',
        sample: 'A',
        steps: [
          LabStep(title: '语音记录', kind: 'audio', files: [name]),
        ],
      ),
    );
    backup = await createBackup(old, base);
    await old.mediaFile(name).delete();
    old.dispose();
  });
  testWidgets(
    'Startup can cancel and retry a file repair without changing the original notebook',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1060, 780);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      Future<void> waitFor(Finder f) async {
        for (var i = 0; i < 200; i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await t.pump(const Duration(milliseconds: 5));
          if (f.evaluate().isNotEmpty) return;
        }
        fail('Expected $f after upgrade');
      }

      app.main();
      await t.pump();
      final repair = find.text('从备份补回附件');
      await waitFor(repair);
      await t.tap(repair);
      await waitFor(repair);
      expect(Directory(base.path + '/notebook-v8').existsSync(), isFalse);
      picker.result = XFile(backup.path);
      await t.tap(repair);
      await waitFor(find.byType(app.LabNoteApp));
      final store = t.widget<app.LabNoteApp>(find.byType(app.LabNoteApp)).store;
      stopDailyBackup(store);
      expect(store.current?.title, '启动验证');
      expect(store.mediaFile(name).readAsBytesSync(), [1, 3, 5]);
      expect(File(base.path + '/notebook/media/' + name).existsSync(), isFalse);
      expect(backup.existsSync(), isTrue);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      store.dispose();
    },
  );
}
