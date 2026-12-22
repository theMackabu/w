import { deepStrictEqual, match, strictEqual, throws } from 'node:assert';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { compile } from './w/index.mjs';

function build(text, options) {
  return compile([{ file: 'test.w', text }], options);
}

function instantiate(binary) {
  const module = new WebAssembly.Module(binary);
  deepStrictEqual(WebAssembly.Module.imports(module), []);
  return new WebAssembly.Instance(module).exports;
}

test('struct fields use aligned memory and narrow stores', () => {
  const { binary, wat } = build(readFileSync('examples/node.w', 'utf8'));
  const { createNode, memory } = instantiate(binary);
  const first = createNode(258);
  const second = createNode(7);
  const bytes = new Uint8Array(memory.buffer);

  strictEqual(second - first, 16);
  strictEqual(bytes[first], 2);
  strictEqual(bytes[second], 7);
  match(wat, /\(i32\.store8 offset=0 /);
});

test('forward calls, tables, strings and regions work in a fresh module', () => {
  const { binary } = build(`
    enum { First, Second = 3 }
    const Count = Second + 1
    strings Names[Count] { First: "π", Second: "π" }
    bytes Codes[Count] { First: 'w', Second: 42 }
    region Buffer[32]

    export fn run() -> i32 {
      copy(lit("π"))
      return (load32(Names) == load32(Names, 12)) + load8(Second, Codes) + load8(Buffer, 1)
    }

    fn copy(source: ptr, length: i32) {
      memory.copy(Buffer, source, length)
    }
  `, { debug: true, names: true });

  strictEqual(instantiate(binary).run(), 1 + 42 + 0x80);
});

test('loops, labeled jumps and switch fallthrough keep their targets', () => {
  const { binary } = build(`
    export fn run(count: i32) -> i32 {
      let sum: i32
      loop outer {
        if (!count) break
        count = count - 1
        switch (count) {
          case 0: sum = sum + 1; break;
          case 1: continue outer;
          case 2: sum = sum + 10;
          default: sum = sum + 100;
        }
        sum = sum + 2
      }
      while (sum < 5) { sum = sum + 1 }
      return sum
    }
  `);

  const { run } = instantiate(binary);
  strictEqual(run(0), 5);
  strictEqual(run(4), 217);
});

test('signed and unsigned integers, lazy conditionals and eager select', () => {
  const { binary } = build(`
    global calls: i32 = 0
    fn tick() -> i32 { calls = calls + 1; return calls }
    export fn lazy() -> i32 { return 0 ? tick() : calls }
    export fn eager() -> i32 { return select(tick(), calls, 0) }
    export fn wide(x: i32) -> i64 { return extendU(x) * 2n }
    export fn unsigned(x: i32) -> i32 { return x >u 0 }
  `);

  const runtime = instantiate(binary);
  strictEqual(runtime.lazy(), 0);
  strictEqual(runtime.eager(), 1);
  strictEqual(runtime.wide(-1), 8589934590n);
  strictEqual(runtime.unsigned(-1), 1);
});

test('compiler diagnostics include the file and source location', () => {
  throws(() => build('fn f() {\n  missing()\n}'), /test.w:2:3: Unknown function 'missing'/);
  throws(() => build('fn f() -> i64 { return 1 }'), /Expected i64, got i32/);
  throws(() => build('fn f() { break }'), /Invalid break target/);
  throws(() => build('struct S { x: u8 } fn f(s: S) { s.y = 1 }'), /No field 'y'/);
  throws(() => build('bytes B[2] { 2: 0 }'), /Index outside table/);
  throws(() => build('fn f() { let x: i32; let x: i32 }'), /Duplicate name/);
});

test('a mismatched reference leaves both outputs untouched', t => {
  const dir = mkdtempSync(join(tmpdir(), 'w-verify-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));

  const wasm = join(dir, 'output.wasm');
  const wat = join(dir, 'output.wat');
  writeFileSync(wasm, 'original wasm');
  writeFileSync(wat, 'original wat');
  const reference = join(dir, 'reference.wasm');
  writeFileSync(reference, 'different wasm');
  const result = spawnSync(process.execPath, [
    'w.mjs', 'examples/node.w', `--check=${reference}`,
    `--out=${wasm}`, `--wat=${wat}`
  ], { encoding: 'utf8' });

  strictEqual(result.status, 1);
  match(result.stderr, /differs .* at byte/);
  strictEqual(readFileSync(wasm, 'utf8'), 'original wasm');
  strictEqual(readFileSync(wat, 'utf8'), 'original wat');
});
