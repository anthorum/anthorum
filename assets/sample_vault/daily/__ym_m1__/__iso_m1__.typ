#import "/_system/anthorum.typ" as anthorum

#show: anthorum.note.with(
  id: "__iso_m1__",
  title: "__iso_m1__",
  kind: "daily",
  properties: (:),
)

= __iso_m1__

- 08:30 Rain all night, so no watering today #anthorum.tag("garden")
- 14:00 Coffee with #anthorum.ref-note("nora-field")[Nora Field]. She wants to plan the #anthorum.ref-note("spring-planting")[Spring planting] together.
- 18:20 Idea: #anthorum.ref-note("seed-swap")[A seed swap in the library]

#anthorum.task(id: "yesterday-call", text: "Ask Sam for the key to the shed", status: "done")

#anthorum.task(id: "yesterday-hose", text: "Return the borrowed hose", status: "todo", due: "__iso_m1__")
