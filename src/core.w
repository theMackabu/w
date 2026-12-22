struct Node {
  type: u8;
  op: u8;
  flags: u16;
  next: Node;
  a: Node;
  b: Node;
  c: Node;
  d: Node;
  x: i32;
  y: i32;
}

struct Atom {
  next: Atom;
  s: i32;
  length: i32;
  hash: i32;
  freq: i32;
  current: Symbol;
  globalSymbol: Symbol;
  keyword: u8;
  reserved: u8;
}

struct Symbol {
  atom: Atom;
  next: Symbol;
  shadow: Symbol;
  link: Symbol;
  scope: Scope;
  uses: i32;
  refs: i32;
  writes: i32;
  declarations: i32;
  name: i32;
  length: i32;
  slot: i32;
  kind: u8;
  fixed: u8;
  lit: Node;
}

struct Scope {
  up: Scope;
  child: Scope;
  sibling: Scope;
  symbols: Symbol;
  fn: u8;
  eval: u8;
}

struct Declaration {
  next: Declaration;
  atom: Atom;
  kind: u8;
}

struct Block {
  up: Block;
  declarations: Declaration;
  annexB: Declaration;
}

struct FunctionContext {
  up: FunctionContext;
  vars: Declaration;
  top: Block;
  strict: u8;
  async: u8;
  gen: u8;
  arrow: u8;
}

struct License {
  next: License;
  s: i32;
  length: i32;
}

struct Label {
  up: Label;
  n: Node;
}

struct List {
  head: Node;
  tail: i32;
}

struct Token {
  cp: i32;
  pos: i32;
  end: i32;
  tt: i32;
  nl: i32;
  esc: i32;
  pure: i32;
  atom: Atom;
  s: i32;
  length: i32;
}

enum {
  DVAR, DLET, DCONST, DCLASS, DFUNC, DPARAM, DNAME, DCATCH, DIMPORT, DPRIV, DGLOBAL
}

enum {
  T_EOF, T_NUM, T_BIG, T_STR, T_TPL, T_ID, T_PRIV, T_LB, T_RB, T_LP, T_RP, T_LS, T_RS, T_SEMI,
  T_COMMA, T_COLON, T_Q, T_QDOT, T_DOT, T_ELL, T_ARROW, T_AT, O_NULLISH, O_OR, O_AND, O_BOR,
  O_XOR, O_BAND, O_EQ, O_NE, O_SEQ, O_SNE, O_LT, O_GT, O_LE, O_GE, O_IN, O_INSTOF, O_SHL,
  O_SHR, O_USHR, O_ADD, O_SUB, O_MUL, O_DIV, O_MOD, O_POW, O_ASG, O_ANULLISH, O_AOR, O_AAND,
  O_ABOR, O_AXOR, O_ABAND, O_ASHL, O_ASHR, O_AUSHR, O_AADD, O_ASUB, O_AMUL, O_ADIV, O_AMOD,
  O_APOW, O_NOT, O_TILDE, O_TYPEOF, O_VOID, O_DELETE, O_INC, O_DEC, O_POS, O_NEG, K_BREAK,
  K_CASE, K_CATCH, K_CLASS, K_CONST, K_CONTINUE, K_DEBUGGER, K_DEFAULT, K_DO, K_ELSE, K_EXPORT,
  K_EXTENDS, K_FALSE, K_FINALLY, K_FOR, K_FUNCTION, K_IF, K_IMPORT, K_NEW, K_NULL, K_RETURN,
  K_SUPER, K_SWITCH, K_THIS, K_THROW, K_TRUE, K_TRY, K_VAR, K_WHILE, K_WITH, K_ENUM, T_COUNT
}

strings OPS[T_COUNT] {
  O_NULLISH: "??", O_OR: "||", O_AND: "&&", O_BOR: "|", O_XOR: "^", O_BAND: "&", O_EQ: "==",
  O_NE: "!=", O_SEQ: "===", O_SNE: "!==", O_LT: "<", O_GT: ">", O_LE: "<=", O_GE: ">=",
  O_IN: "in", O_INSTOF: "instanceof", O_SHL: "<<", O_SHR: ">>", O_USHR: ">>>", O_ADD: "+",
  O_SUB: "-", O_MUL: "*", O_DIV: "/", O_MOD: "%", O_POW: "**", O_ASG: "=", O_ANULLISH: "??=",
  O_AOR: "||=", O_AAND: "&&=", O_ABOR: "|=", O_AXOR: "^=", O_ABAND: "&=", O_ASHL: "<<=",
  O_ASHR: ">>=", O_AUSHR: ">>>=", O_AADD: "+=", O_ASUB: "-=", O_AMUL: "*=", O_ADIV: "/=",
  O_AMOD: "%=", O_APOW: "**=", O_NOT: "!", O_TILDE: "~", O_TYPEOF: "typeof", O_VOID: "void",
  O_DELETE: "delete", O_INC: "++", O_DEC: "--", O_POS: "+", O_NEG: "-", K_BREAK: "break",
  K_CASE: "case", K_CATCH: "catch", K_CLASS: "class", K_CONST: "const", K_CONTINUE: "continue",
  K_DEBUGGER: "debugger", K_DEFAULT: "default", K_DO: "do", K_ELSE: "else", K_EXPORT: "export",
  K_EXTENDS: "extends", K_FALSE: "false", K_FINALLY: "finally", K_FOR: "for",
  K_FUNCTION: "function", K_IF: "if", K_IMPORT: "import", K_NEW: "new", K_NULL: "null",
  K_RETURN: "return", K_SUPER: "super", K_SWITCH: "switch", K_THIS: "this", K_THROW: "throw",
  K_TRUE: "true", K_TRY: "try", K_VAR: "var", K_WHILE: "while", K_WITH: "with", K_ENUM: "enum"
}

