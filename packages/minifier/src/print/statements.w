fn printSemicolon() {
  if (pendingSemi) {
    printByte(';');
  }

  pendingSemi = 0;
}

fn printDeclarations(variables: Node) {
  if (variables.op == Decl.Var) {
    printCString("var");
  } else if (variables.op == Decl.Let) {
    printCString("let");
  } else {
    printCString("const");
  }

  for (let declaration = variables.a; declaration; declaration = declaration.next) {
    printExpression(declaration.a, Prec.Postfix);

    if (declaration.b) {
      printByte('=');
      printExpression(declaration.b, Prec.Comma);
    }

    if (declaration.next) {
      printByte(',');
    }
  }
}

fn printBody(statement: Node) -> void {
  if (statement.type == Kind.Empty) {
    printByte(';');
    pendingSemi = 0;
    return;
  }

  if (statement.type == Kind.Block) return printBlock(statement.a);

  if (hasBlockDeclarations(statement)) {
    statement.next = 0;
    return printBlock(statement);
  }

  printStatement(statement);
}

fn dangling(statement: Node) -> i32 {
  do {
    let kind = statement.type;

    if (kind == Kind.If) {
      if (!statement.c) return 1;

      statement = statement.c;
      continue;
    }

    if ((kind == Kind.For) | (kind == Kind.ForIn)) {
      statement = statement.d;
      continue;
    }

    if (kind == Kind.With) {
      statement = statement.b;
      continue;
    }

    if (kind == Kind.Label) {
      statement = statement.a;
      continue;
    }
  }

  return 0;
}

fn printFrom(node: Node) {
  printQuoted(node.x, node.y, 0);

  if (node.d) {
    printBytes(lit("with"));
    printObject(node.d);
  }

  pendingSemi = 1;
}

fn printName(key: Node) {
  if (key.has(Flag.Identifier)) {
    printWord(key.x, key.y);
  } else {
    printString(key, 0);
  }
}

fn printLabel(label: i32) {
  printWord(LBUF, labelName(label));
}

fn printStatement(statement: Node) -> void {
  printSemicolon();
  let kind = statement.type;

  switch (kind) {
    case Kind.Expr:
      return printExpressionStatement(statement);
    case Kind.Var:
      printDeclarations(statement);
      pendingSemi = 1;
      return;
    case Kind.FnDecl:
      printFunction(statement.a);
      pendingSemi = 0;
      return;
    case Kind.ClassDecl:
      printClass(statement.a);
      pendingSemi = 0;
      return;
    case Kind.Return:
      return printReturn(statement);
    case Kind.Throw:
      return printThrow(statement);
    case Kind.Break, Kind.Continue:
      return printJump(statement, kind);
    case Kind.Debugger:
      printCString("debugger");
      pendingSemi = 1;
      return;
    case Kind.Empty:
      return printByte(';');
    case Kind.Directive:
      printBytes(statement.x, statement.y);
      pendingSemi = 1;
      return;
    case Kind.Block:
      return printBlock(statement.a);
    case Kind.If:
      return printIf(statement);
    case Kind.For:
      return printFor(statement);
    case Kind.ForIn:
      return printForIn(statement);
    case Kind.DoWhile:
      return printDoWhile(statement);
    case Kind.Try:
      return printTry(statement);
    case Kind.Switch:
      return printSwitch(statement);
    case Kind.Label:
      printLabel(statement);
      printByte(':');
      return printBody(statement.a);
    case Kind.With:
      return printWith(statement);
    case Kind.Import:
      return printImport(statement);
    case Kind.ExportNamed:
      return printNamedExport(statement);
    case Kind.ExportAll:
      return printExportAll(statement);
    case Kind.ExportDecl:
      printCString("export");
      return printStatement(statement.a);
    case Kind.ExportDefault:
      return printDefaultExport(statement);
  }

  fail("internal: unknown statement", source);
}

fn printExpressionStatement(statement: Node) -> void {
  statementStart = output;
  printExpression(statement.a, Prec.Low);
  pendingSemi = 1;
}

fn printReturn(statement: Node) -> void {
  printCString("return");

  if (statement.a) {
    printExpression(statement.a, Prec.Low);
  }

  pendingSemi = 1;
}

fn printThrow(statement: Node) -> void {
  printCString("throw");
  printExpression(statement.a, Prec.Low);
  pendingSemi = 1;
}

fn printJump(statement: Node, kind: i32) -> void {
  if (kind == Kind.Break) {
    printCString("break");
  } else {
    printCString("continue");
  }

  if (statement.a) {
    printLabel(statement.a);
  }

  pendingSemi = 1;
}

fn printIf(statement: Node) -> void {
  printCString("if(");
  printExpression(statement.a, Prec.Low);
  printByte(')');

  if (statement.c ? dangling(statement.b) : 0) {
    printBlock(select(statement.b.a, statement.b, statement.b.type == Kind.Block));
  } else {
    printBody(statement.b);
  }

  if (statement.c) {
    printSemicolon();
    printCString("else");
    printBody(statement.c);
  }
}

