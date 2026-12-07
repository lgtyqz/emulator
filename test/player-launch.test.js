'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { createRequire } = require('node:module');
const { systems } = require('../src/systems');

const projectRoot = path.resolve(__dirname, '..');
const mainSource = fs.readFileSync(path.join(projectRoot, 'main.js'), 'utf8');
const playerSource = fs.readFileSync(path.join(projectRoot, 'src/player.js'), 'utf8');
const mainRequire = createRequire(path.join(projectRoot, 'main.js'));
const STABLE = 'https://cdn.emulatorjs.org/4.2.3/data/';
const PRERELEASE = 'https://cdn.emulatorjs.org/4.3.0-pre/data/';

async function launch(core, { netplay = false, detectedCore = core } = {}) {
  const handlers = new Map();
  const game = { id: '0123456789abcdef01234567', name: 'Test game.cci', path: '/games/Test game.cci', system: detectedCore };
  const session = netplay ? {
    id: 'netplay-session', game, core, ejsGameId: 123,
    netplayServer: 'https://127.0.0.1:1234', role: 'host', iceServers: []
  } : null;
  // Exercise the real launch IPC handler without starting Electron, opening
  // sockets, or writing the user's library. App startup remains pending.
  const electron = {
    app: {
      requestSingleInstanceLock: () => true,
      on() {},
      whenReady: () => new Promise(() => {}),
      getPath: () => '/unused-test-user-data'
    },
    protocol: { registerSchemesAsPrivileged() {} },
    ipcMain: { handle: (name, handler) => handlers.set(name, handler) }
  };
  const context = vm.createContext({
    __dirname: projectRoot, console, process, testGame: game, testNetplay: session,
    require: (name) => {
      if (name === 'electron') return electron;
      if (name === 'node:fs/promises') return { async mkdir() {}, async writeFile() {} };
      return mainRequire(name);
    }
  });
  vm.runInContext(mainSource, context);
  vm.runInContext(`
    library = [testGame];
    resources.set(testGame.id, testGame.path);
    activeNetplay = testNetplay;
    setupIpc();
  `, context);
  const result = await handlers.get('game:launch')(
    { senderFrame: { url: 'rom-room://bundle/index.html' } },
    game.id, core, null, session?.id
  );
  return vm.runInContext('playerSessions', context).get(result.playerSessionId);
}

async function bootPlayer(config, { isolated = true } = {}) {
  const scripts = [];
  const messages = [];
  const window = {
    location: { search: '?session=abcdefghijklmnopqrstuvwx' },
    crossOriginIsolated: isolated,
    RomRoomWebGL: { install() { window.webglFixInstalled = true; } },
    parent: { postMessage: (message) => messages.push(message) },
    addEventListener() {}
  };
  await vm.runInNewContext(playerSource, {
    window, URL, URLSearchParams,
    fetch: async () => ({ ok: true, json: async () => config }),
    document: {
      createElement: () => ({}),
      body: { appendChild: (script) => scripts.push(script) }
    }
  });
  return { window, scripts, messages };
}

test('solo launches select a complete prerelease runtime for 3DS and stable for other systems', async () => {
  for (const { id } of systems) {
    const config = await launch(id);
    assert.equal(config.dataPath, id === '3ds' ? PRERELEASE : STABLE, id);
    const player = await bootPlayer(config);
    assert.equal(player.scripts[0]?.src, `${config.dataPath}loader.js`, id);
    assert.equal(player.window.EJS_core, id);
    assert.equal(player.window.EJS_threads, id === '3ds' || id === 'psp', id);
    assert.equal(Boolean(player.window.webglFixInstalled), id === '3ds', id);
    assert.equal(player.window.EJS_netplayServer, undefined, id);
    assert.deepEqual(player.messages, [], id);
  }
});

test('NetPlay launches select the matching prerelease runtime for every system', async () => {
  for (const { id } of systems) {
    const config = await launch(id, { netplay: true });
    assert.equal(config.dataPath, PRERELEASE, id);
    const player = await bootPlayer(config);
    assert.equal(player.scripts[0]?.src, `${PRERELEASE}loader.js`, id);
    assert.equal(player.window.EJS_netplayServer, config.netplayServer, id);
    assert.deepEqual(player.messages, [], id);
  }
});

test('runtime selection follows the chosen core when overriding ROM detection', async () => {
  assert.equal((await launch('3ds', { detectedCore: 'nds' })).dataPath, PRERELEASE);
  assert.equal((await launch('nds', { detectedCore: '3ds' })).dataPath, STABLE);
});

test('player rejects a stable runtime for 3DS or NetPlay before downloading it', async () => {
  for (const [core, netplay] of [['3ds', false], ['snes', true]]) {
    const player = await bootPlayer({ ...await launch(core, { netplay }), dataPath: STABLE });
    assert.equal(player.scripts.length, 0);
    assert.equal(player.messages[0]?.type, 'error');
    assert.match(player.messages[0]?.detail, /require the EmulatorJS 4\.3\.0-pre runtime/);
  }
});

test('player rejects unapproved runtimes and missing 3DS thread isolation', async () => {
  const config = await launch('3ds');
  const unapproved = await bootPlayer({ ...config, dataPath: 'https://example.com/data/' });
  assert.equal(unapproved.scripts.length, 0);
  assert.match(unapproved.messages[0]?.detail, /unsupported EmulatorJS runtime/);
  const unisolated = await bootPlayer(config, { isolated: false });
  assert.equal(unisolated.scripts.length, 0);
  assert.match(unisolated.messages[0]?.detail, /Nintendo 3DS emulation requires threaded WebAssembly/);
});
