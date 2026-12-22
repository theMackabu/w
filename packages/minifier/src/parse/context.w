global fnContext: FunctionContext;
global currentBlock: Block;
global noIn = 0;
global isModule = 0;
global annexB = 0;
global computedKey = 0;

fn isToken(token: Tok) = tokenType == token;

fn unexpected() {
  fail(select("unexpected end of file", "unexpected token", isToken(Tok.Eof)), tokenStart);
}

fn expect(token: Tok) {
  if (!isToken(token)) {
    unexpected();
  }

  nextToken();
}

fn consume(token: Tok) -> i32 {
  if (isToken(token)) {
    nextToken();
    return 1;
  }

  return 0;
}

fn isIdentifier(name: i32) = isToken(Tok.Id) & (tokenAtom == name) & !escaped;

fn semicolon() {
  if (consume(Tok.Semi) || (isToken(Tok.RBrace) | isToken(Tok.Eof) | lineBreak)) return;

  unexpected();
}

fn addDeclaration(head: i32, name: i32, kind: i32) {
  let declaration = zalloc(sizeof(Declaration));

  declaration.atom = name;
  declaration.kind = kind;
  declaration.next = load32(head);
  store32(head, declaration);
}

fn declare(name: i32, kind: i32) {
  if (kind == Decl.Var) {
    addDeclaration(fnContext + FunctionContext.vars, name, kind);
  } else {
    addDeclaration(currentBlock + Block.declarations, name, kind);
  }
}

fn declarePattern(pattern: Node, kind: i32) -> void {
  let entry: Node;

  if (!pattern) return;

  let kindOfNode = pattern.type;

  switch (kindOfNode) {
    case Kind.Id:
      pattern.addFlags(Flag.Decl);

      if (kind >= 0) {
        declare(pattern.x, kind);
      }

      return;
    case Kind.Assign, Kind.Spread:
      return declarePattern(pattern.a, kind);
    case Kind.Array:
      for (entry = pattern.a; entry; entry = entry.next) {
        declarePattern(entry, kind);
      }

      return;
    case Kind.Object:
      return declareObjectPattern(pattern, kind);
    case Kind.Hole:
      return;
  }

  fail("invalid binding pattern", tokenStart);
}

fn declareObjectPattern(pattern: Node, kind: i32) -> void {
  for (let entry = pattern.a; entry; entry = entry.next) {
    if (entry.type == Kind.Spread) {
      declarePattern(entry.a, kind);
    } else {
      entry.addFlags(Flag.Pattern);
      declarePattern(entry.b, kind);
    }
  }
}

fn pushBlock() -> Block {
  let blockInfo = zalloc(sizeof(Block));

  blockInfo.up = currentBlock;
  currentBlock = blockInfo;

  return blockInfo;
}

fn popBlock() {
  let blockInfo = currentBlock;

  currentBlock = blockInfo.up;
  let declaration: Declaration = blockInfo.annexB;

  while (declaration) {
    let next = declaration.next;
    let clash = 0;

    for (let existing: Declaration = currentBlock.declarations; existing; existing = existing.next) {
      if (
        (existing.atom == declaration.atom) &
          !((existing.kind == Decl.Function) & (currentBlock != fnContext.top))
      ) {
        clash = 1;
        break;
      }
    }

    if (!clash) {
      declaration.next = currentBlock.annexB;
      currentBlock.annexB = declaration;
    }

    declaration = next;
  }
}

fn pushFunction(flags: i32) -> FunctionContext {
  let context = zalloc(sizeof(FunctionContext));

  context.up = fnContext;

  if (fnContext) {
    context.strict = fnContext.strict;
  }

  context.async = hasBits(flags, Flag.Async);
  context.gen = hasBits(flags, Flag.Generator);
  context.arrow = hasBits(flags, Flag.Arrow);
  fnContext = context;
  context.top = pushBlock();

  return context;
}

fn hasBits(bits: i32, mask: i32) = (bits & mask) != 0;

