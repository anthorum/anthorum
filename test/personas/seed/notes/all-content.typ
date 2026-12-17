#import "/_system/tylog.typ" as tylog

#show: tylog.note.with(
  id: "all-content",
  title: "All content",
  kind: "note",
  properties: (:),
)

= All content

A page with every kind of block, for the explorer role to edit, select and format.
Plain text with *bold*, _italic_, #highlight[highlighted], `code` and a #link("https://example.org")[link].
It mentions Lena and the winter garden article.

== Lists

- first point
- second point
  - nested point

+ numbered one
+ numbered two

#tylog.task(id: "all-content-task", text: "Water the winter garden", due: "2026-12-24")

== Quote and code

#quote[Less, but better.]

```
let shelf = 4
```

== Table and maths

#table(
  columns: 2,
  [Plant], [Water],
  [Fern], [weekly],
)

$ a^2 + b^2 = c^2 $
