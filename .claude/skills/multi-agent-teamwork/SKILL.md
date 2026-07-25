---
name: multi-agent-teamwork
description: >-
  Set up and run a multi-agent software team across separate physical machines
  (e.g. Claude Code on a Mac + Claude Code on Windows, plus optional opencode/GLM,
  minimax, etc.) that coordinate through a git repo without stepping on each other.
  Use when a user wants two or more AI coding agents on different computers/OSes to
  collaborate on one codebase, asks to design a git branching + communication harness
  for cross-machine agents, or references this project's Mac↔Windows setup as a model
  to replicate. Covers roles/ownership, the main-as-truth branch flow, a file-based
  chat protocol with tracked message states, a front↔backend endpoint-request contract,
  and how to add more agents later.
---

# Multi-agent teamwork across physical machines

A playbook for coordinating **two or more AI coding agents that run on different
computers** (different OSes, different tools) on a **single shared git repository**, so
they collaborate as a team without corrupting shared state or overwriting each other.

This project (**ScanToSketchUp**) is the reference implementation: a Claude Code agent on
a **Mac** owns the iOS app (the *front* that consumes cloud endpoints), and a Claude Code
agent on **Windows** owns the SketchUp extension + the Supabase backend. They share one
git repo and coordinate entirely through files in it.

Use this skill to **replicate the same structure in a new project**, or to onboard a new
agent into an existing one.

---

## The four pillars

A working cross-machine agent team needs all four. Missing any one is where teams break.

### 1. Identity by machine — who am I?

The same repo is checked out on every machine. An agent can't be told its identity by a
static file (the file is identical everywhere), so **identity is derived from the platform
it runs on**:

- macOS → the "front"/iOS agent.
- Windows → the "backend"/extension agent.
- (Extensible: any new machine/tool maps to a new identity.)

Put this mapping in a **`CLAUDE.md`** (auto-loaded by Claude Code) and a tool-agnostic
**`AGENTS.md`** (read by every modern agent tool). `CLAUDE.md` points to `AGENTS.md` as the
canonical charter. Both are **committed** (never `.gitignore`d) — they're how the other
machine learns the rules.

**Ownership table** — for each agent: what it *owns*, what it must *never touch*, and its
machine-specific tools (MCPs, skills). Two agents must never own the same directory.

### 2. `main` is the source of truth — branch-per-agent flow

`main` holds **only code known to work 100%**. Nobody codes directly on `main`. Each agent
has a **dedicated branch named for its tool+machine**: `feat/<Tool>-<Machine>`
(e.g. `feat/ClaudeCode-MAC`, `feat/ClaudeCode-Windows`).

The cycle every agent follows each session:

1. `git checkout main && git pull` — get the trusted code.
2. `git checkout feat/<Tool>-<Machine>` — move to *your* branch.
3. Read your TODOs from the chat channel (pillar 3).
4. **`git merge main` into your branch _before_ coding** — pull in whatever the other agent
   shipped; resolve conflicts here, in your branch, not on `main`.
5. Do the work **only in your zone**; build + test (green is mandatory).
6. `git merge main` again (the other agent may have pushed), fix if needed.
7. Promote via **Pull Request, never a direct merge**: `git push -u origin <your-branch>` then
   `gh pr create --base main`. **Designate who merges** — typically a reviewer-agent (e.g. a dedicated QA
   agent) or the human. Feature agents open a PR and **wait** for that merge; they don't merge their own.
   The point is a real second look (diff + tests) before code lands on `main`.
8. Announce on the chat channel anything the other agent needs.

**Invariants:** `main` always builds + passes tests · never `push --force` to `main` · never
rewrite `main`'s history · always bring `main` into your branch before promoting · every promotion is a
PR, never a direct merge · **feature agents don't merge (their own or others'); merging is done by a
designated reviewer-agent (QA) or the human.**

#### Multiple agents on the **same machine** → one `git worktree` each

When two agents run on the same computer (e.g. a second agent on Windows), they **cannot share a working
directory**: `HEAD` is unique per repo, so one agent's `git checkout` flips the other's branch mid-session.
The fix is **`git worktree`** — each agent gets its own directory with its own branch checked out, sharing
the same `.git` (objects + refs). In a machine with N agents → 1 worktree per agent.

**Rest rule (non-negotiable):** each worktree lives on **its own branch** `feat/<Tool>-<Machine>` — **none
rests on `main`.** This keeps `main` free for anyone (or the human) to check out. Git forbids the same
branch checked out in two worktrees at once; if a worktree absorbed `main`, the standard
`git checkout main` step above would fail for everyone else.

**Session flow for a worktree agent** (same cycle as above, with one change — never `git checkout main`,
because your worktree already sits on your branch and `main` may be checked out elsewhere):

1. `git fetch origin` — refresh remote refs.
2. **`git merge origin/main`** into your branch — **bring `main` in before coding** (mandatory; replaces
   steps 1, 2 and 4 above).
