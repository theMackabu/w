import { basename } from 'node:path';
import { parseArgs } from 'node:util';
import { build, buildMinifier } from './w/build.mjs';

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
      minifier: { type: 'boolean' },
      debug: { type: 'boolean' },
      names: { type: 'boolean' },
      help: { type: 'boolean' },
      out: { type: 'string' },
      wat: { type: 'string' },
      check: { type: 'string' }
    }
  });

  if (values.help || (!files.length && !values.minifier)) {
    console.log('node w.mjs <files.w> [--out=file.wasm] [--wat=file.wat] [--check=reference.wasm] [--debug] [--names]');
    console.log('node w.mjs --minifier');
    if (!values.help) process.exitCode = 1;
    return;
  }

  const options = { debug: values.debug, names: values.names };
  for (const [flag, key] of [['out', 'output'], ['wat', 'watFile'], ['check', 'reference']]) {
    if (values[flag] === '') throw new Error(`Missing path for --${flag}`);
    if (values[flag]) options[key] = values[flag];
  }

  if (values.minifier) {
    if (files.length) throw new Error('Use --minifier without input files');
    return buildMinifier(options);
  }

  options.output ??= `build/${basename(files[0], '.w')}.wasm`;
  build(files, options);
}
