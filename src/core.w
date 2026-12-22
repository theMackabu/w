struct Node {
  type: u8,
  op: u8,
  flags: u16,
  next: Node,
  a: Node,
  b: Node,
  c: Node,
  d: Node,
  x: i32,
  y: i32,
}

struct Atom {
  next: Atom,
  s: i32,
  length: i32,
  hash: i32,
  freq: i32,
  current: Symbol,
  globalSymbol: Symbol,
  keyword: u8,
  reserved: u8,
}

struct Symbol {
  atom: Atom,
  next: Symbol,
  shadow: Symbol,
  link: Symbol,
  scope: Scope,
  uses: i32,
  refs: i32,
  writes: i32,
  declarations: i32,
  name: i32,
  length: i32,
  slot: i32,
  kind: u8,
  fixed: u8,
  lit: Node,
}

struct Scope {
  up: Scope,
  child: Scope,
  sibling: Scope,
  symbols: Symbol,
  fn: u8,
  eval: u8,
}

struct Declaration {
  next: Declaration,
  atom: Atom,
  kind: u8,
}

struct Block {
  up: Block,
  declarations: Declaration,
  annexB: Declaration,
}

struct FunctionContext {
  up: FunctionContext,
  vars: Declaration,
  top: Block,
  strict: u8,
  async: u8,
  gen: u8,
  arrow: u8,
}

struct License {
  next: License,
  s: i32,
  length: i32,
}

struct Label {
  up: Label,
  n: Node,
}

struct List {
  head: Node,
  tail: i32,
}

struct Token {
  cp: i32,
  pos: i32,
  end: i32,
  tt: i32,
  nl: i32,
  esc: i32,
  pure: i32,
  atom: Atom,
  s: i32,
  length: i32,
}

enum Prec {
  Low, Comma, Spread, Yield, Assign, Conditional,
  Nullish, Or, And, BitOr, Xor, BitAnd,
  Equal, Compare, Shift, Add, Multiply, Power,
  Prefix, Postfix, New, Call,
}

enum Tok(strings text, bytes precedence) {
  Eof, Number, BigInt, String, Template, Id, Private,
  LBrace, RBrace, LParen, RParen, LBracket, RBracket,
  Semi, Comma, Colon, Question, Optional, Dot, Ellipsis, Arrow, At,

  Nullish("??", Prec.Nullish),
  Or("||", Prec.Or),            And("&&", Prec.And),
  BitOr("|", Prec.BitOr),       Xor("^", Prec.Xor),   BitAnd("&", Prec.BitAnd),

  Eq("==", Prec.Equal),         Ne("!=", Prec.Equal),
  StrictEq("===", Prec.Equal),  StrictNe("!==", Prec.Equal),
  Lt("<", Prec.Compare),        Gt(">", Prec.Compare),
  Le("<=", Prec.Compare),       Ge(">=", Prec.Compare),
  In("in", Prec.Compare),       InstanceOf("instanceof", Prec.Compare),

  Shl("<<", Prec.Shift),    Shr(">>", Prec.Shift),    UShr(">>>", Prec.Shift),
  Add("+", Prec.Add),       Sub("-", Prec.Add),
  Mul("*", Prec.Multiply),  Div("/", Prec.Multiply),  Mod("%", Prec.Multiply),
  Pow("**", Prec.Power),

  Assign("="),        NullishAssign("??="),  OrAssign("||="),     AndAssign("&&="),
  BitOrAssign("|="),  XorAssign("^="),       BitAndAssign("&="),
  ShlAssign("<<="),   ShrAssign(">>="),      UShrAssign(">>>="),
  AddAssign("+="),    SubAssign("-="),       MulAssign("*="),
  DivAssign("/="),    ModAssign("%="),       PowAssign("**="),

  Not("!"),   BitNot("~"),  TypeOf("typeof"),  Void("void"),   Delete("delete"),
  Inc("++"),  Dec("--"),    Positive("+"),     Negative("-"),

  Break("break"),    Case("case"),          Catch("catch"),        Class("class"),
  Const("const"),    Continue("continue"),  Debugger("debugger"),  Default("default"),
  Do("do"),          Else("else"),          Export("export"),      Extends("extends"),
  False("false"),    Finally("finally"),    For("for"),            Function("function"),
  If("if"),          Import("import"),      New("new"),            Null("null"),
  Return("return"),  Super("super"),        Switch("switch"),      This("this"),
  Throw("throw"),    True("true"),          Try("try"),            Var("var"),
  While("while"),    With("with"),          Enum("enum"),
}

enum Decl {
  Var, Let, Const, Class, Function, Param, Name, Catch, Import, Private, Global,
}

enum Kind(bytes children) {
  None, Id, Number, BigInt, String, Regex, Template(0x06), Quasi,
  This, Super, Null, True, False, Undefined, Infinity, Meta,

  Array(2), Hole, Object(2), Property(0x05), Function(0x29), Class(0x25),
  Unary(1), Postfix(1), Binary(0x05), Assign(0x05), Conditional(0x15),
  Call(0x09), New(0x09), Dot(1), Index(0x05), Sequence(2),
  Spread(1), Yield(1), Await(1), ImportCall(2), Private,

  Expr(1), Var(2), Decl(0x05), FnDecl(1), ClassDecl(1),
  Return(1), If(0x15), For(0x55), ForIn(0x45), DoWhile(0x05),
  Break, Continue, Throw(1), Try(0x55), Switch(0x09), Case(0x09),
  Label(1), Block(2), Empty, Debugger, With(0x05), Directive,

  Import(0x25), ExportNamed(2), ExportAll, ExportDecl(1), ExportDefault(1), Spec(1),
}

