// Host-only contract check. Run from the repository root with Node.js 24.
const { stripTypeScriptTypes } = require('node:module');
const { readFileSync } = require('node:fs');
const assert = require('node:assert/strict');
const path = 'ohos/entry/src/main/ets/entryability/LabNoteAudio.ets';
const code = stripTypeScriptTypes(
  readFileSync(path, 'utf8')
    .replaceAll(/^import .+$/gm, '')
    .replace('export class LabNoteAudio', 'class LabNoteAudio'),
);
const events = [];
let handler,
  calls = 0,
  returns = 0,
  granted = true,
  fail = null,
  next = 0,
  recorder,
  player,
  created = 0,
  released = 0;
const foreground = () => handler.onForeground();
const tick = () => new Promise((resolve) => setImmediate(resolve));
const root = '/files/notebook-v6';
const stage = (n) => root + '/recording-' + n + '.m4a';
const sample = root + '/media/' + 'f'.repeat(64) + '.wav';
const formal = sample.replace('.wav', '.m4a');
const locations = new Map(),
  descriptors = new Map();
function store(name, size, kind = 'file') {
  const entry = {
    name,
    ino: ++next,
    size,
    isFile: () => kind === 'file',
    isSymbolicLink: () => kind === 'link',
    isDirectory: () => kind === 'dir',
  };
  locations.set(name, entry);
  return entry;
}
store(root, 0, 'dir');
store(root + '/media', 0, 'dir');
store(sample, 512);
store(formal, 608);
function get(key, map) {
  if (!map.has(key)) throw new Error('Not found ' + key);
  return map.get(key);
}
class MethodChannel {
  constructor(m, name) {
    assert.equal(name, 'org.labnote/audio');
  }
  setMethodCallHandler(h) {
    handler = h;
  }
  invokeMethod(name, arg) {
    events.push([name, arg]);
  }
}
const abilityAccessCtrl = {
  createAtManager: () => ({
    requestPermissionsFromUser: async (ctx, ps) => {
      assert.deepEqual(ps, ['ohos.permission.MICROPHONE']);
      return { authResults: [granted ? 0 : -1] };
    },
  }),
  GrantStatus: { PERMISSION_GRANTED: 0 },
};
const fileIo = {
  OpenMode: { READ_WRITE: 2, CREATE: 64, READ_ONLY: 0, NOFOLLOW: 131072 },
  async access(name) {
    return locations.has(name);
  },
  async lstat(name) {
    return get(name, locations);
  },
  async stat(fd) {
    return get(fd, descriptors);
  },
  async open(name, mode) {
    assert.ok((mode & 131072) !== 0);
    if ((mode & 64) !== 0 && !locations.has(name)) store(name, 0);
    const e = get(name, locations);
    if (e.isSymbolicLink()) throw new Error('link');
    const file = { fd: ++next };
    descriptors.set(file.fd, e);
    return file;
  },
  async fsync(fd) {
    get(fd, descriptors);
    if (fail === 'sync') throw new Error('sync');
  },
  async close(file) {
    assert.ok(descriptors.delete(file.fd), 'close exactly once');
    if (fail === 'close') throw new Error('close');
  },
  async unlink(name) {
    assert.ok(name.startsWith(root + '/recording-'));
    assert.ok(locations.delete(name));
  },
};
class Native {
  constructor() {
    created++;
    this.handlers = {};
    this.state = 'idle';
  }
  on(name, cb) {
    this.handlers[name] = cb;
  }
  event(name, arg) {
    if (this.handlers[name]) this.handlers[name](arg);
  }
  change(s, reason = 1) {
    this.state = s;
    this.handlers.stateChange(s, reason);
  }
  async release() {
    assert.notEqual(this.state, 'released');
    this.change('released');
    released++;
    if (fail === 'release') throw new Error('release');
  }
}
class Mic extends Native {
  async prepare(c) {
    assert.equal(c.profile.fileFormat, 'm4a');
    assert.equal(c.profile.audioSampleRate, 48000);
    assert.equal(c.profile.audioChannels, 1);
    assert.equal(c.profile.audioCodec, 'aac');
    assert.equal(c.audioSourceType, 'mic');
    this.file = get(Number(c.url.slice(5)), descriptors);
    if (fail === 'prepare') throw new Error('prepare');
    this.change('prepared');
  }
  async start() {
    assert.equal(this.state, 'prepared');
    this.file.size = 100;
    if (fail === 'start') throw new Error('start');
    this.change('started');
  }
  async stop() {
    assert.ok(this.state === 'paused' || this.state === 'started');
    if (fail === 'stop') throw new Error('stop');
    this.file.size = 208;
    this.change('stopped');
  }
}
class Speaker extends Native {
  set url(u) {
    this.file = get(Number(u.slice(5)), descriptors);
    if (fail === 'url') throw new Error('url');
    if (fail === 'hang') return;
    setImmediate(() => this.change('initialized'));
  }
  async prepare() {
    assert.equal(this.state, 'initialized');
    if (fail === 'prepare') throw new Error('prepare');
    setImmediate(() => this.change('prepared'));
  }
  async play() {
    assert.ok(this.state === 'prepared' || this.state === 'paused');
    if (fail === 'play') throw new Error('play');
    this.change('playing');
  }
  async pause() {
    assert.equal(this.state, 'playing');
    this.change('paused');
  }
}
const media = {
  AudioSourceType: { AUDIO_SOURCE_TYPE_MIC: 'mic' },
  CodecMimeType: { AUDIO_AAC: 'aac' },
  StateChangeReason: { BACKGROUND: 2 },
  ContainerFormatType: { CFT_MPEG_4A: 'm4a' },
  async createAVRecorder() {
    if (fail === 'create') throw new Error('create');
    return (recorder = new Mic());
  },
  async createAVPlayer() {
    if (fail === 'create') throw new Error('create');
    return (player = new Speaker());
  },
};
const M = new Function(
  'abilityAccessCtrl',
  'media',
  'fileIo',
  'MethodChannel',
  code + '\nreturn LabNoteAudio;',
)(abilityAccessCtrl, media, fileIo, MethodChannel);
const engine = { getDartExecutor: () => ({ getBinaryMessenger: () => ({}) }) };
const bridge = new M(engine, { filesDir: '/files' });
function call(method, args) {
  calls++;
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error('timeout ' + method)), 750);
    function finish(value) {
      returns++;
      clearTimeout(timer);
      resolve(value);
    }
    bridge.onMethodCall(
      { method, args },
      {
        success: finish,
        error: () => finish('error'),
        notImplemented: () => finish('unknown'),
      },
    );
  });
}
const ok = async (m, a) => assert.equal(await call(m, a), null, m);
const bad = async (m, a) => assert.equal(await call(m, a), 'error', m);
async function drained() {
  for (let i = 0; i < 4; i++) {
    await bridge.serial;
    await tick();
  }
  assert.equal(calls, returns);
  assert.equal(descriptors.size, 0, 'descriptor leak');
  assert.equal(created, released, 'media release');
}
async function run() {
  assert.equal(await call('not-implemented'), 'unknown');
  assert.equal(await call('hasPermission'), true);
  granted = false;
  assert.equal(await call('hasPermission'), false);
  granted = true;
  for (const n of [
    '/other',
    '/files/notebook-v60/recording-11.m4a',
    root + '/media/../../recording-33.m4a',
    root + '/labnote.db',
    root + '/recording-12.mp3',
    '',
    null,
    [],
    {},
    0,
  ]) {
    await bad('start', n);
    await bad('play', n);
  }
  await bad('start', sample);
  store(stage(10), 50);
  await bad('start', stage(10));
  assert.equal(locations.get(stage(10)).size, 50);
  store(stage(11), 0, 'link');
  await bad('play', stage(11));
  await bad('start', stage(11));
  store(root + '/media', 0, 'link');
  await bad('play', sample);
  store(root + '/media', 0, 'dir');
  store(root, 0, 'link');
  await bad('start', stage(12));
  store(root, 0, 'dir');
  await drained();
  await ok('start', stage(20));
  await bad('start', stage(21));
  await bad('play', sample);
  assert.equal(await call('stop'), stage(20));
  assert.equal(locations.get(stage(20)).size, 208);
  await ok('cancel');
  assert.ok(locations.has(stage(20)));
  await ok('start', stage(22));
  await ok('cancel');
  assert.ok(!locations.has(stage(22)));
  await ok('start', stage(23));
  await ok('disposeRecorder');
  assert.equal(locations.get(stage(23)).size, 208);
  await ok('start', stage(24));
  store(stage(24), 987);
  await bad('cancel');
  assert.equal(locations.get(stage(24)).size, 987);
  await ok('disposeRecorder');
  await drained();
  await ok('start', stage(25));
  handler.onBackground();
  await drained();
  assert.equal(locations.get(stage(25)).size, 208);
  assert.deepEqual(events.pop(), ['interrupted', null]);
  await bad('play', sample);
  await ok('stop');
  foreground();
  await ok('start', stage(26));
  recorder.change('paused', 2);
  await drained();
  assert.equal(locations.get(stage(26)).size, 208);
  assert.deepEqual(events.pop(), ['interrupted', null]);
  await ok('cancel');
  assert.ok(!locations.has(stage(26)));
  await ok('start', stage(27));
  recorder.event('error', {});
  recorder.change('error');
  await drained();
  assert.equal(locations.get(stage(27)).size, 100);
  assert.deepEqual(events.pop(), ['interrupted', null]);
  assert.deepEqual(events, []);
  await ok('disposeRecorder');
  for (const mode of ['create', 'prepare', 'start']) {
    fail = mode;
    await bad('start', stage(next + 100));
    await drained();
  }
  for (const mode of ['stop', 'release', 'sync', 'close']) {
    fail = mode;
    const n = stage(next + 150);
    await ok('start', n);
    await ok('stop');
    assert.ok(locations.get(n).size > 0);
    await drained();
  }
  for (const mode of ['create', 'url', 'prepare', 'play']) {
    fail = mode;
    await bad('play', sample);
    await drained();
  }
  fail = null;
  await ok('play', sample);
  await ok('pause');
  await ok('resume');
  player.event('timeUpdate', 998);
  assert.deepEqual(events.pop(), ['position', 998]);
  player.change('completed');
  await drained();
  assert.deepEqual(events.pop(), ['completed', null]);
  const stale = player;
  await ok('play', stage(20));
  stale.change('completed');
  stale.event('timeUpdate', 1234);
  await tick();
  assert.deepEqual(events, []);
  player.event('error', {});
  player.change('error');
  await drained();
  assert.equal(events.pop()[0], 'playerError');
  assert.deepEqual(events, []);
  await ok('play', sample);
  handler.onBackground();
  await drained();
  assert.deepEqual(events.pop(), ['completed', null]);
  foreground();
  await ok('play', sample);
  player.change('paused', 2);
  await drained();
  assert.deepEqual(events.pop(), ['completed', null]);
  fail = 'hang';
  const waiting = bad('play', sample);
  await tick();
  await ok('stopPlayer');
  await waiting;
  await drained();
  fail = null;
  fail = 'hang';
  const immediate = bad('play', sample);
  const closed = ok('stopPlayer');
  await Promise.all([immediate, closed]);
  await drained();
  fail = null;
  await ok('play', formal);
  fail = 'close';
  player.change('completed');
  await drained();
  assert.deepEqual(events.pop(), ['completed', null]);
  fail = null;
  fail = 'hang';
  const inBackground = bad('play', sample);
  handler.onBackground();
  foreground();
  await inBackground;
  await drained();
  fail = null;
  const pending = call('start', stage(28));
  const stop = call('stop');
  assert.equal(await pending, null);
  assert.equal(await stop, stage(28));
  await drained();
  await ok('start', stage(30));
  handler.dispose();
  await drained();
  assert.equal(locations.get(stage(30)).size, 208);
  assert.equal(handler, null);
  assert.equal(locations.get(sample).size, 512);
  assert.deepEqual(events, []);
  console.log({
    calls,
    returns,
    created,
    released,
    openFiles: descriptors.size,
  });
}
run().catch((e) => {
  console.error(e);
  process.exitCode = 1;
});
