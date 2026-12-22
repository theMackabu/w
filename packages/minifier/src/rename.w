region ORDER[64];

region HD[64];

region LBUF[16];

global slotCount = 0;
global privateSlotCount = 0;

const SLOTCAP = 262144;

fn privateWeights() = VS + (SLOTCAP << 2);

fn bump(slot: i32, uses: i32, privateName: i32) {
  if (slot >=u SLOTCAP) {
    fail("too many variables", source);
  }

  let counter = select(privateWeights(), VS, privateName) + (slot << 2);

  if (slot <u select(privateSlotCount, slotCount, privateName)) {
    uses += load32(counter);
  } else if (privateName) {
    privateSlotCount = slot + 1;
  } else {
    slotCount = slot + 1;
  }

  store32(counter, uses);
}

fn linkUses(current: Scope) {
  for (; current; current = current.sibling) {
    for (let symbol = current.symbols; symbol; symbol = symbol.next) {
      if (symbol.link) {
        let root: Symbol = symbol.root();

        root.uses += symbol.uses;

        if (symbol.fixed | current.eval) {
          root.fixed = 1;
        }
      }

      if (current.eval) {
        symbol.fixed = 1;
      }
    }

    linkUses(current.child);
  }
}

fn fixAll(current: Scope) {
  for (; current; current = current.sibling) {
    for (let symbol = current.symbols; symbol; symbol = symbol.next) {
      symbol.fixed = 1;
      symbol.name = symbol.atom.s;
      symbol.length = symbol.atom.length;
    }

    fixAll(current.child);
  }
}

fn assignSlots(current: Scope, base: i32, privateBase: i32) {
  let symbol: Symbol;
  let i: i32;
  let j: i32;

  for (; current; current = current.sibling) {
    let slot = base;
    let privateSlot = privateBase;
    let count = 0;
    let candidates = heapTop;

    for (symbol = current.symbols; symbol; symbol = symbol.next) {
      if (symbol.root().fixed) {
        symbol.atom.reserved = 1;
      }

      if (!(symbol.link | symbol.fixed | !symbol.uses)) {
        uncount(symbol.atom, symbol.uses);
        reserve(heapTop + (count + 1 << 2) + 8);
        store32(candidates + (count << 2), symbol);
        count++;
      }
    }

    for (let gap = count >>> 1; gap; gap = select(1, gap * 5 /u 11, gap == 2)) {
      for (i = gap; i <u count; i++) {
        let item: Symbol = load32(candidates + (i << 2));

        for (j = i; j >=u gap; j -= gap) {
          let previous: Symbol = load32(candidates + (j - gap << 2));

          if (previous.uses >=u item.uses) break;

          store32(candidates + (j << 2), previous);
        }

        store32(candidates + (j << 2), item);
      }
    }

    for (i = 0; i <u count; i++) {
      symbol = load32(candidates + (i << 2));

      if (symbol.kind == Decl.Private) {
        symbol.slot = privateSlot;
        privateSlot++;
      } else {
        symbol.slot = slot;
        slot++;
      }

      bump(symbol.slot, symbol.uses, symbol.kind == Decl.Private);
    }

    assignSlots(current.child, slot, privateSlot);
  }
}

fn generateName(dest: i32, index: i32) -> i32 {
  store8(dest, load8(index %u 54, HD));
  let length = 1;

  for (index /u= 54; index; index >>>= 6) {
    index--;
    store8(dest + length, load8(index & 63, ORDER));
    length++;
  }

  return length;
}

fn sortDescending(indices: i32, count: i32, weights: i32) {
  if (count <u 2) return;

  let buffer = alloc(count << 2);

  for (let width = 1; width <u count; width <<= 1) {
    for (let start = 0; start <u count; start += width << 1) {
      let middle = select(start + width, count, start + width <u count);
      let end = select(start + (width << 1), count, start + (width << 1) <u count);
      let i = start;
      let j = middle;
      let k = start;

      loop {
        if ((i >=u middle) | (j >=u end)) break;

        let left = load32(indices + (i << 2));
        let right = load32(indices + (j << 2));

        if (load32(weights + (right << 2)) >u load32(weights + (left << 2))) {
          store32(buffer + (k << 2), right);
          j++;
        } else {
          store32(buffer + (k << 2), left);
          i++;
        }

        k++;
      }

      while (i <u middle) {
        store32(buffer + (k << 2), load32(indices + (i << 2)));
        i++;
        k++;
      }

      while (j <u end) {
        store32(buffer + (k << 2), load32(indices + (j << 2)));
        j++;
        k++;
      }
    }

    memory.copy(indices, buffer, count << 2);
  }
}

