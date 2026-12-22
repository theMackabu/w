global stackTop: i32 = 0;
global sequenceTail: Node = 0;
global asyncGenerator: i32 = 0;

const VSCAP = 1048576;

fn pushNode(n: i32) {
  if (stackTop >=u VSCAP) {
    fail("too many nested statements", source);
  }
  store32(stackTop << 2, n, VS);
  stackTop = stackTop + 1;
}

fn stackNode(i: i32) -> i32 {
  return load32(i << 2, VS);
}

fn setStackNode(i: i32, n: i32) {
  store32(i << 2, n, VS);
}

fn isNode(n: Node, t: i32) -> i32 {
  return n.type == t;
}

fn isBinary(n: Node, op: i32) -> i32 {
  return (n.type == BIN) & (n.op == op);
}

fn isNot(n: Node) -> i32 {
  return (n.type == UNARY) & (n.op == O_NOT);
}

fn isZero(n: Node) -> i32 {
  return (n.type == NUM) & (n.y == 1) & (byteAt(n.x) == '0');
}

fn isString(n: Node, s: i32, len: i32) -> i32 {
  return (n.type == STR) & (n.y == len) & equalBytes(n.x, s, len);
}

fn sequence(a: Node, b: Node) -> Node {
  let l: i32, r: i32, s: Node;

  if (!a) return b;
  if (!b) return a;
  l = select(a.a, a, isNode(a, SEQ));
  r = select(b.a, b, isNode(b, SEQ));
  s = isNode(a, SEQ) ? a : unaryNode(SEQ, l);
  if ((s.d != 0) & isNode(a, SEQ)) {
    s.d.next = r;
  } else {
    tailOf(l).next = r;
  }
  s.d = tailOf(r);
  return s;
}

fn popSequence(s: Node) -> Node {
  let p: Node = s.a;
  if (!p.next) {
    sequenceTail = p;
    return 0;
  }
  while (p.next.next) {
    p = p.next;
  }
  sequenceTail = p.next;
  p.next = 0;
  s.d = p;
  if (s.a == p) return p;
  return s;
}

fn isNullUndefinedPair(a: i32, b: i32) -> i32 {
  return (isNode(a, NUL) & isNode(b, UNDEF)) | (isNode(a, UNDEF) & isNode(b, NUL));
}

fn logicalBinary(op: i32, a: Node, b: Node) -> Node {
  if (isBinary(b, op)) return logicalBinary(op, logicalBinary(op, a, b.a), b.b);
  if (isNode(b, ASSIGN) & (b.op == O_ASG) & (isNode(a, ID) & isNode(b.a, ID))) {
    if (symbolOf(a) == symbolOf(b.a)) {
      dropNode(a);
      b.op = select(O_AAND, select(O_AOR, O_ANULLISH, op == O_OR), op == O_AND);
      return b;
    }
  }
  if (isNot(a) & isNot(b) & (op != O_NULLISH)) {
    a.a = logicalBinary(select(O_OR, O_AND, op == O_AND), a.a, b.a);
    return a;
  }
  if ((op == O_OR) & (isBinary(a, O_SEQ) & isBinary(b, O_SEQ))) {
    if (isNode(a.a, ID)) {
      if (sameExpression(a.a, b.a)) {
        if (isNullUndefinedPair(a.b, b.b)) {
          dropNode(b);
          a.op = O_EQ;
          a.b = createNode(NUL);
          return a;
        }
      }
    }
  }
  if ((op == O_AND) & (isBinary(a, O_SNE) & isBinary(b, O_SNE))) {
    if (isNode(a.a, ID)) {
      if (sameExpression(a.a, b.a)) {
        if (isNullUndefinedPair(a.b, b.b)) {
          dropNode(b);
          a.op = O_NE;
          a.b = createNode(NUL);
          return a;
        }
      }
    }
  }
  return binaryNode(BIN, op, a, b);
}

fn tryOptionalChain(test: i32, e: i32) -> i32 {
  let in: Node, n: Node;

  if (!isNode(test, ID)) return 0;
  if (symbolOf(test).kind == DGLOBAL) return 0;
  n = e;
  loop {
    if (!(isNode(n, DOT) | isNode(n, INDEX) | isNode(n, CALL))) break;
    if (hasFlag(n, F_PAREN) & (n != e)) return 0;
    in = n;
    n = n.a;
  }
  if (!in) return 0;
  if (!sameExpression(n, test)) return 0;
  if (hasFlag(in, F_OPT)) return 0;
  if (isNode(in, INDEX) & isNode(in.b, PRIV)) return 0;
  n = e;
  loop {
    if (n == in) break;
    addFlags(n, F_CHAIN);
    n = n.a;
  }
  addFlags(in, 6);
  dropNode(test);
  return 1;
}

fn logicalAnd(t: Node, e: Node) -> Node {
  let r: i32;

  if (isNode(t, SEQ)) {
    r = popSequence(t);
    return sequence(r, logicalAnd(sequenceTail, e));
  }
  if (isBinary(t, O_NE) & isNode(t.b, NUL)) {
    if (tryOptionalChain(t.a, e)) return e;
  }
  if (isBinary(t, O_EQ) & isNode(t.b, NUL) & isNode(t.a, ID)) {
    if (isNode(e, ASSIGN) & (e.op == O_ASG)) {
      if (sameExpression(t.a, e.a)) {
        dropNode(t);
        e.op = O_ANULLISH;
        return e;
      }
    }
  }
  if (isNot(t)) return logicalBinary(O_OR, t.a, e);
  return logicalBinary(O_AND, t, e);
}

fn negate(n: Node) -> Node {
  let t: i32, r: Node, op: i32;

  t = truthiness(n);
  if (t >= 0) {
    dropNode(n);
    return createNode(select(FAL, TRU, t));
  }
  if (isNot(n)) {
    if (staticType(n.a) == TY_BOOL) return n.a;
  }
  if (isNode(n, SEQ)) {
    r = popSequence(n);
    return sequence(r, negate(sequenceTail));
  }
  if (isNode(n, BIN)) {
    op = n.op;
    if (op == O_EQ) {
      n.op = O_NE;
      return n;
    }
    if (op == O_NE) {
      n.op = O_EQ;
      return n;
    }
    if (op == O_SEQ) {
      n.op = O_SNE;
      return n;
    }
    if (op == O_SNE) {
      n.op = O_SEQ;
      return n;
    }
    if (((op == O_LT) | (op == O_GT)) & (isString(n.b, "u", 1) & (isNode(n.a, UNARY) & (n.a.op == O_TYPEOF)))) {
      n.op = op ^ (O_LT ^ O_GT);
      return n;
    }
  }
  r = unaryNode(UNARY, simplifyCondition(n));
  r.op = O_NOT;
  return r;
}

fn negateCondition(n: Node) -> Node {
  if (isNot(n)) return simplifyCondition(n.a);
  if ((isBinary(n, O_OR) | isBinary(n, O_AND)) & (isNot(n.a) & (isBinary(n.b, O_NE) | isBinary(n.b, O_SNE)))) {
    n.op = select(O_AND, O_OR, n.op == O_OR);
    n.a = n.a.a;
    n.b.op = select(O_EQ, O_SEQ, n.b.op == O_NE);
    return n;
  }
  return negate(n);
}

fn simplifyCondition(n: Node) -> Node {
  let t: i32, r: i32;

  if (isNot(n)) {
    if (isNot(n.a)) return simplifyCondition(n.a.a);
    n.a = simplifyCondition(n.a);
    return n;
  }
  if (isBinary(n, O_AND) | isBinary(n, O_OR)) {
    n.a = simplifyCondition(n.a);
    n.b = simplifyCondition(n.b);
    t = truthiness(n.b);
    if (t == isBinary(n, O_AND)) {
      dropNode(n.b);
      return n.a;
    }
    if (isNode(n.a, UNARY) & isNode(n.b, UNARY)) return logicalBinary(n.op, n.a, n.b);
    return n;
  }
  if ((isBinary(n, O_SNE) | isBinary(n, O_NE)) & isZero(n.b)) {
    if (staticType(n.a) == TY_NUM) return n.a;
  }
  if (isNode(n, COND)) {
    n.b = simplifyCondition(n.b);
    n.c = simplifyCondition(n.c);
    return n;
  }
  if (isNode(n, SEQ)) {
    r = popSequence(n);
    return sequence(r, simplifyCondition(sequenceTail));
  }
  return n;
}

