///|
/// One section of a normalized, left-to-right UTF-16 text change.
#derive(Eq, Hash, @debug.Debug)
pub(all) enum Section {
  Keep(Int32)
  Replace(Int32, String)
}

///|
#derive(Eq, Hash)
priv enum InternalSection {
  Keep(Int32)
  Replace(Int32, InsertText?)
}

///|
fn opt_text_length(text : InsertText?) -> Int32 {
  match text {
    Some(rope) => rope.length()
    None => 0
  }
}

///|
fn opt_text_to_string(text : InsertText?) -> String {
  match text {
    Some(rope) => rope.to_string()
    None => ""
  }
}

///|
/// One half-open UTF-16 range replacement `[start, end)` -> `text`
/// in the original document's coordinate space.
#derive(Eq, Hash, Compare, @debug.Debug)
pub(all) struct Edit {
  start : Int32
  end : Int32
  text : String
}

///|
/// Number of UTF-16 code units deleted by this edit (`end - start`).
pub fn Edit::deleted_length(self : Edit) -> Int32 {
  self.end - self.start
}

///|
/// True when this edit neither deletes nor inserts any text.
pub fn Edit::is_noop(self : Edit) -> Bool {
  self.start == self.end && self.text == ""
}

///|
/// Which side of an insertion or replaced span a projected offset sticks to.
#derive(Eq, Hash, Compare, @debug.Debug)
pub(all) enum Bias {
  Before
  After
}

///|
pub impl Default for Bias with fn default() -> Bias {
  After
}

///|
/// Errors raised while constructing, applying, composing, inverting, or projecting a `ChangeSet`.
#derive(Eq, @debug.Debug)
pub(all) suberror ChangeError {
  InvalidLength
  OutOfBounds(start~ : Int32, end~ : Int32, old_length~ : Int32)
  Overlapping(index~ : Int32)
  DuplicateInsertion(offset~ : Int32)
  InvalidText
  LengthMismatch(expected~ : Int32, actual~ : Int32)
  InvalidBoundary(offset~ : Int32)
}

///|
pub impl Show for ChangeError with fn output(self, logger) {
  match self {
    InvalidLength => logger.write_string("invalid length or Int32 overflow")
    OutOfBounds(start~, end~, old_length~) =>
      logger.write_string(
        "range [\{start}, \{end}) is out of bounds for length \{old_length}",
      )
    Overlapping(index~) =>
      logger.write_string("overlapping edit at sorted index \{index}")
    DuplicateInsertion(offset~) =>
      logger.write_string("duplicate insertion at offset \{offset}")
    InvalidText =>
      logger.write_string("inserted text contains an unpaired UTF-16 surrogate")
    LengthMismatch(expected~, actual~) =>
      logger.write_string(
        "length mismatch: expected \{expected}, got \{actual}",
      )
    InvalidBoundary(offset~) =>
      logger.write_string("offset \{offset} splits a UTF-16 surrogate pair")
  }
}

///|
/// An immutable, normalized UTF-16 text change from `old_length` to `new_length`.
///
/// Invariants guaranteed by every constructor and operation:
/// - `old_length >= 0` and `new_length >= 0`
/// - No `Keep(0)` or `Replace(0, "")` sections
/// - Strictly alternating `Keep` and `Replace` sections
/// - Every inserted string is well-formed UTF-16
///
/// `old_length` and `new_length` are O(1) read-only fields on this abstract type;
/// inserted text is stored internally as a persistent balanced rope of `StringView`
/// leaves so `compose`, `apply`, `invert`, and projections stay zero-copy across
/// JS, Wasm, and Native targets. Call `sections()` to materialize flat `Section`s.
#derive(Eq, Hash)
pub struct ChangeSet {
  old_length : Int32
  new_length : Int32
  priv parts : ReadOnlyArray[InternalSection]
}

///|
/// Materialize the normalized left-to-right `Keep` / `Replace` sections.
pub fn ChangeSet::sections(self : ChangeSet) -> ReadOnlyArray[Section] {
  ReadOnlyArray::from_array(
    Array::makei(self.parts.length(), i => {
      match self.parts[i] {
        Keep(n) => Section::Keep(n)
        Replace(n, text) => Section::Replace(n, opt_text_to_string(text))
      }
    }),
  )
}

///|
pub impl @debug.Debug for ChangeSet with fn to_repr(self) {
  @debug.Repr::record({
    "old_length": @debug.Repr(self.old_length),
    "new_length": @debug.Repr(self.new_length),
    "sections": @debug.Repr(self.sections()),
  })
}

///|
pub impl Show for ChangeSet with fn output(self, logger) {
  logger.write_string("ChangeSet(\{self.old_length}->\{self.new_length}: [")
  for i, part in self.parts {
    if i > 0 {
      logger.write_string(", ")
    }
    match part {
      Keep(n) => logger.write_string("Keep(\{n})")
      Replace(n, text) => {
        logger.write_string("Replace(\{n}, ")
        Show::output(opt_text_to_string(text), logger)
        logger.write_string(")")
      }
    }
  }
  logger.write_string("])")
}

