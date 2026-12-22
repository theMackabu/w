global stackTop = 0;
global sequenceTail: Node;
global asyncGenerator = 0;

const VSCAP = 1048576;

fn pushNode(node: i32) {
  if (stackTop >=u VSCAP) {
    fail("too many nested statements", source);
  }

  store32(stackTop << 2, node, VS);
  stackTop++;
}

fn stackNode(index: i32) = load32(index << 2, VS);

fn setStackNode(index: i32, node: i32) {
  store32(index << 2, node, VS);
}

fn Node.is(kind: Kind) = self.type == kind;

fn Node.isBinary(op: Tok) = (self.type == Kind.Binary) & (self.op == op);

fn Node.isNot() = (self.type == Kind.Unary) & (self.op == Tok.Not);

fn Node.isZero() = (self.type == Kind.Number) & (self.y == 1) & (byteAt(self.x) == '0');

fn Node.isString(text: i32, length: i32) {
  return (self.type == Kind.String) & (self.y == length) & equalBytes(self.x, text, length);
}

fn sequence(left: Node, right: Node) -> Node {
  if (!left) return right;
  if (!right) return left;

  let head = select(left.a, left, left.is(Kind.Sequence));
  let rest = select(right.a, right, right.is(Kind.Sequence));
  let result = left.is(Kind.Sequence) ? left : unaryNode(Kind.Sequence, head);

  if ((result.d != 0) & left.is(Kind.Sequence)) {
    result.d.next = rest;
  } else {
    head.tail().next = rest;
  }

  result.d = rest.tail();

  return result;
}

fn popSequence(sequenceNode: Node) -> Node {
  let previous = sequenceNode.a;

  if (!previous.next) {
    sequenceTail = previous;
    return 0;
  }

  while (previous.next.next) {
    previous = previous.next;
  }

  sequenceTail = previous.next;
  previous.next = 0;
  sequenceNode.d = previous;

  if (sequenceNode.a == previous) return previous;
  return sequenceNode;
}

fn isNullUndefinedPair(left: Node, right: Node) {
  return (left.is(Kind.Null) & right.is(Kind.Undefined)) |
    (left.is(Kind.Undefined) & right.is(Kind.Null));
}

fn logicalBinary(op: i32, left: Node, right: Node) -> Node {
  if (right.isBinary(op)) return logicalBinary(op, logicalBinary(op, left, right.a), right.b);
  if (
    (right.is(Kind.Assign) & (right.op == Tok.Assign) &
      (left.is(Kind.Id) & right.a.is(Kind.Id))) && left.symbol() == right.a.symbol()
  ) {
    left.drop();
    right.op = select(Tok.AndAssign, select(Tok.OrAssign, Tok.NullishAssign, op == Tok.Or),
      op == Tok.And);
    return right;
  }

  if (left.isNot() & right.isNot() & (op != Tok.Nullish)) {
    left.a = logicalBinary(select(Tok.Or, Tok.And, op == Tok.And), left.a, right.a);
    return left;
  }

  if (
    ((op == Tok.Or) & (left.isBinary(Tok.StrictEq) & right.isBinary(Tok.StrictEq))) &&
      left.a.is(Kind.Id) && left.a.same(right.a) && isNullUndefinedPair(left.b, right.b)
  ) {
    right.drop();
    left.op = Tok.Eq;
    left.b = createNode(Kind.Null);

    return left;
  }

  if (
    ((op == Tok.And) & (left.isBinary(Tok.StrictNe) & right.isBinary(Tok.StrictNe))) &&
      left.a.is(Kind.Id) && left.a.same(right.a) && isNullUndefinedPair(left.b, right.b)
  ) {
    right.drop();
    left.op = Tok.Ne;
    left.b = createNode(Kind.Null);

    return left;
  }

  return binaryNode(Kind.Binary, op, left, right);
}

fn tryOptionalChain(test: Node, expression: Node) -> i32 {
  let access: Node;
  let node: Node;

  if (!test.is(Kind.Id) || test.symbol().kind == Decl.Global) return 0;

  for (node = expression; node.is(Kind.Dot) | node.is(Kind.Index) | node.is(Kind.Call); node = node.a) {
    if (node.has(Flag.Paren) & (node != expression)) return 0;

    access = node;
  }

  if (!access || !node.same(test) || access.has(Flag.Optional)) return 0;
  if (access.is(Kind.Index) & access.b.is(Kind.Private)) return 0;

  for (node = expression; node != access; node = node.a) {
    node.addFlags(Flag.Chain);
  }

  access.addFlags(CHAIN_FLAGS);
  test.drop();
  return 1;
}

