// Host-only contract checks. Run from the repository root with Node.js 24.
// Execute the production bridge with a simulated picker and isolated files.
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { stripTypeScriptTypes } = require('node:module');
const { test } = require('node:test');
const { setImmediate: tick } = require('node:timers/promises');

const source = readFileSync(
  'ohos/entry/src/main/ets/entryability/LabNoteDocuments.ets',
  'utf8',
);
const loadBridge = Function(
  'MethodChannel', 'picker', 'fileIo', 'util',
  stripTypeScriptTypes(
    source.replace(/^import .*$/gm, '').replace('export class', 'class'),
  ) + '\nreturn LabNoteDocuments;',
);
const ctx = { filesDir: '/app/files', cacheDir: '/app/cache' };
const picked = 'file://docs/opaque/1001';
const target = 'file://docs/opaque/1002';
const id = '97423377-e07b-43fa-95a6-4fb236707ed8';
const temp = ctx.cacheDir + '/labnote-import-' + id + '.labnote';
const backup = ctx.cacheDir + '/labnote-export-X/实验备份.labnote';
const report = ctx.cacheDir + '/labnote-report-Y/薄膜测量';
const bytes = Buffer.from([0, 10, 13, 127, 128, 255, 0, 1]);
const modes = { READ_ONLY: 0, WRITE_ONLY: 1, CREATE: 64, NOFOLLOW: 131072 };

function setup(t) {
  const files = new Map(), handles = new Map(), channels = new Map();
  const replies = [], prompts = [], opens = [], removed = [], synced = [];
  let next = 0;
  const state = { selection: [picked], destination: [target] };

  function put(name, data, type = 'file') {
    files.set(name, {
      ino: BigInt(++next),
      bytes: Buffer.from(data),
      get size() { return this.bytes.length; },
      isFile: () => type === 'file',
      isDirectory: () => type === 'dir',
      isSymbolicLink: () => type === 'link',
    });
  }
  put(picked, bytes);
  put(target, '');
  put(ctx.cacheDir + '/labnote-export-X', '', 'dir');
  put(ctx.cacheDir + '/labnote-report-Y', '', 'dir');
  put(backup, bytes);
  put(report + '.csv', '\ufeff样品,数值\r\n甲,1.2\r\n');
  put(report + '.html', '<h1>薄膜测量</h1>');

  class MethodChannel {
    constructor(messenger, name) { this.name = name; }
    setMethodCallHandler(handler) { channels.set(this.name, handler); }
  }
  const picker = {
    DocumentSelectOptions: class {},
    DocumentSaveOptions: class {},
    DocumentViewPicker: class {
      constructor(context) { this.context = context; }
      async select(options) {
        prompts.push([this.context, 'select', { ...options }]);
        if (state.fail === 'select') throw Error('sensitive document name');
        return state.selection;
      }
      async save(options) {
        prompts.push([this.context, 'save', { ...options }]);
        if (state.fail === 'save') throw Error('sensitive document name');
        return state.destination;
      }
    },
  };
  const fileIo = {
    OpenMode: modes,
    async access(name) { return files.has(name); },
    async lstat(name) { return files.get(name); },
    async stat(fd) { return handles.get(fd).entry; },
    async open(name, mode) {
      opens.push([name, mode]);
      if (state.beforeOpen) state.beforeOpen(name);
      if (mode & modes.CREATE && !files.has(name)) put(name, '');
      const entry = files.get(name);
      if (!entry || (entry.isSymbolicLink() && mode & modes.NOFOLLOW)) {
        throw Error('sensitive path unavailable');
      }
      const fd = ++next;
      handles.set(fd, { entry, name, mode });
      return { fd };
    },
    async copyFile(from, to) {
      if (state.delayCopy) await state.delayCopy;
      const src = handles.get(from), dst = handles.get(to);
      if ((src.mode & modes.WRITE_ONLY) || !(dst.mode & modes.WRITE_ONLY)) {
        throw Error('Bad descriptor');
      }
      if (state.fail === 'copy') throw Error('sensitive source');
      const data = src.entry.bytes;
      dst.entry.bytes = Buffer.from(state.fail === 'short' ? data.subarray(1) : data);
    },
    async fsync(fd) {
      synced.push(handles.get(fd).name);
      if (state.fail === 'sync') throw Error('No space');
    },
    async close(file) {
      const { name } = handles.get(file.fd);
      handles.delete(file.fd);
      if (state.fail === 'close:' + name) throw Error('Failed to close');
    },
    async unlink(name) {
      removed.push(name);
      files.delete(name);
    },
  };
  const Documents = loadBridge(MethodChannel, picker, fileIo, {
    generateRandomUUID: () => id,
  });
  const engine = { getDartExecutor: () => ({ getBinaryMessenger: () => ({}) }) };
  const bridge = new Documents(engine, ctx);

  function call(method, args = null, channel = 'backup') {
    const result = [];
    replies.push(result);
    return new Promise((resolve) => {
      function send(value) {
        result.push(value);
        resolve(value);
      }
      channels.get('org.labnote/' + channel).onMethodCall({ method, args }, {
        success: send,
        error(code, message, details) {
          if (details !== null || /file:\/\/|sensitive|\/app\//.test(message)) {
            send('leaked details');
          } else {
            send(code);
          }
        },
        notImplemented: () => send('unsupported'),
      });
    });
  }
  t.after(async () => {
    bridge.dispose();
    await tick();
    assert.deepEqual([...channels.values()], [null, null]);
    for (const result of replies) assert.equal(result.length, 1);
    assert.equal(handles.size, 0);
    assert.deepEqual(files.get(picked)?.bytes, bytes);
    assert.deepEqual(files.get(backup)?.bytes, bytes);
    for (const name of removed) assert.equal(name, temp);
  });
  return { bridge, state, files, prompts, opens, removed, synced, call, put };
}