fn orUndefined(n: i32) -> Node {
  return n ? n : createNode(UNDEF);
}

fn conditional(t: Node, y: Node, n: Node) -> Node {
  let r: i32, k: i32, x: i32, nul: i32, val: i32, a: i32, b: i32, c: Node, p: Node, q: Node, dp: Node;
  let dq: Node, diff: i32, nx: i32;

  if (isNode(t, SEQ)) {
    r = popSequence(t);
    return sequence(r, conditional(sequenceTail, y, n));
  }
  t = simplifyCondition(t);
  k = truthiness(t);
  if (k >= 0) {
    dropNode(t);
    dropNode(select(n, y, k));
    return select(y, n, k);
  }
  if (isNot(t)) {
    t = t.a;
    x = y;
    y = n;
    n = x;
  }
  if (sameExpression(y, n)) {
    dropNode(n);
    if (effectLevel(t)) {
      dropNode(t);
      return y;
    }
    return sequence(sideEffects(t), y);
  }
  if (isNode(y, TRU) & isNode(n, FAL)) {
    if (staticType(t) == TY_BOOL) return t;
    return negate(negate(t));
  }
  if (isNode(y, FAL) & isNode(n, TRU)) return negate(t);
  if (isNode(t, ID)) {
    if (sameExpression(t, y)) {
      dropNode(t);
      return logicalBinary(O_OR, y, n);
    }
    if (sameExpression(t, n)) {
      dropNode(n);
      return logicalBinary(O_AND, t, y);
    }
  }
  if ((isBinary(t, O_EQ) | isBinary(t, O_NE)) & (isNode(t.b, NUL) & isNode(t.a, ID))) {
    if (symbolOf(t.a).kind != DGLOBAL) {
      nul = select(y, n, t.op == O_EQ);
      val = select(n, y, t.op == O_EQ);
      if (sameExpression(t.a, val)) {
        dropNode(t);
        return logicalBinary(O_NULLISH, val, nul);
      }
      if (isNode(nul, UNDEF)) {
        if (tryOptionalChain(t.a, val)) return val;
      }
    }
  }
  if (isNode(y, TRU) & (staticType(t) == TY_BOOL)) return logicalBinary(O_OR, t, n);
  if (isNode(n, FAL) & (staticType(t) == TY_BOOL)) return logicalBinary(O_AND, t, y);
  if (isNode(y, FAL)) return logicalBinary(O_AND, negate(t), n);
  if (isNode(n, TRU)) return logicalBinary(O_OR, negate(t), y);
  if (isNode(y, COND)) {
    if (sameExpression(y.c, n)) {
      dropNode(n);
      return conditional(logicalBinary(O_AND, t, y.a), y.b, y.c);
    }
    if (sameExpression(y.b, n)) {
      dropNode(n);
      a = y.a;
      b = y.b;
      c = y.c;
      return conditional(logicalBinary(O_AND, t, negateCondition(a)), c, b);
    }
  }
  if (isNode(n, COND)) {
    if (sameExpression(y, n.b)) {
      dropNode(y);
      n.a = simplifyCondition(logicalBinary(O_OR, t, n.a));
      return n;
    }
  }
  if (isNode(n, SEQ)) {
    if (sameExpression(y, tailOf(n.a))) {
      r = popSequence(n);
      x = sequenceTail;
      dropNode(y);
      return sequence(logicalBinary(O_OR, t, r), x);
    }
  }
  if (isNode(y, SEQ)) {
    if (sameExpression(n, tailOf(y.a))) {
      r = popSequence(y);
      x = sequenceTail;
      dropNode(n);
      return sequence(logicalBinary(O_AND, t, r), x);
    }
  }
  if (isBinary(y, O_OR)) {
    if (sameExpression(y.b, n)) {
      dropNode(n);
      a = y.a;
      b = y.b;
      return binaryNode(BIN, O_OR, logicalBinary(O_AND, t, a), b);
    }
  }
  if (isBinary(n, O_AND)) {
    if (sameExpression(n.b, y)) {
      dropNode(y);
      a = n.a;
      b = n.b;
      return binaryNode(BIN, O_AND, logicalBinary(O_OR, t, a), b);
    }
  }
  block {
    if (!(isNode(y, CALL) & isNode(n, CALL))) break;
    if ((y.flags | n.flags) & 6) break;
    if (!y.b | !n.b) break;
    if (!sameExpression(y.a, n.a)) break;
    if (effectLevel(t) < 1) break;
    if (!isNode(y.a, ID)) break;
    p = y.b;
    q = n.b;
    loop {
      if (!p | !q) break;
      if (!sameExpression(p, q)) {
        diff = diff + 1;
        dp = p;
        dq = q;
      }
      p = p.next;
      q = q.next;
    }
    if (p | q) break;
    if (diff != 1) break;
    if (dp != y.b) break;
    if (isNode(dp, SPREAD) | isNode(dq, SPREAD)) break;
    dropNode(n.a);
    q = n.b;
    while (q) {
      if (q != dq) {
        dropNode(q);
      }
      q = q.next;
    }
    nx = dp.next;
    dp.next = 0;
    dq.next = 0;
    c = conditional(t, dp, dq);
    if (c.next) {
      c = unaryNode(SEQ, c);
    }
    c.next = nx;
    y.b = c;
    return y;
  }
  if (isNode(y, ASSIGN) & isNode(n, ASSIGN) & ((y.op == n.op) & isNode(y.a, ID))) {
    if (sameExpression(y.a, n.a)) {
      if (symbolOf(y.a).kind != DGLOBAL) {
        if (y.op == O_ASG ? 1 : y.op >=u O_ABOR ? effectLevel(t) >= 1 : 0) {
          countWrites(n.a, -1);
          dropNode(n.a);
          y.b = conditional(t, y.b, n.b);
          return y;
        }
      }
    }
  }
  c = binaryNode(COND, 0, t, y);
  c.c = n;
  return c;
}

