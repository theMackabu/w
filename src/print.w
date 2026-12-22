region ORDER[64];
region HD[64];
region LBUF[16];

global slotCount: i32 = 0;
global privateSlotCount: i32 = 0;

const SLOTCAP = 262144;

fn privateWeights() -> i32 {
  return VS + (SLOTCAP << 2);
}

fn bump(slot: i32, uses: i32, priv: i32) {
  let a: i32;

  if (slot >=u SLOTCAP) {
    fail("too many variables", source);
  }
  a = select(privateWeights(), VS, priv) + (slot << 2);
  if (slot <u select(privateSlotCount, slotCount, priv)) {
    uses = uses + load32(a);
  } else if (priv) {
    privateSlotCount = slot + 1;
  } else {
    slotCount = slot + 1;
  }
  store32(a, uses);
}

fn linkUses(current: Scope) {
  let symbol: Symbol, root: Symbol;

  while (current) {
    symbol = current.symbols;
    while (symbol) {
      if (symbol.link) {
        root = rootSymbol(symbol);
        root.uses = root.uses + symbol.uses;
        if (symbol.fixed | current.eval) {
          root.fixed = 1;
        }
      }
      if (current.eval) {
        symbol.fixed = 1;
      }
      symbol = symbol.next;
    }
    linkUses(current.child);
    current = current.sibling;
  }
}

fn fixAll(current: Scope) {
  let symbol: Symbol;

  while (current) {
    symbol = current.symbols;
    while (symbol) {
      symbol.fixed = 1;
      symbol.name = symbol.atom.s;
      symbol.length = symbol.atom.length;
      symbol = symbol.next;
    }
    fixAll(current.child);
    current = current.sibling;
  }
}

fn assignSlots(s: Scope, b: i32, pb: i32) {
  let k: i32, pk: i32, m: i32, v: i32, y: Symbol, g: i32, i: i32, j: i32, t: Symbol, p: Symbol;

  while (s) {
    k = b;
    pk = pb;
    m = 0;
    v = heapTop;
    y = s.symbols;
    while (y) {
      if (rootSymbol(y).fixed) {
        y.atom.reserved = 1;
      }
      if (!(y.link | y.fixed | !y.uses)) {
        uncount(y.atom, y.uses);
        reserve(heapTop + (m + 1 << 2) + 8);
        store32(v + (m << 2), y);
        m = m + 1;
      }
      y = y.next;
    }
    g = m >>> 1;
    while (g) {
      i = g;
      loop {
        if (i >=u m) break;
        t = load32(v + (i << 2));
        j = i;
        loop {
          if (j <u g) break;
          p = load32(v + (j - g << 2));
          if (p.uses >=u t.uses) break;
          store32(v + (j << 2), p);
          j = j - g;
        }
        store32(v + (j << 2), t);
        i = i + 1;
      }
      g = select(1, g * 5 /u 11, g == 2);
    }
    i = 0;
    loop {
      if (i >=u m) break;
      y = load32(v + (i << 2));
      if (y.kind == DPRIV) {
        y.slot = pk;
        pk = pk + 1;
      } else {
        y.slot = k;
        k = k + 1;
      }
      bump(y.slot, y.uses, y.kind == DPRIV);
      i = i + 1;
    }
    assignSlots(s.child, k, pk);
    s = s.sibling;
  }
}

fn generateName(o: i32, i: i32) -> i32 {
  let n: i32;

  store8(o, load8(i %u 54, HD));
  n = 1;
  i = i /u 54;
  while (i) {
    i = i - 1;
    store8(o + n, load8(i & 63, ORDER));
    n = n + 1;
    i = i >>> 6;
  }
  return n;
}

fn sortDescending(idx: i32, n: i32, w: i32) {
  let t: i32, sz: i32, l: i32, m: i32, r: i32, i: i32, j: i32, k: i32, vi: i32, vj: i32;

  if (n <u 2) return;
  t = alloc(n << 2);
  sz = 1;
  loop {
    if (sz >=u n) break;
    l = 0;
    loop {
      if (l >=u n) break;
      m = select(l + sz, n, l + sz <u n);
      r = select(l + (sz << 1), n, l + (sz << 1) <u n);
      i = l;
      j = m;
      k = l;
      loop {
        if ((i >=u m) | (j >=u r)) break;
        vi = load32(idx + (i << 2));
        vj = load32(idx + (j << 2));
        if (load32(w + (vj << 2)) >u load32(w + (vi << 2))) {
          store32(t + (k << 2), vj);
          j = j + 1;
        } else {
          store32(t + (k << 2), vi);
          i = i + 1;
        }
        k = k + 1;
      }
      loop {
        if (i >=u m) break;
        store32(t + (k << 2), load32(idx + (i << 2)));
        i = i + 1;
        k = k + 1;
      }
      loop {
        if (j >=u r) break;
        store32(t + (k << 2), load32(idx + (j << 2)));
        j = j + 1;
        k = k + 1;
      }
      l = l + (sz << 1);
    }
    memory.copy(idx, t, n << 2);
    sz = sz << 1;
  }
}

