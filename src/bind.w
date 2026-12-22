global scope: Scope;
global functionScope: Scope;
global keepTopLevel = 0;
global withDepth = 0;
global labels: Label;

fn pushScope(isFunction: i32) -> Scope {
  let child = zalloc(sizeof(Scope));

  child.up = scope;

  if (scope) {
    child.sibling = scope.child;
    scope.child = child;
  }

  child.fn = isFunction;
  scope = child;

  return child;
}

fn popScope() {
  let symbol = scope.symbols;

  for (; symbol; symbol = symbol.next) {
    symbol.atom.current = symbol.shadow;
  }

  scope = scope.up;
}

fn declareSymbol(atom: Atom, kind: Decl) -> Symbol {
  let symbol = atom.current;

  if (symbol && symbol.scope == scope) {
    symbol.declarations++;

    if ((symbol.kind == Decl.Var) | (symbol.kind == Decl.Function)) {
      symbol.kind = kind;
    }

    return symbol;
  }

  symbol = zalloc(sizeof(Symbol));
  symbol.atom = atom;
  symbol.kind = kind;
  symbol.declarations = 1;
  symbol.scope = scope;
  symbol.shadow = atom.current;
  symbol.next = scope.symbols;
  scope.symbols = symbol;
  atom.current = symbol;

  if ((atom == A_arguments) | (keepTopLevel & !scope.up)) {
    symbol.fixed = 1;
  }

  return symbol;
}

fn declareSymbols(declaration: Declaration) {
  for (; declaration; declaration = declaration.next) {
    discard declareSymbol(declaration.atom, declaration.kind);
  }
}

fn Symbol.root() -> Symbol {
  while (self.link) {
    self = self.link;
  }

  return self;
}

fn resolveSymbol(node: Node) -> Symbol {
  let atom: Atom = node.x;
  let symbol = atom.current;

  if (!symbol) {
    symbol = atom.globalSymbol;

    if (!symbol) {
      symbol = zalloc(sizeof(Symbol));
      atom.globalSymbol = symbol;
      symbol.atom = atom;
      symbol.kind = Decl.Global;
      symbol.fixed = 1;
      atom.reserved = 1;
    }
  }

  node.a = symbol;
  symbol.uses++;

  if (!node.has(Flag.Decl)) {
    symbol.refs++;
  }

  if (withDepth) {
    symbol.fixed = 1;
    symbol.declarations = 1;
  }

  return symbol;
}

fn bindReference(node: Node) {
  discard resolveSymbol(node);
}

fn linkHoisted(atom: Atom) {
  let binding: Symbol;

  for (binding = atom.current; binding; binding = binding.shadow) {
    if (binding.scope == functionScope) break;
  }

  if (!binding) return;

  for (let symbol = atom.current; symbol != binding; symbol = symbol.shadow) {
    symbol.link = binding;
    symbol.declarations = 99;
    binding.declarations = 99;
  }
}

fn bindList(node: Node) {
  for (; node; node = node.next) {
    bindNode(node);
  }
}

fn bindPattern(pattern: Node) -> void {
  let entry: Node;
  let symbol: Symbol;

  if (!pattern) return;

  let kind = pattern.type;

  switch (kind) {
    case Kind.Id:
      symbol = resolveSymbol(pattern);

      if (!pattern.has(Flag.Decl)) {
        symbol.writes++;
      }

      return;
    case Kind.Array:
      for (entry = pattern.a; entry; entry = entry.next) {
        bindPattern(entry);
      }

      return;
    case Kind.Object:
      return bindObjectPattern(pattern);
    case Kind.Assign:
      bindPattern(pattern.a);
      return bindNode(pattern.b);
    case Kind.Spread:
      return bindPattern(pattern.a);
    case Kind.Hole:
      return;
  }

  bindNode(pattern);
}

fn bindObjectPattern(pattern: Node) -> void {
  for (let entry = pattern.a; entry; entry = entry.next) {
    if (entry.type == Kind.Spread) {
      bindPattern(entry.a);
    } else {
      entry.addFlags(Flag.Pattern);

      if (entry.has(Flag.Computed)) {
        bindNode(entry.a);
      }

      bindPattern(entry.b);
    }
  }
}

fn declareParameters(param: Node) {
  for (; param; param = param.next) {
    let pattern: Node = param;

    while ((pattern.type == Kind.Assign) | (pattern.type == Kind.Spread)) {
      pattern = pattern.a;
    }

    if (pattern.type == Kind.Id) {
      discard declareSymbol(pattern.x, Decl.Param);
    } else if (pattern.type == Kind.Array) {
      declareParameters(pattern.a);
    } else if (pattern.type == Kind.Object) {
      for (let entry = pattern.a; entry; entry = entry.next) {
        let value: Node = select(entry.a, entry.b, entry.type == Kind.Spread);

        while (value.type == Kind.Assign) {
          value = value.a;
        }

        if (value.type == Kind.Id) {
          discard declareSymbol(value.x, Decl.Param);
        } else {
          let copy = alloc(sizeof(Node));

          memory.copy(copy, value, sizeof(Node));
          copy.next = 0;
          declareParameters(copy);
        }
      }
    }
  }
}

