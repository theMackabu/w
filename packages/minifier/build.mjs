import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { build } from '@wat-minify/w/build';

const root = fileURLToPath(new URL('.', import.meta.url));
const reference = resolve(root, 'reference/minify.wasm');

export const minifierSources = [
  'src/core.w',
  'src/lex/numbers.w',
  'src/lex/tokens.w',
  'src/parse/context.w',
  'src/parse/expressions.w',
  'src/parse/statements.w',
  'src/bind.w',
  'src/analysis.w',
  'src/compress/logic.w',
  'src/compress/fold.w',
  'src/compress/expressions.w',
  'src/compress/inline.w',
  'src/compress/statements.w',
  'src/rename.w',
  'src/print/members.w',
  'src/print/expressions.w',
  'src/print/statements.w',
  'src/main.w'
].map(file => resolve(root, file));

export function buildMinifier(output = resolve(root, 'dist/minify.wasm')) {
  build(minifierSources, { output, reference });
}

if (import.meta.main) buildMinifier();
