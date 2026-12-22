fn isArrow(node: Node) = (node.type == Kind.Function) & ((node.flags & PAREN_ARROW) == Flag.Arrow);

fn parsePrimary() -> Node {
  let node: Node;
  let token = tokenType;

  switch (token) {
    case Tok.Id:
      return parseIdentifierOrArrow();
    case Tok.Number:
      node = textNode(Kind.Number, literalStart, literalLength);
      nextToken();
      return node;
    case Tok.BigInt:
      node = textNode(Kind.BigInt, literalStart, literalLength);
      nextToken();
      return node;
    case Tok.String:
      node = textNode(Kind.String, literalStart, literalLength);
      nextToken();
      return node;
    case Tok.Template:
      return parseTemplate(0);
    case Tok.Div, Tok.DivAssign:
      return parseRegex();
    case Tok.This:
      nextToken();
      return createNode(Kind.This);
    case Tok.Null:
      nextToken();
      return createNode(Kind.Null);
    case Tok.True:
      nextToken();
      return createNode(Kind.True);
    case Tok.False:
      nextToken();
      return createNode(Kind.False);
    case Tok.Super:
      nextToken();
      return createNode(Kind.Super);
    case Tok.Function:
      nextToken();
      return parseFunction(0, 0);
    case Tok.Class:
      return parseClass();
    case Tok.Private:
      return parsePrivateName();
    case Tok.LBracket:
      return parseArray();
    case Tok.LBrace:
      return parseObject();
    case Tok.LParen:
      return parseParenthesized();
    case Tok.New:
      return parseNew();
    case Tok.Import:
      return parseImportExpression();
  }

  unexpected();
  trap;
}

fn parseIdentifierOrArrow() -> Node {
  let name = tokenAtom;

  if ((name == A_async) & !escaped) {
    let saved = saveToken();

    nextToken();

    if (!lineBreak) {
      if (isToken(Tok.Function)) {
        nextToken();
        return parseFunction(Flag.Async, 0);
      }

      if (isToken(Tok.Id)) {
        let lookahead = saveToken();
        let param = parseIdentifier();

        if (isToken(Tok.Arrow)) return parseArrow(param, Flag.Async);

        restoreToken(lookahead);
      }
    }

    restoreToken(saved);
  }

  let node = parseIdentifier();

  if (isToken(Tok.Arrow) & !lineBreak) return parseArrow(node, 0);
  return node;
}

fn parsePrivateName() -> Node {
  let node = createNode(Kind.Private);

  node.x = tokenAtom;
  nextToken();

  if (!isToken(Tok.In)) {
    unexpected();
  }

  return node;
}

fn parseArray() -> Node {
  nextToken();
  let saved = noIn;

  noIn = 0;
  let items = newList();

  loop {
    if (isToken(Tok.RBracket)) break;

    if (isToken(Tok.Comma)) {
      nextToken();
      items.append(createNode(Kind.Hole));
      continue;
    }

    if (consume(Tok.Ellipsis)) {
      items.append(unaryNode(Kind.Spread, parseAssignment()));
    } else {
      items.append(parseAssignment());
    }

    if (!isToken(Tok.RBracket)) {
      expect(Tok.Comma);
    }
  }

  noIn = saved;
  nextToken();
  return unaryNode(Kind.Array, items.head);
}

fn parseObject() -> Node {
  nextToken();
  let saved = noIn;

  noIn = 0;
  let items = newList();

  loop {
    if (isToken(Tok.RBrace)) break;

    if (consume(Tok.Ellipsis)) {
      items.append(unaryNode(Kind.Spread, parseAssignment()));
    } else {
      items.append(parseMember(0));
    }

    if (!isToken(Tok.RBrace)) {
      expect(Tok.Comma);
    }
  }

  noIn = saved;
  nextToken();
  return unaryNode(Kind.Object, items.head);
}

