global scope: Scope = 0;
global functionScope: Scope = 0;
global keepTopLevel: i32 = 0;
global withDepth: i32 = 0;
global labels: Label = 0;

fn pushScope(isFunction: i32) -> Scope {
  let child: Scope = zalloc(sizeof(Scope));
  child.up = scope;
  if (scope) {
    child.sibling = scope.child;
    scope.child = child;
  }
  child.fn = isFunction;
  scope = child;
  return child;
}

fn popScope() {
  let symbol: Symbol = scope.symbols;
  while (symbol) {
    symbol.atom.current = symbol.shadow;
    symbol = symbol.next;
  }
  scope = scope.up;
}

fn declareSymbol(atom: Atom, kind: i32) -> Symbol {
  let symbol: Symbol = atom.current;
  if (symbol) {
    if (symbol.scope == scope) {
      symbol.declarations = symbol.declarations + 1;
      if ((symbol.kind == DVAR) | (symbol.kind == DFUNC)) {
        symbol.kind = kind;
      }
      return symbol;
    }
  }
  symbol = zalloc(sizeof(Symbol));
  symbol.atom = atom;
  symbol.kind = kind;
  symbol.declarations = 1;
  symbol.scope = scope;
  symbol.shadow = atom.current;
  symbol.next = scope.symbols;
  scope.symbols = symbol;
  atom.current = symbol;
  if ((atom == A_arguments) | (keepTopLevel & !scope.up)) {
    symbol.fixed = 1;
  }
  return symbol;
}

fn declareSymbols(declaration: Declaration) {
  while (declaration) {
    discard declareSymbol(declaration.atom, declaration.kind);
    declaration = declaration.next;
  }
}

fn rootSymbol(symbol: Symbol) -> Symbol {
  while (symbol.link) {
    symbol = symbol.link;
  }
  return symbol;
}

fn resolveSymbol(node: Node) -> Symbol {
  let atom: Atom, symbol: Symbol;

  atom = node.x;
  symbol = atom.current;
  if (!symbol) {
    symbol = atom.globalSymbol;
    if (!symbol) {
      symbol = zalloc(sizeof(Symbol));
      atom.globalSymbol = symbol;
      symbol.atom = atom;
      symbol.kind = DGLOBAL;
      symbol.fixed = 1;
      atom.reserved = 1;
    }
  }
  node.a = symbol;
  symbol.uses = symbol.uses + 1;
  if (!hasFlag(node, F_DECL)) {
    symbol.refs = symbol.refs + 1;
  }
  if (withDepth) {
    symbol.fixed = 1;
    symbol.declarations = 1;
  }
  return symbol;
}

fn bindReference(node: i32) {
  discard resolveSymbol(node);
}

fn linkHoisted(a: Atom) {
  let f: Symbol, s: Symbol;

  f = a.current;
  while (f) {
    if (f.scope == functionScope) break;
    f = f.shadow;
  }
  if (!f) return;
  s = a.current;
  loop {
    if (s == f) break;
    s.link = f;
    s.declarations = 99;
    f.declarations = 99;
    s = s.shadow;
  }
}

fn bindList(n: Node) {
  while (n) {
    bindNode(n);
    n = n.next;
  }
}

fn bindPattern(n: Node) {
  let t: i32, e: Node, s: Symbol;

  if (!n) return;
  t = n.type;
  if (t == ID) {
    s = resolveSymbol(n);
    if (!hasFlag(n, F_DECL)) {
      s.writes = s.writes + 1;
    }
    return;
  }
  if (t == ARR) {
    e = n.a;
    while (e) {
      bindPattern(e);
      e = e.next;
    }
    return;
  }
  if (t == OBJ) {
    e = n.a;
    while (e) {
      if (e.type == SPREAD) {
        bindPattern(e.a);
      } else {
        addFlags(e, F_PAT);
        if (hasFlag(e, F_COMPUTED)) {
          bindNode(e.a);
        }
        bindPattern(e.b);
      }
      e = e.next;
    }
    return;
  }
  if (t == ASSIGN) {
    bindPattern(n.a);
    bindNode(n.b);
    return;
  }
  if (t == SPREAD) {
    bindPattern(n.a);
    return;
  }
  if (t == HOLE) return;
  bindNode(n);
}

