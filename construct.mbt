///|
fn is_well_formed_utf16_range(
  text : String,
  start : Int32,
  end : Int32,
) -> Bool {
  let mut index = start
  while index + 4 <= end {
    let combined = text.unsafe_get(index).to_int() |
      text.unsafe_get(index + 1).to_int() |
      text.unsafe_get(index + 2).to_int() |
      text.unsafe_get(index + 3).to_int()
    if combined < 0xD800 {
      index += 4
      continue
    }
    let chunk_end = index + 4
    while index < chunk_end {
      let unit = text.unsafe_get(index)
      if (unit.to_int() & 0xF800) == 0xD800 {
        if !unit.is_leading_surrogate() || index + 1 >= end {
          return false
        }
        if !text.unsafe_get(index + 1).is_trailing_surrogate() {
          return false
        }
        index += 2
      } else {
        index += 1
      }
    }
  }
  while index < end {
    let unit = text.unsafe_get(index)
    if (unit.to_int() & 0xF800) == 0xD800 {
      if !unit.is_leading_surrogate() || index + 1 >= end {
        return false
      }
      if !text.unsafe_get(index + 1).is_trailing_surrogate() {
        return false
      }
      index += 2
    } else {
      index += 1
    }
  }
  true
}

///|
fn is_well_formed_utf16(text : String) -> Bool {
  is_well_formed_utf16_range(text, 0, text.length())
}

///|
/// Single-pass normalizing builder for `ChangeSet`.
/// Maintains strictly alternating, non-empty `Keep` / `Replace` sections on the fly.
priv struct SectionBuilder {
  parts : Array[InternalSection]
  mut old_length : Int32
  mut new_length : Int32
  mut deleted : Int32
  mut inserted : InsertText?
  mut replacing : Bool
}

///|
fn SectionBuilder::SectionBuilder(capacity~ : Int32 = 0) -> SectionBuilder {
  {
    parts: Array(capacity~),
    old_length: 0,
    new_length: 0,
    deleted: 0,
    inserted: None,
    replacing: false,
  }
}

///|
fn SectionBuilder::flush_replace(self : SectionBuilder) -> Unit {
  if self.replacing {
    match self.inserted {
      Some(rope) => self.parts.push(Replace(self.deleted, rope))
      None => self.parts.push(Delete(self.deleted))
    }
    self.deleted = 0
    self.inserted = None
    self.replacing = false
  }
}

///|
fn SectionBuilder::push_keep(
  self : SectionBuilder,
  n : Int32,
) -> Unit raise ChangeError {
  if n < 0 ||
    self.old_length > @int.MAX_VALUE - n ||
    self.new_length > @int.MAX_VALUE - n {
    raise InvalidLength
  }
  if n == 0 {
    return
  }
  self.old_length += n
  self.new_length += n
  self.flush_replace()
  match self.parts.last() {
    Some(Keep(before)) => self.parts[self.parts.length() - 1] = Keep(before + n)
    _ => self.parts.push(Keep(n))
  }
}

///|
fn SectionBuilder::push_replace(
  self : SectionBuilder,
  deleted : Int32,
  text : InsertText?,
) -> Unit raise ChangeError {
  let new_step = match text {
    Some(rope) => rope.length()
    None => 0
  }
  if deleted < 0 ||
    self.old_length > @int.MAX_VALUE - deleted ||
    self.new_length > @int.MAX_VALUE - new_step {
    raise InvalidLength
  }
  if deleted == 0 && text is None {
    return
  }
  self.old_length += deleted
  self.new_length += new_step
  self.replacing = true
  self.deleted += deleted
  if text is Some(rope) {
    self.inserted = match self.inserted {
      Some(prev) => Some(prev.concat(rope))
      None => Some(rope)
    }
  }
}

///|
/// Unchecked fast paths for `compose`, where `old_length` and `new_length` are
/// already validated by the input `ChangeSet`s.
fn SectionBuilder::push_keep_unchecked(
  self : SectionBuilder,
  n : Int32,
) -> Unit {
  if n == 0 {
    return
  }
  self.flush_replace()
  match self.parts.last() {
    Some(Keep(before)) => self.parts[self.parts.length() - 1] = Keep(before + n)
    _ => self.parts.push(Keep(n))
  }
}

///|
fn SectionBuilder::push_delete_unchecked(
  self : SectionBuilder,
  deleted : Int32,
) -> Unit {
  if deleted == 0 {
    return
  }
  self.replacing = true
  self.deleted += deleted
}

