#import "/_system/tylog.typ" as tylog

#show: tylog.note.with(
  id: "tour-link",
  title: "Lesson 2: Link pages",
  kind: "note",
  tags: ("tutorial",),
  properties: ("part_of": ("start-here",),),
)

= Lesson 2: Link pages

Links turn separate pages into a web you can walk through.

== Links and tags

- Type `@` and a name to link to a page: #tylog.ref-note("mill-lane-garden")[Mill Lane Garden].
- Type `#` to add a tag: #tylog.tag("garden"). A tag is a label that many pages share.
- A link can point to one part of a page: #tylog.ref-note("tour-write", heading: "Lists")[Lists, in lesson 1].

A link to a page that does not exist yet offers to create it when you tap it.

== Links work both ways

Open #tylog.ref-note("nora-field")[Nora Field]. *Mentioned in*, in the row under her name, lists each page that mentions her, although nobody wrote that list.

== Pages inside pages

Pages can be parts of a bigger one. Each lesson is part of #tylog.ref-note("start-here")[Start here]. Use it for chapters, courses or the parts of a project.

== See the web

Open More, then Graph. Network shows how the pages hang together. Structure shows these lessons as a tree.

== Try it

- Link this line to Sam Reed: type `@Sam`
- Open Linked pages in the menu at the top


Next: #tylog.ref-note("tour-tasks")[Lesson 3: Tasks]