fn sideEffects(n: Node) -> Node {
  let t: i32, op: i32, a: Node, b: Node, r: i32, nx: i32;

  t = n.type;
  op = n.op;
  if ((t == NUM) | (t == BIG) | ((t == STR) | (t == REGEX)) | ((t == TRU) | (t == FAL) | ((t == NUL) | (t == UNDEF)) | ((t == INF) | (t == FN) | ((t == THIS) | (t == META))))) {
    dropNode(n);
    return 0;
  }
  if (t == ID) {
    if (symbolOf(n).kind == DGLOBAL) {
      if (!isGlobal(n, A_undefined)) return n;
    }
    dropNode(n);
    return 0;
  }
  if (t == UNARY) {
    if ((op == O_NOT) | (op == O_VOID)) return sideEffects(n.a);
    if (op == O_TYPEOF) {
      if (isNode(n.a, ID)) {
        dropNode(n);
        return 0;
      }
      return sideEffects(n.a);
    }
    if (op == O_NEG) {
      if (isPrimitive(n)) return 0;
    }
    return n;
  }
  if (t == BIN) {
    if ((op == O_AND) | (op == O_OR) | (op == O_NULLISH)) {
      b = sideEffects(n.b);
      if (!b) return sideEffects(n.a);
      if (op == O_NULLISH) {
        n.b = b;
        return n;
      }
      a = simplifyCondition(n.a);
      if (op == O_AND) return logicalAnd(a, b);
      if (isNot(a)) return logicalAnd(a.a, b);
      if (isBinary(a, O_NE) & isNode(a.b, NUL) & isNode(a.a, ID)) {
        a.op = O_EQ;
        if (isNode(b, ASSIGN) & (b.op == O_ASG)) {
          if (sameExpression(a.a, b.a)) return logicalAnd(a, b);
        }
        a.op = O_NE;
      }
      if (isBinary(a, O_EQ) & isNode(a.b, NUL)) {
        if (tryOptionalChain(a.a, b)) return b;
      }
      return logicalBinary(O_OR, a, b);
    }
    if ((op == O_SEQ) | (op == O_SNE) | effectLevel(n)) {
      a = sideEffects(n.a);
      b = sideEffects(n.b);
      return sequence(a, b);
    }
    return n;
  }
  if (t == COND) {
    a = sideEffects(n.b);
    b = sideEffects(n.c);
    if (!a & !b) return sideEffects(n.a);
    if (!b) return logicalAnd(n.a, a);
    if (!a) return logicalAnd(negateCondition(n.a), b);
    return conditional(n.a, a, b);
  }
  if (t == SEQ) {
    a = n.a;
    while (a) {
      b = a.next;
      a.next = 0;
      r = sequence(r, sideEffects(a));
      a = b;
    }
    return r;
  }
  if (t == ARR) {
    a = n.a;
    while (a) {
      if (isNode(a, SPREAD)) return n;
      a = a.next;
    }
    a = n.a;
    while (a) {
      nx = a.next;
      a.next = 0;
      if (!isNode(a, HOLE)) {
        r = sequence(r, sideEffects(a));
      }
      a = nx;
    }
    return r;
  }
  if (t == OBJ) {
    a = n.a;
    while (a) {
      if (isNode(a, SPREAD) | hasFlag(a, F_COMPUTED)) return n;
      a = a.next;
    }
    a = n.a;
    while (a) {
      r = sequence(r, sideEffects(a.b));
      a = a.next;
    }
    return r;
  }
  if (t == TPL) {
    if (effectLevel(n)) {
      dropNode(n);
      return 0;
    }
    return n;
  }
  if ((t == CALL) | (t == NEW)) {
    block {
      if (t == CALL) {
        a = n.a;
        if (isNode(a, FN) & !a.c & (!a.b & !hasFlag(a, 192))) {
          dropNode(a);
          break;
        }
      }
      if (!hasFlag(n, F_PURE)) return n;
      a = n.b;
      while (a) {
        if (isNode(a, SPREAD)) return n;
        a = a.next;
      }
      dropNode(n.a);
    }
    a = n.b;
    while (a) {
      nx = a.next;
      a.next = 0;
      if (isNode(a, SPREAD)) {
        r = sequence(r, unaryNode(ARR, a));
      } else {
        r = sequence(r, sideEffects(a));
      }
      a = nx;
    }
    return r;
  }
  return n;
}

fn concat(a: Node, b: Node) -> Node {
  let o: i32 = alloc(a.y + b.y);
  memory.copy(o, a.x, a.y);
  memory.copy(o + a.y, b.x, b.y);
  a.x = o;
  a.y = a.y + b.y;
  return a;
}

fn rememberLiteral(d: Node) {
  let y: Symbol, v: Node, l: i32, t: i32;

  if (!isNode(d.a, ID)) return;
  if (!d.b) return;
  if (!isPrimitive(d.b)) return;
  y = symbolOf(d.a);
  if ((y.kind != DCONST) & (y.kind != DLET)) return;
  if (y.writes | y.link | ((y.declarations != 1) | y.scope.eval)) return;
  if (y.lit) return;
  v = d.b;
  t = v.type;
  l = (t == NUM) | (t == BIG) ? v.y : t == STR ? v.y + 2 : (t == NUL) | (t == INF) ? 4 : t == UNDEF ? 6 : t == UNARY ? v.a.y + 1 : 2;
  if (y.fixed ? l <=u y.atom.length : (l <=u 2) | (y.refs * (l - 2) <=u 4 + l)) {
    y.lit = v;
  }
}

fn copyLiteral(v: Node) -> Node {
  let r: Node = createNode(v.type);
  r.op = v.op;
  r.x = v.x;
  r.y = v.y;
  if (isNode(v, UNARY)) {
    r.a = copyLiteral(v.a);
  }
  return r;
}

fn compressList(n: Node) -> Node {
  let l: List, x: i32, r: i32;

  l = newList();
  while (n) {
    x = n.next;
    n.next = 0;
    r = compressExpression(n);
    append(l, r);
    n = x;
  }
  return l.head;
}

fn compressKey(p: Node) {
  let k: i32;

  if (!hasFlag(p, F_COMPUTED)) return;
  p.a = compressExpression(p.a);
  k = p.a;
  if (isNode(k, STR)) {
    if (!(isString(k, "__proto__", 9) | isString(k, "constructor", 11) | isString(k, "prototype", 9))) {
      p.flags = p.flags & -9;
    }
    return;
  }
  if (isNode(k, NUM)) {
    p.flags = p.flags & -9;
  }
}

fn compressPattern(n: Node) {
  let t: i32, e: Node, r: i32, x: i32;

  if (!n) return;
  t = n.type;
  if (t == ARR) {
    e = n.a;
    while (e) {
      compressPattern(e);
      e = e.next;
    }
    return;
  }
  if (t == OBJ) {
    e = n.a;
    while (e) {
      if (isNode(e, SPREAD)) {
        compressPattern(e.a);
      } else {
        compressKey(e);
        compressPattern(e.b);
      }
      e = e.next;
    }
    return;
  }
  if (t == ASSIGN) {
    compressPattern(n.a);
    n.b = compressExpression(n.b);
    return;
  }
  if (t == SPREAD) {
    compressPattern(n.a);
    return;
  }
  if (t == DOT) {
    n.a = compressExpression(n.a);
    return;
  }
  if (t == INDEX) {
    r = compressExpression(n);
    if (r != n) {
      x = n.next;
      memory.copy(n, r, sizeof(Node));
      n.next = x;
    }
  }
}

fn compressFunction(n: Node) {
  let ag: i32, p: Node;

  ag = asyncGenerator;
  asyncGenerator = (n.flags & 192) == 192;
  p = n.b;
  while (p) {
    compressPattern(p);
    p = p.next;
  }
  n.c = compressStatements(n.c, S_FN);
  asyncGenerator = ag;
}

fn compressClass(n: Node) {
  let m: Node;

  if (n.b) {
    n.b = compressExpression(n.b);
  }
  m = n.c;
  while (m) {
    compressKey(m);
    if (m.b) {
      m.b = compressExpression(m.b);
    }
    m = m.next;
  }
}

fn numberLength(n: Node) -> i32 {
  return isNode(n, NUM) ? n.y : n.a.y + 1;
}

