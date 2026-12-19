///|
fn is_well_formed_utf16(text : String) -> Bool {
  let len = text.length()
  let mut index = 0
  while index < len {
    let unit = text[index].to_int()
    if unit >= 0xD800 && unit <= 0xDBFF {
      if index + 1 >= len {
        return false
      }
      let low = text[index + 1].to_int()
      if low < 0xDC00 || low > 0xDFFF {
        return false
      }
      index += 2
    } else if unit >= 0xDC00 && unit <= 0xDFFF {
      return false
    } else {
      index += 1
    }
  }
  true
}

///|
fn normalize_sections(
  sections : ArrayView[Section],
  validate_text~ : Bool,
) -> ChangeSet raise ChangeError {
  let parts : Array[Section] = []
  let mut old_length = 0
  let mut new_length = 0
  let mut deleted = 0
  let mut first = ""
  let mut inserted : StringBuilder? = None
  let mut replacing = false
  for section in sections {
    let (old_step, new_step) = match section {
      Keep(n) => (n, n)
      Replace(n, text) => {
        if validate_text && !is_well_formed_utf16(text) {
          raise InvalidText
        }
        (n, text.length())
      }
    }
    if old_step < 0 ||
      old_length > @int.MAX_VALUE - old_step ||
      new_length > @int.MAX_VALUE - new_step {
      raise InvalidLength
    }
    old_length += old_step
    new_length += new_step
    match section {
      Keep(0) | Replace(0, "") => ()
      Keep(n) => {
        if replacing {
          parts.push(
            Replace(
              deleted,
              match inserted {
                Some(builder) => builder.to_string()
                None => first
              },
            ),
          )
          deleted = 0
          first = ""
          inserted = None
          replacing = false
        }
        match parts.last() {
          Some(Keep(before)) => parts[parts.length() - 1] = Keep(before + n)
          _ => parts.push(Keep(n))
        }
      }
      Replace(n, text) => {
        replacing = true
        deleted += n
        if text != "" {
          match inserted {
            Some(builder) => builder.write_string(text)
            None if first == "" => first = text
            None => {
              let builder = StringBuilder()
              builder..write_string(first).write_string(text)
              inserted = Some(builder)
            }
          }
        }
      }
    }
  }
  if replacing {
    parts.push(
      Replace(
        deleted,
        match inserted {
          Some(builder) => builder.to_string()
          None => first
        },
      ),
    )
  }
  { old_length, new_length, sections: ReadOnlyArray::from_array(parts), }
}

///|
/// Construct a normalized `ChangeSet` from left-to-right `Keep` / `Replace` sections.
/// Adjacent insertions concatenate in stream order. No source boundaries are checked.
pub fn ChangeSet::from_sections(
  sections : ArrayView[Section],
) -> ChangeSet raise ChangeError {
  normalize_sections(sections, validate_text=true)
}

///|
/// Construct an empty (no-op) `ChangeSet` for a document of the given UTF-16 length.
pub fn ChangeSet::empty(old_length : Int32) -> ChangeSet raise ChangeError {
  if old_length < 0 {
    raise InvalidLength
  }
  if old_length == 0 {
    { old_length: 0, new_length: 0, sections: [], }
  } else {
    { old_length, new_length: old_length, sections: [Keep(old_length)], }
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
  let sections : Array[Section] = [
    Keep(start),
    Replace(end - start, text),
    Keep(old_length - end),
  ]
  normalize_sections(sections[:], validate_text=false)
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
  let sections : Array[Section] = Array(capacity=normalized.length() * 2 + 1)
  let mut cursor = 0
  for edit in normalized {
    if edit.start > cursor {
      sections.push(Keep(edit.start - cursor))
    }
    sections.push(Replace(edit.end - edit.start, edit.text))
    cursor = edit.end
  }
  if cursor < old_length {
    sections.push(Keep(old_length - cursor))
  }
  normalize_sections(sections[:], validate_text=false)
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
  self.sections is ([] | [Keep(_)])
}

///|
/// Zero-allocation iterator over original-coordinate `Edit` hunks.
pub fn ChangeSet::iter(self : ChangeSet) -> Iter[Edit] {
  let mut idx = 0
  let mut cursor = 0
  Iter(() => {
    while idx < self.sections.length() {
      let section = self.sections[idx]
      idx += 1
      match section {
        Keep(n) => cursor += n
        Replace(n, text) => {
          let start = cursor
          let end = cursor + n
          cursor = end
          return Some({ start, end, text, })
        }
      }
    }
    None
  })
}
