# Changelog

All notable changes to `dowdiness/text_change` are documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.3.0] - 2026-12-26

### Added
- `ChangeSet::diff(old_source : StringView, next_source : StringView) -> ChangeSet raise ChangeError` for computing a minimal single-range, UTF-16-safe `ChangeSet` with an O(1) physical-equality fast path, surrogate-pair boundary clamping, unpaired-surrogate rejection, target-tuned prefix/suffix scanning (incremental-window binary search on JS; zero-allocation linear scan on Wasm, Wasm-GC, and Native), and benchmarks (`diff_bench_wbtest.mbt`) ([#5](https://github.com/dowdiness/text-change/pull/5)).

## [0.2.0] - 2026-12-19

### Changed
- **Breaking:** `ChangeSet::sections` changed from a public field to a `ChangeSet::sections(self) -> ReadOnlyArray[Section]` method that materializes flat `Section` values on demand. `ChangeSet` remains an abstract `pub struct` with O(1) read-only `old_length` and `new_length` fields.
- Stored inserted text internally as a persistent AVL-balanced, non-empty rope of UTF-16 string slices (`Leaf(String, Int32, Int32)` / `Concat`), eliminating O(N × M) string copying and V8 `ConsString` flattening during sequential `ChangeSet::compose` across JS, Wasm, Wasm-GC, and Native targets.
- Streamed `ChangeSet::compose` directly into a single-pass `SectionBuilder` without intermediate piece/section arrays, and flattened internal sections to `Keep | Delete | Replace`.
- Shrunk oversized internal section arrays on finalization (`capacity > 64 && length < capacity / 4`) to prevent retaining large backing buffers when many edits collapse into few sections.
- Accelerated UTF-16 validation with a portable 4-wide bitwise-OR BMP fast path, unified `project_range` into a single-pass scan, added `physical_equal` + `String::unsafe_range_equal` to rope equality, and added zero-allocation fast paths for full-delete/single-replace `apply` and single-leaf `Hash`.

### Added
- Whitebox tests for AVL rope balance, representation-independent `Eq` / `Hash`, multi-leaf UTF-16 surrogate boundaries, tiny-slice detachment, and backing-array capacity shrinking (`rope_wbtest.mbt`).
- Release benchmarks for `compose`, `compose + apply`, and `compose + sections()` (`compose_bench_wbtest.mbt`).

## [0.1.1] - 2026-12-19

### Changed
- Rewrote `README.mbt.md` (and synced `README.md`) for human readability with quick-start examples, constructor comparison, and clear projection/composition semantics ([#2](https://github.com/dowdiness/text-change/pull/2)).

### Added
- Strengthened contract and differential property test coverage for edit ordering, UTF-16 boundary validation, and offset/range projection (`contract_test.mbt`).

## [0.1.0] - 2026-12-19

### Added
- Initial release of `dowdiness/text_change`: a zero-dependency MoonBit library for normalized UTF-16 text changes (`ChangeSet`, `Edit`, `Section`, `Bias`, `ChangeError`).
- Constructors with UTF-16 validation: `ChangeSet(source~, edits~)`, `without_source`, `from_sections`, `empty`, `insert`, `delete`, `replace`, `replace_all`.
- Core operations: `apply`, `invert`, `compose`, `iter`, `is_empty`, `project_offset`, `project_range`, `overlaps`, `touches`, plus `Eq`, `Hash`, `Show`, `@debug.Debug`, and `@json.ToJson` / `@json.FromJson`.