fn foldBinary(n: Node) -> Node {
  let op: i32, a: Node, b: Node, v: i64, w: i64, t: i32, ta: i32, tb: i32, eq: i32, r: i32;
  let rv: i64, k: i32, la: i32;

  op = n.op;
  a = n.a;
  b = n.b;
  if ((op == O_AND) | (op == O_OR)) {
    t = truthiness(a);
    if (t >= 0) {
      if (t == (op == O_AND)) {
        dropNode(a);
        return b;
      }
      dropNode(b);
      return a;
    }
    return logicalBinary(op, a, b);
  }
  if (op == O_NULLISH) {
    if (isNode(a, NUL) | isNode(a, UNDEF)) return b;
    t = staticType(a);
    if ((t != 0) & ((t != TY_NULL) & (t != TY_UNDEF))) {
      dropNode(b);
      return a;
    }
    return logicalBinary(op, a, b);
  }
  if ((op >=u O_EQ) & (op <=u O_SNE)) {
    if (isPrimitive(a) & !isPrimitive(b)) {
      n.a = b;
      n.b = a;
      a = n.a;
      b = n.b;
    }
    ta = staticType(a);
    tb = staticType(b);
    eq = (op == O_EQ) | (op == O_SEQ);
    if (isPrimitive(a) & isPrimitive(b)) {
      r = -1;
      if ((ta == tb) & (ta != TY_BIG)) {
        if (ta == TY_NUM) {
          if (integerValue(a)) {
            v = integer;
            if (integerValue(b)) {
              r = v == integer;
            }
          }
        } else {
          r = (a.type == b.type) & ((a.type != STR) | sameExpression(a, b));
        }
      } else if ((ta != tb) & (op >=u O_SEQ)) {
        r = 0;
      }
      if (r >= 0) return createNode(select(TRU, FAL, r == eq));
    }
    if ((ta != 0) & (ta == tb) & (op >=u O_SEQ)) {
      op = select(O_EQ, O_NE, op == O_SEQ);
      n.op = op;
    }
    if (isNode(b, UNDEF) & (op <=u O_NE)) {
      n.b = createNode(NUL);
    }
    if (isNode(a, UNARY) & (a.op == O_TYPEOF) & isString(b, "undefined", 9)) {
      n.op = select(O_GT, O_LT, eq);
      n.b = textNode(STR, "u", 1);
    }
    return n;
  }
  if (op == O_ADD) {
    if (isNode(a, STR) & isNode(b, STR)) return concat(a, b);
    if (isNode(b, STR) & isBinary(a, O_ADD)) {
      if (isNode(a.b, STR)) {
        discard concat(a.b, b);
        return a;
      }
    }
    if (isNode(a, STR) & isNode(b, NUM)) {
      if (integerValue(b)) {
        if (b.y <u 5) {
          if (isCanonicalIndex(b.x, b.y)) return concat(a, b);
        }
      }
    }
  }
  if ((op == O_ADD) | (op == O_SUB) | ((op == O_MUL) | (op == O_BOR)) | ((op == O_BAND) | (op == O_XOR) | ((op == O_SHL) | ((op == O_SHR) | (op == O_USHR))))) {
    if (!integerValue(a)) return n;
    v = integer;
    if (!integerValue(b)) return n;
    w = integer;
    if (!v & !w & (op == O_MUL)) return n;
    block {
      if (op == O_ADD) {
        rv = v + w;
        break;
      }
      if (op == O_SUB) {
        rv = v - w;
        break;
      }
      if (op == O_MUL) {
        if ((v > 94906265n) | (v < -94906265n) | ((w > 94906265n) | (w < -94906265n))) return n;
        rv = v * w;
        if (!rv & ((v < 0n) | (w < 0n))) return n;
        break;
      }
      if (op == O_BOR) {
        rv = extend(wrap(v) | wrap(w));
        break;
      }
      if (op == O_BAND) {
        rv = extend(wrap(v) & wrap(w));
        break;
      }
      if (op == O_XOR) {
        rv = extend(wrap(v) ^ wrap(w));
        break;
      }
      if (op == O_SHL) {
        rv = extend(wrap(v) << wrap(w));
        break;
      }
      if (op == O_SHR) {
        rv = extend(wrap(v) >> wrap(w));
        break;
      }
      rv = extendU(wrap(v) >>> wrap(w));
    }
    if ((rv > 9007199254740991n) | (rv < -9007199254740991n)) return n;
    k = integerNode(rv);
    la = numberLength(a) + numberLength(b) + stringLength(load32(op << 2, OPS));
    if (numberLength(k) <=u la) return k;
  }
  return n;
}

fn unnamed(n: Node) {
  let s: Symbol;

  if (n.a) {
    s = symbolOf(n.a);
    if (!s.refs & !s.scope.eval) {
      dropNode(n.a);
      n.a = 0;
    }
  }
}

fn compressExpression(n: Node) -> Node {
  let t: i32, a: Node, b: Node, k: i32, s: Symbol, base: i32, op: i32, r: i32, m: i32, e: Node, q: Node;
  let i: i32, ok: i32, c: i32, f: i32;

  t = n.type;
  if (t == ID) {
    s = symbolOf(n);
    if ((s.lit != 0) & !hasFlag(n, F_DECL)) {
      a = copyLiteral(s.lit);
      dropNode(n);
      return a;
    }
    if ((s.kind == DGLOBAL) & !s.declarations) {
      if (n.x == A_undefined) {
        dropNode(n);
        return createNode(UNDEF);
      }
      if (n.x == A_Infinity) {
        dropNode(n);
        return createNode(INF);
      }
    }
    return n;
  }
  if ((t <=u META) & (t != TPL)) return n;
  if (t == DOT) {
    n.a = compressExpression(n.a);
    return n;
  }
  if (t == FN) {
    compressFunction(n);
    unnamed(n);
    return n;
  }
  if (t == CLASS) {
    compressClass(n);
    unnamed(n);
    return n;
  }
  if (t == OBJ) {
    a = n.a;
    while (a) {
      if (isNode(a, SPREAD)) {
        a.a = compressExpression(a.a);
      } else {
        compressKey(a);
        a.b = compressExpression(a.b);
      }
      a = a.next;
    }
    return n;
  }
  if (t == ARR) {
    n.a = compressList(n.a);
    return n;
  }
  if (t == BIN) {
    base = stackTop;
    loop {
      if (!isNode(n, BIN)) break;
      pushNode(n);
      n = n.a;
    }
    n = compressExpression(n);
    loop {
      if (stackTop <=u base) break;
      stackTop = stackTop - 1;
      b = stackNode(stackTop);
      b.a = n;
      b.b = compressExpression(b.b);
      n = foldBinary(b);
    }
    return n;
  }
  if (t == UNARY) {
    a = compressExpression(n.a);
    n.a = a;
    op = n.op;
    if (op == O_NOT) return negate(a);
    if ((op == O_VOID) & isPrimitive(a)) return createNode(UNDEF);
    if (op == O_TYPEOF) {
      s = 0;
      k = staticType(a);
      if ((k != 0) & isPrimitive(a)) {
        if (k == TY_BOOL) {
          s = "boolean";
        }
        if (k == TY_NUM) {
          s = "number";
        }
        if (k == TY_STR) {
          s = "string";
        }
        if (k == TY_UNDEF) {
          s = "undefined";
        }
      } else if (isNode(a, FN)) {
        s = "function";
      }
      if (s) {
        dropNode(a);
        return textNode(STR, s, stringLength(s));
      }
    }
    return n;
  }
  if (t == ASSIGN) {
    compressPattern(n.a);
    b = compressExpression(n.b);
    n.b = b;
    a = n.a;
    if ((n.op == O_ASG) & isNode(a, ID) & (isNode(b, BIN) & isNode(b.a, ID))) {
      if (symbolOf(a) == symbolOf(b.a)) {
        op = b.op;
        r = 0;
        if ((op >=u O_BOR) & (op <=u O_BAND)) {
          r = O_ABOR + (op - O_BOR);
        }
        if ((op >=u O_SHL) & (op <=u O_POW)) {
          r = O_ASHL + (op - O_SHL);
        }
        if (r) {
          dropNode(b.a);
          n.op = r;
          n.b = b.b;
        } else if (op <=u O_AND) {
          dropNode(b.a);
          n.op = select(O_AAND, select(O_AOR, O_ANULLISH, op == O_OR), op == O_AND);
          n.b = b.b;
        }
      }
    }
    return n;
  }
  if (t == COND) {
    a = compressExpression(n.a);
    k = truthiness(a);
    if (k >= 0) {
      dropNode(a);
      dropNode(select(n.c, n.b, k));
      return compressExpression(select(n.b, n.c, k));
    }
    b = compressExpression(n.b);
    return conditional(a, b, compressExpression(n.c));
  }
  if (t == INDEX) {
    n.a = compressExpression(n.a);
    if (isNode(n.b, PRIV)) return n;
    b = compressExpression(n.b);
    n.b = b;
    if (isNode(b, STR)) {
      if (isIdentifierName(b.x, b.y)) {
        n.type = DOT;
        n.x = internBytes(b.x, b.y);
        n.b = 0;
      } else if (isCanonicalIndex(b.x, b.y)) {
        b.type = NUM;
      }
    }
    return n;
  }
  if (t == SEQ) {
    r = 0;
    a = n.a;
    while (a) {
      b = a.next;
      a.next = 0;
      a = compressExpression(a);
      if (b) {
        a = sideEffects(a);
      }
      r = sequence(r, a);
      a = b;
    }
    return r;
  }
  if ((t == CALL) | (t == NEW)) {
    a = n.a;
    m = isNode(a, DOT) | isNode(a, INDEX);
    b = compressExpression(a);
    f = isNode(b, DOT) | isNode(b, INDEX) | isGlobal(b, A_eval);
    if ((t == CALL) & isNode(a, SEQ) & (!isNode(b, SEQ) & f)) {
      b = sequence(textNode(NUM, "0", 1), b);
    } else if ((t == CALL) & !m & (!isNode(a, ID) & f)) {
      b = sequence(textNode(NUM, "0", 1), b);
    }
    n.a = b;
    n.b = compressList(n.b);
    if ((t == CALL) & isNode(n.a, DOT)) {
      if (isNode(n.a.a, STR) & !hasFlag(n, F_CHAIN)) {
        if ((Atom(n.a.x).length == 10) & equalBytes(Atom(n.a.x).s, "charCodeAt", 10)) {
          if (n.b ? !n.b.next : 1) {
            s = n.a.a;
            ok = 1;
            i = 0;
            loop {
              if (i >=u Node(s).y) break;
              if (byteAt(Node(s).x + i) >=u 0x80) {
                ok = 0;
              }
              i = i + 1;
            }
            integer = 0n;
            if (ok) {
              if (n.b ? integerValue(n.b) : 1) {
                if ((integer >= 0n) & (integer < extendU(Node(s).y))) {
                  return integerNode(extendU(byteAt(Node(s).x + wrap(integer))));
                }
              }
            }
          }
        }
      }
    }
    return n;
  }
  if (t == TPL) {
    if (n.b) {
      n.b = compressExpression(n.b);
    }
    a = n.a;
    while (a) {
      if (!isNode(a, TQ)) {
        b = a.next;
        r = compressExpression(a);
        if (r != a) {
          memory.copy(a, r, sizeof(Node));
        }
        a.next = b;
      }
      a = a.next;
    }
    if (!n.b) {
      a = n.a;
      while (a) {
        if (!a.next) break;
        e = a.next;
        q = e.next;
        ok = 0;
        if (isNode(e, NUM) & isCanonicalIndex(e.x, e.y)) {
          ok = 1;
        }
        if (isNode(e, STR)) {
          ok = 1;
          i = 0;
          loop {
            if (i >=u e.y) break;
            c = byteAt(e.x + i);
            if ((c == '\\') | (c == '`') | ((c == '$') | (c == '\r'))) {
              ok = 0;
            }
            i = i + 1;
          }
        }
        if (ok) {
          discard concat(a, e);
          discard concat(a, q);
          a.next = q.next;
        } else {
          a = q;
        }
      }
    }
    return n;
  }
  k = load8(t, KID);
  f = n + Node.a;
  while (k) {
    c = load32(f);
    if (c) {
      if ((k & 3) == 1) {
        store32(f, compressExpression(c));
      }
      if ((k & 3) == 2) {
        store32(f, compressList(c));
      }
    }
    k = k >>> 2;
    f = f + 4;
  }
  return n;
}