fn declareParameters(p: Node) {
  let n: Node, e: Node, v: Node, c: Node;

  while (p) {
    n = p;
    loop {
      if (!((n.type == ASSIGN) | (n.type == SPREAD))) break;
      n = n.a;
    }
    if (n.type == ID) {
      discard declareSymbol(n.x, DPARAM);
    } else if (n.type == ARR) {
      declareParameters(n.a);
    } else if (n.type == OBJ) {
      e = n.a;
      while (e) {
        v = select(e.a, e.b, e.type == SPREAD);
        loop {
          if (v.type != ASSIGN) break;
          v = v.a;
        }
        if (v.type == ID) {
          discard declareSymbol(v.x, DPARAM);
        } else {
          c = alloc(sizeof(Node));
          memory.copy(c, v, sizeof(Node));
          c.next = 0;
          declareParameters(c);
        }
        e = e.next;
      }
    }
    p = p.next;
  }
}

fn bindFunction(n: Node) {
  let f: FunctionContext, of: i32, ol: i32, p: Node;

  f = n.x;
  of = functionScope;
  ol = labels;
  labels = 0;
  discard pushScope(1);
  functionScope = scope;
  declareParameters(n.b);
  p = n.b;
  while (p) {
    bindPattern(p);
    p = p.next;
  }
  declareSymbols(f.vars);
  declareSymbols(f.top.declarations);
  bindList(n.c);
  popScope();
  functionScope = of;
  labels = ol;
}

fn bindClass(n: Node) {
  let m: Node, of: i32;

  if (n.b) {
    bindNode(n.b);
  }
  discard pushScope(0);
  m = n.c;
  while (m) {
    if (m.a) {
      if (m.a.type == PRIV) {
        discard declareSymbol(m.a.x, DPRIV);
      }
    }
    m = m.next;
  }
  m = n.c;
  while (m) {
    if (hasFlag(m, F_COMPUTED) | (m.a ? m.a.type == PRIV : 0)) {
      bindNode(m.a);
    }
    if (m.b) {
      if (m.op == M_FIELD) {
        of = functionScope;
        discard pushScope(1);
        functionScope = scope;
        bindNode(m.b);
        popScope();
        functionScope = of;
      } else {
        bindNode(m.b);
      }
    }
    m = m.next;
  }
  popScope();
}

fn fixPattern(p: Node) {
  let q: Node, t: i32;

  t = p.type;
  if (t == ID) {
    symbolOf(p).fixed = 1;
    return;
  }
  if ((t == ASSIGN) | (t == SPREAD)) {
    fixPattern(p.a);
    return;
  }
  if ((t == ARR) | (t == OBJ)) {
    q = p.a;
    while (q) {
      if (t == ARR) {
        fixPattern(q);
      } else {
        fixPattern(select(q.a, q.b, q.type == SPREAD));
      }
      q = q.next;
    }
  }
}

fn bindChildren(n: Node) {
  let k: i32, f: i32, c: i32;

  k = load8(n.type, KID);
  f = n + Node.a;
  while (k) {
    c = load32(f);
    if (c) {
      if ((k & 3) == 1) {
        bindNode(c);
      }
      if ((k & 3) == 2) {
        bindList(c);
      }
    }
    k = k >>> 2;
    f = f + 4;
  }
}

fn pushBlockScope(n: Node) {
  discard pushScope(0);
  declareSymbols(Block(n.x).declarations);
}

