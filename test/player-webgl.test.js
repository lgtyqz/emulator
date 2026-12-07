'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { protectFramebufferReads } = require('../src/player-webgl');

function setup() {
  let unit = 0, read = null, draw = null, program = null;
  const bindings = new Map();
  const calls = [];
  const gl = {
    TEXTURE0: 33984, TEXTURE_2D: 3553, FRAMEBUFFER: 36160,
    READ_FRAMEBUFFER: 36008, DRAW_FRAMEBUFFER: 36009, COLOR_ATTACHMENT0: 36064,
    READ_BUFFER: 3074, RGBA: 6408, NEAREST: 9728, CLAMP_TO_EDGE: 33071,
    TEXTURE_MIN_FILTER: 10241, TEXTURE_MAG_FILTER: 10240,
    TEXTURE_WRAP_S: 10242, TEXTURE_WRAP_T: 10243,
    activeTexture(value) { unit = value - gl.TEXTURE0; },
    bindTexture(_target, value) { bindings.set(unit, value); },
    bindFramebuffer(target, value) {
      if (target !== gl.READ_FRAMEBUFFER) draw = value;
      if (target !== gl.DRAW_FRAMEBUFFER) read = value;
    },
    framebufferTexture2D(target, _attachment, _textureTarget, texture) {
      (target === gl.READ_FRAMEBUFFER ? read : draw).texture = texture;
    },
    framebufferRenderbuffer() {}, deleteFramebuffer() {},
    texImage2D() {}, texStorage2D() {}, texParameteri() {},
    createTexture() { return { value: 0 }; },
    deleteTexture(texture) { calls.push(['delete', texture]); },
    copyTexImage2D(_target, _level, _format, _x, _y, width, height) {
      calls.push(['allocate', width, height]);
      bindings.get(unit).value = read.texture.value;
    },
    copyTexSubImage2D() {
      calls.push(['copy']);
      bindings.get(unit).value = read.texture.value;
    },
    useProgram(value) { program = value; }, linkProgram() {},
    getUniformLocation(p, name) { return p.fetch && name === 'tex_color' ? { p, name } : null; },
    getUniform(p) { return p.unit; },
    uniform1i(location, value) { location.p.unit = value; },
    uniform1iv(location, value) { location.p.unit = value[0]; },
    getParameter() { return read.readBuffer ?? gl.COLOR_ATTACHMENT0; },
    readBuffer(value) { read.readBuffer = value; },
    getError() { throw new Error('The fix must not consume WebGL errors'); },
    drawArrays() {
      if (program.fetch) {
        const input = bindings.get(program.unit);
        assert.notEqual(input, draw.texture, 'WebGL rejects framebuffer feedback');
        calls.push(['draw', input.value]);
        draw.texture.value = input.value + 1;
      } else calls.push(['ordinary draw']);
    }
  };
  gl.drawElements = gl.drawArrays;
  gl.drawArraysInstanced = gl.drawArrays;
  gl.drawElementsInstanced = gl.drawArrays;
  const stats = protectFramebufferReads(gl);
  const source = { value: 10 };
  const target = { texture: source, readBuffer: 0 };
  const otherRead = { texture: { value: 99 }, readBuffer: gl.COLOR_ATTACHMENT0 };
  const fetchProgram = { fetch: true, unit: 7 };
  gl.activeTexture(gl.TEXTURE0 + 7);
  gl.bindTexture(gl.TEXTURE_2D, source);
  gl.texStorage2D(gl.TEXTURE_2D, 1, gl.RGBA, 240, 400);
  gl.bindFramebuffer(gl.DRAW_FRAMEBUFFER, target);
  gl.framebufferTexture2D(gl.DRAW_FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, source, 0);
  gl.bindFramebuffer(gl.READ_FRAMEBUFFER, otherRead);
  gl.useProgram(fetchProgram);
  gl.activeTexture(gl.TEXTURE0 + 3);
  return { gl, stats, calls, source, target, otherRead, fetchProgram,
    state: () => ({ unit, read, draw, bound: bindings.get(7) }) };
}

test('framebuffer blending reads a fresh copy and preserves all core bindings', () => {
  const app = setup();
  for (const method of ['drawArrays', 'drawElements', 'drawArraysInstanced', 'drawElementsInstanced']) app.gl[method](4, 0, 144);
  assert.deepEqual(app.calls, [['allocate', 240, 400], ['draw', 10], ['copy'], ['draw', 11], ['copy'], ['draw', 12], ['copy'], ['draw', 13]]);
  assert.equal(app.source.value, 14);
  assert.equal(app.stats.copiedDraws, 4);
  assert.deepEqual(app.state(), { unit: 3, read: app.otherRead, draw: app.target, bound: app.source });
  assert.equal(app.target.readBuffer, 0);
});

test('ordinary shaders and non-conflicting framebuffer reads use the original draw', () => {
  const app = setup();
  app.gl.useProgram({ fetch: false });
  app.gl.drawArrays(4, 0, 6);
  app.gl.useProgram(app.fetchProgram);
  app.gl.bindFramebuffer(app.gl.DRAW_FRAMEBUFFER, { texture: { value: 0 } });
  app.gl.drawArrays(4, 0, 6);
  assert.equal(app.stats.copiedDraws, 0);
  assert.ok(!app.calls.some(([name]) => name === 'copy' || name === 'allocate'));
});

test('resizing reallocates the snapshot and deleting its source frees the copy', () => {
  const app = setup();
  app.gl.drawArrays(4, 0, 144);
  app.gl.activeTexture(app.gl.TEXTURE0 + 7);
  app.gl.texImage2D(app.gl.TEXTURE_2D, 0, app.gl.RGBA, 320, 240, 0, app.gl.RGBA, 5121, null);
  app.gl.drawArrays(4, 0, 144);
  assert.deepEqual(app.calls.filter(([name]) => name === 'allocate'), [['allocate', 240, 400], ['allocate', 320, 240]]);
  app.gl.deleteTexture(app.source);
  assert.equal(app.calls.filter(([name]) => name === 'delete').length, 2);
  assert.equal(protectFramebufferReads(app.gl), app.stats, 'installation is idempotent');
});

test('the shader sampler can move to another texture unit', () => {
  const app = setup();
  app.gl.activeTexture(app.gl.TEXTURE0 + 2);
  app.gl.bindTexture(app.gl.TEXTURE_2D, app.source);
  app.gl.uniform1iv(app.gl.getUniformLocation(app.fetchProgram, 'tex_color'), [2]);
  app.gl.drawArrays(4, 0, 144);
  assert.equal(app.stats.copiedDraws, 1);
  assert.equal(app.state().unit, 2);
});
