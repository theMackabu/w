import { strictEqual, throws } from 'node:assert';
import { test } from 'node:test';
import { minify } from './minify.mjs';

test('declaration tails survive repeated inlining and merging', () => {
  const options = { mangle: false };

  strictEqual(
    minify('function f(x){let a=foo(x), b=bar(a);let c=b+1;let d=c+1;return d;}', options),
    'function f(x){let a=foo(x);return bar(a)+1+1}\n'
  );

  strictEqual(
    minify('function f(input){var a=foo(),b=bar();var c=b;return c}', options),
    'function f(input){var a=foo();return bar()}\n'
  );
});

test('adjacent declarations merge into for loops and exports', () => {
  const options = { mangle: false };

  strictEqual(
    minify('var a=one(), b=two(); var c=three(); for(var d=0;d<3;d++)use(a,b,c,d)', options),
    'for(var a=one(),b=two(),c=three(),d=0;d<3;d++)use(a,b,c,d);\n'
  );

  strictEqual(
    minify('export let a=1; export let b=2,c=3; export let d=4;', options),
    'export let a=1,b=2,c=3,d=4;\n'
  );
});

test('renaming starts fresh across changes in scope size and options', () => {
  const code = 'class Foo {#original=0; #other=1; next(more){return this.#original+this.#other+more}}';
  const expected = 'class Foo{#s=0;#t=1;next(t){return this.#s+this.#t+t}}\n';
  strictEqual(minify(code), expected);

  const declarations = Array.from({ length: 1000 }, (_, index) =>
    `let name${index} = fn(${index});`
  ).join('');
  minify(declarations, { toplevel: true });

  const loop = 'function f(a){outer:for(;;){if(a)break outer;a++;}return a;}';
  strictEqual(
    minify(loop, { mangle: false }),
    'function f(a){r:for(;;){if(a)break r;a++}return a}\n'
  );
  strictEqual(minify(code), expected);
});

test('syntax errors report source positions and leave the next call usable', () => {
  throws(() => minify('let a=1;\nlet π = ;'), {
    name: 'SyntaxError',
    message: 'unexpected token (2:9)',
    line: 2,
    column: 9
  });

  strictEqual(minify('const a=1'), 'const a=1;\n');
});

test('Unicode whitespace, license comments and string escapes retain their spelling', () => {
  strictEqual(
    minify('const π=2; const 名=π\u00a0+\u20282;console.log(名)'),
    'const π=2,名=4;console.log(4);\n'
  );

  strictEqual(
    minify('/*! hello */ /* @license abc */ // @preserve this\n/* ordinary */ call();'),
    'call();\n/*! hello */\n/* @license abc */\n// @preserve this\n'
  );

  strictEqual(
    minify('log("plain text","</script>","\u2028","a\\nb")'),
    'log("plain text","<\\/script>","\\u2028",`a\nb`);\n'
  );
});
