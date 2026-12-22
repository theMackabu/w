fn printExpression(node: Node, level: i32) -> void {
  let kind = node.type;

  switch (kind) {
    case Kind.Id, Kind.Private:
      return printIdentifier(node);
    case Kind.Number:
      return printNumber(node);
    case Kind.BigInt:
      return printWord(node.x, node.y);
    case Kind.String:
      return printString(node, 1);
    case Kind.Regex:
      return printRegex(node);
    case Kind.This:
      return printCString("this");
    case Kind.Super:
      return printCString("super");
    case Kind.Null:
      return printCString("null");
    case Kind.Meta:
      return printMeta(node);
    case Kind.True, Kind.False:
      return printBoolean(level, kind);
    case Kind.Undefined:
      return printUndefined(level);
    case Kind.Infinity:
      return printInfinity(level);
    case Kind.Template:
      return printTemplate(node);
    case Kind.Array:
      return printArray(node);
    case Kind.Object:
      return printObjectExpression(node);
    case Kind.Function:
      return printFunctionExpression(node, level);
    case Kind.Class:
      return printClassExpression(node);
    case Kind.Unary:
      return printUnary(node, level);
    case Kind.Postfix:
      return printPostfix(node, level);
    case Kind.Binary:
      return printBinary(node, level);
    case Kind.Assign:
      return printAssignment(node, level);
    case Kind.Conditional:
      return printConditional(node, level);
    case Kind.Sequence:
      return printSequence(node, level);
    case Kind.Call:
      return printCall(node, level);
    case Kind.New:
      return printNew(node, level);
    case Kind.Dot:
      return printDot(node);
    case Kind.Index:
      return printIndex(node);
    case Kind.Spread:
      printBytes(lit("..."));
      return printExpression(node.a, Prec.Comma);
    case Kind.Yield:
      return printYield(node, level);
    case Kind.Await:
      return printAwait(node, level);
    case Kind.ImportCall:
      return printImportCall(node, level);
  }

  fail("internal: unknown expression", source);
}

fn printRegex(node: Node) -> void {
  if ((previousByte(1) == '/') | ((previousByte(1) == '<') & ((load8(node.x, 1) | 32) == 's'))) {
    printByte(' ');
  }

  printBytes(node.x, node.y);
  regexEnd = output;
}

fn printMeta(node: Node) -> void {
  if (node.op) {
    printCString("new.target");
  } else {
    printCString("import.meta");
  }
}

fn printBoolean(level: i32, kind: i32) -> void {
  if (level >= Prec.Prefix) {
    printByte('(');
  }

  printByte('!');
  printByte(select('0', '1', kind == Kind.True));

  if (level >= Prec.Prefix) {
    printByte(')');
  }
}

fn printUndefined(level: i32) -> void {
  if (level >= Prec.Prefix) {
    printBytes(lit("(void 0)"));
  } else {
    printCString("void 0");
  }
}

fn printInfinity(level: i32) -> void {
  if (level >= Prec.Multiply) {
    printBytes(lit("(1/0)"));
  } else {
    printCString("1/0");
  }
}

fn printTemplate(node: Node) -> void {
  let position: Node;
  let i: i32;

  if (node.b) {
    if (isChained(node.b)) {
      printByte('(');
      printExpression(node.b, Prec.Low);
      printByte(')');
    } else {
      printExpression(node.b, Prec.Postfix);
    }
  }

  if (!node.b & !node.a.next) {
    position = node.a;

    for (i = 0; i <u position.y; i++) {
      let byte = byteAt(position.x + i);

      if ((byte == '\\') | (byte == '\r')) break;
    }

    if (i == position.y) return printString(position, 1);
  }

  let savedInFor = inFor;

  inFor = 0;
  printByte('`');

  for (position = node.a; position; position = position.next) {
    if (position.type == Kind.Quasi) {
      printBytes(position.x, position.y);
    } else {
      printBytes(lit("${"));
      printExpression(position, Prec.Low);
      printByte('}');
    }
  }

  printByte('`');
  inFor = savedInFor;
}

fn printArray(node: Node) -> void {
  let savedInFor = inFor;

  inFor = 0;
  printByte('[');

  for (let entry = node.a; entry; entry = entry.next) {
    if (entry.type == Kind.Hole) {
      printByte(',');
    } else {
      printExpression(entry, Prec.Comma);

      if (entry.next) {
        printByte(',');
      }
    }
  }

  printByte(']');
  inFor = savedInFor;
}

fn printObjectExpression(node: Node) -> void {
  if ((output == statementStart) | (output == arrowStart)) {
    printByte('(');
    printObject(node);
    printByte(')');
  } else {
    printObject(node);
  }
}

fn printFunctionExpression(node: Node, level: i32) -> void {
  if (node.has(Flag.Arrow)) {
    if (level >= Prec.Assign) return parenthesize(node, Prec.Low);
    return printFunctionBody(node);
  }

  if ((output == statementStart) | (output == exportStart)) {
    printByte('(');
    printFunction(node);
    printByte(')');
  } else {
    printFunction(node);
  }
}

fn printClassExpression(node: Node) -> void {
  if ((output == statementStart) | (output == exportStart)) {
    printByte('(');
    printClass(node);
    printByte(')');
  } else {
    printClass(node);
  }
}

fn printUnary(node: Node, level: i32) -> void {
  if (level >= Prec.Prefix) return parenthesize(node, Prec.Low);

  let text = load32(node.op << 2, Tok.text);
  let length = stringLength(text);
  let op = byteAt(text);

  if (charClass(op) & 1) {
    printWord(text, length);
  } else {
    if (((op == '+') | (op == '-')) & (previousByte(1) == op)) {
      printByte(' ');
    }

    if (
      (op == '-') & (previousByte(1) == '!') & ((previousByte(2) == '<') & (load8(text, 1) == '-'))
    ) {
      printByte(' ');
    }

    if ((op == '!') & (previousByte(1) == '<')) {
      printByte(' ');
    }

    printBytes(text, length);
  }

  return printExpression(node.a, Prec.Power);
}

