///|
fn assert_avl_balanced(node : InsertText) -> Unit raise {
  match node {
    Leaf(_, s, e) => assert_true(e > s)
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
  let leaf = Leaf(chunk, 0, chunk.length())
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
    .concat(Leaf("Z", 0, 1))
    .concat(right_rope.slice(mid, right_rope.length()))
  assert_avl_balanced(split_inserted)
  assert_eq(split_inserted.length(), right_rope.length() + 1)
}

///|
test "rope Eq and Hash are representation-independent across arbitrary split shapes" {
  let flat = Leaf("hello world from moonbit rope", 0, 29)
  let a = Leaf("hello ", 0, 6)
    .concat(Leaf("world ", 0, 6))
    .concat(Leaf("from ", 0, 5))
    .concat(Leaf("moonbit rope", 0, 12))
  // Force uncoalesced Concat nodes with large chunks too
  let big_a = "x".repeat(100)
  let big_b = "y".repeat(100)
  let big_c = "z".repeat(100)
  let left_assoc = Leaf(big_a, 0, big_a.length())
    .concat(Leaf(big_b, 0, big_b.length()))
    .concat(Leaf(big_c, 0, big_c.length()))
  let right_assoc = Leaf(big_a, 0, big_a.length()).concat(
    Leaf(big_b, 0, big_b.length()).concat(Leaf(big_c, 0, big_c.length())),
  )
  let flat_big = Leaf(big_a + big_b + big_c, 0, 300)
  assert_true(flat == a)
  assert_eq(Hash::hash(flat), Hash::hash(a))
  assert_true(left_assoc == right_assoc)
  assert_true(left_assoc == flat_big)
  assert_eq(Hash::hash(left_assoc), Hash::hash(right_assoc))
  assert_eq(Hash::hash(left_assoc), Hash::hash(flat_big))
  assert_false(left_assoc == Leaf(big_a + "y".repeat(99) + "!" + big_c, 0, 300))
}

///|
test "rope enforces UTF-16 surrogate boundaries across multi-leaf trees" {
  // Each emoji is 2 UTF-16 code units; make chunks > 64 units to prevent coalescing
  let left = "a".repeat(70) + "😀"
  let right = "🚀" + "b".repeat(70)
  let rope = Leaf(left, 0, left.length()).concat(Leaf(right, 0, right.length()))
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
  let rope = Leaf(huge, 0, huge.length())
  let tiny = rope.slice(100, 110)
  match tiny {
    Leaf(str, s, e) => {
      assert_eq(e - s, 10)
      assert_eq(str.length(), 10)
    }
    _ => fail("expected detached Leaf")
  }
  // Large slice (> 25% of backing) stays zero-copy
  let half = rope.slice(0, 2048)
  match half {
    Leaf(str, s, e) => {
      assert_eq(e - s, 2048)
      assert_eq(str.length(), 4096)
    }
    _ => fail("expected zero-copy Leaf")
  }
}
