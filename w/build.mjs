import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { compile } from './index.mjs';

const referenceFile = 'reference/minify.wasm';
export const minifierSources = [
  'src/core.w',
  'src/lex.w',
  'src/parse.w',
  'src/bind.w',
  'src/compress.w',
  'src/print.w',
  'src/main.w'
];

export function buildMinifier(options = {}) {
  build(minifierSources, {
    output: 'minify.wasm',
    reference: referenceFile,
    ...options
  });
}

export function build(files, { output, watFile, reference, debug, names }) {
  const inputs = new Set([...files, referenceFile].map(file => resolve(file)));
  if (reference) inputs.add(resolve(reference));

  const outputs = [output, watFile].filter(Boolean).map(file => resolve(file));
  if (outputs.some(file => inputs.has(file)) || new Set(outputs).size !== outputs.length) {
    throw new Error('Choose distinct input, reference, WAT and Wasm paths');
  }

  const sources = files.map(file => ({ file, text: readFileSync(file, 'utf8') }));
  const { binary, wat, heapBase, pages } = compile(sources, { debug, names });

  if (reference) verify(binary, reference);
  if (watFile) {
    mkdirSync(dirname(watFile), { recursive: true });
    writeFileSync(watFile, wat);
  }
  mkdirSync(dirname(output), { recursive: true });
  writeFileSync(output, binary);
  console.log(`${output}: ${binary.length} bytes, heap base ${heapBase}, ${pages} pages`);
}

function verify(binary, file) {
  const expected = readFileSync(file);
  if (!expected.equals(binary)) {
    let offset = 0;
    while (offset < expected.length && expected[offset] === binary[offset]) offset++;
    throw new Error(
      `Wasm differs from ${file} at byte ${offset} ` +
      `(expected ${expected.length} bytes, got ${binary.length}). No output written.`
    );
  }
  console.log(`Verified ${binary.length} bytes against ${file}`);
}
