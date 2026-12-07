'use strict';

// Run real WebGL regression checks without a ROM or network access.
const path = require('node:path');
const fs = require('node:fs');
const os = require('node:os');

if (!process.versions.electron) {
  const { spawn } = require('node:child_process');
  const environment = { ...process.env };
  delete environment.ELECTRON_RUN_AS_NODE;
  const child = spawn(require('electron'), [__filename], { env: environment, stdio: 'inherit' });
  child.on('error', (error) => { console.error(error); process.exitCode = 1; });
  child.on('exit', (code) => { process.exitCode = code ?? 1; });
} else {
  const { app, BrowserWindow } = require('electron');
  app.setPath('userData', fs.mkdtempSync(path.join(os.tmpdir(), 'rom-room-webgl-check-')));
  const deadline = setTimeout(() => { console.error('WebGL checks timed out'); app.exit(1); }, 30000);
  app.whenReady().then(async () => {
    const win = new BrowserWindow({ show: false, webPreferences: { sandbox: true, contextIsolation: true, nodeIntegration: false, backgroundThrottling: false } });
    await win.loadURL('data:text/html,<title>ROM Room WebGL checks</title>');
    const source = fs.readFileSync(path.join(__dirname, '../src/player-webgl.js'), 'utf8');
    console.log('Checking the original failure first; one framebuffer feedback error is expected.');
    const result = await win.webContents.executeJavaScript(source + '\nJSON.stringify({framebuffer: (' + framebufferCheck.toString() + ')()});');
    console.log('WebGL regression checks passed:', result);
    clearTimeout(deadline);
    win.destroy();
    app.exit(0);
  }).catch((error) => { console.error(error); clearTimeout(deadline); app.exit(1); });
}

function framebufferCheck() {
  const gl = new OffscreenCanvas(2, 2).getContext('webgl2');
  const unprotectedDraw = gl.drawArrays.bind(gl);
  const stats = RomRoomWebGL.protectFramebufferReads(gl);
  const program = gl.createProgram();
  for (const [type, source] of [
    [gl.VERTEX_SHADER, '#version 300 es\nvoid main(){vec2 p=vec2((gl_VertexID<<1)&2,gl_VertexID&2);gl_Position=vec4(p*2.0-1.0,0.0,1.0);}'],
    [gl.FRAGMENT_SHADER, '#version 300 es\nprecision highp float;uniform sampler2D tex_color;out vec4 color;void main(){color=texelFetch(tex_color,ivec2(gl_FragCoord.xy),0)*0.5;}']
  ]) {
    const shader = gl.createShader(type);
    gl.shaderSource(shader, source); gl.compileShader(shader);
    if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(shader));
    gl.attachShader(program, shader);
  }
  gl.linkProgram(program); gl.useProgram(program);
  const texture = gl.createTexture();
  gl.activeTexture(gl.TEXTURE0); gl.bindTexture(gl.TEXTURE_2D, texture);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
  gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 2, 2, 0, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array(Array(4).fill([128,64,32,255]).flat()));
  const framebuffer = gl.createFramebuffer();
  gl.bindFramebuffer(gl.FRAMEBUFFER, framebuffer);
  gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, texture, 0);
  gl.viewport(0, 0, 2, 2);
  const setupError = gl.getError();
  unprotectedDraw(gl.TRIANGLES, 0, 3);
  const beforeError = gl.getError();
  gl.drawArrays(gl.TRIANGLES, 0, 3);
  const afterError = gl.getError();
  const pixels = new Uint8Array(4);
  gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, pixels);
  const result = { setupError, beforeError, afterError, pixels: Array.from(pixels), copiedDraws: stats.copiedDraws };
  if (setupError !== 0 || beforeError !== gl.INVALID_OPERATION || afterError !== 0 || pixels[0] !== 64 || pixels[1] !== 32 || pixels[2] !== 16) throw new Error(JSON.stringify(result));
  gl.deleteFramebuffer(framebuffer); gl.deleteTexture(texture); gl.deleteProgram(program);
  return result;
}
