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

  const bodies = new Map();
  function emitFunction(fn) {
    if (bodies.get(fn)) return bodies.get(fn);
    if (bodies.has(fn)) fail(fn.at, `Specify a return type for recursive function '${fn.name}'`);
    bodies.set(fn, null);
    const emitter = new FunctionEmitter(layout);
    emitter.resolveResult = target => {
      emitFunction(target);
      return target.result;
    };
    const body = emitter.emit(fn);
    bodies.set(fn, body);
    return body;
  }

  const globals = new Expressions(layout);
  for (const item of declarations) {
    if (item.kind === 'global') {
      const value = globals.value(item.value, item.type);
      const type = widthOf(item.type);
      if (!value.code.startsWith(`(${type}.const `)) fail(item.at, 'Expected a constant initializer');
      lines.push(`  (global $${item.name} (mut ${type}) ${value.code})`);
    }
    if (item.kind === 'fn' && !layout.helpers.has(item)) lines.push(emitFunction(item));
  }

  lines.push(')');
  return { wat: lines.join('\n') + '\n', heapBase: layout.heapBase, pages: layout.pages };
}

function returnsValue(node) {
  if (node.kind === 'return') return !!node.value;
  return ['body', 'yes', 'no', 'cases', 'fallback'].some(key => node[key]?.some(returnsValue));
}

function anyOf(tests) {
  if (tests.length <= 3) return tests.reduce((left, right) => `(i32.or ${left} ${right})`);
  let split = 1;
  while (split * 3 < tests.length) split *= 2;
  return `(i32.or ${anyOf(tests.slice(0, split))} ${anyOf(tests.slice(split))})`;
}

const inverse = {
  '==': '!=', '!=': '==', '<': '>=', '>': '<=', '<=': '>', '>=': '<',
  '<u': '>=u', '>u': '<=u', '<=u': '>u', '>=u': '<u'
};

class FunctionEmitter extends Expressions {
  scopes = [];
  declarations = [];
  lines = [];
  depth = 2;
  nextId = 0;
  helperLocals = new Map();
  usedSlots = new Set();
  prefix = '';

  emit(fn) {
    if (!fn.result && !returnsValue(fn)) fn.result = 'void';
    this.fn = fn;
    const header = [`  (func $${fn.name}`];
    if (fn.exported) header.push(`(export "${fn.name}")`);

    for (const param of fn.params) {
      define(this.locals, param, { type: param.type, id: param.name });
      header.push(`(param $${param.name} ${widthOf(param.type)})`);
    }

    for (const [index, statement] of fn.body.entries()) {
      this.statement(statement, index === fn.body.length - 1);
    }

    if (fn.result !== 'void') header.push(`(result ${widthOf(fn.result)})`);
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
      const target = this.reference(node.target, !!node.op);
      const value = node.increment
        ? { type: target.type, code: `(${widthOf(target.type)}.const 1)` }
        : this.value(node.value, target.type);
      const current = { type: target.type, code: `(${target.load})` };
      const next = node.op ? this.operation(node.op, current, value) : value;
      this.line(`(${target.store} ${next.code})`);
      return;
    }

    const call = kind === 'return' ? node.value : node.target;
    if (call?.kind === 'call') {
      const helper = this.layout.functions.get(call.name);
      if (this.layout.helpers.has(helper)) return this.inline(helper, call.args, kind === 'return');
    }

