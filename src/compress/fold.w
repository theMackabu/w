fn sideEffects(node: Node) -> Node {
  let kind = node.type;
  let op = node.op;

  switch (kind) {
    case Kind.Number, Kind.BigInt, Kind.String, Kind.Regex,
         Kind.True, Kind.False, Kind.Null, Kind.Undefined,
         Kind.Infinity, Kind.Function, Kind.This, Kind.Meta:
      node.drop();
      return 0;
    case Kind.Id:
      if (node.symbol().kind == Decl.Global && !node.isGlobal(A_undefined)) return node;

      node.drop();
      return 0;
    case Kind.Unary:
      return unaryEffects(node, op);
    case Kind.Binary:
      return binaryEffects(node, op);
    case Kind.Conditional:
      return conditionalEffects(node);
    case Kind.Sequence:
      return sequenceEffects(node);
    case Kind.Array:
      return arrayEffects(node);
    case Kind.Object:
      return objectEffects(node);
    case Kind.Template:
      if (node.effectLevel()) {
        node.drop();
        return 0;
      }

      return node;
    case Kind.Call, Kind.New:
      return callEffects(node, kind);
  }

  return node;
}

fn unaryEffects(node: Node, op: i32) -> Node {
  if ((op == Tok.Not) | (op == Tok.Void)) return sideEffects(node.a);

  if (op == Tok.TypeOf) {
    if (node.a.is(Kind.Id)) {
      node.drop();
      return 0;
    }

    return sideEffects(node.a);
  }

  if (op == Tok.Negative && node.isPrimitive()) return 0;
  return node;
}

fn binaryEffects(node: Node, op: i32) -> Node {
  let left: Node;
  let right: Node;

  if ((op == Tok.And) | (op == Tok.Or) | (op == Tok.Nullish)) {
    right = sideEffects(node.b);

    if (!right) return sideEffects(node.a);

    if (op == Tok.Nullish) {
      node.b = right;
      return node;
    }

    left = simplifyCondition(node.a);

    if (op == Tok.And) return logicalAnd(left, right);
    if (left.isNot()) return logicalAnd(left.a, right);

    if (left.isBinary(Tok.Ne) & left.b.is(Kind.Null) & left.a.is(Kind.Id)) {
      left.op = Tok.Eq;

      if ((right.is(Kind.Assign) & (right.op == Tok.Assign)) && left.a.same(right.a)) {
        return logicalAnd(left, right);
      }

      left.op = Tok.Ne;
    }

    if ((left.isBinary(Tok.Eq) & left.b.is(Kind.Null)) && tryOptionalChain(left.a, right)) {
      return right;
    }

    return logicalBinary(Tok.Or, left, right);
  }

  if ((op == Tok.StrictEq) | (op == Tok.StrictNe) | node.effectLevel()) {
    left = sideEffects(node.a);
    right = sideEffects(node.b);
    return sequence(left, right);
  }

  return node;
}

fn conditionalEffects(node: Node) -> Node {
  let left = sideEffects(node.b);
  let right = sideEffects(node.c);

  if (!left & !right) return sideEffects(node.a);
  if (!right) return logicalAnd(node.a, left);
  if (!left) return logicalAnd(negateCondition(node.a), right);
  return conditional(node.a, left, right);
}

fn sequenceEffects(node: Node) -> Node {
  let result: i32;
  let item = node.a;

  while (item) {
    let next = item.next;

    item.next = 0;
    result = sequence(result, sideEffects(item));
    item = next;
  }

  return result;
}

fn arrayEffects(node: Node) -> Node {
  let item: Node;
  let result: i32;

  for (item = node.a; item; item = item.next) {
    if (item.is(Kind.Spread)) return node;
  }

  item = node.a;

  while (item) {
    let next = item.next;

    item.next = 0;

    if (!item.is(Kind.Hole)) {
      result = sequence(result, sideEffects(item));
    }

    item = next;
  }

  return result;
}

fn objectEffects(node: Node) -> Node {
  let property: Node;
  let result: i32;

  for (property = node.a; property; property = property.next) {
    if (property.is(Kind.Spread) | property.has(Flag.Computed)) return node;
  }

  for (property = node.a; property; property = property.next) {
    result = sequence(result, sideEffects(property.b));
  }

  return result;
}

fn callEffects(node: Node, kind: i32) -> Node {
  let item: Node;
  let result: i32;

  block {
    if (kind == Kind.Call) {
      item = node.a;

      if (item.is(Kind.Function) & !item.c & (!item.b & !item.has(ASYNC_GENERATOR))) {
        item.drop();
        break;
      }
    }

    if (!node.has(Flag.Pure)) return node;

    for (item = node.b; item; item = item.next) {
      if (item.is(Kind.Spread)) return node;
    }

    node.a.drop();
  }

  item = node.b;

  while (item) {
    let next = item.next;

    item.next = 0;

    if (item.is(Kind.Spread)) {
      result = sequence(result, unaryNode(Kind.Array, item));
    } else {
      result = sequence(result, sideEffects(item));
    }

    item = next;
  }

  return result;
}

