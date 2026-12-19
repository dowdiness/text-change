///|
/// Persistent AVL-balanced non-empty rope of validated UTF-16 `StringView` leaves.
///
/// Invariants enforced by construction:
/// - Every `Leaf(v)` has `v.length() > 0` and well-formed UTF-16 contents.
/// - `Concat(left, right, len, height)` satisfies `len == left.length() + right.length()`,
///   `height == max(left.height(), right.height()) + 1`, and
///   `|left.height() - right.height()| <= 1`.
priv enum InsertText {
  Leaf(StringView)
  Concat(InsertText, InsertText, Int32, Int32)
}

///|
const SMALL_LEAF_COALESCE_LIMIT : Int32 = 64

///|
const DETACH_PARENT_MIN_LEN : Int32 = 1024

///|
fn InsertText::length(self : InsertText) -> Int32 {
  match self {
    Leaf(view) => view.length()
    Concat(_, _, len, _) => len
  }
}

///|
fn InsertText::height(self : InsertText) -> Int32 {
  match self {
    Leaf(_) => 1
    Concat(_, _, _, h) => h
  }
}

///|
fn InsertText::from_string(text : String) -> InsertText? {
  if text == "" {
    None
  } else {
    Some(Leaf(text[:]))
  }
}

///|
fn InsertText::from_view(view : StringView) -> InsertText? {
  if view.length() == 0 {
    return None
  }
  Some(leaf_from_nonempty_view(view))
}

///|
fn leaf_from_nonempty_view(view : StringView) -> InsertText {
  let backing_len = view.data().length()
  if backing_len > DETACH_PARENT_MIN_LEN && view.length() < backing_len / 4 {
    Leaf(view.to_owned()[:])
  } else {
    Leaf(view)
  }
}

///|
fn merge_leaves(left : StringView, right : StringView) -> InsertText {
  let sb = StringBuilder(capacity=left.length() + right.length())
  sb..write_view(left).write_view(right)
  Leaf(sb.to_string()[:])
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
            Leaf(_) => make_concat(left, right)
          }
        }
      Leaf(_) => make_concat(left, right)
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
            Leaf(_) => make_concat(left, right)
          }
        }
      Leaf(_) => make_concat(left, right)
    }
  } else {
    make_concat(left, right)
  }
}

///|
fn InsertText::concat(self : InsertText, other : InsertText) -> InsertText {
  match (self, other) {
    (Leaf(a), Leaf(b)) if a.length() + b.length() <= SMALL_LEAF_COALESCE_LIMIT =>
      merge_leaves(a, b)
    (Concat(ll, Leaf(a), _, _), Leaf(b)) if a.length() + b.length() <=
      SMALL_LEAF_COALESCE_LIMIT => make_concat(ll, merge_leaves(a, b))
    (Leaf(a), Concat(Leaf(b), rr, _, _)) if a.length() + b.length() <=
      SMALL_LEAF_COALESCE_LIMIT => make_concat(merge_leaves(a, b), rr)
    (l, r) => {
      let hl = l.height()
      let hr = r.height()
      if hl > hr + 1 {
        match l {
          Concat(ll, lr, _, _) => balance(ll, lr.concat(r))
          Leaf(_) => make_concat(l, r)
        }
      } else if hr > hl + 1 {
        match r {
          Concat(rl, rr, _, _) => balance(l.concat(rl), rr)
          Leaf(_) => make_concat(l, r)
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
    Leaf(view) => !view.unsafe_get(offset).is_trailing_surrogate()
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
    Leaf(view) => leaf_from_nonempty_view(view.unsafe_view(start~, end~))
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
    Leaf(view) => builder.write_view(view)
    Concat(left, right, _, _) => {
      left.write_to(builder)
      right.write_to(builder)
    }
  }
}

///|
fn InsertText::to_string(self : InsertText) -> String {
  match self {
    Leaf(view) => view.to_owned()
    Concat(_, _, len, _) => {
      let builder = StringBuilder(capacity=len)
      self.write_to(builder)
      builder.to_string()
    }
  }
}

///|
fn next_leaf(stack : Array[InsertText]) -> StringView? {
  while stack.pop() is Some(node) {
    match node {
      Leaf(view) => return Some(view)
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
  if self.length() != other.length() {
    return false
  }
  match (self, other) {
    (Leaf(a), Leaf(b)) => a == b
    _ => {
      let stack_a : Array[InsertText] = [self]
      let stack_b : Array[InsertText] = [other]
      let mut view_a : StringView = ""
      let mut pos_a = 0
      let mut view_b : StringView = ""
      let mut pos_b = 0
      while true {
        if pos_a == view_a.length() {
          match next_leaf(stack_a) {
            Some(v) => {
              view_a = v
              pos_a = 0
            }
            None =>
              return pos_b == view_b.length() && next_leaf(stack_b) is None
          }
        }
        if pos_b == view_b.length() {
          match next_leaf(stack_b) {
            Some(v) => {
              view_b = v
              pos_b = 0
            }
            None => return false
          }
        }
        let take = (view_a.length() - pos_a).min(view_b.length() - pos_b)
        if view_a.unsafe_view(start=pos_a, end=pos_a + take) !=
          view_b.unsafe_view(start=pos_b, end=pos_b + take) {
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
  let stack : Array[InsertText] = [self]
  while next_leaf(stack) is Some(view) {
    for i = 0; i < view.length(); i = i + 1 {
      hasher.combine(view.unsafe_get(i).to_int())
    }
  }
}
