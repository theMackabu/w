global cursor: ptr = 0;
global tokenStart: i32 = 0;
global previousEnd: i32 = 0;
global tokenType: i32 = 0;
global lineBreak: i32 = 0;
global escaped: i32 = 0;
global pureHint: i32 = 0;
global tokenAtom: Atom = 0;
global literalStart: i32 = 0;
global literalLength: i32 = 0;
global lookaheadIndex: i32 = 0;
global licenseTail: i32 = 0;

region LEGAL[16];

global unicodeLineBreak: i32 = 0;
global escapeEnd: i32 = 0;
global A_async: Atom = 0;
global A_await: Atom = 0;
global A_yield: Atom = 0;
global A_let: Atom = 0;
global A_of: Atom = 0;
global A_get: Atom = 0;
global A_set: Atom = 0;
global A_static: Atom = 0;
global A_from: Atom = 0;
global A_as: Atom = 0;
global A_eval: Atom = 0;
global A_arguments: Atom = 0;
global A_undefined: Atom = 0;
global A_Infinity: Atom = 0;
global A_target: Atom = 0;
global A_meta: Atom = 0;
global A_assert: Atom = 0;

fn saveToken() -> Token {
  let saved: Token = LXRING + (lookaheadIndex & 15) * sizeof(Token);
  lookaheadIndex = lookaheadIndex + 1;
  saved.cp = cursor;
  saved.pos = tokenStart;
  saved.end = previousEnd;
  saved.tt = tokenType;
  saved.nl = lineBreak;
  saved.esc = escaped;
  saved.pure = pureHint;
  saved.atom = tokenAtom;
  saved.s = literalStart;
  saved.length = literalLength;
  return saved;
}

fn restoreToken(saved: Token) {
  cursor = saved.cp;
  tokenStart = saved.pos;
  previousEnd = saved.end;
  tokenType = saved.tt;
  lineBreak = saved.nl;
  escaped = saved.esc;
  pureHint = saved.pure;
  tokenAtom = saved.atom;
  literalStart = saved.s;
  literalLength = saved.length;
}

fn charClass(c: i32) -> i32 {
  return load8(c, CC);
}

fn isDigit(c: i32) -> i32 {
  return (charClass(c) & 2) != 0;
}

fn countByte(c: i32) {
  let a: i32 = HIST + (c << 2);
  store32(a, load32(a) + 1);
}

fn byteAt(p: i32) -> i32 {
  return load8(p);
}

fn hexValue(c: i32) -> i32 {
  if (c - '0' <u 10) return c - '0';
  c = c | 32;
  if (c - 'a' <u 6) return c - 'a' + 10;
  return -1;
}

fn writeUtf8(o: i32, c: i32) -> i32 {
  if (c <u 0x80) {
    store8(o, c);
    return o + 1;
  }
  if (c <u 0x800) {
    store8(o, 0xC0 | c >>> 6);
    store8(o, 0x80 | (c & 63), 1);
    return o + 2;
  }
  if (c <u 0x10000) {
    store8(o, 0xE0 | c >>> 12);
    store8(o, 0x80 | (c >>> 6 & 63), 1);
    store8(o, 0x80 | (c & 63), 2);
    return o + 3;
  }
  store8(o, 0xF0 | c >>> 18);
  store8(o, 0x80 | (c >>> 12 & 63), 1);
  store8(o, 0x80 | (c >>> 6 & 63), 2);
  store8(o, 0x80 | (c & 63), 3);
  return o + 4;
}

fn unicodeEscape(p: i32) -> i32 {
  let v: i32, h: i32, i: i32;

  if (byteAt(p) == '{') {
    p = p + 1;
    loop {
      if (byteAt(p) == '}') break;
      h = hexValue(byteAt(p));
      if ((h < 0) | (v >u 0x10FFFF)) {
        fail("bad unicode escape", p);
      }
      v = (v << 4) + h;
      p = p + 1;
    }
    p = p + 1;
  } else {
    do {
      h = hexValue(byteAt(p));
      if (h < 0) {
        fail("bad unicode escape", p);
      }
      v = (v << 4) + h;
      p = p + 1;
      i = i + 1;
      if (i <u 4) continue;
    }
  }
  escapeEnd = p;
  return v;
}

