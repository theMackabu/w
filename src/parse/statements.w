fn parseVariables(kind: i32) -> Node {
  let variables = createNode(Kind.Var);

  variables.op = kind;
  let declarations = newList();

  do {
    let declaration = createNode(Kind.Decl);

    declaration.a = parseBinding();
    declarePattern(declaration.a, kind);

    if (consume(Tok.Assign)) {
      declaration.b = parseAssignment();
    }

    declarations.append(declaration);

    if (consume(Tok.Comma)) continue;
  }

  variables.a = declarations.head;

  return variables;
}

fn isLetDeclaration() -> i32 {
  if (!isIdentifier(A_let)) return 0;

  let saved = saveToken();

  nextToken();
  let result = isToken(Tok.Id) | (isToken(Tok.LBracket) | isToken(Tok.LBrace));

  restoreToken(saved);
  return result;
}

fn parseBlock() -> Node {
  let blockInfo = createNode(Kind.Block);

  expect(Tok.LBrace);
  blockInfo.x = pushBlock();
  let statements = newList();

  loop {
    if (isToken(Tok.RBrace)) break;

    if (isToken(Tok.Eof)) {
      unexpected();
    }

    statements.append(parseStatement());
  }

  popBlock();
  nextToken();
  blockInfo.a = statements.head;

  return blockInfo;
}

fn parseFunctionDeclaration(flags: i32) -> Node {
  let func = parseFunction(flags, 0);

  declare(func.a.x, Decl.Function);

  if ((currentBlock != fnContext.top) & (!fnContext.strict & !func.has(ASYNC_GENERATOR))) {
    addDeclaration(currentBlock + Block.annexB, func.a.x, Decl.Var);
  }

  return unaryNode(Kind.FnDecl, func);
}

fn parseBody() -> Node {
  if (isIdentifier(A_let)) {
    let saved = saveToken();

    nextToken();
    let name = lineBreak & (isToken(Tok.LBrace) | isToken(Tok.Id));

    restoreToken(saved);

    if (name) {
      let node = unaryNode(Kind.Expr, parseExpression());

      semicolon();
      return node;
    }
  }

  if (!isToken(Tok.Function)) return parseStatement();

  let blockInfo = createNode(Kind.Block);

  blockInfo.x = pushBlock();
  blockInfo.a = parseStatement();
  popBlock();
  return blockInfo;
}

fn moduleString() -> Node {
  if (!isToken(Tok.String)) {
    unexpected();
  }

  let literal = textNode(Kind.String, literalStart, literalLength);

  nextToken();
  return literal;
}

fn parseAttributes() -> Node {
  if (isToken(Tok.With) | (isToken(Tok.Id) & (!lineBreak & (tokenAtom == A_assert)))) {
    nextToken();

    if (!isToken(Tok.LBrace)) {
      unexpected();
    }

    return parsePrimary();
  }

  return 0;
}

fn moduleName() -> Node {
  let key = parseKey();

  if (key.type != Kind.String) {
    unexpected();
  }

  return key;
}

fn identifierNode(key: Node) -> Node {
  let identifier = createNode(Kind.Id);

  identifier.x = internBytes(key.x, key.y);
  return identifier;
}

fn setSource(node: Node, literal: Node) {
  node.x = literal.x;
  node.y = literal.y;
}

fn parseImport() -> Node {
  let statement = createNode(Kind.Import);
  isModule = 1;

  let specifiers = newList();

  if (isToken(Tok.String)) {
    statement.op = 1;
  } else {
    block {
      if (isToken(Tok.Id)) {
        statement.a = parseIdentifier();
        declarePattern(statement.a, Decl.Import);

        if (!isToken(Tok.Comma)) break;

        nextToken();
      }

      if (consume(Tok.Mul)) {
        if (!isIdentifier(A_as)) {
          unexpected();
        }

        nextToken();
        statement.b = parseIdentifier();
        declarePattern(statement.b, Decl.Import);
      } else {
        parseNamedImports(statement, specifiers);
      }
    }

    if (!isIdentifier(A_from)) {
      unexpected();
    }

    nextToken();
  }

  statement.c = specifiers.head;
  setSource(statement, moduleString());
  statement.d = parseAttributes();
  semicolon();
  return statement;
}

