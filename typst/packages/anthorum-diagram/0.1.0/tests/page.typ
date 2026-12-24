#import "../src/page.typ": bounds, page-fit

#let near(a, b) = calc.abs(a - b) < 0.001

#let one-node = (id: "n1", x: 10, y: 20, w: 100, h: 50)
#let one-frame = (id: "f1", title: "Frame", x: 0, y: 0, w: 300, h: 200)
#let combined = bounds((one-node,), (one-frame,))
#assert(near(combined.x0, 0))
#assert(near(combined.y0, 0))
#assert(near(combined.x1, 300))
#assert(near(combined.y1, 200))

#let empty = bounds((), ())
#assert(near(empty.x0, 0))
#assert(near(empty.y0, 0))
#assert(near(empty.x1, 100))
#assert(near(empty.y1, 100))

#let negative = bounds(((id: "n2", x: -100, y: 0, w: 50, h: 10),), ())
#assert(near(negative.x0, -100))

#let wide = page-fit((x0: 0, y0: 0, x1: 200, y1: 100))
#assert(wide.landscape)
#assert(near(wide.width / 1pt, 841.89))
#assert(near(wide.height / 1pt, 595.28))
#assert(near(wide.scale, 1.0))

#let tall = page-fit((x0: 0, y0: 0, x1: 100, y1: 200))
#assert(not tall.landscape)
#assert(near(tall.width / 1pt, 595.28))
#assert(near(tall.scale, 1.0))

#let oversized = page-fit((x0: 0, y0: 0, x1: 4000, y1: 1000))
#assert(oversized.landscape)
#assert(near(oversized.scale, (841.89 - 56) / 4000))
