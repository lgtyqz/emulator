'use strict';

const runtime = 'https://cdn.emulatorjs.org/4.2.3/data/';
const bridge = window.webkit?.messageHandlers?.player;
let emulator;
let resumeOnForeground = false;

function tellApp(type, detail = '') {
  bridge?.postMessage({ type, detail });
}

function loadAsset(element, setSource, url) {
  return new Promise((resolve, reject) => {
    element.crossOrigin = 'anonymous';
    element.onload = resolve;
    element.onerror = () => reject(new Error('Couldn’t load EmulatorJS. Check your internet connection and try again.'));
    setSource(url);
    document.head.appendChild(element);
  });
}

function extractArchive(format, data, updateProgress, onFile) {
  return new Promise((resolve, reject) => {
    const worker = new Worker('archive-worker.js?format=' + format);
    const files = Object.create(null);
    let timeout;

    function finish(error) {
      clearTimeout(timeout);
      worker.terminate();
      if (error) reject(new Error('Couldn’t decompress the archive. ' + error));
      else resolve(files);
    }

    function waitForProgress() {
      clearTimeout(timeout);
      timeout = setTimeout(() => finish('The extractor stopped responding.'), 60000);
    }

    worker.onerror = (event) => finish(event.message || 'The extractor failed to start.');
    worker.onmessageerror = () => finish('The extractor returned unreadable data.');
    worker.onmessage = ({ data: message }) => {
      waitForProgress();
      try {
        if (message.error) {
          finish(message.error);
        } else if (message.t === 1) {
          finish();
        } else if (message.t === 2) {
          onFile?.(message.file, message.data);
          files[message.file] = onFile ? true : message.data;
        } else if (message.t === 4 && message.total > 0) {
          updateProgress(' ' + Math.floor(message.current / message.total * 100) + '%', true);
        }
      } catch (error) {
        finish(error.message);
      }
    };
    waitForProgress();
    worker.postMessage(data);
  });
}

async function flushSaves() {
  if (!emulator?.started) return;
  const manager = emulator.gameManager;
  manager.saveSaveFiles();
  await new Promise((resolve, reject) => {
    manager.FS.syncfs(false, (error) => error ? reject(error) : resolve());
  });
}

window.romRoomFlush = async () => {
  let timeout;
  try {
    return await Promise.race([
      flushSaves().then(() => true),
      new Promise((resolve) => { timeout = setTimeout(() => resolve(false), 2000); })
    ]);
  } catch {
    return false;
  } finally {
    clearTimeout(timeout);
  }
};

window.romRoomSetBackground = (inBackground) => {
  if (!emulator?.started) return;
  if (inBackground) {
    resumeOnForeground = !emulator.paused;
    emulator.pause();
    void window.romRoomFlush();
  } else if (resumeOnForeground) {
    resumeOnForeground = false;
    emulator.play();
  }
};

function bindDSStylus(canvas, getRotation) {
  let activeTouch;
  let lastPoint;

  function sendMouse(type, touch, buttons) {
    const point = { clientX: touch.clientX, clientY: touch.clientY };
    canvas.dispatchEvent(new MouseEvent(type, {
      ...point, cancelable: true, button: 0, buttons,
      movementX: lastPoint ? point.clientX - lastPoint.clientX : 0,
      movementY: lastPoint ? point.clientY - lastPoint.clientY : 0
    }));
    lastPoint = point;
  }

  function handleTouch(event) {
    event.preventDefault();
    event.stopImmediatePropagation();
    if (event.type === 'touchstart') {
      if (activeTouch !== undefined) return;
      const touch = event.changedTouches[0];
      if (!touch) return;
      activeTouch = touch.identifier;
      sendMouse('mousedown', touch, 1);
      return;
    }

    const touch = Array.from(event.changedTouches).find(({ identifier }) => identifier === activeTouch);
    if (!touch) return;
    if (event.type === 'touchmove') {
      sendMouse('mousemove', touch, 1);
    } else {
      sendMouse('mouseup', touch, 0);
      activeTouch = undefined;
      lastPoint = undefined;
    }
  }

  // RetroArch's web pointer reads mouse coordinates. Forward an entire touch
  // gesture so iOS doesn't reduce a tap, hold, or flick to a compatibility click.
  for (const type of ['touchstart', 'touchmove', 'touchend', 'touchcancel']) {
    canvas.addEventListener(type, handleTouch, { capture: true, passive: false });
  }
  for (const type of ['mousedown', 'mousemove', 'mouseup']) {
    canvas.addEventListener(type, (event) => {
      const rotation = getRotation();
      if (rotation === 0) return;
      const rect = canvas.getBoundingClientRect();
      if (!rect.width || !rect.height) return;
      const x = (event.clientX - rect.left) / rect.width;
      const y = (event.clientY - rect.top) / rect.height;
      // Undo the canvas transform before Emscripten calculates its target coordinates.
      const [logicalX, logicalY] = rotation === 1 ? [y, 1 - x]
        : rotation === 2 ? [1 - x, 1 - y] : [1 - y, x];
      Object.defineProperties(event, {
        clientX: { value: rect.left + logicalX * canvas.clientWidth },
        clientY: { value: rect.top + logicalY * canvas.clientHeight }
      });
    }, { capture: true });
  }
  canvas.addEventListener('contextmenu', (event) => {
    event.preventDefault();
    event.stopPropagation();
  });
}

window.addEventListener('unhandledrejection', (event) => {
  if (!emulator?.started) tellApp('error', event.reason?.message || 'The game stopped while loading.');
});

