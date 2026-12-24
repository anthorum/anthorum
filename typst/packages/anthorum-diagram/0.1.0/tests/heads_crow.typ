#import "../src/heads_crow.typ": crow-mark

#for kind in ("crow-one", "crow-many", "zero-one", "zero-many") {
  for angle in (0deg, 90deg, 180deg) {
    box(width: 60pt, height: 60pt)[#assert.eq(type(crow-mark(kind, 30, 30, angle)), content)]
  }
}

#assert.eq(crow-mark("arrow", 0, 0, 0deg), [])