fn setNames(s: Scope, nm: i32, pnm: i32) {
  let y: Symbol, p: i32;

  while (s) {
    y = s.symbols;
    while (y) {
      if (!y.link) {
        if (y.fixed | !y.uses) {
          y.name = y.atom.s;
          y.length = y.atom.length;
        } else {
          p = load32(select(pnm, nm, y.kind == DPRIV) + (y.slot << 2));
          y.length = byteAt(p);
          y.name = p + 1;
        }
      }
      y = y.next;
    }
    setNames(s.child, nm, pnm);
    s = s.sibling;
  }
}

fn addFrequency(c: i32, v: i32) {
  let a: i32 = HIST + (c << 2);
  store32(a, load32(a) + v);
}

fn countFixed() {
  let bk: i32, a: Atom, i: i32;

  loop {
    if (bk >=u usedBuckets) break;
    a = load32(load32(bk << 2, USED));
    while (a) {
      i = 0;
      loop {
        if (i >=u a.length) break;
        addFrequency(byteAt(a.s + i), a.freq);
        i = i + 1;
      }
      a = a.next;
    }
    bk = bk + 1;
  }
}

fn uncount(atom: Atom, uses: i32) {
  let p: i32, end: i32, h: i32, ha: i32;

  p = atom.s;
  end = p + atom.length;
  loop {
    if (p >=u end) break;
    ha = HIST + (byteAt(p) << 2);
    h = load32(ha);
    if (uses <u h) {
      store32(ha, h - uses);
    }
    p = p + 1;
  }
}

fn makeNames(n: i32, w: i32, priv: i32) -> i32 {
  let nm: i32, idx: i32, c: i32, i: i32, k: i32, a: Atom, bf: i32, p: i32;

  nm = alloc((n << 2) + 4);
  idx = alloc((n << 2) + 4);
  bf = alloc(16);
  loop {
    if (i >=u n) break;
    store32(idx + (i << 2), i);
    i = i + 1;
  }
  sortDescending(idx, n, w);
  i = 0;
  loop {
    if (i >=u n) break;
    do {
      store8(bf, '#', 1);
      k = generateName(bf + 1 + priv, c) + priv;
      c = c + 1;
      a = findAtom(bf + 1, k);
      if (a) {
        if (a.keyword | a.reserved) continue;
      }
    }
    store8(bf, k);
    p = alloc(k + 1);
    memory.copy(p, bf, k + 1);
    store32(nm + (load32(idx + (i << 2)) << 2), p);
    i = i + 1;
  }
  return nm;
}

fn rename(top: i32, on: i32) {
  let w: i32, idx: i32, i: i32, h: i32, c: i32, base: i32;

  countFixed();
  if (on) {
    linkUses(top);
    assignSlots(top, 0, 0);
  } else {
    fixAll(top);
  }
  base = "etnriaoscludfpmhg_vybxSCwTEDOkAjMNPFILRzBVHUWGKqJYXZQ$1024368579";
  w = alloc(256);
  idx = alloc(256);
  loop {
    if (i >=u 64) break;
    store32(w + (i << 2), load32(HIST + (byteAt(base + i) << 2)));
    store32(idx + (i << 2), i);
    i = i + 1;
  }
  sortDescending(idx, 64, w);
  i = 0;
  loop {
    if (i >=u 64) break;
    c = byteAt(base + load32(idx + (i << 2)));
    store8(i, c, ORDER);
    if (!isDigit(c)) {
      store8(h, c, HD);
      h = h + 1;
    }
    i = i + 1;
  }
  if (!on) return;
  setNames(top, makeNames(slotCount, VS, 0), makeNames(privateSlotCount, privateWeights(), 1));
}

fn labelName(l: Node) -> i32 {
  let c: i32, i: i32, k: i32, a: Atom;

  c = l.op;
  do {
    k = generateName(LBUF, i);
    a = findAtom(LBUF, k);
    i = i + 1;
    if (!a | !a.keyword) {
      if (!c) return k;
      c = c - 1;
    }
    continue;
  }
  trap;
}

fn isIdentifierName(s: i32, n: i32) -> i32 {
  let i: i32, c: i32;

  if (!n) return 0;
  if (!(charClass(byteAt(s)) & 1)) return 0;
  loop {
    if (i >=u n) break;
    c = byteAt(s + i);
    if (!(charClass(c) & 3)) return 0;
    if (c >=u 0x80) {
      if ((c <u 0xC3) | (c >u 0xC8) | (i + 1 >=u n)) return 0;
      if (c == 0xC3) {
        if ((load8(s + i, 1) == 0x97) | (load8(s + i, 1) == 0xB7)) return 0;
      }
      i = i + 1;
    }
    i = i + 1;
  }
  return 1;
}

fn isCanonicalIndex(s: i32, n: i32) -> i32 {
  let i: i32;

  if (!n | (n >u 9) | ((byteAt(s) == '0') & (n >u 1))) return 0;
  loop {
    if (i >=u n) break;
    if (!isDigit(byteAt(s + i))) return 0;
    i = i + 1;
  }
  return 1;
}

fn hasBlockDeclarations(s: Node) -> i32 {
  while (s) {
    if (((s.type == VAR) & (s.op != DVAR)) | ((s.type == FDECL) | (s.type == CDECL))) return 1;
    s = s.next;
  }
  return 0;
}