fn parseNamedImports(statement: Node, specifiers: List) -> void {
  expect(Tok.LBrace);
  statement.op = 2;

  loop {
    if (isToken(Tok.RBrace)) break;

    let specifier = createNode(Kind.Spec);
    let key = moduleName();

    specifier.b = key;

    if (isIdentifier(A_as)) {
      nextToken();
      specifier.a = parseIdentifier();
    } else {
      specifier.a = identifierNode(key);
    }

    declarePattern(specifier.a, Decl.Import);
    specifiers.append(specifier);

    if (!isToken(Tok.RBrace)) {
      expect(Tok.Comma);
    }
  }

  nextToken();
}

fn parseExport() -> Node {
  let statement: Node;
  let asyncFlag: i32;
  let specifier: Node;

  isModule = 1;
  nextToken();

  if (consume(Tok.Default)) {
    statement = createNode(Kind.ExportDefault);

    if (isIdentifier(A_async)) {
      let saved = saveToken();

      nextToken();

      if (isToken(Tok.Function) & !lineBreak) {
        asyncFlag = Flag.Async;
      } else {
        restoreToken(saved);
      }
    }

    if (isToken(Tok.Function)) {
      nextToken();
      let func = parseFunction(asyncFlag, 0);

      if (func.a) {
        declare(func.a.x, Decl.Function);
      }

      statement.a = unaryNode(Kind.FnDecl, func);

      return statement;
    }

    if (isToken(Tok.Class)) {
      let classNode = parseClass();

      if (classNode.a) {
        declare(classNode.a.x, Decl.Class);
      }

      statement.a = unaryNode(Kind.ClassDecl, classNode);

      return statement;
    }

    statement.a = parseAssignment();
    semicolon();
    return statement;
  }

  if (consume(Tok.Mul)) {
    statement = createNode(Kind.ExportAll);

    if (isIdentifier(A_as)) {
      nextToken();
      statement.b = moduleName();
    }

    if (!isIdentifier(A_from)) {
      unexpected();
    }

    nextToken();
    setSource(statement, moduleString());
    statement.d = parseAttributes();
    semicolon();
    return statement;
  }

  if (consume(Tok.LBrace)) {
    statement = createNode(Kind.ExportNamed);
    let specifiers = newList();

    loop {
      if (isToken(Tok.RBrace)) break;

      specifier = createNode(Kind.Spec);
      let key = moduleName();

      specifier.b = key;
      specifier.c = key;

      if (isIdentifier(A_as)) {
        nextToken();
        specifier.b = moduleName();
      }

      specifiers.append(specifier);

      if (!isToken(Tok.RBrace)) {
        expect(Tok.Comma);
      }
    }

    nextToken();
    statement.a = specifiers.head;

    if (isIdentifier(A_from)) {
      nextToken();
      setSource(statement, moduleString());
      statement.op = 1;
      statement.d = parseAttributes();
    } else {
      for (specifier = specifiers.head; specifier; specifier = specifier.next) {
        specifier.a = identifierNode(specifier.c);
      }
    }

    semicolon();
    return statement;
  }

  return unaryNode(Kind.ExportDecl, parseStatement());
}

