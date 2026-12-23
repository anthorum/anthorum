#import "/_system/tylog.typ" as tylog

#show: tylog.note.with(
  id: "small-greenhouse",
  title: "Small greenhouse",
  kind: "project",
  date: "2026-12-01",
  tags: ("garden", ),
  properties: ("status": "active",),
)

= Small greenhouse

A greenhouse behind the house, ready in spring.

== Tasks

#tylog.task(id: "gh-plan", text: "Plan the greenhouse", status: "done", project: "small-greenhouse", scheduled: "2026-12-01", due: "2026-12-05")

#tylog.task(id: "gh-buy", text: "Buy glass and wood", status: "doing", project: "small-greenhouse", scheduled: "2026-12-07", due: "2026-12-23", priority: "high")

#tylog.task(id: "gh-glass", text: "Order twelve glass panes", status: "done", project: "small-greenhouse", due: "2026-12-15", properties: ("parent": "gh-buy"))

#tylog.task(id: "gh-wood", text: "Collect the wood from the sawmill", status: "todo", project: "small-greenhouse", due: "2026-12-23", properties: ("parent": "gh-buy"))

#tylog.task(id: "gh-base", text: "Lay the stone base", status: "todo", project: "small-greenhouse", scheduled: "2026-12-28", due: "2027-01-08")

#tylog.task(id: "gh-frame", text: "Build the frame", status: "todo", project: "small-greenhouse", scheduled: "2027-01-11", due: "2027-01-22", priority: "high")

#tylog.task(id: "gh-heat", text: "Compare small heaters", status: "todo", project: "small-greenhouse", priority: "low")

#tylog.task(id: "gh-pond", text: "Dig a pond beside it", status: "cancelled", project: "small-greenhouse")

#tylog.task(id: "gh-long", text: "Ask the neighbours on both sides whether the greenhouse may stand closer than two metres to their fence", status: "todo", project: "small-greenhouse", due: "2026-12-30")
