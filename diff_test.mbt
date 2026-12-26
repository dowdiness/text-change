///|
test "diff identical inputs" {
  let empty0 = @text_change.ChangeSet::diff("", "")
  assert_true(empty0.is_empty())
  assert_eq(empty0.old_length, 0)
  assert_eq(empty0.new_length, 0)
  assert_eq(empty0.sections(), [])

  let s = "hello world 😀"
  let same_ref = @text_change.ChangeSet::diff(s, s)
  assert_true(same_ref.is_empty())
  assert_eq(same_ref.sections(), [Keep(s.length())])
  assert_eq(same_ref.apply(s), s)

  // Equal content in distinct allocations (short and > binary-search threshold)
  let short_a = "hello"
  let short_b = "hel" + "lo"
  let eq_short = @text_change.ChangeSet::diff(short_a, short_b)
  assert_true(eq_short.is_empty())
  assert_eq(eq_short.sections(), [Keep(5)])

  let long_a = "abcd".repeat(40)
  let long_b = "abcd".repeat(20) + "abcd".repeat(20)
  let eq_long = @text_change.ChangeSet::diff(long_a, long_b)
  assert_true(eq_long.is_empty())
  assert_eq(eq_long.sections(), [Keep(160)])
}

///|
test "diff basic inserts, deletes, and replacements" {
  let ins_empty = @text_change.ChangeSet::diff("", "abc")
  assert_eq(ins_empty.sections(), [Replace(0, "abc")])
  assert_eq(ins_empty.apply(""), "abc")

  let del_all = @text_change.ChangeSet::diff("abc", "")
  assert_eq(del_all.sections(), [Replace(3, "")])
  assert_eq(del_all.apply("abc"), "")

  let ins_prefix = @text_change.ChangeSet::diff("world", "hello world")
  assert_eq(ins_prefix.sections(), [Replace(0, "hello "), Keep(5)])
  assert_eq(ins_prefix.apply("world"), "hello world")

  let ins_suffix = @text_change.ChangeSet::diff("hello", "hello world")
  assert_eq(ins_suffix.sections(), [Keep(5), Replace(0, " world")])
  assert_eq(ins_suffix.apply("hello"), "hello world")

  let ins_mid = @text_change.ChangeSet::diff("helo", "hello")
  assert_eq(ins_mid.sections(), [Keep(3), Replace(0, "l"), Keep(1)])
  assert_eq(ins_mid.apply("helo"), "hello")

  let del_prefix = @text_change.ChangeSet::diff("hello world", "world")
  assert_eq(del_prefix.sections(), [Replace(6, ""), Keep(5)])
  assert_eq(del_prefix.apply("hello world"), "world")

  let del_suffix = @text_change.ChangeSet::diff("hello world", "hello")
  assert_eq(del_suffix.sections(), [Keep(5), Replace(6, "")])
  assert_eq(del_suffix.apply("hello world"), "hello")

  let del_mid = @text_change.ChangeSet::diff("hello", "helo")
  assert_eq(del_mid.sections(), [Keep(3), Replace(1, ""), Keep(1)])
  assert_eq(del_mid.apply("hello"), "helo")

  let rep_mid = @text_change.ChangeSet::diff("osc = 220Hz", "osc = 440Hz")
  assert_eq(rep_mid.sections(), [Keep(6), Replace(2, "44"), Keep(3)])
  assert_eq(rep_mid.apply("osc = 220Hz"), "osc = 440Hz")

  let rep_all = @text_change.ChangeSet::diff("abc", "xyz")
  assert_eq(rep_all.sections(), [Replace(3, "xyz")])
  assert_eq(rep_all.apply("abc"), "xyz")
}

///|
test "diff repeated characters never overlap prefix and suffix" {
  let cases = [
    ("aaaa", "aaaaa"),
    ("aaaaa", "aaaa"),
    ("ababa", "aba"),
    ("aba", "ababa"),
    ("a".repeat(200), "a".repeat(201)),
    ("a".repeat(201), "a".repeat(200)),
  ]
  for pair in cases {
    let (old_s, new_s) = pair
    let cs = @text_change.ChangeSet::diff(old_s, new_s)
    assert_eq(cs.old_length, old_s.length())
    assert_eq(cs.new_length, new_s.length())
    assert_eq(cs.apply(old_s), new_s)
    assert_eq(cs.invert(old_s).apply(new_s), old_s)
    assert_eq(cs.iter().count(), 1)
  }
  assert_eq(@text_change.ChangeSet::diff("aaaa", "aaaaa").sections(), [
    Keep(4),
    Replace(0, "a"),
  ])
  assert_eq(@text_change.ChangeSet::diff("aaaaa", "aaaa").sections(), [
    Keep(4),
    Replace(1, ""),
  ])
}