fn parseParenthesized() -> Node {
  let requiresArrow: i32;
  let start = tokenStart;

  nextToken();
  let saved = noIn;

  noIn = 0;
  let items = newList();

  loop {
    if (isToken(Tok.RParen)) break;

    requiresArrow = 0;

    if (consume(Tok.Ellipsis)) {
      items.append(unaryNode(Kind.Spread, parseAssignment()));
      requiresArrow = 1;
    } else {
      items.append(parseAssignment());
    }

    if (!isToken(Tok.RParen)) {
      expect(Tok.Comma);
      requiresArrow = 1;
    }
  }

  noIn = saved;
  nextToken();

  if (isToken(Tok.Arrow) & !lineBreak) return parseArrow(items.head, 0);

  if (requiresArrow | !items.head) {
    fail("unexpected parenthesis", start);
  }

  let node = items.head;

  if (node.next) {
    node = unaryNode(Kind.Sequence, node);
  }

  node.addFlags(Flag.Paren);
  return node;
}

fn parseNew() -> Node {
  let node: Node;
  let key: Node;

  nextToken();

  if (consume(Tok.Dot)) {
    if (!isIdentifier(A_target)) {
      unexpected();
    }

    nextToken();
    node = createNode(Kind.Meta);
    node.op = 1;

    return node;
  }

  let callee = parsePrimary();

  block {
    do {
      if (isToken(Tok.Dot)) {
        nextToken();

        if (isToken(Tok.Private)) {
          key = createNode(Kind.Private);
          key.x = tokenAtom;
          nextToken();
          callee = binaryNode(Kind.Index, 0, callee, key);
        } else {
          key = parseKey();

          if ((key.type != Kind.String) | !key.has(Flag.Identifier)) {
            unexpected();
          }

          let access = unaryNode(Kind.Dot, callee);

          access.x = internBytes(key.x, key.y);
          callee = access;
        }
        continue;
      }

      if (isToken(Tok.LBracket)) {
        nextToken();
        let saved = noIn;

        noIn = 0;
        callee = binaryNode(Kind.Index, 0, callee, parseExpression());
        noIn = saved;
        expect(Tok.RBracket);
        continue;
      }

      if (isToken(Tok.Template)) {
        callee = parseTemplate(callee);
        continue;
      }
    }
  }

  node = unaryNode(Kind.New, callee);

  if (isToken(Tok.LParen)) {
    node.b = parseArguments();
  }

  return node;
}

fn parseImportExpression() -> Node {
  nextToken();

  if (consume(Tok.Dot)) {
    if (!isIdentifier(A_meta)) {
      unexpected();
    }

    nextToken();
    isModule = 1;

    return createNode(Kind.Meta);
  }

  if (!isToken(Tok.LParen)) {
    unexpected();
  }

  return unaryNode(Kind.ImportCall, parseArguments());
}

enum Suffix { None, Dot, Index, Call, Template }

