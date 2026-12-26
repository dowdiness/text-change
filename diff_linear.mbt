///|
/// Zero-allocation linear UTF-16 code-unit scanners for Wasm, Wasm-GC, and Native.
fn common_prefix_len(
  a : String,
  a_base : Int32,
  b : String,
  b_base : Int32,
  max_len : Int32,
) -> Int32 {
  let mut i = 0
  while i < max_len && a.unsafe_get(a_base + i) == b.unsafe_get(b_base + i) {
    i += 1
  }
  i
}

///|
fn common_suffix_len(
  a : String,
  a_end : Int32,
  b : String,
  b_end : Int32,
  max_len : Int32,
) -> Int32 {
  let mut i = 0
  while i < max_len &&
        a.unsafe_get(a_end - 1 - i) == b.unsafe_get(b_end - 1 - i) {
    i += 1
  }
  i
}
