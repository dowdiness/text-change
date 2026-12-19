///|
test "single-edit constructors and apply" {
  let src = "osc = 220Hz"
  let r = @text_change.ChangeSet::replace(
    old_length=src.length(),
    start=6,
    end=11,
    text="440Hz",
  )
  assert_eq(r.apply(src), "osc = 440Hz")
  assert_eq(r.old_length, 11)
  assert_eq(r.new_length, 11)
  assert_false(r.is_empty())

  let ins = @text_change.ChangeSet::insert(
    old_length=src.length(),
    at=0,
    text="// ",
  )
  assert_eq(ins.apply(src), "// osc = 220Hz")

  let del = @text_change.ChangeSet::delete(
    old_length=src.length(),
    start=3,
    end=11,
  )
  assert_eq(del.apply(src), "osc")

  let all = @text_change.ChangeSet::replace_all(
    old_length=src.length(),
    text="sub = 110Hz",
  )
  assert_eq(all.apply(src), "sub = 110Hz")

  let emp = @text_change.ChangeSet::empty(src.length())
  assert_true(emp.is_empty())
  assert_eq(emp.apply(src), src)

  let emp0 = @text_change.ChangeSet::empty(0)
  assert_true(emp0.is_empty())
  assert_eq(emp0.apply(""), "")
}

///|
test "ChangeSet sorts unsorted edits, merges adjacent edits, and filters noops" {
  let src = "abcdef"
  let cs = @text_change.ChangeSet(source=src, edits=[
    { start: 4, end: 6, text: "EF", },
    { start: 2, end: 2, text: "", },
    { start: 0, end: 2, text: "AB", },
    { start: 2, end: 4, text: "CD", },
  ])
  assert_eq(cs.apply(src), "ABCDEF")
  // All three adjacent replacements normalize into one Replace section.
  assert_eq(cs.sections(), [@text_change.Section::Replace(6, "ABCDEF")])

  // Out-of-bounds noop is still rejected.
  let bad : Result[@text_change.ChangeSet, @text_change.ChangeError] = Ok(
    @text_change.ChangeSet::without_source(old_length=4, edits=[
      { start: 5, end: 5, text: "", },
    ]),
  ) catch {
    err => Err(err)
  }
  assert_eq(
    bad,
    Err(@text_change.ChangeError::OutOfBounds(start=5, end=5, old_length=4)),
  )
}

///|
test "ChangeSet rejects duplicate insertions, overlaps, and malformed UTF-16" {
  let dup : Result[@text_change.ChangeSet, @text_change.ChangeError] = Ok(
    @text_change.ChangeSet::without_source(old_length=5, edits=[
      { start: 2, end: 2, text: "a", },
      { start: 2, end: 2, text: "b", },
    ]),
  ) catch {
    err => Err(err)
  }
  assert_eq(dup, Err(@text_change.ChangeError::DuplicateInsertion(offset=2)))

  let overlap : Result[@text_change.ChangeSet, @text_change.ChangeError] = Ok(
    @text_change.ChangeSet::without_source(old_length=5, edits=[
      { start: 1, end: 4, text: "x", },
      { start: 3, end: 5, text: "y", },
    ]),
  ) catch {
    err => Err(err)
  }
  assert_eq(overlap, Err(@text_change.ChangeError::Overlapping(index=1)))

  let unpaired_high = String::from_array([Int32::unsafe_to_char(0xD83D)])
  let bad_text : Result[@text_change.ChangeSet, @text_change.ChangeError] = Ok(
    @text_change.ChangeSet::insert(old_length=3, at=1, text=unpaired_high),
  ) catch {
    err => Err(err)
  }
  assert_eq(bad_text, Err(@text_change.ChangeError::InvalidText))
}

