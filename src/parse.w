global fnContext: FunctionContext = 0;
global currentBlock: Block = 0;
global noIn: i32 = 0;
global isModule: i32 = 0;
global annexB: i32 = 0;
global computedKey: i32 = 0;

fn isToken(t: i32) -> i32 {
  return tokenType == t;
}

fn unexpected() {
  fail(select("unexpected end of file", "unexpected token", isToken(T_EOF)), tokenStart);
}

fn expect(t: i32) {
  if (!isToken(t)) {
    unexpected();
  }
  nextToken();
}

fn consume(t: i32) -> i32 {
  if (isToken(t)) {
    nextToken();
    return 1;
  }
  return 0;
}

fn isIdentifier(a: i32) -> i32 {
  return isToken(T_ID) & (tokenAtom == a) & !escaped;
}

fn semicolon() {
  if (consume(T_SEMI)) return;
  if (isToken(T_RB) | isToken(T_EOF) | lineBreak) return;
  unexpected();
}

fn addDeclaration(l: i32, a: i32, kind: i32) {
  let d: Declaration = zalloc(sizeof(Declaration));
  d.atom = a;
  d.kind = kind;
  d.next = load32(l);
  store32(l, d);
}

fn declare(a: i32, kind: i32) {
  if (kind == DVAR) {
    addDeclaration(fnContext + FunctionContext.vars, a, kind);
  } else {
    addDeclaration(currentBlock + Block.declarations, a, kind);
  }
}

fn declarePattern(n: Node, kind: i32) {
  let t: i32, e: Node;

  if (!n) return;
  t = n.type;
  if (t == ID) {
    addFlags(n, F_DECL);
    if (kind >= 0) {
      declare(n.x, kind);
    }
    return;
  }
  if ((t == ASSIGN) | (t == SPREAD)) {
    declarePattern(n.a, kind);
    return;
  }
  if (t == ARR) {
    e = n.a;
    while (e) {
      declarePattern(e, kind);
      e = e.next;
    }
    return;
  }
  if (t == OBJ) {
    e = n.a;
    while (e) {
      if (e.type == SPREAD) {
        declarePattern(e.a, kind);
      } else {
        addFlags(e, F_PAT);
        declarePattern(e.b, kind);
      }
      e = e.next;
    }
    return;
  }
  if (t == HOLE) return;
  fail("invalid binding pattern", tokenStart);
}

fn pushBlock() -> Block {
  let b: Block = zalloc(sizeof(Block));
  b.up = currentBlock;
  currentBlock = b;
  return b;
}

fn popBlock() {
  let b: Block, d: Declaration, nx: i32, e: Declaration, clash: i32;

  b = currentBlock;
  currentBlock = b.up;
  d = b.annexB;
  while (d) {
    nx = d.next;
    clash = 0;
    e = currentBlock.declarations;
    while (e) {
      if ((e.atom == d.atom) & !((e.kind == DFUNC) & (currentBlock != fnContext.top))) {
        clash = 1;
        break;
      }
      e = e.next;
    }
    if (!clash) {
      d.next = currentBlock.annexB;
      currentBlock.annexB = d;
    }
    d = nx;
  }
}

fn pushFunction(fl: i32) -> FunctionContext {
  let f: FunctionContext = zalloc(sizeof(FunctionContext));
  f.up = fnContext;
  if (fnContext) {
    f.strict = fnContext.strict;
  }
  f.async = hasBits(fl, F_ASYNC);
  f.gen = hasBits(fl, F_GEN);
  f.arrow = hasBits(fl, F_ARROW);
  fnContext = f;
  f.top = pushBlock();
  return f;
}

fn hasBits(v: i32, f: i32) -> i32 {
  return (v & f) != 0;
}

fn popFunction() {
  let d: Declaration, nx: i32, e: Declaration, clash: i32, top: Block;

  top = fnContext.top;
  d = top.annexB;
  while (d) {
    nx = d.next;
    clash = 0;
    e = top.declarations;
    while (e) {
      if ((e.atom == d.atom) & (e.kind != DFUNC)) {
        clash = 1;
      }
      e = e.next;
    }
    if (!clash) {
      d.next = fnContext.vars;
      fnContext.vars = d;
      annexB = 1;
    }
    d = nx;
  }
  currentBlock = top.up;
  fnContext = fnContext.up;
}

fn parseIdentifier() -> Node {
  let n: Node;

  if (!isToken(T_ID)) {
    unexpected();
  }
  n = createNode(ID);
  n.x = tokenAtom;
  nextToken();
  return n;
}

fn parseRegex() -> Node {
  let p: i32, cls: i32, c: i32, n: i32;

  p = tokenStart + 1;
  loop {
    c = byteAt(p);
    if (c == '\\') {
      p = p + 1;
    } else if (c == '[') {
      cls = 1;
    } else if (c == ']') {
      cls = 0;
    } else {
      if ((c == '/') & !cls) break;
    }
    if ((c == '\n') | (c == '\r') | (p >=u sourceEnd)) {
      fail("unterminated regex", tokenStart);
    }
    p = p + 1;
  }
  p = p + 1;
  loop {
    if (!(charClass(byteAt(p)) & 3)) break;
    p = p + 1;
  }
  n = textNode(REGEX, tokenStart, p - tokenStart);
  cursor = p;
  nextToken();
  return n;
}

