import { fail } from './parse.mjs';

const storage = new Map([
  ['u8', { width: 1, load: 'i32.load8_u', store: 'i32.store8' }],
  ['u16', { width: 2, load: 'i32.load16_u', store: 'i32.store16' }],
  ['i32', { width: 4, load: 'i32.load', store: 'i32.store' }],
  ['i64', { width: 8, load: 'i64.load', store: 'i64.store' }]
]);

const escapes = { n: 10, r: 13, t: 9, '0': 0, '\\': 92, "'": 39, '"': 34 };

export function align(offset, width) {
  return Math.ceil(offset / width) * width;
}

export function define(map, item, value) {
  if (map.has(item.name)) fail(item.at, `Duplicate name '${item.name}'`);
  map.set(item.name, value);
}

export function widthOf(type) {
  if (type === 'void' || type === 'i64') return type;
  return 'i32';
}

export function character({ at, text }) {
  const body = text.slice(1, -1);
  if (!body) fail(at, 'Expected a character');
  if (body[0] !== '\\') return body.codePointAt(0);
  if (!Object.hasOwn(escapes, body[1])) fail(at, 'Unknown character escape');
  return escapes[body[1]];
}

export function stringValue({ at, text }) {
  if (text?.startsWith('"')) {
    try {
      return JSON.parse(text);
    } catch {
      fail(at, 'Invalid string literal');
    }
  }
  fail(at, 'Expected a string literal');
}

function walk(node, visit, parent) {
  if (!node || typeof node !== 'object') return;
  if (node.kind) visit(node, parent);
  for (const [key, child] of Object.entries(node)) {
    if (key !== 'at') walk(child, visit, node);
  }
}

function canInline(fn, caller, call, tail) {
  if (fn.exported || fn.owner || !fn.result) return false;
  if (fn.at.file !== caller.at.file || fn.at.line <= caller.at.line) return false;
  if (call.args.length !== fn.params.length) return false;

  if (tail) {
    if (fn.result !== caller.result) return false;
    return fn.result === 'void' || fn.body.at(-1)?.kind === 'return';
  }

  if (fn.result !== 'void') return false;
  let safe = true;
  walk(fn.body, node => {
    if (node.kind === 'return') safe = false;
    if (node.kind === 'let' && node.bindings.some(binding => !binding.value)) safe = false;
    if (node.kind !== 'assign' || node.target.kind !== 'name') return;
    if (fn.params.some(param => param.name === node.target.name)) safe = false;
  });
  return safe;
}

function inlineHelpers(layout) {
  const uses = new Map();
  for (const caller of layout.functions.values()) {
    walk(caller.body, (call, parent) => {
      if (call.kind !== 'call') return;
      const fn = layout.functions.get(call.name);
      if (!fn) return;
      const tail = parent.kind === 'return';
      const direct = tail || parent.kind === 'expression';
      uses.set(fn, direct && !uses.has(fn) ? { caller, call, tail } : null);
    });
  }

  const helpers = new Set();
  for (const [fn, use] of uses) {
    if (!use || layout.structs.has(fn.name) || ['sizeof', 'select'].includes(fn.name)) continue;
    const { caller, call, tail } = use;
    if (!canInline(fn, caller, call, tail)) continue;

    const names = new Set();
    for (const arg of call.args) {
      if (arg.kind !== 'name' || arg.global) break;
      if (layout.globals.has(arg.name) || layout.constants.has(arg.name)) break;
      names.add(arg.name);
    }
    if (names.size === call.args.length) helpers.add(fn);
  }
  return helpers;
}

export class Layout {
  constants = new Map();
  enums = new Map();
  structs = new Map();
  functions = new Map();
  globals = new Map([['heap_base', 'ptr']]);
  segments = [];
  strings = new Map();
  offset = 1024;

  constructor(declarations) {
    for (const item of declarations) {
      if (item.kind === 'struct') define(this.structs, item, { fields: new Map() });
      if (item.kind === 'enum' && item.name) define(this.enums, item, new Map());
      if (item.kind === 'fn') define(this.functions, item, item);
      if (item.kind === 'global') {
        const value = item.value.kind === 'unary' ? item.value.value : item.value;
        item.type ??= value.text?.endsWith('n') ? 'i64' : 'i32';
        define(this.globals, item, item.type);
      }
    }

    for (const item of declarations) {
      if (item.kind === 'struct') this.layoutStruct(item);
      if (item.kind === 'const') define(this.constants, item, this.constant(item.value));
      if (item.kind === 'enum') this.layoutEnum(item);
      if (item.kind === 'bytes' || item.kind === 'strings') {
        const entries = item.entries.map(({ key, value }) => [this.constant(key), value]);
        define(this.constants, item, this.table(item, this.length(item), entries));
      }
      if (item.kind === 'global') this.checkType(item);
      if (item.kind === 'fn') {
        for (const param of item.params) this.checkType(param);
        if (item.owner && !this.structs.has(item.owner)) fail(item.at, `Unknown struct '${item.owner}'`);
        if (item.result && item.result !== 'void') this.checkType({ at: item.at, type: item.result });
      }
    }

    this.helpers = inlineHelpers(this);
    for (const item of declarations) {
      if (item.kind === 'fn' && !this.helpers.has(item)) this.collectStrings(item);
      if (item.kind === 'global') this.collectStrings(item);
    }

    for (const item of declarations) {
      if (item.kind !== 'region') continue;
      this.offset = align(this.offset, 16);
      define(this.constants, item, this.offset);
      this.offset += this.length(item);
    }

    this.heapBase = align(this.offset, 16);
    if (this.heapBase > 2 ** 32 - 1024 * 1024) {
      throw new RangeError('Data exceeds the WebAssembly address space');
    }
    this.pages = Math.ceil((this.heapBase + 1024 * 1024) / 65_536);
  }

