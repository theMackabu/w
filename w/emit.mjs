import { fail } from './parse.mjs';
import { define, Layout, widthOf } from './layout.mjs';
import { Expressions, requireType } from './expressions.mjs';

export function transpile(declarations) {
  const layout = new Layout(declarations);
  const lines = [
    '(module',
    `  (memory (export "memory") ${layout.pages})`,
    `  (global $heap_base i32 (i32.const ${layout.heapBase}))`
  ];

  for (const { address, bytes } of layout.segments) {
    const hex = Array.from(bytes, byte => '\\' + byte.toString(16).padStart(2, '0')).join('');
    lines.push(`  (data (i32.const ${address}) "${hex}")`);
  }

  const globals = new Expressions(layout);
  for (const item of declarations) {
    if (item.kind === 'global') {
      const value = globals.value(item.value, item.type);
      const type = widthOf(item.type);
      if (!value.code.startsWith(`(${type}.const `)) fail(item.at, 'Expected a constant initializer');
      lines.push(`  (global $${item.name} (mut ${type}) ${value.code})`);
    }
    if (item.kind === 'fn') lines.push(new FunctionEmitter(layout).emit(item));
  }

  lines.push(')');
  return { wat: lines.join('\n') + '\n', heapBase: layout.heapBase, pages: layout.pages };
}

class FunctionEmitter extends Expressions {
  scopes = [];
  declarations = [];
  lines = [];
  depth = 2;
  nextId = 0;

  emit(fn) {
    this.result = fn.result;
    const header = [`  (func $${fn.name}`];
    if (fn.exported) header.push(`(export "${fn.name}")`);

    for (const param of fn.params) {
      define(this.locals, param, param.type);
      header.push(`(param $${param.name} ${widthOf(param.type)})`);
    }
    if (fn.result !== 'void') header.push(`(result ${widthOf(fn.result)})`);

    for (const [index, statement] of fn.body.entries()) {
      this.statement(statement, index === fn.body.length - 1);
    }

    return [header.join(' '), ...this.declarations, ...this.lines, '  )'].join('\n');
  }

  line(text) {
    this.lines.push('  '.repeat(this.depth) + text);
  }

  group(header, body) {
    this.line('(' + header);
    this.depth++;
    for (const statement of body) this.statement(statement);
    this.depth--;
    this.line(')');
  }

  statement(node, tail = false) {
    const { kind, at } = node;

    if (kind === 'let') {
      for (const binding of node.bindings) this.local(binding);
      return;
    }

    if (kind === 'assign') {
      const target = this.reference(node.target);
      const value = this.value(node.value, target.type);
      this.line(`(${target.store} ${value.code})`);
      return;
    }

    if (kind === 'return') {
      if (!node.value) {
        if (this.result !== 'void') fail(at, 'Missing return value');
        this.line('(return)');
        return;
      }
      const value = this.value(node.value, this.result);
      this.line(tail ? value.code : `(return ${value.code})`);
      return;
    }

    if (kind === 'expression') {
      const value = this.expression(node.target);
      requireType(node, value, 'void');
      this.line(value.code);
      return;
    }

    if (kind === 'discard') {
      if (!node.value) fail(at, 'Expected a value to discard');
      this.line(`(drop ${this.value(node.value).code})`);
      return;
    }

    if (kind === 'trap') return this.line('(unreachable)');
    if (kind === 'if') return this.branch(node);
    if (kind === 'switch') return this.dispatch(node);
    if (kind === 'break' || kind === 'continue') return this.jump(node);
    this.scope(node);
  }

  local(binding) {
    const { name } = binding;
    const value = binding.value && this.value(binding.value, binding.type);
    const type = binding.type ?? value.type;
    this.layout.checkType({ at: binding.at, type });
    define(this.locals, binding, type);
    this.declarations.push(`    (local $${name} ${widthOf(type)})`);
    if (value) this.line(`(local.set $${name} ${value.code})`);
  }

  branch(node) {
    const test = this.value(node.test, 'i32');
    const [first] = node.yes;
    if (node.single && !node.no && ['break', 'continue'].includes(first.kind)) {
      return this.jump(first, test.code);
    }

    this.line(`(if ${test.code}`);
    this.depth++;
    this.group('then', node.yes);
    if (node.no) this.group('else', node.no);
    this.depth--;
    this.line(')');
  }

  scope({ kind, label, body, test }) {
    const id = this.nextId++;
    const exit = kind === 'do' ? null : `$exit${id}`;
    const start = kind === 'block' ? null : `$start${id}`;
    this.scopes.push({ label, break: exit, continue: start });

    if (kind === 'loop' || kind === 'while') {
      this.line(`(block ${exit}`);
      this.depth++;
      this.line(`(loop ${start}`);
      this.depth++;
      if (test) {
        const condition = this.value(test, 'i32');
        this.line(`(br_if ${exit} (i32.eqz ${condition.code}))`);
      }
      for (const statement of body) this.statement(statement);
      this.line(`(br ${start})`);
      this.depth--;
      this.line(')');
      this.depth--;
      this.line(')');
    } else {
      this.group(start ? `loop ${start}` : `block ${exit}`, body);
    }

    this.scopes.pop();
  }

  jump({ at, label, kind }, condition) {
    const scope = this.scopes.findLast(item => label ? item.label === label : item[kind]);
    const target = scope?.[kind];
    if (!target) fail(at, `Invalid ${kind} target${label ? ' ' + label : ''}`);
    if (kind === 'break') scope.hasBreak = true;
    this.line(condition ? `(br_if ${target} ${condition})` : `(br ${target})`);
  }

  dispatch({ test, cases, fallback }) {
    const index = this.value(test, 'i32');
    const scope = { break: `$endSwitch${this.nextId++}` };
    const first = this.lines.length;
    this.scopes.push(scope);
    const labels = cases.map(({ key }, i) => {
      if (this.layout.constant(key) !== i) fail(key.at, `Expected switch case ${i}`);
      return `$case${this.nextId++}`;
    });
    labels.push(`$default${this.nextId++}`);

    for (let i = labels.length - 1; i >= 0; i--) {
      this.line(`(block ${labels[i]}`);
      this.depth++;
    }

    this.line(`(br_table ${labels.join(' ')} ${index.code})`);
    for (const body of [...cases.map(item => item.body), fallback]) {
      this.depth--;
      this.line(')');
      for (const statement of body) this.statement(statement);
    }
    this.scopes.pop();

    if (scope.hasBreak) {
      const body = this.lines.splice(first);
      this.line(`(block ${scope.break}`);
      for (const line of body) this.lines.push('  ' + line);
      this.line(')');
    }
  }
}