global output: i32 = 0;
global statementStart: i32 = 0;
global arrowStart: i32 = 0;
global exportStart: i32 = 0;
global regexEnd: i32 = 0;
global pendingSemi: i32 = 0;
global inFor: i32 = 0;

fn printByte(c: i32) {
  store8(output, c);
  output = output + 1;
}

fn printBytes(s: i32, n: i32) {
  memory.copy(output, s, n);
  output = output + n;
}

fn previousByte(k: i32) -> i32 {
  return load8(output - k);
}

fn spaceIfNeeded() {
  if ((charClass(previousByte(1)) & 3) | (regexEnd == output)) {
    printByte(' ');
  }
}

fn printWord(s: i32, n: i32) {
  spaceIfNeeded();
  printBytes(s, n);
}

fn printCString(s: i32) {
  printWord(s, stringLength(s));
}

fn printIdentifier(n: i32) {
  let s: Symbol = rootSymbol(symbolOf(n));
  if (s.kind == DGLOBAL) {
    printWord(s.atom.s, s.atom.length);
  } else {
    printWord(s.name, s.length);
  }
}

fn printHex(v: i32) {
  printByte(load8("0123456789abcdef" + (v & 15)));
}

fn escapeString(s: i32, n: i32, q: i32) {
  let e: i32, c: i32, v: i32, i: i32;

  e = s + n;
  loop {
    if (s >=u e) break;
    c = byteAt(s);
    s = s + 1;
    if ((c >=u 0x20) & (c <u 0xE2) & ((c != '\\') & (c != q) & ((c != '<') & (c != '$')))) {
      printByte(c);
      continue;
    }
    block {
      if (c == '\\') {
        printBytes(lit("\\\\"));
        break;
      }
      if (c == '\n') {
        if (q == '`') {
          printByte(c);
        } else {
          printBytes(lit("\\n"));
        }
        break;
      }
      if (c == '\r') {
        printBytes(lit("\\r"));
        break;
      }
      if (c == '\t') {
        printByte(c);
        break;
      }
      if (c == 8) {
        printBytes(lit("\\b"));
        break;
      }
      if (c == 11) {
        printBytes(lit("\\v"));
        break;
      }
      if (c == 12) {
        printBytes(lit("\\f"));
        break;
      }
      if (!c) {
        if ((s <u e) & (isDigit(byteAt(s)) != 0)) {
          printBytes(lit("\\x00"));
        } else {
          printBytes(lit("\\0"));
        }
        break;
      }
      if (c == '<') {
        printByte(c);
        if (e - s >= 7) {
          if ((byteAt(s) == '/') & (((load8(s, 1) | 32) == 's') & ((load8(s, 2) | 32) == 'c') & (((load8(s, 3) | 32) == 'r') & ((load8(s, 4) | 32) == 'i') & (((load8(s, 5) | 32) == 'p') & ((load8(s, 6) | 32) == 't'))))) {
            printByte('\\');
          }
        }
        break;
      }
      if (c == '$') {
        if (q == '`') {
          if (s <u e) {
            if (byteAt(s) == '{') {
              printByte('\\');
            }
          }
        }
        printByte(c);
        break;
      }
      if (c == q) {
        printByte('\\');
        printByte(c);
        break;
      }
      if (c <u 0x20) {
        printBytes(lit("\\x"));
        printHex(c >>> 4);
        printHex(c);
        break;
      }
      if (e - s >= 2) {
        if (((c == 0xE2) & (byteAt(s) == 0x80) & ((load8(s, 1) == 0xA8) | (load8(s, 1) == 0xA9))) | ((c == 0xED) & (byteAt(s) >=u 0xA0)) | ((c == 0xEF) & ((byteAt(s) == 0xBB) & (load8(s, 1) == 0xBF)))) {
          v = (c & 15) << 12 | (byteAt(s) & 63) << 6 | (load8(s, 1) & 63);
          s = s + 2;
          printBytes(lit("\\u"));
          i = 12;
          loop {
            if (i < 0) break;
            printHex(v >>> i);
            i = i - 4;
          }
          break;
        }
      }
      printByte(c);
    }
  }
}

bytes QUOTED[256] {
  34: 1, 92: 1, '<': 1
}

fn printQuoted(s0: i32, n: i32, tpl: i32) {
  let s: i32, e: i32, d: i32, q: i32, t: i32, c: i32, qc: i32;

  s = s0;
  e = s + n;
  loop {
    if (s == e) {
      printByte('"');
      printBytes(s0, n);
      printByte('"');
      return;
    }
    c = byteAt(s);
    if ((c - 0x20 >=u 0xC2) | load8(c, QUOTED)) break;
    s = s + 1;
  }
  s = s0;
  loop {
    if (s >=u e) break;
    c = byteAt(s);
    block {
      if (c == '"') {
        d = d + 1;
        break;
      }
      if (c == 39) {
        q = q + 1;
        break;
      }
      if (c == '`') {
        t = t + 1;
        break;
      }
      if (c == '\n') {
        d = d + 1;
        q = q + 1;
        break;
      }
      if ((c == '$') & (s + 1 <u e)) {
        if (load8(s, 1) == '{') {
          t = t + 1;
        }
      }
    }
    s = s + 1;
  }
  qc = '"';
  if (q < d) {
    qc = 39;
    d = q;
  }
  if (tpl & (t < d)) {
    qc = '`';
  }
  printByte(qc);
  escapeString(s0, n, qc);
  printByte(qc);
}