test('private paths and backup import return a disposable copy, never the picked URI', async (t) => {
  const { call, files, prompts, opens, synced } = setup(t);
  assert.equal(await call('support', null, 'paths'), ctx.filesDir);
  assert.equal(await call('temporary', null, 'paths'), ctx.cacheDir);
  assert.equal(await call('unknown', null, 'paths'), 'unsupported');
  assert.equal(await call('unknown'), 'unsupported');
  assert.equal(await call('open'), temp);
  assert.deepEqual(prompts, [[ctx, 'select', { maxSelectNumber: 1, fileSuffixFilters: ['.labnote'] }]]);
  assert.deepEqual(opens, [
    [picked, modes.READ_ONLY],
    [temp, modes.WRITE_ONLY | modes.CREATE | modes.NOFOLLOW],
  ]);
  assert.deepEqual(synced, [temp]);
  assert.deepEqual(files.get(temp).bytes, bytes);
  files.delete(temp); // Dart cleans up after checking or restoring this copy.
});

test('backup, CSV and HTML export keep UTF-8 file names and original bytes', async (t) => {
  const { call, put, files, prompts, opens, synced } = setup(t);
  for (const path of [backup, report + '.csv', report + '.html']) {
    put(target, '');
    const original = Buffer.from(files.get(path).bytes);
    const name = path.split('/').at(-1);
    assert.equal(await call(path === backup ? 'save' : 'saveReport', path), name);
    assert.deepEqual(prompts.pop(), [ctx, 'save', { newFileNames: [name] }]);
    assert.deepEqual(opens.splice(0), [
      [path, modes.READ_ONLY | modes.NOFOLLOW],
      [target, modes.WRITE_ONLY],
    ]);
    assert.deepEqual(synced.pop(), target);
    assert.deepEqual(files.get(path).bytes, original);
    assert.deepEqual(files.get(target).bytes, original);
  }
});

test('picker cancellation, errors, invalid URI and multiple results do not write files', async (t) => {
  const { call, state, files, removed } = setup(t);
  for (const [uris, result] of [[[], null], [['https://invalid'], 'file'], [[picked, target], 'file']]) {
    state.selection = state.destination = uris;
    assert.equal(await call('open'), result);
    assert.equal(await call('save', backup), result);
    assert.equal(await call('saveReport', report + '.html'), result);
  }
  state.fail = 'select';
  assert.equal(await call('open'), 'file');
  state.fail = 'save';
  assert.equal(await call('save', backup), 'file');
  assert.equal(files.get(target).size, 0);
  assert.equal(files.has(temp), false);
  assert.deepEqual(removed, []);
});