///|
pub impl @json.ToJson for Edit with fn to_json(self) -> Json {
  {
    "start": @json.ToJson::to_json(self.start),
    "end": @json.ToJson::to_json(self.end),
    "text": @json.ToJson::to_json(self.text),
  }
}

///|
pub impl @json.FromJson for Edit with fn from_json(json, path) -> Edit raise @json.JsonDecodeError {
  guard json is Object(obj) else {
    raise @json.JsonDecodeError((path, "Edit::from_json: expected object"))
  }
  guard obj.get("start") is Some(start_json) else {
    raise @json.JsonDecodeError((path, "Edit::from_json: missing 'start'"))
  }
  guard obj.get("end") is Some(end_json) else {
    raise @json.JsonDecodeError((path, "Edit::from_json: missing 'end'"))
  }
  guard obj.get("text") is Some(text_json) else {
    raise @json.JsonDecodeError((path, "Edit::from_json: missing 'text'"))
  }
  let start : Int32 = @json.FromJson::from_json(
    start_json,
    path.add_key("start"),
  )
  let end : Int32 = @json.FromJson::from_json(end_json, path.add_key("end"))
  let text : String = @json.FromJson::from_json(text_json, path.add_key("text"))
  { start, end, text, }
}

///|
pub impl @json.ToJson for Section with fn to_json(self) -> Json {
  match self {
    Keep(n) =>
      Json::array([@json.ToJson::to_json("keep"), @json.ToJson::to_json(n)])
    Replace(n, text) =>
      Json::array([
        @json.ToJson::to_json("replace"),
        @json.ToJson::to_json(n),
        @json.ToJson::to_json(text),
      ])
  }
}

///|
pub impl @json.FromJson for Section with fn from_json(json, path) -> Section raise @json.JsonDecodeError {
  guard json is Array(items) else {
    raise @json.JsonDecodeError((path, "Section::from_json: expected array"))
  }
  match items {
    [String("keep"), n_json] => {
      let n : Int32 = @json.FromJson::from_json(n_json, path.add_index(1))
      Keep(n)
    }
    [String("replace"), n_json, text_json] => {
      let n : Int32 = @json.FromJson::from_json(n_json, path.add_index(1))
      let text : String = @json.FromJson::from_json(
        text_json,
        path.add_index(2),
      )
      Replace(n, text)
    }
    _ =>
      raise @json.JsonDecodeError(
        (
          path, "Section::from_json: expected [\"keep\", n] or [\"replace\", n, text]",
        ),
      )
  }
}

///|
pub impl @json.ToJson for ChangeSet with fn to_json(self) -> Json {
  let sections : Array[Json] = Array::makei(self.parts.length(), i => {
    match self.parts[i] {
      Keep(n) => @json.ToJson::to_json(Section::Keep(n))
      Replace(n, text) =>
        @json.ToJson::to_json(Section::Replace(n, opt_text_to_string(text)))
    }
  })
  { "sections": Json::array(sections) }
}

///|
pub impl @json.FromJson for ChangeSet with fn from_json(json, path) -> ChangeSet raise @json.JsonDecodeError {
  guard json is Object(obj) else {
    raise @json.JsonDecodeError((path, "ChangeSet::from_json: expected object"))
  }
  guard obj.get("sections") is Some(sections_json) else {
    raise @json.JsonDecodeError(
      (path, "ChangeSet::from_json: missing 'sections'"),
    )
  }
  let sections : Array[Section] = @json.FromJson::from_json(
    sections_json,
    path.add_key("sections"),
  )
  ChangeSet::from_sections(sections[:]) catch {
    err => raise @json.JsonDecodeError((path, "ChangeSet::from_json: \{err}"))
  }
}

///|
pub extend Section with Eq::{equal, not_equal}

///|
pub extend Section with Hash::{hash_combine, hash}

///|
pub extend Section with @debug.Debug::{to_repr}

///|
pub extend Edit with Eq::{equal, not_equal}

///|
pub extend Edit with Hash::{hash_combine, hash}

///|
pub extend Edit with Compare::{compare, lt, le, gt, ge}

///|
pub extend Edit with @debug.Debug::{to_repr}

///|
pub extend Bias with Eq::{equal, not_equal}

///|
pub extend Bias with Hash::{hash_combine, hash}

///|
pub extend Bias with Compare::{compare, lt, le, gt, ge}

///|
pub extend Bias with @debug.Debug::{to_repr}

///|
pub extend ChangeError with Eq::{equal, not_equal}

///|
pub extend ChangeError with @debug.Debug::{to_repr}

///|
pub extend ChangeSet with Eq::{equal, not_equal}

///|
pub extend ChangeSet with Hash::{hash_combine, hash}

///|
pub extend ChangeSet with @debug.Debug::{to_repr}