fn printString(n: Node, tpl: i32) {
  printQuoted(n.x, n.y, tpl);
}

fn printNumber(n: Node) {
  if (byteAt(n.x) == '.') {
    if (charClass(previousByte(1)) & 3) {
      printByte(' ');
    }
    printBytes(n.x, n.y);
  } else {
    printWord(n.x, n.y);
  }
}

fn printKey(p: Node) {
  let k: Node, sv: i32;

  k = p.a;
  sv = inFor;
  inFor = 0;
  if (hasFlag(p, F_COMPUTED)) {
    printByte('[');
    printExpression(k, P_COMMA);
    printByte(']');
  } else if (k.type == STR) {
    if (hasFlag(k, F_IDENT) | isIdentifierName(k.x, k.y) | isCanonicalIndex(k.x, k.y)) {
      printWord(k.x, k.y);
    } else {
      printString(k, 0);
    }
  } else if (k.type == NUM) {
    printNumber(k);
  } else if (k.type == BIG) {
    printWord(k.x, k.y);
  } else {
    printIdentifier(k);
  }
  inFor = sv;
}

fn printArguments(l: Node) {
  let sv: i32 = inFor;
  inFor = 0;
  printByte('(');
  while (l) {
    printExpression(l, P_COMMA);
    if (l.next) {
      printByte(',');
    }
    l = l.next;
  }
  printByte(')');
  inFor = sv;
}

fn printBlock(l: i32) {
  let sv: i32 = inFor;
  inFor = 0;
  pendingSemi = 0;
  printByte('{');
  printStatements(l);
  printByte('}');
  pendingSemi = 0;
  inFor = sv;
}

fn printFunctionBody(n: Node) {
  let c: Node, s: i32;

  if (hasFlag(n, F_ARROW)) {
    if (hasFlag(n, F_ASYNC)) {
      printCString("async");
    }
    if (n.b ? !n.b.next & (n.b.type == ID) : 0) {
      printIdentifier(n.b);
    } else {
      printArguments(n.b);
    }
    printBytes(lit("=>"));
    c = n.c;
    if (c ? !c.next & (c.type == RETURN) & (c.a != 0) : 0) {
      arrowStart = output;
      printExpression(c.a, P_COMMA);
    } else {
      s = pendingSemi;
      printBlock(c);
      pendingSemi = s;
    }
  } else {
    s = pendingSemi;
    printArguments(n.b);
    printBlock(n.c);
    pendingSemi = s;
  }
}

fn printFunction(n: Node) {
  if (hasFlag(n, F_ASYNC)) {
    printCString("async");
  }
  printCString("function");
  if (hasFlag(n, F_GEN)) {
    printByte('*');
  }
  if (n.a) {
    printIdentifier(n.a);
  }
  printFunctionBody(n);
}

fn printMethod(p: Node) {
  if (p.op == M_GET) {
    printCString("get");
  } else if (p.op == M_SET) {
    printCString("set");
  } else if (p.op == M_METHOD) {
    if (hasFlag(p.b, F_ASYNC)) {
      printCString("async");
    }
    if (hasFlag(p.b, F_GEN)) {
      printByte('*');
    }
  }
  printKey(p);
  printFunctionBody(p.b);
}

fn printClass(n: Node) {
  let s: i32, sv: i32, m: Node;

  printCString("class");
  if (n.a) {
    printIdentifier(n.a);
  }
  if (n.b) {
    printCString("extends");
    printExpression(n.b, P_NEW);
  }
  s = pendingSemi;
  sv = inFor;
  inFor = 0;
  printByte('{');
  m = n.c;
  while (m) {
    if (hasFlag(m, F_STATIC)) {
      printCString("static");
    }
    if (m.op == M_SBLOCK) {
      printBlock(m.b.c);
    } else if (m.op == M_FIELD) {
      printKey(m);
      if (m.b) {
        printByte('=');
        printExpression(m.b, P_COMMA);
      }
      if (m.next) {
        printByte(';');
      }
    } else {
      printMethod(m);
    }
    m = m.next;
  }
  printByte('}');
  pendingSemi = s;
  inFor = sv;
}

fn sameKey(id: i32, k: Node) -> i32 {
  let y: Symbol, s: i32, l: i32;

  y = rootSymbol(symbolOf(id));
  if (y.kind == DGLOBAL) {
    s = y.atom.s;
    l = y.atom.length;
  } else {
    s = y.name;
    l = y.length;
  }
  return (l == k.y) & equalBytes(s, k.x, l);
}

