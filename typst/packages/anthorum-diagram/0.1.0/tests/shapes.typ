#import "../src/shapes.typ": draw-node

#let node(shape) = (
  id: "n1",
  x: 10,
  y: 20,
  w: 120,
  h: 60,
  shape: shape,
  title: "Sample",
  body: "Body",
  rows: ("id: int",),
  sections: (1,),
  color: none,
  frame: none,
)

#box(width: 600pt, height: 400pt)[
  #for shape in ("card", "record", "person", "text", "point", "zzz") {
    let result = draw-node(node(shape))
    assert.eq(type(result), content)
  }
  #assert.eq(draw-node(node("point")), [])
]
