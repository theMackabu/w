# W and wat-minify

The JavaScript minifier is written in W, a small language that compiles to WebAssembly through comment-free WAT and Binaryen. Start with [the entry points](src/main.w), [memory and AST nodes](src/core.w) or [a standalone example](examples/node.w).

## Build the minifier

From a fresh checkout, install the locked dependencies and build with Node.js and npm.

```sh
npm ci
npm run build
node minify.mjs input.js
```

The CLI writes `input.min.js` beside the input. To use the minifier from JavaScript, keep both generated files together.

```js
import { minify } from './minify.mjs';

const output = minify('function double(value) { return value * 2; }');
```

| Command | Result |
| --- | --- |
| `npm test` | Rebuild and run the compiler and minifier tests |
| `npm run bench` | Rebuild and measure throughput |
| `npm run clean` | Remove `build/`, `minify.mjs` and `minify.wasm` |
| `npm pack` | Rebuild and package the runtime, README and package metadata locally |

The build compiles the W files in [source order](w/build.mjs), compares every byte with [the original optimized module](reference/minify.wasm), and writes `minify.wasm` and `minify.mjs` on success. A mismatch reports the first differing byte and stops before writing any output. Binaryen is pinned to 132.0.0 because optimizer versions can change the binary.

The reference is a 49,968-byte snapshot with SHA-256 `ab4fa7a5e3eb4163ac1c64e56377959a481c8b077b613e7461997aaf13bb52dd`. The compiler only reads it after compiling. Future edits belong in the W files.

To try a change that intentionally produces different bytes, compile a candidate separately. Keep the source order to preserve the data layout.

```sh
node --input-type=module -e "
  import { build, minifierSources } from './w/build.mjs';
  build(minifierSources, { output: 'build/candidate/minify.wasm' });
"
cp minify.mjs build/candidate/
npm run bench -- ./minify.mjs ./build/candidate/minify.mjs
```

The benchmark checks matching minified output before timing. The reference stays fixed until you deliberately replace it.

## Compile a standalone program

```sh
node w.mjs examples/node.w
```

This writes `build/node.wasm`. WAT stays in memory unless you pass `--wat=path`. The example defines an allocator and a node layout, then exports this function.

```w
export fn createNode(type: i32) -> ptr {
  let node = alloc(sizeof(Node))
  node.type = type
  return node
}
```

```js
import { readFileSync } from 'node:fs';

const bytes = readFileSync('build/node.wasm');
const { instance } = await WebAssembly.instantiate(bytes);
const { createNode, memory } = instance.exports;
const address = createNode(42);

console.log(new Uint8Array(memory.buffer)[address]);
```

Pass one or more W files to `node w.mjs`. Use `--out=path` and `--wat=path` for output paths, `--check=path` for an exact binary check, `--debug` to skip optimization and `--names` to retain debug names. For programmatic use, `compile([{ file, text }], options)` from [w/index.mjs](w/index.mjs) returns `{ binary, wat, heapBase, pages }`.

## Language guide

- `fn` defines a function. Omit `-> type` for a void function. Functions can call later declarations. `export fn` exposes a function to the host.
- `let` declares a function-local value. Specify a type or supply an initializer. Locals start at zero on function entry. `global` declares mutable module state. A local shadows a global, and `@name` selects the global explicitly.
- `i32` is the default integer width. Use `42n` for `i64`. `extend`, `extendU` and `wrap` convert between widths. `ptr` and struct references are 32-bit byte addresses. The compiler checks machine widths. It does not enforce pointer ownership or bounds beyond WebAssembly memory checks.
- `struct` fields use natural alignment. `u8` and `u16` fields load unsigned and truncate on store. `sizeof(Node)` gives the padded size and `Node.flags` gives a byte offset. `Node(address).flags` accesses the field at an existing pointer. An allocator named `alloc` or `zalloc` returning `ptr` gives `alloc(sizeof(Node))` the inferred type `Node`.
- `const`, `enum`, `bytes`, `strings` and `region` define constants, tables and zero-filled memory. Double-quoted strings are interned as NUL-terminated UTF-8. In a call, `lit("π")` supplies two arguments, the address and the UTF-8 byte length. Single quotes denote a character code.
- Arithmetic uses Wasm integer operations. Comparisons, division and remainder default to signed. Use `<u`, `>=u`, `/u` and `%u` for unsigned operations. `>>` sign-extends and `>>>` zero-fills. `&` and `|` evaluate both sides. `test ? yes : no` evaluates only the selected arm. `select(yes, no, test)` evaluates all three arguments.
- `while (test)` checks the condition before each iteration. `loop` repeats until a jump exits. `do` executes once unless `continue` restarts it. `block` provides an exit target. Labels follow the keyword, as in `loop outer { ... }` and `break outer`. A `switch` uses consecutive cases starting at zero, falls through, and ends with `default`.
- `load8`, `load16`, `load32` and `load64` read memory. Corresponding stores take the address followed by the value. A final constant argument supplies a byte offset. `memory.size`, `memory.grow`, `memory.copy` and `memory.fill` map to Wasm operations.
- `discard` drops a return value. `trap` emits an unreachable instruction. A newline or closing brace can end a statement in place of a semicolon.
