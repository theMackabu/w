enum Sub { Next, Stop, Done }

global inlineSymbol: Symbol;
global initializer: Node;
global initializerLevel = 0;

fn effect() = select(Sub.Next, Sub.Stop, initializerLevel == 2);

fn hasThis(node: Node) = node.is(Kind.Dot) | node.is(Kind.Index);

fn orEffect(result: i32) = select(result, effect(), result);

fn substituteList(slot: i32) -> i32 {
  let result: i32;

  loop {
    let node = load32(slot);

    if (!node) break;

    if (Node(node).is(Kind.Spread)) {
      result = substitute(node + Node.a);

      if (result == Sub.Next) {
        result = effect();
      }
    } else {
      result = substitute(slot);
    }

    if (result) return result;

    slot = load32(slot) + Node.next;
  }

  return Sub.Next;
}

fn substitute(slot: i32) -> i32 {
  let node: Node = load32(slot);
  let kind = node.type;

  if (kind == Kind.Id) {
    let symbol: Symbol = node.symbol();

    if (symbol == inlineSymbol) {
      initializer.next = node.next;
      store32(slot, initializer);
      return Sub.Done;
    }

    if (symbol.kind == Decl.Global) return effect();
    if (initializerLevel >= 1) return Sub.Next;
    if (
      !(symbol.writes | symbol.link |
        ((symbol.declarations != 1) | (symbol.kind == Decl.Var) | symbol.fixed))
    ) {
      return Sub.Next;
    }

    return Sub.Stop;
  }

  switch (kind) {
    case Kind.Number, Kind.BigInt, Kind.String, Kind.Regex,
         Kind.True, Kind.False, Kind.Null, Kind.Undefined,
         Kind.Infinity, Kind.Function, Kind.This, Kind.Meta,
         Kind.Hole, Kind.Super, Kind.Quasi:
      return Sub.Next;
    case Kind.Dot:
      return orEffect(substitute(node + Node.a));
    case Kind.Index:
      return substituteIndex(node);
    case Kind.Call:
      return substituteCall(node);
    case Kind.New:
      return substituteNew(node);
    case Kind.Unary:
      return substituteUnary(node);
    case Kind.Binary:
      return substituteBinary(node);
    case Kind.Conditional:
      return substituteConditional(node);
    case Kind.Sequence:
      node.d = 0;
      return substituteList(node + Node.a);
    case Kind.Array:
      return substituteList(node + Node.a);
    case Kind.Object:
      return substituteObject(node);
    case Kind.Template:
      return substituteTemplate(node);
    case Kind.Assign:
      return substituteAssignment(node);
    case Kind.Await, Kind.Yield:
      return substituteAwait(node);
    case Kind.ImportCall:
      return orEffect(substituteList(node + Node.a));
  }

  return Sub.Stop;
}

fn substituteIndex(node: Node) -> i32 {
  let result = substitute(node + Node.a);

  if (result) return result;
  if (node.b.is(Kind.Private)) return effect();
  if (node.has(Flag.Optional) & (initializerLevel < 1)) return Sub.Stop;
  return orEffect(substitute(node + Node.b));
}

fn substituteCall(node: Node) -> i32 {
  if (
    node.a.is(Kind.Id) && node.a.symbol() == inlineSymbol &&
      (hasThis(initializer) | initializer.isGlobal(A_eval))
  ) {
    return Sub.Stop;
  }

  let result = substitute(node + Node.a);

  if (result) return result;
  if (node.has(CHAIN_FLAGS) & (initializerLevel < 1)) return Sub.Stop;
  return orEffect(substituteList(node + Node.b));
}

fn substituteNew(node: Node) -> i32 {
  let result = substitute(node + Node.a);

  if (result) return result;
  return orEffect(substituteList(node + Node.b));
}

fn substituteUnary(node: Node) -> i32 {
  let op = node.op;

  if ((op == Tok.Delete) | (op == Tok.Inc) | (op == Tok.Dec)) return Sub.Stop;
  if (
    ((op == Tok.TypeOf) & node.a.is(Kind.Id) & initializer.is(Kind.Id)) &&
      initializer.symbol().kind == Decl.Global
  ) {
    return Sub.Stop;
  }

  let result = substitute(node + Node.a);

  if (result) return result;
  if ((op == Tok.Not) | (op == Tok.Void) | (op == Tok.TypeOf)) return Sub.Next;
  return effect();
}

fn substituteBinary(node: Node) -> i32 {
  if (node.a.is(Kind.Private)) return Sub.Stop;

  let result = substitute(node + Node.a);

  if (result) return result;

  if (node.op <=u Tok.And) {
    if (initializerLevel < 1) return Sub.Stop;
    return substitute(node + Node.b);
  }

  result = substitute(node + Node.b);

  if (result) return result;
  if ((node.op == Tok.StrictEq) | (node.op == Tok.StrictNe)) return Sub.Next;
  return effect();
}

fn substituteConditional(node: Node) -> i32 {
  let result = substitute(node + Node.a);

  if (result) return result;
  if (initializerLevel < 1) return Sub.Stop;

  result = substitute(node + Node.b);

  if (result) return result;
  return substitute(node + Node.c);
}

