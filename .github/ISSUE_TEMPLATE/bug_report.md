---
name: Bug report
about: Something does not work
title: ""
labels: bug
---

## Which part?

- [ ] iOS app (scanning, measuring, export)
- [ ] SketchUp extension (import, cloud, components)
- [ ] Backend / cloud API
- [ ] Contract tooling (`scripts/`, schemas, fixtures)

## What happened

## What you expected

## Steps to reproduce

1.
2.
3.

## Environment

<!-- Please do NOT paste your Supabase URL, keys or tokens. -->

- **iOS:** device model + iOS version (for LiDAR issues the model matters a lot)
- **SketchUp:** version + OS
- **Extension version:** Extensions -> ScanToSketchUp -> About
- **`.scanpkg` formatVersion:** from `manifest.json`
- **Backend:** self-hosted Supabase / local mock / none (offline)

## Attachments

For an import or geometry bug, a `.scanpkg` that reproduces it is worth a thousand
words.

⚠️ A `.scanpkg` is a measurement of a real physical space and may include a
reference mesh and a USDZ model. Do not attach a scan of somewhere private —
reproduce with a throwaway scan or with a fixture from `shared/examples/`.