fn printObject(n: Node) {
  let sv: i32, p: Node, v: Node, id: i32, proto: i32, k: Node;

  sv = inFor;
  inFor = 0;
  printByte('{');
  p = n.a;
  while (p) {
    block {
      if (p.type == SPREAD) {
        printExpression(p, P_COMMA);
        break;
      }
      if (p.op != M_INIT) {
        printMethod(p);
        break;
      }
      v = p.b;
      k = p.a;
      id = 0;
      if (v.type == ID) {
        id = v;
      } else if ((v.type == ASSIGN) & hasFlag(p, F_PAT)) {
        if (v.a.type == ID) {
          id = v.a;
        }
      }
      proto = (k.type == STR) & ((k.y == 9) & equalBytes(k.x, "__proto__", 9));
      if ((id != 0) & !hasFlag(p, F_COMPUTED) & ((k.type == STR) & (!proto | hasFlag(p, 3072)))) {
        if (sameKey(id, k)) {
          printExpression(v, P_COMMA);
          break;
        }
      }
      if (proto & (hasFlag(p, F_SHORT) & !hasFlag(p, F_PAT))) {
        printBytes(lit("[\"__proto__\"]"));
      } else {
        printKey(p);
      }
      printByte(':');
      printExpression(v, P_COMMA);
    }
    if (p.next) {
      printByte(',');
    }
    p = p.next;
  }
  printByte('}');
  inFor = sv;
}

fn needsNewParens(n: Node) -> i32 {
  let t: i32;

  do {
    t = n.type;
    if ((t == CALL) | (t == IMPCALL)) return 1;
    if ((t == DOT) | (t == INDEX)) {
      if (hasFlag(n, 6)) return 1;
      n = n.a;
      continue;
    }
    if (t == TPL) {
      if (n.b) return needsNewParens(n.b);
      return 0;
    }
  }
  return 0;
}

fn isChained(n: Node) -> i32 {
  return ((n.type == DOT) | (n.type == INDEX) | (n.type == CALL)) & hasFlag(n, 6);
}

fn parenthesize(n: i32, lvl: i32) {
  let sv: i32;

  printByte('(');
  sv = inFor;
  inFor = 0;
  printExpression(n, lvl);
  inFor = sv;
  printByte(')');
}

fn printReceiver(n: Node) {
  if (isChained(n.a) & (!hasFlag(n, 6) | hasFlag(n.a, F_PAREN))) {
    parenthesize(n.a, P_LOW);
  } else {
    printExpression(n.a, P_POSTFIX);
  }
}

