# Graph ID: values beside the hover line (design)

Status: **approved by the owner on 2026-12-09** in conversation (issue #124). Small change; the approaches and every
decision below were put to the owner, except those marked "(my call)".

## Intent
The synced hover line shows every value in the top readout, so the reader must look back up to it. Graph ID puts the
numbers on the graphs. The owner's words: "see the numbers next to the line on the graph".

## Requirements
Goal: while hovering a graph, I can read each line's value at that moment beside the hover line, without looking up at
the top readout.

One testable sentence each. "Traces to" is the requirement id in the core test plan, section 7.

| Id | Requirement | Traces to | Tests |
|---|---|---|---|
| R1 | When the mouse is over any graph, every shown graph draws a box beside its hover line. | GI2 | T124-04 |
| R2 | The box has one row per line that graph draws, in drawing order, in that line's colour. | GI1 | T124-01, T124-05 |
| R3 | Each row is the value only, formatted exactly as the top readout formats it (for example `0%`, a temperature, `12 W`). | GI1 | T124-01 |
| R4 | The box sits right of the hover line, at the top of the graph. | GI2 | T124-03, T124-04 |
| R5 | When the box would not fit to the right, it flips to the left, and it never leaves the canvas. | GI2 | T124-03, T124-04 |
| R6 | When the mouse is not over a graph, no box is drawn. | GI2 | T124-04 |
| R7 | The top readout line is unchanged. | GI2 | T101-04, T124-04 |

**Edge rule:** a line with no value at that point is left out (zero is a value); a graph with nothing left draws no box.
Traces to GI1; tested by T124-02.

## Non-goals and anti-goals
- No click to pin a point in time: that is a later feature (stays until it leaves view, a re-click moves it, a click outside
  the graphs clears it). This design only keeps the box driven by "the point in time being shown" so that feature can feed it.
- No names, units beyond what the value carries, or timestamp in the box. No new request, setting, timer or server code.
- Not a failure: the box covering part of a line near the hover. It sits at the top of the graph.

## Approaches
1. **Draw the box on the graph's overlay canvas (chosen by the owner).** `drawOverlay` already draws the hover line, markers
   and zoom selection each frame, so the box cannot drift from the line, stays on the canvas at the edges, and works the same
   for a pinned point later. Cost: the box and its text are drawn by hand.
2. A page element moved to follow the mouse. Easy to style, but it must be placed over a canvas, can lag the line, and each
   graph needs its own box. Rejected.
The owner also chose the **stacked box beside the line** over labels at each line's crossing point (labels collide where
GPU or Network lines are both near zero).

## Decisions
| Decision | Source |
|---|---|
| A stacked box beside the hover line, not labels at the crossing | owner |
| Values only, no names | owner |
| The top readout line is kept as is | owner |
| Drawn on the overlay canvas | owner |
| The box is right of the line and flips to the left when it would not fit | my call |
| Shown only while hovering; nothing when the mouse is elsewhere | my call |
| A line with no value at that point is left out of the box (a graph with none draws no box) | my call |
| The box sits at the top of the graph, in the card colour with a thin border | my call |
| Per graph: CPU and Memory one value; GPU load, temperature, power; Network receive, send; Video memory GB and shared GB; Activity streams, transcodes, players | my call, from the lines each graph draws |

## Constraints
ASCII only in every file. No third-party code. No new network request, setting or timer.

## Left to the builder
Exact padding, font (the graphs' 11px system-ui) and the gap between line and box.
