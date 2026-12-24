#import "../src/heads.typ": head-mark

#for kind in ("none", "arrow", "open", "inherit", "compose", "aggregate") {
  box(width: 60pt, height: 60pt)[#assert.eq(type(head-mark(kind, 30, 30, 0deg)), content)]
}

#box(width: 60pt, height: 60pt)[#assert.eq(type(head-mark("bogus", 30, 30, 0deg)), content)]
#for angle in (0deg, 90deg, 180deg, -45deg) {
  box(width: 60pt, height: 60pt)[#assert.eq(type(head-mark("arrow", 30, 30, angle)), content)]
}
#box(width: 60pt, height: 60pt)[#assert.eq(type(head-mark("arrow", 30, 30, 0deg, size: 14)), content)]
