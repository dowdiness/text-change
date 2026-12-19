///|
fn is_valid_utf16_boundary(source : StringView, offset : Int32) -> Bool {
  if offset < 0 || offset > source.length() {
    return false
  }
  if offset == 0 || offset == source.length() {
    return true
  }
  let unit = source[offset].to_int()
  !(unit >= 0xDC00 && unit <= 0xDFFF)
}

///|
/// Apply this `ChangeSet` to `source`.
///
/// Raises `LengthMismatch` if `source.length() != self.old_length`, or
/// `InvalidBoundary` if any section boundary splits a UTF-16 surrogate pair.
pub fn ChangeSet::apply(
  self : ChangeSet,
  source : StringView,
) -> String raise ChangeError {
  guard source.length() == self.old_length else {
    raise LengthMismatch(expected=self.old_length, actual=source.length())
  }
  if self.is_empty() {
    return source.to_owned()
  }
  let builder = StringBuilder(capacity=self.new_length)
  for section in self.sections; cursor = 0 {
    match section {
      Keep(n) => {
        let next = cursor + n
        guard is_valid_utf16_boundary(source, cursor) else {
          raise InvalidBoundary(offset=cursor)
        }
        guard is_valid_utf16_boundary(source, next) else {
          raise InvalidBoundary(offset=next)
        }
        guard source.get_view(start=cursor, end=next) is Some(view) else {
          raise InvalidBoundary(offset=cursor)
        }
        builder.write_stringview(view)
        continue next
      }
      Replace(n, text) => {
        let next = cursor + n
        guard is_valid_utf16_boundary(source, cursor) else {
          raise InvalidBoundary(offset=cursor)
        }
        guard is_valid_utf16_boundary(source, next) else {
          raise InvalidBoundary(offset=next)
        }
        builder.write_string(text)
        continue next
      }
    }
  } nobreak {
    builder.to_string()
  }
}

///|
/// Compute the inverse `ChangeSet` (`B -> A`) given the original `source` (`A`).
pub fn ChangeSet::invert(
  self : ChangeSet,
  source : StringView,
) -> ChangeSet raise ChangeError {
  guard source.length() == self.old_length else {
    raise LengthMismatch(expected=self.old_length, actual=source.length())
  }
  if self.is_empty() {
    return self
  }
  let inv_sections : Array[Section] = Array(capacity=self.sections.length())
  for section in self.sections; cursor = 0 {
    match section {
      Keep(n) => {
        let next = cursor + n
        guard is_valid_utf16_boundary(source, cursor) else {
          raise InvalidBoundary(offset=cursor)
        }
        guard is_valid_utf16_boundary(source, next) else {
          raise InvalidBoundary(offset=next)
        }
        inv_sections.push(Keep(n))
        continue next
      }
      Replace(n, text) => {
        let next = cursor + n
        guard is_valid_utf16_boundary(source, cursor) else {
          raise InvalidBoundary(offset=cursor)
        }
        guard is_valid_utf16_boundary(source, next) else {
          raise InvalidBoundary(offset=next)
        }
        guard source.get_view(start=cursor, end=next) is Some(deleted) else {
          raise InvalidBoundary(offset=cursor)
        }
        inv_sections.push(Replace(text.length(), deleted.to_owned()))
        continue next
      }
    }
  } nobreak {
    normalize_sections(inv_sections[:], validate_text=false)
  }
}

///|
priv enum ChangePiece {
  Original(Int32, Int32)
  Inserted(StringView)
}

///|
fn ChangePiece::length(self : ChangePiece) -> Int32 {
  match self {
    Original(start, end) => end - start
    Inserted(view) => view.length()
  }
}

///|
/// Compose `self` (`A -> B`) followed by `next` (`B -> C`) into `A -> C`.
///
/// For valid sequential applications, the resulting text is identical.
/// Merging adjacent replacements can erase position boundaries. Project
/// through each change in order to track historical positions.
///
/// Walks section boundaries without scanning unchanged text, and uses
/// zero-copy `StringView` slicing with strict UTF-16 surrogate boundary checks.
pub fn ChangeSet::compose(
  self : ChangeSet,
  next : ChangeSet,
) -> ChangeSet raise ChangeError {
  guard self.new_length == next.old_length else {
    raise LengthMismatch(expected=self.new_length, actual=next.old_length)
  }
  if self.is_empty() {
    return next
  }
  if next.is_empty() {
    return self
  }
  let pieces : Array[ChangePiece] = []
  let mut position = 0
  for section in self.sections {
    match section {
      Keep(n) => {
        pieces.push(Original(position, position + n))
        position += n
      }
      Replace(n, text) => {
        if text != "" {
          pieces.push(Inserted(text[:]))
        }
        position += n
      }
    }
  }
  let result : Array[ChangePiece] = []
  let mut index = 0
  let mut offset = 0
  let mut consumed = 0
  for section in next.sections {
    let (amount, keep) = match section {
      Keep(n) => (n, true)
      Replace(n, text) => {
        if text != "" {
          result.push(Inserted(text[:]))
        }
        (n, false)
      }
    }
    let mut remaining = amount
    while remaining > 0 {
      let piece = pieces[index]
      let take = remaining.min(piece.length() - offset)
      match piece {
        Original(start, _) =>
          if keep {
            result.push(Original(start + offset, start + offset + take))
          }
        Inserted(view) => {
          let end = offset + take
          guard is_valid_utf16_boundary(view, end) else {
            raise InvalidBoundary(offset=consumed + take)
          }
          if keep {
            guard view.get_view(start=offset, end~) is Some(slice) else {
              raise InvalidBoundary(offset=consumed + take)
            }
            result.push(Inserted(slice))
          }
        }
      }
      consumed += take
      remaining -= take
      offset += take
      if offset == piece.length() {
        index += 1
        offset = 0
      }
    }
  }
  let sections : Array[Section] = []
  let mut original = 0
  for piece in result {
    match piece {
      Original(start, end) => {
        if start > original {
          sections.push(Replace(start - original, ""))
        }
        sections.push(Keep(end - start))
        original = end
      }
      Inserted(view) => sections.push(Replace(0, view.to_owned()))
    }
  }
  if original < self.old_length {
    sections.push(Replace(self.old_length - original, ""))
  }
  normalize_sections(sections[:], validate_text=false)
}