///|
test "diff never splits UTF-16 surrogate pairs" {
  // Shared leading surrogate: "😀" (D83D DE00) -> "😂" (D83D DE02)
  let shared_hi = @text_change.ChangeSet::diff("😀", "😂")
  assert_eq(shared_hi.sections(), [Replace(2, "😂")])
  assert_eq(shared_hi.apply("😀"), "😂")

  let shared_hi_ctx = @text_change.ChangeSet::diff("a😀b", "a😂b")
  assert_eq(shared_hi_ctx.sections(), [Keep(1), Replace(2, "😂"), Keep(1)])
  assert_eq(shared_hi_ctx.apply("a😀b"), "a😂b")

  // Shared trailing surrogate: "😀" (D83D DE00) -> "🨀" (D83E DE00)
  let shared_lo = @text_change.ChangeSet::diff("😀", "🨀")
  assert_eq(shared_lo.sections(), [Replace(2, "🨀")])
  assert_eq(shared_lo.apply("😀"), "🨀")

  let shared_lo_ctx = @text_change.ChangeSet::diff("a😀b", "a🨀b")
  assert_eq(shared_lo_ctx.sections(), [Keep(1), Replace(2, "🨀"), Keep(1)])
  assert_eq(shared_lo_ctx.apply("a😀b"), "a🨀b")

  // Surrogate pairs across binary-search threshold (> 32 code units)
  let base = "😀".repeat(60)
  let edited_mid = "😀".repeat(30) + "😂" + "😀".repeat(29)
  let cs_mid = @text_change.ChangeSet::diff(base, edited_mid)
  assert_eq(cs_mid.sections(), [Keep(60), Replace(2, "😂"), Keep(58)])
  assert_eq(cs_mid.apply(base), edited_mid)

  let edited_lo = "😀".repeat(30) + "🨀" + "😀".repeat(29)
  let cs_lo = @text_change.ChangeSet::diff(base, edited_lo)
  assert_eq(cs_lo.sections(), [Keep(60), Replace(2, "🨀"), Keep(58)])
  assert_eq(cs_lo.apply(base), edited_lo)
}

///|
test "diff rejects unpaired surrogates in replacement and handles ill-formed edges" {
  let lone_hi = "😀".unsafe_substring(start=0, end=1)
  let lone_lo = "😀".unsafe_substring(start=1, end=2)

  let invalid_cases = [
    ("abc", "a" + lone_hi + "c"),
    ("abc", "a" + lone_lo + "c"),
    ("😀", lone_hi),
    ("😀", lone_hi + "x"),
    ("x😀", "x" + lone_lo),
    (lone_lo, "a" + lone_lo),
    ("a" + lone_hi, "a" + lone_hi + lone_hi),
  ]
  for pair in invalid_cases {
    let (old_s, new_s) = pair
    let res : Result[@text_change.ChangeSet, @text_change.ChangeError] = Ok(
      @text_change.ChangeSet::diff(old_s, new_s),
    ) catch {
      e => Err(e)
    }
    assert_eq(res, Err(@text_change.ChangeError::InvalidText))
  }

  // Repairing a lone surrogate into valid UTF-16 succeeds and applies cleanly
  let repair1 = @text_change.ChangeSet::diff(lone_hi, "😀")
  assert_eq(repair1.sections(), [Replace(1, "😀")])
  assert_eq(repair1.apply(lone_hi), "😀")

  let repair2 = @text_change.ChangeSet::diff(lone_hi + "a", "😀")
  assert_eq(repair2.sections(), [Replace(2, "😀")])
  assert_eq(repair2.apply(lone_hi + "a"), "😀")

  let repair3 = @text_change.ChangeSet::diff("a" + lone_lo, "ab")
  assert_eq(repair3.sections(), [Replace(2, "ab")])
  assert_eq(repair3.apply("a" + lone_lo), "ab")

  // Identical strings containing lone surrogates return empty ChangeSet
  let same_ill = @text_change.ChangeSet::diff(lone_hi, lone_hi)
  assert_true(same_ill.is_empty())
  assert_eq(same_ill.apply(lone_hi), lone_hi)
}

