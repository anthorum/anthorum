#import "../src/frames.typ": draw-frame

#let f = (id: "f1", title: "Group", x: 10, y: 10, w: 600, h: 400)
#let normal = draw-frame(f)
#let empty = draw-frame((..f, title: ""))
#let long = draw-frame((..f, title: "A" * 300))

#box(width: 700pt, height: 500pt)[#normal #empty #long]

#assert.eq(type(normal), content)
#assert.eq(type(empty), content)
#assert.eq(type(long), content)