fn parseStatement() -> Node {
  let statement: Node;
  let saved: i32;
  let token = tokenType;

  block {
    switch (token) {
      case Tok.LBrace:
        return parseBlock();
      case Tok.Semi:
        nextToken();
        return createNode(Kind.Empty);
      case Tok.Var:
        return parseVarStatement();
      case Tok.Const:
        return parseConstStatement();
      case Tok.Function:
        nextToken();
        return parseFunctionDeclaration(0);
      case Tok.Class:
        return parseClassStatement();
      case Tok.If:
        return parseIf();
      case Tok.Return:
        return parseReturn();
      case Tok.Throw:
        return parseThrow();
      case Tok.While:
        return parseWhile();
      case Tok.Do:
        return parseDoWhile();
      case Tok.For:
        return parseFor();
      case Tok.Break, Tok.Continue:
        return parseJump(token);
      case Tok.Try:
        return parseTry();
      case Tok.Switch:
        return parseSwitch();
      case Tok.With:
        return parseWith();
      case Tok.Debugger:
        nextToken();
        semicolon();
        return createNode(Kind.Debugger);
    }

    if (token == Tok.Import) {
      saved = saveToken();
      nextToken();

      if (!(isToken(Tok.LParen) | isToken(Tok.Dot))) return parseImport();

      restoreToken(saved);
      break;
    }

    if (token == Tok.Export) return parseExport();

    if (token == Tok.Id) {
      if (isLetDeclaration()) {
        nextToken();
        statement = parseVariables(Decl.Let);
        semicolon();
        return statement;
      }

      if (isIdentifier(A_async)) {
        saved = saveToken();
        nextToken();

        if (isToken(Tok.Function) & !lineBreak) {
          nextToken();
          return parseFunctionDeclaration(Flag.Async);
        }

        restoreToken(saved);
      }

      saved = saveToken();
      let name = tokenAtom;

      nextToken();

      if (isToken(Tok.Colon)) {
        nextToken();
        statement = createNode(Kind.Label);
        statement.x = name;
        statement.a = parseBody();

        return statement;
      }

      restoreToken(saved);
    }
  }

  statement = unaryNode(Kind.Expr, parseExpression());
  semicolon();
  return statement;
}

fn parseVarStatement() -> Node {
  nextToken();
  let statement = parseVariables(Decl.Var);

  semicolon();
  return statement;
}

fn parseConstStatement() -> Node {
  nextToken();
  let statement = parseVariables(Decl.Const);

  semicolon();
  return statement;
}

fn parseClassStatement() -> Node {
  let statement = parseClass();

  if (!statement.a) {
    unexpected();
  }

  declare(statement.a.x, Decl.Class);
  return unaryNode(Kind.ClassDecl, statement);
}

fn parseIf() -> Node {
  nextToken();
  let statement = createNode(Kind.If);

  expect(Tok.LParen);
  statement.a = parseExpression();
  expect(Tok.RParen);
  statement.b = parseBody();

  if (consume(Tok.Else)) {
    statement.c = parseBody();
  }

  return statement;
}

fn parseReturn() -> Node {
  nextToken();
  let statement = createNode(Kind.Return);

  if (!(isToken(Tok.Semi) | isToken(Tok.RBrace) | (isToken(Tok.Eof) | lineBreak))) {
    statement.a = parseExpression();
  }

  semicolon();
  return statement;
}

fn parseThrow() -> Node {
  nextToken();

  if (lineBreak) {
    unexpected();
  }

  let statement = unaryNode(Kind.Throw, parseExpression());

  semicolon();
  return statement;
}

fn parseWhile() -> Node {
  nextToken();
  let statement = createNode(Kind.For);

  expect(Tok.LParen);
  statement.x = pushBlock();
  statement.b = parseExpression();
  expect(Tok.RParen);
  statement.d = parseBody();
  popBlock();
  return statement;
}

fn parseDoWhile() -> Node {
  nextToken();
  let statement = createNode(Kind.DoWhile);

  statement.a = parseBody();
  expect(Tok.While);
  expect(Tok.LParen);
  statement.b = parseExpression();
  expect(Tok.RParen);
  discard consume(Tok.Semi);
  return statement;
}

