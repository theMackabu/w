import { readFileSync, writeFileSync } from 'node:fs';

const loader = readFileSync('loader.mjs', 'utf8');
const cli = readFileSync('cli.mjs', 'utf8');
const loaderImport = "import { minify } from './loader.mjs';";

if (!cli.startsWith(loaderImport)) {
  throw new Error('Expected cli.mjs to import minify from loader.mjs');
}

const bundle = loader.trimEnd() + cli.slice(loaderImport.length);
writeFileSync('minify.mjs', bundle);
console.log('minify.mjs written (loads minify.wasm)');