fn parseTemplate(tag: i32) -> Node {
  let n: Node, l: List, sv: i32, p: i32, s: i32, c: i32;

  n = createNode(TPL);
  n.b = tag;
  l = newList();
  sv = noIn;
  noIn = 0;
  p = cursor;
  loop {
    s = p;
    loop {
      c = byteAt(p);
      if (c == '`') break;
      if ((c == '$') & (load8(p, 1) == '{')) break;
      countByte(c);
      if (c == '\\') {
        p = p + 1;
      }
      if (p >=u sourceEnd) {
        fail("unterminated template", s);
      }
      p = p + 1;
    }
    append(l, textNode(TQ, s, p - s));
    if (byteAt(p) == '`') {
      cursor = p + 1;
      nextToken();
      break;
    }
    cursor = p + 2;
    nextToken();
    append(l, parseExpression());
    if (!isToken(T_RB)) {
      unexpected();
    }
    p = cursor;
  }
  noIn = sv;
  n.a = l.head;
  return n;
}

fn parseArrow(params: i32, fl: i32) -> Node {
  let n: Node, p: Node, sv: i32;

  nextToken();
  n = createNode(FN);
  n.flags = F_ARROW | fl;
  n.b = params;
  n.x = pushFunction(n.flags);
  p = params;
  while (p) {
    declarePattern(p, -1);
    p = p.next;
  }
  if (isToken(T_LB)) {
    sv = noIn;
    noIn = 0;
    nextToken();
    n.c = parseStatements();
    noIn = sv;
    popFunction();
    expect(T_RB);
  } else {
    n.c = unaryNode(RETURN, parseAssignment());
    popFunction();
  }
  return n;
}

fn parseArguments() -> Node {
  let l: List, sv: i32;

  l = newList();
  sv = noIn;
  noIn = 0;
  nextToken();
  loop {
    if (isToken(T_RP)) break;
    if (consume(T_ELL)) {
      append(l, unaryNode(SPREAD, parseAssignment()));
    } else {
      append(l, parseAssignment());
    }
    if (!isToken(T_RP)) {
      expect(T_COMMA);
    }
  }
  noIn = sv;
  nextToken();
  return l.head;
}

fn parseKey() -> Node {
  let k: Node, sv: i32, t: i32;

  computedKey = 0;
  t = tokenType;
  if (t == T_LS) {
    nextToken();
    sv = noIn;
    noIn = 0;
    k = parseAssignment();
    noIn = sv;
    expect(T_RS);
    computedKey = 1;
    return k;
  }
  if (t == T_STR) {
    k = textNode(STR, literalStart, literalLength);
    nextToken();
    return k;
  }
  if ((t == T_NUM) | (t == T_BIG)) {
    k = textNode(select(NUM, BIG, t == T_NUM), literalStart, literalLength);
    nextToken();
    return k;
  }
  if (t == T_PRIV) {
    k = createNode(PRIV);
    k.x = tokenAtom;
    nextToken();
    return k;
  }
  if ((t != T_ID) & !tokenAtom) {
    unexpected();
  }
  if ((t != T_ID) & !isWordToken(t)) {
    unexpected();
  }
  k = textNode(STR, tokenAtom.s, tokenAtom.length);
  addFlags(k, F_IDENT);
  nextToken();
  return k;
}

fn isWordToken(t: i32) -> i32 {
  return (t >=u K_BREAK) | ((t == O_IN) | (t == O_INSTOF) | ((t == O_TYPEOF) | ((t == O_VOID) | (t == O_DELETE))));
}

fn isModifier() -> i32 {
  let sv: i32, t: i32;

  sv = saveToken();
  nextToken();
  t = tokenType;
  if ((t == T_LP) | (t == T_COMMA) | ((t == T_COLON) | (t == O_ASG)) | ((t == T_SEMI) | (t == T_RB) | (t == T_EOF))) {
    restoreToken(sv);
    return 0;
  }
  return 1;
}