enum {
  P_LOW, P_COMMA, P_SPREAD, P_YIELD, P_ASSIGN, P_COND, P_NULLISH, P_OR, P_AND, P_BOR, P_XOR,
  P_BAND, P_EQ, P_CMP, P_SHIFT, P_ADD, P_MUL, P_EXP, P_PREFIX, P_POSTFIX, P_NEW, P_CALL
}

bytes PREC[T_COUNT] {
  O_NULLISH: P_NULLISH, O_OR: P_OR, O_AND: P_AND, O_BOR: P_BOR, O_XOR: P_XOR, O_BAND: P_BAND,
  O_EQ: P_EQ, O_NE: P_EQ, O_SEQ: P_EQ, O_SNE: P_EQ, O_LT: P_CMP, O_GT: P_CMP, O_LE: P_CMP,
  O_GE: P_CMP, O_IN: P_CMP, O_INSTOF: P_CMP, O_SHL: P_SHIFT, O_SHR: P_SHIFT, O_USHR: P_SHIFT,
  O_ADD: P_ADD, O_SUB: P_ADD, O_MUL: P_MUL, O_DIV: P_MUL, O_MOD: P_MUL, O_POW: P_EXP
}

enum {
  N_NONE, ID, NUM, BIG, STR, REGEX, TPL, TQ, THIS, SUPER, NUL, TRU, FAL, UNDEF, INF, META, ARR,
  HOLE, OBJ, PROP, FN, CLASS, UNARY, POSTFIX, BIN, ASSIGN, COND, CALL, NEW, DOT, INDEX, SEQ,
  SPREAD, YIELD, AWAIT, IMPCALL, PRIV, EXPR, VAR, DECL, FDECL, CDECL, RETURN, IF, FOR, FORIN,
  DOWHILE, BREAK, CONTINUE, THROW, TRY, SWITCH, CASE, LABEL, BLOCK, EMPTY, DEBUGGER, WITH,
  DIRECTIVE, IMPORT, EXPNAMED, EXPALL, EXPDECL, EXPDEF, SPEC, N_COUNT
}

bytes KID[N_COUNT] {
  TPL: 0x06, ARR: 2, OBJ: 2, PROP: 0x05, FN: 0x29, CLASS: 0x25, UNARY: 1, POSTFIX: 1,
  BIN: 0x05, ASSIGN: 0x05, COND: 0x15, CALL: 0x09, NEW: 0x09, DOT: 1, INDEX: 0x05, SEQ: 2,
  SPREAD: 1, YIELD: 1, AWAIT: 1, IMPCALL: 2, EXPR: 1, VAR: 2, DECL: 0x05, FDECL: 1, CDECL: 1,
  RETURN: 1, IF: 0x15, FOR: 0x55, FORIN: 0x45, DOWHILE: 0x05, THROW: 1, TRY: 0x55,
  SWITCH: 0x09, CASE: 0x09, LABEL: 1, BLOCK: 2, WITH: 0x05, IMPORT: 0x25, EXPNAMED: 2,
  EXPDECL: 1, EXPDEF: 1, SPEC: 1
}

const F_PAREN = 1;
const F_OPT = 2;
const F_CHAIN = 4;
const F_COMPUTED = 8;
const F_STATIC = 16;
const F_ARROW = 32;
const F_ASYNC = 64;
const F_GEN = 128;
const F_DECL = 256;
const F_IDENT = 512;
const F_SHORT = 1024;
const F_PAT = 2048;
const F_PURE = 4096;
const F_CATCH = 8192;
const F_METHOD = 16384;
const F_NS = 32768;

enum {
  M_INIT, M_METHOD, M_GET, M_SET, M_FIELD, M_SBLOCK
}

const HB = 14;
const HMASK = 16383;

region ATAB[65536];
region USED[65536];

global usedBuckets: i32 = 0;

region HIST[1024];
region CC[256];
region VS[4194304];
region LXRING[1024];

global heapTop: ptr = 0;
global heapEnd: i32 = 0;
global source: ptr = 0;
global sourceEnd: ptr = 0;
global errorOffset: i32 = 0;
global errorMessage: i32 = 0;

fn fail(message: i32, at: i32) {
  errorMessage = message;
  errorOffset = at - source;
  trap;
}

