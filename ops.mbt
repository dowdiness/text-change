///|
fn is_valid_utf16_boundary(source : StringView, offset : Int32) -> Bool {
  if offset < 0 || offset > source.length() {
    return false
  }
  if offset == 0 || offset == source.length() {
    return true
  }
  !source.unsafe_get(offset).is_trailing_surrogate()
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
  for part in self.parts; cursor = 0 {
    match part {
      Keep(n) => {
        let next = cursor + n
        guard is_valid_utf16_boundary(source, next) else {
          raise InvalidBoundary(offset=next)
        }
        builder.write_view(source.unsafe_view(start=cursor, end=next))
        continue next
      }
      Replace(n, text) => {
        let next = cursor + n
        guard is_valid_utf16_boundary(source, next) else {
          raise InvalidBoundary(offset=next)
        }
        if text is Some(rope) {
          rope.write_to(builder)
        }
        continue next
      }
    }
  } nobreak {
    builder.to_string()
  }
}

///|
/// Compute the inverse `ChangeSet` given the original `source` text, so that
/// `cs.invert(source).apply(cs.apply(source)) == source`.
///
/// Raises `LengthMismatch` if `source.length() != self.old_length`, or
/// `InvalidBoundary` if any deleted boundary splits a UTF-16 surrogate pair.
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
  let inv_sections : Array[InternalSection] = Array(
    capacity=self.parts.length(),
  )
  for part in self.parts; cursor = 0 {
    match part {
      Keep(n) => {
        let next = cursor + n
        guard is_valid_utf16_boundary(source, next) else {
          raise InvalidBoundary(offset=next)
        }
        inv_sections.push(Keep(n))
        continue next
      }
      Replace(n, text) => {
        let next = cursor + n
        guard is_valid_utf16_boundary(source, next) else {
          raise InvalidBoundary(offset=next)
        }
        let deleted = InsertText::from_view(
          source.unsafe_view(start=cursor, end=next),
        )
        inv_sections.push(Replace(opt_text_length(text), deleted))
        continue next
      }
    }
  } nobreak {
    {
      old_length: self.new_length,
      new_length: self.old_length,
      parts: ReadOnlyArray::from_array(inv_sections),
    }
  }
}

///|
/// Compose `self` (`A -> B`) followed by `next` (`B -> C`) into `A -> C`.
///
/// For valid sequential applications, the resulting text is identical.
/// Merging adjacent replacements can erase position boundaries. Project
/// through each change in order to track historical positions.
///
/// Streams `self` and `next` in a single pass into `SectionBuilder` without
/// intermediate arrays, composes inserted text via persistent balanced
/// `StringView` ropes in O(log K), and checks UTF-16 surrogate boundaries at
/// every split point.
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
  let builder = SectionBuilder::new(
    capacity=self.parts.length() + next.parts.length(),
  )
  let mut idx = 0
  let mut orig_pos = 0
  let mut offset = 0
  let mut consumed = 0
  let mut emitted_orig = 0
  for part in next.parts {
    let (amount, keep) = match part {
      Keep(n) => (n, true)
      Replace(n, text) => {
        if text is Some(rope) {
          builder.push_insert_unchecked(rope)
        }
        (n, false)
      }
    }
    let mut remaining = amount
    while remaining > 0 {
      match self.parts[idx] {
        Replace(del, None) => {
          orig_pos += del
          idx += 1
        }
        Keep(n) => {
          let take = remaining.min(n - offset)
          if keep {
            let start = orig_pos + offset
            if start > emitted_orig {
              builder.push_delete_unchecked(start - emitted_orig)
            }
            builder.push_keep_unchecked(take)
            emitted_orig = start + take
          }
          consumed += take
          remaining -= take
          offset += take
          if offset == n {
            orig_pos += n
            idx += 1
            offset = 0
          }
        }
        Replace(del, Some(text)) => {
          let take = remaining.min(text.length() - offset)
          let end = offset + take
          guard text.is_valid_utf16_boundary(end) else {
            raise InvalidBoundary(offset=consumed + take)
          }
          if keep {
            builder.push_insert_unchecked(text.slice(offset, end))
          }
          consumed += take
          remaining -= take
          offset += take
          if offset == text.length() {
            orig_pos += del
            idx += 1
            offset = 0
          }
        }
      }
    }
  }
  if emitted_orig < self.old_length {
    builder.push_delete_unchecked(self.old_length - emitted_orig)
  }
  builder.finish_with_lengths(self.old_length, next.new_length)
}