fn logicalAnd(test: Node, expression: Node) -> Node {
  if (test.is(Kind.Sequence)) {
    let prefix = popSequence(test);

    return sequence(prefix, logicalAnd(sequenceTail, expression));
  }

  if ((test.isBinary(Tok.Ne) & test.b.is(Kind.Null)) && tryOptionalChain(test.a, expression)) {
    return expression;
  }

  if (
    (test.isBinary(Tok.Eq) & test.b.is(Kind.Null) & test.a.is(Kind.Id)) &&
      (expression.is(Kind.Assign) & (expression.op == Tok.Assign)) && test.a.same(expression.a)
  ) {
    test.drop();
    expression.op = Tok.NullishAssign;
    return expression;
  }

  if (test.isNot()) return logicalBinary(Tok.Or, test.a, expression);
  return logicalBinary(Tok.And, test, expression);
}

fn negate(node: Node) -> Node {
  let truth = node.truthiness();
  let result: Node;

  if (truth >= 0) {
    node.drop();
    return createNode(select(Kind.False, Kind.True, truth));
  }

  if (node.isNot() && node.a.staticType() == Type.Bool) return node.a;

  if (node.is(Kind.Sequence)) {
    result = popSequence(node);
    return sequence(result, negate(sequenceTail));
  }

  if (node.is(Kind.Binary)) {
    let op = node.op;

    switch (op) {
      case Tok.Eq:
        node.op = Tok.Ne;
        return node;
      case Tok.Ne:
        node.op = Tok.Eq;
        return node;
      case Tok.StrictEq:
        node.op = Tok.StrictNe;
        return node;
      case Tok.StrictNe:
        node.op = Tok.StrictEq;
        return node;
    }

    if (
      ((op == Tok.Lt) | (op == Tok.Gt)) &
        (node.b.isString("u", 1) & (node.a.is(Kind.Unary) & (node.a.op == Tok.TypeOf)))
    ) {
      node.op = op ^ (Tok.Lt ^ Tok.Gt);
      return node;
    }
  }

  result = unaryNode(Kind.Unary, simplifyCondition(node));
  result.op = Tok.Not;

  return result;
}

fn negateCondition(node: Node) -> Node {
  if (node.isNot()) return simplifyCondition(node.a);
  if (
    (node.isBinary(Tok.Or) | node.isBinary(Tok.And)) &
      (node.a.isNot() & (node.b.isBinary(Tok.Ne) | node.b.isBinary(Tok.StrictNe)))
  ) {
    node.op = select(Tok.And, Tok.Or, node.op == Tok.Or);
    node.a = node.a.a;
    node.b.op = select(Tok.Eq, Tok.StrictEq, node.b.op == Tok.Ne);

    return node;
  }

  return negate(node);
}

fn simplifyCondition(node: Node) -> Node {
  if (node.isNot()) {
    if (node.a.isNot()) return simplifyCondition(node.a.a);

    node.a = simplifyCondition(node.a);
    return node;
  }

  if (node.isBinary(Tok.And) | node.isBinary(Tok.Or)) {
    node.a = simplifyCondition(node.a);
    node.b = simplifyCondition(node.b);
    let truth = node.b.truthiness();

    if (truth == node.isBinary(Tok.And)) {
      node.b.drop();
      return node.a;
    }

    if (node.a.is(Kind.Unary) & node.b.is(Kind.Unary)) {
      return logicalBinary(node.op, node.a, node.b);
    }

    return node;
  }

  if (
    ((node.isBinary(Tok.StrictNe) | node.isBinary(Tok.Ne)) & node.b.isZero()) &&
      node.a.staticType() == Type.Number
  ) {
    return node.a;
  }

  if (node.is(Kind.Conditional)) {
    node.b = simplifyCondition(node.b);
    node.c = simplifyCondition(node.c);
    return node;
  }

  if (node.is(Kind.Sequence)) {
    let result = popSequence(node);

    return sequence(result, simplifyCondition(sequenceTail));
  }

  return node;
}

fn orUndefined(node: i32) -> Node = node ? node : createNode(Kind.Undefined);