fn jumps(s: Node) -> i32 {
  let t: i32;

  if (!s) return 0;
  t = s.type;
  if (t == BLOCK) {
    if (!s.a) return 0;
    return jumps(tailOf(s.a));
  }
  if (t == IF) {
    if (!s.c) return 0;
    if (!jumps(s.b)) return 0;
    return jumps(s.c);
  }
  return (t == RETURN) | (t == THROW) | ((t == BREAK) | (t == CONTINUE));
}

fn hoistIdentifier(p: Node, out: i32) {
  let i: Node = createNode(ID);
  i.x = p.x;
  i.a = p.a;
  i.flags = F_DECL;
  symbolOf(i).uses = symbolOf(i).uses + 1;
  append(out, unaryNode(DECL, i));
}

fn hoist(n: Node, out: i32) {
  let d: Node, st: i32, k: i32, p: Node, q: Node, t: i32, c: Node;

  while (n) {
    t = n.type;
    if ((t == VAR) & (n.op == DVAR)) {
      d = n.a;
      while (d) {
        st = alloc(256);
        store32(st, d.a);
        k = 1;
        while (k) {
          k = k - 1;
          p = load32(st + (k << 2));
          if (isNode(p, ID)) {
            hoistIdentifier(p, out);
          }
          if (isNode(p, ASSIGN) | isNode(p, SPREAD)) {
            store32(st + (k << 2), p.a);
            k = k + 1;
          }
          if (isNode(p, ARR) | isNode(p, OBJ)) {
            q = p.a;
            while (q) {
              if (k < 63) {
                store32(st + (k << 2), isNode(p, ARR) ? q : select(q.a, q.b, isNode(q, SPREAD)));
                k = k + 1;
              }
              q = q.next;
            }
          }
        }
        d = d.next;
      }
    }
    if (t == FDECL) {
      if (symbolOf(n.a.a).link) {
        hoistIdentifier(n.a.a, out);
      }
    }
    if (t == IF) {
      if (n.b) {
        hoist(n.b, out);
      }
      if (n.c) {
        hoist(n.c, out);
      }
    }
    if (t == BLOCK) {
      hoist(n.a, out);
    }
    if ((t == FOR) | (t == FORIN)) {
      if (n.a) {
        if (isNode(n.a, VAR)) {
          hoist(n.a, out);
        }
      }
      hoist(n.d, out);
    }
    if ((t == DOWHILE) | (t == LABEL)) {
      hoist(n.a, out);
    }
    if (t == WITH) {
      hoist(n.b, out);
    }
    if (t == TRY) {
      hoist(n.a, out);
      hoist(n.c, out);
      hoist(n.d, out);
    }
    if (t == SWITCH) {
      c = n.b;
      while (c) {
        hoist(c.b, out);
        c = c.next;
      }
    }
    n = n.next;
  }
}

fn kill(s: i32) -> Node {
  let l: List, p: Node, v: Node;

  l = newList();
  hoist(s, l);
  p = s;
  while (p) {
    dropNode(p);
    p = p.next;
  }
  if (!l.head) return 0;
  v = unaryNode(VAR, l.head);
  v.op = DVAR;
  return v;
}

fn asBody(l: Node) -> Node {
  if (!l) return 0;
  if (!l.next & !hasBlockDeclarations(l)) return l;
  return unaryNode(BLOCK, l);
}

fn unblock(b: Node) -> Node {
  if (!b) return 0;
  if (isNode(b, BLOCK) & !hasBlockDeclarations(b.a)) return b.a;
  return b;
}

fn expressionStatement(e: i32) -> Node {
  if (e) {
    e = sideEffects(e);
  }
  return e ? unaryNode(EXPR, e) : 0;
}

fn simplifyIf(s: Node) -> Node {
  let t: Node, b: Node, c: Node, k: i32, r: i32, q: Node, keep: i32, v: Node, x: i32;

  t = simplifyCondition(s.a);
  b = s.b;
  c = s.c;
  k = truthiness(t);
  s.next = 0;
  if (b) {
    if (isNode(b, EMPTY)) {
      b = 0;
    }
  }
  if (c) {
    if (isNode(c, EMPTY)) {
      c = 0;
    }
  }
  if (isNode(t, SEQ)) {
    r = popSequence(t);
    s.a = sequenceTail;
    q = expressionStatement(r);
    s = simplifyIf(s);
    if (!q) return s;
    q.next = s;
    return q;
  }
  if (k >= 0) {
    dropNode(t);
    keep = select(b, c, k);
    v = kill(select(c, b, k));
    if (keep) {
      keep = unblock(keep);
    }
    if (!v) return keep;
    v.next = keep;
    return v;
  }
  if (!b & !c) return expressionStatement(t);
  if (!b) {
    t = negateCondition(t);
    b = c;
    c = 0;
  }
  if (c) {
    if (isNot(t)) {
      t = t.a;
      x = b;
      b = c;
      c = x;
    }
  }
  if (isNode(b, EXPR) & !c) return unaryNode(EXPR, logicalAnd(t, b.a));
  if (c) {
    if (isNode(b, EXPR) & isNode(c, EXPR)) return unaryNode(EXPR, conditional(t, b.a, c.a));
    if (isNode(b, RETURN) & isNode(c, RETURN)) {
      if (!b.a & !c.a) {
        q = expressionStatement(t);
        if (q) {
          q.next = b;
        } else {
          q = b;
        }
        return q;
      }
      b.a = conditional(t, orUndefined(b.a), orUndefined(c.a));
      return b;
    }
    if (isNode(b, THROW) & isNode(c, THROW)) {
      b.a = conditional(t, b.a, c.a);
      return b;
    }
  }
  if (!c) {
    if (isNode(b, IF)) {
      if (!b.c) {
        t = logicalBinary(O_AND, t, b.a);
        b = b.b;
      }
    }
  }
  s.a = t;
  s.b = b;
  s.c = c;
  return s;
}