fn printExpression(n: Node, lvl: i32) {
  let t: i32, s: i32, k: i32, sv: i32, q: Node, i: i32, op: i32, p: i32, l: i32, r: i32;
  let st: i32, plain: i32, e: Node;

  t = n.type;
  if ((t == ID) | (t == PRIV)) {
    printIdentifier(n);
    return;
  }
  if (t == NUM) {
    printNumber(n);
    return;
  }
  if (t == BIG) {
    printWord(n.x, n.y);
    return;
  }
  if (t == STR) {
    printString(n, 1);
    return;
  }
  if (t == REGEX) {
    if ((previousByte(1) == '/') | ((previousByte(1) == '<') & ((load8(n.x, 1) | 32) == 's'))) {
      printByte(' ');
    }
    printBytes(n.x, n.y);
    regexEnd = output;
    return;
  }
  if (t == THIS) {
    printCString("this");
    return;
  }
  if (t == SUPER) {
    printCString("super");
    return;
  }
  if (t == NUL) {
    printCString("null");
    return;
  }
  if (t == META) {
    if (n.op) {
      printCString("new.target");
    } else {
      printCString("import.meta");
    }
    return;
  }
  if ((t == TRU) | (t == FAL)) {
    if (lvl >= P_PREFIX) {
      printByte('(');
    }
    printByte('!');
    printByte(select('0', '1', t == TRU));
    if (lvl >= P_PREFIX) {
      printByte(')');
    }
    return;
  }
  if (t == UNDEF) {
    if (lvl >= P_PREFIX) {
      printBytes(lit("(void 0)"));
    } else {
      printCString("void 0");
    }
    return;
  }
  if (t == INF) {
    if (lvl >= P_MUL) {
      printBytes(lit("(1/0)"));
    } else {
      printCString("1/0");
    }
    return;
  }
  if (t == TPL) {
    if (n.b) {
      if (isChained(n.b)) {
        printByte('(');
        printExpression(n.b, P_LOW);
        printByte(')');
      } else {
        printExpression(n.b, P_POSTFIX);
      }
    }
    if (!n.b & !n.a.next) {
      q = n.a;
      i = 0;
      loop {
        if (i >=u q.y) break;
        k = byteAt(q.x + i);
        if ((k == '\\') | (k == '\r')) break;
        i = i + 1;
      }
      if (i == q.y) {
        printString(q, 1);
        return;
      }
    }
    sv = inFor;
    inFor = 0;
    printByte('`');
    q = n.a;
    while (q) {
      if (q.type == TQ) {
        printBytes(q.x, q.y);
      } else {
        printBytes(lit("${"));
        printExpression(q, P_LOW);
        printByte('}');
      }
      q = q.next;
    }
    printByte('`');
    inFor = sv;
    return;
  }
  if (t == ARR) {
    sv = inFor;
    inFor = 0;
    printByte('[');
    e = n.a;
    while (e) {
      if (e.type == HOLE) {
        printByte(',');
      } else {
        printExpression(e, P_COMMA);
        if (e.next) {
          printByte(',');
        }
      }
      e = e.next;
    }
    printByte(']');
    inFor = sv;
    return;
  }
  if (t == OBJ) {
    if ((output == statementStart) | (output == arrowStart)) {
      printByte('(');
      printObject(n);
      printByte(')');
    } else {
      printObject(n);
    }
    return;
  }
  if (t == FN) {
    if (hasFlag(n, F_ARROW)) {
      if (lvl >= P_ASSIGN) {
        parenthesize(n, P_LOW);
        return;
      }
      printFunctionBody(n);
      return;
    }
    if ((output == statementStart) | (output == exportStart)) {
      printByte('(');
      printFunction(n);
      printByte(')');
    } else {
      printFunction(n);
    }
    return;
  }
  if (t == CLASS) {
    if ((output == statementStart) | (output == exportStart)) {
      printByte('(');
      printClass(n);
      printByte(')');
    } else {
      printClass(n);
    }
    return;
  }
  if (t == UNARY) {
    if (lvl >= P_PREFIX) {
      parenthesize(n, P_LOW);
      return;
    }
    s = load32(n.op << 2, OPS);
    k = stringLength(s);
    op = byteAt(s);
    if (charClass(op) & 1) {
      printWord(s, k);
    } else {
      if (((op == '+') | (op == '-')) & (previousByte(1) == op)) {
        printByte(' ');
      }
      if ((op == '-') & (previousByte(1) == '!') & ((previousByte(2) == '<') & (load8(s, 1) == '-'))) {
        printByte(' ');
      }
      if ((op == '!') & (previousByte(1) == '<')) {
        printByte(' ');
      }
      printBytes(s, k);
    }
    printExpression(n.a, 17);
    return;
  }
  if (t == POSTFIX) {
    if (lvl >= P_POSTFIX) {
      parenthesize(n, P_LOW);
      return;
    }
    printExpression(n.a, P_POSTFIX);
    printBytes(load32(n.op << 2, OPS), 2);
    return;
  }
  if (t == BIN) {
    op = n.op;
    p = precedence(op);
    if ((lvl >= p) | ((op == O_IN) & inFor)) {
      parenthesize(n, P_LOW);
      return;
    }
    s = load32(op << 2, OPS);
    l = select(p, p - 1, op == O_POW);
    r = select(p - 1, p, op == O_POW);
    if (op == O_POW) {
      k = n.a.type;
      if ((k == UNARY) | (k == AWAIT) | ((k == UNDEF) | ((k == TRU) | (k == FAL)))) {
        l = P_PREFIX;
      }
    }
    if (op == O_NULLISH) {
      if ((n.a.type == BIN) & ((n.a.op == O_OR) | (n.a.op == O_AND))) {
        l = P_PREFIX;
      }
      if ((n.b.type == BIN) & ((n.b.op == O_OR) | (n.b.op == O_AND))) {
        r = P_PREFIX;
      }
    }
    printExpression(n.a, l);
    if (charClass(byteAt(s)) & 1) {
      printCString(s);
    } else {
      if ((byteAt(s) == '>') & ((previousByte(1) == '-') & (previousByte(2) == '-'))) {
        printByte(' ');
      }
      printBytes(s, stringLength(s));
    }
    printExpression(n.b, r);
    return;
  }
  if (t == ASSIGN) {
    if ((lvl >= P_ASSIGN) | ((n.a.type == OBJ) & ((output == statementStart) | (output == arrowStart)))) {
      parenthesize(n, P_LOW);
      return;
    }
    printExpression(n.a, P_POSTFIX);
    s = load32(n.op << 2, OPS);
    printBytes(s, stringLength(s));
    printExpression(n.b, 3);
    return;
  }
  if (t == COND) {
    if (lvl >= P_COND) {
      parenthesize(n, P_LOW);
      return;
    }
    printExpression(n.a, P_COND);
    printByte('?');
    sv = inFor;
    inFor = 0;
    printExpression(n.b, P_COMMA);
    inFor = sv;
    printByte(':');
    printExpression(n.c, P_COMMA);
    return;
  }
  if (t == SEQ) {
    if (lvl >= P_COMMA) {
      parenthesize(n, P_LOW);
      return;
    }
    e = n.a;
    while (e) {
      printExpression(e, P_COMMA);
      if (e.next) {
        printByte(',');
      }
      e = e.next;
    }
    return;
  }
  if (t == CALL) {
    if (lvl >= P_CALL) {
      parenthesize(n, P_LOW);
      return;
    }
    printReceiver(n);
    if (hasFlag(n, F_OPT)) {
      printBytes(lit("?."));
    }
    printArguments(n.b);
    return;
  }
  if (t == NEW) {
    if (lvl >= P_CALL) {
      parenthesize(n, P_LOW);
      return;
    }
    printCString("new");
    if (needsNewParens(n.a)) {
      parenthesize(n.a, P_LOW);
    } else {
      printExpression(n.a, P_POSTFIX);
    }
    if ((n.b != 0) | (lvl >= P_POSTFIX)) {
      printArguments(n.b);
    }
    return;
  }
  if (t == DOT) {
    st = output;
    printReceiver(n);
    if (hasFlag(n, F_OPT)) {
      printByte('?');
    } else if (n.a.type == NUM) {
      plain = 1;
      q = st;
      loop {
        if (q >=u output) break;
        if (!isDigit(byteAt(q)) & (byteAt(q) != ' ')) {
          plain = 0;
        }
        q = q + 1;
      }
      if (plain) {
        printByte('.');
      }
    }
    printByte('.');
    printBytes(Atom(n.x).s, Atom(n.x).length);
    return;
  }
  if (t == INDEX) {
    printReceiver(n);
    if (hasFlag(n, F_OPT)) {
      printBytes(lit("?."));
    }
    if (n.b.type == PRIV) {
      if (!hasFlag(n, F_OPT)) {
        printByte('.');
      }
      printIdentifier(n.b);
      return;
    }
    sv = inFor;
    inFor = 0;
    printByte('[');
    printExpression(n.b, P_LOW);
    printByte(']');
    inFor = sv;
    return;
  }
  if (t == SPREAD) {
    printBytes(lit("..."));
    printExpression(n.a, P_COMMA);
    return;
  }
  if (t == YIELD) {
    if (lvl >= P_ASSIGN) {
      parenthesize(n, P_LOW);
      return;
    }
    printCString("yield");
    if (n.op) {
      printByte('*');
    }
    if (n.a) {
      printExpression(n.a, P_COMMA);
    }
    return;
  }
  if (t == AWAIT) {
    if (lvl >= P_PREFIX) {
      parenthesize(n, P_LOW);
      return;
    }
    printCString("await");
    printExpression(n.a, 17);
    return;
  }
  if (t == IMPCALL) {
    if (lvl >= P_CALL) {
      parenthesize(n, P_LOW);
      return;
    }
    printCString("import");
    printArguments(n.a);
    return;
  }
  fail("internal: unknown expression", source);
}