fn reserve(end: i32) {
  let pages: i32;

  if (end <=u heapEnd) return;
  pages = end - heapEnd + 65535 >>> 16;
  if (memory.grow(pages + (heapEnd >>> 18)) == -1) {
    if (memory.grow(pages) == -1) {
      fail("out of memory", source);
    }
  }
  heapEnd = memory.size() << 16;
}

fn alloc(size: i32) -> ptr {
  let address: i32 = heapTop;
  heapTop = address + size + 7 & -8;
  if (heapTop >u heapEnd) {
    reserve(heapTop);
  }
  return address;
}

fn zalloc(size: i32) -> ptr {
  let address: i32, cursorPos: i32, end: i32;

  address = alloc(size);
  end = address + (size + 7 & -8);
  if (size >u 64) {
    memory.fill(address, 0, end - address);
  } else {
    cursorPos = address;
    loop {
      if (cursorPos >=u end) break;
      store64(cursorPos, 0n);
      cursorPos = cursorPos + 8;
    }
  }
  return address;
}

fn equalBytes(left: i32, right: i32, length: i32) -> i32 {
  if (length <u 4) {
    if (!length) return 1;
    if (length == 1) return byteAt(left) == byteAt(right);
    length = length - 1;
    return (load16(left) == load16(right)) & (byteAt(left + length) == byteAt(right + length));
  }
  if (length <u 8) {
    length = length - 4;
    return (load32(left) == load32(right)) & (load32(left + length) == load32(right + length));
  }
  length = length - 8;
  loop {
    if (length <= 0) break;
    if (load64(left) != load64(right)) return 0;
    left = left + 8;
    right = right + 8;
    length = length - 8;
  }
  return load64(left + length) == load64(right + length);
}

fn hashStep(hash: i32, byte: i32) -> i32 {
  hash = (hash + byte) * 0x9E3779B1;
  return hash ^ hash >>> 15;
}

fn hashBytes(start: i32, length: i32) -> i32 {
  let hash: i32;

  while (length) {
    hash = hashStep(hash, load8(start));
    start = start + 1;
    length = length - 1;
  }
  return hash;
}

fn bucket(hash: i32) -> i32 {
  return ATAB + (((hash ^ hash >>> HB) & HMASK) << 2);
}

fn intern(start: i32, length: i32, hash: i32) -> Atom {
  let slot: i32, atom: Atom;

  slot = bucket(hash);
  atom = load32(slot);
  while (atom) {
    if ((atom.hash == hash) & (atom.length == length)) {
      if (equalBytes(atom.s, start, length)) return atom;
    }
    atom = atom.next;
  }
  if (!load32(slot)) {
    store32(usedBuckets << 2, slot, USED);
    usedBuckets = usedBuckets + 1;
  }
  atom = zalloc(sizeof(Atom));
  atom.next = load32(slot);
  store32(slot, atom);
  atom.s = start;
  atom.length = length;
  atom.hash = hash;
  return atom;
}

fn internBytes(start: i32, length: i32) -> Atom {
  return intern(start, length, hashBytes(start, length));
}

fn findAtom(start: i32, length: i32) -> Atom {
  let hash: i32, atom: Atom;

  hash = hashBytes(start, length);
  atom = load32(bucket(hash));
  while (atom) {
    if ((atom.hash == hash) & (atom.length == length)) {
      if (equalBytes(atom.s, start, length)) return atom;
    }
    atom = atom.next;
  }
  return 0;
}

fn stringLength(start: i32) -> i32 {
  let length: i32;

  loop {
    if (!load8(start + length)) break;
    length = length + 1;
  }
  return length;
}

fn internString(start: i32) -> Atom {
  return internBytes(start, stringLength(start));
}

fn createNode(type: i32) -> Node {
  let node: Node = alloc(sizeof(Node));
  store64(node, extendU(type));
  store64(node, 0n, Node.a);
  store64(node, 0n, Node.c);
  store64(node, 0n, Node.x);
  return node;
}

fn unaryNode(type: i32, child: i32) -> Node {
  let node: Node = createNode(type);
  node.a = child;
  return node;
}

fn binaryNode(type: i32, op: i32, left: i32, right: i32) -> Node {
  let node: Node = createNode(type);
  node.op = op;
  node.a = left;
  node.b = right;
  return node;
}

fn textNode(type: i32, start: i32, length: i32) -> Node {
  let node: Node = createNode(type);
  node.x = start;
  node.y = length;
  return node;
}

fn addFlags(node: Node, flags: i32) {
  node.flags = node.flags | flags;
}

fn hasFlag(node: Node, flag: i32) -> i32 {
  return (node.flags & flag) != 0;
}

fn symbolOf(node: Node) -> Symbol {
  return node.a;
}

fn newList() -> List {
  let list: List = alloc(sizeof(List));
  list.head = 0;
  list.tail = list;
  return list;
}

fn append(list: List, node: i32) {
  store32(list.tail, node);
  list.tail = node + Node.next;
}

fn tailOf(node: Node) -> Node {
  while (node.next) {
    node = node.next;
  }
  return node;
}
