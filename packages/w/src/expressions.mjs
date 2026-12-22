import { fail } from './parse.mjs';
import { character, stringValue, widthOf } from './layout.mjs';

const operators = {
  '+': 'add', '-': 'sub', '*': 'mul',
  '/': 'div_s', '/u': 'div_u', '%': 'rem_s', '%u': 'rem_u',
  '&': 'and', '|': 'or', '^': 'xor',
  '<<': 'shl', '>>': 'shr_s', '>>>': 'shr_u',
  '==': 'eq', '!=': 'ne',
  '<': 'lt_s', '<=': 'le_s', '>': 'gt_s', '>=': 'ge_s',
  '<u': 'lt_u', '<=u': 'le_u', '>u': 'gt_u', '>=u': 'ge_u'
};

const builtins = new Map([
  ['wrap', ['i32.wrap_i64', 'i32', 'i64']],
  ['extend', ['i64.extend_i32_s', 'i64', 'i32']],
  ['extendU', ['i64.extend_i32_u', 'i64', 'i32']],
  ['memory.size', ['memory.size', 'i32']],
  ['memory.grow', ['memory.grow', 'i32', 'i32']],
  ['memory.copy', ['memory.copy', 'void', 'ptr', 'ptr', 'i32']],
  ['memory.fill', ['memory.fill', 'void', 'ptr', 'i32', 'i32']],
  ['load8', ['i32.load8_u', 'i32', 'ptr']],
  ['load16', ['i32.load16_u', 'i32', 'ptr']],
  ['load32', ['i32.load', 'i32', 'ptr']],
  ['load64', ['i64.load', 'i64', 'ptr']],
  ['store8', ['i32.store8', 'void', 'ptr', 'i32']],
  ['store16', ['i32.store16', 'void', 'ptr', 'i32']],
  ['store32', ['i32.store', 'void', 'ptr', 'i32']],
  ['store64', ['i64.store', 'void', 'ptr', 'i64']]
]);

export function requireType(node, value, expected) {
  if (widthOf(value.type) !== widthOf(expected)) {
    fail(node.at, `Expected ${expected}, got ${value.type}`);
  }
  return value;
}

function integer(value, type = 'i32') {
  return { type, code: `(${type}.const ${value})` };
}

function literal(layout, node) {
  const { text } = node;
  if (text[0] === "'") return integer(character(node));
  if (text[0] === '"') return integer(layout.strings.get(stringValue(node)));
  if (text.endsWith('n')) return integer(text.slice(0, -1), 'i64');
  return integer(text);
}

function conditionalType(left, right) {
  if (left.code === '(i32.const 0)') return right.type;
  return left.type;
}

export class Expressions {
  locals = new Map();

  constructor(layout) {
    this.layout = layout;
  }

  reference(node, update = false) {
    if (node.kind === 'name') {
      const { name } = node;
      const local = !node.global && this.locals.get(name);
      const type = local ? local.type : this.layout.globals.get(name);
      if (!type) fail(node.at, `Unknown variable '${name}'`);

      const scope = local ? 'local' : 'global';
      const id = local ? local.id : name;
      return { type, load: `${scope}.get $${id}`, store: `${scope}.set $${id}` };
    }

    if (node.kind !== 'field') fail(node.at, 'Expected an assignable variable or field');
    let target = this.value(node.target);
    const { type, offset, load, store } = this.layout.field(target.type, node);
    if (update && node.target.kind !== 'name') target = this.capture(target);
    const address = `offset=${offset} ${target.code}`;
    return { type, load: `${load} ${address}`, store: `${store} ${address}` };
  }

  value(node, expected) {
    const value = this.expression(node);
    if (value.type === 'void') fail(node.at, 'Expected a value, got a void call');
    if (expected) requireType(node, value, expected);
    return value;
  }