fn setNames(current: Scope, names: i32, privateNames: i32) {
  for (; current; current = current.sibling) {
    for (let symbol = current.symbols; symbol; symbol = symbol.next) {
      if (!symbol.link) {
        if (symbol.fixed | !symbol.uses) {
          symbol.name = symbol.atom.s;
          symbol.length = symbol.atom.length;
        } else {
          let name = load32(select(privateNames, names,
            symbol.kind == Decl.Private) + (symbol.slot << 2));

          symbol.length = byteAt(name);
          symbol.name = name + 1;
        }
      }
    }

    setNames(current.child, names, privateNames);
  }
}

fn addFrequency(byte: i32, count: i32) {
  let counter = HIST + (byte << 2);

  store32(counter, load32(counter) + count);
}

fn countFixed() {
  let bucketIndex: i32;

  for (; bucketIndex <u usedBuckets; bucketIndex++) {
    for (let atom: Atom = load32(load32(bucketIndex << 2, USED)); atom; atom = atom.next) {
      for (let i = 0; i <u atom.length; i++) {
        addFrequency(byteAt(atom.s + i), atom.freq);
      }
    }
  }
}

fn uncount(atom: Atom, uses: i32) {
  let pos = atom.s;
  let end = pos + atom.length;

  for (; pos <u end; pos++) {
    let counter = HIST + (byteAt(pos) << 2);
    let count = load32(counter);

    if (uses <u count) {
      store32(counter, count - uses);
    }
  }
}

fn makeNames(count: i32, weights: i32, privateName: i32) -> i32 {
  let names = alloc((count << 2) + 4);
  let indices = alloc((count << 2) + 4);
  let candidate: i32;
  let i: i32;
  let length: i32;
  let buffer = alloc(16);

  for (; i <u count; i++) {
    store32(indices + (i << 2), i);
  }

  sortDescending(indices, count, weights);
  i = 0;

  while (i <u count) {
    do {
      store8(buffer, '#', 1);
      length = generateName(buffer + 1 + privateName, candidate) + privateName;
      candidate++;
      let atom: Atom = findAtom(buffer + 1, length);

      if (atom && (atom.keyword | atom.reserved)) continue;
    }

    store8(buffer, length);
    let name = alloc(length + 1);

    memory.copy(name, buffer, length + 1);
    store32(names + (load32(indices + (i << 2)) << 2), name);
    i++;
  }

  return names;
}

fn rename(top: i32, enabled: i32) {
  let i: i32;
  let headCount: i32;

  countFixed();

  if (enabled) {
    linkUses(top);
    assignSlots(top, 0, 0);
  } else {
    fixAll(top);
  }

  let base = "etnriaoscludfpmhg_vybxSCwTEDOkAjMNPFILRzBVHUWGKqJYXZQ$1024368579";
  let weights = alloc(256);
  let indices = alloc(256);

  for (; i <u 64; i++) {
    store32(weights + (i << 2), load32(HIST + (byteAt(base + i) << 2)));
    store32(indices + (i << 2), i);
  }

  sortDescending(indices, 64, weights);

  for (i = 0; i <u 64; i++) {
    let byte = byteAt(base + load32(indices + (i << 2)));

    store8(i, byte, ORDER);

    if (!isDigit(byte)) {
      store8(headCount, byte, HD);
      headCount++;
    }
  }

  if (!enabled) return;

  setNames(top, makeNames(slotCount, VS, 0), makeNames(privateSlotCount, privateWeights(), 1));
}

fn labelName(label: Node) -> i32 {
  let depth = label.op;
  let i: i32;

  do {
    let length = generateName(LBUF, i);
    let atom: Atom = findAtom(LBUF, length);

    i++;

    if (!atom | !atom.keyword) {
      if (!depth) return length;

      depth--;
    }
    continue;
  }

  trap;
}

fn isIdentifierName(start: i32, length: i32) -> i32 {
  let i: i32;

  if (!length || !(charClass(byteAt(start)) & 1)) return 0;

  for (; i <u length; i++) {
    let byte = byteAt(start + i);

    if (!(charClass(byte) & 3)) return 0;

    if (byte >=u 0x80) {
      if ((byte <u 0xC3) | (byte >u 0xC8) | (i + 1 >=u length)) return 0;

      if (byte == 0xC3 && ((load8(start + i, 1) == 0x97) | (load8(start + i, 1) == 0xB7))) {
        return 0;
      }

      i++;
    }
  }

  return 1;
}

fn isCanonicalIndex(start: i32, length: i32) -> i32 {
  let i: i32;

  if (!length | (length >u 9) | ((byteAt(start) == '0') & (length >u 1))) return 0;

  for (; i <u length; i++) {
    if (!isDigit(byteAt(start + i))) return 0;
  }

  return 1;
}

fn hasBlockDeclarations(statement: Node) -> i32 {
  for (; statement; statement = statement.next) {
    if (
      ((statement.type == Kind.Var) & (statement.op != Decl.Var)) |
        ((statement.type == Kind.FnDecl) | (statement.type == Kind.ClassDecl))
    ) {
      return 1;
    }
  }

  return 0;
}