fn parseMember(cls: i32) -> Node {
  let m: Node, fl: i32, async: i32, gen: i32, kind: i32, f: Node, sv: i32, k: i32, a: i32, b: Node;

  m = createNode(PROP);
  kind = select(M_FIELD, M_INIT, cls);
  if (cls) {
    if (isIdentifier(A_static)) {
      if (isModifier()) {
        fl = fl | F_STATIC;
        if (isToken(T_LB)) {
          m.op = M_SBLOCK;
          m.flags = fl;
          f = createNode(FN);
          f.x = pushFunction(0);
          nextToken();
          f.c = parseStatements();
          popFunction();
          expect(T_RB);
          m.b = f;
          return m;
        }
      }
    }
  }
  if (isIdentifier(A_async)) {
    sv = saveToken();
    if (isModifier()) {
      if (lineBreak) {
        restoreToken(sv);
      } else {
        async = F_ASYNC;
      }
    }
  }
  if (isToken(O_MUL)) {
    nextToken();
    gen = F_GEN;
  }
  if (!(async | gen) & (isIdentifier(A_get) | isIdentifier(A_set))) {
    k = select(M_GET, M_SET, tokenAtom == A_get);
    sv = saveToken();
    if (isModifier()) {
      if (isToken(O_MUL)) {
        restoreToken(sv);
      } else {
        kind = k;
      }
    }
  }
  a = select(tokenAtom, 0, isToken(T_ID));
  m.a = parseKey();
  if (computedKey) {
    fl = fl | F_COMPUTED;
  }
  m.flags = fl;
  if (isToken(T_LP) | ((kind == M_GET) | (kind == M_SET))) {
    m.op = select(kind, M_METHOD, (kind == M_GET) | (kind == M_SET));
    m.b = parseFunction(async | gen | F_METHOD, 0);
    return m;
  }
  m.op = kind;
  if (cls) {
    sv = noIn;
    noIn = 0;
    if (consume(O_ASG)) {
      m.b = parseAssignment();
    }
    noIn = sv;
    semicolon();
    return m;
  }
  if (consume(T_COLON)) {
    m.b = parseAssignment();
    return m;
  }
  if (!a) {
    unexpected();
  }
  b = createNode(ID);
  b.x = a;
  m.b = b;
  addFlags(m, F_SHORT);
  if (consume(O_ASG)) {
    m.b = binaryNode(ASSIGN, O_ASG, m.b, parseAssignment());
    addFlags(m, F_PAT);
  }
  return m;
}

fn isArrow(n: Node) -> i32 {
  return (n.type == FN) & ((n.flags & 33) == F_ARROW);
}

fn parsePrimary() -> Node {
  let n: Node, a: i32, sv: i32, s2: i32, p: i32, l: List, must: i32, at: i32, c: i32, k: Node, d: Node;
  let t: i32 = tokenType;
  if (t == T_ID) {
    a = tokenAtom;
    if ((a == A_async) & !escaped) {
      sv = saveToken();
      nextToken();
      if (!lineBreak) {
        if (isToken(K_FUNCTION)) {
          nextToken();
          return parseFunction(F_ASYNC, 0);
        }
        if (isToken(T_ID)) {
          s2 = saveToken();
          p = parseIdentifier();
          if (isToken(T_ARROW)) return parseArrow(p, F_ASYNC);
          restoreToken(s2);
        }
      }
      restoreToken(sv);
    }
    n = parseIdentifier();
    if (isToken(T_ARROW) & !lineBreak) return parseArrow(n, 0);
    return n;
  }
  if (t == T_NUM) {
    n = textNode(NUM, literalStart, literalLength);
    nextToken();
    return n;
  }
  if (t == T_BIG) {
    n = textNode(BIG, literalStart, literalLength);
    nextToken();
    return n;
  }
  if (t == T_STR) {
    n = textNode(STR, literalStart, literalLength);
    nextToken();
    return n;
  }
  if (t == T_TPL) return parseTemplate(0);
  if ((t == O_DIV) | (t == O_ADIV)) return parseRegex();
  if (t == K_THIS) {
    nextToken();
    return createNode(THIS);
  }
  if (t == K_NULL) {
    nextToken();
    return createNode(NUL);
  }
  if (t == K_TRUE) {
    nextToken();
    return createNode(TRU);
  }
  if (t == K_FALSE) {
    nextToken();
    return createNode(FAL);
  }
  if (t == K_SUPER) {
    nextToken();
    return createNode(SUPER);
  }
  if (t == K_FUNCTION) {
    nextToken();
    return parseFunction(0, 0);
  }
  if (t == K_CLASS) return parseClass();
  if (t == T_PRIV) {
    n = createNode(PRIV);
    n.x = tokenAtom;
    nextToken();
    if (!isToken(O_IN)) {
      unexpected();
    }
    return n;
  }
  if (t == T_LS) {
    nextToken();
    sv = noIn;
    noIn = 0;
    l = newList();
    loop {
      if (isToken(T_RS)) break;
      if (isToken(T_COMMA)) {
        nextToken();
        append(l, createNode(HOLE));
        continue;
      }
      if (consume(T_ELL)) {
        append(l, unaryNode(SPREAD, parseAssignment()));
      } else {
        append(l, parseAssignment());
      }
      if (!isToken(T_RS)) {
        expect(T_COMMA);
      }
    }
    noIn = sv;
    nextToken();
    return unaryNode(ARR, l.head);
  }
  if (t == T_LB) {
    nextToken();
    sv = noIn;
    noIn = 0;
    l = newList();
    loop {
      if (isToken(T_RB)) break;
      if (consume(T_ELL)) {
        append(l, unaryNode(SPREAD, parseAssignment()));
      } else {
        append(l, parseMember(0));
      }
      if (!isToken(T_RB)) {
        expect(T_COMMA);
      }
    }
    noIn = sv;
    nextToken();
    return unaryNode(OBJ, l.head);
  }
  if (t == T_LP) {
    at = tokenStart;
    nextToken();
    sv = noIn;
    noIn = 0;
    l = newList();
    loop {
      if (isToken(T_RP)) break;
      must = 0;
      if (consume(T_ELL)) {
        append(l, unaryNode(SPREAD, parseAssignment()));
        must = 1;
      } else {
        append(l, parseAssignment());
      }
      if (!isToken(T_RP)) {
        expect(T_COMMA);
        must = 1;
      }
    }
    noIn = sv;
    nextToken();
    if (isToken(T_ARROW) & !lineBreak) return parseArrow(l.head, 0);
    if (must | !l.head) {
      fail("unexpected parenthesis", at);
    }
    n = l.head;
    if (n.next) {
      n = unaryNode(SEQ, n);
    }
    addFlags(n, F_PAREN);
    return n;
  }
  if (t == K_NEW) {
    nextToken();
    if (consume(T_DOT)) {
      if (!isIdentifier(A_target)) {
        unexpected();
      }
      nextToken();
      n = createNode(META);
      n.op = 1;
      return n;
    }
    c = parsePrimary();
    block {
      do {
        if (isToken(T_DOT)) {
          nextToken();
          if (isToken(T_PRIV)) {
            k = createNode(PRIV);
            k.x = tokenAtom;
            nextToken();
            c = binaryNode(INDEX, 0, c, k);
          } else {
            k = parseKey();
            if ((k.type != STR) | !hasFlag(k, F_IDENT)) {
              unexpected();
            }
            d = unaryNode(DOT, c);
            d.x = internBytes(k.x, k.y);
            c = d;
          }
          continue;
        }
        if (isToken(T_LS)) {
          nextToken();
          sv = noIn;
          noIn = 0;
          c = binaryNode(INDEX, 0, c, parseExpression());
          noIn = sv;
          expect(T_RS);
          continue;
        }
        if (isToken(T_TPL)) {
          c = parseTemplate(c);
          continue;
        }
      }
    }
    n = unaryNode(NEW, c);
    if (isToken(T_LP)) {
      n.b = parseArguments();
    }
    return n;
  }
  if (t == K_IMPORT) {
    nextToken();
    if (consume(T_DOT)) {
      if (!isIdentifier(A_meta)) {
        unexpected();
      }
      nextToken();
      isModule = 1;
      return createNode(META);
    }
    if (!isToken(T_LP)) {
      unexpected();
    }
    return unaryNode(IMPCALL, parseArguments());
  }
  unexpected();
  trap;
}