fn bindNode(n: Node) {
  let t: i32, f: Node, e: Node, d: Node, s: Node, l: Label, c: Node;

  t = n.type;
  if ((t == ID) | (t == PRIV)) {
    bindReference(n);
    return;
  }
  if ((t <=u META) & (t != TPL)) return;
  if ((t == DOT) | (t == EXPR)) {
    bindNode(n.a);
    return;
  }
  if (t == BIN) {
    loop {
      if (n.type != BIN) break;
      bindNode(n.b);
      n = n.a;
    }
    bindNode(n);
    return;
  }
  if (t == FN) {
    if (n.a) {
      discard pushScope(0);
      discard declareSymbol(n.a.x, DNAME);
      bindReference(n.a);
      bindFunction(n);
      popScope();
    } else {
      bindFunction(n);
    }
    return;
  }
  if (t == FDECL) {
    f = n.a;
    if (f.a) {
      bindReference(f.a);
      if (scope != functionScope) {
        linkHoisted(f.a.x);
      }
    }
    bindFunction(f);
    return;
  }
  if (t == CDECL) {
    if (n.a.a) {
      bindReference(n.a.a);
    }
    bindClass(n.a);
    return;
  }
  if (t == CLASS) {
    if (n.a) {
      discard pushScope(0);
      discard declareSymbol(n.a.x, DNAME);
      bindReference(n.a);
      bindClass(n);
      popScope();
    } else {
      bindClass(n);
    }
    return;
  }
  if (t == OBJ) {
    e = n.a;
    while (e) {
      if (e.type == SPREAD) {
        bindNode(e.a);
      } else {
        if (hasFlag(e, F_COMPUTED)) {
          bindNode(e.a);
        }
        bindNode(e.b);
      }
      e = e.next;
    }
    return;
  }
  if (t == ASSIGN) {
    bindPattern(n.a);
    bindNode(n.b);
    return;
  }
  if (t == UNARY) {
    bindNode(n.a);
    if (((n.op == O_INC) | (n.op == O_DEC)) & (n.a.type == ID)) {
      countWrites(n.a, 1);
    }
    return;
  }
  if (t == POSTFIX) {
    bindNode(n.a);
    if (n.a.type == ID) {
      countWrites(n.a, 1);
    }
    return;
  }
  if (t == CALL) {
    bindNode(n.a);
    bindList(n.b);
    if (isGlobal(n.a, A_eval)) {
      s = scope;
      while (s) {
        Scope(s).eval = 1;
        s = Scope(s).up;
      }
    }
    return;
  }
  if (t == VAR) {
    d = n.a;
    while (d) {
      if ((n.op == DVAR) & (d.a.type == ID) & (scope != functionScope)) {
        if (Atom(d.a.x).current.scope != functionScope) {
          linkHoisted(d.a.x);
        }
      }
      bindPattern(d.a);
      if (d.b) {
        bindNode(d.b);
      }
      d = d.next;
    }
    return;
  }
  if (t == BLOCK) {
    pushBlockScope(n);
    bindList(n.a);
    popScope();
    return;
  }
  if (t == FOR) {
    pushBlockScope(n);
    if (n.a) {
      bindNode(n.a);
    }
    if (n.b) {
      bindNode(n.b);
    }
    if (n.c) {
      bindNode(n.c);
    }
    bindNode(n.d);
    popScope();
    return;
  }
  if (t == FORIN) {
    pushBlockScope(n);
    if (n.a.type == VAR) {
      bindNode(n.a);
    } else {
      bindPattern(n.a);
    }
    bindNode(n.b);
    bindNode(n.d);
    popScope();
    return;
  }
  if (t == TRY) {
    bindNode(n.a);
    if (n.c) {
      pushBlockScope(n);
      if (n.b) {
        bindPattern(n.b);
      }
      bindNode(n.c);
      popScope();
    }
    if (n.d) {
      bindNode(n.d);
    }
    return;
  }
  if (t == SWITCH) {
    bindNode(n.a);
    pushBlockScope(n);
    c = n.b;
    while (c) {
      if (c.a) {
        bindNode(c.a);
      }
      bindList(c.b);
      c = c.next;
    }
    popScope();
    return;
  }
  if (t == LABEL) {
    l = alloc(sizeof(Label));
    l.up = labels;
    l.n = n;
    labels = l;
    n.op = l.up ? l.up.n.op + 1 : 0;
    bindNode(n.a);
    labels = l.up;
    return;
  }
  if ((t == BREAK) | (t == CONTINUE)) {
    if (n.x) {
      l = labels;
      while (l) {
        if (l.n.x == n.x) break;
        l = l.up;
      }
      if (!l) {
        fail("undefined label", source);
      }
      n.a = l.n;
      l.n.y = l.n.y + 1;
    }
    return;
  }
  if (t == WITH) {
    bindNode(n.a);
    withDepth = withDepth + 1;
    bindNode(n.b);
    withDepth = withDepth - 1;
    return;
  }
  if (t == IMPORT) {
    if (n.a) {
      bindReference(n.a);
    }
    if (n.b) {
      bindReference(n.b);
    }
    s = n.c;
    while (s) {
      bindReference(s.a);
      s = s.next;
    }
    return;
  }
  if (t == EXPNAMED) {
    s = n.a;
    while (s) {
      if (s.a) {
        bindReference(s.a);
      }
      s = s.next;
    }
    return;
  }
  if (t == EXPDECL) {
    bindNode(n.a);
    d = n.a;
    if (d.type == VAR) {
      e = d.a;
      while (e) {
        fixPattern(e.a);
        e = e.next;
      }
    } else if (d.a) {
      if (d.a.a) {
        symbolOf(d.a.a).fixed = 1;
      }
    }
    return;
  }
  bindChildren(n);
}