fn printSemicolon() {
  if (pendingSemi) {
    printByte(';');
  }
  pendingSemi = 0;
}

fn printDeclarations(v: Node) {
  let d: Node;

  if (v.op == DVAR) {
    printCString("var");
  } else if (v.op == DLET) {
    printCString("let");
  } else {
    printCString("const");
  }
  d = v.a;
  while (d) {
    printExpression(d.a, P_POSTFIX);
    if (d.b) {
      printByte('=');
      printExpression(d.b, P_COMMA);
    }
    if (d.next) {
      printByte(',');
    }
    d = d.next;
  }
}

fn printBody(s: Node) {
  if (s.type == EMPTY) {
    printByte(';');
    pendingSemi = 0;
    return;
  }
  if (s.type == BLOCK) {
    printBlock(s.a);
    return;
  }
  if (hasBlockDeclarations(s)) {
    s.next = 0;
    printBlock(s);
    return;
  }
  printStatement(s);
}

fn dangling(s: Node) -> i32 {
  let t: i32;

  do {
    t = s.type;
    if (t == IF) {
      if (!s.c) return 1;
      s = s.c;
      continue;
    }
    if ((t == FOR) | (t == FORIN)) {
      s = s.d;
      continue;
    }
    if (t == WITH) {
      s = s.b;
      continue;
    }
    if (t == LABEL) {
      s = s.a;
      continue;
    }
  }
  return 0;
}

fn printFrom(n: Node) {
  printQuoted(n.x, n.y, 0);
  if (n.d) {
    printBytes(lit("with"));
    printObject(n.d);
  }
  pendingSemi = 1;
}

fn printName(k: Node) {
  if (hasFlag(k, F_IDENT)) {
    printWord(k.x, k.y);
  } else {
    printString(k, 0);
  }
}

fn printLabel(l: i32) {
  printWord(LBUF, labelName(l));
}