fn conditional(test: Node, yes: Node, no: Node) -> Node {
  let prefix: i32;
  let temp: i32;
  let left: i32;
  let right: i32;
  let result: Node;
  let yesDiff: Node;
  let noDiff: Node;
  let differences: i32;

  if (test.is(Kind.Sequence)) {
    prefix = popSequence(test);
    return sequence(prefix, conditional(sequenceTail, yes, no));
  }

  test = simplifyCondition(test);
  let truth = test.truthiness();

  if (truth >= 0) {
    test.drop();
    select(no, yes, truth).drop();
    return select(yes, no, truth);
  }

  if (test.isNot()) {
    test = test.a;
    temp = yes;
    yes = no;
    no = temp;
  }

  if (yes.same(no)) {
    no.drop();

    if (test.effectLevel()) {
      test.drop();
      return yes;
    }

    return sequence(sideEffects(test), yes);
  }

  if (yes.is(Kind.True) & no.is(Kind.False)) {
    if (test.staticType() == Type.Bool) return test;
    return negate(negate(test));
  }

  if (yes.is(Kind.False) & no.is(Kind.True)) return negate(test);

  if (test.is(Kind.Id)) {
    if (test.same(yes)) {
      test.drop();
      return logicalBinary(Tok.Or, yes, no);
    }

    if (test.same(no)) {
      no.drop();
      return logicalBinary(Tok.And, test, yes);
    }
  }

  if (
    ((test.isBinary(Tok.Eq) | test.isBinary(Tok.Ne)) &
      (test.b.is(Kind.Null) & test.a.is(Kind.Id))) && test.a.symbol().kind != Decl.Global
  ) {
    let ifNull = select(yes, no, test.op == Tok.Eq);
    let ifPresent = select(no, yes, test.op == Tok.Eq);

    if (test.a.same(ifPresent)) {
      test.drop();
      return logicalBinary(Tok.Nullish, ifPresent, ifNull);
    }

    if (Node(ifNull).is(Kind.Undefined) && tryOptionalChain(test.a, ifPresent)) return ifPresent;
  }

  if (yes.is(Kind.True) & (test.staticType() == Type.Bool)) {
    return logicalBinary(Tok.Or, test, no);
  }

  if (no.is(Kind.False) & (test.staticType() == Type.Bool)) {
    return logicalBinary(Tok.And, test, yes);
  }

  if (yes.is(Kind.False)) return logicalBinary(Tok.And, negate(test), no);
  if (no.is(Kind.True)) return logicalBinary(Tok.Or, negate(test), yes);

  if (yes.is(Kind.Conditional)) {
    if (yes.c.same(no)) {
      no.drop();
      return conditional(logicalBinary(Tok.And, test, yes.a), yes.b, yes.c);
    }

    if (yes.b.same(no)) {
      no.drop();
      left = yes.a;
      right = yes.b;
      result = yes.c;

      return conditional(logicalBinary(Tok.And, test, negateCondition(left)), result, right);
    }
  }

  if (no.is(Kind.Conditional) && yes.same(no.b)) {
    yes.drop();
    no.a = simplifyCondition(logicalBinary(Tok.Or, test, no.a));
    return no;
  }

  if (no.is(Kind.Sequence) && yes.same(no.a.tail())) {
    prefix = popSequence(no);
    temp = sequenceTail;
    yes.drop();
    return sequence(logicalBinary(Tok.Or, test, prefix), temp);
  }

  if (yes.is(Kind.Sequence) && no.same(yes.a.tail())) {
    prefix = popSequence(yes);
    temp = sequenceTail;
    no.drop();
    return sequence(logicalBinary(Tok.And, test, prefix), temp);
  }

  if (yes.isBinary(Tok.Or) && yes.b.same(no)) {
    no.drop();
    left = yes.a;
    right = yes.b;

    return binaryNode(Kind.Binary, Tok.Or, logicalBinary(Tok.And, test, left), right);
  }

  if (no.isBinary(Tok.And) && no.b.same(yes)) {
    yes.drop();
    left = no.a;
    right = no.b;

    return binaryNode(Kind.Binary, Tok.And, logicalBinary(Tok.Or, test, left), right);
  }

  block {
    if (!(yes.is(Kind.Call) & no.is(Kind.Call))) break;
    if ((yes.flags | no.flags) & CHAIN_FLAGS) break;
    if (!yes.b | !no.b) break;
    if (!yes.a.same(no.a)) break;
    if (test.effectLevel() < 1) break;
    if (!yes.a.is(Kind.Id)) break;

    let yesArg = yes.b;
    let noArg = no.b;

    loop {
      if (!yesArg | !noArg) break;

      if (!yesArg.same(noArg)) {
        differences++;
        yesDiff = yesArg;
        noDiff = noArg;
      }

      yesArg = yesArg.next;
      noArg = noArg.next;
    }

    if (yesArg | noArg) break;
    if (differences != 1) break;
    if (yesDiff != yes.b) break;
    if (yesDiff.is(Kind.Spread) | noDiff.is(Kind.Spread)) break;

    no.a.drop();

    for (noArg = no.b; noArg; noArg = noArg.next) {
      if (noArg != noDiff) {
        noArg.drop();
      }
    }

    let next = yesDiff.next;

    yesDiff.next = 0;
    noDiff.next = 0;
    result = conditional(test, yesDiff, noDiff);

    if (result.next) {
      result = unaryNode(Kind.Sequence, result);
    }

    result.next = next;
    yes.b = result;

    return yes;
  }

  if (
    (yes.is(Kind.Assign) & no.is(Kind.Assign) & ((yes.op == no.op) & yes.a.is(Kind.Id))) &&
      yes.a.same(no.a) && yes.a.symbol().kind != Decl.Global &&
      (yes.op == Tok.Assign ? 1 : yes.op >=u Tok.BitOrAssign ? test.effectLevel() >= 1 : 0)
  ) {
    countWrites(no.a, -1);
    no.a.drop();
    yes.b = conditional(test, yes.b, no.b);

    return yes;
  }

  result = binaryNode(Kind.Conditional, 0, test, yes);
  result.c = no;

  return result;
}
