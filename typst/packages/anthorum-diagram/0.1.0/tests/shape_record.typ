#import "../src/shape_record.typ": record-shape

#let base = (w: 200, h: 140, title: "User", rows: ("id: int", "name: text"), sections: (1,), color: none)
#context {
  let s = measure(record-shape(base))
  assert.eq(s.width, 200pt)
  assert.eq(s.height, 140pt)
}

#context {
  let s = measure(record-shape((..base, rows: (), sections: ())))
  assert.eq(s.width, 200pt)
  assert.eq(s.height, 140pt)
}

#context {
  let s = measure(record-shape((..base, h: 100, rows: range(20).map(i => "row"), sections: ())))
  assert.eq(s.width, 200pt)
  assert.eq(s.height, 100pt)
}

#context {
  let s = measure(record-shape((..base, sections: (5,))))
  assert.eq(s.width, 200pt)
  assert.eq(s.height, 140pt)
}

#context {
  let s = measure(record-shape((..base, color: "#00aa00")))
  assert.eq(s.width, 200pt)
  assert.eq(s.height, 140pt)
}