fn countWrites(id: i32, d: i32) {
  let s: Symbol = symbolOf(id);
  s.writes = s.writes + d;
}

fn dropNode(n: Node) {
  let t: i32, s: Symbol, k: i32, f: i32, c: Node;

  if (!n) return;
  t = n.type;
  if ((t == ID) | (t == PRIV)) {
    s = symbolOf(n);
    if (s) {
      s.uses = s.uses - 1;
      if (!hasFlag(n, F_DECL)) {
        s.refs = s.refs - 1;
      }
    }
    return;
  }
  if ((t == BREAK) | (t == CONTINUE)) {
    if (n.a) {
      n.a.y = n.a.y - 1;
    }
    return;
  }
  if (t == PROP) {
    if (!hasFlag(n, F_COMPUTED)) {
      if (n.a) {
        if (n.a.type != PRIV) {
          dropNode(n.b);
          return;
        }
      }
    }
  }
  if ((t == ASSIGN) | (t == POSTFIX) | ((t == UNARY) & ((n.op == O_INC) | (n.op == O_DEC)))) {
    if (n.a.type == ID) {
      countWrites(n.a, -1);
    }
  }
  k = load8(t, KID);
  f = n + Node.a;
  while (k) {
    c = load32(f);
    if (c) {
      if ((k & 3) == 1) {
        dropNode(c);
      }
      if ((k & 3) == 2) {
        while (c) {
          dropNode(c);
          c = c.next;
        }
      }
    }
    k = k >>> 2;
    f = f + 4;
  }
}

fn isGlobal(n: Node, a: i32) -> i32 {
  if (n.type != ID) return 0;
  if (n.x != a) return 0;
  return symbolOf(n).kind == DGLOBAL;
}

fn sameExpression(a: Node, b: Node) -> i32 {
  let t: i32, k: i32, f: i32, g: i32, p: Node, q: Node;

  if (a == b) return 1;
  if (!a | !b) return 0;
  t = a.type;
  if ((t != b.type) | (a.op != b.op)) return 0;
  block {
    if ((t == ID) | (t == PRIV)) return a.a == b.a;
    if ((t == NUM) | (t == BIG) | ((t == STR) | (t == REGEX) | (t == TQ))) {
      return (a.y == b.y) & equalBytes(a.x, b.x, a.y);
    }
    if ((t == THIS) | (t == NUL) | ((t == TRU) | (t == FAL)) | ((t == UNDEF) | (t == INF) | ((t == SUPER) | (t == HOLE)))) {
      return 1;
    }
    if (t == DOT) {
      if (a.x != b.x) return 0;
      break;
    }
    if ((t == UNARY) | (t == BIN) | ((t == INDEX) | (t == CALL)) | ((t == NEW) | (t == COND) | ((t == ARR) | (t == SEQ)) | ((t == SPREAD) | (t == ASSIGN) | ((t == AWAIT) | (t == POSTFIX))))) break;
    return 0;
  }
  if ((a.flags ^ b.flags) & 6) return 0;
  k = load8(t, KID);
  f = a + Node.a;
  g = b + Node.a;
  while (k) {
    p = load32(f);
    q = load32(g);
    if ((k & 3) == 1) {
      if (!p != !q) return 0;
      if (p) {
        if (!sameExpression(p, q)) return 0;
      }
    }
    if ((k & 3) == 2) {
      loop {
        if (!p | !q) break;
        if (!sameExpression(p, q)) return 0;
        p = p.next;
        q = q.next;
      }
      if (p | q) return 0;
    }
    k = k >>> 2;
    f = f + 4;
    g = g + 4;
  }
  return 1;
}

