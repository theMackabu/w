const tokenPattern = /\s+|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])'|(?:0x[\da-fA-F]+|\d+)n?|[a-zA-Z_]\w*|->|>>>|>>|<<|==|!=|[<>]=?u\b|>=|<=|[/%]u\b|./gu;
const precedence = new Map([
  ['|', 2], ['^', 3], ['&', 4],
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
  while (parser.text !== '<end>') declarations.push(parser.declaration());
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

  declaration() {
    const at = this.token;
    const exported = this.take('export');
    if (exported && this.text !== 'fn') fail(at, 'Only functions can be exported');
    const kind = this.identifier();

    if (kind === 'enum') {
      this.expect('{');
      const items = this.list('}', () => {
        const at = this.token;
        const name = this.identifier();
        const value = this.take('=') ? this.expression() : null;
        return { at, name, value };
      });
      return { at, kind, items };
    }

    const name = this.identifier();
    if (kind === 'fn') {
      this.expect('(');
      const params = this.list(')', () => this.binding());
      const result = this.take('->') ? this.identifier() : 'void';
      return { at, kind, name, exported, params, result, body: this.body() };
    }

    if (kind === 'struct') {
      const fields = [];
      this.expect('{');
      while (!this.take('}')) {
        fields.push(this.binding());
        this.endStatement();
      }
      return { at, kind, name, fields };
    }

    if (kind === 'const' || kind === 'global') {
      let type = 'i32';
      if (kind === 'global') {
        this.expect(':');
        type = this.identifier();
      }
      this.expect('=');
      const value = this.expression();
      this.endStatement();
      return { at, kind, name, type, value };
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
      const yes = single ? [this.statement()] : this.body();
      let no = null;
      if (this.take('else')) no = this.text === '{' ? this.body() : [this.statement()];
      return { at, kind, test, single, yes, no };
    }

    if (this.take('switch')) {
      const test = this.condition();
      const cases = [];
      this.expect('{');
      while (this.take('case')) {
        const key = this.expression();
        this.expect(':');
        const body = [];
        while (!['case', 'default', '}'].includes(this.text)) body.push(this.statement());
        cases.push({ key, body });
      }

      this.expect('default');
      this.expect(':');
      const fallback = [];
      while (!this.take('}')) fallback.push(this.statement());
      return { at, kind, test, cases, fallback };
    }

    if (this.take('while')) {
      const test = this.condition();
      return { at, kind, test, body: this.body() };
    }

    if (['block', 'loop', 'do'].includes(kind) && this.tokens[this.index + 1].text !== '(') {
      this.index++;
      const label = this.text === '{' ? null : this.identifier();
      return { at, kind, label, body: this.body() };
    }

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
      this.endStatement();
      return { at, kind, bindings };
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

    const target = this.expression();
    const value = this.take('=') ? this.expression() : null;
    this.endStatement();
    return { at, kind: value ? 'assign' : 'expression', target, value };
  }

  expression(minimum = 1) {
    let left = this.primary();

    while (precedence.get(this.text) >= minimum) {
      const at = this.token;
      const op = this.text;
      this.index++;
      const right = this.expression(precedence.get(op) + 1);
      left = { at, kind: 'binary', op, left, right };
    }

    if (minimum === 1 && this.take('?')) {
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

    if (this.take('!') || this.take('-')) {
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
      node = { at, kind: 'field', target: node, name: this.identifier() };
    }
    return node;
  }
}
