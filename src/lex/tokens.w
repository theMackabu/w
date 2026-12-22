fn scanString(quote: i32) {
  let byte: i32;
  let codePoint: i32;
  let pos = tokenStart + 1;

  tokenType = Tok.String;

  loop {
    byte = byteAt(pos);

    if (byte == quote) {
      literalStart = tokenStart + 1;
      literalLength = pos - literalStart;
      cursor = pos + 1;

      return;
    }

    countByte(byte);

    if (byte == '\\') break;

    if ((byte == '\n') | (byte == '\r') | (!byte & (pos >=u sourceEnd))) {
      fail("unterminated string", tokenStart);
    }

    pos++;
  }

  let end = pos;

  loop {
    byte = byteAt(end);

    if (byte == quote) break;

    if (byte == '\\') {
      end++;

      if ((byteAt(end) == '\r') & (load8(end, 1) == '\n')) {
        end++;
      }
    } else if ((byte == '\n') | (byte == '\r')) {
      fail("unterminated string", tokenStart);
    }

    if (end >=u sourceEnd) {
      fail("unterminated string", tokenStart);
    }

    end++;
  }

  let prefixLength = pos - tokenStart - 1;
  let dest = alloc(end - tokenStart);
  let start = dest;

  memory.copy(dest, tokenStart + 1, prefixLength);
  dest += prefixLength;

  while (pos <u end) {
    byte = byteAt(pos);

    if (byte != '\\') {
      countByte(byte);
      dest = writeByte(dest, byte);
      pos++;
      continue;
    }

    byte = load8(pos, 1);
    pos += 2;

    block {
      if (byte == 'n') {
        dest = writeByte(dest, 10);
        break;
      }

      if (byte == 't') {
        dest = writeByte(dest, 9);
        break;
      }

      if (byte == 'r') {
        dest = writeByte(dest, 13);
        break;
      }

      if (byte == 'b') {
        dest = writeByte(dest, 8);
        break;
      }

      if (byte == 'v') {
        dest = writeByte(dest, 11);
        break;
      }

      if (byte == 'f') {
        dest = writeByte(dest, 12);
        break;
      }

      if (byte == '\r') {
        if (byteAt(pos) == '\n') {
          pos++;
        }
        break;
      }

      if (byte == '\n') break;

      if (byte == 'x') {
        let high = hexValue(byteAt(pos));
        let low = hexValue(load8(pos, 1));

        if ((high < 0) | (low < 0)) {
          fail("bad hex escape", pos);
        }

        dest = writeUtf8(dest, (high << 4) + low);
        pos += 2;
        break;
      }

      if (byte == 'u') {
        codePoint = unicodeEscape(pos);
        pos = escapeEnd;

        if ((codePoint >>> 10 == 0x36) & ((byteAt(pos) == '\\') & (load8(pos, 1) == 'u'))) {
          let second = unicodeEscape(pos + 2);
          let afterEscape = escapeEnd;

          if (second >>> 10 == 0x37) {
            codePoint = 0x10000 + ((codePoint & 1023) << 10) + (second & 1023);
            pos = afterEscape;
          }
        }

        dest = writeUtf8(dest, codePoint);
        break;
      }

      if (byte - '0' <u 8) {
        codePoint = byte - '0';

        if (byteAt(pos) - '0' <u 8) {
          codePoint = (codePoint << 3) + (byteAt(pos) - '0');
          pos++;

          if ((byte <u '4') & (byteAt(pos) - '0' <u 8)) {
            codePoint = (codePoint << 3) + (byteAt(pos) - '0');
            pos++;
          }
        }

        dest = writeUtf8(dest, codePoint);
        break;
      }

      if (
        byte == 0xE2 && ((byteAt(pos) == 0x80) & ((load8(pos, 1) == 0xA8) | (load8(pos, 1) == 0xA9)))
      ) {
        pos += 2;
        break;
      }

      dest = writeByte(dest, byte);
    }
  }

  literalStart = start;
  literalLength = dest - start;
  cursor = end + 1;
}

