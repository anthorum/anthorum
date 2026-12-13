#import "../src/edges.typ": draw-edge

#let a = (id: "a", x: 0, y: 0, w: 100, h: 50)
#let b = (id: "b", x: 250, y: 200, w: 100, h: 50)
#let p = (id: "p", x: 200, y: 20, w: 0, h: 0)
#let by-id = (a: a, b: b, p: p)

#box(width: 400pt, height: 300pt)[
  #assert.eq(type(draw-edge((from: "a", to: "b", label: "uses", head: "arrow", tail: "none", style: "solid"), by-id)), content)
  #assert.eq(type(draw-edge((from: "a", to: "b", label: "", head: "none", tail: "none", style: "dashed"), by-id)), content)
  #assert.eq(type(draw-edge((from: "a", to: "b", label: "", head: "none", tail: "none", style: "dotted"), by-id)), content)
  #assert.eq(type(draw-edge((from: "a", to: "b", label: "", head: "crow-many", tail: "zero-one", style: "solid"), by-id)), content)
  #assert.eq(type(draw-edge((from: "a", to: "b", label: "", head: "inherit", tail: "none", style: "solid"), by-id)), content)
  #assert.eq(type(draw-edge((from: "a", to: "p", label: "", head: "arrow", tail: "none", style: "solid"), by-id)), content)
  #assert.eq(type(draw-edge((from: "a", to: "b", label: "bent", head: "arrow", tail: "none", style: "solid", via: ((50, 120), (300, 120))), by-id)), content)
  #assert.eq(type(draw-edge((from: "a", to: "b", label: "", head: "arrow", tail: "none", style: "dashed", via: ((50, 50),)), by-id)), content)
  #assert.eq(draw-edge((from: "zz", to: "b", label: "", head: "arrow", tail: "none", style: "solid"), by-id), [])
  #assert.eq(draw-edge((from: "a", to: "a", label: "", head: "arrow", tail: "none", style: "solid"), by-id), [])
]