///|
test "apply and compose detect UTF-16 surrogate pair splits" {
  // "a😀b" has UTF-16 code units: [0]='a', [1]=0xD83D, [2]=0xDE00, [3]='b'
  let src = "a😀b"
  assert_eq(src.length(), 4)

  // Inserting at offset 2 (middle of surrogate pair) builds fine but fails on apply.
  let split_insert = @text_change.ChangeSet::insert(
    old_length=4,
    at=2,
    text="X",
  )
  let res : Result[String, @text_change.ChangeError] = Ok(
    split_insert.apply(src),
  ) catch {
    err => Err(err)
  }
  assert_eq(res, Err(@text_change.ChangeError::InvalidBoundary(offset=2)))

  // Deleting half of a surrogate pair also raises InvalidBoundary.
  let split_del = @text_change.ChangeSet::delete(old_length=4, start=1, end=2)
  let res2 : Result[String, @text_change.ChangeError] = Ok(split_del.apply(src)) catch {
    err => Err(err)
  }
  assert_eq(res2, Err(@text_change.ChangeError::InvalidBoundary(offset=2)))

  // Composing a change that splits an inserted emoji raises InvalidBoundary.
  let first = @text_change.ChangeSet::insert(old_length=2, at=1, text="😀")
  let bad_second = @text_change.ChangeSet::delete(old_length=4, start=1, end=2)
  let composed : Result[@text_change.ChangeSet, @text_change.ChangeError] = Ok(
    first.compose(bad_second),
  ) catch {
    err => Err(err)
  }
  assert_eq(composed, Err(@text_change.ChangeError::InvalidBoundary(offset=2)))
}

///|
test "unsorted construction and iter" {
  let cs = @text_change.ChangeSet::without_source(old_length=11, edits=[
    { start: 6, end: 11, text: "world", },
    { start: 0, end: 5, text: "hello", },
  ])
  assert_eq(cs.apply("12345 67890"), "hello world")

  let collected : Array[@text_change.Edit] = []
  for edit in cs {
    collected.push(edit)
  }
  assert_eq(collected, [
    { start: 0, end: 5, text: "hello", },
    { start: 6, end: 11, text: "world", },
  ])
  assert_eq(collected[0].deleted_length(), 5)
}

///|
test "project_offset, project_range, overlaps, and touches" {
  let src = "osc = 440Hz"
  // Insert "// " before, and ";" after "440Hz"
  let cs = @text_change.ChangeSet(source=src, edits=[
    { start: 6, end: 6, text: "/* */", },
    { start: 11, end: 11, text: ";", },
  ])
  // Pure insertion at start=6: Before stays at 6, After moves to 11.
  assert_eq(cs.project_offset(6, bias=Before), 6)
  assert_eq(cs.project_offset(6, bias=After), 11)
  // Default project_range uses start_bias=After, end_bias=Before:
  // "440Hz" ([6, 11)) moves to [11, 16) without absorbing either adjacent insertion.
  assert_eq(cs.project_range(6, 11), (11, 16))
  // Opting into end_bias=After includes the trailing insertion at 11.
  assert_eq(cs.project_range(6, 11, end_bias=After), (11, 17))

  // overlaps (Pin protection) vs touches (parser reuse) on [6, 11):
  assert_false(cs.overlaps(6, 11))
  assert_true(cs.touches(6, 11))

  // An edit inside [6, 11) both overlaps and touches.
  let inner = @text_change.ChangeSet::replace(
    old_length=src.length(),
    start=7,
    end=9,
    text="88",
  )
  assert_true(inner.overlaps(6, 11))
  assert_true(inner.touches(6, 11))
  assert_eq(inner.project_range(6, 11), (6, 11))
}

///|
test "JSON round-trip, Show, Hash, and Default" {
  let cs = @text_change.ChangeSet::without_source(old_length=10, edits=[
    { start: 2, end: 5, text: "xyz", },
    { start: 8, end: 8, text: "!", },
  ])
  let encoded = @json.ToJson::to_json(cs)
  let decoded : @text_change.ChangeSet = @json.from_json(encoded)
  assert_eq(decoded, cs)

  // Normalized ChangeSets produce identical hashes.
  let via_sections = @text_change.ChangeSet::from_sections([
    Keep(2),
    Replace(1, "x"),
    Replace(2, "yz"),
    Keep(3),
    Replace(0, "!"),
    Keep(2),
  ])
  assert_eq(cs, via_sections)
  assert_eq(Hash::hash(cs), Hash::hash(via_sections))

  // Bias default is After.
  let default_bias : @text_change.Bias = Default::default()
  assert_eq(default_bias, @text_change.Bias::After)

  // Invalid JSON sections fail decode.
  let bad_json : Json = { "sections": [["keep", -1]] }
  let bad_decoded : Result[@text_change.ChangeSet, @json.JsonDecodeError] = Ok(
    @json.from_json(bad_json),
  ) catch {
    err => Err(err)
  }
  assert_true(bad_decoded is Err(_))
}

///|
fn lcg_next(state : Ref[UInt32]) -> UInt32 {
  state.val = state.val * 1664525U + 1013904223U
  state.val
}

