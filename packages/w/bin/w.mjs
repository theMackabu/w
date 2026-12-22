#!/usr/bin/env node
import { basename } from 'node:path';
import { parseArgs } from 'node:util';
import { build } from '../src/build.mjs';

try {
  run();
} catch (error) {
  console.error(error.message);
  process.exitCode = 1;
}

function run() {
  const { positionals: files, values } = parseArgs({
    allowPositionals: true,
    options: {
      debug: { type: 'boolean' },
      names: { type: 'boolean' },
      help: { type: 'boolean' },
      out: { type: 'string' },
      wat: { type: 'string' },
      check: { type: 'string' }
    }
  });

  if (values.help || !files.length) {
    console.log('w <files.w> [--out=file.wasm] [--wat=file.wat] [--check=reference.wasm] [--debug] [--names]');
    if (!values.help) process.exitCode = 1;
    return;
  }

  const options = { debug: values.debug, names: values.names };
  for (const [flag, key] of [['out', 'output'], ['wat', 'watFile'], ['check', 'reference']]) {
    if (values[flag] === '') throw new Error(`Missing path for --${flag}`);
    if (values[flag]) options[key] = values[flag];
  }

  options.output ??= `build/${basename(files[0], '.w')}.wasm`;
  build(files, options);
}
