## What and why

<!-- The diff says what changed. Say why. -->

## Zone

- [ ] iOS app (`ios-scanner/`)
- [ ] SketchUp extension (`sketchup-extension/`)
- [ ] Backend (`backend/`) — note: AGPL-3.0
- [ ] Contract (`shared/`) — **requires an accepted CP, linked below**
- [ ] Tooling / docs / CI

A PR should stay inside one zone. If it needs the producer *and* the consumer to
move, it is a contract change: link the accepted CP.

Related issue / CP:

## Checklist

- [ ] Tests added or updated for the behaviour I changed
- [ ] Relevant suite passes: `rake test` (extension) / `xcodebuild test` (iOS) / `pytest tests/`
- [ ] No new third-party dependencies (or justified below)
- [ ] No secrets, project refs, team IDs or deployment URLs in tracked files
- [ ] No telemetry or analytics added
- [ ] No real `.scanpkg` scans committed (fixtures only)
- [ ] Schemas in `shared/` untouched, or the CP is linked above

## Anything reviewers should look at closely?
