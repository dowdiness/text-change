# dowdiness/text_change

An immutable UTF-16 change set for editors, parsers and CRDTs. No external dependencies.
Offsets count code units. All edits refer to the same original document.

```mbt check
///|
test "construct, project and undo" {
  let source = "a😀b"
  let change = @text_change.ChangeSet(source~, edits=[
    { start: 3, end: 4, text: "B", },
    { start: 0, end: 1, text: "A", },
  ])
  assert_eq(change.apply(source), "A😀B")
  assert_false(change.overlaps(1, 3))
  assert_true(change.touches(1, 3))
  let prefix = @text_change.ChangeSet::without_source(old_length=4, edits=[
    { start: 0, end: 0, text: "//", },
  ])
  let stream = @text_change.ChangeSet::from_sections([
    Replace(0, "/"),
    Replace(0, "/"),
    Keep(4),
  ])
  assert_eq(prefix, stream)
  assert_eq(prefix.project_offset(0, bias=After), 2)
  assert_eq(
    prefix.project_range(0, 1, start_bias=Before, end_bias=After),
    (0, 3),
  )
  let combined = change.compose(prefix)
  assert_eq(combined.apply(source), "//A😀B")
  assert_eq(combined.invert(source).apply("//A😀B"), source)
}

///|
test "reject a split before merging" {
  let result = Ok(
    @text_change.ChangeSet(source="😀", edits=[
      { start: 0, end: 1, text: "a", },
      { start: 1, end: 2, text: "b", },
    ]),
  ) catch {
    e => Err(e)
  }
  assert_eq(result, Err(@text_change.ChangeError::InvalidBoundary(offset=1)))
}
```

## Choosing a constructor

- Prefer `ChangeSet(source~, edits~)`. It checks bounds and both original endpoints
  against the source, even for empty no-ops. It neither copies nor scans the
  whole source for validation. Supply well-formed source text.
- `ChangeSet::without_source(old_length~, edits~)` and the single-edit helpers need
  only a length. Both edit collection APIs check individual edits in input
  order and report the first failing edit. They discard validated no-ops,
  sort by start then end, then reject overlaps and duplicate pure insertions.
  The index in `Overlapping` refers to this sorted list. An insertion precedes
  a replacement at the same start regardless of input order.
  Loom DiagnosticFix must still reject empty lists and all shared starts
  before conversion, including conflicts involving no-ops.
- `from_sections` consumes an ordered stream. JSON decoding uses this same
  policy for the `sections` array. Adjacent insertions concatenate in order.
  Both paths lack source checks.

Construction rejects negative lengths, length overflow and malformed inserted
UTF-16. Normalization drops empty sections and merges neighboring sections of
the same kind. Equality and hashing use normalized sections and lengths.
Iteration yields normalized original-coordinate edits. Neither source nor
input edit list is retained.

`apply` and `invert` check source length and surviving section boundaries.
Two length-only deletions of the separate halves of an emoji merge into one
valid whole deletion. The lost boundary cannot be checked later. Length
alone cannot establish document identity. Hosts own versions and causal history.

## Projection and composition

For valid sequential applications, `a.compose(b).apply(s)` yields the same
text as `b.apply(a.apply(s))`. Composition checks intermediate lengths and
cuts through inserted text. It cannot check unseen source text.

Offsets are bounds-checked and monotone for each bias. Projection uses
normalized sections. Only a surviving pure insertion lets `Before` stay left
and `After` (default) move right at the insertion point. An insertion merged
with a neighboring replacement follows the replacement rules. For example,
replacing a with X in ab and inserting i at offset 1 in the same change
produces `Replace(1, "Xi")` followed by `Keep(1)`. Both biases map 1 to 2.

Replacement endpoints map to corresponding endpoints. Interior offsets snap
left or right by bias. Default ranges (After/Before) exclude pure insertions
at either edge and snap interior endpoints inward. Before/After snaps them
outward. Crossed endpoints collapse at the projected start. Use the same
bias on both ends for a cursor.

Adjacent edits a→A and b→B become one replacement of ab with AB. The default
projections of [0,1) and [1,2) are [0,0) and [2,2). Loom identity tracking
previously used After at both insertion edges and Before/After for replacement
interiors. Choose explicitly by endpoint context to retain that policy where
boundaries survive.

For a nonempty valid range, `overlaps` detects deleted content or an insertion
strictly inside. Without overlap, default projection preserves the substring.
For a point, only a replacement straddling it overlaps. `touches` also counts
edge contact. For two steps, projections agree at offsets untouched by the
composition. At touched offsets even the composed bias interval can miss the
sequential result. Insert x before a, then replace a with y. Offset 0 with
After goes to 1 then 1. The composed replacement a→xy maps 0 to 0 for both
biases. Project through ordered changes for historical Range Pins, selections,
proposal rebasing and identity realignment. Preserve separate steps when
individual boundaries matter.