global integer: i64 = 0n;

fn integerValue(n: Node) -> i32 {
  let r: i64, s: i32, e: i32, x: i32;

  if ((n.type == UNARY) & (n.op == O_NEG)) {
    if (!integerValue(n.a)) return 0;
    if (!integer) return 0;
    integer = 0n - integer;
    return 1;
  }
  if ((n.type != NUM) | (n.y >u 15)) return 0;
  s = n.x;
  e = s + n.y;
  loop {
    if (s >=u e) break;
    if (byteAt(s) - '0' >=u 10) break;
    r = r * 10n + extendU(byteAt(s) - '0');
    s = s + 1;
  }
  if (s == n.x) return 0;
  if (s <u e) {
    if ((byteAt(s) != 'e') | (load8(s, 1) == '-')) return 0;
    s = s + 1;
    loop {
      if (s >=u e) break;
      x = x * 10 + (byteAt(s) - '0');
      s = s + 1;
    }
    if (x > 14) return 0;
    while (x) {
      x = x - 1;
      r = r * 10n;
      if (r > 9007199254740991n) return 0;
    }
  }
  integer = r;
  return r <= 9007199254740991n;
}

enum {
  TY_UNK, TY_BOOL, TY_NUM, TY_STR, TY_NULL, TY_UNDEF, TY_BIG
}

fn staticType(n: Node) -> i32 {
  let t: i32, op: i32, a: i32, l: i32;

  t = n.type;
  op = n.op;
  if ((t == TRU) | (t == FAL)) return TY_BOOL;
  if ((t == NUM) | (t == INF)) return TY_NUM;
  if (t == STR) return TY_STR;
  if (t == NUL) return TY_NULL;
  if (t == UNDEF) return TY_UNDEF;
  if (t == BIG) return TY_BIG;
  if (t == TPL) return select(0, TY_STR, n.b);
  if (t == UNARY) {
    if ((op == O_NOT) | (op == O_DELETE)) return TY_BOOL;
    if (op == O_TYPEOF) return TY_STR;
    if (op == O_VOID) return TY_UNDEF;
    if (op == O_POS) return TY_NUM;
    if (op == O_NEG) {
      if (staticType(n.a) == TY_NUM) return TY_NUM;
    }
    return 0;
  }
  if (t == BIN) {
    if ((op >=u O_EQ) & (op <=u O_INSTOF)) return TY_BOOL;
    if ((op == O_AND) | (op == O_OR) | (op == O_NULLISH)) {
      a = staticType(n.a);
      return select(a, 0, (a != 0) & (a == staticType(n.b)));
    }
    if (op == O_ADD) {
      if (staticType(n.a) == TY_STR) return TY_STR;
      if (staticType(n.b) == TY_STR) return TY_STR;
    }
    if (op == O_USHR) return TY_NUM;
    return 0;
  }
  if (t == COND) {
    a = staticType(n.b);
    return select(a, 0, (a != 0) & (a == staticType(n.c)));
  }
  if (t == SEQ) return staticType(tailOf(n.a));
  if (t == ASSIGN) {
    if (op == O_ASG) return staticType(n.b);
    return 0;
  }
  return 0;
}

