const MAX_RETAINED_MEMORY = 256 * 1024 * 1024;
const NO_MANGLE = 1;
const NO_COMPRESS = 2;
const NO_LICENSE = 4;
const TOPLEVEL = 8;

const encoder = new TextEncoder();
const decoder = new TextDecoder('utf-8', { ignoreBOM: true });
const compiledModule = await compileModule();

let cachedRuntime;

export function minify(code, options = {}) {
  const flags = parseFlags(options);
  cachedRuntime ??= new WebAssembly.Instance(compiledModule).exports;
  const runtime = cachedRuntime;

  try {
    const capacity = code.length * 3;
    const input = runtime.prepare(capacity) >>> 0;
    const target = new Uint8Array(runtime.memory.buffer, input, capacity);
    const { written } = encoder.encodeInto(code, target);

    const output = runtime.minify(written, flags) >>> 0;
    const bytes = new Uint8Array(runtime.memory.buffer, output, runtime.outlen());
    return decoder.decode(bytes);
  } catch (error) {
    cachedRuntime = undefined;
    throw minifyError(runtime, error);
  } finally {
    if (runtime.memory.buffer.byteLength > MAX_RETAINED_MEMORY) {
      cachedRuntime = undefined;
    }
  }
}

function parseFlags(options) {
  const { mangle = true, compress = true, license = true, toplevel = false } = options;

  let flags = 0;
  if (!mangle) flags |= NO_MANGLE;
  if (!compress) flags |= NO_COMPRESS;
  if (!license) flags |= NO_LICENSE;
  if (toplevel) flags |= TOPLEVEL;
  return flags;
}

function minifyError(runtime, cause) {
  const pointer = runtime.error() >>> 0;
  if (!pointer) {
    if (cause instanceof RangeError) return new RangeError('code is nested too deeply');
    return cause;
  }

  const memory = new Uint8Array(runtime.memory.buffer);
  const message = decoder.decode(memory.subarray(pointer, memory.indexOf(0, pointer)));

  const start = runtime.prepare(0);
  const prefix = new Uint8Array(runtime.memory.buffer, start, runtime.errat());
  const lines = decoder.decode(prefix).split('\n');
  const line = lines.length;
  const column = lines.at(-1).length + 1;

  const error = new SyntaxError(`${message} (${line}:${column})`);
  error.line = line;
  error.column = column;
  return error;
}

async function compileModule() {
  const url = new URL('./minify.wasm', import.meta.url);

  if (globalThis.process?.versions?.node) {
    const { readFileSync } = await import('node:fs');
    return new WebAssembly.Module(readFileSync(url));
  }

  return WebAssembly.compileStreaming(fetch(url));
}