fn printPostfix(node: Node, level: i32) -> void {
  if (level >= Prec.Postfix) return parenthesize(node, Prec.Low);

  printExpression(node.a, Prec.Postfix);
  return printBytes(load32(node.op << 2, Tok.text), 2);
}

fn printBinary(node: Node, level: i32) -> void {
  let op = node.op;
  let priority = precedence(op);

  if ((level >= priority) | ((op == Tok.In) & inFor)) return parenthesize(node, Prec.Low);

  let operator = load32(op << 2, Tok.text);
  let leftLevel = select(priority, priority - 1, op == Tok.Pow);
  let rightLevel = select(priority - 1, priority, op == Tok.Pow);

  if (op == Tok.Pow) {
    let leftKind = node.a.type;

    if (
      (leftKind == Kind.Unary) | (leftKind == Kind.Await) |
        ((leftKind == Kind.Undefined) | ((leftKind == Kind.True) | (leftKind == Kind.False)))
    ) {
      leftLevel = Prec.Prefix;
    }
  }

  if (op == Tok.Nullish) {
    if ((node.a.type == Kind.Binary) & ((node.a.op == Tok.Or) | (node.a.op == Tok.And))) {
      leftLevel = Prec.Prefix;
    }

    if ((node.b.type == Kind.Binary) & ((node.b.op == Tok.Or) | (node.b.op == Tok.And))) {
      rightLevel = Prec.Prefix;
    }
  }

  printExpression(node.a, leftLevel);

  if (charClass(byteAt(operator)) & 1) {
    printCString(operator);
  } else {
    if ((byteAt(operator) == '>') & ((previousByte(1) == '-') & (previousByte(2) == '-'))) {
      printByte(' ');
    }

    printBytes(operator, stringLength(operator));
  }

  return printExpression(node.b, rightLevel);
}

fn printAssignment(node: Node, level: i32) -> void {
  if (
    (level >= Prec.Assign) |
      ((node.a.type == Kind.Object) & ((output == statementStart) | (output == arrowStart)))
  ) {
    return parenthesize(node, Prec.Low);
  }

  printExpression(node.a, Prec.Postfix);
  let text = load32(node.op << 2, Tok.text);

  printBytes(text, stringLength(text));
  return printExpression(node.b, Prec.Yield);
}

fn printConditional(node: Node, level: i32) -> void {
  if (level >= Prec.Conditional) return parenthesize(node, Prec.Low);

  printExpression(node.a, Prec.Conditional);
  printByte('?');
  let savedInFor = inFor;

  inFor = 0;
  printExpression(node.b, Prec.Comma);
  inFor = savedInFor;
  printByte(':');
  return printExpression(node.c, Prec.Comma);
}

fn printSequence(node: Node, level: i32) -> void {
  if (level >= Prec.Comma) return parenthesize(node, Prec.Low);

  for (let entry = node.a; entry; entry = entry.next) {
    printExpression(entry, Prec.Comma);

    if (entry.next) {
      printByte(',');
    }
  }
}

fn printCall(node: Node, level: i32) -> void {
  if (level >= Prec.Call) return parenthesize(node, Prec.Low);

  printReceiver(node);

  if (node.has(Flag.Optional)) {
    printBytes(lit("?."));
  }

  return printArguments(node.b);
}

fn printNew(node: Node, level: i32) -> void {
  if (level >= Prec.Call) return parenthesize(node, Prec.Low);

  printCString("new");

  if (needsNewParens(node.a)) {
    parenthesize(node.a, Prec.Low);
  } else {
    printExpression(node.a, Prec.Postfix);
  }

  if ((node.b != 0) | (level >= Prec.Postfix)) {
    printArguments(node.b);
  }
}

fn printDot(node: Node) -> void {
  let atStart = output;

  printReceiver(node);

  if (node.has(Flag.Optional)) {
    printByte('?');
  } else if (node.a.type == Kind.Number) {
    let plain = 1;

    for (let position = atStart; position <u output; position++) {
      if (!isDigit(byteAt(position)) & (byteAt(position) != ' ')) {
        plain = 0;
      }
    }

    if (plain) {
      printByte('.');
    }
  }

  printByte('.');
  return printBytes(Atom(node.x).s, Atom(node.x).length);
}

fn printIndex(node: Node) -> void {
  printReceiver(node);

  if (node.has(Flag.Optional)) {
    printBytes(lit("?."));
  }

  if (node.b.type == Kind.Private) {
    if (!node.has(Flag.Optional)) {
      printByte('.');
    }

    return printIdentifier(node.b);
  }

  let savedInFor = inFor;

  inFor = 0;
  printByte('[');
  printExpression(node.b, Prec.Low);
  printByte(']');
  inFor = savedInFor;
}

fn printYield(node: Node, level: i32) -> void {
  if (level >= Prec.Assign) return parenthesize(node, Prec.Low);

  printCString("yield");

  if (node.op) {
    printByte('*');
  }

  if (node.a) {
    printExpression(node.a, Prec.Comma);
  }
}

fn printAwait(node: Node, level: i32) -> void {
  if (level >= Prec.Prefix) return parenthesize(node, Prec.Low);

  printCString("await");
  return printExpression(node.a, Prec.Power);
}

fn printImportCall(node: Node, level: i32) -> void {
  if (level >= Prec.Call) return parenthesize(node, Prec.Low);

  printCString("import");
  return printArguments(node.a);
}