fn popFunction() {
  let top: Block = fnContext.top;
  let declaration: Declaration = top.annexB;

  while (declaration) {
    let next = declaration.next;
    let clash = 0;

    for (let existing: Declaration = top.declarations; existing; existing = existing.next) {
      if ((existing.atom == declaration.atom) & (existing.kind != Decl.Function)) {
        clash = 1;
      }
    }

    if (!clash) {
      declaration.next = fnContext.vars;
      fnContext.vars = declaration;
      annexB = 1;
    }

    declaration = next;
  }

  currentBlock = top.up;
  fnContext = fnContext.up;
}

fn parseIdentifier() -> Node {
  if (!isToken(Tok.Id)) {
    unexpected();
  }

  let identifier = createNode(Kind.Id);

  identifier.x = tokenAtom;
  nextToken();
  return identifier;
}

fn parseRegex() -> Node {
  let pos = tokenStart + 1;
  let inClass: i32;

  loop {
    let byte = byteAt(pos);

    if (byte == '\\') {
      pos++;
    } else if (byte == '[') {
      inClass = 1;
    } else if (byte == ']') {
      inClass = 0;
    } else if ((byte == '/') & !inClass) break;

    if ((byte == '\n') | (byte == '\r') | (pos >=u sourceEnd)) {
      fail("unterminated regex", tokenStart);
    }

    pos++;
  }

  pos++;

  while (charClass(byteAt(pos)) & 3) {
    pos++;
  }

  let regex = textNode(Kind.Regex, tokenStart, pos - tokenStart);

  cursor = pos;
  nextToken();
  return regex;
}

fn parseTemplate(tag: i32) -> Node {
  let template = createNode(Kind.Template);

  template.b = tag;
  let parts = newList();
  let savedNoIn = noIn;

  noIn = 0;
  let pos = cursor;

  loop {
    let start = pos;

    loop {
      let byte = byteAt(pos);

      if (byte == '`') break;
      if ((byte == '$') & (load8(pos, 1) == '{')) break;

      countByte(byte);

      if (byte == '\\') {
        pos++;
      }

      if (pos >=u sourceEnd) {
        fail("unterminated template", start);
      }

      pos++;
    }

    parts.append(textNode(Kind.Quasi, start, pos - start));

    if (byteAt(pos) == '`') {
      cursor = pos + 1;
      nextToken();
      break;
    }

    cursor = pos + 2;
    nextToken();
    parts.append(parseExpression());

    if (!isToken(Tok.RBrace)) {
      unexpected();
    }

    pos = cursor;
  }

  noIn = savedNoIn;
  template.a = parts.head;

  return template;
}

fn parseArrow(params: i32, flags: i32) -> Node {
  nextToken();
  let arrow = createNode(Kind.Function);

  arrow.flags = Flag.Arrow | flags;
  arrow.b = params;
  arrow.x = pushFunction(arrow.flags);

  for (let param: Node = params; param; param = param.next) {
    declarePattern(param, -1);
  }

  if (isToken(Tok.LBrace)) {
    let savedNoIn = noIn;

    noIn = 0;
    nextToken();
    arrow.c = parseStatements();
    noIn = savedNoIn;
    popFunction();
    expect(Tok.RBrace);
  } else {
    arrow.c = unaryNode(Kind.Return, parseAssignment());
    popFunction();
  }

  return arrow;
}

fn parseArguments() -> Node {
  let args = newList();
  let savedNoIn = noIn;

  noIn = 0;
  nextToken();

  loop {
    if (isToken(Tok.RParen)) break;

    if (consume(Tok.Ellipsis)) {
      args.append(unaryNode(Kind.Spread, parseAssignment()));
    } else {
      args.append(parseAssignment());
    }

    if (!isToken(Tok.RParen)) {
      expect(Tok.Comma);
    }
  }

  noIn = savedNoIn;
  nextToken();
  return args.head;
}

