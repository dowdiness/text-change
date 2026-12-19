///|
test "normalization loses intermediate boundaries" {
  let c = @text_change.ChangeSet::without_source(old_length=2, edits=[
    { start: 0, end: 1, text: "a", },
    { start: 1, end: 2, text: "b", },
  ])
  assert_eq(c.apply("😀"), "ab")
  assert_eq(c.project_range(0, 1), (0, 0))
  assert_eq(c.project_range(1, 2), (2, 2))
  let a = @text_change.ChangeSet::insert(old_length=1, at=0, text="x")
  let b = @text_change.ChangeSet::replace(
    old_length=2,
    start=1,
    end=2,
    text="y",
  )
  let ab = a.compose(b)
  assert_eq(ab.sections(), [Replace(1, "xy")])
  assert_eq(ab.apply("a"), "xy")
  assert_eq(b.project_offset(a.project_offset(0, bias=After), bias=After), 1)
  assert_eq(ab.project_offset(0, bias=After), 0)
}

///|
test "original boundaries precede merging and no-op filtering" {
  for text in ["a", ""] {
    let left : @text_change.Edit = { start: 0, end: 1, text, }
    let right : @text_change.Edit = { start: 1, end: 2, text, }
    let point : @text_change.Edit = { start: 1, end: 1, text, }
    for
      edits in [
        [left, right],
        [right, left],
        [point],
        [point, right],
        [left, point],
      ] {
      let result = Ok(@text_change.ChangeSet(source="😀", edits=edits[:])) catch {
        e => Err(e)
      }
      assert_eq(
        result,
        Err(@text_change.ChangeError::InvalidBoundary(offset=1)),
      )
    }
  }
  let c = @text_change.ChangeSet(source="a😀🎵z", edits=[
    { start: 5, end: 6, text: "!", },
    { start: 0, end: 1, text: "?", },
    { start: 3, end: 5, text: "漢", },
  ])
  assert_eq(c.apply("a😀🎵z"), "?😀漢!")
  assert_true(@text_change.ChangeSet(source="", edits=[]).is_empty())
  let bad = String::from_array([Int32::unsafe_to_char(0xD83D)])
  let result = Ok(
    @text_change.ChangeSet(source="", edits=[{ start: 0, end: 0, text: bad, }]),
  ) catch {
    e => Err(e)
  }
  assert_eq(result, Err(@text_change.ChangeError::InvalidText))
  let outside = Ok(
    @text_change.ChangeSet(source="😀", edits=[
      { start: 3, end: 3, text: "", },
    ]),
  ) catch {
    e => Err(e)
  }
  assert_true(outside is Err(OutOfBounds(..)))
  let mismatch = Ok(c.apply("")) catch { e => Err(e) }
  assert_true(mismatch is Err(LengthMismatch(..)))
}

///|
test "ordered JSON and unordered edits" {
  let decoded : @text_change.ChangeSet = @json.from_json({
    "sections": [["replace", 0, "b"], ["replace", 0, "a"]],
  })
  assert_eq(decoded.sections(), [Replace(0, "ba")])
  let i : @text_change.Edit = { start: 0, end: 0, text: "i", }
  let r : @text_change.Edit = { start: 0, end: 1, text: "R", }
  let c = @text_change.ChangeSet(source="a", edits=[i, r])
  assert_eq(c, @text_change.ChangeSet(source="a", edits=[r, i]))
  assert_eq(c.apply("a"), "iR")
  let duplicate = Ok(@text_change.ChangeSet(source="a", edits=[i, i])) catch {
    e => Err(e)
  }
  assert_true(duplicate is Err(DuplicateInsertion(..)))
}

///|
test "range affinity and collapse" {
  let c = @text_change.ChangeSet(source="ab", edits=[
    { start: 0, end: 1, text: "A", },
    { start: 1, end: 2, text: "B", },
  ])
  assert_eq(c.sections(), [Replace(2, "AB")])
  assert_eq(c.project_range(0, 1), (0, 0))
  assert_eq(c.project_range(1, 2), (2, 2))
  assert_eq(c.project_range(1, 1, start_bias=Before, end_bias=After), (0, 2))
  assert_eq(c.project_range(0, 2), (0, 2))
  assert_true(c.overlaps(1, 1))
  let ins = @text_change.ChangeSet::insert(old_length=2, at=1, text="x")
  assert_true(ins.overlaps(0, 2))
  assert_false(ins.overlaps(1, 1))
  assert_true(ins.touches(1, 1))
  assert_eq(ins.project_range(1, 1), (2, 2))
  assert_eq(ins.project_range(1, 1, start_bias=Before, end_bias=Before), (1, 1))
  assert_eq(ins.project_range(1, 1, start_bias=After, end_bias=After), (2, 2))
  assert_eq(
    @text_change.ChangeSet::delete(old_length=2, start=0, end=2).project_range(
      0, 2,
    ),
    (0, 0),
  )
  for p in [-1, 3] {
    let o = Ok(c.project_offset(p)) catch { e => Err(e) }
    let r = Ok(c.project_range(p, p)) catch { e => Err(e) }
    assert_true(o is Err(OutOfBounds(..)))
    assert_true(r is Err(OutOfBounds(..)))
  }
}

///|
test "insertions merged at either replacement edge follow replacement affinity" {
  let replacement : @text_change.Edit = { start: 0, end: 1, text: "X", }
  for p in [0, 1] {
    let c = @text_change.ChangeSet(source="ab", edits=[
      replacement,
      { start: p, end: p, text: "i", },
    ])
    let text = if p == 0 { "iX" } else { "Xi" }
    assert_eq(c.sections(), [Replace(1, text), Keep(1)])
    let expected = if p == 0 { 0 } else { 2 }
    assert_eq(c.project_offset(p, bias=Before), expected)
    assert_eq(c.project_offset(p, bias=After), expected)
  }
}

///|
test "boundary errors follow input order even for no-ops" {
  for (first, second) in [(3, 1), (1, 3)] {
    let result = Ok(
      @text_change.ChangeSet(source="😀😀", edits=[
        { start: first, end: first, text: "", },
        { start: second, end: second, text: "", },
      ]),
    ) catch {
      e => Err(e)
    }
    assert_eq(
      result,
      Err(@text_change.ChangeError::InvalidBoundary(offset=first)),
    )
  }
}