enum {
  SUB_GO, SUB_STOP, SUB_OK
}

global inlineSymbol: Symbol = 0;
global initializer: Node = 0;
global initializerLevel: i32 = 0;

fn effect() -> i32 {
  return select(SUB_GO, SUB_STOP, initializerLevel == 2);
}

fn hasThis(n: i32) -> i32 {
  return isNode(n, DOT) | isNode(n, INDEX);
}

fn orEffect(r: i32) -> i32 {
  return select(r, effect(), r);
}

fn substituteList(p: i32) -> i32 {
  let n: i32, r: i32;

  loop {
    n = load32(p);
    if (!n) break;
    if (isNode(n, SPREAD)) {
      r = substitute(n + Node.a);
      if (r == SUB_GO) {
        r = effect();
      }
    } else {
      r = substitute(p);
    }
    if (r) return r;
    p = load32(p) + Node.next;
  }
  return SUB_GO;
}

fn substitute(p: i32) -> i32 {
  let n: Node, t: i32, r: i32, s: Symbol, e: Node, q: i32, op: i32;

  n = load32(p);
  t = n.type;
  if (t == ID) {
    s = symbolOf(n);
    if (s == inlineSymbol) {
      initializer.next = n.next;
      store32(p, initializer);
      return SUB_OK;
    }
    if (s.kind == DGLOBAL) return effect();
    if (initializerLevel >= 1) return SUB_GO;
    if (!(s.writes | s.link | ((s.declarations != 1) | (s.kind == DVAR) | s.fixed))) return SUB_GO;
    return SUB_STOP;
  }
  if ((t == NUM) | (t == BIG) | ((t == STR) | (t == REGEX)) | ((t == TRU) | (t == FAL) | ((t == NUL) | (t == UNDEF))) | ((t == INF) | (t == FN) | ((t == THIS) | (t == META)) | ((t == HOLE) | (t == SUPER) | (t == TQ)))) {
    return SUB_GO;
  }
  if (t == DOT) return orEffect(substitute(n + Node.a));
  if (t == INDEX) {
    r = substitute(n + Node.a);
    if (r) return r;
    if (isNode(n.b, PRIV)) return effect();
    if (hasFlag(n, F_OPT) & (initializerLevel < 1)) return SUB_STOP;
    return orEffect(substitute(n + Node.b));
  }
  if (t == CALL) {
    if (isNode(n.a, ID)) {
      if (symbolOf(n.a) == inlineSymbol) {
        if (hasThis(initializer) | isGlobal(initializer, A_eval)) return SUB_STOP;
      }
    }
    r = substitute(n + Node.a);
    if (r) return r;
    if (hasFlag(n, 6) & (initializerLevel < 1)) return SUB_STOP;
    return orEffect(substituteList(n + Node.b));
  }
  if (t == NEW) {
    r = substitute(n + Node.a);
    if (r) return r;
    return orEffect(substituteList(n + Node.b));
  }
  if (t == UNARY) {
    op = n.op;
    if ((op == O_DELETE) | (op == O_INC) | (op == O_DEC)) return SUB_STOP;
    if ((op == O_TYPEOF) & isNode(n.a, ID) & isNode(initializer, ID)) {
      if (symbolOf(initializer).kind == DGLOBAL) return SUB_STOP;
    }
    r = substitute(n + Node.a);
    if (r) return r;
    if ((op == O_NOT) | (op == O_VOID) | (op == O_TYPEOF)) return SUB_GO;
    return effect();
  }
  if (t == BIN) {
    if (isNode(n.a, PRIV)) return SUB_STOP;
    r = substitute(n + Node.a);
    if (r) return r;
    if (n.op <=u O_AND) {
      if (initializerLevel < 1) return SUB_STOP;
      return substitute(n + Node.b);
    }
    r = substitute(n + Node.b);
    if (r) return r;
    if ((n.op == O_SEQ) | (n.op == O_SNE)) return SUB_GO;
    return effect();
  }
  if (t == COND) {
    r = substitute(n + Node.a);
    if (r) return r;
    if (initializerLevel < 1) return SUB_STOP;
    r = substitute(n + Node.b);
    if (r) return r;
    return substitute(n + Node.c);
  }
  if (t == SEQ) {
    n.d = 0;
    return substituteList(n + Node.a);
  }
  if (t == ARR) return substituteList(n + Node.a);
  if (t == OBJ) {
    e = n.a;
    while (e) {
      block {
        if (isNode(e, SPREAD)) {
          r = substitute(e + Node.a);
          if (r) return r;
          if (initializerLevel < 2) return SUB_STOP;
          break;
        }
        if (hasFlag(e, F_COMPUTED)) {
          if (e.op != M_INIT) return SUB_STOP;
          r = substitute(e + Node.a);
          if (r) return r;
          if (initializerLevel < 2) return SUB_STOP;
        }
        r = substitute(e + Node.b);
        if (r) return r;
      }
      e = e.next;
    }
    return SUB_GO;
  }
  if (t == TPL) {
    if (n.b) {
      if (isNode(n.b, ID)) {
        if (symbolOf(n.b) == inlineSymbol) {
          if (hasThis(initializer)) return SUB_STOP;
        }
      }
      r = substitute(n + Node.b);
      if (r) return r;
    }
    q = n + Node.a;
    loop {
      if (!load32(q)) break;
      if (!isNode(load32(q), TQ)) {
        r = substitute(q);
        if (r) return r;
        if (initializerLevel < 2) return SUB_STOP;
      }
      q = load32(q) + Node.next;
    }
    return SUB_GO;
  }
  if (t == ASSIGN) {
    e = n.a;
    op = n.op;
    block {
      if (isNode(e, ID)) {
        if ((op != O_ASG) & (initializerLevel < 1)) return SUB_STOP;
        if ((symbolOf(e).kind == DGLOBAL) & (initializerLevel < 1)) return SUB_STOP;
        break;
      }
      if (isNode(e, DOT)) {
        r = substitute(e + Node.a);
        if (r) return r;
        if ((op != O_ASG) & (initializerLevel < 2)) return SUB_STOP;
        break;
      }
      if (isNode(e, INDEX) & !isNode(e.b, PRIV)) {
        r = substitute(e + Node.a);
        if (r) return r;
        r = substitute(e + Node.b);
        if (r) return r;
        if ((op != O_ASG) & (initializerLevel < 2)) return SUB_STOP;
        break;
      }
      return SUB_STOP;
    }
    if ((op >=u O_ANULLISH) & (op <=u O_AAND) & (initializerLevel < 1)) return SUB_STOP;
    r = substitute(n + Node.b);
    if (r) return r;
    return effect();
  }
  if ((t == AWAIT) | (t == YIELD)) {
    if (n.a) {
      r = substitute(n + Node.a);
      if (r) return r;
    }
    return effect();
  }
  if (t == IMPCALL) return orEffect(substituteList(n + Node.a));
  return SUB_STOP;
}

