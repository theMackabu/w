global cursor: ptr;
global tokenStart = 0;
global previousEnd = 0;
global tokenType = 0;
global lineBreak = 0;
global escaped = 0;
global pureHint = 0;
global tokenAtom: Atom;
global literalStart = 0;
global literalLength = 0;
global lookaheadIndex = 0;
global licenseTail = 0;

region LEGAL[16];

global unicodeLineBreak = 0;
global escapeEnd = 0;
global A_async: Atom;
global A_await: Atom;
global A_yield: Atom;
global A_let: Atom;
global A_of: Atom;
global A_get: Atom;
global A_set: Atom;
global A_static: Atom;
global A_from: Atom;
global A_as: Atom;
global A_eval: Atom;
global A_arguments: Atom;
global A_undefined: Atom;
global A_Infinity: Atom;
global A_target: Atom;
global A_meta: Atom;
global A_assert: Atom;

fn saveToken() -> Token {
  let saved: Token = LXRING + (lookaheadIndex & 15) * sizeof(Token);

  lookaheadIndex++;
  saved.cp = cursor;
  saved.pos = tokenStart;
  saved.end = previousEnd;
  saved.tt = tokenType;
  saved.nl = lineBreak;
  saved.esc = escaped;
  saved.pure = pureHint;
  saved.atom = tokenAtom;
  saved.s = literalStart;
  saved.length = literalLength;

  return saved;
}

fn restoreToken(saved: Token) {
  cursor = saved.cp;
  tokenStart = saved.pos;
  previousEnd = saved.end;
  tokenType = saved.tt;
  lineBreak = saved.nl;
  escaped = saved.esc;
  pureHint = saved.pure;
  tokenAtom = saved.atom;
  literalStart = saved.s;
  literalLength = saved.length;
}

fn charClass(byte: i32) = load8(byte, CC);

fn isDigit(byte: i32) = (charClass(byte) & 2) != 0;

fn countByte(byte: i32) {
  let counter = HIST + (byte << 2);

  store32(counter, load32(counter) + 1);
}

fn byteAt(address: i32) = load8(address);

fn hexValue(byte: i32) -> i32 {
  if (byte - '0' <u 10) return byte - '0';

  byte |= 32;

  if (byte - 'a' <u 6) return byte - 'a' + 10;
  return -1;
}

fn writeUtf8(dest: i32, codePoint: i32) -> i32 {
  if (codePoint <u 0x80) {
    store8(dest, codePoint);
    return dest + 1;
  }

  if (codePoint <u 0x800) {
    store8(dest, 0xC0 | codePoint >>> 6);
    store8(dest, 0x80 | (codePoint & 63), 1);
    return dest + 2;
  }

  if (codePoint <u 0x10000) {
    store8(dest, 0xE0 | codePoint >>> 12);
    store8(dest, 0x80 | (codePoint >>> 6 & 63), 1);
    store8(dest, 0x80 | (codePoint & 63), 2);
    return dest + 3;
  }

  store8(dest, 0xF0 | codePoint >>> 18);
  store8(dest, 0x80 | (codePoint >>> 12 & 63), 1);
  store8(dest, 0x80 | (codePoint >>> 6 & 63), 2);
  store8(dest, 0x80 | (codePoint & 63), 3);
  return dest + 4;
}

fn unicodeEscape(pos: i32) -> i32 {
  let codePoint: i32;
  let digit: i32;
  let i: i32;

  if (byteAt(pos) == '{') {
    pos++;

    for (; byteAt(pos) != '}'; pos++) {
      digit = hexValue(byteAt(pos));

      if ((digit < 0) | (codePoint >u 0x10FFFF)) {
        fail("bad unicode escape", pos);
      }

      codePoint = (codePoint << 4) + digit;
    }

    pos++;
  } else {
    do {
      digit = hexValue(byteAt(pos));

      if (digit < 0) {
        fail("bad unicode escape", pos);
      }

      codePoint = (codePoint << 4) + digit;
      pos++;
      i++;

      if (i <u 4) continue;
    }
  }

  escapeEnd = pos;

  return codePoint;
}

