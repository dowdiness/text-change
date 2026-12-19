///|
/// Persistent AVL-balanced non-empty rope of validated UTF-16 string slices.
///
/// `Leaf(str, start, end)` inlines the slice fields directly into the enum
/// variant to avoid double-boxing a `StringView` inside `Leaf`.
///
/// Invariants enforced by construction:
/// - Every `Leaf(str, start, end)` satisfies `0 <= start < end <= str.length()`
///   and valid UTF-16 boundaries.
/// - `Concat(left, right, len, height)` satisfies `len == left.length() + right.length()`,
///   `height == max(left.height(), right.height()) + 1`, and
///   `|left.height() - right.height()| <= 1`.
priv enum InsertText {
  Leaf(String, Int32, Int32)
  Concat(InsertText, InsertText, Int32, Int32)
}

///|
const SMALL_LEAF_COALESCE_LIMIT : Int32 = 64

///|
const DETACH_PARENT_MIN_LEN : Int32 = 1024

///|
fn InsertText::length(self : InsertText) -> Int32 {
  match self {
    Leaf(_, start, end) => end - start
    Concat(_, _, len, _) => len
  }
}

///|
fn InsertText::height(self : InsertText) -> Int32 {
  match self {
    Leaf(_, _, _) => 1
    Concat(_, _, _, h) => h
  }
}

///|
fn InsertText::from_string(text : String) -> InsertText? {
  let len = text.length()
  if len == 0 {
    None
  } else {
    Some(Leaf(text, 0, len))
  }
}

///|
fn InsertText::from_slice(
  str : String,
  start : Int32,
  end : Int32,
) -> InsertText? {
  if start == end {
    return None
  }
  Some(leaf_from_nonempty_slice(str, start, end))
}

///|
fn leaf_from_nonempty_slice(
  str : String,
  start : Int32,
  end : Int32,
) -> InsertText {
  let len = end - start
  let backing_len = str.length()
  if backing_len > DETACH_PARENT_MIN_LEN && len < backing_len / 4 {
    let owned = str.unsafe_substring(start~, end~)
    Leaf(owned, 0, len)
  } else {
    Leaf(str, start, end)
  }
}

///|
fn write_slice(
  builder : StringBuilder,
  str : String,
  start : Int32,
  end : Int32,
) -> Unit {
  if start == 0 && end == str.length() {
    builder.write_string(str)
  } else {
    builder.write_view(str.unsafe_view(start~, end~))
  }
}

///|
fn merge_leaves(
  ls : String,
  lstart : Int32,
  lend : Int32,
  rs : String,
  rstart : Int32,
  rend : Int32,
) -> InsertText {
  let total = lend - lstart + (rend - rstart)
  let sb = StringBuilder(capacity=total)
  write_slice(sb, ls, lstart, lend)
  write_slice(sb, rs, rstart, rend)
  let merged = sb.to_string()
  Leaf(merged, 0, total)
}

///|
fn make_concat(left : InsertText, right : InsertText) -> InsertText {
  let hl = left.height()
  let hr = right.height()
  let h = if hl > hr { hl + 1 } else { hr + 1 }
  Concat(left, right, left.length() + right.length(), h)
}

///|
fn balance(left : InsertText, right : InsertText) -> InsertText {
  let hl = left.height()
  let hr = right.height()
  if hl > hr + 1 {
    match left {
      Concat(ll, lr, _, _) =>
        if ll.height() >= lr.height() {
          make_concat(ll, make_concat(lr, right))
        } else {
          match lr {
            Concat(lrl, lrr, _, _) =>
              make_concat(make_concat(ll, lrl), make_concat(lrr, right))
            Leaf(_, _, _) => make_concat(left, right)
          }
        }
      Leaf(_, _, _) => make_concat(left, right)
    }
  } else if hr > hl + 1 {
    match right {
      Concat(rl, rr, _, _) =>
        if rr.height() >= rl.height() {
          make_concat(make_concat(left, rl), rr)
        } else {
          match rl {
            Concat(rll, rlr, _, _) =>
              make_concat(make_concat(left, rll), make_concat(rlr, rr))
            Leaf(_, _, _) => make_concat(left, right)
          }
        }
      Leaf(_, _, _) => make_concat(left, right)
    }
  } else {
    make_concat(left, right)
  }
}

///|
fn InsertText::concat(self : InsertText, other : InsertText) -> InsertText {
  match (self, other) {
    (Leaf(ls, lstart, lend), Leaf(rs, rstart, rend)) if lend -
      lstart +
      (rend - rstart) <=
      SMALL_LEAF_COALESCE_LIMIT =>
      merge_leaves(ls, lstart, lend, rs, rstart, rend)
    (Concat(ll, Leaf(ls, lstart, lend), _, _), Leaf(rs, rstart, rend)) if lend -
      lstart +
      (rend - rstart) <=
      SMALL_LEAF_COALESCE_LIMIT =>
      make_concat(ll, merge_leaves(ls, lstart, lend, rs, rstart, rend))
    (Leaf(ls, lstart, lend), Concat(Leaf(rs, rstart, rend), rr, _, _)) if lend -
      lstart +
      (rend - rstart) <=
      SMALL_LEAF_COALESCE_LIMIT =>
      make_concat(merge_leaves(ls, lstart, lend, rs, rstart, rend), rr)
    (l, r) => {
      let hl = l.height()
      let hr = r.height()
      if hl > hr + 1 {
        match l {
          Concat(ll, lr, _, _) => balance(ll, lr.concat(r))
          Leaf(_, _, _) => make_concat(l, r)
        }
      } else if hr > hl + 1 {
        match r {
          Concat(rl, rr, _, _) => balance(l.concat(rl), rr)
          Leaf(_, _, _) => make_concat(l, r)
        }
      } else {
        make_concat(l, r)
      }
    }
  }
}