fn parseSuffix() -> Node {
  let pure: i32, a0: i32, n: Node, chain: i32, opt: i32, k: Node, f: i32, what: i32, bare: i32;
  let l: i32, t: i32;

  pure = pureHint;
  if (isToken(T_ID) & !escaped) {
    a0 = tokenAtom;
  }
  n = parsePrimary();
  if (isArrow(n)) return n;
  do {
    opt = 0;
    t = tokenType;
    what = 0;
    if (t == T_QDOT) {
      nextToken();
      opt = F_OPT;
      chain = F_CHAIN;
      if (isToken(T_TPL)) {
        unexpected();
      }
      what = select(3, select(2, 1, isToken(T_LS)), isToken(T_LP));
    } else {
      if (t == T_DOT) {
        nextToken();
        what = 1;
      }
      if (t == T_LS) {
        what = 2;
      }
      if (t == T_LP) {
        what = 3;
      }
      if (t == T_TPL) {
        what = 4;
      }
      if (((t == O_INC) | (t == O_DEC)) & !lineBreak) {
        n = unaryNode(POSTFIX, n);
        n.op = t;
        nextToken();
        return n;
      }
    }
    if (!what) {
      if (pure) {
        if ((n.type == CALL) | (n.type == NEW)) {
          addFlags(n, F_PURE);
        }
      }
      return n;
    }
    if (what == 1) {
      if (isToken(T_PRIV)) {
        k = createNode(PRIV);
        k.x = tokenAtom;
        nextToken();
        n = binaryNode(INDEX, 0, n, k);
      } else {
        if ((tokenType != T_ID) & !isWordToken(tokenType)) {
          unexpected();
        }
        n = unaryNode(DOT, n);
        n.x = tokenAtom;
        nextToken();
      }
    }
    if (what == 2) {
      nextToken();
      f = noIn;
      noIn = 0;
      k = parseExpression();
      noIn = f;
      expect(T_RS);
      n = binaryNode(INDEX, 0, n, k);
    }
    if (what == 3) {
      bare = (a0 == A_async) & (a0 != 0) & ((n.type == ID) & !lineBreak);
      l = parseArguments();
      if (bare & (isToken(T_ARROW) & !lineBreak)) return parseArrow(l, F_ASYNC);
      n = binaryNode(CALL, 0, n, l);
    }
    if (what == 4) {
      n = parseTemplate(n);
    }
    addFlags(n, opt | chain);
    continue;
  }
  trap;
}

