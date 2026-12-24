#import "/_system/anthorum.typ" as anthorum

#show: anthorum.note.with(
  id: "tour-tasks",
  title: "Lesson 3: Tasks",
  kind: "note",
  tags: ("tutorial",),
  properties: ("part_of": ("start-here",),),
)

= Lesson 3: Tasks

Type `TODO` and a space at the start of a line, on any page. Every task also shows up in Library, under Tasks.

== The four states

#anthorum.task(id: "tasks-todo", text: "To do: tap the box to finish it", status: "todo")

#anthorum.task(id: "tasks-doing", text: "Doing: you are working on it now", status: "doing")

#anthorum.task(id: "tasks-done", text: "Done", status: "done")

#anthorum.task(id: "tasks-cancelled", text: "Cancelled: hold the box to choose any state", status: "cancelled")

== Dates, priority and repeats

#anthorum.task(id: "tasks-due", text: "Due in three days", status: "todo", due: "__iso_p3__")

#anthorum.task(id: "tasks-high", text: "Important, and planned for tomorrow", status: "todo", priority: "high", scheduled: "__iso_p1__")

#anthorum.task(id: "tasks-repeat", text: "Turn the compost, once a week", status: "todo", due: "__iso_p2__", recurrence: "RRULE:FREQ=WEEKLY")

Type `/due` on a task, pick it from the list, then type a day the way you say it: `tomorrow`, `fri` or `in 2 weeks`. `/a` makes it important, `/repeat` repeats it.

== Tasks inside tasks

The last two are parts of the first. A board shows them under it.

#anthorum.task(id: "tasks-shed", text: "Tidy the shed", status: "todo")

#anthorum.task(id: "tasks-shed-1", text: "Sort the pots", status: "todo", properties: ("parent": "tasks-shed"))

#anthorum.task(id: "tasks-shed-2", text: "Oil the tools", status: "todo", properties: ("parent": "tasks-shed"))

== Try it

- Write a task on the next line and give it a date


Next: #anthorum.ref-note("tour-plan")[Lesson 4: Projects, boards and plans]