fn printStatement(s: Node) {
  let t: i32, k: i32, e: Node, c: Node, eq: i32, y: Symbol;

  printSemicolon();
  t = s.type;
  if (t == EXPR) {
    statementStart = output;
    printExpression(s.a, P_LOW);
    pendingSemi = 1;
    return;
  }
  if (t == VAR) {
    printDeclarations(s);
    pendingSemi = 1;
    return;
  }
  if (t == FDECL) {
    printFunction(s.a);
    pendingSemi = 0;
    return;
  }
  if (t == CDECL) {
    printClass(s.a);
    pendingSemi = 0;
    return;
  }
  if (t == RETURN) {
    printCString("return");
    if (s.a) {
      printExpression(s.a, P_LOW);
    }
    pendingSemi = 1;
    return;
  }
  if (t == THROW) {
    printCString("throw");
    printExpression(s.a, P_LOW);
    pendingSemi = 1;
    return;
  }
  if ((t == BREAK) | (t == CONTINUE)) {
    if (t == BREAK) {
      printCString("break");
    } else {
      printCString("continue");
    }
    if (s.a) {
      printLabel(s.a);
    }
    pendingSemi = 1;
    return;
  }
  if (t == DEBUGGER) {
    printCString("debugger");
    pendingSemi = 1;
    return;
  }
  if (t == EMPTY) {
    printByte(';');
    return;
  }
  if (t == DIRECTIVE) {
    printBytes(s.x, s.y);
    pendingSemi = 1;
    return;
  }
  if (t == BLOCK) {
    printBlock(s.a);
    return;
  }
  if (t == IF) {
    printCString("if(");
    printExpression(s.a, P_LOW);
    printByte(')');
    if (s.c ? dangling(s.b) : 0) {
      printBlock(select(s.b.a, s.b, s.b.type == BLOCK));
    } else {
      printBody(s.b);
    }
    if (s.c) {
      printSemicolon();
      printCString("else");
      printBody(s.c);
    }
    return;
  }
  if (t == FOR) {
    printCString("for(");
    inFor = 1;
    if (s.a) {
      if (s.a.type == VAR) {
        printDeclarations(s.a);
      } else {
        statementStart = output;
        printExpression(s.a, P_LOW);
      }
    }
    inFor = 0;
    printByte(';');
    if (s.b) {
      printExpression(s.b, P_LOW);
    }
    printByte(';');
    if (s.c) {
      printExpression(s.c, P_LOW);
    }
    printByte(')');
    printBody(s.d);
    return;
  }
  if (t == FORIN) {
    printCString("for");
    if (s.op == 2) {
      printBytes(lit(" await"));
    }
    printByte('(');
    inFor = 1;
    if (s.a.type == VAR) {
      printDeclarations(s.a);
    } else {
      statementStart = 0;
      e = 0;
      if (s.a.type == ID) {
        y = symbolOf(s.a);
        if ((s.op == 1) & (rootSymbol(y).name == A_async.s)) {
          e = 1;
        }
        if ((s.a.x == A_async) & (y.fixed != 0)) {
          e = 1;
        }
      }
      if (e) {
        printByte('(');
        printIdentifier(s.a);
        printByte(')');
      } else {
        printExpression(s.a, P_POSTFIX);
      }
    }
    inFor = 0;
    if (s.op) {
      printCString("of");
      printExpression(s.b, P_COMMA);
    } else {
      printCString("in");
      printExpression(s.b, P_LOW);
    }
    printByte(')');
    printBody(s.d);
    return;
  }
  if (t == DOWHILE) {
    printCString("do");
    printBody(s.a);
    printSemicolon();
    printCString("while");
    printByte('(');
    printExpression(s.b, P_LOW);
    printByte(')');
    pendingSemi = 1;
    return;
  }
  if (t == TRY) {
    printCString("try");
    printBlock(s.a.a);
    if (s.c) {
      printBytes(lit("catch"));
      if (s.b) {
        printByte('(');
        printExpression(s.b, P_POSTFIX);
        printByte(')');
      }
      printBlock(s.c.a);
    }
    if (s.d) {
      printBytes(lit("finally"));
      printBlock(s.d.a);
    }
    return;
  }
  if (t == SWITCH) {
    printCString("switch(");
    printExpression(s.a, P_LOW);
    printBytes(lit("){"));
    c = s.b;
    while (c) {
      printSemicolon();
      if (c.a) {
        printCString("case");
        printExpression(c.a, P_LOW);
      } else {
        printCString("default");
      }
      printByte(':');
      printStatements(c.b);
      c = c.next;
    }
    printByte('}');
    pendingSemi = 0;
    return;
  }
  if (t == LABEL) {
    printLabel(s);
    printByte(':');
    printBody(s.a);
    return;
  }
  if (t == WITH) {
    printCString("with(");
    printExpression(s.a, P_LOW);
    printByte(')');
    printBody(s.b);
    return;
  }
  if (t == IMPORT) {
    printCString("import");
    if (s.a) {
      printIdentifier(s.a);
      k = 1;
    }
    if (s.b) {
      if (k) {
        printByte(',');
      }
      printBytes(lit("*as"));
      printIdentifier(s.b);
      k = 1;
    }
    if (s.op == 2) {
      if (k) {
        printByte(',');
      }
      printByte('{');
      e = s.c;
      while (e) {
        if (sameKey(e.a, e.b) & hasFlag(e.b, F_IDENT)) {
          printIdentifier(e.a);
        } else {
          printName(e.b);
          printCString("as");
          printIdentifier(e.a);
        }
        if (e.next) {
          printByte(',');
        }
        e = e.next;
      }
      printByte('}');
      k = 1;
    }
    if (k) {
      printCString("from");
    }
    printFrom(s);
    return;
  }
  if (t == EXPNAMED) {
    printCString("export");
    printByte('{');
    e = s.a;
    while (e) {
      if (e.a) {
        printIdentifier(e.a);
        eq = sameKey(e.a, e.b);
      } else {
        printName(e.c);
        eq = (e.c.y == e.b.y) & equalBytes(e.c.x, e.b.x, e.b.y);
      }
      if (!eq) {
        printCString("as");
        printName(e.b);
      }
      if (e.next) {
        printByte(',');
      }
      e = e.next;
    }
    printByte('}');
    if (s.op) {
      printBytes(lit("from"));
      printFrom(s);
    }
    pendingSemi = 1;
    return;
  }
  if (t == EXPALL) {
    printCString("export");
    printByte('*');
    if (s.b) {
      printBytes(lit("as"));
      printName(s.b);
    }
    printCString("from");
    printFrom(s);
    return;
  }
  if (t == EXPDECL) {
    printCString("export");
    printStatement(s.a);
    return;
  }
  if (t == EXPDEF) {
    printCString("export default");
    if ((s.a.type == FDECL) | (s.a.type == CDECL)) {
      printStatement(s.a);
    } else {
      printByte(' ');
      exportStart = output;
      printExpression(s.a, P_COMMA);
      pendingSemi = 1;
    }
    return;
  }
  fail("internal: unknown statement", source);
}

fn printStatements(l: Node) {
  while (l) {
    printStatement(l);
    l = l.next;
  }
}