fn parseUnary() -> Node {
  let n: Node, op: i32, t: i32, sv: i32, bad: i32;

  t = tokenType;
  op = -1;
  if (t == O_ADD) {
    op = O_POS;
  }
  if (t == O_SUB) {
    op = O_NEG;
  }
  if ((t == O_NOT) | (t == O_TILDE) | ((t >=u O_TYPEOF) & (t <=u O_DEC))) {
    op = t;
  }
  if (op >= 0) {
    nextToken();
    n = unaryNode(UNARY, parseUnary());
    n.op = op;
    return n;
  }
  if (t == T_ID) {
    if ((tokenAtom == A_await) & !escaped & (fnContext.async | !fnContext.up)) {
      block {
        if (!fnContext.async) {
          sv = saveToken();
          nextToken();
          t = tokenType;
          bad = lineBreak | ((t == T_EOF) | (t == T_SEMI) | ((t == T_COMMA) | (t == T_RP)) | ((t == T_RS) | (t == T_RB) | ((t == T_DOT) | (t == T_COLON)) | ((t == T_ARROW) | ((t >=u O_NULLISH) & (t <u O_NOT) & ((t != O_ADD) & ((t != O_SUB) & (t != O_DIV)))))));
          if (bad) {
            restoreToken(sv);
            break;
          }
        } else {
          nextToken();
        }
        return unaryNode(AWAIT, parseUnary());
      }
    }
  }
  return parseSuffix();
}

fn precedence(t: i32) -> i32 {
  return load8(t, PREC);
}

fn parseBinary(lvl: i32) -> Node {
  let l: i32, p: i32, op: i32, r: i32;

  l = parseUnary();
  if (isArrow(l)) return l;
  loop {
    p = precedence(tokenType);
    if (p <= lvl) break;
    if (isToken(O_IN) & noIn) break;
    op = tokenType;
    nextToken();
    r = parseBinary(select(p - 1, p, op == O_POW));
    l = binaryNode(BIN, op, l, r);
  }
  return l;
}

fn parseAssignment() -> Node {
  let n: Node, t: i32, sv: i32, y: i32, e: i32, c: Node, op: i32, nt: i32;

  if (isToken(T_ID) & (tokenAtom == A_yield) & ((fnContext.gen != 0) & !escaped)) {
    nextToken();
    n = createNode(YIELD);
    if (!lineBreak) {
      if (isToken(O_MUL)) {
        nextToken();
        n.op = 1;
        n.a = parseAssignment();
      } else {
        t = tokenType;
        if (!((t == T_RP) | (t == T_RS) | ((t == T_RB) | (t == T_COMMA)) | ((t == T_SEMI) | (t == T_COLON) | ((t == T_EOF) | (t == O_IN)) | isIdentifier(A_of)))) {
          n.a = parseAssignment();
        }
      }
    }
    return n;
  }
  n = parseBinary(P_COND);
  if (isArrow(n)) return n;
  if (isToken(T_Q)) {
    nextToken();
    sv = noIn;
    noIn = 0;
    y = parseAssignment();
    noIn = sv;
    expect(T_COLON);
    e = parseAssignment();
    c = binaryNode(COND, 0, n, y);
    c.c = e;
    return c;
  }
  if ((tokenType >=u O_ASG) & (tokenType <=u O_APOW)) {
    op = tokenType;
    nt = n.type;
    if (!((nt == ID) | (nt == DOT) | ((nt == INDEX) | ((op == O_ASG) & ((nt == ARR) | (nt == OBJ)))))) {
      fail("invalid assignment target", tokenStart);
    }
    nextToken();
    return binaryNode(ASSIGN, op, n, parseAssignment());
  }
  return n;
}

fn parseExpression() -> Node {
  let n: i32, l: List;

  n = parseAssignment();
  if (!isToken(T_COMMA)) return n;
  l = newList();
  append(l, n);
  loop {
    if (!consume(T_COMMA)) break;
    append(l, parseAssignment());
  }
  return unaryNode(SEQ, l.head);
}

fn parseBinding() -> Node {
  if (isToken(T_LS) | isToken(T_LB)) return parsePrimary();
  return parseIdentifier();
}

fn parseFunction(fl: i32, name: i32) -> Node {
  let n: Node, sv: i32, l: List, p: i32;

  if (!(fl & F_METHOD)) {
    if (consume(O_MUL)) {
      fl = fl | F_GEN;
    }
    if (isToken(T_ID)) {
      name = parseIdentifier();
    }
  }
  n = createNode(FN);
  n.flags = fl;
  n.a = name;
  if (name) {
    addFlags(name, F_DECL);
  }
  n.x = pushFunction(fl);
  sv = noIn;
  noIn = 0;
  l = newList();
  expect(T_LP);
  loop {
    if (isToken(T_RP)) break;
    if (consume(T_ELL)) {
      p = unaryNode(SPREAD, parseBinding());
    } else {
      p = parseBinding();
      if (consume(O_ASG)) {
        p = binaryNode(ASSIGN, O_ASG, p, parseAssignment());
      }
    }
    declarePattern(p, -1);
    append(l, p);
    if (!isToken(T_RP)) {
      expect(T_COMMA);
    }
  }
  nextToken();
  n.b = l.head;
  expect(T_LB);
  n.c = parseStatements();
  popFunction();
  noIn = sv;
  expect(T_RB);
  return n;
}

