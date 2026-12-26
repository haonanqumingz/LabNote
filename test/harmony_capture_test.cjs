// Host-only contract check. Run from the repository root with Node.js 24.
const { readFileSync } = require('node:fs');
const { stripTypeScriptTypes } = require('node:module');
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const source = readFileSync(
  'ohos/entry/src/main/ets/entryability/LabNoteCapture.ets',
  'utf8',
);
const compiled = stripTypeScriptTypes(
  source.replace(/^import .*$/gm, '').replace('export class', 'class'),
);
const parent = '/sandbox/cache',
  dirs = new Set(),
  files = new Map(),
  descriptors = new Map(),
  channels = [];
const album = 'file://media/Photo/',
  albumFiles = new Map();
const jpg = Buffer.from('ffd8ffe0123456789abcdef0ffd9', 'hex'),
  png = Buffer.from('89504e470d0a1a0a000000000000000000', 'hex');
let selections = [],
  cameraAction,
  scanAction,
  supported = true,
  seq = 0,
  partial = false,
  calls = 0;
let uuid = randomUUID(),
  delayCopy = null;
const cachePattern = /^\/sandbox\/cache\/labnote-capture-[0-9a-f-]{36}$/;
function put(uri, bytes) {
  albumFiles.set(uri, bytes);
  files.set(uri, bytes);
}
put(album + '1', jpg);
put(album + '2.jpg', png);
const fileIo = {
  OpenMode: {
    READ_ONLY: 0,
    WRITE_ONLY: 1,
    READ_WRITE: 2,
    CREATE: 4,
    NOFOLLOW: 8,
  },
  async mkdir(p) {
    assert.match(p, cachePattern);
    if (dirs.has(p)) throw Error('collision');
    dirs.add(p);
  },
  async rmdir(p) {
    assert.match(p, cachePattern);
    assert(dirs.delete(p));
    for (const path of files.keys())
      if (path.startsWith(p + '/')) files.delete(path);
  },
  async open(p, m) {
    if (p.startsWith(album)) {
      assert.equal(m, 0);
    } else {
      assert(dirs.has(p.slice(0, p.lastIndexOf('/'))));
      assert(m & 8);
    }
    if (m & 4) {
      assert(!files.has(p));
      files.set(p, Buffer.alloc(0));
    }
    if (!files.has(p)) throw Error('absent');
    const fd = ++seq;
    descriptors.set(fd, p);
    return { fd };
  },
  async stat(fd) {
    return { size: files.get(descriptors.get(fd)).length };
  },
  async close(handle) {
    assert(descriptors.delete(handle.fd));
  },
  async rename(p, newpath) {
    assert(dirs.has(p.slice(0, p.lastIndexOf('/'))));
    assert(files.has(p));
    assert(!files.has(newpath));
    files.set(newpath, files.get(p));
    files.delete(p);
  },
  async read(fd, b) {
    const data = files.get(descriptors.get(fd));
    return data.copy(Buffer.from(b));
  },
  async copyFile(a, b) {
    if (delayCopy) await delayCopy;
    const bytes = files.get(descriptors.get(a));
    files.set(
      descriptors.get(b),
      partial ? bytes.subarray(1) : Buffer.from(bytes),
    );
  },
};
const ctx = { cacheDir: parent },
  engine = {
    getDartExecutor() {
      return {
        getBinaryMessenger() {
          return {};
        },
      };
    },
  };
