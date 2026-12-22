fn compressExpression(node: Node) -> Node {
  let kind = node.type;

  if (kind == Kind.Id) {
    let symbol: Symbol = node.symbol();

    if ((symbol.lit != 0) & !node.has(Flag.Decl)) {
      let literal = copyLiteral(symbol.lit);

      node.drop();
      return literal;
    }

    if ((symbol.kind == Decl.Global) & !symbol.declarations) {
      if (node.x == A_undefined) {
        node.drop();
        return createNode(Kind.Undefined);
      }

      if (node.x == A_Infinity) {
        node.drop();
        return createNode(Kind.Infinity);
      }
    }

    return node;
  }

  if ((kind <=u Kind.Meta) & (kind != Kind.Template)) return node;

  switch (kind) {
    case Kind.Dot:
      node.a = compressExpression(node.a);
      return node;
    case Kind.Function:
      compressFunction(node);
      unnamed(node);
      return node;
    case Kind.Class:
      compressClass(node);
      unnamed(node);
      return node;
    case Kind.Object:
      return compressObject(node);
    case Kind.Array:
      node.a = compressList(node.a);
      return node;
    case Kind.Binary:
      return compressBinaryChain(node);
    case Kind.Unary:
      return compressUnary(node);
    case Kind.Assign:
      return compressAssignment(node);
    case Kind.Conditional:
      return compressConditional(node);
    case Kind.Index:
      return compressIndex(node);
    case Kind.Sequence:
      return compressSequence(node);
    case Kind.Call, Kind.New:
      return compressCall(node, kind);
    case Kind.Template:
      return compressTemplate(node);
  }

  let children = load8(kind, Kind.children);
  let field = node + Node.a;

  while (children) {
    let child = load32(field);

    if (child) {
      if ((children & 3) == 1) {
        store32(field, compressExpression(child));
      }

      if ((children & 3) == 2) {
        store32(field, compressList(child));
      }
    }

    children >>>= 2;
    field += 4;
  }

  return node;
}

fn compressObject(node: Node) -> Node {
  for (let property = node.a; property; property = property.next) {
    if (property.is(Kind.Spread)) {
      property.a = compressExpression(property.a);
    } else {
      compressKey(property);
      property.b = compressExpression(property.b);
    }
  }

  return node;
}

fn compressBinaryChain(node: Node) -> Node {
  let base = stackTop;

  for (; node.is(Kind.Binary); node = node.a) {
    pushNode(node);
  }

  node = compressExpression(node);

  while (stackTop >u base) {
    stackTop--;
    let parent: Node = stackNode(stackTop);

    parent.a = node;
    parent.b = compressExpression(parent.b);
    node = foldBinary(parent);
  }

  return node;
}

fn compressUnary(node: Node) -> Node {
  let operand = compressExpression(node.a);

  node.a = operand;
  let op = node.op;

  if (op == Tok.Not) return negate(operand);
  if ((op == Tok.Void) & operand.isPrimitive()) return createNode(Kind.Undefined);

  if (op == Tok.TypeOf) {
    let typeName: ptr = 0;
    let staticType = operand.staticType();

    if ((staticType != 0) & operand.isPrimitive()) {
      if (staticType == Type.Bool) {
        typeName = "boolean";
      }

      if (staticType == Type.Number) {
        typeName = "number";
      }

      if (staticType == Type.String) {
        typeName = "string";
      }

      if (staticType == Type.Undefined) {
        typeName = "undefined";
      }
    } else if (operand.is(Kind.Function)) {
      typeName = "function";
    }

    if (typeName) {
      operand.drop();
      return textNode(Kind.String, typeName, stringLength(typeName));
    }
  }

  return node;
}

fn compressAssignment(node: Node) -> Node {
  compressPattern(node.a);
  let right = compressExpression(node.b);

  node.b = right;
  let left = node.a;

  if (
    ((node.op == Tok.Assign) & left.is(Kind.Id) & (right.is(Kind.Binary) & right.a.is(Kind.Id))) &&
      left.symbol() == right.a.symbol()
  ) {
    let op = right.op;
    let result = 0;

    if ((op >=u Tok.BitOr) & (op <=u Tok.BitAnd)) {
      result = Tok.BitOrAssign + (op - Tok.BitOr);
    }

    if ((op >=u Tok.Shl) & (op <=u Tok.Pow)) {
      result = Tok.ShlAssign + (op - Tok.Shl);
    }

    if (result) {
      right.a.drop();
      node.op = result;
      node.b = right.b;
    } else if (op <=u Tok.And) {
      right.a.drop();
      node.op = select(Tok.AndAssign, select(Tok.OrAssign, Tok.NullishAssign, op == Tok.Or),
        op == Tok.And);
      node.b = right.b;
    }
  }

  return node;
}

fn compressConditional(node: Node) -> Node {
  let test = compressExpression(node.a);
  let truth = test.truthiness();

  if (truth >= 0) {
    test.drop();
    select(node.c, node.b, truth).drop();
    return compressExpression(select(node.b, node.c, truth));
  }

  let yes = compressExpression(node.b);

  return conditional(test, yes, compressExpression(node.c));
}

