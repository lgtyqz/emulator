'use strict';

// The pinned EmulatorJS extractors compile their Emscripten bindings with eval().
// This HTTP worker has its own CSP so the player page can still block string evaluation.
const format = new URL(self.location.href).searchParams.get('format');
try {
  const extractors = { '7z': 'extract7z.js', zip: 'extractzip.js' };
  if (!Object.hasOwn(extractors, format)) throw new Error('Unsupported archive format.');
  importScripts('https://cdn.emulatorjs.org/4.2.3/data/compression/' + extractors[format]);
} catch (error) {
  postMessage({ error: error.message });
  close();
}
