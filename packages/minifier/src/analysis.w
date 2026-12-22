fn countWrites(id: Node, delta: i32) {
  let symbol = id.symbol();

  symbol.writes += delta;
}

fn Node.drop() -> void {
  if (!self) return;

  let kind = self.type;

  if ((kind == Kind.Id) | (kind == Kind.Private)) {
    let symbol: Symbol = self.symbol();

    if (symbol) {
      symbol.uses--;

      if (!self.has(Flag.Decl)) {
        symbol.refs--;
      }
    }

    return;
  }

  if ((kind == Kind.Break) | (kind == Kind.Continue)) {
    if (self.a) {
      self.a.y = self.a.y - 1;
    }

    return;
  }

  if (kind == Kind.Property && !self.has(Flag.Computed) && self.a && self.a.type != Kind.Private) {
    return self.b.drop();
  }

  if (
    ((kind == Kind.Assign) | (kind == Kind.Postfix) |
      ((kind == Kind.Unary) & ((self.op == Tok.Inc) | (self.op == Tok.Dec)))) &&
      self.a.type == Kind.Id
  ) {
    countWrites(self.a, -1);
  }

  let children = load8(kind, Kind.children);
  let field = self + Node.a;

  while (children) {
    let child: Node = load32(field);

    if (child) {
      if ((children & 3) == 1) {
        child.drop();
      }

      if ((children & 3) == 2) {
        for (; child; child = child.next) {
          child.drop();
        }
      }
    }

    children >>>= 2;
    field += 4;
  }
}

fn Node.isGlobal(name: i32) -> i32 {
  if (self.type != Kind.Id || self.x != name) return 0;
  return self.symbol().kind == Decl.Global;
}

fn Node.same(other: Node) -> i32 {
  if (self == other) return 1;
  if (!self | !other) return 0;

  let kind = self.type;

  if ((kind != other.type) | (self.op != other.op)) return 0;

  block {
    switch (kind) {
      case Kind.Id, Kind.Private:
        return self.a == other.a;
      case Kind.Number, Kind.BigInt, Kind.String, Kind.Regex, Kind.Quasi:
        return (self.y == other.y) & equalBytes(self.x, other.x, self.y);
      case Kind.This, Kind.Null, Kind.True, Kind.False,
           Kind.Undefined, Kind.Infinity, Kind.Super, Kind.Hole:
        return 1;
    }

    if (kind == Kind.Dot) {
      if (self.x != other.x) return 0;
      break;
    }

    if ((kind == Kind.Unary) | (kind == Kind.Binary) |
      ((kind == Kind.Index) | (kind == Kind.Call)) |
      ((kind == Kind.New) | (kind == Kind.Conditional) |
      ((kind == Kind.Array) | (kind == Kind.Sequence)) |
      ((kind == Kind.Spread) | (kind == Kind.Assign) |
      ((kind == Kind.Await) | (kind == Kind.Postfix))))) break;

    return 0;
  }

  if ((self.flags ^ other.flags) & CHAIN_FLAGS) return 0;

  let children = load8(kind, Kind.children);
  let leftField = self + Node.a;
  let rightField = other + Node.a;

  while (children) {
    let left: Node = load32(leftField);
    let right: Node = load32(rightField);

    if ((children & 3) == 1) {
      if (!left != !right || (left && !left.same(right))) return 0;
    }

    if ((children & 3) == 2) {
      loop {
        if (!left | !right) break;
        if (!left.same(right)) return 0;

        left = left.next;
        right = right.next;
      }

      if (left | right) return 0;
    }

    children >>>= 2;
    leftField += 4;
    rightField += 4;
  }

  return 1;
}

global integer: i64;

fn integerValue(node: Node) -> i32 {
  let value: i64;
  let exponent: i32;

  if ((node.type == Kind.Unary) & (node.op == Tok.Negative)) {
    if (!integerValue(node.a) || !integer) return 0;

    integer = 0n - integer;
    return 1;
  }

  if ((node.type != Kind.Number) | (node.y >u 15)) return 0;

  let pos = node.x;
  let end = pos + node.y;

  for (; pos <u end; pos++) {
    if (byteAt(pos) - '0' >=u 10) break;

    value = value * 10n + extendU(byteAt(pos) - '0');
  }

  if (pos == node.x) return 0;

  if (pos <u end) {
    if ((byteAt(pos) != 'e') | (load8(pos, 1) == '-')) return 0;

    for (pos++; pos <u end; pos++) {
      exponent = exponent * 10 + (byteAt(pos) - '0');
    }

    if (exponent > 14) return 0;

    while (exponent) {
      exponent--;
      value *= 10n;

      if (value > 9007199254740991n) return 0;
    }
  }

  integer = value;

  return value <= 9007199254740991n;
}

enum Type { Unknown, Bool, Number, String, Null, Undefined, BigInt }