///|
fn rand_int(state : Ref[UInt32], upper : Int32) -> Int32 {
  if upper <= 0 {
    return 0
  }
  (lcg_next(state) % upper.reinterpret_as_uint()).reinterpret_as_int()
}

///|
let alphabet : ReadOnlyArray[String] = [
  "a", "b", "c", "漢", "😀", "🎵", " ",
]

///|
fn random_string(state : Ref[UInt32], max_atoms : Int32) -> String {
  let n = rand_int(state, max_atoms + 1)
  let b = StringBuilder()
  for _ in 0..<n {
    b.write_string(alphabet[rand_int(state, alphabet.length())])
  }
  b.to_string()
}

///|
fn valid_boundaries(s : String) -> Array[Int32] {
  let out : Array[Int32] = [0]
  let mut i = 0
  while i < s.length() {
    let u = s[i].to_int()
    if u >= 0xD800 && u <= 0xDBFF {
      i += 2
    } else {
      i += 1
    }
    out.push(i)
  }
  out
}

///|
fn random_change_set(
  state : Ref[UInt32],
  source : String,
) -> (@text_change.ChangeSet, String) raise {
  let bounds = valid_boundaries(source)
  let sections : Array[@text_change.Section] = []
  let edits : Array[@text_change.Edit] = []
  let mut bi = 0
  while bi < bounds.length() {
    let start = bounds[bi]
    // Choose insertion independently so it can meet either edge of a replacement.
    if rand_int(state, 3) == 0 {
      let text = random_string(state, 2)
      edits.push({ start, end: start, text, })
      sections.push(Replace(0, text))
    }
    if bi + 1 == bounds.length() {
      break
    }
    let next = bi + 1 + rand_int(state, bounds.length() - 1 - bi)
    let end = bounds[next]
    if rand_int(state, 5) < 3 {
      let text = random_string(state, 3)
      edits.push({ start, end, text, })
      sections.push(Replace(end - start, text))
    } else {
      sections.push(Keep(end - start))
    }
    bi = next
  }
  // Splice right to left in original coordinates before shuffling the input.
  let mut expected = source
  for e in edits.rev() {
    expected = expected[:e.start].to_owned() +
      e.text +
      expected[e.end:].to_owned()
  }
  for i = edits.length() - 1; i > 0; i = i - 1 {
    let j = rand_int(state, i + 1)
    let tmp = edits[i]
    edits[i] = edits[j]
    edits[j] = tmp
  }
  let cs = @text_change.ChangeSet::from_sections(sections[:])
  let rebuilt = @text_change.ChangeSet(source~, edits=edits[:])
  assert_eq(rebuilt, cs)
  assert_eq(Hash::hash(rebuilt), Hash::hash(cs))
  assert_eq(@text_change.ChangeSet::from_sections(cs.sections()[:]), cs)
  assert_eq(rebuilt.apply(source), expected)
  check_protected_ranges(source, rebuilt, expected)
  (rebuilt, expected)
}

///|
fn check_protected_ranges(
  source : String,
  change : @text_change.ChangeSet,
  expected : String,
) -> Unit raise {
  let bounds = valid_boundaries(source)
  for p in bounds {
    for q in bounds {
      if p < q && !change.overlaps(p, q) {
        let (u, v) = change.project_range(p, q)
        assert_eq(source[p:q].to_owned(), expected[u:v].to_owned())
      }
    }
  }
}

