#import "../lib.typ": board

#let nodes = range(500).map(k => (
  id: "n" + str(k),
  x: calc.rem(k, 25) * 300,
  y: calc.floor(k / 25) * 160,
  w: 240,
  h: 120,
  shape: if calc.rem(k, 2) == 0 { "card" } else { "record" },
  title: "Node " + str(k),
  body: "x",
  rows: ("id: int",),
  sections: (),
  color: none,
  frame: none,
))
#let edges = range(499).map(k => (
  from: "n" + str(k),
  to: "n" + str(k + 1),
  label: "",
  head: "arrow",
  tail: "none",
  style: "solid",
))

#board((title: "500", nodes: nodes, edges: edges, frames: ()))