fn declarationTail(variables: Node) -> Node {
  let declaration: Node, previous: i32;

  if (variables.d) return variables.d;
  declaration = variables.a;
  do {
    declaration.d = previous;
    previous = declaration;
    declaration = declaration.next;
    if (declaration) continue;
  }
  variables.d = previous;
  return previous;
}

fn joinVariables(variables: Node, other: Node) {
  let tail: Node = declarationTail(variables);
  variables.d = declarationTail(other);
  tail.next = other.a;
  other.a.d = tail;
}

fn inlineVariables(s: Node, base: i32) {
  let v: Node, d: Node, pd: Node, y: Symbol, slot: i32, r: i32, t: i32, e: Node;

  loop {
    if (stackTop <=u base) break;
    v = stackNode(stackTop - 1);
    if (!isNode(v, VAR)) break;
    d = declarationTail(v);
    if (!isNode(d.a, ID)) break;
    if (!d.b) break;
    y = symbolOf(d.a);
    if ((y.refs != 1) | y.writes | ((y.declarations != 1) | y.link | (y.fixed | y.scope.eval))) break;
    slot = 0;
    r = SUB_GO;
    inlineSymbol = y;
    initializer = d.b;
    initializerLevel = effectLevel(initializer);
    t = s.type;
    if ((t == EXPR) | (t == RETURN) | ((t == THROW) | (t == IF) | (t == SWITCH))) {
      if (s.a) {
        slot = s + Node.a;
      }
    }
    if (t == FORIN) {
      if (isNode(s.a, VAR)) {
        slot = s + Node.b;
      }
    }
    if (t == VAR) {
      e = s.a;
      while (e) {
        if (r) break;
        if (e.b) {
          r = substitute(e + Node.b);
        }
        if (!r) {
          if (!isNode(e.a, ID)) {
            r = SUB_STOP;
          }
        }
        e = e.next;
      }
    }
    if (slot) {
      r = substitute(slot);
    }
    if (r != SUB_OK) break;
    y.refs = y.refs - 1;
    y.uses = y.uses - 2;
    pd = d.d;
    if (pd) {
      pd.next = 0;
      v.d = pd;
    } else {
      stackTop = stackTop - 1;
    }
  }
}

fn relink(base: i32) -> Node {
  let h: i32, i: i32, p: Node, n: i32;

  i = base;
  loop {
    if (i >=u stackTop) break;
    n = stackNode(i);
    if (p) {
      p.next = n;
    } else {
      h = n;
    }
    p = n;
    i = i + 1;
  }
  if (p) {
    p.next = 0;
  }
  stackTop = base;
  return h;
}

fn mergeStatements(q: Node, kind: i32) -> Node {
  let b: i32, s: Node, l: Node, last: Node, t: i32, p: Node, x: Node, r: i32, nx: i32, v: i32;

  b = stackTop;
  loop merge {
    if (!q) break;
    s = q;
    q = q.next;
    s.next = 0;
    if (stackTop >u b) {
      inlineVariables(s, b);
    }
    last = stackTop >u b ? stackNode(stackTop - 1) : 0;
    t = s.type;
    block {
      if (t == EMPTY) {
        continue merge;
      }
      if (t == EXPR) {
        if (last) {
          if (isNode(last, EXPR)) {
            last.a = sequence(last.a, s.a);
            continue merge;
          }
        }
        break;
      }
      if (t == EXPDECL) {
        if (last) {
          if (isNode(last, EXPDECL) & isNode(last.a, VAR)) {
            if (isNode(s.a, VAR) & (last.a.op == s.a.op)) {
              joinVariables(last.a, s.a);
              continue merge;
            }
          }
        }
        break;
      }
      if (t == VAR) {
        if (s.op != DVAR) {
          p = s + Node.a;
          loop {
            x = load32(p);
            if (!x) break;
            if (isNode(x.a, ID) ? (symbolOf(x.a).lit != 0) & (!symbolOf(x.a).refs & !symbolOf(x.a).fixed) : 0) {
              dropNode(x.a);
              store32(p, x.next);
              s.d = 0;
            } else {
              p = x + Node.next;
            }
          }
          if (!s.a) {
            continue merge;
          }
        }
        if (last) {
          if (isNode(last, VAR) & (last.op == s.op)) {
            joinVariables(last, s);
            continue merge;
          }
        }
        break;
      }
      if ((t == THROW) | (t == SWITCH) | ((t == RETURN) & (s.a != 0))) {
        if (last) {
          if (isNode(last, EXPR)) {
            s.a = sequence(last.a, s.a);
            stackTop = stackTop - 1;
          }
        }
        break;
      }
      if (t == FORIN) {
        if (!s.op) {
          if (last) {
            if (isNode(last, EXPR)) {
              s.b = sequence(last.a, s.b);
              stackTop = stackTop - 1;
            }
          }
        }
        break;
      }
      if (t == FOR) {
        if (last) {
          if (isNode(last, EXPR) & (s.a ? !isNode(s.a, VAR) : 1)) {
            s.a = s.a ? sequence(last.a, s.a) : last.a;
            stackTop = stackTop - 1;
          } else if (isNode(last, VAR) & (last.op == DVAR) & (s.a ? isNode(s.a, VAR) & (s.a.op == DVAR) : 1)) {
            if (s.a) {
              joinVariables(last, s.a);
            }
            s.a = last;
            stackTop = stackTop - 1;
          }
        }
        break;
      }
      if (t == IF) {
        if (last) {
          if (isNode(last, EXPR)) {
            s.a = sequence(last.a, s.a);
            stackTop = stackTop - 1;
          }
        }
        if (s.c) {
          if (jumps(s.b) | jumps(s.c)) {
            if (!jumps(s.b)) {
              s.a = negateCondition(s.a);
              x = s.b;
              s.b = s.c;
              s.c = x;
            }
            r = unblock(s.c);
            s.c = 0;
            tailOf(r).next = q;
            q = r;
          }
        }
        if (!s.c & (q != 0)) {
          if (((kind == S_FN) & (isNode(s.b, RETURN) & !s.b.a)) | ((kind == S_LOOP) & (isNode(s.b, CONTINUE) & !s.b.x))) {
            if (!hasBlockDeclarations(q)) {
              s.a = negateCondition(s.a);
              s.b = asBody(mergeStatements(q, kind));
              q = simplifyIf(s);
              kind = S_OTHER;
              continue merge;
            }
          }
        }
        break;
      }
    }
    pushNode(s);
    if ((t == RETURN) | (t == THROW) | ((t == BREAK) | (t == CONTINUE))) {
      while (q) {
        nx = q.next;
        q.next = 0;
        if (isNode(q, FDECL) | isNode(q, CDECL) | (isNode(q, VAR) & (q.op != DVAR))) {
          pushNode(q);
        } else {
          v = kill(q);
          if (v) {
            pushNode(v);
          }
        }
        q = nx;
      }
    }
  }
  if (stackTop >u b) {
    last = stackNode(stackTop - 1);
    if ((kind == S_FN) & (isNode(last, RETURN) & !last.a)) {
      stackTop = stackTop - 1;
    }
  }
  if (stackTop >u b) {
    last = stackNode(stackTop - 1);
    if ((kind == S_LOOP) & (isNode(last, CONTINUE) & !last.x)) {
      stackTop = stackTop - 1;
    }
  }
  loop {
    if (stackTop - b <u 2) break;
    l = stackNode(stackTop - 1);
    p = stackNode(stackTop - 2);
    if (!(isNode(l, RETURN) | isNode(l, THROW))) break;
    if (isNode(p, EXPR) & (l.a != 0)) {
      l.a = sequence(p.a, l.a);
      stackTop = stackTop - 1;
      setStackNode(stackTop - 1, l);
      continue;
    }
    if (!isNode(p, IF)) break;
    if (p.c) break;
    if (p.b.type != l.type) break;
    if (!l.a & !p.b.a) break;
    l.a = conditional(p.a, orUndefined(p.b.a), orUndefined(l.a));
    stackTop = stackTop - 1;
    setStackNode(stackTop - 1, l);
  }
  return relink(b);
}

