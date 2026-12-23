#import "/_system/tylog.typ" as tylog

#show: tylog.note.with(
  id: "reading-group",
  title: "Reading group",
  kind: "project",
  date: "2026-11-20",
  tags: ("books", ),
  properties: (:),
)

= Reading group

Four evenings about old buildings.

#tylog.task(id: "rg-room", text: "Book the room for January", status: "todo", due: "2027-01-04", project: "reading-group")

#tylog.task(id: "rg-list", text: "Send the reading list", status: "done", project: "reading-group")
