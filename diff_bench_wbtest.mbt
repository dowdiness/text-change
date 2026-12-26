///|
test "diff: 100KB identical (same ref)" (b : @bench.T) {
  let doc = "abcdefghij".repeat(10000)
  b.bench(() => b.keep(try! ChangeSet::diff(doc, doc)))
}

///|
test "diff: 100KB identical (distinct alloc)" (b : @bench.T) {
  let a = "abcdefghij".repeat(10000)
  let b_str = "abcdefghij".repeat(5000) + "abcdefghij".repeat(5000)
  b.bench(() => b.keep(try! ChangeSet::diff(a, b_str)))
}

///|
test "diff: 100KB single-char edit in middle" (b : @bench.T) {
  let half = "abcdefghij".repeat(5000)
  let a = half + "X" + half
  let b_str = half + "Y" + half
  b.bench(() => b.keep(try! ChangeSet::diff(a, b_str)))
}

///|
test "diff: 100KB single-char edit near end" (b : @bench.T) {
  let prefix = "abcdefghij".repeat(9999)
  let a = prefix + "0123456789"
  let b_str = prefix + "01234X6789"
  b.bench(() => b.keep(try! ChangeSet::diff(a, b_str)))
}