fn bindFunction(func: Node) {
  let context: FunctionContext = func.x;
  let savedScope = functionScope;
  let savedLabels = labels;

  labels = 0;
  discard pushScope(1);
  functionScope = scope;
  declareParameters(func.b);

  for (let param = func.b; param; param = param.next) {
    bindPattern(param);
  }

  declareSymbols(context.vars);
  declareSymbols(context.top.declarations);
  bindList(func.c);
  popScope();
  functionScope = savedScope;
  labels = savedLabels;
}

fn bindClass(classNode: Node) {
  let member: Node;

  if (classNode.b) {
    bindNode(classNode.b);
  }

  discard pushScope(0);

  for (member = classNode.c; member; member = member.next) {
    if (member.a && member.a.type == Kind.Private) {
      discard declareSymbol(member.a.x, Decl.Private);
    }
  }

  for (member = classNode.c; member; member = member.next) {
    if (member.has(Flag.Computed) | (member.a ? member.a.type == Kind.Private : 0)) {
      bindNode(member.a);
    }

    if (member.b) {
      if (member.op == Member.Field) {
        let savedScope = functionScope;

        discard pushScope(1);
        functionScope = scope;
        bindNode(member.b);
        popScope();
        functionScope = savedScope;
      } else {
        bindNode(member.b);
      }
    }
  }

  popScope();
}

fn fixPattern(pattern: Node) -> void {
  let kind = pattern.type;

  if (kind == Kind.Id) {
    pattern.symbol().fixed = 1;
    return;
  }

  if ((kind == Kind.Assign) | (kind == Kind.Spread)) return fixPattern(pattern.a);

  if ((kind == Kind.Array) | (kind == Kind.Object)) {
    for (let entry = pattern.a; entry; entry = entry.next) {
      if (kind == Kind.Array) {
        fixPattern(entry);
      } else {
        fixPattern(select(entry.a, entry.b, entry.type == Kind.Spread));
      }
    }
  }
}

fn bindChildren(node: Node) {
  let children = load8(node.type, Kind.children);
  let field = node + Node.a;

  while (children) {
    let child = load32(field);

    if (child) {
      if ((children & 3) == 1) {
        bindNode(child);
      }

      if ((children & 3) == 2) {
        bindList(child);
      }
    }

    children >>>= 2;
    field += 4;
  }
}

fn pushBlockScope(node: Node) {
  discard pushScope(0);
  declareSymbols(Block(node.x).declarations);
}

fn bindNode(node: Node) -> void {
  let kind = node.type;
  let item: Node;

  if ((kind == Kind.Id) | (kind == Kind.Private)) return bindReference(node);
  if ((kind <=u Kind.Meta) & (kind != Kind.Template)) return;

  switch (kind) {
    case Kind.Dot, Kind.Expr:
      return bindNode(node.a);
    case Kind.Binary:
      for (; node.type == Kind.Binary; node = node.a) {
        bindNode(node.b);
      }

      return bindNode(node);
    case Kind.Function:
      return bindFunctionExpression(node);
    case Kind.FnDecl:
      return bindFunctionDeclaration(node);
    case Kind.ClassDecl:
      if (node.a.a) {
        bindReference(node.a.a);
      }

      return bindClass(node.a);
    case Kind.Class:
      return bindClassExpression(node);
    case Kind.Object:
      return bindObject(node);
    case Kind.Assign:
      bindPattern(node.a);
      return bindNode(node.b);
    case Kind.Unary:
      bindNode(node.a);

      if (((node.op == Tok.Inc) | (node.op == Tok.Dec)) & (node.a.type == Kind.Id)) {
        countWrites(node.a, 1);
      }

      return;
    case Kind.Postfix:
      bindNode(node.a);

      if (node.a.type == Kind.Id) {
        countWrites(node.a, 1);
      }

      return;
    case Kind.Call:
      return bindCall(node);
    case Kind.Var:
      return bindVariables(node);
    case Kind.Block:
      pushBlockScope(node);
      bindList(node.a);
      return popScope();
    case Kind.For:
      return bindFor(node);
    case Kind.ForIn:
      return bindForIn(node);
    case Kind.Try:
      return bindTry(node);
    case Kind.Switch:
      return bindSwitch(node);
    case Kind.Label:
      return bindLabel(node);
    case Kind.Break, Kind.Continue:
      return bindJump(node);
    case Kind.With:
      bindNode(node.a);
      withDepth++;
      bindNode(node.b);
      withDepth--;

      return;
    case Kind.Import:
      return bindImport(node);
    case Kind.ExportNamed:
      for (item = node.a; item; item = item.next) {
        if (item.a) {
          bindReference(item.a);
        }
      }

      return;
    case Kind.ExportDecl:
      return bindExportDeclaration(node);
  }

  bindChildren(node);
}