fn Node.staticType() -> Type {
  let kind = self.type;
  let op = self.op;
  let left: i32;

  switch (kind) {
    case Kind.True, Kind.False:
      return Type.Bool;
    case Kind.Number, Kind.Infinity:
      return Type.Number;
    case Kind.String:
      return Type.String;
    case Kind.Null:
      return Type.Null;
    case Kind.Undefined:
      return Type.Undefined;
    case Kind.BigInt:
      return Type.BigInt;
    case Kind.Template:
      return select(0, Type.String, self.b);
    case Kind.Unary:
      if ((op == Tok.Not) | (op == Tok.Delete)) return Type.Bool;
      if (op == Tok.TypeOf) return Type.String;
      if (op == Tok.Void) return Type.Undefined;

      if (op == Tok.Positive || (op == Tok.Negative && self.a.staticType() == Type.Number)) {
        return Type.Number;
      }

      return 0;
    case Kind.Binary:
      if ((op >=u Tok.Eq) & (op <=u Tok.InstanceOf)) return Type.Bool;

      if ((op == Tok.And) | (op == Tok.Or) | (op == Tok.Nullish)) {
        left = self.a.staticType();
        return select(left, 0, (left != 0) & (left == self.b.staticType()));
      }

      if (op == Tok.Add) {
        if (self.a.staticType() == Type.String || self.b.staticType() == Type.String) {
          return Type.String;
        }
      }

      if (op == Tok.UShr) return Type.Number;
      return 0;
    case Kind.Conditional:
      left = self.b.staticType();
      return select(left, 0, (left != 0) & (left == self.c.staticType()));
    case Kind.Sequence:
      return self.a.tail().staticType();
    case Kind.Assign:
      if (op == Tok.Assign) return self.b.staticType();
      return 0;
  }

  return 0;
}

fn Node.truthiness() -> i32 {
  let kind = self.type;
  let left: i32;
  let right: i32;

  if ((kind == Kind.True) | (kind == Kind.Infinity)) return 1;
  if ((kind == Kind.False) | ((kind == Kind.Null) | (kind == Kind.Undefined))) return 0;

  switch (kind) {
    case Kind.String:
      return self.y >u 0;
    case Kind.Number:
      if (integerValue(self)) return integer != 0n;
      return !((self.y == 1) & (byteAt(self.x) == '0'));
    case Kind.Function, Kind.Regex:
      return 1;
    case Kind.Unary:
      if (self.op == Tok.Not) {
        left = self.a.truthiness();
        return select(-1, !left, left < 0);
      }

      if (integerValue(self)) return integer != 0n;
      return -1;
    case Kind.Binary:
      if ((self.op != Tok.And) & (self.op != Tok.Or)) return -1;

      left = self.a.truthiness();
      right = self.b.truthiness();

      if ((left < 0) | (right < 0)) return -1;
      return select(left & right, left | right, self.op == Tok.And);
  }

  return -1;
}

fn Node.isPrimitive() -> i32 {
  let kind = self.type;

  switch (kind) {
    case Kind.Number, Kind.String, Kind.Null, Kind.True,
         Kind.False, Kind.Undefined, Kind.BigInt, Kind.Infinity:
      return 1;
  }

  if ((kind == Kind.Unary) & (self.op == Tok.Negative)) return integerValue(self);
  return 0;
}

fn min(a: i32, b: i32) = select(a, b, a < b);

fn Node.effectLevel() -> i32 {
  let kind = self.type;
  let op = self.op;
  let level = 2;
  let entryLevel: i32;
  let entry: Node;

  switch (kind) {
    case Kind.Number, Kind.BigInt, Kind.String, Kind.Regex,
         Kind.True, Kind.False, Kind.Null, Kind.Undefined,
         Kind.Infinity, Kind.Function, Kind.Hole, Kind.Meta:
      return 2;
    case Kind.This:
      return 1;
    case Kind.Id:
      let symbol = self.symbol();

      if (symbol.kind == Decl.Global) return 0;
      if (symbol.writes | symbol.link | ((symbol.declarations >u 1) | symbol.fixed)) return 1;
      return select(1, 2, symbol.kind == Decl.Var);
    case Kind.Unary:
      if ((op == Tok.Not) | (op == Tok.Void)) return self.a.effectLevel();

      if (op == Tok.TypeOf) {
        if (self.a.type == Kind.Id) return 1;
        return self.a.effectLevel();
      }

      if (op == Tok.Negative && self.isPrimitive()) return 2;
      return 0;
    case Kind.Binary:
      return binaryEffectLevel(self, op);
    case Kind.Conditional:
      return min(min(self.a.effectLevel(), self.b.effectLevel()), self.c.effectLevel());
    case Kind.Sequence, Kind.Array:
      for (entry = self.a; entry; entry = entry.next) {
        entryLevel = entry.type == Kind.Spread ? 0 : entry.effectLevel();
        level = min(level, entryLevel);
      }

      return level;
    case Kind.Object:
      for (entry = self.a; entry; entry = entry.next) {
        if ((entry.type == Kind.Spread) | entry.has(Flag.Computed)) return 0;

        level = min(level, entry.b.effectLevel());
      }

      return level;
    case Kind.Template:
      if (self.b) return 0;

      for (entry = self.a; entry; entry = entry.next) {
        if (entry.type != Kind.Quasi) {
          entryLevel = entry.staticType() ? entry.effectLevel() : 0;
          level = min(level, entryLevel);
        }
      }

      return level;
  }

  return 0;
}

fn binaryEffectLevel(node: Node, op: Tok) -> i32 {
  block operands {
    block {
      let strict = (op == Tok.StrictEq) | (op == Tok.StrictNe);
      let logical = (op == Tok.And) | (op == Tok.Or) | (op == Tok.Nullish);

      if (strict | logical) break;

      let left = node.a.staticType();
      let right = node.b.staticType();
      let comparison = (op == Tok.Eq) | (op == Tok.Ne) | ((op >=u Tok.Lt) & (op <=u Tok.Ge));
      let addition = (op == Tok.Add) &
        ((left == right) | ((left == Type.String) | (right == Type.String)));

      if (!(comparison | addition)) break operands;
      if ((left != 0) & (right != 0)) break;
      if (((op == Tok.Eq) | (op == Tok.Ne)) & (node.b.type == Kind.Null)) break;
      break operands;
    }

    return min(node.a.effectLevel(), node.b.effectLevel());
  }

  return 0;
}