  expression(node) {
    const { kind, name } = node;
    if (kind === 'literal') return literal(this.layout, node);
    if (kind === 'call') return this.call(node);
    if (kind === 'method') {
      const receiver = this.value(node.receiver);
      const method = this.layout.functions.get(`${receiver.type}.${name}`);
      if (!method) fail(node.at, `No method '${name}' on '${receiver.type}'`);
      return this.invoke(node, method, [receiver, ...this.arguments(node.args)]);
    }
    if (kind === 'binary') return this.binary(node);

    if (kind === 'unary') {
      const value = this.value(node.value);
      const type = widthOf(value.type);
      if (node.op === '+') return value;
      if (node.op === '~') return { type, code: `(${type}.xor ${value.code} (${type}.const -1))` };
      if (node.op === '!') return { type: 'i32', code: `(${type}.eqz ${value.code})` };
      if (node.value.kind === 'literal' && /^\d/.test(node.value.text)) {
        return integer('-' + node.value.text.replace(/n$/, ''), type);
      }
      return { type, code: `(${type}.sub (${type}.const 0) ${value.code})` };
    }

    if (kind === 'choose') {
      const test = this.value(node.test, 'i32');
      const yes = this.value(node.yes);
      const no = this.value(node.no, yes.type);
      const type = widthOf(yes.type);
      const code = `(if (result ${type}) ${test.code} (then ${yes.code}) (else ${no.code}))`;
      return { type: conditionalType(yes, no), code };
    }

    if (kind === 'name' && !node.global && !this.locals.has(name) && this.layout.constants.has(name)) {
      return integer(this.layout.constants.get(name));
    }
    if (kind === 'field' && node.target.kind === 'name' &&
        (this.layout.structs.has(node.target.name) || this.layout.enums.has(node.target.name))) {
      return integer(this.layout.constant(node));
    }

    const ref = this.reference(node);
    return { type: ref.type, code: `(${ref.load})` };
  }

  binary(node) {
    const left = this.value(node.left);
    const right = this.value(node.right, left.type);
    if (node.op === '&&' || node.op === '||') {
      requireType(node, left, 'i32');
      const truth = `(i32.ne ${right.code} (i32.const 0))`;
      const yes = node.op === '&&' ? truth : '(i32.const 1)';
      const no = node.op === '||' ? truth : '(i32.const 0)';
      return { type: 'i32', code: `(if (result i32) ${left.code} (then ${yes}) (else ${no}))` };
    }
    return this.operation(node.op, left, right);
  }

  operation(operator, left, right) {
    const width = widthOf(left.type);
    const op = operators[operator];
    const type = /^(eq|ne|lt|gt|le|ge)/.test(op) ? 'i32' : width;
    return { type, code: `(${width}.${op} ${left.code} ${right.code})` };
  }

  arguments(nodes) {
    const args = [];
    for (const node of nodes) {
      if (node.kind === 'call' && node.name === 'lit') {
        if (node.args.length !== 1) fail(node.at, 'lit expects one string');
        const value = stringValue(node.args[0]);
        args.push(integer(this.layout.strings.get(value)), integer(Buffer.byteLength(value)));
      } else {
        args.push(this.value(node));
      }
    }
    return args;
  }

  call(node) {
    const { name, at } = node;
    if (name === 'sizeof') return integer(this.layout.constant(node));

    if (this.layout.structs.has(name)) {
      if (node.args.length !== 1) fail(at, `${name} expects one pointer`);
      return { type: name, code: this.value(node.args[0], 'ptr').code };
    }

    if (name === 'select') {
      if (node.args.length !== 3) fail(at, 'select expects two values and a condition');
      const yes = this.value(node.args[0]);
      const no = this.value(node.args[1], yes.type);
      const test = this.value(node.args[2], 'i32');
      return { type: conditionalType(yes, no), code: `(select ${yes.code} ${no.code} ${test.code})` };
    }

    const fn = this.layout.functions.get(name);
    const signature = builtins.get(name);
    if (!fn && !signature) fail(at, `Unknown function '${name}'`);

    if (fn) return this.invoke(node, fn, this.arguments(node.args));
    let [instruction, type, ...params] = signature;

    let operands = node.args;
    if (/^(load|store)/.test(name) && operands.length === params.length + 1) {
      const offset = this.layout.constant(operands.at(-1));
      if (offset < 0 || offset >= 2 ** 32) fail(at, 'Invalid memory offset');
      instruction += ` offset=${offset}`;
      operands = operands.slice(0, -1);
    }

    const args = this.arguments(operands);
    if (args.length !== params.length) {
      fail(at, `${name} expects ${params.length} arguments, got ${args.length}`);
    }
    args.forEach((arg, index) => requireType(node, arg, params[index]));

    const code = [instruction, ...args.map(arg => arg.code)].join(' ');
    return { type, code: `(${code})` };
  }

  invoke(node, fn, args) {
    const { name, params } = fn;
    if (args.length !== params.length) {
      fail(node.at, `${name} expects ${params.length} arguments, got ${args.length}`);
    }
    args.forEach((arg, index) => requireType(node, arg, params[index].type));

    if (!fn.result && !this.resolveResult) fail(node.at, 'Expected a constant initializer');
    let type = fn.result ?? this.resolveResult(fn);
    const [size] = node.args;
    if (type === 'ptr' && (name === 'alloc' || name === 'zalloc') &&
        size?.kind === 'call' && size.name === 'sizeof') {
      type = size.args[0].name;
    }

    const call = [`call $${name}`, ...args.map(arg => arg.code)].join(' ');
    return { type, code: `(${call})` };
  }
}