fn parseSuffix() -> Node {
  let baseName: i32;
  let chain: i32;
  let key: Node;
  let pure = pureHint;

  if (isToken(Tok.Id) & !escaped) {
    baseName = tokenAtom;
  }

  let node = parsePrimary();

  if (isArrow(node)) return node;

  do {
    let optional = 0;
    let token = tokenType;
    let suffix = Suffix.None;

    if (token == Tok.Optional) {
      nextToken();
      optional = Flag.Optional;
      chain = Flag.Chain;

      if (isToken(Tok.Template)) {
        unexpected();
      }

      suffix = select(
        Suffix.Call,
        select(Suffix.Index, Suffix.Dot, isToken(Tok.LBracket)),
        isToken(Tok.LParen)
      );
    } else {
      if (token == Tok.Dot) {
        nextToken();
        suffix = Suffix.Dot;
      }

      if (token == Tok.LBracket) {
        suffix = Suffix.Index;
      }

      if (token == Tok.LParen) {
        suffix = Suffix.Call;
      }

      if (token == Tok.Template) {
        suffix = Suffix.Template;
      }

      if (((token == Tok.Inc) | (token == Tok.Dec)) & !lineBreak) {
        node = unaryNode(Kind.Postfix, node);
        node.op = token;
        nextToken();
        return node;
      }
    }

    if (!suffix) {
      if (pure && ((node.type == Kind.Call) | (node.type == Kind.New))) {
        node.addFlags(Flag.Pure);
      }

      return node;
    }

    if (suffix == Suffix.Dot) {
      if (isToken(Tok.Private)) {
        key = createNode(Kind.Private);
        key.x = tokenAtom;
        nextToken();
        node = binaryNode(Kind.Index, 0, node, key);
      } else {
        if ((tokenType != Tok.Id) & !isWordToken(tokenType)) {
          unexpected();
        }

        node = unaryNode(Kind.Dot, node);
        node.x = tokenAtom;
        nextToken();
      }
    }

    if (suffix == Suffix.Index) {
      nextToken();
      let savedNoIn = noIn;

      noIn = 0;
      key = parseExpression();
      noIn = savedNoIn;
      expect(Tok.RBracket);
      node = binaryNode(Kind.Index, 0, node, key);
    }

    if (suffix == Suffix.Call) {
      let bare = (baseName == A_async) & (baseName != 0) & ((node.type == Kind.Id) & !lineBreak);
      let args = parseArguments();

      if (bare & (isToken(Tok.Arrow) & !lineBreak)) return parseArrow(args, Flag.Async);

      node = binaryNode(Kind.Call, 0, node, args);
    }

    if (suffix == Suffix.Template) {
      node = parseTemplate(node);
    }

    node.addFlags(optional | chain);
    continue;
  }

  trap;
}

fn parseUnary() -> Node {
  let token = tokenType;
  let op = -1;

  if (token == Tok.Add) {
    op = Tok.Positive;
  }

  if (token == Tok.Sub) {
    op = Tok.Negative;
  }

  if ((token == Tok.Not) | (token == Tok.BitNot) | ((token >=u Tok.TypeOf) & (token <=u Tok.Dec))) {
    op = token;
  }

  if (op >= 0) {
    nextToken();
    let node = unaryNode(Kind.Unary, parseUnary());

    node.op = op;

    return node;
  }

  if (token == Tok.Id && ((tokenAtom == A_await) & !escaped & (fnContext.async | !fnContext.up))) {
    block {
      if (!fnContext.async) {
        let saved = saveToken();

        nextToken();
        token = tokenType;

        let delimiter = (token == Tok.Eof) | (token == Tok.Semi) |
          ((token == Tok.Comma) | (token == Tok.RParen));
        let punctuation = (token == Tok.RBracket) | (token == Tok.RBrace) |
          ((token == Tok.Dot) | (token == Tok.Colon));
        let binaryOnly = (token >=u Tok.Nullish) & (token <u Tok.Not) &
          ((token != Tok.Add) & ((token != Tok.Sub) & (token != Tok.Div)));
        let operator = (token == Tok.Arrow) | binaryOnly;

        let invalid = lineBreak | (operator | punctuation | delimiter);

        if (invalid) {
          restoreToken(saved);
          break;
        }
      } else {
        nextToken();
      }

      return unaryNode(Kind.Await, parseUnary());
    }
  }

  return parseSuffix();
}

fn precedence(token: Tok) = load8(token, Tok.precedence);

fn parseBinary(level: i32) -> Node {
  let left = parseUnary();

  if (isArrow(left)) return left;

  loop {
    let priority = precedence(tokenType);

    if (priority <= level) break;
    if (isToken(Tok.In) & noIn) break;

    let op = tokenType;

    nextToken();
    let right = parseBinary(select(priority - 1, priority, op == Tok.Pow));

    left = binaryNode(Kind.Binary, op, left, right);
  }

  return left;
}

