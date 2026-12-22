# W

W is a small language that compiles to WebAssembly through Binaryen. From the repository root, run `npm ci` once.

## Compile a standalone program

```sh
npx w packages/w/examples/node.w
```

This writes `build/node.wasm`. WAT stays in memory unless you pass `--wat=path`. The example defines an allocator and a node layout, then exports this function.

```rust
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

Pass one or more W files to `npx w`. Use `--out=path` and `--wat=path` for output paths, `--check=path` for an exact binary check, `--debug` to skip optimization and `--names` to retain debug names. For programmatic use, `compile([{ file, text }], options)` from [`@wat-minify/w`](src/index.mjs) returns `{ binary, wat, heapBase, pages }`.

## Editing W

Open [W.novaextension](editors/nova/W.novaextension) in Nova to install highlighting, folding and symbols. The [grammar](editors/nova/grammar.cjs) covers the minifier and the standalone example.

## Language guide

### Enums and flags

Use commas to separate members. W also accepts whitespace alone. IDs start at zero. An explicit value such as `End = 10` sets the next member to 11. `Op.count` gives the table length, one more than the largest ID.

```rust
enum Prec { Low, Sum, Product }

enum Op(strings text, bytes precedence) {
  Unknown,
  Add("+", Prec.Sum), Sub("-", Prec.Sum),
  Mul("*", Prec.Product),
}

flags Access { Read, Write, Execute }

fn precedence(op: Op) = load8(op, Op.precedence);
fn spelling(op: Op) = load32(op << 2, Op.text);
```

Each column generates a lookup table. Strings use four-byte pointers, bytes use one byte, and omitted values default to zero. Flags take successive bits starting at 1.

### Functions and control flow

```rust
struct Point { x: i32, y: i32 }
fn Point.sum() = self.x + self.y;

fn total(first: ptr, count: i32) {
  let sum = 0;
  for (let i = 0; i < count; i++) {
    let point = Point(first + i * sizeof(Point));
    sum += point.sum();
  }
  return sum;
}
```

- `fn` defines a function. W infers the result from returns, or `void` if there is no value. Specify `-> type` for recursive calls that need an explicit result. Methods take an implicit `self` and can also be declared inside the struct. Functions can call later declarations. `export fn` exposes a function to the host.
- `let` declares a function-local value. Specify a type or supply an initializer. Locals start at zero on function entry. `global` declares mutable module state. A local shadows a global, and `@name` selects the global explicitly.
- `i32` is the default integer width. Use `42n` for `i64`. `extend`, `extendU` and `wrap` convert between widths. `ptr` and struct references are 32-bit byte addresses. The compiler checks machine widths. It does not enforce pointer ownership or bounds beyond WebAssembly memory checks.
- `struct` fields use natural alignment. `u8` and `u16` fields load unsigned and truncate on store. `sizeof(Node)` gives the padded size and `Node.flags` gives a byte offset. `Node(address).flags` accesses the field at an existing pointer. An allocator named `alloc` or `zalloc` returning `ptr` gives `alloc(sizeof(Node))` the inferred type `Node`.
- `const`, `enum`, `bytes`, `strings` and `region` define constants, tables and zero-filled memory. Double-quoted strings are interned as NUL-terminated UTF-8. In a call, `lit("π")` supplies two arguments, the address and the UTF-8 byte length. Single quotes denote a character code.
- Arithmetic uses Wasm integer operations. Comparisons, division and remainder default to signed. Use `<u`, `>=u`, `/u` and `%u` for unsigned operations. `>>` sign-extends and `>>>` zero-fills. Compound assignments such as `+=` and `<<=` evaluate the target once. Use `++` and `--` as statements or loop updates. `&&` and `||` short-circuit, while `&` and `|` evaluate both sides. `test ? yes : no` evaluates only the selected arm. `select(yes, no, test)` evaluates all three arguments.
- `while (test)` checks the condition before each iteration. `loop` repeats until a jump exits. `do` executes once unless `continue` restarts it. `block` provides an exit target. Labels follow the keyword, as in `loop outer { ... }` and `break outer`. A `for (init; test; update)` loop runs the update on `continue`. A `switch` accepts sparse or grouped cases such as `case 1, 3:`, falls through until a jump, and accepts an optional `default`.
- `load8`, `load16`, `load32` and `load64` read memory. Corresponding stores take the address followed by the value. A final constant argument supplies a byte offset. `memory.size`, `memory.grow`, `memory.copy` and `memory.fill` map to Wasm operations.
- `discard` drops a return value. `trap` emits an unreachable instruction. A newline or closing brace can end a statement in place of a semicolon.
