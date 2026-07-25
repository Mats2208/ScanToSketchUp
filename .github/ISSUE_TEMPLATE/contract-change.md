---
name: Contract change proposal (CP)
about: Propose a change to the .scanpkg format or the /v1 cloud API
title: "CP: "
labels: contract
---

<!--
The .scanpkg format is a frozen contract shared by the iOS producer and the
SketchUp consumer. Schemas are never edited directly. Read
shared/docs/CONTRACT_CHANGE_PROPOSALS.md first. A proposal ships only when both
sides accept it and the version bumps.
-->

## What can't you express today?

Describe the real case the current format cannot carry. Concrete beats abstract:
"an L-shaped floor collapses to its bounding rectangle" is useful; "more
flexibility" is not.

## Which side are you on?

- [ ] Producer (iOS app — I need to *write* this)
- [ ] Consumer (SketchUp extension or another importer — I need to *read* this)
- [ ] A new implementation (Blender / Revit / something else — please say which)

## Proposed change

Which member or field would you add or change, and with what type?

```json

```

## Compatibility

- [ ] **Additive** — consumers that don't know the field ignore it and still work → `0.1.x`
- [ ] **Breaking** — old consumers misread existing data → `0.2.0+`

How does a consumer that does not understand this change behave?

## Fixture

Can you provide or describe a `.scanpkg` that exercises this? Contract changes
land together with a fixture in `shared/examples/`.