fn parseAssignment() -> Node {
  let node: Node;

  if (isToken(Tok.Id) & (tokenAtom == A_yield) & ((fnContext.gen != 0) & !escaped)) {
    nextToken();
    node = createNode(Kind.Yield);

    if (!lineBreak) {
      if (isToken(Tok.Mul)) {
        nextToken();
        node.op = 1;
        node.a = parseAssignment();
      } else {
        let token = tokenType;

        if (
          !((token == Tok.RParen) | (token == Tok.RBracket) |
            ((token == Tok.RBrace) | (token == Tok.Comma)) |
            ((token == Tok.Semi) | (token == Tok.Colon) |
            ((token == Tok.Eof) | (token == Tok.In)) | isIdentifier(A_of)))
        ) {
          node.a = parseAssignment();
        }
      }
    }

    return node;
  }

  node = parseBinary(Prec.Conditional);

  if (isArrow(node)) return node;

  if (isToken(Tok.Question)) {
    nextToken();
    let saved = noIn;

    noIn = 0;
    let yes = parseAssignment();

    noIn = saved;
    expect(Tok.Colon);
    let no = parseAssignment();
    let condition = binaryNode(Kind.Conditional, 0, node, yes);

    condition.c = no;

    return condition;
  }

  if ((tokenType >=u Tok.Assign) & (tokenType <=u Tok.PowAssign)) {
    let op = tokenType;
    let targetType = node.type;

    if (
      !((targetType == Kind.Id) | (targetType == Kind.Dot) |
        ((targetType == Kind.Index) |
        ((op == Tok.Assign) & ((targetType == Kind.Array) | (targetType == Kind.Object)))))
    ) {
      fail("invalid assignment target", tokenStart);
    }

    nextToken();
    return binaryNode(Kind.Assign, op, node, parseAssignment());
  }

  return node;
}

fn parseExpression() -> Node {
  let first = parseAssignment();

  if (!isToken(Tok.Comma)) return first;

  let items = newList();

  items.append(first);

  while (consume(Tok.Comma)) {
    items.append(parseAssignment());
  }

  return unaryNode(Kind.Sequence, items.head);
}

fn parseBinding() -> Node {
  if (isToken(Tok.LBracket) | isToken(Tok.LBrace)) return parsePrimary();
  return parseIdentifier();
}

fn parseFunction(flags: i32, name: i32) -> Node {
  let param: i32;

  if (!(flags & Flag.Method)) {
    if (consume(Tok.Mul)) {
      flags |= Flag.Generator;
    }

    if (isToken(Tok.Id)) {
      name = parseIdentifier();
    }
  }

  let func = createNode(Kind.Function);

  func.flags = flags;
  func.a = name;

  if (name) {
    Node(name).addFlags(Flag.Decl);
  }

  func.x = pushFunction(flags);
  let savedNoIn = noIn;

  noIn = 0;
  let params = newList();

  expect(Tok.LParen);

  loop {
    if (isToken(Tok.RParen)) break;

    if (consume(Tok.Ellipsis)) {
      param = unaryNode(Kind.Spread, parseBinding());
    } else {
      param = parseBinding();

      if (consume(Tok.Assign)) {
        param = binaryNode(Kind.Assign, Tok.Assign, param, parseAssignment());
      }
    }

    declarePattern(param, -1);
    params.append(param);

    if (!isToken(Tok.RParen)) {
      expect(Tok.Comma);
    }
  }

  nextToken();
  func.b = params.head;
  expect(Tok.LBrace);
  func.c = parseStatements();
  popFunction();
  noIn = savedNoIn;
  expect(Tok.RBrace);
  return func;
}

fn parseClass() -> Node {
  nextToken();
  let classNode = createNode(Kind.Class);
  let strict = fnContext.strict;

  fnContext.strict = 1;

  if (isToken(Tok.Id)) {
    classNode.a = parseIdentifier();
    classNode.a.addFlags(Flag.Decl);
  }

  if (consume(Tok.Extends)) {
    classNode.b = parseSuffix();
  }

  expect(Tok.LBrace);
  let members = newList();

  loop {
    if (isToken(Tok.RBrace)) break;

    if (!consume(Tok.Semi)) {
      members.append(parseMember(1));
    }
  }

  classNode.c = members.head;
  fnContext.strict = strict;
  nextToken();
  return classNode;
}
