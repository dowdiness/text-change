///|
/// Project a UTF-16 offset from the old document into the new document.
///
/// Projection uses normalized sections. An insertion merged with a
/// replacement follows the replacement rules.
///
/// - For a pure insertion at `offset`, `Before` stays before the inserted text
///   and `After` moves past it.
/// - For a replacement `[s, e)` (`s < e`), `s` maps to the start of the
///   replacement, `e` maps to its end, and any offset strictly inside `(s, e)`
///   snaps to the start (`Before`) or end (`After`) of the replacement.
fn ChangeSet::project_from(
  self : ChangeSet,
  start_idx : Int32,
  start_old : Int32,
  start_new : Int32,
  offset : Int32,
  bias : Bias,
) -> (Int32, Int32, Int32, Int32) {
  let len = self.parts.length()
  for idx = start_idx, old_pos = start_old, new_pos = start_new; idx < len; {
    match self.parts.unsafe_get(idx) {
      Keep(n) => {
        let old_end = old_pos + n
        if offset < old_end || (offset == old_end && bias is Before) {
          return (new_pos + (offset - old_pos), idx, old_pos, new_pos)
        }
        continue idx + 1, old_end, new_pos + n
      }
      Delete(del) => {
        let old_end = old_pos + del
        if offset < old_end {
          return (new_pos, idx, old_pos, new_pos)
        }
        continue idx + 1, old_end, new_pos
      }
      Replace(del, text) => {
        let old_end = old_pos + del
        let new_end = new_pos + text.length()
        if del == 0 {
          if offset == old_pos {
            let projected = match bias {
              Before => new_pos
              After => new_end
            }
            return (projected, idx, old_pos, new_pos)
          }
        } else {
          if offset == old_pos {
            return (new_pos, idx, old_pos, new_pos)
          }
          if offset < old_end {
            let projected = match bias {
              Before => new_pos
              After => new_end
            }
            return (projected, idx, old_pos, new_pos)
          }
        }
        continue idx + 1, old_end, new_end
      }
    }
  } nobreak {
    (new_pos, len, old_pos, new_pos)
  }
}

///|
pub fn ChangeSet::project_offset(
  self : ChangeSet,
  offset : Int32,
  bias~ : Bias = Default::default(),
) -> Int32 raise ChangeError {
  if offset < 0 || offset > self.old_length {
    raise OutOfBounds(start=offset, end=offset, old_length=self.old_length)
  }
  self.project_from(0, 0, 0, offset, bias).0
}

///|
/// Project a half-open UTF-16 range `[start, end)` from the old document into the new document.
///
/// The defaults (After, Before) exclude pure insertions at the edges and
/// snap endpoints inside normalized replacements inward. (Before, After)
/// snaps them outward. Crossed endpoints collapse at the projected start.
pub fn ChangeSet::project_range(
  self : ChangeSet,
  start : Int32,
  end : Int32,
  start_bias~ : Bias = After,
  end_bias~ : Bias = Before,
) -> (Int32, Int32) raise ChangeError {
  if start < 0 || end < start || end > self.old_length {
    raise OutOfBounds(start~, end~, old_length=self.old_length)
  }
  let (projected_start, idx, old_pos, new_pos) = self.project_from(
    0, 0, 0, start, start_bias,
  )
  let (projected_end, _, _, _) = self.project_from(
    idx, old_pos, new_pos, end, end_bias,
  )
  if projected_end < projected_start {
    (projected_start, projected_start)
  } else {
    (projected_start, projected_end)
  }
}

///|
/// True if any edit strictly overlaps the interior of `[start, end)`.
///
/// Pure insertions at `start` or `end` and adjacent replacements ending at `start`
/// or starting at `end` return `false` (suitable for Pin protection).
///
/// Raises `OutOfBounds` for an invalid range rather than reporting "no overlap",
/// so a bad Pin range cannot be mistaken for an unprotected edit.
pub fn ChangeSet::overlaps(
  self : ChangeSet,
  start : Int32,
  end : Int32,
) -> Bool raise ChangeError {
  if start < 0 || end < start || end > self.old_length {
    raise OutOfBounds(start~, end~, old_length=self.old_length)
  }
  for part in self.parts; cursor = 0 {
    match part {
      Keep(n) => continue cursor + n
      Delete(del) | Replace(del, _) => {
        let r_start = cursor
        let r_end = cursor + del
        let hit = if del == 0 {
          start < r_start && r_start < end
        } else {
          r_start < end && start < r_end
        }
        if hit {
          return true
        }
        continue r_end
      }
    }
  } nobreak {
    false
  }
}

///|
/// True if any edit touches `[start, end]`, including pure insertions or
/// adjacent edits right at `start` or `end` (suitable for incremental parser reuse).
///
/// Raises `OutOfBounds` for an invalid range.
pub fn ChangeSet::touches(
  self : ChangeSet,
  start : Int32,
  end : Int32,
) -> Bool raise ChangeError {
  if start < 0 || end < start || end > self.old_length {
    raise OutOfBounds(start~, end~, old_length=self.old_length)
  }
  for part in self.parts; cursor = 0 {
    match part {
      Keep(n) => continue cursor + n
      Delete(del) | Replace(del, _) => {
        let r_start = cursor
        let r_end = cursor + del
        if r_start <= end && start <= r_end {
          return true
        }
        continue r_end
      }
    }
  } nobreak {
    false
  }
}