fn unicodeSpace(p: i32) -> i32 {
  let a: i32, b: i32, c: i32;

  a = byteAt(p);
  b = load8(p, 1);
  if ((a == 0xC2) & (b == 0xA0)) return 2;
  c = load8(p, 2);
  if ((a == 0xEF) & ((b == 0xBB) & (c == 0xBF))) return 3;
  if ((a == 0xE2) & (b == 0x80)) {
    if ((c == 0xA8) | (c == 0xA9)) {
      unicodeLineBreak = 1;
      return 3;
    }
    if ((c <=u 0x8A) | (c == 0xAF)) return 3;
  }
  if (((a == 0xE2) & ((b == 0x81) & (c == 0x9F))) | ((a == 0xE3) & ((b == 0x80) & (c == 0x80))) | ((a == 0xE1) & ((b == 0x9A) & (c == 0x80)))) {
    return 3;
  }
  return 0;
}

fn contains(s: i32, n: i32, w: i32) -> i32 {
  let k: i32, i: i32;

  k = stringLength(w);
  loop {
    if (i + k >u n) break;
    if (byteAt(s + i) == byteAt(w)) {
      if (equalBytes(s + i, w, k)) return 1;
    }
    i = i + 1;
  }
  return 0;
}

fn scanComment(s: i32, e: i32) {
  let n: i32, at: i32, i: i32, c: i32, l: License;

  n = e - s;
  i = 2;
  loop {
    if (i >=u n) break;
    c = byteAt(s + i);
    if ((c == '@') | (c == '#')) {
      at = 1;
      break;
    }
    i = i + 1;
  }
  if (at) {
    if (n <u 40) {
      if (contains(s, n, "__PURE__")) {
        pureHint = 1;
      }
    }
  }
  if ((load8(s, 2) == '!') | (at ? contains(s, n, "@license") | contains(s, n, "@preserve") : 0)) {
    if (n >u 2) {
      l = zalloc(sizeof(License));
      l.s = s;
      l.length = n;
      store32(licenseTail, l);
      licenseTail = l + License.next;
    }
  }
}

fn writeByte(o: i32, c: i32) -> i32 {
  store8(o, c);
  return o + 1;
}

fn writeDigits(o: i32, D: i32, k: i32, e: i32) -> i32 {
  let neg: i32, i: i32, v: i32, t: i32, n: i32;

  neg = 0 - e;
  if ((e >= 0) & (e <= 2)) {
    memory.copy(o, D, k);
    o = o + k;
    while (e) {
      o = writeByte(o, '0');
      e = e - 1;
    }
    return o;
  }
  if ((e < 0) & (neg < k)) {
    memory.copy(o, D, k + e);
    o = o + (k + e);
    o = writeByte(o, '.');
    memory.copy(o, D + (k + e), neg);
    return o + neg;
  }
  if ((e < 0) & (1 + neg <= k + 2 + (neg > 9) + (neg > 99))) {
    o = writeByte(o, '.');
    i = k;
    loop {
      if (i >= neg) break;
      o = writeByte(o, '0');
      i = i + 1;
    }
    memory.copy(o, D, k);
    return o + k;
  }
  memory.copy(o, D, k);
  o = o + k;
  o = writeByte(o, 'e');
  if (e < 0) {
    o = writeByte(o, '-');
    v = neg;
  } else {
    v = e;
  }
  t = 1000000000;
  loop {
    if (t <=u v) break;
    if (t == 1) break;
    t = t /u 10;
  }
  loop {
    o = writeByte(o, '0' + v /u t %u 10);
    if (t == 1) break;
    t = t /u 10;
  }
  return o;
}

