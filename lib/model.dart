import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import 'lab_platform.dart';
import 'flow.dart';

part 'template_data.dart';
part 'flow_library.dart';
part 'sample_templates.dart';

part 'sample_data.dart';
part 'project_management.dart';
part 'relationships.dart';
part 'instrument_data.dart';

const labNoteVersion = '2.3.1';
const notebookSchema = 9;

// Keep additive JSON metadata on read/edit/write. Unknown data must never
// override a known field, including one deliberately cleared by an edit.
Map<String, dynamic> extraFields(Map<String, dynamic> json, Set<String> known) {
  Object? freeze(Object? value) => switch (value) {
    Map map => Map<String, dynamic>.unmodifiable({
      for (final e in map.entries) e.key as String: freeze(e.value),
    }),
    List list => List.unmodifiable(list.map(freeze)),
    _ => value,
  };
  return Map.unmodifiable({
    for (final e in json.entries)
      if (!known.contains(e.key)) e.key: freeze(e.value),
  });
}

String newLabId() => _id();

String _backupCopyId(String source) =>
    sha256.convert(utf8.encode('backup/' + source)).toString().substring(0, 32);

String _id() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

String _validId(dynamic v) {
  if (v is! String || !RegExp(r'^[a-f0-9]{32}$').hasMatch(v))
    throw const FormatException('编号无效');
  return v;
}

String _validFile(dynamic v) {
  if (v is! String ||
      !RegExp(
        r'^[a-f0-9]{64}\.(jpg|jpeg|png|webp|heic|heif|gif|bmp|m4a|wav)$',
      ).hasMatch(v)) {
    throw const FormatException('附件名称不合法');
  }
  return v;
}

DateTime _date(String iso) => DateTime.parse(iso).toLocal();
String _stamp(DateTime d) => d.toUtc().toIso8601String();
String _two(int n) => n.toString().padLeft(2, '0');
String _day(DateTime d) => [d.year, _two(d.month), _two(d.day)].join('-');
String _time(DateTime d) =>
    [_two(d.hour), _two(d.minute), _two(d.second)].join(':');
bool isAudioFile(String path) => path.endsWith('.m4a') || path.endsWith('.wav');

class LabStep {
  // Original record/step reference for a frozen pre-split observation.
  // The child owns an independent step ID and keeps its own media references.
  final String? splitSource;
  bool get inherited => splitSource != null;
  final Map<String, dynamic> extra;
  final String id, title, note, kind;
  final DateTime time;
  final DateTime? deletedAt;
  final Map<String, String> fields;
  final Map<String, String> fileNotes;
  final Map<String, String> sampleNotes;
  String noteFor(String sampleId) => [
    if (note.isNotEmpty) note,
    if (sampleNotes[sampleId] case final text?) '单片备注 · $text',
  ].join('\n');
  final List<String> files;
  final List<String> sampleIds;
  final bool _implicitScope;
  final LabReading? reading;
  final InstrumentInfo? instrument;
  final DateTime enteredAt;
  final String? sourceFile;
  LabStep({
    this.splitSource,
    this.extra = const {},
    String? id,
    required this.title,
    this.kind = 'note',
    this.note = '',
    this.deletedAt,
    DateTime? time,
    Map<String, String> fields = const {},
    Map<String, String> fileNotes = const {},
    Map<String, String> sampleNotes = const {},
    List<String> files = const [],
    List<String>? sampleIds,
    this.reading,
    this.instrument,
    DateTime? enteredAt,
    String? sourceFile,
  }) : id = _validId(id ?? _id()),
       time = time ?? DateTime.now(),
       enteredAt = enteredAt ?? DateTime.now(),
       _implicitScope = sampleIds == null,
       sampleIds = List.unmodifiable((sampleIds ?? <String>[]).map(_validId)),
       sampleNotes = Map.unmodifiable({
         for (final id in sampleIds ?? const <String>[])
           if (sampleNotes[id]?.trim().isNotEmpty == true)
             id: sampleNotes[id]!.trim(),
       }),
       sourceFile = sourceFile == null ? null : _validFile(sourceFile),
       fileNotes = Map.unmodifiable({
         for (final f in files)
           if (fileNotes[f]?.trim().isNotEmpty == true) f: fileNotes[f]!.trim(),
       }),
       fields = Map.unmodifiable(
         instrument?.fields ?? reading?.fields ?? fields,
       ),
       files = List.unmodifiable(files.map(_validFile));
  LabStep withSamples(List<String> ids, {Map<String, String>? sampleNotes}) =>
      LabStep(
        sampleNotes: sampleNotes ?? this.sampleNotes,
        splitSource: splitSource,
        fileNotes: fileNotes,
        extra: extra,
        id: id,
        title: title,
        kind: kind,
        note: note,
        time: time,
        deletedAt: deletedAt,
        fields: fields,
        files: files,
        sampleIds: ids,
        reading: reading,
        instrument: instrument,
        enteredAt: enteredAt,
        sourceFile: sourceFile,
      );
  Map<String, dynamic> toJson() => {
    ...extra,
    if (splitSource != null) 'splitSource': splitSource,
    if (fileNotes.isNotEmpty) 'fileNotes': fileNotes,
    if (sampleNotes.isNotEmpty) 'sampleNotes': sampleNotes,
    'id': id,
    'enteredAt': _stamp(enteredAt),
    if (!_implicitScope) 'sampleIds': sampleIds,
    if (reading != null) 'reading': reading!.toJson(),
    if (instrument != null) 'instrument': instrument!.toJson(),
    if (sourceFile != null) 'sourceFile': sourceFile,
    'title': title,
    'kind': kind,
    'note': note,
    'time': _stamp(time),
    if (deletedAt != null) 'deletedAt': _stamp(deletedAt!),
    'fields': fields,
    'files': files,
  };
  factory LabStep.fromJson(Map<String, dynamic> j) => LabStep(
    sampleNotes: Map<String, String>.from(j['sampleNotes'] ?? const {}),
    fileNotes: Map<String, String>.from(j['fileNotes'] ?? const {}),
    splitSource: j['splitSource'],
    extra: extraFields(j, const {
      'fileNotes',
      'sampleNotes',
      'splitSource',
      'id',
      'enteredAt',
      'sampleIds',
      'reading',
      'instrument',
      'sourceFile',
      'title',
      'kind',
      'note',
      'time',
      'deletedAt',
      'fields',
      'files',
    }),
    id: _validId(j['id']),
    title: j['title'],
    kind: j['kind'],
    note: j['note'],
    time: _date(j['time']),
    enteredAt: _date(j['enteredAt'] ?? j['time']),
    sampleIds: j['sampleIds'] == null
        ? null
        : List<String>.from(j['sampleIds']),
    reading: j['reading'] == null ? null : LabReading.fromJson(j['reading']),
    instrument: j['instrument'] == null
        ? null
        : InstrumentInfo.fromJson(j['instrument']),
    sourceFile: j['sourceFile'],
    deletedAt: j['deletedAt'] == null ? null : _date(j['deletedAt']),
    fields: Map<String, String>.from(j['fields']),
    files: List<String>.from(j['files']),
  );
}