///|
fn SectionBuilder::push_insert_unchecked(
  self : SectionBuilder,
  rope : InsertText,
) -> Unit {
  self.replacing = true
  self.inserted = match self.inserted {
    Some(prev) => Some(prev.concat(rope))
    None => Some(rope)
  }
}

///|
const SHRINK_MIN_CAPACITY : Int32 = 64

///|
fn SectionBuilder::finalize_parts(
  self : SectionBuilder,
) -> Array[InternalSection] {
  self.flush_replace()
  let cap = self.parts.capacity()
  if cap > SHRINK_MIN_CAPACITY && self.parts.length() < cap / 4 {
    self.parts.shrink_to_fit()
  }
  self.parts
}

///|
fn SectionBuilder::finish(self : SectionBuilder) -> ChangeSet {
  {
    old_length: self.old_length,
    new_length: self.new_length,
    parts: self.finalize_parts(),
  }
}

///|
fn SectionBuilder::finish_with_lengths(
  self : SectionBuilder,
  old_length : Int32,
  new_length : Int32,
) -> ChangeSet {
  { old_length, new_length, parts: self.finalize_parts(), }
}

///|
/// Construct a normalized `ChangeSet` from left-to-right `Keep` / `Replace` sections.
/// Adjacent insertions concatenate in stream order. No source boundaries are checked.
pub fn ChangeSet::from_sections(
  sections : ArrayView[Section],
) -> ChangeSet raise ChangeError {
  let builder = SectionBuilder(capacity=sections.length())
  for section in sections {
    match section {
      Keep(n) => builder.push_keep(n)
      Replace(n, text) => {
        if !is_well_formed_utf16(text) {
          raise InvalidText
        }
        builder.push_replace(n, InsertText::from_string(text))
      }
    }
  }
  builder.finish()
}

///|
/// Construct an empty (no-op) `ChangeSet` for a document of the given UTF-16 length.
pub fn ChangeSet::empty(old_length : Int32) -> ChangeSet raise ChangeError {
  if old_length < 0 {
    raise InvalidLength
  }
  if old_length == 0 {
    { old_length: 0, new_length: 0, parts: [], }
  } else {
    { old_length, new_length: old_length, parts: [Keep(old_length)], }
  }
}

///|
/// Construct a `ChangeSet` that inserts `text` at UTF-16 offset `at`.
pub fn ChangeSet::insert(
  old_length~ : Int32,
  at~ : Int32,
  text~ : String,
) -> ChangeSet raise ChangeError {
  ChangeSet::replace(old_length~, start=at, end=at, text~)
}

///|
/// Construct a `ChangeSet` that deletes the half-open UTF-16 range `[start, end)`.
pub fn ChangeSet::delete(
  old_length~ : Int32,
  start~ : Int32,
  end~ : Int32,
) -> ChangeSet raise ChangeError {
  ChangeSet::replace(old_length~, start~, end~, text="")
}

///|
/// Construct a `ChangeSet` that replaces `[start, end)` with `text`.
pub fn ChangeSet::replace(
  old_length~ : Int32,
  start~ : Int32,
  end~ : Int32,
  text~ : String,
) -> ChangeSet raise ChangeError {
  if old_length < 0 {
    raise InvalidLength
  }
  if start < 0 || end < start || end > old_length {
    raise OutOfBounds(start~, end~, old_length~)
  }
  if !is_well_formed_utf16(text) {
    raise InvalidText
  }
  let deleted = end - start
  let inserted_len = text.length()
  let kept = old_length - deleted
  if kept > @int.MAX_VALUE - inserted_len {
    raise InvalidLength
  }
  let new_length = kept + inserted_len
  if deleted == 0 && inserted_len == 0 {
    return if old_length == 0 {
      { old_length: 0, new_length: 0, parts: [], }
    } else {
      { old_length, new_length: old_length, parts: [Keep(old_length)], }
    }
  }
  let parts : Array[InternalSection] = Array(capacity=3)
  if start > 0 {
    parts.push(Keep(start))
  }
  match InsertText::from_string(text) {
    Some(rope) => parts.push(Replace(deleted, rope))
    None => parts.push(Delete(deleted))
  }
  if end < old_length {
    parts.push(Keep(old_length - end))
  }
  { old_length, new_length, parts, }
}

