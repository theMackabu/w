# wat-minify

Minify JavaScript with WebAssembly.

```js
import { minify } from 'wat-minify';

const output = minify('function double(value) { return value * 2; }');
```

`minify(source, options)` returns a string. Compression, name mangling and license preservation are enabled by default. Set `compress`, `mangle` or `license` to `false` to disable them. Set `toplevel` to `true` to allow renaming top-level bindings.

To use the module outside npm, keep `dist/minify.mjs` and `dist/minify.wasm` together. Running `node dist/minify.mjs input.js` writes `input.min.js` beside the source. The CLI accepts `--no-compress`, `--no-mangle`, `--no-license` and `--toplevel`.
