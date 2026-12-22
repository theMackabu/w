fn mergeStatements(pending: Node, kind: i32) -> Node {
  let base = stackTop;
  let last: Node;

  loop merge {
    if (!pending) break;

    let statement: Node = pending;

    pending = pending.next;
    statement.next = 0;

    if (stackTop >u base) {
      inlineVariables(statement, base);
    }

    last = stackTop >u base ? stackNode(stackTop - 1) : 0;
    let nodeType = statement.type;

    block {
      if (nodeType == Kind.Empty) {
        continue merge;
      }

      if (nodeType == Kind.Expr) {
        if (last && last.is(Kind.Expr)) {
          last.a = sequence(last.a, statement.a);
          continue merge;
        }
        break;
      }

      if (nodeType == Kind.ExportDecl) {
        if (
          last && (last.is(Kind.ExportDecl) & last.a.is(Kind.Var)) &&
            (statement.a.is(Kind.Var) & (last.a.op == statement.a.op))
        ) {
          joinVariables(last.a, statement.a);
          continue merge;
        }
        break;
      }

      if (nodeType == Kind.Var) {
        if (statement.op != Decl.Var) {
          removeUnusedDeclarations(statement);

          if (!statement.a) {
            continue merge;
          }
        }

        if (last && (last.is(Kind.Var) & (last.op == statement.op))) {
          joinVariables(last, statement);
          continue merge;
        }
        break;
      }

      if (
        (nodeType == Kind.Throw) | (nodeType == Kind.Switch) |
          ((nodeType == Kind.Return) & (statement.a != 0))
      ) {
        if (last && last.is(Kind.Expr)) {
          statement.a = sequence(last.a, statement.a);
          stackTop--;
        }
        break;
      }

      if (nodeType == Kind.ForIn) {
        if (!statement.op && last && last.is(Kind.Expr)) {
          statement.b = sequence(last.a, statement.b);
          stackTop--;
        }
        break;
      }

      if (nodeType == Kind.For) {
        mergeForInitializer(statement, last);
        break;
      }

      if (nodeType == Kind.If) {
        if (last && last.is(Kind.Expr)) {
          statement.a = sequence(last.a, statement.a);
          stackTop--;
        }

        if (statement.c && (jumps(statement.b) | jumps(statement.c))) {
          if (!jumps(statement.b)) {
            statement.a = negateCondition(statement.a);
            let thenBranch = statement.b;
            statement.b = statement.c;
            statement.c = thenBranch;
          }

          let rest = unblock(statement.c);

          statement.c = 0;
          rest.tail().next = pending;
          pending = rest;
        }

        if (
          (!statement.c & (pending != 0)) &&
            (((kind == Body.Function) & (statement.b.is(Kind.Return) & !statement.b.a)) |
            ((kind == Body.Loop) & (statement.b.is(Kind.Continue) & !statement.b.x))) &&
            !hasBlockDeclarations(pending)
        ) {
          statement.a = negateCondition(statement.a);
          statement.b = asBody(mergeStatements(pending, kind));
          pending = simplifyIf(statement);
          kind = Body.Other;
          continue merge;
        }
        break;
      }
    }

    pushNode(statement);

    if (
      (nodeType == Kind.Return) | (nodeType == Kind.Throw) |
        ((nodeType == Kind.Break) | (nodeType == Kind.Continue))
    ) {
      while (pending) {
        let next = pending.next;

        pending.next = 0;

        if (
          pending.is(Kind.FnDecl) | pending.is(Kind.ClassDecl) |
            (pending.is(Kind.Var) & (pending.op != Decl.Var))
        ) {
          pushNode(pending);
        } else {
          let hoisted = kill(pending);

          if (hoisted) {
            pushNode(hoisted);
          }
        }

        pending = next;
      }
    }
  }

  if (stackTop >u base) {
    last = stackNode(stackTop - 1);

    if ((kind == Body.Function) & (last.is(Kind.Return) & !last.a)) {
      stackTop--;
    }
  }

  if (stackTop >u base) {
    last = stackNode(stackTop - 1);

    if ((kind == Body.Loop) & (last.is(Kind.Continue) & !last.x)) {
      stackTop--;
    }
  }

  while (stackTop - base >=u 2) {
    let tail: Node = stackNode(stackTop - 1);

    let previous: Node = stackNode(stackTop - 2);

    if (!(tail.is(Kind.Return) | tail.is(Kind.Throw))) break;

    if (previous.is(Kind.Expr) & (tail.a != 0)) {
      tail.a = sequence(previous.a, tail.a);
      stackTop--;
      setStackNode(stackTop - 1, tail);
      continue;
    }

    if (!previous.is(Kind.If)) break;
    if (previous.c) break;
    if (previous.b.type != tail.type) break;
    if (!tail.a & !previous.b.a) break;

    tail.a = conditional(previous.a, orUndefined(previous.b.a), orUndefined(tail.a));
    stackTop--;
    setStackNode(stackTop - 1, tail);
  }

  return relink(base);
}

