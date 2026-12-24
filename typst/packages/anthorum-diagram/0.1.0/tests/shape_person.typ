#import "../src/shape_person.typ": person-shape

#let n = (w: 200, h: 80, title: "Ada Lovelace", body: "1815-1852", color: none)
#context {
  let s = measure(person-shape(n))
  assert.eq(s.width, 200pt)
  assert.eq(s.height, 80pt)
}

#context {
  let s = measure(person-shape((..n, body: "")))
  assert.eq(s.width, 200pt)
  assert.eq(s.height, 80pt)
}

#context {
  let s = measure(person-shape((..n, color: "#3366cc")))
  assert.eq(s.width, 200pt)
  assert.eq(s.height, 80pt)
}

#context {
  let s = measure(person-shape((..n, title: "A" * 120)))
  assert.eq(s.width, 200pt)
  assert.eq(s.height, 80pt)
}