  checkType({ type, at }) {
    if (type === 'ptr' || storage.has(type) || this.structs.has(type) || this.enums.has(type)) return;
    fail(at, `Unknown type '${type}'`);
  }

  layoutStruct(item) {
    const struct = this.structs.get(item.name);
    let offset = 0;
    let alignment = 4;

    for (const field of item.fields) {
      this.checkType(field);
      const spec = storage.get(field.type) ?? storage.get('i32');
      alignment = Math.max(alignment, spec.width);
      offset = align(offset, spec.width);
      define(struct.fields, field, { ...spec, type: field.type, offset });
      offset += spec.width;
    }
    struct.size = align(offset, alignment);
  }

  layoutEnum(declaration) {
    const { name, items, columns } = declaration;
    const members = name ? this.enums.get(name) : this.constants;
    if (this.structs.has(name)) fail(declaration.at, `Duplicate type '${name}'`);

    let next = 0;
    let count = 0;
    const entries = columns.map(() => []);
    const used = new Set();
    for (const item of items) {
      if (item.value) next = this.constant(item.value);
      if (columns.length && (used.has(next) || next < 0 || next >= 2 ** 32 - 1)) {
        fail(item.at, `Invalid or duplicate table index ${next}`);
      }
      define(members, item, declaration.flags ? 1 << next : next);
      used.add(next);
      item.values.forEach((value, i) => entries[i].push([next, value]));
      count = Math.max(count, ++next);
    }
    if (!name) return;
    define(members, { at: declaration.at, name: 'count' }, count);
    columns.forEach((column, i) => {
      define(members, column, this.table(column, count, entries[i]));
    });
  }

  length(item) {
    const length = this.constant(item.length);
    if (!Number.isSafeInteger(length) || length < 0 || length >= 2 ** 32) {
      fail(item.at, 'Invalid memory length');
    }
    return length;
  }

  table(item, length, entries) {
    const width = item.kind === 'bytes' ? 1 : 4;
    if (length * width >= 2 ** 32) fail(item.at, 'Table exceeds the WebAssembly address space');
    const bytes = Buffer.alloc(length * width);

    for (const [index, value] of entries) {
      if (index < 0 || index >= length) fail(value.at, `Index outside table '${item.name}'`);

      if (width === 1) {
        const byte = this.constant(value);
        if (byte < 0 || byte > 255) fail(value.at, 'Byte outside 0..255');
        bytes[index] = byte;
      } else {
        const address = this.intern(stringValue(value));
        bytes.writeUInt32LE(address, index * width);
      }
    }

    return this.addSegment(bytes, 4);
  }

  addSegment(bytes, alignment) {
    const address = align(this.offset, alignment);
    this.segments.push({ address, bytes });
    this.offset = address + bytes.length;
    return address;
  }

  intern(value) {
    if (!this.strings.has(value)) {
      const bytes = Buffer.from(value + '\0', 'utf8');
      this.strings.set(value, this.addSegment(bytes, 1));
    }
    return this.strings.get(value);
  }

  collectStrings(node) {
    if (node.kind === 'call') {
      const fn = this.functions.get(node.name);
      if (this.helpers.has(fn)) return this.collectStrings(fn);
    }
    if (node.kind === 'literal' && node.text.startsWith('"')) {
      this.intern(stringValue(node));
      return;
    }
    for (const value of Object.values(node)) {
      if (Array.isArray(value)) {
        for (const child of value) this.collectStrings(child);
      } else if (value && typeof value === 'object' && !value.file) {
        this.collectStrings(value);
      }
    }
  }

  field(type, node) {
    const field = this.structs.get(type)?.fields.get(node.name);
    if (!field) fail(node.at, `No field '${node.name}' on '${type}'`);
    return field;
  }

  constant(node) {
    const { at, kind, name, text } = node;

    if (kind === 'literal') {
      if (text[0] === "'") return character(node);
      if (/^\d/.test(text) && !text.endsWith('n')) return Number(text);
    }

    if (kind === 'name' && this.constants.has(name)) return this.constants.get(name);
    if (kind === 'field') {
      const owner = node.target.name;
      const members = this.enums.get(owner);
      if (!members) return this.field(owner, node).offset;
      if (!members.has(name)) fail(at, `Unknown enum member '${owner}.${name}'`);
      return members.get(name);
    }
    if (kind === 'call' && name === 'sizeof' && node.args.length === 1) {
      const type = node.args[0].name;
      const struct = this.structs.get(type);
      if (struct?.size === undefined) fail(at, `Unknown layout '${type}'`);
      return struct.size;
    }

    if (kind === 'unary' && node.op === '-') return -this.constant(node.value);
    if (kind === 'binary') {
      const left = this.constant(node.left);
      const right = this.constant(node.right);
      if (node.op === '+') return left + right;
      if (node.op === '-') return left - right;
      if (node.op === '*') return left * right;
      if (node.op === '|') return left | right;
      if (node.op === '&') return left & right;
      if (node.op === '<<') return left << right;
    }

    fail(at, 'Expected an i32 constant');
  }
}