fn scanWord(privateName: i32) {
  let position = cursor;
  let hash: i32;
  let byte: i32;
  let seenBits: i32;

  escaped = 0;

  if (privateName) {
    hash = hashStep(0, '#');
    position++;
  }

  loop {
    byte = byteAt(position);

    if (!(charClass(byte) & 3)) break;

    seenBits |= byte;
    hash = hashStep(hash, byte);
    position++;
  }

  let start = cursor;

  if (byteAt(position) == '\\') {
    let scan = cursor;

    loop {
      byte = byteAt(scan);

      if (!((charClass(byte) & 3) | (byte == '\\') |
        ((byte == '{') | (byte == '}') | (byte == '#')))) break;

      scan++;
    }

    let dest = alloc(scan - start + 4);
    let decoded = dest;

    position = start;

    loop {
      byte = byteAt(position);

      if (!((charClass(byte) & 3) | (byte == '\\') | ((byte == '#') & (position == start)))) break;

      if (byte == '\\') {
        if (load8(position, 1) != 'u') {
          fail("bad identifier escape", position);
        }

        dest = writeUtf8(dest, unicodeEscape(position + 2));
        position = escapeEnd;
      } else {
        dest = writeByte(dest, byte);
        position++;
      }
    }

    cursor = position;
    escaped = 1;
    tokenAtom = internBytes(decoded, dest - decoded);
  } else {
    if (seenBits & 128) {
      for (let check = start; check <u position; check++) {
        if (byteAt(check) >=u 0x80 && unicodeSpace(check)) {
          position = check;
          hash = hashBytes(start, position - start);
          break;
        }
      }
    }

    cursor = position;
    tokenAtom = intern(start, position - start, hash);
  }

  if (privateName & (tokenAtom.length <u 2)) {
    fail("unexpected #", start);
  }

  tokenAtom.freq++;

  if (privateName) {
    tokenType = Tok.Private;
    return;
  }

  if ((tokenAtom.keyword != 0) & !escaped) {
    tokenType = tokenAtom.keyword;
  } else {
    tokenType = Tok.Id;
  }
}

enum Char {
  Invalid, End, Newline, Space, Slash, Quote, Single, At, Escape, Hash,
  Dot, Question, Equal, Bang, Plus, Minus, Star, Percent, Amp, Bar, Caret, Less, Greater,
}

bytes NCLS[128] {
  0: Char.End, 10: Char.Newline, 13: Char.Newline,
  32: Char.Space, 9: Char.Space, 11: Char.Space, 12: Char.Space,
  34: Char.Quote, 39: Char.Quote, 92: Char.Escape,
  '`': Char.Single, '{': Char.Single, '}': Char.Single, '(': Char.Single, ')': Char.Single,
  '[': Char.Single, ']': Char.Single, ';': Char.Single, ',': Char.Single, ':': Char.Single,
  '~': Char.Single, '/': Char.Slash,  '@': Char.At,     '#': Char.Hash,   '.': Char.Dot,
  '?': Char.Question, '=': Char.Equal, '!': Char.Bang, '+': Char.Plus, '-': Char.Minus,
  '*': Char.Star, '%': Char.Percent, '&': Char.Amp, '|': Char.Bar, '^': Char.Caret,
  '<': Char.Less, '>': Char.Greater
}

bytes ONE[128] {
  '`': Tok.Template, '{': Tok.LBrace, '}': Tok.RBrace, '(': Tok.LParen, ')': Tok.RParen,
  '[': Tok.LBracket, ']': Tok.RBracket, ';': Tok.Semi, ',': Tok.Comma, ':': Tok.Colon, '~': Tok.BitNot
}

fn setToken(token: Tok, next: i32) {
  tokenType = token;
  cursor = next;
}

