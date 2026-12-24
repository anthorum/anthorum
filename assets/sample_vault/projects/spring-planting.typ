#import "/_system/tylog.typ" as tylog

#show: tylog.note.with(
  id: "spring-planting",
  title: "Spring planting",
  kind: "project",
  date: "__iso_m8__",
  tags: ("garden",),
  properties: ("status": "active",),
)

= Spring planting

Two free beds at #tylog.ref-note("mill-lane-garden")[Mill Lane Garden], ready before summer. With #tylog.ref-note("nora-field")[Nora Field] and #tylog.ref-note("sam-reed")[Sam Reed].

== Plan

#tylog.task(id: "sp-measure", text: "Measure the two beds", status: "done", project: "spring-planting", scheduled: "__iso_m8__", due: "__iso_m6__")

#tylog.task(id: "sp-seeds", text: "Choose the seeds", status: "doing", project: "spring-planting", scheduled: "__iso_m3__", due: "__iso_p2__", priority: "high")

#tylog.task(id: "sp-tomatoes", text: "Pick two kinds of tomatoes", status: "done", project: "spring-planting", due: "__iso_m1__", properties: ("parent": "sp-seeds"))

#tylog.task(id: "sp-beans", text: "Ask the seed library for beans", status: "todo", project: "spring-planting", due: "__iso_p2__", properties: ("parent": "sp-seeds"))

#tylog.task(id: "sp-soil", text: "Prepare the soil", status: "todo", project: "spring-planting", scheduled: "__iso_p3__", due: "__iso_p9__", dependencies: ("sp-measure",))

#tylog.task(id: "sp-plant", text: "Plant everything", status: "todo", project: "spring-planting", scheduled: "__iso_p10__", due: "__iso_p12__", priority: "high", dependencies: ("sp-seeds", "sp-soil",))

#tylog.task(id: "sp-party", text: "Have a picnic between the beds", status: "todo", project: "spring-planting", priority: "low")

#tylog.task(id: "sp-pond", text: "Dig a pond", status: "cancelled", project: "spring-planting")
