#import "../src/tree.typ": tree

#context {
  let multi = measure(tree(((0, "a", none, true), (1, "b.md", "note", false))))
  let single = measure(tree(((0, "a", none, true),)))
  assert(multi.height > single.height)
  assert(multi.width > 0pt)
}

#tree(((0, "src", none, true), (1, "main.typ", "entry point", false), (0, "tests", none, true), (1, "tree.typ", "renderer test", false), (0, "README.md", none, false)))
