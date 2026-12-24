#import "/_system/anthorum.typ" as anthorum

#show: anthorum.note.with(
  id: "tour-plan",
  title: "Lesson 4: Projects, boards and plans",
  kind: "note",
  tags: ("tutorial",),
  properties: ("part_of": ("start-here",),),
)

= Lesson 4: Projects, boards and plans

A project is a page with tasks. The same tasks can be shown as a list, a board, a table or a timeline.

== Look at one

- Open #anthorum.ref-note("spring-planting")[Spring planting]. It is a small project with a plan.
- Tap the three dots below its title and choose *Board*. There, switch between the columns, the table, the timeline (Gantt) and the whiteboard.
- Move a card to another column and its task changes too. In the timeline, drag a bar and its dates change.
- *Filter and group* narrows down any of these views. *Save as view* keeps the result.

== Whiteboard

Library, then Boards, has *Garden sketch*: free cards, frames and arrows. Cards can be pages, tasks, text and pictures.

== Diagrams from text

A few words can draw a diagram. Choose *Preview* at the top to see it drawn.

```mermaid
flowchart TD
  A[Sow] --> B[Water]
  B --> C{Warm enough?}
  C -->|yes| D[Plant outside]
  C -->|no| B
```

== Try it

#anthorum.task(id: "plan-board", text: "Move a card on the board of Spring planting", status: "todo")


Next: #anthorum.ref-note("tour-people")[Lesson 5: People, places and family]
