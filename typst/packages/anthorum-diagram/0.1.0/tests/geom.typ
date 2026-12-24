#import "../src/geom.typ": clip-rect

#let near(a, b) = calc.abs(a - b) < 0.001
#let check(actual, expected) = {
  assert(near(actual.at(0), expected.at(0)))
  assert(near(actual.at(1), expected.at(1)))
}

#check(clip-rect(0, 0, 100, 50, 200, 0), (50, 0))
#check(clip-rect(0, 0, 100, 50, 0, -100), (0, -25))
#check(clip-rect(0, 0, 100, 50, 100, 50), (50, 25))
#check(clip-rect(0, 0, 100, 50, -300, 0), (-50, 0))
#check(clip-rect(10, 10, 100, 50, 10, 110), (10, 35))
#check(clip-rect(5, 5, 100, 50, 5, 5), (5, 5))
#check(clip-rect(5, 5, 0, 0, 100, 100), (5, 5))
