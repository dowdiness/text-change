///|
fn assert_avl_balanced(node : InsertText) -> Unit raise {
  match node {
    Leaf(v) => assert_true(v.length() > 0)
    Concat(l, r, len, h) => {
      assert_eq(len, l.length() + r.length())
      let hl = l.height()
      let hr = r.height()
      let expected_h = if hl > hr { hl + 1 } else { hr + 1 }
      assert_eq(h, expected_h)
      assert_true((hl - hr).abs() <= 1)
      assert_avl_balanced(l)
      assert_avl_balanced(r)
    }
  }
}

///|
test "rope maintains AVL balance under 2000 right appends, left prepends, and mid splits" {
  let chunk = "a".repeat(80)
  let leaf = Leaf(chunk[:])
  let mut right_rope = leaf
  for _ in 1..<2000 {
    right_rope = right_rope.concat(leaf)
  }
  assert_eq(right_rope.length(), 2000 * 80)
  assert_true(right_rope.height() <= 16)
  assert_avl_balanced(right_rope)

  let mut left_rope = leaf
  for _ in 1..<2000 {
    left_rope = leaf.concat(left_rope)
  }
  assert_eq(left_rope.length(), 2000 * 80)
  assert_true(left_rope.height() <= 16)
  assert_avl_balanced(left_rope)
  assert_true(right_rope == left_rope)
  assert_eq(Hash::hash(right_rope), Hash::hash(left_rope))

  // Mid-split + insert preserves balance and content
  let mid = right_rope.length() / 2
  let split_inserted = right_rope
    .slice(0, mid)
    .concat(Leaf("Z"[:]))
    .concat(right_rope.slice(mid, right_rope.length()))
  assert_avl_balanced(split_inserted)
  assert_eq(split_inserted.length(), right_rope.length() + 1)
}

///|
test "rope Eq and Hash are representation-independent across arbitrary split shapes" {
  let flat = Leaf("hello world from moonbit rope"[:])
  let a = Leaf("hello "[:])
    .concat(Leaf("world "[:]))
    .concat(Leaf("from "[:]))
    .concat(Leaf("moonbit rope"[:]))
  // Force uncoalesced Concat nodes with large chunks too
  let big_a = "x".repeat(100)
  let big_b = "y".repeat(100)
  let big_c = "z".repeat(100)
  let left_assoc = Leaf(big_a[:]).concat(Leaf(big_b[:])).concat(Leaf(big_c[:]))
  let right_assoc = Leaf(big_a[:]).concat(Leaf(big_b[:]).concat(Leaf(big_c[:])))
  let flat_big = Leaf((big_a + big_b + big_c)[:])
  assert_true(flat == a)
  assert_eq(Hash::hash(flat), Hash::hash(a))
  assert_true(left_assoc == right_assoc)
  assert_true(left_assoc == flat_big)
  assert_eq(Hash::hash(left_assoc), Hash::hash(right_assoc))
  assert_eq(Hash::hash(left_assoc), Hash::hash(flat_big))
  assert_false(left_assoc == Leaf((big_a + "y".repeat(99) + "!" + big_c)[:]))
}

///|
test "rope enforces UTF-16 surrogate boundaries across multi-leaf trees" {
  // Each emoji is 2 UTF-16 code units; make chunks > 64 units to prevent coalescing
  let left = "a".repeat(70) + "😀"
  let right = "🚀" + "b".repeat(70)
  let rope = Leaf(left[:]).concat(Leaf(right[:]))
  // Boundary inside 😀 (offset 71) is invalid
  assert_false(rope.is_valid_utf16_boundary(71))
  // Leaf boundary between 😀 and 🚀 (offset 72) is valid
  assert_true(rope.is_valid_utf16_boundary(72))
  // Boundary inside 🚀 (offset 73) is invalid
  assert_false(rope.is_valid_utf16_boundary(73))
  // After 🚀 (offset 74) is valid
  assert_true(rope.is_valid_utf16_boundary(74))
}

///|
test "rope detaches tiny slices from huge backing strings" {
  let huge = "a".repeat(4096)
  let rope = Leaf(huge[:])
  let tiny = rope.slice(100, 110)
  match tiny {
    Leaf(view) => {
      assert_eq(view.length(), 10)
      assert_eq(view.data().length(), 10)
    }
    _ => fail("expected detached Leaf")
  }
  // Large slice (> 25% of backing) stays zero-copy
  let half = rope.slice(0, 2048)
  match half {
    Leaf(view) => {
      assert_eq(view.length(), 2048)
      assert_eq(view.data().length(), 4096)
    }
    _ => fail("expected zero-copy Leaf")
  }
}