fn parseKey() -> Node {
  let key: Node;
  let savedNoIn: i32;

  computedKey = 0;
  let token = tokenType;

  switch (token) {
    case Tok.LBracket:
      nextToken();
      savedNoIn = noIn;
      noIn = 0;
      key = parseAssignment();
      noIn = savedNoIn;
      expect(Tok.RBracket);
      computedKey = 1;

      return key;
    case Tok.String:
      key = textNode(Kind.String, literalStart, literalLength);
      nextToken();
      return key;
    case Tok.Number, Tok.BigInt:
      key = textNode(select(Kind.Number, Kind.BigInt, token == Tok.Number), literalStart,
        literalLength);
      nextToken();
      return key;
    case Tok.Private:
      key = createNode(Kind.Private);
      key.x = tokenAtom;
      nextToken();
      return key;
  }

  if ((token != Tok.Id) & !tokenAtom) {
    unexpected();
  }

  if ((token != Tok.Id) & !isWordToken(token)) {
    unexpected();
  }

  key = textNode(Kind.String, tokenAtom.s, tokenAtom.length);
  key.addFlags(Flag.Identifier);
  nextToken();
  return key;
}

fn isWordToken(token: Tok) {
  return (token >=u Tok.Break) |
    ((token == Tok.In) | (token == Tok.InstanceOf) |
    ((token == Tok.TypeOf) | ((token == Tok.Void) | (token == Tok.Delete))));
}

fn isModifier() -> i32 {
  let saved = saveToken();

  nextToken();
  let token = tokenType;

  if (
    (token == Tok.LParen) | (token == Tok.Comma) | ((token == Tok.Colon) | (token == Tok.Assign)) |
      ((token == Tok.Semi) | (token == Tok.RBrace) | (token == Tok.Eof))
  ) {
    restoreToken(saved);
    return 0;
  }

  return 1;
}

fn parseMember(inClass: i32) -> Node {
  let member = createNode(Kind.Property);
  let flags: i32;
  let isAsync: i32;
  let generator: i32;
  let saved: i32;
  let kind = select(Member.Field, Member.Init, inClass);

  if (inClass && isIdentifier(A_static) && isModifier()) {
    flags |= Flag.Static;

    if (isToken(Tok.LBrace)) {
      member.op = Member.StaticBlock;
      member.flags = flags;
      let method = createNode(Kind.Function);

      method.x = pushFunction(0);
      nextToken();
      method.c = parseStatements();
      popFunction();
      expect(Tok.RBrace);
      member.b = method;

      return member;
    }
  }

  if (isIdentifier(A_async)) {
    saved = saveToken();

    if (isModifier()) {
      if (lineBreak) {
        restoreToken(saved);
      } else {
        isAsync = Flag.Async;
      }
    }
  }

  if (isToken(Tok.Mul)) {
    nextToken();
    generator = Flag.Generator;
  }

  if (!(isAsync | generator) & (isIdentifier(A_get) | isIdentifier(A_set))) {
    let key = select(Member.Get, Member.Set, tokenAtom == A_get);

    saved = saveToken();

    if (isModifier()) {
      if (isToken(Tok.Mul)) {
        restoreToken(saved);
      } else {
        kind = key;
      }
    }
  }

  let name = select(tokenAtom, 0, isToken(Tok.Id));

  member.a = parseKey();

  if (computedKey) {
    flags |= Flag.Computed;
  }

  member.flags = flags;

  if (isToken(Tok.LParen) | ((kind == Member.Get) | (kind == Member.Set))) {
    member.op = select(kind, Member.Method, (kind == Member.Get) | (kind == Member.Set));
    member.b = parseFunction(isAsync | generator | Flag.Method, 0);
    return member;
  }

  member.op = kind;

  if (inClass) {
    saved = noIn;
    noIn = 0;

    if (consume(Tok.Assign)) {
      member.b = parseAssignment();
    }

    noIn = saved;
    semicolon();
    return member;
  }

  if (consume(Tok.Colon)) {
    member.b = parseAssignment();
    return member;
  }

  if (!name) {
    unexpected();
  }

  let value = createNode(Kind.Id);

  value.x = name;
  member.b = value;
  member.addFlags(Flag.Short);

  if (consume(Tok.Assign)) {
    member.b = binaryNode(Kind.Assign, Tok.Assign, member.b, parseAssignment());
    member.addFlags(Flag.Pattern);
  }

  return member;
}
