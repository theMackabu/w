flags Option { NoMangle, NoCompress, NoLicense, TopLevel }

enum Body { Other, Function, Loop }

global outputStart = 0;
global outputLength = 0;

fn init(base: i32) {
  let token: i32;
  let start: ptr;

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

  for (; token <u Tok.count; token++) {
    start = load32(token << 2, Tok.text);

    if (start && (charClass(byteAt(start)) & 1)) {
      internString(start).keyword = token;
    }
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
  let end: ptr = "await yield let static implements interface package private protected public eval arguments undefined NaN Infinity async of get set #constructor ";

  start = end;

  for (; byteAt(end); end++) {
    if (byteAt(end) == ' ') {
      internBytes(start, end - start).reserved = 1;
      start = end + 1;
    }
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
  let strict: i32;
  let context: FunctionContext;
  let statements: Node;
  let start: ptr;
  let previous: Node;
  let current: Node;
  let entry: License;

  sourceEnd = source + length;
  store64(sourceEnd, 0n);
  let base: ptr = heapTop;

  do {
    init(base);
    cursor = source;

    if ((byteAt(source) == 0xEF) & (load8(source, 1) == 0xBB) & (load8(source, 2) == 0xBF)) {
      cursor += 3;
    }

    if ((byteAt(cursor) == '#') & (load8(cursor, 1) == '!')) {
      unicodeLineBreak = 0;
      let byte: i32;

      loop {
        byte = byteAt(cursor);

        if (!byte | ((byte == '\n') | (byte == '\r'))) break;
        if (byte == 0xE2 && unicodeSpace(cursor) && unicodeLineBreak) break;

        cursor++;
      }
    }

    start = cursor;
    context = pushFunction(0);
    context.strict = strict;
    nextToken();
    statements = parseStatements();

    if (!isToken(Tok.Eof)) {
      unexpected();
    }

    popFunction();

    if ((isModule & !strict) && annexB) {
      strict = 1;
      continue;
    }
  }

  keepTopLevel = !isModule & !(options & Option.TopLevel);
  let top: Scope = pushScope(1);

  functionScope = top;
  declareSymbols(context.vars);
  declareSymbols(context.top.declarations);
  bindList(statements);
  popScope();

  for (current = statements; current; current = current.next) {
    if (current.type != Kind.Directive) break;

    if (isModule & (current.y == 12)) {
      if (previous) {
        previous.next = current.next;
      } else {
        statements = current.next;
      }
    } else {
      previous = current;
    }
  }

  if (!(options & Option.NoCompress)) {
    let rest = compressStatements(current, Body.Other);

    if (previous) {
      previous.next = rest;
    } else {
      statements = rest;
    }
  }

  rename(top, !(options & Option.NoMangle));
  let estimate = length * 3 + 65536;

  for (entry = load32(LEGAL); entry; entry = entry.next) {
    estimate += entry.length + 2;
  }

  reserve(heapTop + estimate + 65536);
  outputStart = heapTop + 16;
  output = outputStart;
  heapTop += estimate + 32;
  store16(output - 2, 0x0a0a);

  if (start >u source && load8(start - 1) != 0xBF) {
    let startOfLine: ptr = select(source, source + 3, byteAt(source) == '#');

    printBytes(startOfLine, start - startOfLine);
    printByte('\n');
  }

  printStatements(statements);
  printSemicolon();

  if (!(options & Option.NoLicense)) {
    for (entry = load32(LEGAL); entry; entry = entry.next) {
      printByte('\n');
      printBytes(entry.s, entry.length);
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