async function start() {
  const response = await fetch('session.json');
  if (!response.ok) throw new Error('This game session has expired.');
  const config = await response.json();
  const threads = config.threads === 'true';
  const isDS = config.system === 'nds';
  if (threads && (!window.crossOriginIsolated || typeof SharedArrayBuffer !== 'function')) {
    throw new Error('This console requires threaded WebAssembly, which is unavailable in this version of WebKit.');
  }

  const script = document.createElement('script');
  const stylesheet = document.createElement('link');
  stylesheet.rel = 'stylesheet';
  await Promise.all([
    loadAsset(script, (url) => { script.src = url; }, runtime + 'emulator.min.js'),
    loadAsset(stylesheet, (url) => { stylesheet.href = url; }, runtime + 'emulator.min.css')
  ]);

  // EmulatorJS 4.2.3 exposes these classes. Keep the overrides tied to this release.
  const decompressFile = window.EJS_COMPRESSION.prototype.decompressFile;
  window.EJS_COMPRESSION.prototype.decompressFile = function (format, data, updateProgress, onFile) {
    if (format === '7z' || format === 'zip') return extractArchive(format, data, updateProgress, onFile);
    return decompressFile.call(this, format, data, updateProgress, onFile);
  };

  const readGamepads = window.GamepadHandler.prototype.getGamepads;
  window.GamepadHandler.prototype.getGamepads = function () {
    const first = Array.from(readGamepads.call(this)).find(Boolean);
    return first ? [{ index: 0, id: first.id, axes: first.axes, buttons: first.buttons }] : [];
  };

  const simulateInput = window.EJS_GameManager.prototype.simulateInput;
  window.EJS_GameManager.prototype.simulateInput = function (player, ...input) {
    if (player === 0) return simulateInput.call(this, player, ...input);
  };

  // Keep separate in-game save databases even when two archives contain identically named ROMs.
  const mountFilesystems = window.EJS_GameManager.prototype.mountFileSystems;
  window.EJS_GameManager.prototype.mountFileSystems = function () {
    const idbfs = this.FS.filesystems.IDBFS;
    const getDB = idbfs.getDB;
    idbfs.getDB = function (name, callback) {
      return getDB.call(this, name + '/' + config.gameID + '/' + config.system, callback);
    };
    return mountFilesystems.call(this);
  };

  let dsRotation = 0;

  if (isDS) {
    const game = document.querySelector('#game');
    game.classList.add('rom-room-ds');
    window.romRoomSetDSRotation = (rotation) => {
      if (!Number.isInteger(rotation) || rotation < 0 || rotation > 3) return;
      dsRotation = rotation;
      game.dataset.dsRotation = rotation;
    };
    window.romRoomDSButton = (input, pressed) => {
      if (emulator?.started && Number.isInteger(input) && input >= 0 && input <= 11) {
        emulator.gameManager.simulateInput(0, input, pressed ? 1 : 0);
      }
    };
  }

  class SoloEmulator extends window.EmulatorJS {
    bindListeners() {
      // The touch menu is created during construction, before the start button is tapped.
      this.touch = true;
      super.bindListeners();
    }

    addEventListener(element, type, callback) {
      // The 4.2.3 toolbar registers these on the player for click and hover activation.
      // Keep the hamburger's own listeners and let the DS canvas receive stylus events.
      if (isDS && element === this.elements?.parent && (type === 'mousemove' || type === 'click')) return [];
      return super.addEventListener(element, type, callback);
    }

    startGameError(message) {
      tellApp('error', message);
      super.startGameError(message);
    }
  }

  emulator = new SoloEmulator('#game', {
    dataPath: runtime,
    system: config.system,
    gameUrl: new URL(config.rom, location.href).href,
    biosUrl: config.bios ? new URL(config.bios, location.href).href : '',
    gameName: config.gameID + '-' + config.system,
    threads,
    color: '#ff794c',
    backgroundColor: '#08090c',
    alignStartButton: 'center',
    cacheLimit: 0,
    buttonOpts: {
      netplay: false, exitEmulation: false, saveSavFiles: false, loadSavFiles: false,
      ...(isDS ? { fullscreen: false } : {})
    },
    defaultOptions: {
      'save-state-location': 'browser',
      'save-save-interval': '30',
      'virtual-gamepad': isDS ? 'disabled' : 'enabled',
      ...(isDS ? { melonds_touch_mode: 'Touch', desmume_pointer_type: 'touch' } : {})
    },
    hideSettings: [
      'save-state-location',
      ...(isDS ? [
        'videoRotation', 'virtual-gamepad', 'menubarBehavior', 'menu-bar-button',
        'melonds_screen_layout', 'desmume_screens_layout'
      ] : [])
    ]
  });
  if (isDS) bindDSStylus(emulator.canvas, () => dsRotation);
  emulator.on('ready', () => tellApp('ready'));
  emulator.on('start', () => {
    if (isDS) {
      emulator.gameManager.setVideoRotation(0);
      emulator.menu.close();
      emulator.elements.menuToggle.style.opacity = '';
      if (emulator.getCore() === 'melonds') {
        emulator.gameManager.setVariable('melonds_screen_layout', 'Top/Bottom');
        emulator.changeSettingOption('melonds_touch_mode', 'Touch');
      } else {
        emulator.gameManager.setVariable('desmume_screens_layout', 'top/bottom');
        emulator.changeSettingOption('desmume_pointer_type', 'touch');
      }
    }
    tellApp('started');
  });
}

start().catch((error) => tellApp('error', error.message));