///|
test "diff respects non-zero StringView slice offsets" {
  let a = "___hello world___"
  let b = "+++hello moon+++"
  let cs = @text_change.ChangeSet::diff(a[3:14], b[3:13])
  assert_eq(cs.sections(), [Keep(6), Replace(5, "moon")])
  assert_eq(cs.apply(a[3:14]), "hello moon")

  // Same backing string, different offsets must not trigger physical_equal fast path
  let shared = "abcde12345"
  let diff_slices = @text_change.ChangeSet::diff(shared[0:5], shared[5:10])
  assert_eq(diff_slices.sections(), [Replace(5, "12345")])
  assert_eq(diff_slices.apply(shared[0:5]), "12345")

  // Same backing string, identical slice offsets hits fast path
  let same_slices = @text_change.ChangeSet::diff(shared[2:7], shared[2:7])
  assert_true(same_slices.is_empty())

  // Long non-zero-offset views (> binary-search threshold)
  let pad_a = "XX" + "a".repeat(80) + "OLD" + "b".repeat(80) + "YY"
  let pad_b = "ZZZ" + "a".repeat(80) + "NEW!" + "b".repeat(80) + "W"
  let view_a = pad_a[2:pad_a.length() - 2]
  let view_b = pad_b[3:pad_b.length() - 1]
  let long_cs = @text_change.ChangeSet::diff(view_a, view_b)
  assert_eq(long_cs.sections(), [Keep(80), Replace(3, "NEW!"), Keep(80)])
  assert_eq(long_cs.apply(view_a), view_b.to_owned())
}

///|
test "diff boundary sweep across binary-search threshold" {
  let base = "0123456789".repeat(20) // 200 UTF-16 units
  let positions = [
    0, 1, 15, 31, 32, 33, 63, 64, 65, 99, 100, 167, 168, 198, 199,
  ]
  for pos in positions {
    let prefix = base.unsafe_substring(start=0, end=pos)
    let suffix_keep = base.unsafe_substring(start=pos, end=base.length())
    let suffix_drop = base.unsafe_substring(start=pos + 1, end=base.length())

    // Single-char replace
    let replaced = prefix + "X" + suffix_drop
    let cs_rep = @text_change.ChangeSet::diff(base, replaced)
    assert_eq(cs_rep.apply(base), replaced)
    assert_eq(cs_rep.invert(base).apply(replaced), base)
    assert_eq(cs_rep.iter().collect(), [
      { start: pos, end: pos + 1, text: "X", },
    ])

    // Single-char insert
    let inserted = prefix + "Z" + suffix_keep
    let cs_ins = @text_change.ChangeSet::diff(base, inserted)
    assert_eq(cs_ins.apply(base), inserted)
    assert_eq(cs_ins.invert(base).apply(inserted), base)
    assert_eq(cs_ins.iter().collect(), [{ start: pos, end: pos, text: "Z", }])

    // Single-char delete
    let deleted = prefix + suffix_drop
    let cs_del = @text_change.ChangeSet::diff(base, deleted)
    assert_eq(cs_del.apply(base), deleted)
    assert_eq(cs_del.invert(base).apply(deleted), base)
    assert_eq(cs_del.iter().collect(), [{ start: pos, end: pos + 1, text: "", }])
  }
}

///|
test "diff randomized round-trip and symmetry invariants" {
  let alphabet = ["a", "b", "😀", "😂", "🨀", "漢"]
  let mut seed : UInt32 = 0x9E3779B9U
  fn next_u32() -> UInt32 {
    seed = seed ^ (seed << 13)
    seed = seed ^ (seed >> 17)
    seed = seed ^ (seed << 5)
    seed
  }
  fn gen_string(max_units : Int32) -> String {
    let count = (next_u32() % (max_units.reinterpret_as_uint() + 1U)).reinterpret_as_int()
    let sb = StringBuilder()
    for _ in 0..<count {
      let idx = (next_u32() % alphabet.length().reinterpret_as_uint()).reinterpret_as_int()
      sb.write_string(alphabet[idx])
    }
    sb.to_string()
  }
  for _ in 0..<300 {
    let a = gen_string(90)
    let b = gen_string(90)
    let ab = @text_change.ChangeSet::diff(a, b)
    let ba = @text_change.ChangeSet::diff(b, a)
    assert_eq(ab.old_length, a.length())
    assert_eq(ab.new_length, b.length())
    assert_eq(ab.is_empty(), a == b)
    assert_eq(ab.apply(a), b)
    assert_eq(ab.invert(a).apply(b), a)
    assert_eq(ab, ba.invert(b))
    assert_true(ab.iter().count() <= 1)
  }
}