fn unicodeSpace(pos: i32) -> i32 {
  let first = byteAt(pos);
  let second = load8(pos, 1);

  if ((first == 0xC2) & (second == 0xA0)) return 2;

  let third = load8(pos, 2);

  if ((first == 0xEF) & ((second == 0xBB) & (third == 0xBF))) return 3;

  if ((first == 0xE2) & (second == 0x80)) {
    if ((third == 0xA8) | (third == 0xA9)) {
      unicodeLineBreak = 1;
      return 3;
    }

    if ((third <=u 0x8A) | (third == 0xAF)) return 3;
  }

  if (
    ((first == 0xE2) & ((second == 0x81) & (third == 0x9F))) |
      ((first == 0xE3) & ((second == 0x80) & (third == 0x80))) |
      ((first == 0xE1) & ((second == 0x9A) & (third == 0x80)))
  ) {
    return 3;
  }

  return 0;
}

fn contains(start: i32, length: i32, needle: i32) -> i32 {
  let needleLength = stringLength(needle);
  let i: i32;

  for (; i + needleLength <=u length; i++) {
    if (byteAt(start + i) == byteAt(needle) && equalBytes(start + i, needle, needleLength)) {
      return 1;
    }
  }

  return 0;
}

fn scanComment(start: i32, end: i32) {
  let length = end - start;
  let hasMarker: i32;

  for (let i = 2; i <u length; i++) {
    let byte = byteAt(start + i);

    if ((byte == '@') | (byte == '#')) {
      hasMarker = 1;
      break;
    }
  }

  if (hasMarker && length <u 40 && contains(start, length, "__PURE__")) {
    pureHint = 1;
  }

  if (
    ((load8(start, 2) == '!') |
      (hasMarker ? contains(start, length, "@license") | contains(start, length, "@preserve") :
      0)) && length >u 2
  ) {
    let license: License = zalloc(sizeof(License));

    license.s = start;
    license.length = length;
    store32(licenseTail, license);
    licenseTail = license + License.next;
  }
}

fn writeByte(dest: i32, byte: i32) -> i32 {
  store8(dest, byte);
  return dest + 1;
}

fn writeDigits(dest: i32, digits: i32, count: i32, exponent: i32) -> i32 {
  let places = 0 - exponent;
  let magnitude: i32;
  let divisor: i32;

  if ((exponent >= 0) & (exponent <= 2)) {
    memory.copy(dest, digits, count);
    dest += count;

    for (; exponent; exponent--) {
      dest = writeByte(dest, '0');
    }

    return dest;
  }

  if ((exponent < 0) & (places < count)) {
    memory.copy(dest, digits, count + exponent);
    dest += count + exponent;
    dest = writeByte(dest, '.');
    memory.copy(dest, digits + (count + exponent), places);
    return dest + places;
  }

  if ((exponent < 0) & (1 + places <= count + 2 + (places > 9) + (places > 99))) {
    dest = writeByte(dest, '.');

    for (let i = count; i < places; i++) {
      dest = writeByte(dest, '0');
    }

    memory.copy(dest, digits, count);
    return dest + count;
  }

  memory.copy(dest, digits, count);
  dest += count;
  dest = writeByte(dest, 'e');

  if (exponent < 0) {
    dest = writeByte(dest, '-');
    magnitude = places;
  } else {
    magnitude = exponent;
  }

  for (divisor = 1000000000; divisor >u magnitude; divisor /u= 10) {
    if (divisor == 1) break;
  }

  loop {
    dest = writeByte(dest, '0' + magnitude /u divisor %u 10);

    if (divisor == 1) break;

    divisor /u= 10;
  }

  return dest;
}

fn normalizeDecimal(dest: i32, pos: i32, end: i32) -> i32 {
  let digits = alloc(end - pos + 1);
  let count: i32;
  let exponent: i32;
  let hasDot: i32;
  let power: i32;

  loop digits {
    if (pos >=u end) break;

    let byte = byteAt(pos);

    block {
      if (byte == '_') break;

      if (byte == '.') {
        hasDot = 1;
        break;
      }

      if ((byte | 32) == 'e') {
        pos++;
        let negative = 1;

        if (byteAt(pos) == '-') {
          negative = -1;
          pos++;
        } else if (byteAt(pos) == '+') {
          pos++;
        }

        for (; pos <u end; pos++) {
          if ((byteAt(pos) != '_') & (power < 1000000)) {
            power = power * 10 + (byteAt(pos) - '0');
          }
        }

        exponent += negative * power;
        break digits;
      }

      if (hasDot) {
        exponent--;
      }

      if (count | (byte != '0')) {
        store8(digits + count, byte);
        count++;
      }
    }

    pos++;
  }

  if (!count) return writeByte(dest, '0');

  while (count > 1) {
    if (byteAt(digits + (count - 1)) != '0') break;

    count--;
    exponent++;
  }

  return writeDigits(dest, digits, count, exponent);
}