class LabRecord {
  final FlowBook? flow;
  // A batch is restored as a unit. A sample fragment remembers which
  // original record to rejoin, even after the project has been renamed.
  final String? trashBatch, sampleSource;
  final String id, revision, title, project, material;
  final String batch, purpose, conclusion, origin;
  final List<LabSample> participants;
  late final List<String> samples = List.unmodifiable(
    participants.map((v) => v.label),
  );
  String get sample => samples.firstOrNull ?? '';
  String allNotes(LabStep step) => [
    if (step.note.isNotEmpty) step.note,
    if (step.sampleNotes.isNotEmpty)
      for (final s in participants)
        if (step.sampleNotes[s.id] case final text?) '${s.label} · $text',
  ].join('\n');
  late final List<String> otherSamples = List.unmodifiable(samples.skip(1));
  String scopeLabel(LabStep step) {
    if (step.sampleIds.isEmpty) return '待确认';
    final scope = participants
        .where((s) => step.sampleIds.contains(s.id))
        .map((s) => s.label);
    return (step.inherited
            ? '${splitLabel(step)} · '
            : scope.length > 1
            ? '共同 · '
            : '') +
        scope.join('、');
  }

  String splitLabel(LabStep step) {
    final source = flow?.routes[step.sampleIds.firstOrNull]?.split;
    return source == null ? '分片继承' : '继承自 ${source.label}';
  }

  String get sampleLabel => samples.join('、');
  final List<String> ancestors;
  final String? _appendFrom;
  // Retained for existing backups, sync peers and prior revisions.
  final bool done;
  final DateTime? deletedAt;
  // Keep the original sequence for restoring a step in place.
  late final List<LabStep> allSteps;
  late final List<LabStep> steps = List.unmodifiable(
    // Retain insertion order for steps recorded at the same time.
    (allSteps.indexed.where((e) => e.$2.deletedAt == null).toList()
          ..sort((a, b) {
            final order = a.$2.time.compareTo(b.$2.time);
            return order == 0 ? a.$1.compareTo(b.$1) : order;
          }))
        .map((e) => e.$2),
  );
  late final List<LabStep> deletedSteps = List.unmodifiable(
    allSteps.where((s) => s.deletedAt != null),
  );
  final DateTime created, updated;
  LabRecord({
    this.flow,
    this.trashBatch,
    this.sampleSource,
    String? id,
    String? revision,
    required this.title,
    String sample = '',
    List<String> otherSamples = const [],
    List<LabSample>? participants,
    String? origin,
    this.batch = '',
    this.purpose = '',
    this.conclusion = '',
    this.project = '未分类',
    this.material = '',
    this.done = false,
    this.deletedAt,
    List<LabStep> steps = const [],
    List<String> ancestors = const [],
    String? appendFrom,
    DateTime? created,
    DateTime? updated,
  }) : id = _validId(id ?? _id()),
       participants = List.unmodifiable(
         participants ?? _members(sample, otherSamples, batch, material),
       ),
       origin = origin ?? LabPlatform.current.label,
       revision = _validId(revision ?? _id()),
       created = created ?? DateTime.now(),
       updated = updated ?? DateTime.now(),
       ancestors = List.unmodifiable(ancestors),
       _appendFrom = appendFrom {
    if (appendFrom != null && !ancestors.contains(appendFrom))
      throw const FormatException('步骤来源版本不匹配。');
    allSteps = _bindSteps(steps, this.participants);
    flow?.validate(this.participants, allSteps);
  }
  LabRecord edit({
    FlowBook? flow,
    String? trashBatch,
    String? sampleSource,
    String? title,
    String? sample,
    List<String>? otherSamples,
    List<LabSample>? participants,
    String? batch,
    String? purpose,
    String? conclusion,
    DateTime? created,
    String? material,
    String? project,
    bool? done,
    bool? deleted,
    List<LabStep>? steps,
  }) => LabRecord(
    id: id,
    flow: flow ?? this.flow,
    trashBatch: deleted == false ? null : trashBatch ?? this.trashBatch,
    sampleSource: deleted == false ? null : sampleSource ?? this.sampleSource,
    created: created ?? this.created,
    title: title ?? this.title,
    participants:
        participants ??
        (sample == null && otherSamples == null
            ? this.participants
            : _members(
                sample ?? this.sample,
                otherSamples ?? this.otherSamples,
                batch ?? this.batch,
                material ?? this.material,
                previous: this.participants,
              )),
    batch: batch ?? this.batch,
    purpose: purpose ?? this.purpose,
    conclusion: conclusion ?? this.conclusion,
    material: material ?? this.material,
    project: project ?? this.project,
    steps: steps ?? allSteps,
    deletedAt: deleted == null ? deletedAt : (deleted ? DateTime.now() : null),
    done: done ?? this.done,
    ancestors: [...ancestors, revision],
    appendFrom:
        steps != null &&
            flow == null &&
            deleted == null &&
            title == null &&
            sample == null &&
            otherSamples == null &&
            participants == null &&
            batch == null &&
            purpose == null &&
            conclusion == null &&
            created == null &&
            material == null &&
            project == null &&
            (done == null || !done) &&
            steps.length > allSteps.length &&
            listEquals(steps.take(allSteps.length).toList(), allSteps)
        ? _appendFrom ?? revision
        : null,
  );
  Map<String, dynamic> toJson({bool forArchive = false}) => {
    if (flow != null) 'flow': flow!.toJson(),
    if (trashBatch != null) 'trashBatch': trashBatch,
    if (sampleSource != null) 'sampleSource': sampleSource,
    'id': id,
    'revision': revision,
    'ancestors': ancestors,
    if (_appendFrom != null) 'appendFrom': _appendFrom,
    'title': title,
    'sample': sample,
    'origin': origin,
    'participants': participants.map((s) => s.toJson()).toList(),
    if (otherSamples.isNotEmpty) 'otherSamples': otherSamples,
    if (batch.isNotEmpty) 'batch': batch,
    if (purpose.isNotEmpty) 'purpose': purpose,
    if (conclusion.isNotEmpty) 'conclusion': conclusion,
    'project': project,
    'material': material,
    'done': done,
    'created': _stamp(created),
    'updated': _stamp(updated),
    if (deletedAt != null) 'deletedAt': _stamp(deletedAt!),
    'steps': (forArchive ? steps : allSteps).map((s) => s.toJson()).toList(),
  };
  factory LabRecord.fromJson(Map<String, dynamic> j) => LabRecord(
    trashBatch: j['trashBatch'] == null ? null : _validId(j['trashBatch']),
    sampleSource: j['sampleSource'] == null
        ? null
        : _validId(j['sampleSource']),
    flow: j['flow'] == null ? null : FlowBook.fromJson(j['flow']),
    id: _validId(j['id']),
    revision: _validId(j['revision']),
    ancestors: (j['ancestors'] as List).map(_validId).toList(),
    appendFrom: j['appendFrom'],
    title: j['title'],
    project: j['project'],
    participants: j['participants'] == null
        ? _members(
            j['sample'],
            List<String>.from(j['otherSamples'] ?? const []),
            j['batch'] ?? '',
            j['material'],
            legacyId: _validId(j['id']),
          )
        : (j['participants'] as List)
              .map((s) => LabSample.fromJson(s))
              .toList(),
    origin: j['origin'] ?? '旧版',
    batch: j['batch'] ?? '',
    purpose: j['purpose'] ?? '',
    conclusion: j['conclusion'] ?? '',
    material: j['material'],
    done: j['done'],
    deletedAt: j['deletedAt'] == null ? null : _date(j['deletedAt']),
    created: _date(j['created']),
    updated: _date(j['updated']),
    steps: (j['steps'] as List).map((e) => LabStep.fromJson(e)).toList(),
  );