enum Member { Init, Method, Get, Set, Field, StaticBlock }

flags Flag {
  Paren, Optional, Chain, Computed, Static, Arrow, Async, Generator,
  Decl, Identifier, Short, Pattern, Pure, Catch, Method, Namespace,
}

const CHAIN_FLAGS = Flag.Optional | Flag.Chain;
const ASYNC_GENERATOR = Flag.Async | Flag.Generator;
const SHORT_PATTERN = Flag.Short | Flag.Pattern;
const PAREN_ARROW = Flag.Paren | Flag.Arrow;

const HB = 14;
const HMASK = 16383;

region ATAB[65536];

region USED[65536];

global usedBuckets = 0;

region HIST[1024];

region CC[256];

region VS[4194304];

region LXRING[1024];

global heapTop: ptr;
global heapEnd = 0;
global source: ptr;
global sourceEnd: ptr;
global errorOffset = 0;
global errorMessage = 0;

fn fail(message: i32, at: i32) {
  errorMessage = message;
  errorOffset = at - source;
  trap;
}

fn reserve(end: i32) {
  if (end <=u heapEnd) return;

  let pages = end - heapEnd + 65535 >>> 16;

  if (memory.grow(pages + (heapEnd >>> 18)) == -1 && memory.grow(pages) == -1) {
    fail("out of memory", source);
  }

  heapEnd = memory.size() << 16;
}

fn alloc(size: i32) -> ptr {
  let address = heapTop;

  heapTop = address + size + 7 & -8;

  if (heapTop >u heapEnd) {
    reserve(heapTop);
  }

  return address;
}

fn zalloc(size: i32) -> ptr {
  let address = alloc(size);
  let end = address + (size + 7 & -8);

  if (size >u 64) {
    memory.fill(address, 0, end - address);
  } else {
    for (let cursorPos = address; cursorPos <u end; cursorPos += 8) {
      store64(cursorPos, 0n);
    }
  }

  return address;
}

fn equalBytes(left: i32, right: i32, length: i32) -> i32 {
  if (length <u 4) {
    if (!length) return 1;
    if (length == 1) return byteAt(left) == byteAt(right);

    length--;

    return (load16(left) == load16(right)) & (byteAt(left + length) == byteAt(right + length));
  }

  if (length <u 8) {
    length -= 4;
    return (load32(left) == load32(right)) & (load32(left + length) == load32(right + length));
  }

  for (length -= 8; length > 0; length -= 8) {
    if (load64(left) != load64(right)) return 0;

    left += 8;
    right += 8;
  }

  return load64(left + length) == load64(right + length);
}

fn hashStep(hash: i32, byte: i32) -> i32 {
  hash = (hash + byte) * 0x9E3779B1;
  return hash ^ hash >>> 15;
}

fn hashBytes(start: i32, length: i32) -> i32 {
  let hash: i32;

  for (; length; length--) {
    hash = hashStep(hash, load8(start));
    start++;
  }

  return hash;
}

fn bucket(hash: i32) = ATAB + (((hash ^ hash >>> HB) & HMASK) << 2);

fn intern(start: i32, length: i32, hash: i32) -> Atom {
  let slot = bucket(hash);
  let atom: Atom;

  for (atom = load32(slot); atom; atom = atom.next) {
    if (((atom.hash == hash) & (atom.length == length)) && equalBytes(atom.s, start, length)) {
      return atom;
    }
  }

  if (!load32(slot)) {
    store32(usedBuckets << 2, slot, USED);
    usedBuckets++;
  }

  atom = zalloc(sizeof(Atom));
  atom.next = load32(slot);
  store32(slot, atom);
  atom.s = start;
  atom.length = length;
  atom.hash = hash;

  return atom;
}

fn internBytes(start: i32, length: i32) -> Atom = intern(start, length, hashBytes(start, length));

fn findAtom(start: i32, length: i32) -> Atom {
  let hash = hashBytes(start, length);

  for (let atom: Atom = load32(bucket(hash)); atom; atom = atom.next) {
    if (((atom.hash == hash) & (atom.length == length)) && equalBytes(atom.s, start, length)) {
      return atom;
    }
  }

  return 0;
}

fn stringLength(start: i32) -> i32 {
  let length: i32;

  while (load8(start + length)) {
    length++;
  }

  return length;
}

fn internString(start: i32) -> Atom = internBytes(start, stringLength(start));

fn createNode(type: Kind) -> Node {
  let node = alloc(sizeof(Node));

  store64(node, extendU(type));
  store64(node, 0n, Node.a);
  store64(node, 0n, Node.c);
  store64(node, 0n, Node.x);
  return node;
}

fn unaryNode(type: Kind, child: i32) -> Node {
  let node = createNode(type);

  node.a = child;
  return node;
}

fn binaryNode(type: Kind, op: i32, left: i32, right: i32) -> Node {
  let node = createNode(type);

  node.op = op;
  node.a = left;
  node.b = right;

  return node;
}

fn textNode(type: Kind, start: i32, length: i32) -> Node {
  let node = createNode(type);

  node.x = start;
  node.y = length;

  return node;
}

fn Node.addFlags(flags: Flag) {
  self.flags |= flags;
}

fn Node.has(flag: Flag) = (self.flags & flag) != 0;

fn Node.symbol() -> Symbol = self.a;

fn newList() -> List {
  let list = alloc(sizeof(List));

  list.head = 0;
  list.tail = list;

  return list;
}

fn List.append(node: i32) {
  store32(self.tail, node);
  self.tail = node + Node.next;
}

fn Node.tail() -> Node {
  while (self.next) {
    self = self.next;
  }

  return self;
}