fn normalizeDecimal(o: i32, s: i32, e: i32) -> i32 {
  let D: i32, k: i32, x: i32, dot: i32, c: i32, sg: i32, v: i32;

  D = alloc(e - s + 1);
  loop digits {
    if (s >=u e) break;
    c = byteAt(s);
    block {
      if (c == '_') break;
      if (c == '.') {
        dot = 1;
        break;
      }
      if ((c | 32) == 'e') {
        s = s + 1;
        sg = 1;
        if (byteAt(s) == '-') {
          sg = -1;
          s = s + 1;
        } else if (byteAt(s) == '+') {
          s = s + 1;
        }
        loop {
          if (s >=u e) break;
          if ((byteAt(s) != '_') & (v < 1000000)) {
            v = v * 10 + (byteAt(s) - '0');
          }
          s = s + 1;
        }
        x = x + sg * v;
        break digits;
      }
      if (dot) {
        x = x - 1;
      }
      if (k | (c != '0')) {
        store8(D + k, c);
        k = k + 1;
      }
    }
    s = s + 1;
  }
  if (!k) return writeByte(o, '0');
  loop {
    if (k <= 1) break;
    if (byteAt(D + (k - 1)) != '0') break;
    k = k - 1;
    x = x + 1;
  }
  return writeDigits(o, D, k, x);
}

fn integerNode(v: i64) -> Node {
  let t: i32, n: i32, u: i64, o: i32, e: i32, r: i32, m: Node;

  t = alloc(24);
  n = 24;
  u = select(0n - v, v, v < 0n);
  do {
    n = n - 1;
    store8(t + n, '0' + wrap(u %u 10n));
    u = u /u 10n;
    if (u != 0n) continue;
  }
  o = alloc(28);
  e = normalizeDecimal(o, t + n, t + 24);
  r = textNode(NUM, o, e - o);
  if (v < 0n) {
    m = unaryNode(UNARY, r);
    m.op = O_NEG;
    return m;
  }
  return r;
}

fn stripSeparators(p: i32, e: i32) {
  let o: i32, s: i32;

  o = alloc(e - p);
  s = o;
  loop {
    if (p >=u e) break;
    if (byteAt(p) != '_') {
      o = writeByte(o, byteAt(p));
    }
    p = p + 1;
  }
  literalStart = s;
  literalLength = o - s;
}

fn setDecimal(p: i32, q: i32) {
  let o: i32 = alloc(q - p + 12);
  literalStart = o;
  literalLength = normalizeDecimal(o, p, q) - o;
}

fn isDigitOrSeparator(c: i32) -> i32 {
  return isDigit(c) | (c == '_');
}

fn scanNumber() {
  let p: i32, plain: i32, k: i32, base: i32, legacy: i32, q: i32, v: i64, big: i32, h: i32;
  let n: Node, c: i32;

  p = tokenStart;
  plain = 1;
  tokenType = T_NUM;
  k = load8(p, 1) | 32;
  if ((byteAt(p) == '0') & ((k == 'x') | (k == 'o') | ((k == 'b') | isDigit(load8(p, 1))))) {
    if (k == 'x') {
      base = 16;
    } else if (k == 'o') {
      base = 8;
    } else if (k == 'b') {
      base = 2;
    } else {
      base = 8;
      legacy = 1;
      q = p;
      loop {
        if (!isDigit(byteAt(q))) break;
        if (byteAt(q) >u '7') {
          base = 10;
        }
        q = q + 1;
      }
    }
    q = p + 2 - legacy;
    if (base == 10) {
      loop {
        c = byteAt(q);
        if (!(isDigit(c) | (c == '.'))) break;
        q = q + 1;
      }
    } else {
      loop {
        c = byteAt(q);
        h = hexValue(c);
        if (!((c == '_') | ((h >= 0) & (h < base)))) break;
        if (c != '_') {
          if (v >>> 49n != 0n) {
            big = 1;
          }
          v = v * extendU(base) + extendU(h);
        }
        q = q + 1;
      }
    }
    cursor = q;
    if (byteAt(q) == 'n') {
      cursor = cursor + 1;
      tokenType = T_BIG;
    } else {
      if (base == 10) {
        setDecimal(p, q);
        return;
      }
      if (!big) {
        n = integerNode(v);
        literalStart = n.x;
        literalLength = n.y;
        return;
      }
    }
    if (legacy) {
      literalStart = p;
      literalLength = q - p;
      return;
    }
    stripSeparators(p, cursor);
    return;
  }
  q = p;
  loop {
    c = byteAt(q);
    if (!isDigitOrSeparator(c)) break;
    if (c == '_') {
      plain = 0;
    }
    q = q + 1;
  }
  if (byteAt(q) == 'n') {
    cursor = q + 1;
    tokenType = T_BIG;
    literalStart = p;
    literalLength = cursor - p;
    if (!plain) {
      stripSeparators(p, cursor);
    }
    return;
  }
  if (byteAt(q) == '.') {
    plain = 0;
    q = q + 1;
    loop {
      if (!isDigitOrSeparator(byteAt(q))) break;
      q = q + 1;
    }
  }
  if ((byteAt(q) | 32) == 'e') {
    plain = 0;
    q = q + 1;
    if ((byteAt(q) == '+') | (byteAt(q) == '-')) {
      q = q + 1;
    }
    loop {
      if (!isDigitOrSeparator(byteAt(q))) break;
      q = q + 1;
    }
  }
  cursor = q;
  c = byteAt(q);
  if (charClass(c) & 1) {
    if (!((c >=u 0x80) & (unicodeSpace(q) != 0))) {
      fail("identifier directly after number", q);
    }
  }
  if (plain & ((load8(q - 1) != '0') | (q - p < 3))) {
    literalStart = p;
    literalLength = q - p;
  } else {
    setDecimal(p, q);
  }
}

