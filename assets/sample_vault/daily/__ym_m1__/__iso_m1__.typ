#import "/_system/tylog.typ" as tylog

#show: tylog.note.with(
  id: "__iso_m1__",
  title: "__iso_m1__",
  kind: "daily",
  properties: (:),
)

= __iso_m1__

- 08:30 Rain all night, so no watering today #tylog.tag("garden")
- 14:00 Coffee with #tylog.ref-note("nora-field")[Nora Field]. She wants to plan the #tylog.ref-note("spring-planting")[Spring planting] together.
- 18:20 Idea: #tylog.ref-note("seed-swap")[A seed swap in the library]

#tylog.task(id: "yesterday-call", text: "Ask Sam for the key to the shed", status: "done")

#tylog.task(id: "yesterday-hose", text: "Return the borrowed hose", status: "todo", due: "__iso_m1__")