    if (kind === 'return') {
      const value = node.value && this.expression(node.value);
      this.fn.result ??= value?.type ?? 'void';
      if (!value) {
        if (this.fn.result !== 'void') fail(at, 'Missing return value');
        this.line('(return)');
        return;
      }

      requireType(node, value, this.fn.result);
      if (value.type === 'void') {
        this.line(value.code);
        this.line('(return)');
      } else {
        this.line(tail ? value.code : `(return ${value.code})`);
      }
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

  inline(helper, args, tail) {
    const inner = new FunctionEmitter(this.layout);
    inner.fn = helper;
    inner.prefix = helper.name + '.';
    if (tail) inner.shared = this.helperLocals;

    inner.depth = this.depth;
    inner.nextId = this.nextId;
    inner.resolveResult = this.resolveResult;

    for (const [index, param] of helper.params.entries()) {
      const local = this.locals.get(args[index].name);
      if (!local) fail(args[index].at, `Unknown variable '${args[index].name}'`);
      requireType(args[index], local, param.type);
      define(inner.locals, param, { type: param.type, id: local.id });
    }

    for (const statement of helper.body) inner.statement(statement);
    if (tail && helper.body.at(-1)?.kind !== 'return') inner.line('(return)');

    this.nextId = inner.nextId;
    this.declarations.push(...inner.declarations);
    this.lines.push(...inner.lines);
  }

  capture(value) {
    const name = `$__tmp.${this.nextId++}`;
    this.declarations.push(`    (local ${name} ${widthOf(value.type)})`);
    this.line(`(local.set ${name} ${value.code})`);
    return { type: value.type, code: `(local.get ${name})` };
  }

  declareLocal(name, id, width) {
    const key = `${name}.${width}`;
    if (this.shared && !this.usedSlots.has(key)) {
      this.usedSlots.add(key);
      if (this.shared.has(key)) return this.shared.get(key);
      this.shared.set(key, id);
    }

    this.declarations.push(`    (local $${id} ${width})`);
    return id;
  }

  local(binding, name = this.prefix + binding.name) {
    const value = binding.value && this.value(binding.value, binding.type);
    const type = binding.type ?? value.type;
    this.layout.checkType({ at: binding.at, type });

    const id = this.declareLocal(binding.name, name, widthOf(type));
    define(this.locals, binding, { type, id });
    if (value) this.line(`(local.set $${id} ${value.code})`);
  }

  branch(node) {
    const [first] = node.yes;
    const helper = first?.value?.kind === 'call' && this.layout.functions.get(first.value.name);
    if (!node.no && node.test.op === '||' && node.yes.length === 1 && !this.layout.helpers.has(helper) &&
        ['return', 'break', 'continue', 'trap'].includes(node.yes[0].kind)) {
      this.branch({ ...node, test: node.test.left });
      return this.branch({ ...node, test: node.test.right });
    }
    if (!node.no && node.test.op === '&&') {
      const inner = { ...node, test: node.test.right };
      return this.branch({ ...node, test: node.test.left, yes: [inner], single: false });
    }
    const test = this.value(node.test, 'i32');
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

  scope({ kind, label, body, test, init, step }) {
    const id = this.nextId++;
    const shadowed = new Map();
    if (init?.kind === 'let') {
      for (const binding of init.bindings) {
        const { name } = binding;
        if (shadowed.has(name)) fail(binding.at, `Duplicate name '${name}'`);
        shadowed.set(name, this.locals.get(name));
        this.locals.delete(name);
        this.local(binding, `${name}.for${id}`);
      }
    } else if (init) {
      this.statement(init);
    }
    const exit = kind === 'do' ? null : `$exit${id}`;
    const start = kind === 'block' ? null : `$start${id}`;
    const update = step ? `$update${id}` : start;
    const scope = { label, break: exit, continue: update };
    this.scopes.push(scope);

    if (kind === 'block' || kind === 'do') {
      this.group(start ? `loop ${start}` : `block ${exit}`, body);
    } else {
      this.line(`(block ${exit}`);
      this.depth++;
      this.line(`(loop ${start}`);
      this.depth++;
      if (test) {
        const inverseOp = test.kind === 'binary' && inverse[test.op];
        const guard = inverseOp
          ? { ...test, op: inverseOp }
          : { kind: 'unary', op: '!', value: test, at: test.at };
        this.line(`(br_if ${exit} ${this.value(guard, 'i32').code})`);
      }

      const first = this.lines.length;
      for (const statement of body) this.statement(statement);
      if (step) {
        if (scope.hasContinue) this.wrap(first, update);
        this.statement(step);
      }
      this.line(`(br ${start})`);
      this.depth--;
      this.line(')');
      this.depth--;
      this.line(')');
    }

    this.scopes.pop();
    for (const [name, previous] of shadowed) {
      if (previous) this.locals.set(name, previous);
      else this.locals.delete(name);
    }
  }

  wrap(first, label) {
    const body = this.lines.splice(first);
    this.line(`(block ${label}`);
    for (const line of body) this.lines.push('  ' + line);
    this.line(')');
  }

  jump({ at, label, kind }, condition) {
    const scope = this.scopes.findLast(item => label ? item.label === label : item[kind]);
    const target = scope?.[kind];
    if (!target) fail(at, `Invalid ${kind} target${label ? ' ' + label : ''}`);
    if (kind === 'break') scope.hasBreak = true;
    else scope.hasContinue = true;
    this.line(condition ? `(br_if ${target} ${condition})` : `(br ${target})`);
  }

  dispatch({ test, cases, fallback }) {
    let index = this.value(test, 'i32');
    const scope = { break: `$endSwitch${this.nextId++}` };
    const first = this.lines.length;
    this.scopes.push(scope);
    const targets = new Map();
    const labels = cases.map(({ keys }) => {
      const label = `$case${this.nextId++}`;
      for (const key of keys) {
        const value = this.layout.constant(key) | 0;
        if (targets.has(value)) fail(key.at, `Duplicate switch case ${value}`);
        targets.set(value, label);
      }
      return label;
    });
    const otherwise = `$default${this.nextId++}`;
    labels.push(otherwise);

    const terminal = cases.every(item => ['return', 'trap'].includes(item.body.at(-1)?.kind));
    if (terminal && test.kind === 'name' && !fallback.length) {
      for (const item of cases) {
        const tests = item.keys.map(key => `(i32.eq ${index.code} (i32.const ${this.layout.constant(key)}))`);
        this.line(`(if ${anyOf(tests)}`);
        this.depth++;
        this.group('then', item.body);
        this.depth--;
        this.line(')');
      }
      this.scopes.pop();
      if (scope.hasBreak) this.wrap(first, scope.break);
      return;
    }

    for (const label of [...labels].reverse()) {
      this.line(`(block ${label}`);
      this.depth++;
    }

    const dense = [...targets.keys()].every(key => key >= 0 && key < targets.size);
    if (dense && targets.size) {
      const table = Array.from({ length: targets.size }, (_, i) => targets.get(i));
      this.line(`(br_table ${table.join(' ')} ${otherwise} ${index.code})`);
    } else {
      if (!targets.size) this.line(`(drop ${index.code})`);
      else if (targets.size > 1) index = this.capture(index);
      for (const [value, label] of targets) {
        this.line(`(br_if ${label} (i32.eq ${index.code} (i32.const ${value})))`);
      }
      this.line(`(br ${otherwise})`);
    }

    for (const body of [...cases.map(item => item.body), fallback]) {
      this.depth--;
      this.line(')');
      for (const statement of body) this.statement(statement);
    }
    this.scopes.pop();
    if (scope.hasBreak) this.wrap(first, scope.break);
  }
}
