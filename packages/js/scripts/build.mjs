import { readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { buildMinifier } from '@wat-minify/minifier';

const dist = new URL('../dist/', import.meta.url);
const loader = readFileSync(new URL('../src/loader.mjs', import.meta.url), 'utf8');
const cli = readFileSync(new URL('../src/cli.mjs', import.meta.url), 'utf8');
const loaderImport = "import { minify } from './loader.mjs';";

if (!cli.startsWith(loaderImport)) {
  throw new Error('Expected cli.mjs to import minify from loader.mjs');
}

const bundle = loader.trimEnd() + cli.slice(loaderImport.length);
buildMinifier(fileURLToPath(new URL('minify.wasm', dist)));
writeFileSync(new URL('minify.mjs', dist), bundle);
console.log('minify.mjs written (loads minify.wasm)');