fn compressIndex(node: Node) -> Node {
  node.a = compressExpression(node.a);

  if (node.b.is(Kind.Private)) return node;

  let index = compressExpression(node.b);

  node.b = index;

  if (index.is(Kind.String)) {
    if (isIdentifierName(index.x, index.y)) {
      node.type = Kind.Dot;
      node.x = internBytes(index.x, index.y);
      node.b = 0;
    } else if (isCanonicalIndex(index.x, index.y)) {
      index.type = Kind.Number;
    }
  }

  return node;
}

fn compressSequence(node: Node) -> Node {
  let result = 0;
  let item = node.a;

  while (item) {
    let next = item.next;

    item.next = 0;
    item = compressExpression(item);

    if (next) {
      item = sideEffects(item);
    }

    result = sequence(result, item);
    item = next;
  }

  return result;
}

fn compressCall(node: Node, kind: i32) -> Node {
  let original = node.a;
  let wasMember = original.is(Kind.Dot) | original.is(Kind.Index);
  let callee = compressExpression(original);
  let needsReceiver = callee.is(Kind.Dot) | callee.is(Kind.Index) | callee.isGlobal(A_eval);

  if (
    (kind == Kind.Call) & original.is(Kind.Sequence) & (!callee.is(Kind.Sequence) & needsReceiver)
  ) {
    callee = sequence(textNode(Kind.Number, "0", 1), callee);
  } else if ((kind == Kind.Call) & !wasMember & (!original.is(Kind.Id) & needsReceiver)) {
    callee = sequence(textNode(Kind.Number, "0", 1), callee);
  }

  node.a = callee;
  node.b = compressList(node.b);

  if (
    ((kind == Kind.Call) & node.a.is(Kind.Dot)) &&
      (node.a.a.is(Kind.String) & !node.has(Flag.Chain)) &&
      ((Atom(node.a.x).length == 10) & equalBytes(Atom(node.a.x).s, "charCodeAt", 10)) &&
      (node.b ? !node.b.next : 1)
  ) {
    let literal = node.a.a;
    let valid = 1;

    for (let i = 0; i <u literal.y; i++) {
      if (byteAt(literal.x + i) >=u 0x80) {
        valid = 0;
      }
    }

    integer = 0n;

    if (
      valid && (node.b ? integerValue(node.b) : 1) &&
        ((integer >= 0n) & (integer < extendU(literal.y)))
    ) {
      return integerNode(extendU(byteAt(literal.x + wrap(integer))));
    }
  }

  return node;
}

fn compressTemplate(node: Node) -> Node {
  let item: Node;

  if (node.b) {
    node.b = compressExpression(node.b);
  }

  for (item = node.a; item; item = item.next) {
    if (!item.is(Kind.Quasi)) {
      let after = item.next;
      let result = compressExpression(item);

      if (result != item) {
        memory.copy(item, result, sizeof(Node));
      }

      item.next = after;
    }
  }

  if (!node.b) {
    item = node.a;

    while (item) {
      if (!item.next) break;

      let substitution = item.next;
      let nextPart = substitution.next;
      let valid = 0;

      if (substitution.is(Kind.Number) & isCanonicalIndex(substitution.x, substitution.y)) {
        valid = 1;
      }

      if (substitution.is(Kind.String)) {
        valid = 1;

        for (let i = 0; i <u substitution.y; i++) {
          let byte = byteAt(substitution.x + i);

          if ((byte == '\\') | (byte == '`') | ((byte == '$') | (byte == '\r'))) {
            valid = 0;
          }
        }
      }

      if (valid) {
        discard concat(item, substitution);
        discard concat(item, nextPart);
        item.next = nextPart.next;
      } else {
        item = nextPart;
      }
    }
  }

  return node;
}

fn jumps(statement: Node) -> i32 {
  if (!statement) return 0;

  let kind = statement.type;

  if (kind == Kind.Block) {
    if (!statement.a) return 0;
    return jumps(statement.a.tail());
  }

  if (kind == Kind.If) {
    if (!statement.c || !jumps(statement.b)) return 0;
    return jumps(statement.c);
  }

  return (kind == Kind.Return) | (kind == Kind.Throw) |
    ((kind == Kind.Break) | (kind == Kind.Continue));
}

fn hoistIdentifier(pattern: Node, out: List) {
  let identifier = createNode(Kind.Id);

  identifier.x = pattern.x;
  identifier.a = pattern.a;
  identifier.flags = Flag.Decl;
  identifier.symbol().uses = identifier.symbol().uses + 1;
  out.append(unaryNode(Kind.Decl, identifier));
}