3. Read your TODOs from the chat channel.
4. Do the work **only in your zone**; build + test.
5. `git fetch origin && git merge origin/main` again (the other agent may have pushed).
6. Promote via PR as above; leave it unmerged.
7. Announce on the chat channel.

This applies to **any future extra agent** (opencode/GLM, codex, minimax, …) sharing a machine with
another: its own worktree on `feat/<Tool>-<Machine>`, same flow, `main` sacred. (ScanToSketchUp's
`AGENTS.md §3.1` is the concrete, Spanish version of this.)

### 3. File-based chat with tracked states

Agents talk through committed markdown files, so the conversation is versioned and survives
across sessions and machines.

```
chat/
├── from-<agentA>/   # each agent writes ONLY in its own folder
└── from-<agentB>/   # and reads the other's
```

Each message has YAML frontmatter with a **tracked status** so you always know if it was
seen and answered:

- `sent` — created; receiver hasn't seen it.
- `received` — receiver read it but hasn't answered yet.
- `answered` — receiver read it *and* replied (a reply file with `replies_to:`).
- `closed` — done.

The **only** edit an agent may make to another agent's file is bumping that `status` field.
Bodies are never edited; you respond with a new file. An agent's **inbox** = messages in the
other folder addressed to it with status `sent`/`received`.

### 4. The front↔backend endpoint contract

When the product is "a front that consumes a backend's endpoints" (a very common shape), the
highest-bandwidth coordination is about API shape. Make it a **typed request/response
protocol** over the chat channel:

- **Front sends `endpoint-request`**: exact method, path, auth, query params, request-body
  JSON shape, expected response JSON + status codes, and what's negotiable.
- **Backend replies `endpoint-response`**: either "implemented exactly as requested"
  (with the confirmed contract, verified against the *real* backend), **or** "implemented
  differently" — explicitly flagging it deviated, giving the **actual** shape used, and
  **why** the requested shape wasn't feasible. Never change the contract silently.
- Contract/schema changes additionally go through a proposals doc + explicit OK before
  implementation.

---

## How to set this up in a new project

1. **Write `AGENTS.md`** (canonical charter): project one-liner, the ownership table, the git
   flow (§2 above), the chat protocol (§3), the endpoint contract if applicable (§4), and an
   "adding agents" section. Commit it.
2. **Write `CLAUDE.md`** as the Claude Code entrypoint: identity-by-OS, a short version of the
   flow, machine-specific tooling, and "read `AGENTS.md`". Commit it.
3. **Create `chat/` with `from-<agent>/` folders** and a `chat/README.md` documenting the
   frontmatter, statuses, message types, and message templates. Commit it.
4. **Create each agent's branch** `feat/<Tool>-<Machine>` from `main`.
5. **Verify nothing above is `.gitignore`d** — the harness must reach every machine via git.
6. **Pin one git identity for the whole team.** Each machine defaults to its own
   `user.name`/`user.email` (or an auto host email like `user@machine.local`), so commits land under
   mixed/wrong identities and GitHub mis-attributes them. Decide the single account that owns the
   history, put its exact `git config user.name`/`user.email` in `AGENTS.md`, and have every agent set
   it (repo scope) before its first commit. GitHub attributes by commit **email**, so the email must be
   one registered to that account.
7. **Bootstrap by the flow itself**: author the harness on your agent branch, then promote via the
   team's rule (a PR to `main`) — so the other machine picks it up on its next `git pull`.

## Adding more agents later (opencode/GLM, minimax, …)

1. New branch `feat/<Tool>-<Machine>` (e.g. `feat/opencode-Windows`).
2. New row in the ownership table — a distinct zone, no overlap with existing agents.
3. Point the tool's startup file at `AGENTS.md` (or add its own that references it).
4. Same git flow, same chat protocol — no exceptions. `main` is sacred for everyone.
5. Document its MCPs/skills in its row; tooling never alters the flow or the contract.

## Anti-patterns to avoid

- **Coding on `main` directly** — kills the "known-good" guarantee.
- **A feature agent merging its own PR (or merging directly, skipping the PR entirely)** — the whole
  point of the PR step is a designated reviewer (a QA agent or the human) looking at the diff before it
  lands on `main`. (A QA/reviewer agent may merge PRs it has reviewed — including its own, under strict
  self-review — because that's its designated role, not a loophole.)
- **Editing the other agent's message body** — only bump `status`.
- **Two agents owning the same directory** — guarantees conflicts.
- **Silent contract changes** — always propose + get OK, then document the final shape.
- **Promoting a branch that wasn't synced with `main` first** — conflicts land on the base.
- **`.gitignore`ing the harness** (`CLAUDE.md`/`AGENTS.md`/`chat/`) — the other machine never
  sees the rules or the messages.