fn bindFunctionExpression(node: Node) -> void {
  if (node.a) {
    discard pushScope(0);
    discard declareSymbol(node.a.x, Decl.Name);
    bindReference(node.a);
    bindFunction(node);
    popScope();
  } else {
    bindFunction(node);
  }
}

fn bindFunctionDeclaration(node: Node) -> void {
  let func = node.a;

  if (func.a) {
    bindReference(func.a);

    if (scope != functionScope) {
      linkHoisted(func.a.x);
    }
  }

  return bindFunction(func);
}

fn bindClassExpression(node: Node) -> void {
  if (node.a) {
    discard pushScope(0);
    discard declareSymbol(node.a.x, Decl.Name);
    bindReference(node.a);
    bindClass(node);
    popScope();
  } else {
    bindClass(node);
  }
}

fn bindObject(node: Node) -> void {
  for (let entry = node.a; entry; entry = entry.next) {
    if (entry.type == Kind.Spread) {
      bindNode(entry.a);
    } else {
      if (entry.has(Flag.Computed)) {
        bindNode(entry.a);
      }

      bindNode(entry.b);
    }
  }
}

fn bindCall(node: Node) -> void {
  bindNode(node.a);
  bindList(node.b);

  if (node.a.isGlobal(A_eval)) {
    for (let visible = scope; visible; visible = visible.up) {
      visible.eval = 1;
    }
  }
}

fn bindVariables(node: Node) -> void {
  for (let declaration = node.a; declaration; declaration = declaration.next) {
    if (
      ((node.op == Decl.Var) & (declaration.a.type == Kind.Id) & (scope != functionScope)) &&
        Atom(declaration.a.x).current.scope != functionScope
    ) {
      linkHoisted(declaration.a.x);
    }

    bindPattern(declaration.a);

    if (declaration.b) {
      bindNode(declaration.b);
    }
  }
}

fn bindFor(node: Node) -> void {
  pushBlockScope(node);

  if (node.a) {
    bindNode(node.a);
  }

  if (node.b) {
    bindNode(node.b);
  }

  if (node.c) {
    bindNode(node.c);
  }

  bindNode(node.d);
  return popScope();
}

fn bindForIn(node: Node) -> void {
  pushBlockScope(node);

  if (node.a.type == Kind.Var) {
    bindNode(node.a);
  } else {
    bindPattern(node.a);
  }

  bindNode(node.b);
  bindNode(node.d);
  return popScope();
}

fn bindTry(node: Node) -> void {
  bindNode(node.a);

  if (node.c) {
    pushBlockScope(node);

    if (node.b) {
      bindPattern(node.b);
    }

    bindNode(node.c);
    popScope();
  }

  if (node.d) {
    bindNode(node.d);
  }
}

fn bindSwitch(node: Node) -> void {
  bindNode(node.a);
  pushBlockScope(node);

  for (let clause = node.b; clause; clause = clause.next) {
    if (clause.a) {
      bindNode(clause.a);
    }

    bindList(clause.b);
  }

  return popScope();
}

fn bindLabel(node: Node) -> void {
  let label: Label = alloc(sizeof(Label));

  label.up = labels;
  label.n = node;
  labels = label;
  node.op = label.up ? label.up.n.op + 1 : 0;
  bindNode(node.a);
  labels = label.up;
}

fn bindJump(node: Node) -> void {
  let label: Label;

  if (node.x) {
    for (label = labels; label; label = label.up) {
      if (label.n.x == node.x) break;
    }

    if (!label) {
      fail("undefined label", source);
    }

    node.a = label.n;
    label.n.y = label.n.y + 1;
  }
}

fn bindImport(node: Node) -> void {
  if (node.a) {
    bindReference(node.a);
  }

  if (node.b) {
    bindReference(node.b);
  }

  for (let item = node.c; item; item = item.next) {
    bindReference(item.a);
  }
}

fn bindExportDeclaration(node: Node) -> void {
  bindNode(node.a);
  let declaration = node.a;

  if (declaration.type == Kind.Var) {
    for (let entry = declaration.a; entry; entry = entry.next) {
      fixPattern(entry.a);
    }
  } else if (declaration.a && declaration.a.a) {
    declaration.a.a.symbol().fixed = 1;
  }
}