fn parseClass() -> Node {
  let n: Node, st: i32, l: List;

  nextToken();
  n = createNode(CLASS);
  st = fnContext.strict;
  fnContext.strict = 1;
  if (isToken(T_ID)) {
    n.a = parseIdentifier();
    addFlags(n.a, F_DECL);
  }
  if (consume(K_EXTENDS)) {
    n.b = parseSuffix();
  }
  expect(T_LB);
  l = newList();
  loop {
    if (isToken(T_RB)) break;
    if (!consume(T_SEMI)) {
      append(l, parseMember(1));
    }
  }
  n.c = l.head;
  fnContext.strict = st;
  nextToken();
  return n;
}

fn parseVariables(op: i32) -> Node {
  let v: Node, l: List, d: Node;

  v = createNode(VAR);
  v.op = op;
  l = newList();
  do {
    d = createNode(DECL);
    d.a = parseBinding();
    declarePattern(d.a, op);
    if (consume(O_ASG)) {
      d.b = parseAssignment();
    }
    append(l, d);
    if (consume(T_COMMA)) continue;
  }
  v.a = l.head;
  return v;
}

fn isLetDeclaration() -> i32 {
  let sv: i32, r: i32;

  if (!isIdentifier(A_let)) return 0;
  sv = saveToken();
  nextToken();
  r = isToken(T_ID) | (isToken(T_LS) | isToken(T_LB));
  restoreToken(sv);
  return r;
}

fn parseBlock() -> Node {
  let b: Node, l: List;

  b = createNode(BLOCK);
  expect(T_LB);
  b.x = pushBlock();
  l = newList();
  loop {
    if (isToken(T_RB)) break;
    if (isToken(T_EOF)) {
      unexpected();
    }
    append(l, parseStatement());
  }
  popBlock();
  nextToken();
  b.a = l.head;
  return b;
}

fn parseFunctionDeclaration(fl: i32) -> Node {
  let f: Node = parseFunction(fl, 0);
  declare(f.a.x, DFUNC);
  if ((currentBlock != fnContext.top) & (!fnContext.strict & !hasFlag(f, 192))) {
    addDeclaration(currentBlock + Block.annexB, f.a.x, DVAR);
  }
  return unaryNode(FDECL, f);
}

fn parseBody() -> Node {
  let sv: i32, id: i32, n: i32, b: Node;

  if (isIdentifier(A_let)) {
    sv = saveToken();
    nextToken();
    id = lineBreak & (isToken(T_LB) | isToken(T_ID));
    restoreToken(sv);
    if (id) {
      n = unaryNode(EXPR, parseExpression());
      semicolon();
      return n;
    }
  }
  if (!isToken(K_FUNCTION)) return parseStatement();
  b = createNode(BLOCK);
  b.x = pushBlock();
  b.a = parseStatement();
  popBlock();
  return b;
}

fn moduleString() -> Node {
  let s: i32;

  if (!isToken(T_STR)) {
    unexpected();
  }
  s = textNode(STR, literalStart, literalLength);
  nextToken();
  return s;
}

fn parseAttributes() -> Node {
  if (isToken(K_WITH) | (isToken(T_ID) & (!lineBreak & (tokenAtom == A_assert)))) {
    nextToken();
    if (!isToken(T_LB)) {
      unexpected();
    }
    return parsePrimary();
  }
  return 0;
}

fn moduleName() -> Node {
  let k: Node = parseKey();
  if (k.type != STR) {
    unexpected();
  }
  return k;
}

fn identifierNode(k: Node) -> Node {
  let n: Node = createNode(ID);
  n.x = internBytes(k.x, k.y);
  return n;
}

fn setSource(n: Node, s: Node) {
  n.x = s.x;
  n.y = s.y;
}

fn parseImport() -> Node {
  let n: Node, l: List, s: Node, k: i32;

  n = createNode(IMPORT);
  isModule = 1;
  l = newList();
  block {
    if (isToken(T_STR)) {
      n.op = 1;
    } else {
      block {
        if (isToken(T_ID)) {
          n.a = parseIdentifier();
          declarePattern(n.a, DIMPORT);
          if (!isToken(T_COMMA)) break;
          nextToken();
        }
        if (consume(O_MUL)) {
          if (!isIdentifier(A_as)) {
            unexpected();
          }
          nextToken();
          n.b = parseIdentifier();
          declarePattern(n.b, DIMPORT);
        } else {
          expect(T_LB);
          n.op = 2;
          loop {
            if (isToken(T_RB)) break;
            s = createNode(SPEC);
            k = moduleName();
            s.b = k;
            if (isIdentifier(A_as)) {
              nextToken();
              s.a = parseIdentifier();
            } else {
              s.a = identifierNode(k);
            }
            declarePattern(s.a, DIMPORT);
            append(l, s);
            if (!isToken(T_RB)) {
              expect(T_COMMA);
            }
          }
          nextToken();
        }
      }
      if (!isIdentifier(A_from)) {
        unexpected();
      }
      nextToken();
    }
  }
  n.c = l.head;
  setSource(n, moduleString());
  n.d = parseAttributes();
  semicolon();
  return n;
}

