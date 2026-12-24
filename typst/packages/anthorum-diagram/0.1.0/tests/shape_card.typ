#import "../src/shape_card.typ": card-shape

#let n = (w: 240, h: 120, title: "Alpha", body: "first line\nsecond\nthird", color: none)
#context {
  let s = measure(card-shape(n))
  assert.eq(s.width, 240pt)
  assert.eq(s.height, 120pt)
}

#context {
  let s = measure(card-shape((..n, color: "#ff0000")))
  assert.eq(s.width, 240pt)
  assert.eq(s.height, 120pt)
}

#context {
  let long-title = "A" * 200
  let s = measure(card-shape((w: 240, h: 120, title: long-title, body: "", color: none)))
  assert.eq(s.width, 240pt)
  assert.eq(s.height, 120pt)
}

#context {
  let s = measure(card-shape((w: 240, h: 120, title: "Alpha", color: none)))
  assert.eq(s.width, 240pt)
  assert.eq(s.height, 120pt)
}