fn truthiness(n: Node) -> i32 {
  let t: i32, a: i32, b: i32;

  t = n.type;
  if ((t == TRU) | (t == INF)) return 1;
  if ((t == FAL) | ((t == NUL) | (t == UNDEF))) return 0;
  if (t == STR) return n.y >u 0;
  if (t == NUM) {
    if (integerValue(n)) return integer != 0n;
    return !((n.y == 1) & (byteAt(n.x) == '0'));
  }
  if ((t == FN) | (t == REGEX)) return 1;
  if (t == UNARY) {
    if (n.op == O_NOT) {
      a = truthiness(n.a);
      return select(-1, !a, a < 0);
    }
    if (integerValue(n)) return integer != 0n;
    return -1;
  }
  if (t == BIN) {
    if ((n.op != O_AND) & (n.op != O_OR)) return -1;
    a = truthiness(n.a);
    b = truthiness(n.b);
    if ((a < 0) | (b < 0)) return -1;
    return select(a & b, a | b, n.op == O_AND);
  }
  return -1;
}

fn isPrimitive(n: Node) -> i32 {
  let t: i32 = n.type;
  if ((t == NUM) | (t == STR) | ((t == NUL) | (t == TRU)) | ((t == FAL) | (t == UNDEF) | ((t == BIG) | (t == INF)))) {
    return 1;
  }
  if ((t == UNARY) & (n.op == O_NEG)) return integerValue(n);
  return 0;
}

fn min(a: i32, b: i32) -> i32 {
  return select(a, b, a < b);
}

fn effectLevel(n: Node) -> i32 {
  let t: i32, op: i32, r: i32, k: i32, e: Node, s: Symbol, ta: i32, tb: i32;

  t = n.type;
  op = n.op;
  r = 2;
  if ((t == NUM) | (t == BIG) | ((t == STR) | (t == REGEX)) | ((t == TRU) | (t == FAL) | ((t == NUL) | (t == UNDEF)) | ((t == INF) | (t == FN) | ((t == HOLE) | (t == META))))) {
    return 2;
  }
  if (t == THIS) return 1;
  if (t == ID) {
    s = symbolOf(n);
    if (s.kind == DGLOBAL) return 0;
    if (s.writes | s.link | ((s.declarations >u 1) | s.fixed)) return 1;
    return select(1, 2, s.kind == DVAR);
  }
  if (t == UNARY) {
    if ((op == O_NOT) | (op == O_VOID)) return effectLevel(n.a);
    if (op == O_TYPEOF) {
      if (n.a.type == ID) return 1;
      return effectLevel(n.a);
    }
    if (op == O_NEG) {
      if (isPrimitive(n)) return 2;
    }
    return 0;
  }
  if (t == BIN) {
    block operands {
      block {
        if ((op == O_SEQ) | (op == O_SNE) | ((op == O_AND) | (op == O_OR) | (op == O_NULLISH))) break;
        ta = staticType(n.a);
        tb = staticType(n.b);
        if (!((op == O_EQ) | (op == O_NE) | ((op >=u O_LT) & (op <=u O_GE)) | ((op == O_ADD) & ((ta == tb) | ((ta == TY_STR) | (tb == TY_STR)))))) break operands;
        if ((ta != 0) & (tb != 0)) break;
        if (((op == O_EQ) | (op == O_NE)) & (n.b.type == NUL)) break;
        break operands;
      }
      return min(effectLevel(n.a), effectLevel(n.b));
    }
    return 0;
  }
  if (t == COND) return min(min(effectLevel(n.a), effectLevel(n.b)), effectLevel(n.c));
  if ((t == SEQ) | (t == ARR)) {
    e = n.a;
    while (e) {
      k = e.type == SPREAD ? 0 : effectLevel(e);
      r = min(r, k);
      e = e.next;
    }
    return r;
  }
  if (t == OBJ) {
    e = n.a;
    while (e) {
      if ((e.type == SPREAD) | hasFlag(e, F_COMPUTED)) return 0;
      r = min(r, effectLevel(e.b));
      e = e.next;
    }
    return r;
  }
  if (t == TPL) {
    if (n.b) return 0;
    e = n.a;
    while (e) {
      if (e.type != TQ) {
        k = staticType(e) ? effectLevel(e) : 0;
        r = min(r, k);
      }
      e = e.next;
    }
    return r;
  }
  return 0;
}