///|
test "algebraic axioms: identity, associativity, apply, invert, and projection law" {
  let rng : Ref[UInt32] = { val: 0xC0FFEE42U, }
  for _ in 0..<1000 {
    let s0 = random_string(rng, 8)
    let (a, s1) = random_change_set(rng, s0)
    let (b, s2) = random_change_set(rng, s1)
    let (c, s3) = random_change_set(rng, s2)

    // 1. Identity
    let id0 = @text_change.ChangeSet::empty(s0.length())
    let id1 = @text_change.ChangeSet::empty(s1.length())
    assert_eq(id0.compose(a), a)
    assert_eq(a.compose(id1), a)

    // 2. Apply homomorphism
    let ab = a.compose(b)
    assert_eq(ab.apply(s0), s2)
    let bounds = valid_boundaries(s0)
    for i = 1; i < bounds.length(); i = i + 1 {
      let p = bounds[i] - 1
      if p > bounds[i - 1] {
        let result = Ok(
          @text_change.ChangeSet(source=s0, edits=[
            { start: p, end: p, text: "x", },
          ]),
        ) catch {
          e => Err(e)
        }
        assert_eq(
          result,
          Err(@text_change.ChangeError::InvalidBoundary(offset=p)),
        )
      }
    }
    check_protected_ranges(s0, ab, s2)

    // 3. Associativity
    let ab_c = ab.compose(c)
    let a_bc = a.compose(b.compose(c))
    assert_eq(ab_c, a_bc)
    assert_eq(ab_c.apply(s0), s3)

    // 4. Invertibility
    let inv_a = a.invert(s0)
    assert_eq(inv_a.apply(s1), s0)
    assert_eq(a.compose(inv_a).apply(s0), s0)
    assert_eq(inv_a.compose(a).apply(s1), s1)

    // 5. Projection monotonicity and document bounds:
    //    - project_offset is monotonic in offset and in bias (Before <= After)
    //    - on untouched offsets (!ab.touches(p, p)), ab(p) == b(a(p)) holds strictly
    let mut prev_before = 0
    let mut prev_after = 0
    for p in 0..<=s0.length() {
      let lo = ab.project_offset(p, bias=Before)
      let hi = ab.project_offset(p, bias=After)
      assert_true(0 <= lo && lo <= hi && hi <= ab.new_length)
      assert_true(prev_before <= lo)
      assert_true(prev_after <= hi)
      prev_before = lo
      prev_after = hi
      for bias in [@text_change.Bias::Before, @text_change.Bias::After] {
        let stepped = b.project_offset(a.project_offset(p, bias~), bias~)
        assert_true(0 <= stepped && stepped <= ab.new_length)
        if !ab.touches(p, p) {
          assert_eq(ab.project_offset(p, bias~), stepped)
        }
      }
    }
  }
}

///|
test "insertion and replacement at the same offset apply insertion first" {
  let src = "abcde"
  // Supplied in either order, the insertion at 2 precedes the replacement of [2, 4).
  let cs = @text_change.ChangeSet(source=src, edits=[
    { start: 2, end: 4, text: "X", },
    { start: 2, end: 2, text: "i", },
  ])
  assert_eq(cs.apply(src), "abiXe")
  assert_eq(cs.sections(), [Keep(2), Replace(2, "iX"), Keep(1)])

  // A second insertion at the same offset is still a duplicate.
  let dup : Result[@text_change.ChangeSet, @text_change.ChangeError] = Ok(
    @text_change.ChangeSet::without_source(old_length=5, edits=[
      { start: 2, end: 2, text: "a", },
      { start: 2, end: 4, text: "X", },
      { start: 2, end: 2, text: "b", },
    ]),
  ) catch {
    err => Err(err)
  }
  assert_eq(dup, Err(@text_change.ChangeError::DuplicateInsertion(offset=2)))

  // Two replacements starting at the same offset still overlap.
  let two_replacements : Result[
    @text_change.ChangeSet,
    @text_change.ChangeError,
  ] = Ok(
    @text_change.ChangeSet::without_source(old_length=5, edits=[
      { start: 2, end: 3, text: "a", },
      { start: 2, end: 4, text: "b", },
    ]),
  ) catch {
    err => Err(err)
  }
  assert_eq(
    two_replacements,
    Err(@text_change.ChangeError::Overlapping(index=1)),
  )
}

///|
test "overlaps and touches reject invalid ranges" {
  let cs = @text_change.ChangeSet::replace(
    old_length=5,
    start=0,
    end=5,
    text="x",
  )
  for range in [(0, 6), (-1, 2), (3, 2)] {
    let (start, end) = range
    let o : Result[Bool, @text_change.ChangeError] = Ok(cs.overlaps(start, end)) catch {
      err => Err(err)
    }
    assert_eq(
      o,
      Err(@text_change.ChangeError::OutOfBounds(start~, end~, old_length=5)),
    )
    let t : Result[Bool, @text_change.ChangeError] = Ok(cs.touches(start, end)) catch {
      err => Err(err)
    }
    assert_eq(
      t,
      Err(@text_change.ChangeError::OutOfBounds(start~, end~, old_length=5)),
    )
  }
  // Boundary values stay valid.
  assert_true(cs.overlaps(0, 5))
  assert_false(cs.overlaps(5, 5))
  assert_true(cs.touches(5, 5))
}
