# Minifier implementation

Start with the [entry points](src/main.w), [token and node definitions](src/core.w), [expression parser](src/parse/expressions.w) and [printer](src/print/expressions.w). The [build manifest](build.mjs) fixes source order because declaration order affects the generated binary.

Run `npm run build:wasm` from the workspace root to write `packages/minifier/dist/minify.wasm`. The build checks every byte against the [reference](reference/minify.wasm) before writing the output. Binaryen is pinned to 132.0.0.

The reference is a 49,968-byte snapshot with SHA-256 `ab4fa7a5e3eb4163ac1c64e56377959a481c8b077b613e7461997aaf13bb52dd`. The compiler only reads it after compiling. Future edits belong in the W files.

From the root, run `npm run build` once before editing. To try a change that intentionally produces different bytes, compile a candidate using the same source list. Run the benchmark directly to avoid rebuilding the reference-checked version.

```sh
node --input-type=module -e "
  import { build } from '@wat-minify/w/build';
  import { minifierSources } from '@wat-minify/minifier';
  build(minifierSources, { output: 'build/candidate/minify.wasm' });
"
cp packages/js/dist/minify.mjs build/candidate/
node packages/js/scripts/bench.mjs ./packages/js/dist/minify.mjs ./build/candidate/minify.mjs
```

The benchmark checks matching minified output before timing. The reference stays fixed until you deliberately replace it.