fn substituteObject(node: Node) -> i32 {
  let result: i32;

  for (let entry = node.a; entry; entry = entry.next) {
    block {
      if (entry.is(Kind.Spread)) {
        result = substitute(entry + Node.a);

        if (result) return result;
        if (initializerLevel < 2) return Sub.Stop;
        break;
      }

      if (entry.has(Flag.Computed)) {
        if (entry.op != Member.Init) return Sub.Stop;

        result = substitute(entry + Node.a);

        if (result) return result;
        if (initializerLevel < 2) return Sub.Stop;
      }

      result = substitute(entry + Node.b);

      if (result) return result;
    }
  }

  return Sub.Next;
}

fn substituteTemplate(node: Node) -> i32 {
  let result: i32;

  if (node.b) {
    if (node.b.is(Kind.Id) && node.b.symbol() == inlineSymbol && hasThis(initializer)) {
      return Sub.Stop;
    }

    result = substitute(node + Node.b);

    if (result) return result;
  }

  for (let next = node + Node.a; load32(next); next = load32(next) + Node.next) {
    if (!Node(load32(next)).is(Kind.Quasi)) {
      result = substitute(next);

      if (result) return result;
      if (initializerLevel < 2) return Sub.Stop;
    }
  }

  return Sub.Next;
}

fn substituteAssignment(node: Node) -> i32 {
  let result: i32;
  let entry = node.a;
  let op = node.op;

  block {
    if (entry.is(Kind.Id)) {
      if ((op != Tok.Assign) & (initializerLevel < 1)) return Sub.Stop;
      if ((entry.symbol().kind == Decl.Global) & (initializerLevel < 1)) return Sub.Stop;
      break;
    }

    if (entry.is(Kind.Dot)) {
      result = substitute(entry + Node.a);

      if (result) return result;
      if ((op != Tok.Assign) & (initializerLevel < 2)) return Sub.Stop;
      break;
    }

    if (entry.is(Kind.Index) & !entry.b.is(Kind.Private)) {
      result = substitute(entry + Node.a);

      if (result) return result;

      result = substitute(entry + Node.b);

      if (result) return result;
      if ((op != Tok.Assign) & (initializerLevel < 2)) return Sub.Stop;
      break;
    }

    return Sub.Stop;
  }

  if ((op >=u Tok.NullishAssign) & (op <=u Tok.AndAssign) & (initializerLevel < 1)) {
    return Sub.Stop;
  }

  result = substitute(node + Node.b);

  if (result) return result;
  return effect();
}

fn substituteAwait(node: Node) -> i32 {
  if (node.a) {
    let result = substitute(node + Node.a);

    if (result) return result;
  }

  return effect();
}

fn declarationTail(variables: Node) -> Node {
  let previous: i32;

  if (variables.d) return variables.d;

  let declaration = variables.a;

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
  let tail = declarationTail(variables);

  variables.d = declarationTail(other);
  tail.next = other.a;
  other.a.d = tail;
}

fn inlineVariables(statement: Node, base: i32) {
  while (stackTop >u base) {
    let variables: Node = stackNode(stackTop - 1);

    if (!variables.is(Kind.Var)) break;

    let declaration = declarationTail(variables);

    if (!declaration.a.is(Kind.Id)) break;
    if (!declaration.b) break;

    let symbol = declaration.a.symbol();

    if ((symbol.refs != 1) | symbol.writes |
      ((symbol.declarations != 1) | symbol.link | (symbol.fixed | symbol.scope.eval))) break;

    let slot = 0;
    let result = Sub.Next;

    inlineSymbol = symbol;
    initializer = declaration.b;
    initializerLevel = initializer.effectLevel();
    let kind = statement.type;

    if (
      ((kind == Kind.Expr) | (kind == Kind.Return) |
        ((kind == Kind.Throw) | (kind == Kind.If) | (kind == Kind.Switch))) && statement.a
    ) {
      slot = statement + Node.a;
    }

    if (kind == Kind.ForIn && statement.a.is(Kind.Var)) {
      slot = statement + Node.b;
    }

    if (kind == Kind.Var) {
      for (let entry = statement.a; entry; entry = entry.next) {
        if (result) break;

        if (entry.b) {
          result = substitute(entry + Node.b);
        }

        if (!result && !entry.a.is(Kind.Id)) {
          result = Sub.Stop;
        }
      }
    }

    if (slot) {
      result = substitute(slot);
    }

    if (result != Sub.Done) break;

    symbol.refs--;
    symbol.uses -= 2;
    let previous = declaration.d;

    if (previous) {
      previous.next = 0;
      variables.d = previous;
    } else {
      stackTop--;
    }
  }
}

fn relink(base: i32) -> Node {
  let head: i32;
  let previous: Node;

  for (let i = base; i <u stackTop; i++) {
    let node = stackNode(i);

    if (previous) {
      previous.next = node;
    } else {
      head = node;
    }

    previous = node;
  }

  if (previous) {
    previous.next = 0;
  }

  stackTop = base;

  return head;
}
