part of 'model.dart';

// The immutable record snapshot travels with each revision. Its queryable
// relationships are rebuilt in the very same transaction as the snapshot.
void _indexRecord(Database db, LabRecord r) {
  for (final m in r.participants.indexed) {
    final (n, s) = m;
    db.execute('INSERT OR IGNORE INTO specimens(id,parent) VALUES(?,?)', [
      s.id,
      s.parentId,
    ]);
    if (db.select('SELECT parent FROM specimens WHERE id=?', [
          s.id,
        ]).single['parent'] !=
        s.parentId) {
      throw const FormatException('同一片样品的母片信息不一致。');
    }
    db.execute('INSERT INTO participants VALUES(?,?,?,?,?,?,?)', [
      r.id,
      s.id,
      n,
      s.label,
      s.batch,
      s.material,
      jsonEncode(s.aliases),
    ]);
  }
  for (final s in r.allSteps) {
    db.execute('INSERT INTO steps VALUES(?,?,?,?,?,?,?,?)', [
      r.id,
      s.id,
      s.kind,
      s.title,
      _stamp(s.time),
      _stamp(s.enteredAt),
      s.deletedAt == null ? 0 : 1,
      s.sourceFile,
    ]);
    for (final id in s.sampleIds) {
      db.execute('INSERT INTO step_samples VALUES(?,?,?)', [r.id, s.id, id]);
    }
    for (final (i, name) in s.files.indexed) {
      db.execute('INSERT INTO media_refs VALUES(?,?,?,?)', [
        r.id,
        s.id,
        i,
        name,
      ]);
    }
    final v = s.reading;
    if (v != null) {
      db.execute('INSERT INTO readings VALUES(?,?,?,?,?,?,?,?,?)', [
        r.id,
        s.id,
        s.sampleIds.single,
        v.metric,
        v.method,
        v.point,
        v.repeat,
        v.value,
        v.unit,
      ]);
    }
  }
}

void _createRelations(Database db, Iterable<LabRecord> records) {
  final version = db.select('PRAGMA user_version').single.values.first as int;
  if (version > notebookSchema)
    throw const FormatException('实验库由更高版本创建，请更新 LabNote。');
  if (version == notebookSchema) return;
  if (version == 5 || version == 6 || version == 7) {
    // Instrument and plan metadata live in snapshots. Tables are unchanged.
    db.execute('PRAGMA user_version=$notebookSchema');
    return;
  }
  db.execute('BEGIN IMMEDIATE');
  try {
    db.execute('''
      CREATE TABLE specimens(id TEXT PRIMARY KEY,parent TEXT);
      CREATE TABLE participants(
        experiment TEXT REFERENCES records(id) ON DELETE CASCADE,
        specimen TEXT REFERENCES specimens(id),position INTEGER,label TEXT,
        batch TEXT,material TEXT,aliases TEXT,
        PRIMARY KEY(experiment,specimen),UNIQUE(experiment,label));
      CREATE INDEX by_specimen ON participants(specimen);
      CREATE TABLE steps(
        experiment TEXT REFERENCES records(id) ON DELETE CASCADE,
        step TEXT,kind TEXT,title TEXT,occurred TEXT,entered TEXT,
        trashed INTEGER,original TEXT,PRIMARY KEY(experiment,step));
      CREATE TABLE step_samples(
        experiment TEXT,step TEXT,specimen TEXT,
        PRIMARY KEY(experiment,step,specimen),
        FOREIGN KEY (experiment,step) REFERENCES steps ON DELETE CASCADE,
        FOREIGN KEY (experiment,specimen) REFERENCES participants ON DELETE CASCADE);
      CREATE INDEX sample_steps ON step_samples(specimen);
      CREATE TABLE readings(
        experiment TEXT,step TEXT,specimen TEXT,metric TEXT,method TEXT,
        point TEXT,repeat_no INTEGER,raw_value TEXT,unit TEXT,
        PRIMARY KEY(experiment,step),
        FOREIGN KEY (experiment,step,specimen) REFERENCES step_samples ON DELETE CASCADE);
      CREATE TABLE media_refs(
        experiment TEXT,step TEXT,position INTEGER,name TEXT,
        PRIMARY KEY(experiment,step,position),
        FOREIGN KEY (experiment,step) REFERENCES steps ON DELETE CASCADE);
    ''');
    for (final r in records) {
      db.execute('UPDATE records SET content=? WHERE id=?', [
        jsonEncode(r.toJson()),
        r.id,
      ]);
      _indexRecord(db, r);
    }
    for (final row in db.select(
      'SELECT record,revision,content FROM history',
    )) {
      final old = LabRecord.fromJson(jsonDecode(row['content']));
      if (old.id != row['record'] || old.revision != row['revision']) {
        throw const FormatException('旧版历史记录的编号不一致。');
      }
      db.execute('UPDATE history SET content=? WHERE record=? AND revision=?', [
        jsonEncode(old.toJson()),
        old.id,
        old.revision,
      ]);
    }
    db.execute('PRAGMA user_version=$notebookSchema');
    db.execute('COMMIT');
  } catch (_) {
    db.execute('ROLLBACK');
    rethrow;
  }
}
