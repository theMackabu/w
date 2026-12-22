global output = 0;
global statementStart = 0;
global arrowStart = 0;
global exportStart = 0;
global regexEnd = 0;
global pendingSemi = 0;
global inFor = 0;

fn printByte(byte: i32) {
  store8(output, byte);
  output++;
}

fn printBytes(start: i32, length: i32) {
  memory.copy(output, start, length);
  output += length;
}

fn previousByte(distance: i32) = load8(output - distance);

fn spaceIfNeeded() {
  if ((charClass(previousByte(1)) & 3) | (regexEnd == output)) {
    printByte(' ');
  }
}

fn printWord(start: i32, length: i32) {
  spaceIfNeeded();
  printBytes(start, length);
}

fn printCString(start: i32) {
  printWord(start, stringLength(start));
}

fn printIdentifier(identifier: Node) {
  let symbol = identifier.symbol().root();

  if (symbol.kind == Decl.Global) {
    printWord(symbol.atom.s, symbol.atom.length);
  } else {
    printWord(symbol.name, symbol.length);
  }
}

fn printHex(value: i32) {
  printByte(load8("0123456789abcdef" + (value & 15)));
}

fn escapeString(pos: i32, length: i32, quote: i32) {
  let end = pos + length;

  while (pos <u end) {
    let byte = byteAt(pos);

    pos++;

    if (
      (byte >=u 0x20) & (byte <u 0xE2) &
        ((byte != '\\') & (byte != quote) & ((byte != '<') & (byte != '$')))
    ) {
      printByte(byte);
      continue;
    }

    block {
      if (byte == '\\') {
        printBytes(lit("\\\\"));
        break;
      }

      if (byte == '\n') {
        if (quote == '`') {
          printByte(byte);
        } else {
          printBytes(lit("\\n"));
        }
        break;
      }

      if (byte == '\r') {
        printBytes(lit("\\r"));
        break;
      }

      if (byte == '\t') {
        printByte(byte);
        break;
      }

      if (byte == 8) {
        printBytes(lit("\\b"));
        break;
      }

      if (byte == 11) {
        printBytes(lit("\\v"));
        break;
      }

      if (byte == 12) {
        printBytes(lit("\\f"));
        break;
      }

      if (!byte) {
        if ((pos <u end) & (isDigit(byteAt(pos)) != 0)) {
          printBytes(lit("\\x00"));
        } else {
          printBytes(lit("\\0"));
        }
        break;
      }

      if (byte == '<') {
        printByte(byte);

        if (
          end - pos >= 7 &&
            ((byteAt(pos) == '/') &
            (((load8(pos, 1) | 32) == 's') & ((load8(pos, 2) | 32) == 'c') &
            (((load8(pos, 3) | 32) == 'r') & ((load8(pos, 4) | 32) == 'i') &
            (((load8(pos, 5) | 32) == 'p') & ((load8(pos, 6) | 32) == 't')))))
        ) {
          printByte('\\');
        }
        break;
      }

      if (byte == '$') {
        if (quote == '`' && pos <u end && byteAt(pos) == '{') {
          printByte('\\');
        }

        printByte(byte);
        break;
      }

      if (byte == quote) {
        printByte('\\');
        printByte(byte);
        break;
      }

      if (byte <u 0x20) {
        printBytes(lit("\\x"));
        printHex(byte >>> 4);
        printHex(byte);
        break;
      }

      if (
        end - pos >= 2 &&
          (((byte == 0xE2) & (byteAt(pos) == 0x80) &
          ((load8(pos, 1) == 0xA8) | (load8(pos, 1) == 0xA9))) |
          ((byte == 0xED) & (byteAt(pos) >=u 0xA0)) |
          ((byte == 0xEF) & ((byteAt(pos) == 0xBB) & (load8(pos, 1) == 0xBF))))
      ) {
        let codePoint = (byte & 15) << 12 | (byteAt(pos) & 63) << 6 | (load8(pos, 1) & 63);

        pos += 2;
        printBytes(lit("\\u"));

        for (let shift = 12; shift >= 0; shift -= 4) {
          printHex(codePoint >>> shift);
        }
        break;
      }

      printByte(byte);
    }
  }
}

bytes QUOTED[256] { 34: 1, 92: 1, '<': 1 }