fn integerNode(value: i64) -> Node {
  let buffer = alloc(24);
  let offset = 24;
  let magnitude = select(0n - value, value, value < 0n);

  do {
    offset--;
    store8(buffer + offset, '0' + wrap(magnitude %u 10n));
    magnitude /u= 10n;

    if (magnitude != 0n) continue;
  }

  let dest = alloc(28);
  let end = normalizeDecimal(dest, buffer + offset, buffer + 24);
  let literal = textNode(Kind.Number, dest, end - dest);

  if (value < 0n) {
    let negative = unaryNode(Kind.Unary, literal);

    negative.op = Tok.Negative;
    return negative;
  }

  return literal;
}

fn stripSeparators(pos: i32, end: i32) {
  let dest = alloc(end - pos);
  let start = dest;

  for (; pos <u end; pos++) {
    if (byteAt(pos) != '_') {
      dest = writeByte(dest, byteAt(pos));
    }
  }

  literalStart = start;
  literalLength = dest - start;
}

fn setDecimal(start: i32, end: i32) {
  let buffer = alloc(end - start + 12);

  literalStart = buffer;
  literalLength = normalizeDecimal(buffer, start, end) - buffer;
}

fn isDigitOrSeparator(byte: i32) = isDigit(byte) | (byte == '_');

fn scanNumber() -> void {
  let base: i32;
  let legacy: i32;
  let pos: i32;
  let value: i64;
  let tooLarge: i32;
  let byte: i32;
  let start = tokenStart;
  let plain = 1;

  tokenType = Tok.Number;
  let prefix = load8(start, 1) | 32;

  if (
    (byteAt(start) == '0') &
      ((prefix == 'x') | (prefix == 'o') | ((prefix == 'b') | isDigit(load8(start, 1))))
  ) {
    if (prefix == 'x') {
      base = 16;
    } else if (prefix == 'o') {
      base = 8;
    } else if (prefix == 'b') {
      base = 2;
    } else {
      base = 8;
      legacy = 1;

      for (pos = start; isDigit(byteAt(pos)); pos++) {
        if (byteAt(pos) >u '7') {
          base = 10;
        }
      }
    }

    pos = start + 2 - legacy;

    if (base == 10) {
      loop {
        byte = byteAt(pos);

        if (!(isDigit(byte) | (byte == '.'))) break;

        pos++;
      }
    } else {
      loop {
        byte = byteAt(pos);
        let digit = hexValue(byte);

        if (!((byte == '_') | ((digit >= 0) & (digit < base)))) break;

        if (byte != '_') {
          if (value >>> 49n != 0n) {
            tooLarge = 1;
          }

          value = value * extendU(base) + extendU(digit);
        }

        pos++;
      }
    }

    cursor = pos;

    if (byteAt(pos) == 'n') {
      cursor++;
      tokenType = Tok.BigInt;
    } else {
      if (base == 10) return setDecimal(start, pos);

      if (!tooLarge) {
        let literal = integerNode(value);

        literalStart = literal.x;
        literalLength = literal.y;

        return;
      }
    }

    if (legacy) {
      literalStart = start;
      literalLength = pos - start;
      return;
    }

    return stripSeparators(start, cursor);
  }

  pos = start;

  loop {
    byte = byteAt(pos);

    if (!isDigitOrSeparator(byte)) break;

    if (byte == '_') {
      plain = 0;
    }

    pos++;
  }

  if (byteAt(pos) == 'n') {
    cursor = pos + 1;
    tokenType = Tok.BigInt;
    literalStart = start;
    literalLength = cursor - start;

    if (!plain) {
      stripSeparators(start, cursor);
    }

    return;
  }

  if (byteAt(pos) == '.') {
    plain = 0;
    pos++;

    while (isDigitOrSeparator(byteAt(pos))) {
      pos++;
    }
  }

  if ((byteAt(pos) | 32) == 'e') {
    plain = 0;
    pos++;

    if ((byteAt(pos) == '+') | (byteAt(pos) == '-')) {
      pos++;
    }

    while (isDigitOrSeparator(byteAt(pos))) {
      pos++;
    }
  }

  cursor = pos;
  byte = byteAt(pos);

  if ((charClass(byte) & 1) && !((byte >=u 0x80) & (unicodeSpace(pos) != 0))) {
    fail("identifier directly after number", pos);
  }

  if (plain & ((load8(pos - 1) != '0') | (pos - start < 3))) {
    literalStart = start;
    literalLength = pos - start;
  } else {
    setDecimal(start, pos);
  }
}