test('reject invalid export paths and symbolic links before prompting', async (t) => {
  const { call, put, prompts, opens } = setup(t);
  put(backup + '.txt', bytes);
  put(report + '.exe', bytes);
  put(report + '.csv', '', 'link');
  put(ctx.cacheDir + '/labnote-export-L', '', 'link');
  put(backup.replace('-X/', '-L/'), bytes);
  for (const bad of [
    null, 123, picked, '/app/files/report.labnote', backup + '.txt',
    backup.replace('/实验', '/../实验'), backup.replace('/实验', '/a\\实验'),
    backup.replace('-X/', '-L/'), backup.replace('-X/', '-/'),
  ]) assert.equal(await call('save', bad), 'file');
  assert.equal(await call('saveReport', report + '.csv'), 'file');
  assert.equal(await call('saveReport', report + '.exe'), 'file');
  assert.equal(await call('saveReport', backup), 'file');
  assert.deepEqual(prompts, []);
  assert.deepEqual(opens, [[report + '.csv', modes.READ_ONLY | modes.NOFOLLOW]]);
});

test('unavailable or empty selections leave no import file', async (t) => {
  const { call, state, files, put, removed } = setup(t);
  const empty = 'file://docs/empty';
  put(empty, '');
  for (const uri of [empty, 'file://docs/revoked']) {
    state.selection = [uri];
    assert.equal(await call('open'), 'file');
    assert.equal(files.has(temp), false);
  }
  assert.deepEqual(removed, []);
});

test('copy, size, sync and close errors never report success or leak private imports', async (t) => {
  const { call, state, files, put } = setup(t);
  for (const failure of ['copy', 'short', 'sync', 'close:' + temp, 'close:' + picked]) {
    state.fail = failure;
    assert.equal(await call('open'), 'file', failure);
    assert.equal(files.has(temp), false);
  }
  for (const failure of ['copy', 'short', 'sync', 'close:' + target, 'close:' + backup]) {
    put(target, '');
    state.fail = failure;
    assert.equal(await call('save', backup), 'file', failure);
  }
  state.fail = null;
  put(target, 'Earlier export');
  assert.equal(await call('save', backup), 'file');
  assert.equal(files.get(target).bytes.toString(), 'Earlier export');
});

test('reject concurrent requests and release both channels while awaiting selection', async (t) => {
  const { state, bridge, call, opens } = setup(t);
  const pending = Promise.withResolvers();
  state.selection = pending.promise;
  const first = call('open');
  assert.equal(await call('save', backup), 'busy');
  bridge.dispose();
  assert.equal(await first, null);
  pending.resolve([picked]);
  await tick();
  assert.deepEqual(opens, []);
});

test('dispose during import discards only the new private copy', async (t) => {
  const { state, bridge, call, files, removed } = setup(t);
  const pending = Promise.withResolvers();
  state.delayCopy = pending.promise;
  const first = call('open');
  await tick();
  assert(files.has(temp));
  bridge.dispose();
  assert.equal(await first, null);
  pending.resolve();
  await tick();
  assert.equal(files.has(temp), false);
  assert.deepEqual(removed, [temp]);
});

test('dispose while saving releases the source without writing the late selection', async (t) => {
  const { state, bridge, call, files, opens, prompts } = setup(t);
  const pending = Promise.withResolvers();
  state.destination = pending.promise;
  const saving = call('save', backup);
  await tick();
  assert.equal(prompts.length, 1);
  bridge.dispose();
  assert.equal(await saving, null);
  pending.resolve([target]);
  await tick();
  assert.deepEqual(opens, [[backup, modes.READ_ONLY | modes.NOFOLLOW]]);
  assert.equal(files.get(target).size, 0);
});

test('a cache-file collision must preserve the existing backup', async (t) => {
  const { state, files, put, call, removed } = setup(t);
  put(temp, 'Existing cache entry');
  assert.equal(await call('open'), 'file');
  assert.equal(files.get(temp)?.bytes.toString(), 'Existing cache entry');
  files.delete(temp);
  // Another owner creates the destination after the initial access check.
  state.beforeOpen = (name) => {
    if (name === temp) put(temp, 'Other operation');
  };
  assert.equal(await call('open'), 'file');
  assert.equal(files.get(temp)?.bytes.toString(), 'Other operation');
  assert.deepEqual(removed, []);
});

test('replacement during copy is never passed to Dart or removed on failure', async (t) => {
  const { state, files, put, call, removed } = setup(t);
  for (const failure of [null, 'sync']) {
    const copy = Promise.withResolvers();
    state.delayCopy = copy.promise;
    state.fail = failure;
    const opening = call('open');
    await tick();
    assert(files.has(temp));
    put(temp, 'Replacement');
    copy.resolve();
    assert.equal(await opening, 'file');
    assert.equal(files.get(temp)?.bytes.toString(), 'Replacement');
    files.delete(temp);
  }
  assert.deepEqual(removed, []);
});