fn scanString(q: i32) {
  let p: i32, c: i32, e: i32, pre: i32, o: i32, s: i32, a: i32, b2: i32, v: i32, w: i32;
  let r: i32;

  p = tokenStart + 1;
  tokenType = T_STR;
  loop {
    c = byteAt(p);
    if (c == q) {
      literalStart = tokenStart + 1;
      literalLength = p - literalStart;
      cursor = p + 1;
      return;
    }
    countByte(c);
    if (c == '\\') break;
    if ((c == '\n') | (c == '\r') | (!c & (p >=u sourceEnd))) {
      fail("unterminated string", tokenStart);
    }
    p = p + 1;
  }
  e = p;
  loop {
    c = byteAt(e);
    if (c == q) break;
    if (c == '\\') {
      e = e + 1;
      if ((byteAt(e) == '\r') & (load8(e, 1) == '\n')) {
        e = e + 1;
      }
    } else if ((c == '\n') | (c == '\r')) {
      fail("unterminated string", tokenStart);
    }
    if (e >=u sourceEnd) {
      fail("unterminated string", tokenStart);
    }
    e = e + 1;
  }
  pre = p - tokenStart - 1;
  o = alloc(e - tokenStart);
  s = o;
  memory.copy(o, tokenStart + 1, pre);
  o = o + pre;
  loop {
    if (p >=u e) break;
    c = byteAt(p);
    if (c != '\\') {
      countByte(c);
      o = writeByte(o, c);
      p = p + 1;
      continue;
    }
    c = load8(p, 1);
    p = p + 2;
    block {
      if (c == 'n') {
        o = writeByte(o, 10);
        break;
      }
      if (c == 't') {
        o = writeByte(o, 9);
        break;
      }
      if (c == 'r') {
        o = writeByte(o, 13);
        break;
      }
      if (c == 'b') {
        o = writeByte(o, 8);
        break;
      }
      if (c == 'v') {
        o = writeByte(o, 11);
        break;
      }
      if (c == 'f') {
        o = writeByte(o, 12);
        break;
      }
      if (c == '\r') {
        if (byteAt(p) == '\n') {
          p = p + 1;
        }
        break;
      }
      if (c == '\n') break;
      if (c == 'x') {
        a = hexValue(byteAt(p));
        b2 = hexValue(load8(p, 1));
        if ((a < 0) | (b2 < 0)) {
          fail("bad hex escape", p);
        }
        o = writeUtf8(o, (a << 4) + b2);
        p = p + 2;
        break;
      }
      if (c == 'u') {
        v = unicodeEscape(p);
        p = escapeEnd;
        if ((v >>> 10 == 0x36) & ((byteAt(p) == '\\') & (load8(p, 1) == 'u'))) {
          w = unicodeEscape(p + 2);
          r = escapeEnd;
          if (w >>> 10 == 0x37) {
            v = 0x10000 + ((v & 1023) << 10) + (w & 1023);
            p = r;
          }
        }
        o = writeUtf8(o, v);
        break;
      }
      if (c - '0' <u 8) {
        v = c - '0';
        if (byteAt(p) - '0' <u 8) {
          v = (v << 3) + (byteAt(p) - '0');
          p = p + 1;
          if ((c <u '4') & (byteAt(p) - '0' <u 8)) {
            v = (v << 3) + (byteAt(p) - '0');
            p = p + 1;
          }
        }
        o = writeUtf8(o, v);
        break;
      }
      if (c == 0xE2) {
        if ((byteAt(p) == 0x80) & ((load8(p, 1) == 0xA8) | (load8(p, 1) == 0xA9))) {
          p = p + 2;
          break;
        }
      }
      o = writeByte(o, c);
    }
  }
  literalStart = s;
  literalLength = o - s;
  cursor = e + 1;
}

