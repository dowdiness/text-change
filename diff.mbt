///|
fn empty_unchecked(length : Int32) -> ChangeSet {
  if length == 0 {
    { old_length: 0, new_length: 0, parts: [], }
  } else {
    { old_length: length, new_length: length, parts: [Keep(length)], }
  }
}

///|
/// Compute a minimal single-range, UTF-16-safe `ChangeSet` transforming
/// `old_source` into `next_source`.
///
/// - Identical inputs return an empty `ChangeSet` (in O(1) when physically equal).
/// - Prefix and suffix boundaries are clamped so they never split a UTF-16
///   surrogate pair in either `old_source` or `next_source`.
/// - Raises `InvalidText` if the replacement span in `next_source` contains an
///   unpaired UTF-16 surrogate.
pub fn ChangeSet::diff(
  old_source : StringView,
  next_source : StringView,
) -> ChangeSet raise ChangeError {
  let old_data = old_source.data()
  let old_base = old_source.start_offset()
  let old_len = old_source.length()
  let next_data = next_source.data()
  let next_base = next_source.start_offset()
  let next_len = next_source.length()
  if old_len == next_len &&
    physical_equal(old_data, next_data) &&
    old_base == next_base {
    return empty_unchecked(old_len)
  }
  let min_len = old_len.min(next_len)
  let mut prefix = common_prefix_len(
    old_data, old_base, next_data, next_base, min_len,
  )
  if prefix == old_len && prefix == next_len {
    return empty_unchecked(old_len)
  }
  while prefix > 0 &&
        (
          (
            prefix < old_len &&
            old_data.unsafe_get(old_base + prefix).is_trailing_surrogate()
          ) ||
          (
            prefix < next_len &&
            next_data.unsafe_get(next_base + prefix).is_trailing_surrogate()
          )
        ) {
    prefix -= 1
  }
  let max_suffix = min_len - prefix
  let mut suffix = common_suffix_len(
    old_data,
    old_base + old_len,
    next_data,
    next_base + next_len,
    max_suffix,
  )
  while suffix > 0 &&
        old_data.unsafe_get(old_base + old_len - suffix).is_trailing_surrogate() {
    suffix -= 1
  }
  let ins_start = next_base + prefix
  let ins_end = next_base + next_len - suffix
  if !is_well_formed_utf16_range(next_data, ins_start, ins_end) {
    raise InvalidText
  }
  let deleted = old_len - prefix - suffix
  let parts : Array[InternalSection] = Array(capacity=3)
  if prefix > 0 {
    parts.push(Keep(prefix))
  }
  match InsertText::from_slice(next_data, ins_start, ins_end) {
    Some(rope) => parts.push(Replace(deleted, rope))
    None => parts.push(Delete(deleted))
  }
  if suffix > 0 {
    parts.push(Keep(suffix))
  }
  { old_length: old_len, new_length: next_len, parts, }
}
