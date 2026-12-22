const tokenPattern = /\s+|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])'|(?:0x[\da-fA-F]+|\d+)n?|[a-zA-Z_]\w*|->|\+\+|--|&&|\|\||(?:>>>|<<|>>|[/%]u|[+*/%&|^\-])=|>>>|>>|<<|==|!=|[<>]=?u\b|>=|<=|[/%]u\b|./gu;
const assignments = new Set([
  '=', '+=', '-=', '*=', '/=', '%=', '/u=', '%u=', '>>=', '>>>=', '<<=', '&=', '|=', '^='
]);

const precedence = new Map([
  ['||', 0], ['&&', 1], ['|', 2], ['^', 3], ['&', 4],
  ['==', 5], ['!=', 5],
  ['<', 6], ['<=', 6], ['>', 6], ['>=', 6],
  ['<u', 6], ['<=u', 6], ['>u', 6], ['>=u', 6],
  ['<<', 7], ['>>', 7], ['>>>', 7],
  ['+', 8], ['-', 8],
  ['*', 9], ['/', 9], ['%', 9], ['/u', 9], ['%u', 9]
]);

export function fail(at, message) {
  throw new SyntaxError(`${at.file}:${at.line}:${at.column}: ${message}`);
}

function tokenize(file, source) {
  const tokens = [];
  const lines = source.split('\n');

  for (const [index, line] of lines.entries()) {
    for (const match of line.matchAll(tokenPattern)) {
      const text = match[0];
      if (!text.trim()) continue;
      tokens.push({ text, file, line: index + 1, column: match.index + 1 });
    }
  }

  tokens.push({ text: '<end>', file, line: lines.length, column: lines.at(-1).length + 1 });
  return tokens;
}

export function parse(file, source) {
  const parser = new Parser(tokenize(file, source));
  const declarations = [];
  while (parser.text !== '<end>') {
    const item = parser.declaration();
    if (Array.isArray(item)) declarations.push(...item);
    else declarations.push(item);
  }
  return declarations;
}

class Parser {
  index = 0;

  constructor(tokens) {
    this.tokens = tokens;
  }

  get token() {
    return this.tokens[this.index];
  }

  get text() {
    return this.token.text;
  }

  take(text) {
    if (this.text !== text) return false;
    this.index++;
    return true;
  }

  expect(text) {
    if (!this.take(text)) fail(this.token, `Expected '${text}', got '${this.text}'`);
  }

  identifier() {
    if (!/^[a-zA-Z_]\w*$/.test(this.text)) fail(this.token, 'Expected a name');
    return this.tokens[this.index++].text;
  }

  endStatement() {
    if (this.text === '}' || this.text === '<end>' || this.take(';')) return;
    if (this.token.line === this.tokens[this.index - 1].line) this.expect(';');
  }

  list(end, read) {
    const items = [];
    while (this.text !== end) {
      items.push(read());
      if (!this.take(',')) break;
    }
    this.expect(end);
    return items;
  }

  binding() {
    const at = this.token;
    const name = this.identifier();
    this.expect(':');
    return { at, name, type: this.identifier() };
  }

  enumColumn() {
    const at = this.token;
    const kind = this.identifier();
    if (kind !== 'strings' && kind !== 'bytes') fail(at, 'Expected strings or bytes');
    return { at, kind, name: this.identifier() };
  }

  enumeration(at, flags) {
    const name = !flags && this.text === '{' ? null : this.identifier();
    const columns = name && !flags && this.take('(') ? this.list(')', () => this.enumColumn()) : [];
    const items = [];
    this.expect('{');
    while (!this.take('}')) {
      const at = this.token;
      if (flags && items.length >= 32) fail(at, 'Flags must fit in an i32');
      const member = this.identifier();
      const value = !flags && this.take('=') ? this.expression() : null;
      const values = this.take('(') ? this.list(')', () => this.expression()) : [];
      if (values.length > columns.length) fail(at, `Too many values for '${member}'`);
      items.push({ at, name: member, value, values });
      this.take(',');
    }
    return { at, kind: 'enum', name, columns, items, flags };
  }