fn parseExport() -> Node {
  let n: Node, as: i32, sv: i32, f: Node, c: Node, l: List, s: Node, k: i32;

  isModule = 1;
  nextToken();
  if (consume(K_DEFAULT)) {
    n = createNode(EXPDEF);
    if (isIdentifier(A_async)) {
      sv = saveToken();
      nextToken();
      if (isToken(K_FUNCTION) & !lineBreak) {
        as = F_ASYNC;
      } else {
        restoreToken(sv);
      }
    }
    if (isToken(K_FUNCTION)) {
      nextToken();
      f = parseFunction(as, 0);
      if (f.a) {
        declare(f.a.x, DFUNC);
      }
      n.a = unaryNode(FDECL, f);
      return n;
    }
    if (isToken(K_CLASS)) {
      c = parseClass();
      if (c.a) {
        declare(c.a.x, DCLASS);
      }
      n.a = unaryNode(CDECL, c);
      return n;
    }
    n.a = parseAssignment();
    semicolon();
    return n;
  }
  if (consume(O_MUL)) {
    n = createNode(EXPALL);
    if (isIdentifier(A_as)) {
      nextToken();
      n.b = moduleName();
    }
    if (!isIdentifier(A_from)) {
      unexpected();
    }
    nextToken();
    setSource(n, moduleString());
    n.d = parseAttributes();
    semicolon();
    return n;
  }
  if (consume(T_LB)) {
    n = createNode(EXPNAMED);
    l = newList();
    loop {
      if (isToken(T_RB)) break;
      s = createNode(SPEC);
      k = moduleName();
      s.b = k;
      s.c = k;
      if (isIdentifier(A_as)) {
        nextToken();
        s.b = moduleName();
      }
      append(l, s);
      if (!isToken(T_RB)) {
        expect(T_COMMA);
      }
    }
    nextToken();
    n.a = l.head;
    if (isIdentifier(A_from)) {
      nextToken();
      setSource(n, moduleString());
      n.op = 1;
      n.d = parseAttributes();
    } else {
      s = l.head;
      while (s) {
        s.a = identifierNode(s.c);
        s = s.next;
      }
    }
    semicolon();
    return n;
  }
  return unaryNode(EXPDECL, parseStatement());
}

