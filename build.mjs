import { rmSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

process.chdir(fileURLToPath(new URL('.', import.meta.url)));
const args = process.argv.slice(2);

if (args.length === 1 && args[0] === '--clean') {
  rmSync('build', { recursive: true, force: true });
  rmSync('minify.mjs', { force: true });
  rmSync('minify.wasm', { force: true });
} else if (args.length) {
  console.error('usage: node build.mjs [--clean]');
  process.exitCode = 1;
} else {
  const { buildMinifier } = await import('./w/build.mjs');
  buildMinifier();
  await import('./bundle.mjs');
}