fn compressBody(s: i32, kind: i32) -> Node {
  return asBody(compressStatements(s, kind));
}

fn canUseLet(p: Node) -> i32 {
  let t: i32, e: Node;

  t = p.type;
  if (t == ID) return !(symbolOf(p).writes | symbolOf(p).fixed | symbolOf(p).scope.eval);
  if ((t == ASSIGN) | (t == SPREAD)) return canUseLet(p.a);
  if ((t == ARR) | (t == OBJ)) {
    e = p.a;
    while (e) {
      if (!canUseLet(t == ARR ? e : select(e.a, e.b, isNode(e, SPREAD)))) return 0;
      e = e.next;
    }
  }
  return 1;
}

fn compressVariables(s: Node) {
  let d: Node, ok: i32;

  if (s.op == DCONST) {
    ok = 1;
    d = s.a;
    while (d) {
      if (!canUseLet(d.a)) {
        ok = 0;
      }
      d = d.next;
    }
    if (ok) {
      s.op = DLET;
    }
  }
  d = s.a;
  while (d) {
    compressPattern(d.a);
    if (d.b) {
      d.b = compressExpression(d.b);
      rememberLiteral(d);
      if (isNode(d.b, UNDEF) & (s.op == DLET) & isNode(d.a, ID)) {
        d.b = 0;
      }
    }
    d = d.next;
  }
}

fn compressStatement(s: Node) -> Node {
  let t: i32, k: i32, l: Node, dead: Node, live: i32, f: Node, bl: i32, x: i32, rest: i32, o: List;
  let c: Node, z: Node, p: Node, d: i32, y: Symbol;

  t = s.type;
  if (t == EMPTY) return 0;
  if (t == EXPR) return expressionStatement(compressExpression(s.a));
  if (t == VAR) {
    compressVariables(s);
    return s;
  }
  if (t == FDECL) {
    compressFunction(s.a);
    return s;
  }
  if (t == CDECL) {
    compressClass(s.a);
    return s;
  }
  if (t == RETURN) {
    if (s.a) {
      s.a = compressExpression(s.a);
      if (isNode(s.a, UNDEF) & !asyncGenerator) {
        s.a = 0;
      }
    }
    return s;
  }
  if (t == THROW) {
    s.a = compressExpression(s.a);
    return s;
  }
  if (t == BLOCK) {
    s.a = compressStatements(s.a, S_OTHER);
    return unblock(s);
  }
  if (t == IF) {
    s.a = compressExpression(s.a);
    k = truthiness(simplifyCondition(s.a));
    if (k >= 0) {
      dead = select(s.c, s.b, k);
      live = select(s.b, s.c, k);
      dropNode(s.a);
      dead = kill(dead);
      if (live) {
        live = compressBody(live, S_OTHER);
      }
      if (live) {
        live = unblock(live);
      }
      if (!dead) return live;
      dead.next = live;
      return dead;
    }
    s.b = compressBody(s.b, S_OTHER);
    if (s.c) {
      s.c = compressBody(s.c, S_OTHER);
    }
    return simplifyIf(s);
  }
  if (t == FOR) {
    if (s.a) {
      if (isNode(s.a, VAR)) {
        compressVariables(s.a);
      } else {
        s.a = sideEffects(compressExpression(s.a));
      }
    }
    if (s.b) {
      s.b = simplifyCondition(compressExpression(s.b));
      if (truthiness(s.b) == 1) {
        dropNode(s.b);
        s.b = 0;
      }
    }
    if (s.c) {
      s.c = sideEffects(compressExpression(s.c));
    }
    s.d = compressBody(s.d, S_LOOP);
    loop {
      f = s.d;
      bl = 0;
      if (f) {
        if (isNode(f, BLOCK)) {
          bl = 1;
          f = f.a;
        }
      }
      if (!f) break;
      if (!isNode(f, IF)) break;
      if (f.c) break;
      if (!isNode(f.b, BREAK)) break;
      if (f.b.x) break;
      x = negateCondition(f.a);
      rest = f.next;
      s.b = s.b ? logicalBinary(O_AND, s.b, x) : x;
      s.d = bl ? asBody(rest) : 0;
    }
    if (!s.d) {
      s.d = createNode(EMPTY);
    }
    return s;
  }
  if (t == FORIN) {
    if (isNode(s.a, VAR)) {
      compressVariables(s.a);
    } else {
      compressPattern(s.a);
    }
    s.b = compressExpression(s.b);
    s.d = compressBody(s.d, S_LOOP);
    if (!s.d) {
      s.d = createNode(EMPTY);
    }
    return s;
  }
  if (t == DOWHILE) {
    s.a = compressBody(s.a, S_LOOP);
    if (!s.a) {
      s.a = createNode(EMPTY);
    }
    s.b = simplifyCondition(compressExpression(s.b));
    return s;
  }
  if (t == TRY) {
    s.a.a = compressStatements(s.a.a, S_OTHER);
    if (s.b) {
      compressPattern(s.b);
    }
    if (s.c) {
      s.c.a = compressStatements(s.c.a, S_OTHER);
      if (s.b) {
        if (isNode(s.b, ID)) {
          y = symbolOf(s.b);
          if (!y.refs & (y.declarations == 1) & !y.scope.eval) {
            dropNode(s.b);
            s.b = 0;
          }
        }
      }
    }
    if (s.d) {
      s.d.a = compressStatements(s.d.a, S_OTHER);
      if (!s.d.a & (s.c != 0)) {
        s.d = 0;
      }
    }
    if (!s.a.a) {
      o = newList();
      l = s.c ? kill(s.c) : 0;
      s.c = 0;
      if (l) {
        append(o, l);
      }
      if (s.d) {
        d = unblock(s.d);
        if (d) {
          append(o, d);
        }
      }
      return o.head;
    }
    return s;
  }
  if (t == SWITCH) {
    s.a = compressExpression(s.a);
    c = s.b;
    while (c) {
      if (c.a) {
        c.a = compressExpression(c.a);
      }
      c.b = compressStatements(c.b, S_OTHER);
      if (!c.next & (c.b != 0)) {
        z = tailOf(c.b);
        if (isNode(z, BREAK) & !z.x) {
          if (z == c.b) {
            c.b = 0;
          } else {
            p = c.b;
            loop {
              if (p.next == z) break;
              p = p.next;
            }
            p.next = 0;
          }
        }
      }
      c = c.next;
    }
    if (!s.b) return expressionStatement(s.a);
    return s;
  }
  if (t == LABEL) {
    l = compressStatement(s.a);
    if (!s.y) return l;
    s.a = l ? l.next ? asBody(l) : l : createNode(EMPTY);
    return s;
  }
  if (t == WITH) {
    s.a = compressExpression(s.a);
    s.b = compressBody(s.b, S_OTHER);
    if (!s.b) {
      s.b = createNode(EMPTY);
    }
    return s;
  }
  if (t == EXPDECL) {
    if (isNode(s.a, VAR)) {
      compressVariables(s.a);
    } else {
      discard compressStatement(s.a);
    }
    return s;
  }
  if (t == EXPDEF) {
    if (isNode(s.a, FDECL) | isNode(s.a, CDECL)) {
      discard compressStatement(s.a);
    } else {
      s.a = compressExpression(s.a);
    }
    return s;
  }
  return s;
}

fn compressStatements(list: Node, kind: i32) -> Node {
  let s: Node, v: Node, d: Node, l: List, nx: i32, r: i32, t: i32;

  s = list;
  while (s) {
    v = select(s.a, s, isNode(s, EXPDECL));
    if (isNode(v, VAR) & (v.op != DVAR)) {
      d = v.a;
      while (d) {
        rememberLiteral(d);
        d = d.next;
      }
    }
    s = s.next;
  }
  l = newList();
  while (list) {
    nx = list.next;
    list.next = 0;
    r = compressStatement(list);
    store32(l.tail, r);
    loop {
      t = load32(l.tail);
      if (!t) break;
      l.tail = t + Node.next;
    }
    list = nx;
  }
  return mergeStatements(l.head, kind);
}