fn scanWord(privateName: i32) {
  let position: i32, hash: i32, start: i32, q: i32, o: i32, s: i32, byte: i32, r: i32, seenBits: i32;

  position = cursor;
  escaped = 0;
  if (privateName) {
    hash = hashStep(0, '#');
    position = position + 1;
  }
  loop {
    byte = byteAt(position);
    if (!(charClass(byte) & 3)) break;
    seenBits = seenBits | byte;
    hash = hashStep(hash, byte);
    position = position + 1;
  }
  start = cursor;
  if (byteAt(position) == '\\') {
    q = cursor;
    loop {
      byte = byteAt(q);
      if (!((charClass(byte) & 3) | (byte == '\\') | ((byte == '{') | (byte == '}') | (byte == '#')))) break;
      q = q + 1;
    }
    o = alloc(q - start + 4);
    s = o;
    position = start;
    loop {
      byte = byteAt(position);
      if (!((charClass(byte) & 3) | (byte == '\\') | ((byte == '#') & (position == start)))) break;
      if (byte == '\\') {
        if (load8(position, 1) != 'u') {
          fail("bad identifier escape", position);
        }
        o = writeUtf8(o, unicodeEscape(position + 2));
        position = escapeEnd;
      } else {
        o = writeByte(o, byte);
        position = position + 1;
      }
    }
    cursor = position;
    escaped = 1;
    tokenAtom = internBytes(s, o - s);
  } else {
    if (seenBits & 128) {
      r = start;
      loop {
        if (r >=u position) break;
        if (byteAt(r) >=u 0x80) {
          if (unicodeSpace(r)) {
            position = r;
            hash = hashBytes(start, position - start);
            break;
          }
        }
        r = r + 1;
      }
    }
    cursor = position;
    tokenAtom = intern(start, position - start, hash);
  }
  if (privateName & (tokenAtom.length <u 2)) {
    fail("unexpected #", start);
  }
  tokenAtom.freq = tokenAtom.freq + 1;
  if (privateName) {
    tokenType = T_PRIV;
    return;
  }
  if ((tokenAtom.keyword != 0) & !escaped) {
    tokenType = tokenAtom.keyword;
  } else {
    tokenType = T_ID;
  }
}

const X_NUL = 1;
const X_NL = 2;
const X_SP = 3;
const X_SLASH = 4;
const X_QUOTE = 5;
const X_ONE = 6;
const X_AT = 7;
const X_BSL = 8;
const X_HASH = 9;
const X_DOT = 10;
const X_Q = 11;
const X_EQ = 12;
const X_BANG = 13;
const X_PLUS = 14;
const X_MINUS = 15;
const X_STAR = 16;
const X_PCT = 17;
const X_AMP = 18;
const X_BAR = 19;
const X_CARET = 20;
const X_LT = 21;
const X_GT = 22;

