///|
fn bench_compose_after_large_insert(
  b : @bench.T,
  payload : Int32,
  count : Int32,
) -> Unit {
  let big = "a".repeat(payload)
  b.bench(() => {
    let mut changes = try! ChangeSet::empty(0)
    let first = try! ChangeSet::from_sections([Replace(0, big)])
    changes = try! changes.compose(first)
    for i in 0..<count {
      let pos = payload + i
      let step = try! ChangeSet::from_sections([
        Keep(pos),
        Replace(0, "x"),
        Keep(changes.new_length - pos),
      ])
      changes = try! changes.compose(step)
    }
    b.keep(changes)
  })
}

///|
test "compose: 1Mi UTF16 units then 1000 inserts" (b : @bench.T) {
  bench_compose_after_large_insert(b, 1048576, 1000)
}

///|
test "compose: 1000 inserts" (b : @bench.T) {
  bench_compose_after_large_insert(b, 0, 1000)
}

///|
test "compose: 1Mi UTF16 units then 1000 mid-splits" (b : @bench.T) {
  let big = "a".repeat(1048576)
  b.bench(() => {
    let mut changes = try! ChangeSet::from_sections([Replace(0, big)])
    for i in 0..<1000 {
      let pos = 524288 + i
      let step = try! ChangeSet::from_sections([
        Keep(pos),
        Replace(0, "x"),
        Keep(changes.new_length - pos),
      ])
      changes = try! changes.compose(step)
    }
    b.keep(changes)
  })
}

///|
test "compose + apply: 1Mi UTF16 units then 1000 inserts" (b : @bench.T) {
  let big = "a".repeat(1048576)
  b.bench(() => {
    let mut changes = try! ChangeSet::from_sections([Replace(0, big)])
    for i in 0..<1000 {
      let pos = 1048576 + i
      let step = try! ChangeSet::from_sections([
        Keep(pos),
        Replace(0, "x"),
        Keep(changes.new_length - pos),
      ])
      changes = try! changes.compose(step)
    }
    b.keep(try! changes.apply(""))
  })
}

///|
test "compose + sections: 1Mi UTF16 units then 1000 inserts" (b : @bench.T) {
  let big = "a".repeat(1048576)
  b.bench(() => {
    let mut changes = try! ChangeSet::from_sections([Replace(0, big)])
    for i in 0..<1000 {
      let pos = 1048576 + i
      let step = try! ChangeSet::from_sections([
        Keep(pos),
        Replace(0, "x"),
        Keep(changes.new_length - pos),
      ])
      changes = try! changes.compose(step)
    }
    b.keep(changes.sections())
  })
}