fn concat(left: Node, right: Node) -> Node {
  let dest = alloc(left.y + right.y);

  memory.copy(dest, left.x, left.y);
  memory.copy(dest + left.y, right.x, right.y);
  left.x = dest;
  left.y += right.y;

  return left;
}

fn rememberLiteral(declaration: Node) {
  if (!declaration.a.is(Kind.Id) || !declaration.b || !declaration.b.isPrimitive()) return;

  let symbol = declaration.a.symbol();

  if ((symbol.kind != Decl.Const) & (symbol.kind != Decl.Let)) return;
  if (
    (symbol.writes | symbol.link | ((symbol.declarations != 1) | symbol.scope.eval)) || symbol.lit
  ) {
    return;
  }

  let value = declaration.b;
  let kind = value.type;
  let length = (kind == Kind.Number) | (kind == Kind.BigInt) ? value.y : kind == Kind.String ?
    value.y + 2 : (kind == Kind.Null) | (kind == Kind.Infinity) ? 4 : kind == Kind.Undefined ? 6 :
    kind == Kind.Unary ? value.a.y + 1 : 2;

  if (
    symbol.fixed ? length <=u symbol.atom.length : (length <=u 2) |
      (symbol.refs * (length - 2) <=u 4 + length)
  ) {
    symbol.lit = value;
  }
}

fn copyLiteral(value: Node) -> Node {
  let copy = createNode(value.type);

  copy.op = value.op;
  copy.x = value.x;
  copy.y = value.y;

  if (value.is(Kind.Unary)) {
    copy.a = copyLiteral(value.a);
  }

  return copy;
}

fn compressList(node: Node) -> Node {
  let list = newList();

  while (node) {
    let next = node.next;

    node.next = 0;
    let result = compressExpression(node);

    list.append(result);
    node = next;
  }

  return list.head;
}

fn compressKey(property: Node) {
  if (!property.has(Flag.Computed)) return;

  property.a = compressExpression(property.a);
  let key = property.a;

  if (key.is(Kind.String)) {
    if (
      !(key.isString("__proto__", 9) | key.isString("constructor", 11) | key.isString("prototype", 9))
    ) {
      property.flags &= ~Flag.Computed;
    }

    return;
  }

  if (key.is(Kind.Number)) {
    property.flags &= ~Flag.Computed;
  }
}

fn compressPattern(pattern: Node) -> void {
  let entry: Node;

  if (!pattern) return;

  let kind = pattern.type;

  switch (kind) {
    case Kind.Array:
      for (entry = pattern.a; entry; entry = entry.next) {
        compressPattern(entry);
      }

      return;
    case Kind.Object:
      for (entry = pattern.a; entry; entry = entry.next) {
        if (entry.is(Kind.Spread)) {
          compressPattern(entry.a);
        } else {
          compressKey(entry);
          compressPattern(entry.b);
        }
      }

      return;
    case Kind.Assign:
      compressPattern(pattern.a);
      pattern.b = compressExpression(pattern.b);
      return;
    case Kind.Spread:
      return compressPattern(pattern.a);
    case Kind.Dot:
      pattern.a = compressExpression(pattern.a);
      return;
  }

  if (kind == Kind.Index) {
    let result = compressExpression(pattern);

    if (result != pattern) {
      let next = pattern.next;

      memory.copy(pattern, result, sizeof(Node));
      pattern.next = next;
    }
  }
}

fn compressFunction(func: Node) {
  let savedAsyncGenerator = asyncGenerator;

  asyncGenerator = (func.flags & ASYNC_GENERATOR) == ASYNC_GENERATOR;

  for (let param = func.b; param; param = param.next) {
    compressPattern(param);
  }

  func.c = compressStatements(func.c, Body.Function);
  asyncGenerator = savedAsyncGenerator;
}

fn compressClass(classNode: Node) {
  if (classNode.b) {
    classNode.b = compressExpression(classNode.b);
  }

  for (let member = classNode.c; member; member = member.next) {
    compressKey(member);

    if (member.b) {
      member.b = compressExpression(member.b);
    }
  }
}

fn numberLength(node: Node) = node.is(Kind.Number) ? node.y : node.a.y + 1;