fn printQuoted(start: i32, length: i32, allowTemplate: i32) -> void {
  let pos = start;
  let end = pos + length;
  let doubleCost: i32;
  let singleCost: i32;
  let templateCost: i32;
  let byte: i32;

  loop {
    if (pos == end) {
      printByte('"');
      printBytes(start, length);
      return printByte('"');
    }

    byte = byteAt(pos);

    if ((byte - 0x20 >=u 0xC2) | load8(byte, QUOTED)) break;

    pos++;
  }

  for (pos = start; pos <u end; pos++) {
    byte = byteAt(pos);

    block {
      if (byte == '"') {
        doubleCost++;
        break;
      }

      if (byte == 39) {
        singleCost++;
        break;
      }

      if (byte == '`') {
        templateCost++;
        break;
      }

      if (byte == '\n') {
        doubleCost++;
        singleCost++;
        break;
      }

      if (((byte == '$') & (pos + 1 <u end)) && load8(pos, 1) == '{') {
        templateCost++;
      }
    }
  }

  let quote = '"';

  if (singleCost < doubleCost) {
    quote = 39;
    doubleCost = singleCost;
  }

  if (allowTemplate & (templateCost < doubleCost)) {
    quote = '`';
  }

  printByte(quote);
  escapeString(start, length, quote);
  printByte(quote);
}

fn printString(node: Node, allowTemplate: i32) {
  printQuoted(node.x, node.y, allowTemplate);
}

fn printNumber(node: Node) {
  if (byteAt(node.x) == '.') {
    if (charClass(previousByte(1)) & 3) {
      printByte(' ');
    }

    printBytes(node.x, node.y);
  } else {
    printWord(node.x, node.y);
  }
}

fn printKey(property: Node) {
  let key = property.a;
  let savedInFor = inFor;

  inFor = 0;

  if (property.has(Flag.Computed)) {
    printByte('[');
    printExpression(key, Prec.Comma);
    printByte(']');
  } else if (key.type == Kind.String) {
    if (
      key.has(Flag.Identifier) | isIdentifierName(key.x, key.y) | isCanonicalIndex(key.x, key.y)
    ) {
      printWord(key.x, key.y);
    } else {
      printString(key, 0);
    }
  } else if (key.type == Kind.Number) {
    printNumber(key);
  } else if (key.type == Kind.BigInt) {
    printWord(key.x, key.y);
  } else {
    printIdentifier(key);
  }

  inFor = savedInFor;
}

fn printArguments(arg: Node) {
  let savedInFor = inFor;

  inFor = 0;
  printByte('(');

  for (; arg; arg = arg.next) {
    printExpression(arg, Prec.Comma);

    if (arg.next) {
      printByte(',');
    }
  }

  printByte(')');
  inFor = savedInFor;
}

fn printBlock(statements: i32) {
  let savedInFor = inFor;

  inFor = 0;
  pendingSemi = 0;
  printByte('{');
  printStatements(statements);
  printByte('}');
  pendingSemi = 0;
  inFor = savedInFor;
}

fn printFunctionBody(func: Node) {
  let savedSemi: i32;

  if (func.has(Flag.Arrow)) {
    if (func.has(Flag.Async)) {
      printCString("async");
    }

    if (func.b ? !func.b.next & (func.b.type == Kind.Id) : 0) {
      printIdentifier(func.b);
    } else {
      printArguments(func.b);
    }

    printBytes(lit("=>"));
    let body = func.c;

    if (body ? !body.next & (body.type == Kind.Return) & (body.a != 0) : 0) {
      arrowStart = output;
      printExpression(body.a, Prec.Comma);
    } else {
      savedSemi = pendingSemi;
      printBlock(body);
      pendingSemi = savedSemi;
    }
  } else {
    savedSemi = pendingSemi;
    printArguments(func.b);
    printBlock(func.c);
    pendingSemi = savedSemi;
  }
}

fn printFunction(func: Node) {
  if (func.has(Flag.Async)) {
    printCString("async");
  }

  printCString("function");

  if (func.has(Flag.Generator)) {
    printByte('*');
  }

  if (func.a) {
    printIdentifier(func.a);
  }

  printFunctionBody(func);
}