  // Two offline deletions differ in revision and timestamps, not in contents.
  String _conflictContent() {
    final body = toJson()
      ..remove('revision')
      ..remove('ancestors')
      ..remove('updated')
      ..remove('origin')
      ..remove('appendFrom');
    if (deletedAt != null) body['deletedAt'] = true;
    for (final step in body['steps']) {
      if (step['deletedAt'] != null) step['deletedAt'] = true;
    }
    return jsonEncode(body);
  }
}

class LabStore extends ChangeNotifier {
  LabStore._(this._db, this.rootPath, this._archive);
  final Database _db;
  final String rootPath;
  final Directory? _archive;
  final _records = <String, LabRecord>{};
  final _templates = <String, _Template>{};
  final _library = <String, FlowItem>{};
  final _purged = <String>{};
  final _clearVersions = <String, List<String>>{};
  int dataVersion = 0;
  bool _closed = false;
  String? _syncStatus;
  String? backupMessage;
  bool backupError = false;
  String? _selected;
  bool _dirty = false;
  String? archiveError;
  static Future<LabStore> open(
    Directory privateDir, {
    Directory? archiveDir,
  }) async {
    await privateDir.create(recursive: true);
    await Directory(p.join(privateDir.path, 'media')).create(recursive: true);
    final db = sqlite3.open(p.join(privateDir.path, 'labnote.db'));
    try {
      db.execute('PRAGMA foreign_keys=ON');
      db.execute(
        'CREATE TABLE IF NOT EXISTS records(id TEXT PRIMARY KEY,content TEXT NOT NULL)',
      );
      db.execute(
        'CREATE TABLE IF NOT EXISTS settings(k TEXT PRIMARY KEY,v TEXT NOT NULL)',
      );
      db.execute(
        'CREATE TABLE IF NOT EXISTS history(record TEXT,revision TEXT,content TEXT NOT NULL,PRIMARY KEY(record,revision))',
      );
      db.execute('CREATE TABLE IF NOT EXISTS purges(k TEXT PRIMARY KEY)');
      final store = LabStore._(db, privateDir.path, archiveDir);
      final catalog = store._setting('templates');
      if (catalog != null)
        store._templates.addAll(_readTemplates(jsonDecode(catalog)));
      for (final row in db.select('SELECT k FROM purges')) {
        store._purged.add(row['k'] as String);
      }
      final cleared = store._setting('clearedVersions');
      if (cleared != null)
        store._clearVersions.addAll(
          _readCleared(jsonDecode(cleared), store._purged),
        );
      for (final row in db.select('SELECT id,content FROM records')) {
        final r = LabRecord.fromJson(jsonDecode(row['content']));
        if (row['id'] != r.id) throw const FormatException('实验编号不一致。');
        store._records[r.id] = r;
      }
      store._library.addAll(
        _readLibrary(jsonDecode(store._setting('flowLibrary') ?? '[]')),
      );
      store._includeLegacy();
      _createRelations(db, store._records.values);
      // A cover is a local display preference, separate from original evidence.
      db.execute('''
        CREATE TABLE IF NOT EXISTS sample_covers(
          sample TEXT PRIMARY KEY REFERENCES specimens(id) ON DELETE CASCADE,
          png BLOB NOT NULL)
      ''');
      store._dirty = store._setting('dirty') == '1';
      store._selected = store._setting('current');
      if (store.current == null)
        store._selected = store.records.firstOrNull?.id;
      if (archiveDir != null) store._writeArchives(store.records);
      return store;
    } catch (_) {
      db.close();
      rethrow;
    }
  }

  void _changeLocalSetting(String key, String value) {
    _set(key, value);
    notifyListeners();
  }

  String? _setting(String k) =>
      _db.select('SELECT v FROM settings WHERE k=?', [k]).firstOrNull?['v']
          as String?;
  void _set(String k, String v) =>
      _db.execute('INSERT OR REPLACE INTO settings VALUES(?,?)', [k, v]);

  bool get needsIntroduction =>
      _records.isEmpty &&
      _purged.isEmpty &&
      _setting('guideSeen') != '1' &&
      drafts.isEmpty;

  void dismissIntroduction() => _set('guideSeen', '1');

  Map<String, String> get drafts => {
    for (final row in _db.select(
      "SELECT k,v FROM settings WHERE k GLOB 'draft/*' ORDER BY rowid DESC",
    ))
      (row['k'] as String).substring(6): row['v'] as String,
  };

  String? readDraft(String key) => _setting('draft/$key');
  final draftChanges = ValueNotifier<int>(0);
  void writeDraft(String key, String? value) {
    final hadDraft = readDraft(key) != null;
    if (value == null) {
      _db.execute('DELETE FROM settings WHERE k=?', ['draft/$key']);
    } else {
      _set('draft/$key', value);
    }
    if (hadDraft != (value != null)) {
      Future.microtask(() {
        if (!_closed) draftChanges.value++;
      });
    }
  }

  Directory? get backupDirectory {
    if (_archive == null) return null;
    final custom = _setting('backupDirectory');
    return Directory(
      custom == null || custom.isEmpty
          ? p.join(_archive.parent.path, '备份')
          : custom,
    );
  }

  void setBackupDirectory(Directory? folder) {
    _set('backupDirectory', folder?.absolute.path ?? '');
    backupMessage = null;
    backupError = false;
    notifyListeners();
  }

  void reportBackup(String message, {bool error = false}) {
    if (_closed) return;
    backupMessage = message;
    backupError = error;
    notifyListeners();
  }

  void setSyncStatus(String? status) {
    if (_closed || status == _syncStatus) return;
    _syncStatus = status;
    notifyListeners();
  }

  String get syncDisplay {
    if (_syncStatus != null &&
        _syncStatus!.isNotEmpty &&
        _syncStatus != '已同步') {
      return _syncStatus!;
    }
    if (_dirty) return '待同步';
    final last = lastSynced;
    if (last == null) return '仅存本机';
    final today = _day(last) == _day(DateTime.now());
    return today
        ? '上次 ${_time(last).substring(0, 5)}'
        : '上次 ${last.month}/${last.day}';
  }

  List<LabRecord> historyFor(String id) => _db
      .select(
        'SELECT content FROM history WHERE record=? ORDER BY rowid DESC',
        [id],
      )
      .map((row) => LabRecord.fromJson(jsonDecode(row['content'])))
      .toList();

  Future<void> restoreVersion(LabRecord current, LabRecord previous) async {
    final saved = historyFor(
      current.id,
    ).where((r) => r.revision == previous.revision).firstOrNull;
    if (current.id != previous.id ||
        _records[current.id]?.revision != current.revision ||
        saved == null ||
        saved._conflictContent() != previous._conflictContent()) {
      throw StateError('这项实验已更新，请重新查看历史版本。');
    }
    final restored = current.edit(
      flow: saved.flow,
      title: saved.title,
      participants: saved.participants,
      batch: saved.batch,
      purpose: saved.purpose,
      conclusion: saved.conclusion,
      created: saved.created,
      project: saved.project,
      material: saved.material,
      done: saved.done,
      steps: saved.allSteps,
    );
    for (final name in _mediaNames([restored])) {
      if (!await mediaIsValid(name, force: true)) {
        throw StateError('旧版本的附件缺失或损坏，请先用备份恢复。');
      }
    }
    await save(restored);
  }

  List<LabRecord> get records =>
      _records.values.where((r) => r.deletedAt == null).toList()
        ..sort((a, b) => b.updated.compareTo(a.updated));
  List<LabRecord> get trash =>
      _records.values.where((r) => r.deletedAt != null).toList()
        ..sort((a, b) => b.deletedAt!.compareTo(a.deletedAt!));
  LabRecord? get current {
    final record = _records[_selected];
    return record?.deletedAt == null ? record : null;
  }