  declaration() {
    const at = this.token;
    const exported = this.take('export');
    if (exported && this.text !== 'fn') fail(at, 'Only functions can be exported');
    const kind = this.identifier();

    if (kind === 'enum' || kind === 'flags') return this.enumeration(at, kind === 'flags');

    const name = this.identifier();
    if (kind === 'fn') {
      if (this.take('.')) return this.function(at, this.identifier(), exported, name);
      return this.function(at, name, exported);
    }

    if (kind === 'struct') {
      const fields = [];
      const methods = [];
      this.expect('{');
      while (!this.take('}')) {
        if (this.text === 'fn' && this.tokens[this.index + 1].text !== ':') {
          const method = this.tokens[this.index++];
          methods.push(this.function(method, this.identifier(), false, name));
        } else {
          fields.push(this.binding());
          if (!this.take(',')) this.endStatement();
        }
      }
      return [{ at, kind, name, fields }, ...methods];
    }

    if (kind === 'const' || kind === 'global') {
      const items = [];
      let key = name;
      let location = at;
      while (true) {
        const type = kind === 'global' && this.take(':') ? this.identifier() : null;
        let value;
        if (this.take('=')) {
          value = this.expression();
        } else {
          if (!type) fail(location, 'Expected a type or initializer');
          value = { kind: 'literal', text: type === 'i64' ? '0n' : '0', at: location };
        }
        items.push({ at: location, kind, name: key, type, value });
        if (!this.take(',')) break;
        location = this.token;
        key = this.identifier();
      }
      this.endStatement();
      return items;
    }

    if (['bytes', 'strings', 'region'].includes(kind)) {
      this.expect('[');
      const length = this.expression();
      this.expect(']');
      if (kind === 'region') {
        this.endStatement();
        return { at, kind, name, length };
      }

      this.expect('{');
      const entries = this.list('}', () => {
        const key = this.expression();
        this.expect(':');
        return { key, value: this.expression() };
      });
      return { at, kind, name, length, entries };
    }

    fail(at, `Unknown declaration '${kind}'`);
  }

  function(at, name, exported, owner) {
    this.expect('(');
    const params = this.list(')', () => this.binding());
    if (owner) {
      params.unshift({ name: 'self', type: owner, at });
      name = owner + '.' + name;
    }
    const result = this.take('->') ? this.identifier() : null;
    let body;
    if (this.take('=')) {
      body = [{ at, kind: 'return', value: this.expression() }];
      this.endStatement();
    } else {
      body = this.body();
    }
    return { at, kind: 'fn', name, owner, exported, params, result, body };
  }

  branch() {
    return this.text === '{' ? this.body() : [this.statement()];
  }

  body() {
    this.expect('{');
    const body = [];
    while (!this.take('}')) body.push(this.statement());
    return body;
  }

  condition() {
    this.expect('(');
    const test = this.expression();
    this.expect(')');
    return test;
  }