///|
fn InsertText::is_valid_interior_boundary(
  self : InsertText,
  offset : Int32,
) -> Bool {
  match self {
    Leaf(str, start, _) =>
      !str.unsafe_get(start + offset).is_trailing_surrogate()
    Concat(left, right, _, _) => {
      let left_len = left.length()
      if offset < left_len {
        left.is_valid_interior_boundary(offset)
      } else if offset == left_len {
        // Every leaf is well-formed UTF-16, so a surrogate pair never straddles two leaves.
        true
      } else {
        right.is_valid_interior_boundary(offset - left_len)
      }
    }
  }
}

///|
fn InsertText::is_valid_utf16_boundary(
  self : InsertText,
  offset : Int32,
) -> Bool {
  let len = self.length()
  if offset < 0 || offset > len {
    return false
  }
  if offset == 0 || offset == len {
    return true
  }
  self.is_valid_interior_boundary(offset)
}

///|
/// Slice non-empty `[start, end)` from a validated `InsertText`.
/// Precondition: `0 <= start < end <= self.length()` and both are valid UTF-16 boundaries.
fn InsertText::slice(
  self : InsertText,
  start : Int32,
  end : Int32,
) -> InsertText {
  if start == 0 && end == self.length() {
    return self
  }
  match self {
    Leaf(str, base, _) =>
      leaf_from_nonempty_slice(str, base + start, base + end)
    Concat(left, right, _, _) => {
      let left_len = left.length()
      if end <= left_len {
        left.slice(start, end)
      } else if start >= left_len {
        right.slice(start - left_len, end - left_len)
      } else {
        left.slice(start, left_len).concat(right.slice(0, end - left_len))
      }
    }
  }
}

///|
fn InsertText::write_to(self : InsertText, builder : StringBuilder) -> Unit {
  match self {
    Leaf(str, start, end) => write_slice(builder, str, start, end)
    Concat(left, right, _, _) => {
      left.write_to(builder)
      right.write_to(builder)
    }
  }
}

///|
fn InsertText::to_string(self : InsertText) -> String {
  match self {
    Leaf(str, start, end) =>
      if start == 0 && end == str.length() {
        str
      } else {
        str.unsafe_substring(start~, end~)
      }
    Concat(_, _, len, _) => {
      let builder = StringBuilder(capacity=len)
      self.write_to(builder)
      builder.to_string()
    }
  }
}

///|
fn next_leaf(stack : Array[InsertText]) -> (String, Int32, Int32)? {
  while stack.pop() is Some(node) {
    match node {
      Leaf(str, start, end) => return Some((str, start, end))
      Concat(left, right, _, _) => {
        stack.push(right)
        stack.push(left)
      }
    }
  }
  None
}

///|
impl Eq for InsertText with fn equal(self, other) -> Bool {
  if physical_equal(self, other) {
    return true
  }
  if self.length() != other.length() {
    return false
  }
  match (self, other) {
    (Leaf(a, astart, aend), Leaf(b, bstart, _)) =>
      (physical_equal(a, b) && astart == bstart) ||
      a.unsafe_range_equal(
        start=astart,
        b,
        other_start=bstart,
        len=aend - astart,
      )
    _ => {
      let stack_a : Array[InsertText] = [self]
      let stack_b : Array[InsertText] = [other]
      let mut str_a = ""
      let mut pos_a = 0
      let mut end_a = 0
      let mut str_b = ""
      let mut pos_b = 0
      let mut end_b = 0
      while true {
        if pos_a == end_a {
          match next_leaf(stack_a) {
            Some((s, st, en)) => {
              str_a = s
              pos_a = st
              end_a = en
            }
            None => return pos_b == end_b && next_leaf(stack_b) is None
          }
        }
        if pos_b == end_b {
          match next_leaf(stack_b) {
            Some((s, st, en)) => {
              str_b = s
              pos_b = st
              end_b = en
            }
            None => return false
          }
        }
        let take = (end_a - pos_a).min(end_b - pos_b)
        if !(physical_equal(str_a, str_b) && pos_a == pos_b) &&
          !str_a.unsafe_range_equal(
            start=pos_a,
            str_b,
            other_start=pos_b,
            len=take,
          ) {
          return false
        }
        pos_a += take
        pos_b += take
      }
      true
    }
  }
}

///|
impl Hash for InsertText with fn hash_combine(self, hasher) {
  hasher.combine(self.length())
  match self {
    Leaf(str, start, end) =>
      for i = start; i < end; i = i + 1 {
        hasher.combine(str.unsafe_get(i).to_int())
      }
    _ => {
      let stack : Array[InsertText] = [self]
      while next_leaf(stack) is Some((str, start, end)) {
        for i = start; i < end; i = i + 1 {
          hasher.combine(str.unsafe_get(i).to_int())
        }
      }
    }
  }
}