  List<LabSample> get sampleCatalog {
    final indexed = <String, LabSample>{};
    for (final r in records) {
      if (isComparisonGroup(r)) continue;
      for (final sample in r.participants) {
        indexed.putIfAbsent(sample.id, () => sample);
      }
    }
    return List.unmodifiable(indexed.values);
  }

  Uint8List? sampleCover(String id) =>
      _db.select('SELECT png FROM sample_covers WHERE sample=?', [
            _validId(id),
          ]).firstOrNull?['png']
          as Uint8List?;

  void setSampleCover(String id, Uint8List? png) {
    if (png == null) {
      _db.execute('DELETE FROM sample_covers WHERE sample=?', [_validId(id)]);
    } else {
      _db.execute('INSERT OR REPLACE INTO sample_covers VALUES(?,?)', [
        _validId(id),
        png,
      ]);
    }
    notifyListeners();
  }

  static List<FlowStage> _readStages(dynamic value) => [
    for (final item in value as List? ?? const []) FlowStage.fromJson(item),
  ];

  List<FlowStage> get flowTemplates =>
      _readStages(jsonDecode(_setting('flowTemplates') ?? '[]'));

  List<FlowStage> _newStages(Map<String, dynamic> data) {
    final ids = flowTemplates.map((s) => s.id).toSet();
    return _readStages(
      data['flowTemplates'],
    ).where((s) => ids.add(s.id)).toList();
  }

  Future<void> saveFlowTemplate(FlowStage stage) async {
    final copy = FlowStage(name: stage.name, tasks: stage.tasks);
    _commit([], stages: [copy], local: true);
  }

  Map<String, List<String>> get customTemplates {
    final templates = {
      for (final t in _templates.values)
        if (!t.deleted) t.id: [t.title, ...t.fields],
    };
    for (final r in records) {
      for (final s in r.steps) {
        if (s.kind.startsWith('custom:') && !_templates.containsKey(s.kind))
          templates.putIfAbsent(s.kind, () => [s.title, ...s.fields.keys]);
      }
    }
    return templates;
  }

  bool get autoSyncEnabled => _setting('autoSync') == '1';

  bool get byProject => _setting('experimentView') == 'project';
  void setByProject(bool value) {
    if (value == byProject) return;
    _set('experimentView', value ? 'project' : 'time');
    notifyListeners();
  }

  Future<void> setAutoSync(bool value) async {
    _set('autoSync', value ? '1' : '0');
    notifyListeners();
  }

  DateTime? get lastSynced {
    final value = _setting('synced');
    return value == null ? null : _date(value);
  }

  String get syncLabel => _syncStatus == '未配对'
      ? '未配对'
      : _dirty
      ? '待同步'
      : _setting('synced') == null
      ? '仅存本机'
      : '已同步';
  int _epoch = 0;
  int _sentEpoch = -1;
  void select(String id) {
    if (!_records.containsKey(id) || _records[id]!.deletedAt != null) return;
    _selected = id;
    _set('current', id);
    notifyListeners();
  }

  String mediaPath(String fileName) =>
      p.join(rootPath, 'media', _validFile(fileName));
  File mediaFile(String name) => File(mediaPath(name));
  Set<String> get fileNames => _records.values
      .expand((r) => r.allSteps)
      .expand((s) => s.files)
      .where((f) => File(mediaPath(f)).existsSync())
      .toSet();
  // Index all unique references, including trash and local history.
  Map<String, String> mediaLocations() {
    final result = <String, String>{};
    void add(LabRecord r, {bool history = false}) {
      for (final step in r.allSteps) {
        final prefix = history
            ? '历史版本 · '
            : r.deletedAt != null || step.deletedAt != null
            ? '回收站 · '
            : '';
        for (final name in step.files) {
          result.putIfAbsent(
            name,
            () =>
                prefix +
                [
                  r.title,
                  r.sampleLabel,
                  step.title,
                ].where((s) => s.isNotEmpty).join(' / '),
          );
        }
      }
    }

    for (final record in _records.values) {
      add(record);
    }
    for (final row in _db.select('SELECT content FROM history')) {
      add(LabRecord.fromJson(jsonDecode(row['content'])), history: true);
    }
    return result;
  }

  // Cache successful scans in this session only. Manual checks always reread
  // the bytes, as do recent writes on file systems with coarse timestamps.
  final _checkedMedia = <String, (int, DateTime, DateTime)>{};
  Future<bool> mediaIsValid(String name, {bool force = false}) async {
    final file = mediaFile(name);
    final before = await file.stat();
    if (before.type != FileSystemEntityType.file || before.size <= 0) {
      _checkedMedia.remove(name);
      return false;
    }
    final fingerprint = (before.size, before.modified, before.changed);
    final stable = DateTime.now().difference(before.modified).inSeconds > 2;
    if (!force && stable && _checkedMedia[name] == fingerprint) return true;
    _checkedMedia.remove(name);
    final digest = await sha256.bind(file.openRead()).first;
    if (digest.toString() != name.split('.').first) return false;
    final after = await file.stat();
    if ((after.size, after.modified, after.changed) != fingerprint)
      return false;
    if (stable) _checkedMedia[name] = fingerprint;
    return true;
  }

  Future<Set<String>> verifiedFileNames() async {
    final version = dataVersion;
    final names = <String>{};
    for (final name in _mediaNames(_records.values)) {
      if (await mediaIsValid(name)) names.add(name);
    }
    if (dataVersion != version) throw StateError('检查附件时实验有更新，请再次同步。');
    return names;
  }

  // Only a complete, verified copy may replace the app's media. Preserve a
  // damaged original outside the media index in case it can be salvaged.
  Future<void> _installMedia(String name, Stream<List<int>> source) async {
    final target = mediaFile(name);
    final tmp = File(target.path + '.' + _id() + '.part');
    try {
      await source.pipe(tmp.openWrite());
      if (await tmp.length() == 0 ||
          (await sha256.bind(tmp.openRead()).first).toString() !=
              name.split('.').first) {
        throw const FormatException('附件校验失败');
      }
      if (await target.exists()) {
        if (await mediaIsValid(name, force: true)) return;
        final damaged = await Directory(
          p.join(rootPath, 'damaged'),
        ).create(recursive: true);
        await target.copy(p.join(damaged.path, _id() + '-' + name));
      }
      _checkedMedia.remove(name);
      await tmp.rename(target.path);
    } finally {
      if (await tmp.exists()) await tmp.delete();
    }
  }

  Future<String> importFile(File f, {String? extension}) async {
    final ext = extension ?? p.extension(f.path).toLowerCase();
    if (await f.length() == 0) throw const FormatException('附件内容为空，请检查原件。');
    final hash = await sha256.bind(f.openRead()).first;
    final name = _validFile(hash.toString() + ext);
    if (!await mediaIsValid(name, force: true)) {
      await _installMedia(name, f.openRead());
    }
    return name;
  }