fn nextToken() -> void {
  let position = cursor;
  let start: i32;

  previousEnd = position;
  lineBreak = 0;
  pureHint = 0;

  do {
    let byte = byteAt(position);

    if (byte == ' ') {
      do {
        position++;
        byte = byteAt(position);

        if (byte == ' ') continue;
      }
    }

    tokenStart = position;

    if (charClass(byte) & 1) {
      if (byte >=u 0x80) {
        unicodeLineBreak = 0;
        let spaceLength = unicodeSpace(position);

        if (spaceLength) {
          position += spaceLength;
          lineBreak |= unicodeLineBreak;
          continue;
        }
      }

      cursor = position;
      return scanWord(0);
    }

    if (charClass(byte) & 2) return scanNumber();

    let next = load8(position, 1);
    let third = load8(position, 2);

    switch (load8(byte, NCLS)) {
      case 0:
        return fail("unexpected character", position);
      case Char.End:
        if (position >=u sourceEnd) return setToken(Tok.Eof, position);
        return fail("unexpected NUL", position);
      case Char.Newline:
        lineBreak = 1;
        position++;
        continue;
      case Char.Space:
        position++;
        continue;
      case Char.Slash:
        if (next == '/') {
          start = position;
          position += 2;
          unicodeLineBreak = 0;

          loop {
            byte = byteAt(position);

            if ((byte == '\n') | (byte == '\r')) break;
            if (byte == 0xE2 && unicodeSpace(position) && unicodeLineBreak) break;
            if (!byte & (position >=u sourceEnd)) break;

            position++;
          }

          scanComment(start, position);
          continue;
        }

        if (next == '*') {
          start = position;
          position += 2;

          loop {
            byte = byteAt(position);

            if ((byte == '*') & (load8(position, 1) == '/')) break;
            if (
              (byte == '\n') | (byte == '\r') |
                ((byte == 0xE2) & (load8(position, 1) == 0x80) &
                ((load8(position, 2) == 0xA8) | (load8(position, 2) == 0xA9)))
            ) {
              lineBreak = 1;
            } else if (!byte & (position >=u sourceEnd)) {
              fail("unterminated comment", start);
            }

            position++;
          }

          position += 2;
          scanComment(start, position);
          continue;
        }

        if (next == '=') return setToken(Tok.DivAssign, position + 2);
        return setToken(Tok.Div, position + 1);
      case Char.Quote:
        return scanString(byte);
      case Char.Single:
        return setToken(load8(byte, ONE), position + 1);
      case Char.At:
        return fail("decorators are not supported", position);
      case Char.Escape:
        cursor = position;
        return scanWord(0);
      case Char.Hash:
        cursor = position;
        return scanWord(1);
      case Char.Dot:
        if (isDigit(next)) return scanNumber();
        if ((next == '.') & (third == '.')) return setToken(Tok.Ellipsis, position + 3);
        return setToken(Tok.Dot, position + 1);
      case Char.Question:
        if (next == '?') {
          if (third == '=') return setToken(Tok.NullishAssign, position + 3);
          return setToken(Tok.Nullish, position + 2);
        }

        if ((next == '.') & !isDigit(third)) return setToken(Tok.Optional, position + 2);
        return setToken(Tok.Question, position + 1);
      case Char.Equal:
        if (next == '=') {
          if (third == '=') return setToken(Tok.StrictEq, position + 3);
          return setToken(Tok.Eq, position + 2);
        }

        if (next == '>') return setToken(Tok.Arrow, position + 2);
        return setToken(Tok.Assign, position + 1);
      case Char.Bang:
        if (next == '=') {
          if (third == '=') return setToken(Tok.StrictNe, position + 3);
          return setToken(Tok.Ne, position + 2);
        }

        return setToken(Tok.Not, position + 1);
      case Char.Plus:
        if (next == '+') return setToken(Tok.Inc, position + 2);
        if (next == '=') return setToken(Tok.AddAssign, position + 2);
        return setToken(Tok.Add, position + 1);
      case Char.Minus:
        if (next == '-') return setToken(Tok.Dec, position + 2);
        if (next == '=') return setToken(Tok.SubAssign, position + 2);
        return setToken(Tok.Sub, position + 1);
      case Char.Star:
        if (next == '*') {
          if (third == '=') return setToken(Tok.PowAssign, position + 3);
          return setToken(Tok.Pow, position + 2);
        }

        if (next == '=') return setToken(Tok.MulAssign, position + 2);
        return setToken(Tok.Mul, position + 1);
      case Char.Percent:
        if (next == '=') return setToken(Tok.ModAssign, position + 2);
        return setToken(Tok.Mod, position + 1);
      case Char.Amp:
        if (next == '&') {
          if (third == '=') return setToken(Tok.AndAssign, position + 3);
          return setToken(Tok.And, position + 2);
        }

        if (next == '=') return setToken(Tok.BitAndAssign, position + 2);
        return setToken(Tok.BitAnd, position + 1);
      case Char.Bar:
        if (next == '|') {
          if (third == '=') return setToken(Tok.OrAssign, position + 3);
          return setToken(Tok.Or, position + 2);
        }

        if (next == '=') return setToken(Tok.BitOrAssign, position + 2);
        return setToken(Tok.BitOr, position + 1);
      case Char.Caret:
        if (next == '=') return setToken(Tok.XorAssign, position + 2);
        return setToken(Tok.Xor, position + 1);
      case Char.Less:
        if (next == '<') {
          if (third == '=') return setToken(Tok.ShlAssign, position + 3);
          return setToken(Tok.Shl, position + 2);
        }

        if (next == '=') return setToken(Tok.Le, position + 2);
        return setToken(Tok.Lt, position + 1);
      default:
        if (next == '>') {
          if (third == '>') {
            if (load8(position, 3) == '=') return setToken(Tok.UShrAssign, position + 4);
            return setToken(Tok.UShr, position + 3);
          }

          if (third == '=') return setToken(Tok.ShrAssign, position + 3);
          return setToken(Tok.Shr, position + 2);
        }

        if (next == '=') return setToken(Tok.Ge, position + 2);

        setToken(Tok.Gt, position + 1);
    }
  }
}
