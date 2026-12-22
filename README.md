# wat-minify

A JavaScript minifier written in W and compiled to WebAssembly. The npm workspace has three packages.

| Package | Contents |
| --- | --- |
| [W](packages/w) | Compiler, CLI, language guide, example and Nova extension |
| [Minifier](packages/minifier) | W implementation, source order and reference Wasm |
| [JavaScript](packages/js) | Public `wat-minify` module, CLI and benchmark |

## Build and run

Run these commands from the repository root. The workspace was tested with Node.js 26 and npm 11.

```sh
npm ci
npm run build
node packages/js/dist/minify.mjs input.js
```

The build verifies the Wasm against the [reference binary](packages/minifier/reference/minify.wasm) before writing the runtime to `packages/js/dist/`. The CLI writes `input.min.js` beside the input.

| Command | Result |
| --- | --- |
| `npm test` | Run compiler, binary compatibility and JavaScript tests |
| `npm run build:wasm` | Compile the W minifier alone |
| `npm run bench` | Build and measure minifier throughput |
| `npm run pack` | Build the public npm tarball locally |
| `npm run clean` | Remove generated build directories |
| `npx w packages/w/examples/node.w` | Compile the standalone example to `build/node.wasm` |

The [W guide](packages/w/README.md) covers the language and [Nova extension](packages/w/editors/nova/W.novaextension). The [minifier guide](packages/minifier/README.md) explains how to compare an experimental build with the verified runtime.