///|
/// Construct a `ChangeSet` that replaces the entire document with `text`.
pub fn ChangeSet::replace_all(
  old_length~ : Int32,
  text~ : String,
) -> ChangeSet raise ChangeError {
  ChangeSet::replace(old_length~, start=0, end=old_length, text~)
}

///|
fn build_from_sorted_edits(
  old_length : Int32,
  normalized : Array[Edit],
) -> ChangeSet raise ChangeError {
  normalized.sort_by((left, right) => {
    match left.start.compare(right.start) {
      0 => left.end.compare(right.end)
      order => order
    }
  })
  for index = 1; index < normalized.length(); index = index + 1 {
    let prev = normalized[index - 1]
    let curr = normalized[index]
    // Sorting by `(start, end)` places a pure insertion before a replacement
    // that starts at the same offset, so that pair passes the overlap check
    // and applies as "insert, then replace".
    if prev.start == curr.start &&
      prev.start == prev.end &&
      curr.start == curr.end {
      raise DuplicateInsertion(offset=prev.start)
    }
    if curr.start < prev.end {
      raise Overlapping(index~)
    }
  }
  let builder = SectionBuilder(capacity=normalized.length() * 2 + 1)
  let mut cursor = 0
  for edit in normalized {
    if edit.start > cursor {
      builder.push_keep(edit.start - cursor)
    }
    builder.push_replace(
      edit.end - edit.start,
      InsertText::from_string(edit.text),
    )
    cursor = edit.end
  }
  if cursor < old_length {
    builder.push_keep(old_length - cursor)
  }
  builder.finish()
}

///|
/// Validate, sort, and construct a `ChangeSet` from original-coordinate `Edit`s.
///
/// Individual edits are validated in input order. Overlapping indices refer
/// to the sorted edits after removing validated no-ops.
/// Edits may be supplied in any order. Overlapping ranges and duplicate pure
/// insertions at the same offset are rejected before section normalization.
/// A pure insertion at offset `p` may accompany one replacement starting at
/// `p`; the insertion is applied first.
/// Both endpoints are checked before filtering no-ops or merging neighbors.
pub fn ChangeSet::ChangeSet(
  source~ : StringView,
  edits~ : ArrayView[Edit],
) -> ChangeSet raise ChangeError {
  build_edits(source.length(), edits, Some(source))
}

///|
/// Same edit ordering as the primary constructor, without source checks.
/// Only surviving boundaries can be checked by apply or invert.
pub fn ChangeSet::without_source(
  old_length~ : Int32,
  edits~ : ArrayView[Edit],
) -> ChangeSet raise ChangeError {
  build_edits(old_length, edits, None)
}

///|
fn build_edits(
  old_length : Int32,
  edits : ArrayView[Edit],
  source : StringView?,
) -> ChangeSet raise ChangeError {
  if old_length < 0 {
    raise InvalidLength
  }
  let active : Array[Edit] = Array(capacity=edits.length())
  for edit in edits {
    if edit.start < 0 || edit.end < edit.start || edit.end > old_length {
      raise OutOfBounds(start=edit.start, end=edit.end, old_length~)
    }
    if source is Some(view) {
      guard is_valid_utf16_boundary(view, edit.start) else {
        raise InvalidBoundary(offset=edit.start)
      }
      guard is_valid_utf16_boundary(view, edit.end) else {
        raise InvalidBoundary(offset=edit.end)
      }
    }
    if !is_well_formed_utf16(edit.text) {
      raise InvalidText
    }
    if !edit.is_noop() {
      active.push(edit)
    }
  }
  build_from_sorted_edits(old_length, active)
}

///|
/// True when this change set performs no edits.
pub fn ChangeSet::is_empty(self : ChangeSet) -> Bool {
  self.parts is ([] | [Keep(_)])
}

///|
/// Iterator over original-coordinate `Edit` hunks.
pub fn ChangeSet::iter(self : ChangeSet) -> Iter[Edit] {
  let mut idx = 0
  let mut cursor = 0
  Iter(() => {
    while idx < self.parts.length() {
      let part = self.parts[idx]
      idx += 1
      match part {
        Keep(n) => cursor += n
        Delete(n) => {
          let start = cursor
          let end = cursor + n
          cursor = end
          return Some({ start, end, text: "", })
        }
        Replace(n, text) => {
          let start = cursor
          let end = cursor + n
          cursor = end
          return Some({ start, end, text: text.to_string(), })
        }
      }
    }
    None
  })
}
