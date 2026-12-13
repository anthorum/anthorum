// tylog-diagram: draws a laid-out board. Contract: docs/plans/w64/diagram-data.md
#import "src/tree.typ": tree
#import "src/page.typ": bounds, page-fit
#import "src/frames.typ": draw-frame
#import "src/edges.typ": draw-edge
#import "src/shapes.typ": draw-node

#let board(data, ..args) = {
  let page-option = args.named().at("page", default: auto)
  let nodes = data.at("nodes", default: ())
  let edges = data.at("edges", default: ())
  let frames = data.at("frames", default: ())
  let b = bounds(nodes, frames)
  let fit = page-fit(b)

  let by-id = (:)
  for n in nodes {
    by-id.insert(n.at("id"), n)
  }

  let drawing = box(
    width: (b.x1 - b.x0) * 1pt,
    height: (b.y1 - b.y0) * 1pt,
    move(dx: -b.x0 * 1pt, dy: -b.y0 * 1pt, [
      #for f in frames { draw-frame(f) }
      #for e in edges { draw-edge(e, by-id) }
      #for n in nodes { draw-node(n) }
    ]),
  )
  // `page: none` draws inside the text (a note or report), shrunk to the
  // text width; otherwise the board gets a page of its own.
  if page-option == none {
    // Also shrunk to 85% of the page height, so a tall diagram fits one page.
    layout(size => {
      let s = calc.min(1.0, size.width / ((b.x1 - b.x0) * 1pt))
      if size.height.to-absolute() < 1e5pt {
        s = calc.min(s, 0.85 * size.height / ((b.y1 - b.y0) * 1pt))
      }
      block(breakable: false, scale(s * 100%, origin: top + left, reflow: true, drawing))
    })
  } else {
    // `set page` must sit in the same block as the drawing: a set rule inside an `if` ends with the `if`.
    set page(width: fit.width, height: fit.height, margin: 28pt) if page-option == auto
    scale(fit.scale * 100%, origin: top + left, reflow: true, drawing)
  }
}
