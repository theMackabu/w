struct Node {
  type: u8
  op: u8
  flags: u16
  next: ptr
  a: ptr
  b: ptr
}

global top: ptr = 2048

fn alloc(bytes: i32) -> ptr {
  let p = top
  top = top + bytes
  return p
}

export fn createNode(type: i32) -> ptr {
  let node = alloc(sizeof(Node))
  node.type = type
  return node
}