fn printFor(statement: Node) -> void {
  printCString("for(");
  inFor = 1;

  if (statement.a) {
    if (statement.a.type == Kind.Var) {
      printDeclarations(statement.a);
    } else {
      statementStart = output;
      printExpression(statement.a, Prec.Low);
    }
  }

  inFor = 0;
  printByte(';');

  if (statement.b) {
    printExpression(statement.b, Prec.Low);
  }

  printByte(';');

  if (statement.c) {
    printExpression(statement.c, Prec.Low);
  }

  printByte(')');
  return printBody(statement.d);
}

fn printForIn(statement: Node) -> void {
  printCString("for");

  if (statement.op == 2) {
    printBytes(lit(" await"));
  }

  printByte('(');
  inFor = 1;

  if (statement.a.type == Kind.Var) {
    printDeclarations(statement.a);
  } else {
    statementStart = 0;
    let wrapAsync = 0;

    if (statement.a.type == Kind.Id) {
      let symbol = statement.a.symbol();

      if ((statement.op == 1) & (symbol.root().name == A_async.s)) {
        wrapAsync = 1;
      }

      if ((statement.a.x == A_async) & (symbol.fixed != 0)) {
        wrapAsync = 1;
      }
    }

    if (wrapAsync) {
      printByte('(');
      printIdentifier(statement.a);
      printByte(')');
    } else {
      printExpression(statement.a, Prec.Postfix);
    }
  }

  inFor = 0;

  if (statement.op) {
    printCString("of");
    printExpression(statement.b, Prec.Comma);
  } else {
    printCString("in");
    printExpression(statement.b, Prec.Low);
  }

  printByte(')');
  return printBody(statement.d);
}

fn printDoWhile(statement: Node) -> void {
  printCString("do");
  printBody(statement.a);
  printSemicolon();
  printCString("while");
  printByte('(');
  printExpression(statement.b, Prec.Low);
  printByte(')');
  pendingSemi = 1;
}

fn printTry(statement: Node) -> void {
  printCString("try");
  printBlock(statement.a.a);

  if (statement.c) {
    printBytes(lit("catch"));

    if (statement.b) {
      printByte('(');
      printExpression(statement.b, Prec.Postfix);
      printByte(')');
    }

    printBlock(statement.c.a);
  }

  if (statement.d) {
    printBytes(lit("finally"));
    printBlock(statement.d.a);
  }
}

fn printSwitch(statement: Node) -> void {
  printCString("switch(");
  printExpression(statement.a, Prec.Low);
  printBytes(lit("){"));

  for (let clause = statement.b; clause; clause = clause.next) {
    printSemicolon();

    if (clause.a) {
      printCString("case");
      printExpression(clause.a, Prec.Low);
    } else {
      printCString("default");
    }

    printByte(':');
    printStatements(clause.b);
  }

  printByte('}');
  pendingSemi = 0;
}

fn printWith(statement: Node) -> void {
  printCString("with(");
  printExpression(statement.a, Prec.Low);
  printByte(')');
  return printBody(statement.b);
}

fn printImport(statement: Node) -> void {
  let hasClause: i32;

  printCString("import");

  if (statement.a) {
    printIdentifier(statement.a);
    hasClause = 1;
  }

  if (statement.b) {
    if (hasClause) {
      printByte(',');
    }

    printBytes(lit("*as"));
    printIdentifier(statement.b);
    hasClause = 1;
  }

  if (statement.op == 2) {
    if (hasClause) {
      printByte(',');
    }

    printByte('{');

    for (let specifier = statement.c; specifier; specifier = specifier.next) {
      if (sameKey(specifier.a, specifier.b) & specifier.b.has(Flag.Identifier)) {
        printIdentifier(specifier.a);
      } else {
        printName(specifier.b);
        printCString("as");
        printIdentifier(specifier.a);
      }

      if (specifier.next) {
        printByte(',');
      }
    }

    printByte('}');
    hasClause = 1;
  }

  if (hasClause) {
    printCString("from");
  }

  return printFrom(statement);
}

fn printNamedExport(statement: Node) -> void {
  let usesLocalName: i32;

  printCString("export");
  printByte('{');

  for (let specifier = statement.a; specifier; specifier = specifier.next) {
    if (specifier.a) {
      printIdentifier(specifier.a);
      usesLocalName = sameKey(specifier.a, specifier.b);
    } else {
      printName(specifier.c);
      usesLocalName = (specifier.c.y == specifier.b.y) &
        equalBytes(specifier.c.x, specifier.b.x, specifier.b.y);
    }

    if (!usesLocalName) {
      printCString("as");
      printName(specifier.b);
    }

    if (specifier.next) {
      printByte(',');
    }
  }

  printByte('}');

  if (statement.op) {
    printBytes(lit("from"));
    printFrom(statement);
  }

  pendingSemi = 1;
}

fn printExportAll(statement: Node) -> void {
  printCString("export");
  printByte('*');

  if (statement.b) {
    printBytes(lit("as"));
    printName(statement.b);
  }

  printCString("from");
  return printFrom(statement);
}

fn printDefaultExport(statement: Node) -> void {
  printCString("export default");

  if ((statement.a.type == Kind.FnDecl) | (statement.a.type == Kind.ClassDecl)) {
    printStatement(statement.a);
  } else {
    printByte(' ');
    exportStart = output;
    printExpression(statement.a, Prec.Comma);
    pendingSemi = 1;
  }
}

fn printStatements(statement: Node) {
  for (; statement; statement = statement.next) {
    printStatement(statement);
  }
}
