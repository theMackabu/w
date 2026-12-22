const OPT_NOMANGLE = 1;
const OPT_NOCOMPRESS = 2;
const OPT_NOLICENSE = 4;
const OPT_TOPLEVEL = 8;

enum {
  S_OTHER, S_FN, S_LOOP
}

global outputStart: i32 = 0;
global outputLength: i32 = 0;

fn init(base: i32) {
  let token: i32, start: ptr, end: ptr;

  heapTop = base;
  usedBuckets = 0;
  memory.fill(ATAB, 0, 65536);
  memory.fill(HIST, 0, 1024);
  memory.fill(CC, 0, 256);
  memory.fill(CC + 'a', 1, 26);
  memory.fill(CC + 'A', 1, 26);
  store8('_', 1, CC);
  store8('$', 1, CC);
  memory.fill(CC + '0', 2, 10);
  memory.fill(CC + 128, 1, 128);
  loop {
    if (token >=u T_COUNT) break;
    start = load32(token << 2, OPS);
    if (start) {
      if (charClass(byteAt(start)) & 1) {
        internString(start).keyword = token;
      }
    }
    token = token + 1;
  }
  A_async = internString("async");
  A_await = internString("await");
  A_yield = internString("yield");
  A_let = internString("let");
  A_of = internString("of");
  A_get = internString("get");
  A_set = internString("set");
  A_static = internString("static");
  A_from = internString("from");
  A_as = internString("as");
  A_eval = internString("eval");
  A_arguments = internString("arguments");
  A_undefined = internString("undefined");
  A_Infinity = internString("Infinity");
  A_target = internString("target");
  A_meta = internString("meta");
  discard internString("__proto__");
  discard internString("constructor");
  end = "await yield let static implements interface package private protected public eval arguments undefined NaN Infinity async of get set #constructor ";
  start = end;
  while (byteAt(end)) {
    if (byteAt(end) == ' ') {
      internBytes(start, end - start).reserved = 1;
      start = end + 1;
    }
    end = end + 1;
  }
  A_assert = internString("assert");
  store32(LEGAL, 0);
  licenseTail = LEGAL;
  fnContext = 0;
  currentBlock = 0;
  noIn = 0;
  isModule = 0;
  annexB = 0;
  scope = 0;
  functionScope = 0;
  labels = 0;
  withDepth = 0;
  stackTop = 0;
  slotCount = 0;
  privateSlotCount = 0;
  pendingSemi = 0;
  inFor = 0;
  regexEnd = 0;
  statementStart = 0;
  arrowStart = 0;
  exportStart = 0;
  errorMessage = 0;
}

export fn prepare(capacity: i32) -> ptr {
  heapEnd = memory.size() << 16;
  heapTop = heap_base + 7 & -8;
  source = alloc(capacity + 16);
  return source;
}

export fn minify(length: i32, options: i32) -> ptr {
  let base: ptr, strict: i32, context: FunctionContext, statements: Node, start: ptr;
  let top: Scope, previous: Node, current: Node, rest: Node;
  let estimate: i32, entry: License, startOfLine: ptr;

  sourceEnd = source + length;
  store64(sourceEnd, 0n);
  base = heapTop;

  do {
    init(base);
    cursor = source;
    if ((byteAt(source) == 0xEF) & (load8(source, 1) == 0xBB) & (load8(source, 2) == 0xBF)) {
      cursor = cursor + 3;
    }
    if ((byteAt(cursor) == '#') & (load8(cursor, 1) == '!')) {
      unicodeLineBreak = 0;
      let byte: i32;
      loop {
        byte = byteAt(cursor);
        if (!byte | ((byte == '\n') | (byte == '\r'))) break;
        if (byte == 0xE2) {
          if (unicodeSpace(cursor)) {
            if (unicodeLineBreak) break;
          }
        }
        cursor = cursor + 1;
      }
    }
    start = cursor;
    context = pushFunction(0);
    context.strict = strict;
    nextToken();
    statements = parseStatements();
    if (!isToken(T_EOF)) {
      unexpected();
    }
    popFunction();
    if (isModule & !strict) {
      if (annexB) {
        strict = 1;
        continue;
      }
    }
  }

  keepTopLevel = !isModule & !(options & OPT_TOPLEVEL);
  top = pushScope(1);
  functionScope = top;
  declareSymbols(context.vars);
  declareSymbols(context.top.declarations);
  bindList(statements);
  popScope();

  current = statements;
  while (current) {
    if (current.type != DIRECTIVE) break;
    if (isModule & (current.y == 12)) {
      if (previous) {
        previous.next = current.next;
      } else {
        statements = current.next;
      }
    } else {
      previous = current;
    }
    current = current.next;
  }

  if (!(options & OPT_NOCOMPRESS)) {
    rest = compressStatements(current, S_OTHER);
    if (previous) {
      previous.next = rest;
    } else {
      statements = rest;
    }
  }
  rename(top, !(options & OPT_NOMANGLE));

  estimate = length * 3 + 65536;
  entry = load32(LEGAL);
  while (entry) {
    estimate = estimate + (entry.length + 2);
    entry = entry.next;
  }
  reserve(heapTop + estimate + 65536);
  outputStart = heapTop + 16;
  output = outputStart;
  heapTop = heapTop + (estimate + 32);
  store16(output - 2, 0x0a0a);

  if (start >u source) {
    if (load8(start - 1) != 0xBF) {
      startOfLine = select(source, source + 3, byteAt(source) == '#');
      printBytes(startOfLine, start - startOfLine);
      printByte('\n');
    }
  }
  printStatements(statements);
  printSemicolon();

  if (!(options & OPT_NOLICENSE)) {
    entry = load32(LEGAL);
    while (entry) {
      printByte('\n');
      printBytes(entry.s, entry.length);
      entry = entry.next;
    }
  }
  printByte('\n');
  outputLength = output - outputStart;
  return outputStart;
}

export fn outlen() -> i32 {
  return outputLength;
}

export fn error() -> ptr {
  return errorMessage;
}

export fn errat() -> i32 {
  return errorOffset;
}
