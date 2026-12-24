#import "/_system/tylog.typ" as tylog

#show: tylog.note.with(
  id: "tour-research",
  title: "Lesson 8: Formulas, sources and charts",
  kind: "note",
  tags: ("tutorial", "research",),
  properties: ("part_of": ("start-here",),),
)

= Lesson 8: Formulas, sources and charts

For study and research. A page can hold hard formulas, cite its sources and draw charts from your data. Tap *Read or edit* at the top and choose *Preview* to see this page finished, and *Share as PDF* to hand it in.

== Formulas

Write a formula between two dollar signs. In a line: $e^(i pi) + 1 = 0$. With a space inside each dollar sign it gets a line of its own.

The Fourier transform of $N$ samples. Cooley and Tukey made it fast by splitting it into even and odd parts @cooley1965:

$ X_k &= sum_(n=0)^(N-1) x_n e^(-(2 pi i) / N k n) \
  &= underbrace(sum_(m=0)^(N\/2-1) x_(2m) e^(-(2 pi i) / (N\/2) k m), "even") \
  &+ e^(-(2 pi i) / N k) underbrace(sum_(m=0)^(N\/2-1) x_(2m+1) e^(-(2 pi i) / (N\/2) k m), "odd") $

How much a noisy line can carry, from Shannon @shannon1948:

$ C &= max_(p(x)) I(X; Y) \
  &= max_(p(x)) sum_(x, y) p(x) p(y | x) log_2 p(y | x) / (sum_(x') p(x') p(y | x')) $

Gravity as the shape of space and time @einstein1916, here in the notation used today:

$ R_(mu nu) - 1/2 R g_(mu nu) + Lambda g_(mu nu) = (8 pi G) / c^4 T_(mu nu) $

$ Gamma^lambda_(mu nu) = 1/2 g^(lambda sigma) (partial_mu g_(sigma nu) + partial_nu g_(sigma mu) - partial_sigma g_(mu nu)) $

Several steps line up at the `&` sign:

$ (integral_(-oo)^oo e^(-x^2) dif x)^2
  &= integral_(-oo)^oo integral_(-oo)^oo e^(-(x^2 + y^2)) dif x dif y \
  &= integral_0^(2 pi) integral_0^oo e^(-r^2) r dif r dif theta \
  &= 2 pi [-1/2 e^(-r^2)]_0^oo = pi $

Matrices and cases work too:

$ R(theta) = mat(cos theta, -sin theta; sin theta, cos theta), quad
  abs(x) = cases(x &"if" x >= 0, -x &"if" x < 0) $

== Sources

Type `@` and the key of a source to cite it, as in @fisher1936. Preview and the PDF number the citations and add the list of sources at the end. Tap a citation in the text to open the page of that paper, with your thoughts and the passages you marked: #tylog.ref-note("fisher-iris-1936")[this one] is the paper the chart below comes from.

The sources are in one file of the vault, `_system/bibliography.yml`. The four on this page are real papers.

== A chart from your data

#tylog.attachment("/assets/data/iris.csv", kind: "file")[Iris measurements] is a table with the 150 flowers from the same paper. The chart and the averages below are made from it each time you open Preview. Change a number in the table and they change too.

#let flowers = csv("/assets/data/iris.csv", row-type: dictionary)
#let colors = (setosa: rgb("#2a78d6"), versicolor: rgb("#eb6834"), virginica: rgb("#1baf7a"))
#let average(species, column) = {
  let values = flowers.filter(f => f.species == species).map(f => float(f.at(column)))
  calc.round(values.sum() / values.len(), digits: 2)
}

#figure(
  box(width: 90%, height: 5cm, stroke: (left: 0.6pt, bottom: 0.6pt), {
    let across(cm) = cm / 7.5 * 100%
    let up(cm) = cm / 2.8 * -100%
    for n in range(1, 8) { place(bottom + left, dx: across(n) - 2pt, dy: 11pt, text(7pt)[#n]) }
    for n in range(0, 3) { place(bottom + left, dx: -9pt, dy: up(n) + 3pt, text(7pt)[#n]) }
    for f in flowers {
      place(
        bottom + left,
        dx: across(float(f.at("petal length"))) - 2pt,
        dy: up(float(f.at("petal width"))) + 2pt,
        circle(radius: 2pt, fill: colors.at(f.species).transparentize(35%)),
      )
    }
    place(top + left, dx: 8pt, dy: 4pt, stack(
      spacing: 5pt,
      ..colors.pairs().map(((name, color)) => text(8pt)[#box(circle(radius: 2.5pt, fill: color)) #name]),
    ))
  }),
  gap: 18pt,
  caption: [Petal width against petal length, in cm],
)

#table(
  columns: 3,
  [Species], [Petal length], [Petal width],
  ..colors.keys().map(s => ([#s], [#average(s, "petal length") cm], [#average(s, "petal width") cm])).flatten(),
)

== Diagrams

A few words between two lines of backticks draw a diagram. The first word says which kind. Preview and the PDF draw it.

The steps of a study:

```mermaid
flowchart TD
  Q[Question] --> D[Collect data]
  D --> A[Analyse]
  A --> R{Clear answer?}
  R -->|yes| W[Write it up]
  R -->|no| Q
```

What is measured, as UML classes:

```mermaid
classDiagram
  direction TB
  class Species {
    +String name
  }
  class Flower {
    +float petalLength
    +float petalWidth
  }
  class Measurement {
    +Date day
    +String unit
  }
  Species "1" *-- "50" Flower : has
  Flower "1" --> "1..*" Measurement : from
```

Who sends what to whom, as a UML sequence:

```mermaid
sequenceDiagram
  actor A as Author
  participant J as Journal
  A->>J: Send paper
  J->>J: Review
  J-->>A: Please revise
  A->>J: New version
  J-->>A: Accepted
```

Numbers without a table can be a chart too:

```mermaid
xychart-beta
  title "Seedlings by week (made up)"
  x-axis "Week" [1, 2, 3, 4, 5, 6]
  y-axis "Plants" 0 --> 40
  bar [4, 11, 19, 27, 33, 36]
```

== The map of your sources

Every page is a dot in the graph, and a paper is a page too. Open More, then Graph, and find this lesson: the papers it cites hang next to it. Structure shows the pages as a tree, and Timeline shows the articles you read, day by day.

== Try it

- Change one number in Iris measurements and look at the averages in Preview
- Cite @shannon1948 in a line of your own


Next: #tylog.ref-note("tour-find")[Lesson 9: Find things again]