  Future<void> save(LabRecord r) async {
    final old = _records[r.id];
    if (_purged.contains(r.id) ||
        old?.deletedAt != null ||
        r.deletedAt != null) {
      throw StateError('实验已在回收站，请恢复后再编辑。');
    }
    if (old != null && !r.ancestors.contains(old.revision)) {
      throw StateError('这条实验已更新，请重新打开再编辑。');
    }
    if (old != null && old.steps.any((s) => s.inherited)) {
      final retained = {
        for (final s in r.steps)
          if (s.inherited) s.id: s,
      };
      for (final s in old.steps.where((s) => s.inherited)) {
        final replacement = retained[s.id];
        if (s != replacement &&
            (replacement == null ||
                jsonEncode(s.toJson()) != jsonEncode(replacement.toJson()))) {
          throw StateError('分片前的记录只读。请在子片上添加随记或返工。');
        }
      }
    }
    final templates = <String, _Template>{};
    for (final step in r.steps) {
      if (!_templates.containsKey(step.kind) &&
          RegExp(r'^custom:[0-9a-f]{32}$').hasMatch(step.kind) &&
          step.fields.isNotEmpty) {
        templates[step.kind] = _Template.create(
          step.kind,
          step.title,
          step.fields.keys.toList(),
        );
      }
    }
    _commit(
      [r],
      select: isComparisonGroup(r) ? null : r.id,
      local: true,
      templates: templates,
    );
  }

  Future<void> setDeleted(
    LabRecord record,
    bool deleted, {
    LabStep? step,
  }) async {
    final current = _records[record.id];
    if (current == null || current.revision != record.revision) {
      throw StateError('实验已更新，请重新打开后再操作。');
    }
    final LabRecord next;
    if (step == null) {
      if ((current.deletedAt != null) == deleted) return;
      if (!deleted && current.trashBatch != null) {
        _restoreBatch(current);
        return;
      }
      next = current.edit(deleted: deleted);
    } else {
      if (current.deletedAt != null) throw StateError('请先恢复整项实验。');
      final target = current.allSteps.where((s) => s.id == step.id).firstOrNull;
      if (target == null) throw StateError('找不到这条记录。');
      if (target.inherited && deleted) throw StateError('分片前的记录只读，不能单独删除。');
      if ((target.deletedAt != null) == deleted) return;
      final replacement = LabStep.fromJson({
        ...target.toJson(),
        'deletedAt': deleted ? _stamp(DateTime.now()) : null,
      });
      next = current.edit(
        steps: [
          for (final s in current.allSteps)
            if (s.id == target.id) replacement else s,
        ],
      );
    }
    _commit([next], local: true);
  }

  Future<void> addStep(LabStep step, {String? recordId}) async {
    final r = _records[recordId ?? _selected];
    if (r == null) throw StateError('请先新建实验');
    await save(r.edit(steps: [...r.allSteps, step], done: false));
  }

  Future<void> toggleDone() async {
    final r = current;
    if (r != null) await save(r.edit(done: !r.done));
  }

  static Set<String> _mediaNames(Iterable<LabRecord> records) =>
      records.expand((r) => r.allSteps).expand((s) => s.files).toSet();

  static Set<String> _readPurges(Map<String, dynamic> data) {
    final keys = List<String>.from(data['purged'] ?? const []);
    final format = RegExp(r'^[0-9a-f]{32}(/[0-9a-f]{32})?$');
    if (keys.any((key) => !format.hasMatch(key))) {
      throw const FormatException('回收站标记无效');
    }
    return keys.toSet();
  }

  static LabRecord _redact(LabRecord record, Set<String> keys) {
    if (keys.isEmpty) return record;
    final steps = record.allSteps
        .where((s) => !keys.contains('${record.id}/${s.id}'))
        .toList();
    if (steps.length == record.allSteps.length) return record;
    return LabRecord.fromJson({
      ...record.toJson(),
      'steps': steps.map((s) => s.toJson()).toList(),
    });
  }

  static List<LabRecord> _decodeRecords(
    Map<String, dynamic> data,
    Set<String> purged, {
    String key = 'records',
  }) {
    final list = (data[key] as List).map((json) {
      if (const {5, 6, 7, 8, notebookSchema}.contains(data['schema']) &&
          (json['participants'] is! List ||
              (json['steps'] as List).any(
                (s) => s['sampleIds'] is! List || s['enteredAt'] is! String,
              ))) {
        throw const FormatException('实验缺少样品或步骤归属信息。');
      }
      return LabRecord.fromJson(json);
    }).toList();
    if (key == 'records' &&
        list.map((r) => r.id).toSet().length != list.length) {
      throw const FormatException('实验编号重复');
    }
    return [
      for (final r in list)
        if (!purged.contains(r.id)) _redact(r, purged),
    ];
  }

  static Map<String, List<String>> _readCleared(
    dynamic data,
    Set<String> keys,
  ) {
    final result = <String, List<String>>{};
    if (data == null) return result;
    const error = FormatException('清空回收站的版本信息不完整。');
    if (data is! Map) throw error;
    for (final item in data.entries) {
      if (!keys.contains(item.key) || item.value is! List) throw error;
      result[item.key] = (item.value as List).map(_validId).toList();
    }
    return result;
  }

  static String _stepSignature(LabStep step) => sha256
      .convert(utf8.encode(jsonEncode(step.toJson()..remove('deletedAt'))))
      .toString()
      .substring(0, 32);

  // Only an offline edit that the device clearing the trash could not see
  // is preserved. A stale copy of the deleted data must stay deleted.
  static List<LabRecord> _offlineCopies(
    Iterable<LabRecord> records,
    Set<String> purged,
    Map<String, List<String>> seen,
  ) {
    final copies = <LabRecord>[];
    if (seen.isEmpty) return copies;
    for (final r in records) {
      if (r.deletedAt != null) continue;
      final whole = purged.contains(r.id);
      final known = seen[r.id];
      if (whole && (known == null || known.contains(r.revision))) continue;
      final changed = whole
          ? _redact(r, purged).steps
          : r.steps.where((s) {
              final revisions = seen[r.id + '/' + s.id];
              return revisions != null &&
                  !revisions.contains(r.revision) &&
                  !revisions.contains(_stepSignature(s));
            }).toList();
      if (!whole && changed.isEmpty) continue;
      final id = sha256
          .convert(utf8.encode('offline/' + r.id + '/' + r.revision))
          .toString()
          .substring(0, 32);
      if (purged.contains(id)) continue;
      copies.add(
        LabRecord.fromJson({
          ...r.toJson(),
          'id': id,
          'title': r.title + '（冲突副本）',
          if (r.flow != null)
            'project': r.project + '（冲突副本 ' + id.substring(0, 6) + '）',
          'steps': changed.map((s) => s.toJson()).toList(),
        }),
      );
    }
    return copies;
  }

  static Set<String> requiredSyncFiles(
    Map<String, dynamic> local,
    Map<String, dynamic> remote,
  ) {
    final a = _readPurges(local), b = _readPurges(remote);
    final keys = {...a, ...b};
    return _mediaNames([
      ..._decodeRecords(local, keys),
      ..._decodeRecords(remote, keys),
      if (b.isNotEmpty)
        ..._offlineCopies(
          _decodeRecords(local, {}),
          keys,
          _readCleared(remote['clearedVersions'], b),
        ),
      if (a.isNotEmpty)
        ..._offlineCopies(
          _decodeRecords(remote, {}),
          keys,
          _readCleared(local['clearedVersions'], a),
        ),
    ]);
  }

  int get trashCount =>
      trashEntries.length +
      records.fold<int>(0, (n, r) => n + r.deletedSteps.length);
  Future<void> emptyTrash(int expectedVersion) async {
    if (expectedVersion != dataVersion) throw StateError('回收站已更新，请确认最新内容。');
    final keys = <String>{
      for (final r in trash) r.id,
      for (final r in records)
        for (final s in r.deletedSteps) '${r.id}/${s.id}',
    };
    final seen = <String, List<String>>{
      for (final r in trash) r.id: [...r.ancestors, r.revision],
      for (final r in records)
        for (final s in r.deletedSteps)
          r.id + '/' + s.id: [...r.ancestors, r.revision, _stepSignature(s)],
    };
    if (keys.isNotEmpty)
      _commit([], local: true, purges: keys, clearedVersions: seen);
  }