fn removeUnusedDeclarations(statement: Node) -> void {
  let slot = statement + Node.a;

  loop {
    let declaration: Node = load32(slot);

    if (!declaration) break;
    if (
      declaration.a.is(Kind.Id) ? (declaration.a.symbol().lit != 0) &
        (!declaration.a.symbol().refs & !declaration.a.symbol().fixed) : 0
    ) {
      declaration.a.drop();
      store32(slot, declaration.next);
      statement.d = 0;
    } else {
      slot = declaration + Node.next;
    }
  }
}

fn mergeForInitializer(statement: Node, last: Node) -> void {
  if (last) {
    if (last.is(Kind.Expr) & (statement.a ? !statement.a.is(Kind.Var) : 1)) {
      statement.a = statement.a ? sequence(last.a, statement.a) : last.a;
      stackTop--;
    } else if (
      last.is(Kind.Var) & (last.op == Decl.Var) &
        (statement.a ? statement.a.is(Kind.Var) & (statement.a.op == Decl.Var) : 1)
    ) {
      if (statement.a) {
        joinVariables(last, statement.a);
      }

      statement.a = last;
      stackTop--;
    }
  }
}

fn compressBody(statement: i32, kind: i32) -> Node = asBody(compressStatements(statement, kind));

fn canUseLet(pattern: Node) -> i32 {
  let kind = pattern.type;

  if (kind == Kind.Id) {
    return !(pattern.symbol().writes | pattern.symbol().fixed | pattern.symbol().scope.eval);
  }

  if ((kind == Kind.Assign) | (kind == Kind.Spread)) return canUseLet(pattern.a);

  if ((kind == Kind.Array) | (kind == Kind.Object)) {
    for (let entry = pattern.a; entry; entry = entry.next) {
      if (
        !canUseLet(kind == Kind.Array ? entry : select(entry.a, entry.b, entry.is(Kind.Spread)))
      ) {
        return 0;
      }
    }
  }

  return 1;
}

fn compressVariables(statement: Node) {
  let declaration: Node;

  if (statement.op == Decl.Const) {
    let mutable = 1;

    for (declaration = statement.a; declaration; declaration = declaration.next) {
      if (!canUseLet(declaration.a)) {
        mutable = 0;
      }
    }

    if (mutable) {
      statement.op = Decl.Let;
    }
  }

  for (declaration = statement.a; declaration; declaration = declaration.next) {
    compressPattern(declaration.a);

    if (declaration.b) {
      declaration.b = compressExpression(declaration.b);
      rememberLiteral(declaration);

      if (
        declaration.b.is(Kind.Undefined) & (statement.op == Decl.Let) & declaration.a.is(Kind.Id)
      ) {
        declaration.b = 0;
      }
    }
  }
}

fn compressStatement(statement: Node) -> Node {
  let nodeType = statement.type;

  switch (nodeType) {
    case Kind.Empty:
      return 0;
    case Kind.Expr:
      return expressionStatement(compressExpression(statement.a));
    case Kind.Var:
      compressVariables(statement);
      return statement;
    case Kind.FnDecl:
      compressFunction(statement.a);
      return statement;
    case Kind.ClassDecl:
      compressClass(statement.a);
      return statement;
    case Kind.Return:
      if (statement.a) {
        statement.a = compressExpression(statement.a);

        if (statement.a.is(Kind.Undefined) & !asyncGenerator) {
          statement.a = 0;
        }
      }

      return statement;
    case Kind.Throw:
      statement.a = compressExpression(statement.a);
      return statement;
    case Kind.Block:
      statement.a = compressStatements(statement.a, Body.Other);
      return unblock(statement);
    case Kind.If:
      return compressIf(statement);
    case Kind.For:
      return compressFor(statement);
    case Kind.ForIn:
      return compressForIn(statement);
    case Kind.DoWhile:
      return compressDoWhile(statement);
    case Kind.Try:
      return compressTry(statement);
    case Kind.Switch:
      return compressSwitch(statement);
    case Kind.Label:
      return compressLabel(statement);
    case Kind.With:
      return compressWith(statement);
    case Kind.ExportDecl:
      if (statement.a.is(Kind.Var)) {
        compressVariables(statement.a);
      } else {
        discard compressStatement(statement.a);
      }

      return statement;
    case Kind.ExportDefault:
      if (statement.a.is(Kind.FnDecl) | statement.a.is(Kind.ClassDecl)) {
        discard compressStatement(statement.a);
      } else {
        statement.a = compressExpression(statement.a);
      }

      return statement;
  }

  return statement;
}

fn compressIf(statement: Node) -> Node {
  statement.a = compressExpression(statement.a);
  let truth = simplifyCondition(statement.a).truthiness();

  if (truth >= 0) {
    let dead: Node = select(statement.c, statement.b, truth);
    let live = select(statement.b, statement.c, truth);

    statement.a.drop();
    dead = kill(dead);

    if (live) {
      live = compressBody(live, Body.Other);
    }

    if (live) {
      live = unblock(live);
    }

    if (!dead) return live;

    dead.next = live;

    return dead;
  }

  statement.b = compressBody(statement.b, Body.Other);

  if (statement.c) {
    statement.c = compressBody(statement.c, Body.Other);
  }

  return simplifyIf(statement);
}