  statement() {
    const at = this.token;
    const kind = this.text;

    if (this.take('if')) {
      const test = this.condition();
      const single = this.text !== '{';
      const yes = this.branch();
      let no = null;
      if (this.take('else')) no = this.branch();
      return { at, kind, test, single, yes, no };
    }

    if (this.take('switch')) {
      const test = this.condition();
      const cases = [];
      this.expect('{');
      while (this.take('case')) {
        const keys = this.list(':', () => this.expression());
        if (!keys.length) fail(at, 'Expected a case value');
        const body = [];
        while (!['case', 'default', '}'].includes(this.text)) body.push(this.statement());
        cases.push({ keys, body });
      }

      const fallback = [];
      if (this.take('default')) {
        this.expect(':');
        while (this.text !== '}') fallback.push(this.statement());
      }
      this.expect('}');
      return { at, kind, test, cases, fallback };
    }

    if (this.take('for')) {
      this.expect('(');
      const init = this.text === ';' ? null : this.simple();
      this.expect(';');
      const test = this.text === ';' ? null : this.expression();
      this.expect(';');
      const step = this.text === ')' ? null : this.simple();
      if (step?.kind === 'let') fail(step.at, 'Unexpected declaration in for update');
      this.expect(')');
      return { at, kind, init, test, step, body: this.branch() };
    }

    if (this.take('while')) {
      const test = this.condition();
      return { at, kind, test, body: this.branch() };
    }

    if (['block', 'loop', 'do'].includes(kind) && this.tokens[this.index + 1].text !== '(') {
      this.index++;
      const label = this.text === '{' ? null : this.identifier();
      return { at, kind, label, body: this.body() };
    }

    if (this.take('break') || this.take('continue')) {
      const label = /^[a-zA-Z_]/.test(this.text) && this.token.line === at.line ? this.identifier() : null;
      this.endStatement();
      return { at, kind, label };
    }

    if (this.take('return') || this.take('discard') || this.take('trap')) {
      const empty = kind === 'trap' || this.text === ';' || this.text === '}' ||
        (kind === 'return' && this.token.line !== at.line);
      const value = empty ? null : this.expression();
      this.endStatement();
      return { at, kind, value };
    }

    const node = this.simple();
    this.endStatement();
    return node;
  }

  simple() {
    const at = this.token;
    const kind = this.text;

    if (this.take('let')) {
      const bindings = [];
      do {
        const at = this.token;
        const name = this.identifier();
        const type = this.take(':') ? this.identifier() : null;
        const value = this.take('=') ? this.expression() : null;
        if (!type && !value) fail(at, 'Expected a local type or initializer');
        bindings.push({ at, name, type, value });
      } while (this.take(','));
      return { at, kind, bindings };
    }

    const prefix = this.take('++') || this.take('--');
    const target = this.expression();
    if (prefix || this.take('++') || this.take('--')) {
      const update = prefix ? kind : this.tokens[this.index - 1].text;
      return { at, kind: 'assign', target, op: update[0], increment: true };
    }
    if (!assignments.has(this.text)) return { at, kind: 'expression', target };
    const op = this.tokens[this.index++].text.slice(0, -1);
    return { at, kind: 'assign', target, op, value: this.expression() };
  }

  expression(minimum = 0) {
    let left = this.primary();

    while (precedence.get(this.text) >= minimum) {
      const at = this.token;
      const op = this.text;
      this.index++;
      const right = this.expression(precedence.get(op) + 1);
      left = { at, kind: 'binary', op, left, right };
    }

    if (minimum === 0 && this.take('?')) {
      const yes = this.expression();
      this.expect(':');
      return { at: left.at, kind: 'choose', test: left, yes, no: this.expression() };
    }
    return left;
  }

  primary() {
    const at = this.token;
    const text = this.text;
    let node;

    if (this.take('!') || this.take('-') || this.take('~') || this.take('+')) {
      return { at, kind: 'unary', op: text, value: this.primary() };
    }

    if (text.startsWith('"') || text.startsWith("'") || /^\d/.test(text)) {
      this.index++;
      return { at, kind: 'literal', text };
    }

    if (text === '(') {
      node = this.condition();
    } else {
      const global = this.take('@');
      let name = this.identifier();
      if (name === 'memory' && this.take('.')) name += '.' + this.identifier();

      if (!global && this.take('(')) {
        const args = this.list(')', () => this.expression());
        node = { at, kind: 'call', name, args };
      } else {
        node = { at, kind: 'name', global, name };
      }
    }

    while (this.take('.')) {
      const name = this.identifier();
      if (this.take('(')) {
        const args = this.list(')', () => this.expression());
        node = { at, kind: 'method', receiver: node, name, args };
      } else {
        node = { at, kind: 'field', target: node, name };
      }
    }
    return node;
  }
}
