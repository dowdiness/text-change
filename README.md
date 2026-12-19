# dowdiness/text_change

Immutable, normalized UTF-16 `ChangeSet` algebra for incremental parsers, CRDTs, and editors in MoonBit. Zero external dependencies.

## Features

- **Normalized representation**: Strictly alternating `Keep` / `Replace` sections in a `ReadOnlyArray[Section]`, guaranteeing canonical equality and hashing.
- **UTF-16 safety**: Rejects unpaired surrogates at construction time (`InvalidText`) and detects split surrogate pairs at `apply` / `invert` / `compose` time (`InvalidBoundary`).
- **Algebraic operations**: `apply`, `compose`, `invert`, `project_offset`, `project_range`, `overlaps`, `touches`, and zero-allocation `for edit in changes` iteration.
- **Interop traits**: `Eq`, `Hash`, `Compare`, `Show`, `Debug`, `Default` (`Bias`), `ToJson`, and `FromJson`.

## Usage

```mbt check
///|
test "basic change set workflow" {
  let src = "osc = 220Hz"
  let change = @text_change.ChangeSet::replace(
    old_length=src.length(),
    start=6,
    end=11,
    text="440Hz",
  )
  let next = change.apply(src)
  assert_eq(next, "osc = 440Hz")

  let comment = @text_change.ChangeSet::insert(
    old_length=next.length(),
    at=0,
    text="// ",
  )
  let combined = change.compose(comment)
  assert_eq(combined.apply(src), "// osc = 440Hz")
  assert_eq(combined.invert(src).apply("// osc = 440Hz"), src)
  assert_eq(combined.project_range(6, 11), (9, 14))
}
```