fn compressFor(statement: Node) -> Node {
  if (statement.a) {
    if (statement.a.is(Kind.Var)) {
      compressVariables(statement.a);
    } else {
      statement.a = sideEffects(compressExpression(statement.a));
    }
  }

  if (statement.b) {
    statement.b = simplifyCondition(compressExpression(statement.b));

    if (statement.b.truthiness() == 1) {
      statement.b.drop();
      statement.b = 0;
    }
  }

  if (statement.c) {
    statement.c = sideEffects(compressExpression(statement.c));
  }

  statement.d = compressBody(statement.d, Body.Loop);

  loop {
    let first = statement.d;
    let isBlock = 0;

    if (first && first.is(Kind.Block)) {
      isBlock = 1;
      first = first.a;
    }

    if (!first) break;
    if (!first.is(Kind.If)) break;
    if (first.c) break;
    if (!first.b.is(Kind.Break)) break;
    if (first.b.x) break;

    let temp = negateCondition(first.a);
    let rest = first.next;

    statement.b = statement.b ? logicalBinary(Tok.And, statement.b, temp) : temp;
    statement.d = isBlock ? asBody(rest) : 0;
  }

  if (!statement.d) {
    statement.d = createNode(Kind.Empty);
  }

  return statement;
}

fn compressForIn(statement: Node) -> Node {
  if (statement.a.is(Kind.Var)) {
    compressVariables(statement.a);
  } else {
    compressPattern(statement.a);
  }

  statement.b = compressExpression(statement.b);
  statement.d = compressBody(statement.d, Body.Loop);

  if (!statement.d) {
    statement.d = createNode(Kind.Empty);
  }

  return statement;
}

fn compressDoWhile(statement: Node) -> Node {
  statement.a = compressBody(statement.a, Body.Loop);

  if (!statement.a) {
    statement.a = createNode(Kind.Empty);
  }

  statement.b = simplifyCondition(compressExpression(statement.b));

  return statement;
}

fn compressTry(statement: Node) -> Node {
  statement.a.a = compressStatements(statement.a.a, Body.Other);

  if (statement.b) {
    compressPattern(statement.b);
  }

  if (statement.c) {
    statement.c.a = compressStatements(statement.c.a, Body.Other);

    if (statement.b && statement.b.is(Kind.Id)) {
      let symbol = statement.b.symbol();

      if (!symbol.refs & (symbol.declarations == 1) & !symbol.scope.eval) {
        statement.b.drop();
        statement.b = 0;
      }
    }
  }

  if (statement.d) {
    statement.d.a = compressStatements(statement.d.a, Body.Other);

    if (!statement.d.a & (statement.c != 0)) {
      statement.d = 0;
    }
  }

  if (!statement.a.a) {
    let out = newList();
    let list = statement.c ? kill(statement.c) : 0;

    statement.c = 0;

    if (list) {
      out.append(list);
    }

    if (statement.d) {
      let declaration = unblock(statement.d);

      if (declaration) {
        out.append(declaration);
      }
    }

    return out.head;
  }

  return statement;
}

fn compressSwitch(statement: Node) -> Node {
  statement.a = compressExpression(statement.a);

  for (let clause = statement.b; clause; clause = clause.next) {
    if (clause.a) {
      clause.a = compressExpression(clause.a);
    }

    clause.b = compressStatements(clause.b, Body.Other);

    if (!clause.next & (clause.b != 0)) {
      let tail = clause.b.tail();

      if (tail.is(Kind.Break) & !tail.x) {
        if (tail == clause.b) {
          clause.b = 0;
        } else {
          let previous = clause.b;

          while (previous.next != tail) {
            previous = previous.next;
          }

          previous.next = 0;
        }
      }
    }
  }

  if (!statement.b) return expressionStatement(statement.a);
  return statement;
}

fn compressLabel(statement: Node) -> Node {
  let list = compressStatement(statement.a);

  if (!statement.y) return list;

  statement.a = list ? list.next ? asBody(list) : list : createNode(Kind.Empty);

  return statement;
}

fn compressWith(statement: Node) -> Node {
  statement.a = compressExpression(statement.a);
  statement.b = compressBody(statement.b, Body.Other);

  if (!statement.b) {
    statement.b = createNode(Kind.Empty);
  }

  return statement;
}

fn compressStatements(list: Node, kind: i32) -> Node {
  for (let statement: Node = list; statement; statement = statement.next) {
    let variables: Node = select(statement.a, statement, statement.is(Kind.ExportDecl));

    if (variables.is(Kind.Var) & (variables.op != Decl.Var)) {
      for (let declaration = variables.a; declaration; declaration = declaration.next) {
        rememberLiteral(declaration);
      }
    }
  }

  let out = newList();

  while (list) {
    let next = list.next;

    list.next = 0;
    let result = compressStatement(list);

    store32(out.tail, result);

    loop {
      let tail = load32(out.tail);

      if (!tail) break;

      out.tail = tail + Node.next;
    }

    list = next;
  }

  return mergeStatements(out.head, kind);
}