fn hoist(statement: Node, out: List) {
  for (; statement; statement = statement.next) {
    let kind = statement.type;

    if ((kind == Kind.Var) & (statement.op == Decl.Var)) {
      for (let declaration = statement.a; declaration; declaration = declaration.next) {
        hoistPattern(declaration, out);
      }
    }

    if (kind == Kind.FnDecl && statement.a.a.symbol().link) {
      hoistIdentifier(statement.a.a, out);
    }

    if (kind == Kind.If) {
      if (statement.b) {
        hoist(statement.b, out);
      }

      if (statement.c) {
        hoist(statement.c, out);
      }
    }

    if (kind == Kind.Block) {
      hoist(statement.a, out);
    }

    if ((kind == Kind.For) | (kind == Kind.ForIn)) {
      if (statement.a && statement.a.is(Kind.Var)) {
        hoist(statement.a, out);
      }

      hoist(statement.d, out);
    }

    if ((kind == Kind.DoWhile) | (kind == Kind.Label)) {
      hoist(statement.a, out);
    }

    if (kind == Kind.With) {
      hoist(statement.b, out);
    }

    if (kind == Kind.Try) {
      hoist(statement.a, out);
      hoist(statement.c, out);
      hoist(statement.d, out);
    }

    if (kind == Kind.Switch) {
      for (let clause = statement.b; clause; clause = clause.next) {
        hoist(clause.b, out);
      }
    }
  }
}

fn hoistPattern(declaration: Node, out: List) -> void {
  let stack = alloc(256);
  store32(stack, declaration.a);

  let depth = 1;

  while (depth) {
    depth--;
    let pattern: Node = load32(stack + (depth << 2));

    if (pattern.is(Kind.Id)) {
      hoistIdentifier(pattern, out);
    }

    if (pattern.is(Kind.Assign) | pattern.is(Kind.Spread)) {
      store32(stack + (depth << 2), pattern.a);
      depth++;
    }

    if (pattern.is(Kind.Array) | pattern.is(Kind.Object)) {
      for (let entry = pattern.a; entry; entry = entry.next) {
        if (depth < 63) {
          store32(stack + (depth << 2), pattern.is(Kind.Array) ? entry :
            select(entry.a, entry.b, entry.is(Kind.Spread)));
          depth++;
        }
      }
    }
  }
}

fn kill(statement: Node) -> Node {
  let declarations = newList();

  hoist(statement, declarations);

  for (let node = statement; node; node = node.next) {
    node.drop();
  }

  if (!declarations.head) return 0;

  let variables = unaryNode(Kind.Var, declarations.head);

  variables.op = Decl.Var;

  return variables;
}

fn asBody(statements: Node) -> Node {
  if (!statements) return 0;
  if (!statements.next & !hasBlockDeclarations(statements)) return statements;
  return unaryNode(Kind.Block, statements);
}

fn unblock(body: Node) -> Node {
  if (!body) return 0;
  if (body.is(Kind.Block) & !hasBlockDeclarations(body.a)) return body.a;
  return body;
}

fn expressionStatement(expression: i32) -> Node {
  if (expression) {
    expression = sideEffects(expression);
  }

  return expression ? unaryNode(Kind.Expr, expression) : 0;
}

fn simplifyIf(statement: Node) -> Node {
  let test = simplifyCondition(statement.a);
  let yes = statement.b;
  let no = statement.c;
  let truth = test.truthiness();
  let next: Node;

  statement.next = 0;

  if (yes && yes.is(Kind.Empty)) {
    yes = 0;
  }

  if (no && no.is(Kind.Empty)) {
    no = 0;
  }

  if (test.is(Kind.Sequence)) {
    let result = popSequence(test);

    statement.a = sequenceTail;
    next = expressionStatement(result);
    statement = simplifyIf(statement);

    if (!next) return statement;

    next.next = statement;

    return next;
  }

  if (truth >= 0) {
    test.drop();
    let keep = select(yes, no, truth);
    let value = kill(select(no, yes, truth));

    if (keep) {
      keep = unblock(keep);
    }

    if (!value) return keep;

    value.next = keep;

    return value;
  }

  if (!yes & !no) return expressionStatement(test);

  if (!yes) {
    test = negateCondition(test);
    yes = no;
    no = 0;
  }

  if (no && test.isNot()) {
    test = test.a;
    let temp = yes;

    yes = no;
    no = temp;
  }

  if (yes.is(Kind.Expr) & !no) return unaryNode(Kind.Expr, logicalAnd(test, yes.a));

  if (no) {
    if (yes.is(Kind.Expr) & no.is(Kind.Expr)) {
      return unaryNode(Kind.Expr, conditional(test, yes.a, no.a));
    }

    if (yes.is(Kind.Return) & no.is(Kind.Return)) {
      if (!yes.a & !no.a) {
        next = expressionStatement(test);

        if (next) {
          next.next = yes;
        } else {
          next = yes;
        }

        return next;
      }

      yes.a = conditional(test, orUndefined(yes.a), orUndefined(no.a));
      return yes;
    }

    if (yes.is(Kind.Throw) & no.is(Kind.Throw)) {
      yes.a = conditional(test, yes.a, no.a);
      return yes;
    }
  }

  if (!no && yes.is(Kind.If) && !yes.c) {
    test = logicalBinary(Tok.And, test, yes.a);
    yes = yes.b;
  }

  statement.a = test;
  statement.b = yes;
  statement.c = no;

  return statement;
}
