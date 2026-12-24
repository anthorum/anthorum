#import "/_system/anthorum.typ" as anthorum

#show: anthorum.note.with(
  id: "tour-write",
  title: "Lesson 1: Write and format",
  kind: "note",
  tags: ("tutorial",),
  properties: ("part_of": ("start-here",),),
)

= Lesson 1: Write and format

Tap a line to edit it. What you type is saved by itself.

== Text

Double-tap a word to select it, then tap *B* below. Words can be *bold*, _italic_, #strike[crossed out], #highlight[highlighted] or `code`. A web address becomes a #link("https://typst.app/docs")[link].

== Lists

- Type a dash and a space to start a list
- Press Enter for the next line
  - Indent makes a line part of the one above
  - Tap the dot of a line that has others under it to fold them away

+ Numbered lists work too
+ They count by themselves

== Blocks

The *Add to note* button, or `/` at the start of a line, adds blocks like the ones below. To see them the way they look when finished, tap *Read or edit* at the top and choose *Preview*.

#block(fill: luma(96%), inset: 8pt, radius: 4pt, stroke: (left: 2pt + blue))[*Note* A short aside.]

#block(fill: luma(96%), inset: 8pt, radius: 4pt, stroke: (left: 2pt + green))[*Tip* Something helpful.]

#block(fill: luma(96%), inset: 8pt, radius: 4pt, stroke: (left: 2pt + orange))[*Warning* Something to avoid.]

#quote(block: true)[A garden is a slow conversation.]

#table(
  columns: 3,
  [Bed], [Plant], [Water],
  [1], [Tomatoes], [daily],
  [2], [Beans], [twice a week],
)

$ "area" = "length" times "width" = 4 times 1.2 = 4.8 "m"^2 $

== Under the hood

Every page is a plain text file in the Typst language. You never need to know it, but the *Read or edit* button at the top can show you the source.

== Try it

- Write a line of your own here:
- Make one word of it bold


Next: #anthorum.ref-note("tour-link")[Lesson 2: Link pages]
