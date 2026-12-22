import { deepStrictEqual, doesNotMatch, match, strictEqual, throws } from 'node:assert';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { compile } from '@wat-minify/w';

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
    'bin/w.mjs', 'examples/node.w', `--check=${reference}`,
    `--out=${wasm}`, `--wat=${wat}`
  ], { encoding: 'utf8' });

  strictEqual(result.status, 1);
  match(result.stderr, /differs .* at byte/);
  strictEqual(readFileSync(wasm, 'utf8'), 'original wasm');
  strictEqual(readFileSync(wat, 'utf8'), 'original wat');
});

test('named enums share IDs with their spelling and precedence tables', () => {
  const { binary } = build(`
    enum Prec { Low, Sum, Product }
    enum Op(strings text, bytes power) {
      Unknown,
      Add("+", Prec.Sum), Sub("-", Prec.Sum),
      Mul("*", Prec.Product),
      End("end"),
    }
    flags Access { Read, Write, Execute }

    export fn text(op: Op) = load32(op << 2, Op.text)
    export fn power(op: Op) = load8(op, Op.power)
    export fn count() = Op.count
    export fn permissions() = Access.Read | Access.Execute
    export fn product() = power(Op.Mul)
  `);

  const api = instantiate(binary);
  strictEqual(api.count(), 5);
  strictEqual(api.text(0), 0);
  strictEqual(new Uint8Array(api.memory.buffer)[api.text(1)], '+'.charCodeAt(0));
  strictEqual(api.power(2), 1);
  strictEqual(api.product(), 2);
  strictEqual(api.power(4), 0);
  strictEqual(api.permissions(), 5);
});

test('enum diagnostics cover name conflicts and invalid metadata', () => {
  throws(() => build('enum T { A A }'), /Duplicate name/);
  throws(() => build('enum T { A } fn f() = T.B'), /Unknown enum member 'T.B'/);
  throws(() => build('enum T(bytes size) { A(256) }'), /Byte outside/);
  throws(() => build('enum T(strings text) { A(1) }'), /Expected a string literal/);
  throws(() => build('enum T(bytes size) { A(1, 2) }'), /Too many values/);
  throws(() => build('enum T(bytes size) { A B = 0 }'), /duplicate table index/);
});

test('methods infer receiver and return types and update a field exactly once', () => {
  const { binary } = build(`
    struct Point {
      x: i32, y: i32
      fn sum() = self.x + self.y
    }
    region Storage[PointSize]
    const PointSize = sizeof(Point)
    global visits = 0, wide = 5n

    export fn run() {
      let p = point()
      p.x = 7
      p.y = 3
      p.scale(2)
      point().x += p.y
      wide++
      return extend(p.sum() + visits) + wide
    }

    fn point() { visits++; return Point(Storage); }
    fn Point.scale(n: i32) { self.x *= n; self.y *= n; }
  `, { debug: true });

  strictEqual(instantiate(binary).run(), 34n);
  throws(() => build('struct P { x: i32 } fn f(p: P) = p.missing()'), /No method/);
});

test('for updates run on continue and sparse switch evaluates its selector once', () => {
  const { binary } = build(`
    global calls = 0
    fn key(n: i32) { calls++; return n; }

    export fn run() {
      let sum = 0, i = 100
      for (let i = 0; i < 6; i++) {
        switch (key(i)) {
          case 0, 2: continue
          case 1: sum += 10
          case 3: sum += 2; break
          default: sum++
        }
        sum += i
      }
      for (let i = 2; i; --i) sum--
      return sum + calls + i
    }
  `);
  strictEqual(instantiate(binary).run(), 133);
});

test('compound arithmetic and logical operators preserve order and short circuit', () => {
  const { binary } = build(`
    global calls = 0
    fn tick() { calls++; return 1; }
    export fn run() {
      let x = 7
      x *= 4; x /= 2; x %= 5; x <<= 2; x >>= 1
      x |= 3; x &= 9; x ^= 1; x >>>= 2
      if (0 && tick()) return -1
      if (1 || tick()) ++x
      let skipped = 0 && tick()
      return x + calls + skipped + ~0
    }
  `);
  strictEqual(instantiate(binary).run(), 2);
});

test('single-use helpers preserve early exits, local scopes and argument values', () => {
  const { wat, binary } = build(`
    global total = 0

    export fn run(x: i32) -> i32 {
      let value = x + 1
      if (x == 0 || x == 1) return small(value)
      for (let i = 0; i < x; i++) add(i)
      return large(value)
    }

    fn small(x: i32) -> i32 {
      let value = x * 2
      if (value == 2) return 7
      return value
    }

    fn add(x: i32) -> void {
      let value = x + 1
      total += value
    }

    fn large(x: i32) -> i32 {
      let value = total
      for (let value = 0; value < 2; value++) x++
      return x + value
    }
  `, { debug: true });

  doesNotMatch(wat, /\(call \$(small|add|large)\b/);
  const { run } = instantiate(binary);
  strictEqual(run(0), 7);
  strictEqual(run(1), 4);
  strictEqual(run(3), 12);
});

test('aliased arguments and mutable procedure parameters stay independent', () => {
  const { binary } = build(`
    global total = 0

    export fn run(x: i32) -> i32 {
      add(x)
      return pair(x, x)
    }

    fn add(x: i32) -> void {
      x++
      total += x
    }

    fn pair(x: i32, y: i32) -> i32 {
      x++
      return total + x + y
    }
  `, { debug: true });

  strictEqual(instantiate(binary).run(3), 11);
});