bytes NCLS[128] {
  0: X_NUL, 10: X_NL, 13: X_NL, 32: X_SP, 9: X_SP, 11: X_SP, 12: X_SP, '/': X_SLASH,
  34: X_QUOTE, 39: X_QUOTE, '`': X_ONE, '{': X_ONE, '}': X_ONE, '(': X_ONE, ')': X_ONE,
  '[': X_ONE, ']': X_ONE, ';': X_ONE, ',': X_ONE, ':': X_ONE, '~': X_ONE, '@': X_AT, 92: X_BSL,
  '#': X_HASH, '.': X_DOT, '?': X_Q, '=': X_EQ, '!': X_BANG, '+': X_PLUS, '-': X_MINUS,
  '*': X_STAR, '%': X_PCT, '&': X_AMP, '|': X_BAR, '^': X_CARET, '<': X_LT, '>': X_GT
}

bytes ONE[128] {
  '`': T_TPL, '{': T_LB, '}': T_RB, '(': T_LP, ')': T_RP, '[': T_LS, ']': T_RS, ';': T_SEMI,
  ',': T_COMMA, ':': T_COLON, '~': O_TILDE
}

fn setToken(k: i32, p: i32) {
  tokenType = k;
  cursor = p;
}

fn nextToken() {
  let position: i32, byte: i32, k: i32, start: i32, c1: i32, c2: i32, done: i32;

  position = cursor;
  previousEnd = position;
  lineBreak = 0;
  pureHint = 0;
  do {
    byte = byteAt(position);
    if (byte == ' ') {
      do {
        position = position + 1;
        byte = byteAt(position);
        if (byte == ' ') continue;
      }
    }
    tokenStart = position;
    if (charClass(byte) & 1) {
      if (byte >=u 0x80) {
        unicodeLineBreak = 0;
        k = unicodeSpace(position);
        if (k) {
          position = position + k;
          lineBreak = lineBreak | unicodeLineBreak;
          continue;
        }
      }
      cursor = position;
      scanWord(0);
      return;
    }
    if (charClass(byte) & 2) {
      scanNumber();
      return;
    }
    c1 = load8(position, 1);
    c2 = load8(position, 2);
    switch (load8(byte, NCLS)) {
      case 0:
        fail("unexpected character", position);
        return;
      case X_NUL:
        if (position >=u sourceEnd) {
          setToken(T_EOF, position);
          return;
        }
        fail("unexpected NUL", position);
        return;
      case X_NL:
        lineBreak = 1;
        position = position + 1;
        continue;
      case X_SP:
        position = position + 1;
        continue;
      case X_SLASH:
        if (c1 == '/') {
          start = position;
          position = position + 2;
          unicodeLineBreak = 0;
          loop {
            byte = byteAt(position);
            if ((byte == '\n') | (byte == '\r')) break;
            if (byte == 0xE2) {
              if (unicodeSpace(position)) {
                if (unicodeLineBreak) break;
              }
            }
            if (!byte & (position >=u sourceEnd)) break;
            position = position + 1;
          }
          scanComment(start, position);
          continue;
        }
        if (c1 == '*') {
          start = position;
          position = position + 2;
          loop {
            byte = byteAt(position);
            if ((byte == '*') & (load8(position, 1) == '/')) break;
            if ((byte == '\n') | (byte == '\r') | ((byte == 0xE2) & (load8(position, 1) == 0x80) & ((load8(position, 2) == 0xA8) | (load8(position, 2) == 0xA9)))) {
              lineBreak = 1;
            } else if (!byte & (position >=u sourceEnd)) {
              fail("unterminated comment", start);
            }
            position = position + 1;
          }
          position = position + 2;
          scanComment(start, position);
          continue;
        }
        if (c1 == '=') {
          setToken(O_ADIV, position + 2);
          return;
        }
        setToken(O_DIV, position + 1);
        return;
      case X_QUOTE:
        scanString(byte);
        return;
      case X_ONE:
        setToken(load8(byte, ONE), position + 1);
        return;
      case X_AT:
        fail("decorators are not supported", position);
        return;
      case X_BSL:
        cursor = position;
        scanWord(0);
        return;
      case X_HASH:
        cursor = position;
        scanWord(1);
        return;
      case X_DOT:
        if (isDigit(c1)) {
          scanNumber();
          return;
        }
        if ((c1 == '.') & (c2 == '.')) {
          setToken(T_ELL, position + 3);
          return;
        }
        setToken(T_DOT, position + 1);
        return;
      case X_Q:
        if (c1 == '?') {
          if (c2 == '=') {
            setToken(O_ANULLISH, position + 3);
            return;
          }
          setToken(O_NULLISH, position + 2);
          return;
        }
        if ((c1 == '.') & !isDigit(c2)) {
          setToken(T_QDOT, position + 2);
          return;
        }
        setToken(T_Q, position + 1);
        return;
      case X_EQ:
        if (c1 == '=') {
          if (c2 == '=') {
            setToken(O_SEQ, position + 3);
            return;
          }
          setToken(O_EQ, position + 2);
          return;
        }
        if (c1 == '>') {
          setToken(T_ARROW, position + 2);
          return;
        }
        setToken(O_ASG, position + 1);
        return;
      case X_BANG:
        if (c1 == '=') {
          if (c2 == '=') {
            setToken(O_SNE, position + 3);
            return;
          }
          setToken(O_NE, position + 2);
          return;
        }
        setToken(O_NOT, position + 1);
        return;
      case X_PLUS:
        if (c1 == '+') {
          setToken(O_INC, position + 2);
          return;
        }
        if (c1 == '=') {
          setToken(O_AADD, position + 2);
          return;
        }
        setToken(O_ADD, position + 1);
        return;
      case X_MINUS:
        if (c1 == '-') {
          setToken(O_DEC, position + 2);
          return;
        }
        if (c1 == '=') {
          setToken(O_ASUB, position + 2);
          return;
        }
        setToken(O_SUB, position + 1);
        return;
      case X_STAR:
        if (c1 == '*') {
          if (c2 == '=') {
            setToken(O_APOW, position + 3);
            return;
          }
          setToken(O_POW, position + 2);
          return;
        }
        if (c1 == '=') {
          setToken(O_AMUL, position + 2);
          return;
        }
        setToken(O_MUL, position + 1);
        return;
      case X_PCT:
        if (c1 == '=') {
          setToken(O_AMOD, position + 2);
          return;
        }
        setToken(O_MOD, position + 1);
        return;
      case X_AMP:
        if (c1 == '&') {
          if (c2 == '=') {
            setToken(O_AAND, position + 3);
            return;
          }
          setToken(O_AND, position + 2);
          return;
        }
        if (c1 == '=') {
          setToken(O_ABAND, position + 2);
          return;
        }
        setToken(O_BAND, position + 1);
        return;
      case X_BAR:
        if (c1 == '|') {
          if (c2 == '=') {
            setToken(O_AOR, position + 3);
            return;
          }
          setToken(O_OR, position + 2);
          return;
        }
        if (c1 == '=') {
          setToken(O_ABOR, position + 2);
          return;
        }
        setToken(O_BOR, position + 1);
        return;
      case X_CARET:
        if (c1 == '=') {
          setToken(O_AXOR, position + 2);
          return;
        }
        setToken(O_XOR, position + 1);
        return;
      case X_LT:
        if (c1 == '<') {
          if (c2 == '=') {
            setToken(O_ASHL, position + 3);
            return;
          }
          setToken(O_SHL, position + 2);
          return;
        }
        if (c1 == '=') {
          setToken(O_LE, position + 2);
          return;
        }
        setToken(O_LT, position + 1);
        return;
      default:
        if (c1 == '>') {
          if (c2 == '>') {
            if (load8(position, 3) == '=') {
              setToken(O_AUSHR, position + 4);
              return;
            }
            setToken(O_USHR, position + 3);
            return;
          }
          if (c2 == '=') {
            setToken(O_ASHR, position + 3);
            return;
          }
          setToken(O_SHR, position + 2);
          return;
        }
        if (c1 == '=') {
          setToken(O_GE, position + 2);
          return;
        }
        setToken(O_GT, position + 1);
    }
  }
}
