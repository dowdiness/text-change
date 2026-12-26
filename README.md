# dowdiness/text_change

An immutable, normalized UTF-16 `ChangeSet` library for editors, incremental parsers, and CRDTs — with **zero external dependencies**.

All offsets are UTF-16 code units, and every edit in a batch refers to the **same original document**.

## Quick Start

```mbt check
///|
test "create, apply, compose, and undo" {
  let source = "osc = 220Hz"

  // Apply edits in original-document coordinates (input order doesn't matter).
  let tune = @text_change.ChangeSet(source~, edits=[
    { start: 6, end: 11, text: "440Hz", },
    { start: 0, end: 3, text: "sub", },
  ])
  let tuned = tune.apply(source)
  assert_eq(tuned, "sub = 440Hz")

  // Compose sequential changes into one atomic ChangeSet.
  let comment = @text_change.ChangeSet::insert(
    old_length=tuned.length(),
    at=0,
    text="// ",
  )
  let combined = tune.compose(comment)
  assert_eq(combined.apply(source), "// sub = 440Hz")

  // Invert against the original text to get an exact undo change.
  assert_eq(combined.invert(source).apply("// sub = 440Hz"), source)

  // Or compute a minimal UTF-16-safe single-range diff from two full strings.
  let diff = @text_change.ChangeSet::diff(source, "osc = 440Hz")
  assert_eq(diff.sections(), [Keep(6), Replace(2, "44"), Keep(3)])
}
```

## Choosing a Constructor

Pick the constructor that matches what you have on hand:

| Constructor | Best for | What it checks |
| --- | --- | --- |
| `ChangeSet(source~, edits~)` | **Default choice** whenever you have the source text | Bounds, UTF-16 surrogate boundaries on every edit (even no-ops), malformed inserted UTF-16, overlaps, and duplicate insertions |
| `ChangeSet::diff(old, next)` | Turning two whole strings (e.g. FFI / controlled inputs) into a minimal single-range edit | Clamps prefix/suffix so UTF-16 surrogate pairs are never split; rejects unpaired surrogates in the replacement span |
| `without_source(old_length~, edits~)`<br>`insert` / `delete` / `replace` / `replace_all` | When you only know the document length | Same edit rules as above, without checking original surrogate boundaries until `apply` / `invert` |
| `from_sections(sections)`<br>`@json.from_json(json)` | Ordered `Keep` / `Replace` streams (e.g. CRDTs, serialization) | Non-negative lengths, overflow, and well-formed inserted UTF-16; adjacent insertions concatenate in stream order |

**How edit batches are normalized:**
- Each edit is validated in input order first (so the first invalid edit is reported), then validated no-ops are dropped.
- Remaining edits are sorted by `(start, end)`, overlaps and duplicate pure insertions at the same offset are rejected, and adjacent sections of the same kind are merged.
- A pure insertion at offset `p` and a replacement starting at `p` are allowed together — the insertion always comes before the replacement regardless of input order.
- Because every `ChangeSet` is stored in canonical normalized form, `Eq`, `Hash`, and `iter()` always reflect the normalized edits (neither the source text nor the raw input list is retained).

## Tracking Positions and Ranges

Use `project_offset` and `project_range` to move cursors, selections, AST spans, or pinned regions from the old document into the new one, and `overlaps` / `touches` to check whether a range was affected.

```mbt check
///|
test "track positions, ranges, and protected spans" {
  let source = "a😀b"
  let change = @text_change.ChangeSet(source~, edits=[
    { start: 3, end: 4, text: "B", },
    { start: 0, end: 1, text: "A", },
  ])
  assert_eq(change.apply(source), "A😀B")

  // The emoji span [1, 3) was untouched inside, though edits meet its edges.
  assert_false(change.overlaps(1, 3))
  assert_true(change.touches(1, 3))

  // Bias controls which side of a pure insertion an offset sticks to.
  let prefix = @text_change.ChangeSet::insert(
    old_length=source.length(),
    at=0,
    text="//",
  )
  assert_eq(prefix.project_offset(0, bias=Before), 0)
  assert_eq(prefix.project_offset(0, bias=After), 2)

  // Default project_range (start_bias=After, end_bias=Before) excludes
  // adjacent insertions outside the range; override biases when needed.
  assert_eq(prefix.project_range(0, 1), (2, 3))
  assert_eq(
    prefix.project_range(0, 1, start_bias=Before, end_bias=After),
    (0, 3),
  )
}
```

### Quick Rules for Projection & Range Checks

- **Pure insertions**: `Bias::Before` stays to the left of the inserted text; `Bias::After` (the default) moves to the right.
- **Replacements (`[start, end)` with `start < end`)**: `start` maps to the start of the replacement, `end` maps to its end, and offsets strictly inside snap to the start (`Before`) or end (`After`).
- **Ranges (`project_range`)**: Defaults to `start_bias=After` and `end_bias=Before` so insertions right outside a token or Pin do not expand it. Interior endpoints snap inward; if they cross, the range collapses at the projected start. For a zero-width cursor, pass the same bias for both ends.
- **`overlaps(start, end)` vs `touches(start, end)`**:
  - `overlaps` is `true` when an edit deletes part of `[start, end)` or inserts strictly inside it (ideal for **Pin protection** — when `overlaps` is `false`, `project_range` preserves the exact substring).
  - `touches` also returns `true` for edits meeting either edge (ideal for **incremental parser reuse**, where extending an identifier at its boundary invalidates reuse).

## Good to Know (Edge Cases)

### 1. Why `ChangeSet(source~, ...)` is safer than `without_source`
If two length-only edits replace the two UTF-16 halves of an emoji (`[0, 1)` and `[1, 2)` of `"😀"`), normalization merges them into a single `[0, 2)` replacement — so `apply` can no longer see the broken midpoint. Passing `source~` catches the split up front, without copying or scanning the whole document:

```mbt check
///|
test "catch surrogate splits before normalization" {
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

### 2. Projecting across multiple edits (`compose` vs step-by-step)
`a.compose(b).apply(s)` always produces the exact same text as `b.apply(a.apply(s))`, and `project_offset` agrees on every offset untouched by the composed change.

However, merging adjacent replacements erases intermediate boundaries. For example, inserting `"x"` before `"a"` and then replacing `"a"` with `"y"` composes to replacing `"a"` with `"xy"`: stepping through `a` then `b` maps offset `0` (`After`) to `1`, whereas the composed replacement maps `0` to `0`.

**Rule of thumb:** Use `compose` to combine text diffs cleanly; keep and project through the individual ordered `ChangeSet`s when tracking historical cursors, Range Pins, AI proposal rebasing, or AST identity baselines.

### 3. Document identity & host responsibilities
A `ChangeSet` only validates UTF-16 lengths and boundaries — it does not own document versions or causal history. Hosts (such as CRDTs or editors) are responsible for checking document identity and ordering versions. Also note that stricter consumers (like Loom's `DiagnosticFix`) should still enforce their own rules (such as rejecting empty edit lists or shared start offsets) before converting to a `ChangeSet`.