class MethodChannel {
  constructor(m, n) {
    assert.equal(n, 'org.labnote/capture');
    channels.push(this);
  }
  setMethodCallHandler(h) {
    this.handler = h;
  }
}
const platform = {
  fileIo,
  MethodChannel,
  util: { generateRandomUUID: () => uuid },
  camera: { CameraPosition: { CAMERA_POSITION_BACK: 2 } },
  cameraPicker: {
    PickerMediaType: { PHOTO: 1 },
    pick: async (c, t, p) => {
      assert.equal(c, ctx);
      assert.deepEqual(t, [1]);
      assert.equal(p.cameraPosition, 2);
      assert(files.has(p.saveUri));
      return cameraAction(p.saveUri);
    },
  },
  fileUri: { getUriFromPath: (p) => p },
  photoAccessHelper: {
    PhotoViewMIMETypes: { IMAGE_TYPE: 1 },
    PhotoSelectOptions: class {},
    PhotoViewPicker: class {
      async select(o) {
        assert.equal(o.MIMEType, 1);
        return { photoUris: selections };
      }
    },
  },
  scanCore: {
    ScanType: { QR_CODE: 11 },
    isDefaultScanSupported: () => supported,
  },
  scanBarcode: {
    startScanForResult: async (c, o) => {
      assert.equal(c, ctx);
      assert.deepEqual(o, {
        scanTypes: [11],
        enableMultiMode: false,
        enableAlbum: false,
      });
      return scanAction();
    },
  },
};
const Capture = Function(
  ...Object.keys(platform),
  compiled + '\nreturn LabNoteCapture;',
)(...Object.values(platform));
let bridge = new Capture(engine, ctx);
const results = [];
function call(method) {
  calls++;
  const reply = [];
  results.push(reply);
  return new Promise((resolve, reject) => {
    const send = (x) => {
      reply.push(x);
      resolve(x);
    };
    bridge.onMethodCall(
      { method },
      {
        success: send,
        notImplemented: () => send('absent'),
        error: (code, message) => {
          assert(!message.includes('sensitive'));
          send(code);
        },
      },
    );
  });
}
function clean() {
  assert.equal(descriptors.size, 0);
  assert.equal(dirs.size, 0);
  assert.equal(files.size, albumFiles.size);
  for (const [uri, original] of albumFiles) {
    assert.deepEqual(files.get(uri), original);
  }
}
async function photos(bytes) {
  const names = await call('gallery');
  assert(Array.isArray(names));
  assert.equal(names.length, bytes.length);
  assert.equal(dirs.size, 1);
  names.forEach((n, i) => {
    assert.equal(
      n,
      parent + '/labnote-capture-' + uuid + '/' + i + '.' + bytes[i][0],
    );
    assert.deepEqual(files.get(n), bytes[i][1]);
  });
  await fileIo.rmdir([...dirs][0]);
  clean();
}
async function drain() {
  await new Promise((r) => setImmediate(r));
}
async function run() {
  assert.equal(channels[0].handler, bridge);
  assert.equal(await call('arbitrary'), 'absent');
  scanAction = () => ({ originalValue: 'raw qr' });
  assert.equal(await call('scan'), 'raw qr');
  scanAction = () => {
    throw { code: 1000500002 };
  };
  assert.equal(await call('scan'), null);
  scanAction = () => {
    throw { code: 201 };
  };
  assert.equal(await call('scan'), 'scan');
  supported = false;
  assert.equal(await call('scan'), 'scan');
  supported = true;
  assert.deepEqual(await call('gallery'), []);
  clean();
  selections = [album + '1', album + '2.jpg', album + '1'];
  await photos([
    ['jpg', jpg],
    ['png', png],
    ['jpg', jpg],
  ]);
  for (const [ext, header] of [
    ['gif', 'GIF89a'],
    ['webp', 'RIFF1234WEBP'],
    ['bmp', 'BM'],
    ['heif', '1234ftypmif1'],
    ['heic', '1234ftypheic'],
  ]) {
    const b = Buffer.from(header + 'original bytes');
    put(album + ext, b);
    selections = [album + ext];
    await photos([[ext, b]]);
  }
  for (const selection of [
    ['http://untrusted'],
    [album + '1', album + 'absent'],
    [album + 'unknown'],
    [album + 'empty'],
    [album + 'short'],
  ]) {
    put(album + 'unknown', Buffer.alloc(32));
    put(album + 'empty', Buffer.alloc(0));
    put(album + 'short', png.subarray(0, 5));
    selections = selection;
    assert.equal(await call('gallery'), 'photo');
    clean();
  }
  partial = true;
  selections = [album + '1'];
  assert.equal(await call('gallery'), 'photo');
  partial = false;
  clean();
  const collision = parent + '/labnote-capture-' + uuid;
  dirs.add(collision);
  assert.equal(await call('gallery'), 'photo');
  assert(dirs.delete(collision));
  clean();
  cameraAction = () => ({ resultCode: -1, resultUri: '' });
  assert.deepEqual(await call('camera'), []);
  clean();
  cameraAction = () => {
    throw Error('camera unavailable');
  };
  assert.equal(await call('camera'), 'photo');
  clean();
  cameraAction = (p) => ({ resultCode: 0, resultUri: p });
  assert.equal(await call('camera'), 'photo');
  clean();
  cameraAction = (p) => {
    files.set(p, png);
    return { resultCode: 0, resultUri: p };
  };
  const paths = await call('camera');
  assert(paths[0].endsWith('/0.png'));
  assert.deepEqual(files.get(paths[0]), png);
  await fileIo.rmdir([...dirs][0]);
  clean();
  let unblock;
  cameraAction = () => new Promise((r) => (unblock = r));
  const first = call('camera');
  await drain();
  assert.equal(await call('scan'), 'busy');
  bridge.dispose();
  assert.deepEqual(await first, []);
  unblock({ resultCode: -1, resultUri: '' });
  await drain();
  clean();
  assert.equal(await call('gallery'), 'busy');
  bridge = new Capture(engine, ctx);
  scanAction = () => new Promise((r) => (unblock = r));
  const scan = call('scan');
  await drain();
  bridge.dispose();
  assert.equal(await scan, null);
  unblock({ originalValue: 'sensitive' });
  await drain();
  clean();
  bridge = new Capture(engine, ctx);
  delayCopy = new Promise((r) => (unblock = r));
  const gallery = call('gallery');
  await drain();
  bridge.dispose();
  assert.deepEqual(await gallery, []);
  unblock();
  await drain();
  clean();
  for (const callback of results) assert.equal(callback.length, 1);
  assert(channels.every((c) => c.handler === null));
  console.log(
    'Verified',
    calls,
    'channel calls, no dangling replies or descriptors, album originals unchanged',
  );
}
const timeout = setTimeout(() => {
  console.error('unresolved result');
  process.exitCode = 1;
}, 7000);
run()
  .then(() => clearTimeout(timeout))
  .catch((e) => {
    clearTimeout(timeout);
    console.error(e);
    process.exitCode = 1;
  });