fn printMethod(property: Node) {
  if (property.op == Member.Get) {
    printCString("get");
  } else if (property.op == Member.Set) {
    printCString("set");
  } else if (property.op == Member.Method) {
    if (property.b.has(Flag.Async)) {
      printCString("async");
    }

    if (property.b.has(Flag.Generator)) {
      printByte('*');
    }
  }

  printKey(property);
  printFunctionBody(property.b);
}

fn printClass(classNode: Node) {
  printCString("class");

  if (classNode.a) {
    printIdentifier(classNode.a);
  }

  if (classNode.b) {
    printCString("extends");
    printExpression(classNode.b, Prec.New);
  }

  let saved = pendingSemi;
  let savedInFor = inFor;

  inFor = 0;
  printByte('{');

  for (let member = classNode.c; member; member = member.next) {
    if (member.has(Flag.Static)) {
      printCString("static");
    }

    if (member.op == Member.StaticBlock) {
      printBlock(member.b.c);
    } else if (member.op == Member.Field) {
      printKey(member);

      if (member.b) {
        printByte('=');
        printExpression(member.b, Prec.Comma);
      }

      if (member.next) {
        printByte(';');
      }
    } else {
      printMethod(member);
    }
  }

  printByte('}');
  pendingSemi = saved;
  inFor = savedInFor;
}

fn sameKey(id: i32, key: Node) -> i32 {
  let symbol = Node(id).symbol().root();
  let name: i32;
  let length: i32;

  if (symbol.kind == Decl.Global) {
    name = symbol.atom.s;
    length = symbol.atom.length;
  } else {
    name = symbol.name;
    length = symbol.length;
  }

  return (length == key.y) & equalBytes(name, key.x, length);
}

fn printObject(node: Node) {
  let savedInFor = inFor;

  inFor = 0;
  printByte('{');

  for (let property = node.a; property; property = property.next) {
    block {
      if (property.type == Kind.Spread) {
        printExpression(property, Prec.Comma);
        break;
      }

      if (property.op != Member.Init) {
        printMethod(property);
        break;
      }

      let value = property.b;
      let key = property.a;
      let identifier = 0;

      if (value.type == Kind.Id) {
        identifier = value;
      } else if (((value.type == Kind.Assign) & property.has(Flag.Pattern)) && value.a.type == Kind.Id) {
        identifier = value.a;
      }

      let isProto = (key.type == Kind.String) & ((key.y == 9) & equalBytes(key.x, "__proto__", 9));

      if (
        ((identifier != 0) & !property.has(Flag.Computed) &
          ((key.type == Kind.String) & (!isProto | property.has(SHORT_PATTERN)))) &&
          sameKey(identifier, key)
      ) {
        printExpression(value, Prec.Comma);
        break;
      }

      if (isProto & (property.has(Flag.Short) & !property.has(Flag.Pattern))) {
        printBytes(lit("[\"__proto__\"]"));
      } else {
        printKey(property);
      }

      printByte(':');
      printExpression(value, Prec.Comma);
    }

    if (property.next) {
      printByte(',');
    }
  }

  printByte('}');
  inFor = savedInFor;
}

fn needsNewParens(node: Node) -> i32 {
  do {
    let kind = node.type;

    if ((kind == Kind.Call) | (kind == Kind.ImportCall)) return 1;

    if ((kind == Kind.Dot) | (kind == Kind.Index)) {
      if (node.has(CHAIN_FLAGS)) return 1;

      node = node.a;
      continue;
    }

    if (kind == Kind.Template) {
      if (node.b) return needsNewParens(node.b);
      return 0;
    }
  }

  return 0;
}

fn isChained(node: Node) {
  return ((node.type == Kind.Dot) | (node.type == Kind.Index) | (node.type == Kind.Call)) &
    node.has(CHAIN_FLAGS);
}

fn parenthesize(node: i32, level: i32) {
  printByte('(');
  let savedInFor = inFor;

  inFor = 0;
  printExpression(node, level);
  inFor = savedInFor;
  printByte(')');
}

fn printReceiver(node: Node) {
  if (isChained(node.a) & (!node.has(CHAIN_FLAGS) | node.a.has(Flag.Paren))) {
    parenthesize(node.a, Prec.Low);
  } else {
    printExpression(node.a, Prec.Postfix);
  }
}