  void _rememberVersion(LabRecord record) {
    _db.execute('INSERT OR IGNORE INTO history VALUES(?,?,?)', [
      record.id,
      record.revision,
      jsonEncode(record.toJson()),
    ]);
  }

  void _commit(
    List<LabRecord> items, {
    ({String id, String value})? binding,
    String? select,
    bool local = false,
    Set<String> purges = const {},
    List<LabRecord> importedHistory = const [],
    Map<String, _Template> templates = const {},
    Map<String, FlowItem> libraryChanges = const {},
    List<FlowStage> stages = const [],
    Map<String, List<String>> clearedVersions = const {},
  }) {
    final added = purges.difference(_purged);
    final keys = {..._purged, ...added};
    final cleared = {
      for (final key in added)
        if (clearedVersions[key] != null) key: clearedVersions[key]!,
    };
    final updates = <String, LabRecord>{for (final r in items) r.id: r};
    final affected = added.map((key) => key.split('/').first).toSet();
    final orphans = <String>{};
    for (final id in affected) {
      if (_records.containsKey(id))
        updates.putIfAbsent(id, () => _records[id]!);
    }
    final next = {..._records};
    for (final r in updates.values) {
      if (keys.contains(r.id)) {
        next.remove(r.id);
      } else {
        next[r.id] = _redact(r, keys);
      }
    }
    var nextSelection = select ?? _selected;
    if (next[nextSelection] == null || next[nextSelection]!.deletedAt != null) {
      final active = next.values.where((r) => r.deletedAt == null).toList()
        ..sort((a, b) => b.updated.compareTo(a.updated));
      nextSelection = active.firstOrNull?.id;
    }
    _db.execute('BEGIN IMMEDIATE');
    try {
      _updateParents(updates.keys, next);
      _relocateDrafts(updates.keys, next);
      for (final key in added) {
        _db.execute('INSERT OR IGNORE INTO purges VALUES(?)', [key]);
        // Local drafts and pending recordings survive a purge on either device.
      }
      for (final id in affected) {
        final previous = historyFor(id);
        orphans.addAll(_mediaNames(previous));
        if (_records.containsKey(id))
          orphans.addAll(_mediaNames([_records[id]!]));
        _db.execute('DELETE FROM history WHERE record=?', [id]);
        if (!keys.contains(id)) {
          for (final item in previous.reversed) {
            _rememberVersion(_redact(item, keys));
          }
        }
      }
      for (final r in updates.values) {
        final row = _db.select('SELECT content FROM records WHERE id=?', [
          r.id,
        ]).firstOrNull;
        if ((row == null ? null : jsonDecode(row['content'])['revision']) !=
            _records[r.id]?.revision) {
          throw StateError('实验已在其他窗口更新，请重新打开 LabNote 后再操作。');
        }
        final saved = next[r.id];
        if (saved == null) {
          _db.execute('DELETE FROM records WHERE id=?', [r.id]);
          continue;
        }
        final before = _records[r.id];
        if (before != null && before.revision != saved.revision) {
          _rememberVersion(_redact(before, keys));
        }
        _db.execute('INSERT OR REPLACE INTO records(id,content) VALUES(?,?)', [
          r.id,
          jsonEncode(saved.toJson()),
        ]);
        _indexRecord(_db, saved);
      }
      if (updates.isNotEmpty) {
        _db.execute(
          'DELETE FROM specimens WHERE NOT EXISTS (SELECT 1 FROM participants WHERE specimen=specimens.id)',
        );
      }
      for (final r in importedHistory) {
        if (next.containsKey(r.id) && r.revision != next[r.id]!.revision) {
          _rememberVersion(_redact(r, keys));
        }
      }
      if (binding != null)
        _set('instrument/' + _validId(binding.id), binding.value);
      _set('current', nextSelection ?? '');
      if (libraryChanges.isNotEmpty)
        _set('flowLibrary', jsonEncode(_libraryJson(libraryChanges)));
      if (stages.isNotEmpty) {
        _set('flowTemplates', jsonEncode([...flowTemplates, ...stages]));
      }
      if (cleared.isNotEmpty)
        _set('clearedVersions', jsonEncode({..._clearVersions, ...cleared}));
      if (templates.isNotEmpty) {
        _set(
          'templates',
          jsonEncode(_templateList({..._templates, ...templates})),
        );
      }
      _set('dirty', '1');
      _db.execute('COMMIT');
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
    _dirty = true;
    if (local) _epoch++;
    dataVersion++;
    _purged.addAll(added);
    _clearVersions.addAll(cleared);
    _templates.addAll(templates);
    _library.addAll(libraryChanges);
    _records
      ..clear()
      ..addAll(next);
    _selected = nextSelection;
    if (templates.isNotEmpty || stages.isNotEmpty) _includeLegacy();
    _writeArchives(
      archiveError == null
          ? updates.keys.map((k) => next[k]).whereType<LabRecord>()
          : records,
    );
    if (orphans.isNotEmpty) {
      orphans.removeAll(_mediaNames(_records.values));
      for (final row in _db.select('SELECT content FROM history')) {
        orphans.removeAll(
          _mediaNames([LabRecord.fromJson(jsonDecode(row['content']))]),
        );
      }
      for (final f in orphans.map(mediaFile)) {
        try {
          if (f.existsSync()) f.deleteSync();
        } on FileSystemException {
          archiveError = '记录已清理，部分附件正被占用。';
        }
      }
    }
    notifyListeners();
  }

  int get localEpoch => _epoch;
  bool get hasPendingSync => _dirty;

  Map<String, String>? _receipt;
  int _receiptEpoch = -1;

  String? acknowledgedRevision(String id) {
    final confirmed = _receipt ??= Map<String, String>.from(
      jsonDecode(_setting('syncReceipt') ?? '{}'),
    );
    return confirmed[id];
  }

  void clearSyncReceipt() {
    _db.execute('DELETE FROM settings WHERE k=?', ['syncReceipt']);
    _receipt = null;
    _receiptEpoch = -1;
    notifyListeners();
  }

  Future<void> markSynced({int? epoch, Map<String, String>? revisions}) async {
    // A later edit (or even another call to snapshot) must not inherit an
    // earlier receipt. Only the authenticated transfer can supply revisions.
    final sent = epoch ?? _sentEpoch;
    if (sent < _receiptEpoch || sent < 0) return;
    final current = sent == _epoch;
    if (!current && revisions == null) return;
    _db.execute('BEGIN IMMEDIATE');
    try {
      if (revisions != null) _set('syncReceipt', jsonEncode(revisions));
      if (current) {
        _set('synced', _stamp(DateTime.now()));
        _set('dirty', '0');
      }
      _db.execute('COMMIT');
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
    if (revisions != null) {
      _receipt = revisions;
      _receiptEpoch = sent;
    }
    if (current) _dirty = false;
    notifyListeners();
  }

  Map<String, dynamic> backupData() => {
    'flowLibrary': _libraryJson(),
    'flowTemplates': flowTemplates.map((s) => s.toJson()).toList(),
    'schema': notebookSchema,
    'templates': _templateList(_templates),
    'records': (_records.values.toList()..sort((a, b) => a.id.compareTo(b.id)))
        .map((r) => r.toJson())
        .toList(),
    'history': [
      for (final row in _db.select(
        'SELECT content FROM history ORDER BY rowid',
      ))
        jsonDecode(row['content']),
    ],
    'purged': _purged.toList()..sort(),
    'clearedVersions': {..._clearVersions},
    'files': <String, String>{},
  };

  // The same read-only checks apply to verification and restore.
  static Set<String> validateBackupMetadata(Map<String, dynamic> data) =>
      _parseBackup(data).files;

  static ({
    List<LabRecord> source,
    List<LabRecord> history,
    Map<String, _Template> templates,
    Set<String> markers,
    Map<String, List<String>> seen,
    Set<String> ids,
    Set<String> files,
  })
  _parseBackup(Map<String, dynamic> data) {
    if (data['schema'] != 3 &&
        data['schema'] != 4 &&
        data['schema'] != 5 &&
        data['schema'] != 6 &&
        data['schema'] != 7 &&
        data['schema'] != 8 &&
        data['schema'] != notebookSchema)
      throw const FormatException('备份版本不兼容。');
    if (data['files'] is! Map ||
        (data['files'] as Map).isNotEmpty ||
        data['purged'] is! List) {
      throw const FormatException('备份文件索引不完整。');
    }
    try {
      final source = _decodeRecords(data, {});
      _readStages(data['flowTemplates']);
      _readLibrary(data['flowLibrary']);
      final history = _decodeRecords(data, {}, key: 'history');
      final markers = _readPurges(data);
      final seen = _readCleared(data['clearedVersions'], markers);
      final ids = source.map((r) => r.id).toSet();
      final revisions = <(String, String)>{};
      if (history.any(
            (r) => !ids.contains(r.id) || !revisions.add((r.id, r.revision)),
          ) ||
          source.any((r) => markers.contains(r.id))) {
        throw const FormatException('备份中的历史版本与实验不匹配。');
      }
      for (final r in [...source, ...history]) {
        final steps = <String>{};
        for (final step in r.allSteps) {
          if (!steps.add(step.id) || markers.contains(r.id + '/' + step.id)) {
            throw const FormatException('备份中的步骤编号重复或与删除标记冲突。');
          }
        }
      }
      return (
        source: source,
        history: history,
        templates: _readTemplates(data['templates'] ?? []),
        markers: markers,
        seen: seen,
        ids: ids,
        files: _mediaNames([...source, ...history]),
      );
    } on TypeError {
      throw const FormatException('备份中的实验数据格式错误。');
    }
  }

  Future<int> importBackup(
    Map<String, dynamic> data,
    Map<String, File> stagedFiles,
  ) async {
    final parsed = _parseBackup(data);
    final libraryChanges = _mergeLibrary(
      _readLibrary(data['flowLibrary']),
      backup: true,
    );
    final stages = _newStages(data);
    final (
      :source,
      :history,
      :markers,
      :seen,
      :ids,
      :files,
      templates: incomingTemplates,
    ) = parsed;
    final templates = _mergeTemplates(
      _templates,
      incomingTemplates,
      backup: true,
      legacyIds: customTemplates.keys.toSet(),
    );
    final startingVersion = dataVersion;
    if (!setEquals(files, stagedFiles.keys.toSet()))
      throw const FormatException('备份中缺少附件。');
    // Never apply the backup's deletions to a live notebook. An older state
    // becomes a separate experiment if there is already a different revision.
    final fresh = _records.isEmpty && _purged.isEmpty && _templates.isEmpty;
    final remap = <String, String>{};
    final changes = <LabRecord>[];
    for (final r in source) {
      final existing = _records[r.id];
      final wasPurged =
          _purged.contains(r.id) ||
          _purged.any((k) => k.startsWith('${r.id}/'));
      if (existing != null &&
          existing.revision == r.revision &&
          existing._conflictContent() == r._conflictContent()) {
        remap[r.id] = r.id;
        continue;
      }
      if (existing == null && !wasPurged) {
        changes.add(r);
        remap[r.id] = r.id;
        continue;
      }
      // A purge keeps its id forever. Try the next stable id if the
      // prior recovery was edited, redacted or subsequently destroyed.
      var id = _backupCopyId(r.id + '/' + r.revision);
      while (true) {
        if (ids.contains(id)) throw const FormatException('备份编号冲突。');
        final recovered = LabRecord.fromJson({
          ...r.toJson(),
          'id': id,
          'title': r.title + '（备份恢复）',
          if (r.flow != null)
            'project': r.project + '（备份恢复 ' + id.substring(0, 6) + '）',
        });
        final previous = _records[id];
        if (previous != null &&
            previous.revision == r.revision &&
            previous._conflictContent() == recovered._conflictContent()) {
          remap[r.id] = id;
          break;
        }
        if (previous == null && !_purged.contains(id)) {
          changes.add(recovered);
          remap[r.id] = id;
          break;
        }
        id = _backupCopyId(id);
      }
    }
    final imported = [
      for (final r in history)
        if (remap.containsKey(r.id))
          LabRecord.fromJson({...r.toJson(), 'id': remap[r.id]}),
    ];
    for (final name in files) {
      if (!await mediaIsValid(name, force: true)) {
        await _installMedia(name, stagedFiles[name]!.openRead());
      }
    }
    if (startingVersion != dataVersion) throw StateError('接收期间实验有更新，请重新恢复。');
    if (changes.isNotEmpty ||
        libraryChanges.isNotEmpty ||
        stages.isNotEmpty ||
        templates.isNotEmpty ||
        imported.isNotEmpty ||
        (fresh && markers.isNotEmpty)) {
      _commit(
        changes,
        importedHistory: imported,
        libraryChanges: libraryChanges,
        stages: stages,
        templates: templates,
        local: true,
        purges: fresh ? markers : const {},
        clearedVersions: seen,
      );
    }
    return changes.length;
  }

  Future<Map<String, dynamic>> snapshot({
    Set<String> skipFiles = const {},
    bool metadataOnly = false,
  }) async {
    _sentEpoch = _epoch;
    // Deletion is a revision too. A peer with an older copy must receive it.
    final list = _records.values.toList();
    final attachments = <String, String>{};
    final names = metadataOnly
        ? <String>{}
        : _mediaNames(list).difference(skipFiles);
    int size = 0;
    for (final name in names) {
      final f = File(mediaPath(name));
      size += await f.length();
      if (size >= 24 * 1024 * 1024)
        throw StateError('待传附件超过单次 24 MB 限制，原件仍保存在本机。');
      attachments[name] = base64Encode(await f.readAsBytes());
    }
    return {
      'schema': notebookSchema,
      'flowLibrary': _libraryJson(),
      'flowTemplates': flowTemplates.map((s) => s.toJson()).toList(),
      'templates': _templateList(_templates),
      'purged': _purged.toList()..sort(),
      'clearedVersions': {..._clearVersions},
      'records': list.map((r) => r.toJson()).toList(),
      'files': attachments,
    };
  }

  Future<int> mergeSnapshot(
    Map<String, dynamic> json, {
    Map<String, File> stagedFiles = const {},
  }) async {
    if (!const {notebookSchema, 8, 7, 6}.contains(json['schema']))
      throw const FormatException('实验数据版本不兼容');
    final libraryChanges = _mergeLibrary(_readLibrary(json['flowLibrary']));
    final stages = _newStages(json);
    final remoteTemplates = _readTemplates(json['templates'] ?? []);
    final startingVersion = dataVersion;
    final purges = _readPurges(json);
    final keys = {..._purged, ...purges};
    final seen = _readCleared(json['clearedVersions'], purges);
    final original = _decodeRecords(json, {});
    final incoming = [
      ..._decodeRecords(json, keys),
      ..._offlineCopies(original, keys, _clearVersions),
      ..._offlineCopies(_records.values, keys, seen),
    ];
    final raw = Map<String, String>.from(json['files']);
    final needed = _mediaNames([
      ...incoming,
      for (final r in _records.values)
        if (!keys.contains(r.id)) _redact(r, keys),
    ]);
    final known = {...needed, ..._mediaNames(original)};
    if ([...raw.keys, ...stagedFiles.keys].any((f) => !known.contains(f)))
      throw const FormatException('包含无关附件');
    for (final name in needed) {
      if (await mediaIsValid(name)) continue;
      final staged = stagedFiles[name];
      if (staged == null && !raw.containsKey(name)) {
        throw const FormatException('缺少附件，同步已中止');
      }
      await _installMedia(
        name,
        staged?.openRead() ?? Stream.value(base64Decode(raw[name]!)),
      );
    }
    if (startingVersion != dataVersion) throw StateError('同步期间记录有更新，请重新同步。');
    final changes = <String, LabRecord>{};
    for (final r in incoming) {
      final existing = changes[r.id] ?? _records[r.id];
      final old = existing == null ? null : _redact(existing, keys);
      if (old == null) {
        changes[r.id] = r;
        continue;
      }
      if (old.revision == r.revision || old.ancestors.contains(r.revision))
        continue;
      if (r.ancestors.contains(old.revision)) {
        changes[r.id] = r;
        continue;
      }
      // Preserve the original deletion; keep any concurrent work as a visible copy.
      final branches = [old, r]
        ..sort((a, b) {
          if ((a.deletedAt == null) != (b.deletedAt == null)) {
            return a.deletedAt != null ? -1 : 1;
          }
          final removed = b.deletedSteps.length.compareTo(
            a.deletedSteps.length,
          );
          return removed != 0 ? removed : a.revision.compareTo(b.revision);
        });
      final a = branches.first, b = branches.last;
      final parents = {
        ...a.ancestors,
        a.revision,
        ...b.ancestors,
        b.revision,
      }.toList()..sort();
      final rev = sha256
          .convert(utf8.encode(parents.join(',')))
          .toString()
          .substring(0, 32);
      final additions = _independentSteps(a, b);
      changes[r.id] = LabRecord.fromJson({
        ...a.toJson(),
        'revision': rev,
        'ancestors': parents,
        'appendFrom': null,
        if (additions != null) ...{
          'steps': additions.map((s) => s.toJson()).toList(),
          'origin': '双端合并',
          'updated': _stamp(
            a.updated.isAfter(b.updated) ? a.updated : b.updated,
          ),
        },
      });
      if (additions != null) continue;
      if (!_records.containsKey(b.revision) &&
          a._conflictContent() != b._conflictContent()) {
        changes.putIfAbsent(
          b.revision,
          () => LabRecord.fromJson({
            ...b.toJson(),
            'id': b.revision,
            'title': b.title + '（冲突副本）',
            if (b.flow != null)
              'project':
                  b.project + '（冲突副本 ' + b.revision.substring(0, 6) + '）',
          }),
        );
      }
    }
    final removed = purges.difference(_purged);
    final templates = _mergeTemplates(_templates, remoteTemplates);
    if (changes.isNotEmpty ||
        removed.isNotEmpty ||
        libraryChanges.isNotEmpty ||
        templates.isNotEmpty ||
        stages.isNotEmpty)
      _commit(
        changes.values.toList(),
        stages: stages,
        libraryChanges: libraryChanges,
        purges: removed,
        templates: templates,
        clearedVersions: seen,
      );
    return changes.length +
        removed.length +
        templates.length +
        stages.length +
        libraryChanges.length;
  }

  String archivePath(LabRecord r) {
    final saved = _setting('folder.' + r.id);
    if (saved != null) return p.join(_archive?.path ?? rootPath, saved);
    final title = String.fromCharCodes(
      r.title.runes.take(32),
    ).replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_');
    final folder = _day(r.created) + '_' + title + '_' + r.id.substring(0, 10);
    _set('folder.' + r.id, folder);
    return p.join(_archive?.path ?? rootPath, folder);
  }

  void _writeArchives(Iterable<LabRecord> items) {
    if (_archive == null) return;
    archiveError = null;
    for (final r in items) {
      // Previously exported files may have been modified outside LabNote.
      if (r.deletedAt != null) continue;
      try {
        _archiveRecord(r);
      } on FileSystemException catch (e) {
        archiveError = '本机数据库已保存，文件归档失败：' + e.message;
      }
    }
  }

  void _archiveRecord(LabRecord r) {
    final dir = Directory(archivePath(r))..createSync(recursive: true);
    final md = StringBuffer()
      ..writeln('# ' + r.title)
      ..writeln()
      ..writeln('项目 · ' + r.project + '  ')
      ..writeln('样品 · ' + r.sampleLabel + '　' + r.material + '  ')
      ..writeln('实验时间 · ' + _day(r.created) + ' ' + _time(r.created));
    if (r.batch.isNotEmpty) md.writeln('\n批次 · ' + r.batch);
    if (r.purpose.isNotEmpty) md.writeln('\n## 实验目的\n\n' + r.purpose);
    for (final s in r.steps) {
      md
        ..writeln()
        ..writeln('## ' + _day(s.time) + ' ' + _time(s.time) + ' ' + s.title)
        ..writeln()
        ..writeln('归属 · ' + r.scopeLabel(s))
        ..writeln();
      for (final f in r.parameterEntries(s)) {
        md.writeln('- ' + f.key + '　' + f.value);
      }
      if (r.allNotes(s).isNotEmpty)
        md
          ..writeln()
          ..writeln(r.allNotes(s));
      for (final f in s.files) {
        final audio = isAudioFile(f), folder = audio ? '录音' : '原始照片';
        Directory(p.join(dir.path, folder)).createSync(recursive: true);
        final dest = File(p.join(dir.path, folder, f));
        if (!dest.existsSync()) {
          final tmp = File(
            mediaPath(f),
          ).copySync(dest.path + '.' + _id() + '.part');
          tmp.renameSync(dest.path);
        }
        md
          ..writeln()
          ..writeln(
            (audio ? '[录音]' : '![实验照片]') + '(' + folder + '/' + f + ')',
          );
      }
    }
    if (r.conclusion.isNotEmpty) md.writeln('\n## 实验结论\n\n' + r.conclusion);
    void write(String name, String text) {
      final target = File(p.join(dir.path, name));
      if (target.existsSync()) {
        final existing = target.readAsBytesSync(),
            hash = sha256.convert(existing).toString();
        if (hash == sha256.convert(utf8.encode(text)).toString()) return;
        if (hash != _setting('export.' + r.id + name)) {
          target.copySync(
            p.join(dir.path, '外部修改_' + _id().substring(0, 8) + '_' + name),
          );
        }
      }
      final tmp = File(target.path + '.' + _id() + '.part')
        ..writeAsStringSync(text, flush: true);
      tmp.renameSync(target.path);
      _set(
        'export.' + r.id + name,
        sha256.convert(utf8.encode(text)).toString(),
      );
    }

    write('实验记录.md', md.toString());
    write(
      '实验参数.json',
      const JsonEncoder.withIndent('  ').convert(r.toJson(forArchive: true)),
    );
  }

  @override
  void dispose() {
    _closed = true;
    draftChanges.dispose();
    _db.close();
    super.dispose();
  }
}