fn parseFor() -> Node {
  let statement: Node;
  let isAwait: i32;
  let init: Node;

  nextToken();

  if (isIdentifier(A_await)) {
    nextToken();
    isAwait = 1;
  }

  expect(Tok.LParen);
  let loopBlock = pushBlock();

  noIn = 1;

  if (!isToken(Tok.Semi)) {
    if (isToken(Tok.Var)) {
      nextToken();
      init = parseVariables(Decl.Var);
    } else if (isToken(Tok.Const)) {
      nextToken();
      init = parseVariables(Decl.Const);
    } else if (isLetDeclaration()) {
      nextToken();
      init = parseVariables(Decl.Let);
    } else {
      init = parseExpression();
    }
  }

  noIn = 0;

  if (isToken(Tok.In) | isIdentifier(A_of)) {
    statement = createNode(Kind.ForIn);
    statement.op = select(0, select(2, 1, isAwait), isToken(Tok.In));
    nextToken();
    statement.a = init;
    statement.b = statement.op ? parseAssignment() : parseExpression();
    expect(Tok.RParen);
  } else {
    statement = createNode(Kind.For);
    statement.a = init;
    expect(Tok.Semi);

    if (!isToken(Tok.Semi)) {
      statement.b = parseExpression();
    }

    expect(Tok.Semi);

    if (!isToken(Tok.RParen)) {
      statement.c = parseExpression();
    }

    expect(Tok.RParen);
  }

  statement.x = loopBlock;
  statement.d = parseBody();
  popBlock();
  return statement;
}

fn parseJump(token: i32) -> Node {
  nextToken();
  let statement = createNode(select(Kind.Break, Kind.Continue, token == Tok.Break));

  if (isToken(Tok.Id) & !lineBreak) {
    statement.x = tokenAtom;
    nextToken();
  }

  semicolon();
  return statement;
}

fn parseTry() -> Node {
  nextToken();
  let statement = createNode(Kind.Try);

  statement.a = parseBlock();

  if (consume(Tok.Catch)) {
    statement.addFlags(Flag.Catch);
    statement.x = pushBlock();

    if (consume(Tok.LParen)) {
      statement.b = parseBinding();
      declarePattern(statement.b, Decl.Catch);
      expect(Tok.RParen);
    }

    statement.c = parseBlock();
    popBlock();
  }

  if (consume(Tok.Finally)) {
    statement.d = parseBlock();
  } else if (!statement.has(Flag.Catch)) {
    unexpected();
  }

  return statement;
}

fn parseSwitch() -> Node {
  nextToken();
  let statement = createNode(Kind.Switch);

  expect(Tok.LParen);
  statement.a = parseExpression();
  expect(Tok.RParen);
  expect(Tok.LBrace);
  statement.x = pushBlock();
  let cases = newList();

  loop {
    if (isToken(Tok.RBrace)) break;

    let clause = createNode(Kind.Case);

    if (!consume(Tok.Default)) {
      expect(Tok.Case);
      clause.a = parseExpression();
    }

    expect(Tok.Colon);
    let body = newList();

    loop {
      if (isToken(Tok.RBrace) | (isToken(Tok.Case) | isToken(Tok.Default))) break;

      if (isToken(Tok.Eof)) {
        unexpected();
      }

      body.append(parseStatement());
    }

    clause.b = body.head;
    cases.append(clause);
  }

  popBlock();
  nextToken();
  statement.b = cases.head;

  return statement;
}

fn parseWith() -> Node {
  nextToken();
  let statement = createNode(Kind.With);

  expect(Tok.LParen);
  statement.a = parseExpression();
  expect(Tok.RParen);
  statement.b = parseBody();

  return statement;
}

fn parseStatements() -> Node {
  let statements = newList();

  while (isToken(Tok.String)) {
    let start = tokenStart;
    let end = cursor;
    let statement = parseStatement();

    if ((statement.a.type == Kind.String) & !statement.a.has(Flag.Paren)) {
      let directive = textNode(Kind.Directive, start, end - start);

      if ((directive.y == 12) & equalBytes(start + 1, "use strict", 10)) {
        fnContext.strict = 1;
      }

      statements.append(directive);
    } else {
      statements.append(statement);
      break;
    }
  }

  loop {
    if (isToken(Tok.RBrace) | isToken(Tok.Eof)) break;

    statements.append(parseStatement());
  }

  return statements.head;
}
