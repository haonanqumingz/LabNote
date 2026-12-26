import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labnote/media.dart';
import 'package:labnote/model.dart';
import 'package:path/path.dart' as p;

void main() {
  testWidgets('Interrupted recording stays linked to its original experiment', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('labnote_audio_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = (await tester.runAsync(() => LabStore.open(dir)))!;
    addTearDown(store.dispose);
    final original = LabRecord(title: '旧实验', sample: 'A');
    await store.save(original);
    await store.save(LabRecord(title: '当前实验', sample: 'B'));
    final start = DateTime.utc(2026, 1, 2, 3, 4, 5);
    final name = 'recording-${start.microsecondsSinceEpoch}.m4a';
    final file = File(p.join(dir.path, name));
    final key = 'audio.${original.id}';
    final raw = jsonEncode({
      'file': name,
      'started': start.toIso8601String(),
      'seconds': 62,
    });
    // Exercise the staging/commit boundary without a real microphone or codec.
    final bytes = [1, 2, 3, 4];
    void stage() {
      file.writeAsBytesSync(bytes);
      store.writeDraft(key, raw);
    }

    stage();
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final context = tester.element(find.byType(Scaffold));
    Future<void> review(String action) async {
      late Future<void> pending;
      await tester.runAsync(() async {
        pending = recoverAudioDraft(context, store);
      });
      await tester.pumpAndSettle();
      expect(find.text('旧实验 · A'), findsOneWidget);
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
      await tester.runAsync(() => pending);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    await review('稍后');
    expect(store.readDraft(key), raw);
    expect(file.existsSync(), isTrue);
    expect(store.records.every((r) => r.steps.isEmpty), isTrue);
    await review('恢复录音');
    expect(store.readDraft(key), isNull);
    expect(file.existsSync(), isFalse);
    final step = store.records
        .firstWhere((r) => r.id == original.id)
        .steps
        .single;
    expect(step.time.toUtc(), start);
    expect(step.fields['录音时长'], '01:02');
    expect(store.mediaFile(step.files.single).readAsBytesSync(), bytes);
    expect(store.records.firstWhere((r) => r.id != original.id).steps, isEmpty);

    // Recreate the state after a crash between saving the step and cleanup.
    stage();
    await review('恢复录音');
    expect(
      store.records.firstWhere((r) => r.id == original.id).steps.length,
      1,
    );
    expect(store.readDraft(key), isNull);
  });
}