fn parseStatement() -> Node {
  let n: Node, t: i32, aw: i32, b: i32, i: i32, c: Node, l: List, bl: List, sv: i32, a: i32;

  t = tokenType;
  block {
    if (t == T_LB) return parseBlock();
    if (t == T_SEMI) {
      nextToken();
      return createNode(EMPTY);
    }
    if (t == K_VAR) {
      nextToken();
      n = parseVariables(DVAR);
      semicolon();
      return n;
    }
    if (t == K_CONST) {
      nextToken();
      n = parseVariables(DCONST);
      semicolon();
      return n;
    }
    if (t == K_FUNCTION) {
      nextToken();
      return parseFunctionDeclaration(0);
    }
    if (t == K_CLASS) {
      n = parseClass();
      if (!n.a) {
        unexpected();
      }
      declare(n.a.x, DCLASS);
      return unaryNode(CDECL, n);
    }
    if (t == K_IF) {
      nextToken();
      n = createNode(IF);
      expect(T_LP);
      n.a = parseExpression();
      expect(T_RP);
      n.b = parseBody();
      if (consume(K_ELSE)) {
        n.c = parseBody();
      }
      return n;
    }
    if (t == K_RETURN) {
      nextToken();
      n = createNode(RETURN);
      if (!(isToken(T_SEMI) | isToken(T_RB) | (isToken(T_EOF) | lineBreak))) {
        n.a = parseExpression();
      }
      semicolon();
      return n;
    }
    if (t == K_THROW) {
      nextToken();
      if (lineBreak) {
        unexpected();
      }
      n = unaryNode(THROW, parseExpression());
      semicolon();
      return n;
    }
    if (t == K_WHILE) {
      nextToken();
      n = createNode(FOR);
      expect(T_LP);
      n.x = pushBlock();
      n.b = parseExpression();
      expect(T_RP);
      n.d = parseBody();
      popBlock();
      return n;
    }
    if (t == K_DO) {
      nextToken();
      n = createNode(DOWHILE);
      n.a = parseBody();
      expect(K_WHILE);
      expect(T_LP);
      n.b = parseExpression();
      expect(T_RP);
      discard consume(T_SEMI);
      return n;
    }
    if (t == K_FOR) {
      nextToken();
      if (isIdentifier(A_await)) {
        nextToken();
        aw = 1;
      }
      expect(T_LP);
      b = pushBlock();
      noIn = 1;
      if (!isToken(T_SEMI)) {
        if (isToken(K_VAR)) {
          nextToken();
          i = parseVariables(DVAR);
        } else if (isToken(K_CONST)) {
          nextToken();
          i = parseVariables(DCONST);
        } else if (isLetDeclaration()) {
          nextToken();
          i = parseVariables(DLET);
        } else {
          i = parseExpression();
        }
      }
      noIn = 0;
      if (isToken(O_IN) | isIdentifier(A_of)) {
        n = createNode(FORIN);
        n.op = select(0, select(2, 1, aw), isToken(O_IN));
        nextToken();
        n.a = i;
        n.b = n.op ? parseAssignment() : parseExpression();
        expect(T_RP);
      } else {
        n = createNode(FOR);
        n.a = i;
        expect(T_SEMI);
        if (!isToken(T_SEMI)) {
          n.b = parseExpression();
        }
        expect(T_SEMI);
        if (!isToken(T_RP)) {
          n.c = parseExpression();
        }
        expect(T_RP);
      }
      n.x = b;
      n.d = parseBody();
      popBlock();
      return n;
    }
    if ((t == K_BREAK) | (t == K_CONTINUE)) {
      nextToken();
      n = createNode(select(BREAK, CONTINUE, t == K_BREAK));
      if (isToken(T_ID) & !lineBreak) {
        n.x = tokenAtom;
        nextToken();
      }
      semicolon();
      return n;
    }
    if (t == K_TRY) {
      nextToken();
      n = createNode(TRY);
      n.a = parseBlock();
      if (consume(K_CATCH)) {
        addFlags(n, F_CATCH);
        n.x = pushBlock();
        if (consume(T_LP)) {
          n.b = parseBinding();
          declarePattern(n.b, DCATCH);
          expect(T_RP);
        }
        n.c = parseBlock();
        popBlock();
      }
      if (consume(K_FINALLY)) {
        n.d = parseBlock();
      } else if (!hasFlag(n, F_CATCH)) {
        unexpected();
      }
      return n;
    }
    if (t == K_SWITCH) {
      nextToken();
      n = createNode(SWITCH);
      expect(T_LP);
      n.a = parseExpression();
      expect(T_RP);
      expect(T_LB);
      n.x = pushBlock();
      l = newList();
      loop {
        if (isToken(T_RB)) break;
        c = createNode(CASE);
        if (!consume(K_DEFAULT)) {
          expect(K_CASE);
          c.a = parseExpression();
        }
        expect(T_COLON);
        bl = newList();
        loop {
          if (isToken(T_RB) | (isToken(K_CASE) | isToken(K_DEFAULT))) break;
          if (isToken(T_EOF)) {
            unexpected();
          }
          append(bl, parseStatement());
        }
        c.b = bl.head;
        append(l, c);
      }
      popBlock();
      nextToken();
      n.b = l.head;
      return n;
    }
    if (t == K_WITH) {
      nextToken();
      n = createNode(WITH);
      expect(T_LP);
      n.a = parseExpression();
      expect(T_RP);
      n.b = parseBody();
      return n;
    }
    if (t == K_DEBUGGER) {
      nextToken();
      semicolon();
      return createNode(DEBUGGER);
    }
    if (t == K_IMPORT) {
      sv = saveToken();
      nextToken();
      if (!(isToken(T_LP) | isToken(T_DOT))) return parseImport();
      restoreToken(sv);
      break;
    }
    if (t == K_EXPORT) return parseExport();
    if (t == T_ID) {
      if (isLetDeclaration()) {
        nextToken();
        n = parseVariables(DLET);
        semicolon();
        return n;
      }
      if (isIdentifier(A_async)) {
        sv = saveToken();
        nextToken();
        if (isToken(K_FUNCTION) & !lineBreak) {
          nextToken();
          return parseFunctionDeclaration(F_ASYNC);
        }
        restoreToken(sv);
      }
      sv = saveToken();
      a = tokenAtom;
      nextToken();
      if (isToken(T_COLON)) {
        nextToken();
        n = createNode(LABEL);
        n.x = a;
        n.a = parseBody();
        return n;
      }
      restoreToken(sv);
    }
  }
  n = unaryNode(EXPR, parseExpression());
  semicolon();
  return n;
}

fn parseStatements() -> Node {
  let l: List, svpos: i32, svcp: i32, s: Node, d: Node;

  l = newList();
  loop {
    if (!isToken(T_STR)) break;
    svpos = tokenStart;
    svcp = cursor;
    s = parseStatement();
    if ((s.a.type == STR) & !hasFlag(s.a, F_PAREN)) {
      d = textNode(DIRECTIVE, svpos, svcp - svpos);
      if ((d.y == 12) & equalBytes(svpos + 1, "use strict", 10)) {
        fnContext.strict = 1;
      }
      append(l, d);
    } else {
      append(l, s);
      break;
    }
  }
  loop {
    if (isToken(T_RB) | isToken(T_EOF)) break;
    append(l, parseStatement());
  }
  return l.head;
}