fn foldBinary(node: Node) -> Node {
  let leftValue: i64;
  let kind: i32;
  let value: i64;
  let op = node.op;
  let left = node.a;
  let right = node.b;

  if ((op == Tok.And) | (op == Tok.Or)) {
    kind = left.truthiness();

    if (kind >= 0) {
      if (kind == (op == Tok.And)) {
        left.drop();
        return right;
      }

      right.drop();
      return left;
    }

    return logicalBinary(op, left, right);
  }

  if (op == Tok.Nullish) {
    if (left.is(Kind.Null) | left.is(Kind.Undefined)) return right;

    kind = left.staticType();

    if ((kind != 0) & ((kind != Type.Null) & (kind != Type.Undefined))) {
      right.drop();
      return left;
    }

    return logicalBinary(op, left, right);
  }

  if ((op >=u Tok.Eq) & (op <=u Tok.StrictNe)) {
    if (left.isPrimitive() & !right.isPrimitive()) {
      node.a = right;
      node.b = left;
      left = node.a;
      right = node.b;
    }

    let leftType = left.staticType();
    let rightType = right.staticType();
    let equal = (op == Tok.Eq) | (op == Tok.StrictEq);

    if (left.isPrimitive() & right.isPrimitive()) {
      let result = -1;

      if ((leftType == rightType) & (leftType != Type.BigInt)) {
        if (leftType == Type.Number) {
          if (integerValue(left)) {
            leftValue = integer;

            if (integerValue(right)) {
              result = leftValue == integer;
            }
          }
        } else {
          result = (left.type == right.type) & ((left.type != Kind.String) | left.same(right));
        }
      } else if ((leftType != rightType) & (op >=u Tok.StrictEq)) {
        result = 0;
      }

      if (result >= 0) return createNode(select(Kind.True, Kind.False, result == equal));
    }

    if ((leftType != 0) & (leftType == rightType) & (op >=u Tok.StrictEq)) {
      op = select(Tok.Eq, Tok.Ne, op == Tok.StrictEq);
      node.op = op;
    }

    if (right.is(Kind.Undefined) & (op <=u Tok.Ne)) {
      node.b = createNode(Kind.Null);
    }

    if (left.is(Kind.Unary) & (left.op == Tok.TypeOf) & right.isString("undefined", 9)) {
      node.op = select(Tok.Gt, Tok.Lt, equal);
      node.b = textNode(Kind.String, "u", 1);
    }

    return node;
  }

  if (op == Tok.Add) {
    if (left.is(Kind.String) & right.is(Kind.String)) return concat(left, right);

    if ((right.is(Kind.String) & left.isBinary(Tok.Add)) && left.b.is(Kind.String)) {
      discard concat(left.b, right);
      return left;
    }

    if (
      (left.is(Kind.String) & right.is(Kind.Number)) && integerValue(right) && right.y <u 5 &&
        isCanonicalIndex(right.x, right.y)
    ) {
      return concat(left, right);
    }
  }

  if (
    (op == Tok.Add) | (op == Tok.Sub) | ((op == Tok.Mul) | (op == Tok.BitOr)) |
      ((op == Tok.BitAnd) | (op == Tok.Xor) |
      ((op == Tok.Shl) | ((op == Tok.Shr) | (op == Tok.UShr))))
  ) {
    if (!integerValue(left)) return node;

    leftValue = integer;

    if (!integerValue(right)) return node;

    let rightValue = integer;

    if (!leftValue & !rightValue & (op == Tok.Mul)) return node;

    block {
      if (op == Tok.Add) {
        value = leftValue + rightValue;
        break;
      }

      if (op == Tok.Sub) {
        value = leftValue - rightValue;
        break;
      }

      if (op == Tok.Mul) {
        if (
          (leftValue > 94906265n) | (leftValue < -94906265n) |
            ((rightValue > 94906265n) | (rightValue < -94906265n))
        ) {
          return node;
        }

        value = leftValue * rightValue;

        if (!value & ((leftValue < 0n) | (rightValue < 0n))) return node;
        break;
      }

      if (op == Tok.BitOr) {
        value = extend(wrap(leftValue) | wrap(rightValue));
        break;
      }

      if (op == Tok.BitAnd) {
        value = extend(wrap(leftValue) & wrap(rightValue));
        break;
      }

      if (op == Tok.Xor) {
        value = extend(wrap(leftValue) ^ wrap(rightValue));
        break;
      }

      if (op == Tok.Shl) {
        value = extend(wrap(leftValue) << wrap(rightValue));
        break;
      }

      if (op == Tok.Shr) {
        value = extend(wrap(leftValue) >> wrap(rightValue));
        break;
      }

      value = extendU(wrap(leftValue) >>> wrap(rightValue));
    }

    if ((value > 9007199254740991n) | (value < -9007199254740991n)) return node;

    let literal = integerNode(value);
    let leftLength = numberLength(left) + numberLength(right) + stringLength(load32(op << 2,
      Tok.text));

    if (numberLength(literal) <=u leftLength) return literal;
  }

  return node;
}

fn unnamed(node: Node) {
  if (node.a) {
    let symbol = node.a.symbol();

    if (!symbol.refs & !symbol.scope.eval) {
      node.a.drop();
      node.a = 0;
    }
  }
}
