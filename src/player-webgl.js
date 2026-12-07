(function exposeWebGLCompatibility(globalObject) {
  'use strict';

  const installed = new WeakMap();
  function protectFramebufferReads(gl) {
    if (installed.has(gl)) return installed.get(gl);
    const stats = { copiedDraws: 0 };
    installed.set(gl, stats);
    const native = {};
    const methods = [
      'activeTexture', 'bindTexture', 'bindFramebuffer', 'framebufferTexture2D',
      'framebufferRenderbuffer', 'texImage2D', 'texStorage2D', 'copyTexImage2D',
      'copyTexSubImage2D', 'texParameteri', 'createTexture', 'deleteTexture',
      'deleteFramebuffer', 'useProgram', 'linkProgram', 'getUniformLocation',
      'getUniform', 'uniform1i', 'uniform1iv', 'getParameter', 'readBuffer',
      'drawArrays', 'drawElements', 'drawArraysInstanced', 'drawElementsInstanced'
    ];
    for (const name of methods) if (gl[name]) native[name] = gl[name].bind(gl);

    const textures = new Map();
    const sizes = new WeakMap();
    const attachments = new Map();
    const programs = new WeakMap();
    const locations = new WeakMap();
    const copies = new WeakMap();
    let activeUnit = 0;
    let drawFramebuffer = null;
    let readFramebuffer = null;
    let programInfo = null;

    function hook(name, update) {
      if (!native[name]) return;
      gl[name] = (...args) => {
        const result = native[name](...args);
        update(args, result);
        return result;
      };
    }

    hook('activeTexture', ([value]) => { activeUnit = value - gl.TEXTURE0; });
    hook('bindTexture', ([target, texture]) => {
      if (target === gl.TEXTURE_2D) textures.set(activeUnit, texture);
    });
    hook('bindFramebuffer', ([target, framebuffer]) => {
      if (target === gl.FRAMEBUFFER || target === gl.DRAW_FRAMEBUFFER) drawFramebuffer = framebuffer;
      if (target === gl.FRAMEBUFFER || target === gl.READ_FRAMEBUFFER) readFramebuffer = framebuffer;
    });
    hook('framebufferTexture2D', ([target, attachment, textureTarget, texture, level]) => {
      if (attachment !== gl.COLOR_ATTACHMENT0) return;
      const framebuffer = target === gl.READ_FRAMEBUFFER ? readFramebuffer : drawFramebuffer;
      attachments.set(framebuffer, textureTarget === gl.TEXTURE_2D && level === 0 ? texture : null);
    });
    hook('framebufferRenderbuffer', ([target, attachment]) => {
      if (attachment === gl.COLOR_ATTACHMENT0) attachments.delete(target === gl.READ_FRAMEBUFFER ? readFramebuffer : drawFramebuffer);
    });
    hook('deleteFramebuffer', ([framebuffer]) => { attachments.delete(framebuffer); });
    hook('texImage2D', (args) => {
      if (args[0] !== gl.TEXTURE_2D || args[1] !== 0) return;
      const texture = textures.get(activeUnit);
      if (texture) sizes.set(texture, args.length === 9
        ? { width: args[3], height: args[4] }
        : { width: args[5]?.width, height: args[5]?.height });
    });
    hook('texStorage2D', ([target, _levels, _format, width, height]) => {
      const texture = textures.get(activeUnit);
      if (target === gl.TEXTURE_2D && texture) sizes.set(texture, { width, height });
    });
    hook('copyTexImage2D', ([target, level, _format, _x, _y, width, height]) => {
      const texture = textures.get(activeUnit);
      if (target === gl.TEXTURE_2D && level === 0 && texture) sizes.set(texture, { width, height });
    });
    hook('deleteTexture', ([texture]) => {
      const copy = texture && copies.get(texture);
      if (copy) native.deleteTexture(copy.texture);
      if (texture) { copies.delete(texture); sizes.delete(texture); }
      for (const [unit, bound] of textures) if (bound === texture) textures.set(unit, null);
    });

    hook('getUniformLocation', ([program, name], location) => {
      if (name === 'tex_color' && location) locations.set(location, program);
    });
    hook('linkProgram', ([program]) => { programs.delete(program); });
    hook('useProgram', ([program]) => {
      if (!program) { programInfo = null; return; }
      if (!programs.has(program)) {
        // Azahar's min/max blending shader reads the destination color through
        // this sampler. WebGL cannot sample the current render attachment.
        const location = native.getUniformLocation(program, 'tex_color');
        programs.set(program, location ? { unit: native.getUniform(program, location) } : null);
        if (location) locations.set(location, program);
      }
      programInfo = programs.get(program);
    });
    for (const method of ['uniform1i', 'uniform1iv']) hook(method, ([location, value]) => {
      const info = location && programs.get(locations.get(location));
      if (info) info.unit = method === 'uniform1iv' ? value[0] : value;
    });

    for (const method of ['drawArrays', 'drawElements', 'drawArraysInstanced', 'drawElementsInstanced']) {
      if (!native[method]) continue;
      gl[method] = (...args) => {
        const unit = programInfo?.unit;
        const source = programInfo && textures.get(unit);
        if (!source || !drawFramebuffer || attachments.get(drawFramebuffer) !== source) return native[method](...args);
        const size = sizes.get(source);
        if (!size?.width || !size?.height) return native[method](...args);
        let copy = copies.get(source);
        if (!copy) {
          copy = { texture: native.createTexture(), width: 0, height: 0 };
          copies.set(source, copy);
        }
        // Use native entry points for temporary bindings so the tracked core
        // state stays unchanged. Restore the read framebuffer's own read-buffer
        // selection as well as the previous read framebuffer and texture unit.
        try {
          native.activeTexture(gl.TEXTURE0 + unit);
          native.bindTexture(gl.TEXTURE_2D, copy.texture);
          native.bindFramebuffer(gl.READ_FRAMEBUFFER, drawFramebuffer);
          const readBuffer = native.getParameter(gl.READ_BUFFER);
          try {
            native.readBuffer(gl.COLOR_ATTACHMENT0);
            if (copy.width !== size.width || copy.height !== size.height) {
              native.copyTexImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 0, 0, size.width, size.height, 0);
              native.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
              native.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
              native.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
              native.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
              copy.width = size.width;
              copy.height = size.height;
            } else {
              native.copyTexSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 0, 0, size.width, size.height);
            }
          } finally {
            native.readBuffer(readBuffer);
            native.bindFramebuffer(gl.READ_FRAMEBUFFER, readFramebuffer);
          }
          stats.copiedDraws++;
          return native[method](...args);
        } finally {
          native.bindTexture(gl.TEXTURE_2D, source);
          native.activeTexture(gl.TEXTURE0 + activeUnit);
        }
      };
    }
    return stats;
  }

  function install(window) {
    const prototype = window.HTMLCanvasElement.prototype;
    const getContext = prototype.getContext;
    prototype.getContext = function(kind, ...args) {
      const context = getContext.call(this, kind, ...args);
      if (context && kind === 'webgl2') {
        protectFramebufferReads(context);
      }
      return context;
    };
  }

  const api = { install, protectFramebufferReads };
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
  if (globalObject) globalObject.RomRoomWebGL = api;
})(typeof window !== 'undefined' ? window : null);
