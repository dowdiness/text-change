///|
const BINARY_SEARCH_THRESHOLD : Int32 = 32

///|
/// Incremental-window binary search using native `unsafe_substring` + `==`
/// (which compiles to zero-copy `SlicedString` + C++ SIMD `memcmp` on V8),
/// falling back to a zero-allocation linear tail once the window is small.
fn common_prefix_len(
  a : String,
  a_base : Int32,
  b : String,
  b_base : Int32,
  max_len : Int32,
) -> Int32 {
  let mut lo = 0
  let mut hi = max_len
  while hi - lo > BINARY_SEARCH_THRESHOLD {
    let mid = lo + (hi - lo) / 2
    if a.unsafe_substring(start=a_base + lo, end=a_base + mid) ==
      b.unsafe_substring(start=b_base + lo, end=b_base + mid) {
      lo = mid
    } else {
      hi = mid - 1
    }
  }
  while lo < hi && a.unsafe_get(a_base + lo) == b.unsafe_get(b_base + lo) {
    lo += 1
  }
  lo
}

///|
fn common_suffix_len(
  a : String,
  a_end : Int32,
  b : String,
  b_end : Int32,
  max_len : Int32,
) -> Int32 {
  let mut lo = 0
  let mut hi = max_len
  while hi - lo > BINARY_SEARCH_THRESHOLD {
    let mid = lo + (hi - lo) / 2
    if a.unsafe_substring(start=a_end - mid, end=a_end - lo) ==
      b.unsafe_substring(start=b_end - mid, end=b_end - lo) {
      lo = mid
    } else {
      hi = mid - 1
    }
  }
  while lo < hi && a.unsafe_get(a_end - 1 - lo) == b.unsafe_get(b_end - 1 - lo) {
    lo += 1
  }
  lo
}
