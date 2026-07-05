# Projects, Phases & Tasks (Multi-Phase Planning Tier) — Design Spec

**Status:** approved design (brainstorming output) — ready for an implementation plan.

**Scope:** A **new top tier above batches** for work that a flat wave can't carry: highly complex /
wide-blast-radius features, and **building a new app from scratch**. It promotes the existing
**complex-worktree workflow** (research → spec → plan → gate → execute) from *ephemeral per-worktree scratch*
(`SPEC.md`/`PLAN.md`, git-excluded, lost at retire, held in one agent's head) to a **persisted, ledger-tracked,
multi-worktree, multi-phase construct**. It sits above the [batch tier](2026-07-01-batches-and-sets-design.md):
where a batch is a *flat* wave of already-approved issues, a **project** is a *staged* initiative — a spec + plan
decomposed into **ordered phases**, each of which **fires a wave of worktrees from ledger staging**.

## Vocabulary (used precisely throughout)

- **Project** — the initiative. A persisted spec + plan + status, long-lived across many worktrees and many
  days. The net-new top entity (`project` table).
- **Phase** — an **ordered stage** of a project (position 1, 2, 3…). Has its own goal, status, and an **entry
  gate**. The unit that gets *fired* (`phase` table).
- **Task** — a **file-disjoint piece** of a phase. Each task spawns **exactly one worktree**. Carries a brief +
  its owned paths + execution state (`task` table + `task_target` for paths).
- So the hierarchy is **project → phase → task → worktree**. A project groups phases; a phase groups tasks; a
  task is one worktree. A phase fires its tasks **directly** (one worktree each) — it does **not** wrap the
  issue/batch lane. The two are **parallel execution paths**: issue → cluster → batch for *discovered,
  independent* work already filed as GitHub issues; project → phase → task for a *staged, from-a-plan*
  initiative. (Contrast the batch tier's **batch → worktree → issue**.)
- **Planner worktree** — a **new gated worktree type** (like recon/solver) that produces the design and **writes
  it into the ledger**, then STOPS for approval. Writes no product code.
- **Task-solver** — an autonomous solver seeded from a **task** (not a GitHub issue).
- **Plan gate** — the human checkpoint after planning: approve the project before any phase fires.
- **Phase gate** — the human checkpoint between phases: advance to the next phase only after the current one
  merges.
- **fire-phase** — the action that turns a phase's staged tasks into live worktrees.

## Problem

The hub can execute *known, approved, independent* work superbly (issue lane → clusters → batches), but has
**no home for a large, staged, multi-step initiative**:

- **The complex workflow is ephemeral and invisible.** A complex worktree writes `SPEC.md`/`PLAN.md` as
  **git-excluded per-worktree scratch** (a committed root copy collides across worktrees on merge). So the plan
  is **not in the ledger**, not on `monitor`, not in the explorer, and **gone when the worktree retires** — all
  the phase/decomposition structure lives in **one parent agent's head**. There is no durable initiative to
  watch, resume, or report.
- **Batches are flat and issue-bound.** A batch fires N **already-`approved` GitHub issues** at once — no spec,
  no phases, no ordering, no dependency between waves. It presumes the work is already discovered, reviewed, and
  filed as issues. It cannot express "phase 1 must land before phase 2," and it cannot start from nothing.
- **No from-scratch path at all.** "Build a new app from scratch" has **no issues yet** (nothing to `sync`),
  often **no code yet**, and possibly **no repo yet**. None of the existing lanes model design-from-a-blank-slate,
  and none can *stand up* the repo/deployment to work in.

Net: the moment work is big enough to need a **plan with phases**, the hub drops it into an untracked corner of
one agent's context, or forces it through a flat issue wave that can't sequence it. That is exactly the gap for
"highly complex features" and "new apps from scratch."

## Goal

Make a multi-phase initiative a **first-class, staged, fireable, trackable** object in the ledger. Specifically:

1. **A project/phase/task tier** in the ledger — four tables (`project`, `phase`, `task`, `task_target`) + a
   `worktree.project` link, added by the same idempotent, non-destructive migration `init` already runs.
2. **A gated planner worktree** — a new worktree type that runs discovery/design (from a codebase **or** from a
   blank slate grounded in `PRODUCT.md`), **stages the spec + plan + phases + tasks into the ledger**, and STOPS
   at the plan gate. Launched by **`new-project.ps1`**.
3. **`fire-phase.ps1`** — the "create worktrees from ledger staging" driver: for the current phase, provision
   **one worktree per task** (reusing `new-worktree.ps1`), register each with `-Project`, launch each through the
   windowed wrapper with the task-solver prompt. Preview by default; fire on confirm (same UX as `new-batch.ps1`).
4. **Ledger CRUD** the planner + orchestrator use — `review-coverage.ps1 project|phase|task …` — plus
   **`register -Project`** and a **`new-worktree.ps1 -Task`** mode (parallel to `-Issue`).
5. **Gates & rhythm** — a **hard plan gate** (no phase fires until the project is `approved`), a **hard phase
   gate** (phase N+1 can't fire until phase N is `merged`), and a **merge → advance** loop that reuses the
   existing merge→migrate report with a per-phase and per-project rollup.
6. **Bootstrapping a new repo** — a **`-NewRepo` path in the deployment layer** (`setup-hub.ps1`/`init-hub.ps1`):
   create the GitHub repo with an initial commit, then the normal bare-clone + config + base-worktree flow. The
   project tier itself stays deployment-agnostic.
7. **Visibility** — an **Open projects** section in `monitor`, a **Project entity view** (with a phase JOURNEY
   timeline and a spec/plan render) in `ledger-explorer.ps1`, a project column/section in `ledger-to-html.ps1`,
   and project/phase/task counts in `impact`/`hub-digest.ps1`.
8. **Docs** — a **"Project lane"** section in `CLAUDE.md` (parallel to Issue lane / Batches), planner +
   task-solver operating rules in `WORKTREE.md`, and both new canonical seed prompts documented.

## Chosen approach (settled in brainstorming)

- **Dedicated gated planner worktree** (over orchestrator-interactive). Delegating the deep discovery/design to a
  windowed session keeps the orchestrator's context light, stays **on-subscription** (windowed wrapper, never
  `claude --print`), and matches how the hub already delegates deep work (recon, complex solvers).
- **Ledger-native tasks, one worktree per task, NO runtime overlap engine.** A phase's tasks are made
  **file-disjoint by construction** — the **planner owns that guarantee** and encodes it in `task_target` — so
  the hub does **not** re-run `Get-IssueClusterPlan`'s clustering at fire time. The only runtime check is a
  **cheap advisory warning** if two tasks in the same phase declare the same owned path. (Chosen for simplicity;
  the overlap engine stays exclusive to the issue lane.)
- **Everything in the ledger** (over committed docs). `spec`/`plan` are stored as **TEXT columns** on the
  `project` row — the user's explicit choice for a single source of truth. To keep long-form markdown editable,
  the planner **composes to a scratch file and imports** it (`project set-spec -File …`), and the explorer
  renders it.
- **Linear, ordered phases** (over a DAG). Simplest coherent model, consistent with the "no overlap engine"
  choice; a `depends-on` edge and limited intra-project parallelism are explicit Open Questions.
- **Bootstrapping lives in the deployment layer.** Creating a brand-new repo/deployment is a `-NewRepo` extension
  of `setup-hub.ps1`/`init-hub.ps1`, where deployment provisioning already lives — **not** baked into the project
  tier. `new-project.ps1 -NewRepo` merely *delegates* to it. The project/phase/task machinery is identical for a
  new or existing repo.
- **Reuse, don't rebuild.** `fire-phase.ps1` shells out to `new-worktree.ps1` (a new `-Task` mode) and
  `review-coverage.ps1` (`register -Project`, `task set`); it owns only the compose/preview/orchestrate glue —
  exactly the split `new-batch.ps1` uses. Shared read/compose logic goes in `ledger-lib.ps1`.

## Non-goals (YAGNI) — v1

- **No DAG phase dependencies.** Phases are strictly linear by `position`. No `phase_link`/`depends-on` yet.
- **No runtime overlap/cluster engine for tasks.** The planner guarantees intra-phase disjointness; fire-phase
  only emits an **advisory** same-path warning. `Get-IssueClusterPlan` is **not** generalized over tasks.
- **No auto-advance between phases.** `phase advance` is an explicit human step (the phase gate); status is not
  auto-derived (batch-tier precedent).
- **No spec/plan revision history.** `spec`/`plan` are single TEXT columns (last write wins). A `project_doc`
  revisions table + diff view is a future hook.
- **No GitHub issue per task.** Tasks are ledger-native. Promoting a task to a public GH issue is a future hook,
  not v1.
- **Multi-project concurrency is *supported by the schema*** (`project_id` on every child, `worktree.project`
  link) **but the workflow optimizes for one active project at a time.** No active-project selector, no
  cross-project overlap awareness in v1.
- **Bootstrapping provisions repo + deployment + seed only.** `-NewRepo` creates the GH repo (with an initial
  commit + seeded `PRODUCT.md`/`README`), a bare clone, `hub.config.json`, and the base worktree. It does **not**
  provision cloud infra, CI, secrets, or a database (Open Questions).
- **No headless launching, ever.** Planner and every task-solver open through the windowed wrapper (Critical rule
  #7); `new-project.ps1`/`fire-phase.ps1` never call `claude --print`.
- **No backfill.** Existing worktrees keep `project = NULL` and behave exactly as today.

## Constraints (these shape the design)

- **Backward compatible; idempotent, non-destructive migration.** The four new tables are added with `CREATE
  TABLE IF NOT EXISTS`; `worktree.project` is added by **extending the existing ADD-COLUMN migration loop** in
  `init` (the `PRAGMA table_info` check that already adds the verify columns and `worktree.batch`,
  `review-coverage.ps1` ~lines 172–180). Existing hubs re-run `.\review-coverage.ps1 init` once (the documented
  upgrade path). `project = NULL` behaves exactly as today.
- **One compose/read engine.** Any logic both `review-coverage.ps1` and `fire-phase.ps1` need (project/phase/task
  read shapes; the fire plan derivation) lives once in `ledger-lib.ps1`, dot-sourced by both — mirroring the
  `Get-IssueClusterPlan` extraction.
- **Preview is non-interactive; fire is guarded.** `fire-phase.ps1`'s default (preview) writes nothing and needs
  no TTY. `-Fire` provisions and requires an interactive `Read-Host` "y" **or** `-Yes` (scripted). Hard gates:
  project `approved`, the target phase is the current gated one, and all prior phases `merged` (`-Force`/
  `-SkipReview` overrides for emergencies only).
- **Delegate, don't duplicate.** `fire-phase.ps1` shells out to `new-worktree.ps1` (provisioning + brief + env +
  install + gate) and `review-coverage.ps1` (`register -Project`, `task set`, `phase set`). No re-implementation
  of provisioning or launching.
- **PowerShell / sqlite plumbing** (from Lessons): the script-scoped `Exec`/`Query`/`Scalar` + the `q`
  SQL-escaper; check `$LASTEXITCODE` after native `git`/`gh`/`sqlite3`; pass any comma-bearing native-flag value
  as **one quoted token**; `Invoke-Git` for git exit codes; the launcher-spacing rule (title/name/prompt live
  **inside** the generated `.launchers\*.ps1`, never on the outer `Start-Process` line); the `.git` pointer and
  bare-repo plumbing are untouched.
- **Match existing UX.** Colored `Write-Host` for driver + CLI output; the shared `format-report.ps1` box-table
  for completion / phase / project rollups; HTML surfaces stay **client-rendered** and are validated by exercising
  the embedded JS in node + a headless browser (never by string-matching static HTML).
- **On-subscription only.** Every session (planner, task-solvers) launches through `claude-launch.ps1` via
  `Start-Process pwsh`. No headless path is added anywhere.

## Architecture overview

Eighteen units, each independently understandable/testable:

| # | Unit | Responsibility | Where |
|---|------|----------------|-------|
| 1 | Schema + migration | `project`/`phase`/`task`/`task_target` tables, indexes, `worktree.project` column | `review-coverage.ps1` `init` |
| 2 | `project` verb | `new\|set\|set-spec\|set-plan\|approve\|show\|list\|plan` | `review-coverage.ps1` |
| 3 | `phase` verb | `add\|set\|advance` (advance = the phase gate) | `review-coverage.ps1` |
| 4 | `task` verb | `add\|set\|target` | `review-coverage.ps1` |
| 5 | `register -Project` | stamp `worktree.project` + activity | `review-coverage.ps1` `register` |
| 6 | Read/compose helpers | `Get-ProjectPlan`, `Get-PhaseFirePlan` (fire command list + disjointness check) | `ledger-lib.ps1` |
| 7 | `new-project.ps1` | create project → (optional `-NewRepo` delegation) → launch planner → register | `new-project.ps1` |
| 8 | `new-worktree.ps1 -Task` | provision a task worktree (name/branch, `TASK.md`, project/phase gate, task→in-progress) | `new-worktree.ps1` |
| 9 | `fire-phase.ps1` — preview | resolve phase → list tasks/paths → disjointness warning → worktree names; read-only | `fire-phase.ps1` |
| 10 | `fire-phase.ps1` — fire | per task: `new-worktree -Task` + `register -Project` + windowed launch; phase→active | `fire-phase.ps1` |
| 11 | Planner seed prompt | canonical gated planner prompt (necessity → research/architect → stage → gate) | `CLAUDE.md`, `WORKTREE.md` |
| 12 | Task-solver seed prompt | canonical prompt sourced from a task (owns paths → build → stage-two gate → PR) | `CLAUDE.md`, `WORKTREE.md` |
| 13 | Gates + merge/advance rollup | plan/phase gates; merge runbook + per-phase + per-project box-table | `CLAUDE.md` runbook |
| 14 | Bootstrapping `-NewRepo` | create GH repo + initial commit + seed → reuse bare-clone/config/base-worktree | `setup-hub.ps1`, `init-hub.ps1` |
| 15 | `monitor` projects | "Open projects" section + `project` column on worktree rows | `review-coverage.ps1` `monitor` |
| 16 | Explorer Project view | Project entity + drawer traversal project→phase→task→worktree + phase JOURNEY + spec/plan render | `ledger-explorer.ps1` |
| 17 | Dashboard + digest | project column/section; project/phase/task counts in impact + digest | `ledger-to-html.ps1`, `ledger-lib.ps1`, `hub-digest.ps1` |
| 18 | Tests | schema/migration, CRUD, gates, fire plan, disjointness, HTML traversal, impact | `review-coverage.Tests.ps1` (+ helpers) |

## 1. Schema + migration

Add to the `init` schema block (idempotent), grouped after the `batch` table:

```sql
CREATE TABLE IF NOT EXISTS project(
  id INTEGER PRIMARY KEY,
  slug TEXT NOT NULL UNIQUE,             -- kebab id; drives worktree/branch/doc naming
  name TEXT NOT NULL,
  intent TEXT,                           -- the one-line "why"
  status TEXT DEFAULT 'planning',        -- planning -> plan-gate -> approved -> in-progress -> done | aborted
  repo_kind TEXT DEFAULT 'existing',     -- existing | new
  spec TEXT, plan TEXT,                  -- narrative docs, stored in-ledger (chosen)
  synopsis TEXT,                         -- short summary for lists/monitor
  planner_worktree TEXT,                 -- the planner session that produced the plan
  created_at TEXT DEFAULT (datetime('now')), updated_at TEXT DEFAULT (datetime('now')), notes TEXT);
CREATE TABLE IF NOT EXISTS phase(
  id INTEGER PRIMARY KEY, project_id INTEGER NOT NULL,
  position INTEGER NOT NULL,             -- order within the project (1,2,3,…)
  name TEXT NOT NULL, goal TEXT,         -- goal = what "done" means for this phase
  status TEXT DEFAULT 'pending',         -- pending -> gated -> active -> merged -> done | skipped
  gate_note TEXT,
  created_at TEXT DEFAULT (datetime('now')), updated_at TEXT DEFAULT (datetime('now')),
  UNIQUE(project_id, position));
CREATE TABLE IF NOT EXISTS task(
  id INTEGER PRIMARY KEY, project_id INTEGER NOT NULL, phase_id INTEGER NOT NULL,
  name TEXT NOT NULL, brief TEXT,        -- brief = the task's spec, written into TASK.md at spawn
  track TEXT DEFAULT 'simple',           -- simple | complex
  status TEXT DEFAULT 'planned',         -- planned -> approved -> in-progress -> pr-open -> merged | dropped
  worktree TEXT, branch TEXT, pr INTEGER,
  created_at TEXT DEFAULT (datetime('now')), updated_at TEXT DEFAULT (datetime('now')), notes TEXT);
CREATE TABLE IF NOT EXISTS task_target(
  id INTEGER PRIMARY KEY, task_id INTEGER NOT NULL, path TEXT NOT NULL,
  ownership TEXT DEFAULT 'owns');        -- owns | reads
CREATE INDEX IF NOT EXISTS ix_phase_project ON phase(project_id);
CREATE INDEX IF NOT EXISTS ix_task_phase ON task(phase_id);
CREATE INDEX IF NOT EXISTS ix_task_project ON task(project_id);
CREATE INDEX IF NOT EXISTS ix_task_target_task ON task_target(task_id);
```

`worktree.project` is a **new column on an existing table**, so `CREATE TABLE IF NOT EXISTS` won't add it.
Extend the existing ADD-COLUMN migration (the loop that adds `worktree.batch`): after a `PRAGMA
table_info(worktree)` check, `ALTER TABLE worktree ADD COLUMN project INTEGER;` when absent, then `CREATE INDEX
IF NOT EXISTS ix_worktree_project ON worktree(project);`. Existing hubs run `init` once; `project = NULL` =
not in a project (every current worktree), fully back-compatible.

**Naming note:** top-level entities are bare nouns (`issue`, `batch`, `finding`) and child tables are compound
(`issue_target`, `worktree_issue`) — so `project`/`phase`/`task` + `task_target` is consistent. Phase/task carry
`project_id` directly (denormalized for cheap filtering); `task.phase_id` is the authoritative parent.

## 2. `project` verb (`review-coverage.ps1`)

- **`project new -Slug <s> -Name <n> [-Intent <i>] [-RepoKind existing|new]`** — insert (status `planning`);
  print the new id. Usually called by `new-project.ps1`.
- **`project set -Slug <s> [-Status <st>] [-Synopsis <sy>] [-PlannerWorktree <w>] [-Note <n>]`** — update, stamp
  `updated_at`, log `activity(<planner|orchestrator>,'project',<status/change>,'project <slug>')`.
- **`project set-spec -Slug <s> -File <path>`** / **`project set-plan -Slug <s> -File <path>`** — read the file's
  full contents into the `spec`/`plan` TEXT column (the planner composes long-form markdown in a scratch file and
  imports it, sidestepping CLI quoting). A `-Text '<inline>'` variant is accepted for short content.
- **`project approve -Slug <s>`** — the **plan gate**. Require current `status='plan-gate'`; set
  `status='approved'`; set the **lowest-`position` phase** to `status='gated'`; log activity. Refuses (with the
  remediation) if the project isn't at the plan gate.
- **`project show -Slug <s>`** — the full plan view: the project row + `synopsis` + `spec`/`plan`, then phases
  (position · name · status · goal), and under each phase its tasks (id · name · track · status · worktree · pr)
  with each task's owned/read paths. This is the data source for the plan-gate review and the rollup reports.
- **`project list`** — recent projects: slug · name · status · phase done/total · task merged/total.
- **`project plan -Slug <s>`** — render just `spec` + `plan` (for a task-solver or a human to read the design).

## 3. `phase` verb (`review-coverage.ps1`)

- **`phase add -Slug <s> -Position N -Name <n> [-Goal <g>]`** — insert (`UNIQUE(project_id,position)` guards
  dup positions).
- **`phase set -Id N [-Status <st>] [-Name <n>] [-Goal <g>] [-Note <n>]`** — update + stamp + activity.
- **`phase advance -Slug <s>`** — the **phase gate**. Find the current phase (the `active`/`merged` one of
  lowest position); require it `merged`; set it `done`; set the next-`position` phase `gated`; log activity. If
  there is no next phase, set the project `done`. `-Force` overrides the "must be merged" guard.

## 4. `task` verb (`review-coverage.ps1`)

- **`task add -Phase <id> -Name <n> [-Brief <b> | -File <path>] [-Track simple|complex]`** — insert
  (`project_id` derived from the phase). `-File` imports long-form briefs (same reason as `set-spec`).
- **`task set -Id N [-Status <st>] [-Worktree <w>] [-Branch <b>] [-Pr <p>] [-Note <n>]`** — update + stamp +
  activity. This is how a task-solver reports `pr-open` and the orchestrator reports `merged`.
- **`task target -Task <id> -Targets '<a;b>' [-Reads '<c;d>']`** — set the task's `task_target` rows (`;`/`,`-separated; `-Targets` → `owns`, `-Reads` →
  `reads`), REPLACING any prior set for the task (it DELETEs then re-inserts). The planner calls it once per task; it is the disjointness ledger.

## 5. `register -Project`

Add an optional **`-Project N`** to the existing `register` verb (parallel to `-Batch`): include
`project=N` in the worktree upsert (`INSERT` column + `ON CONFLICT … DO UPDATE SET project=excluded.project`) and
log the project on the register activity row. `fire-phase.ps1` passes it per task; `new-project.ps1` passes it
for the planner worktree (`-WType planner`).

## 6. Read/compose helpers → `ledger-lib.ps1`

Two pure/read-only helpers (take `$Db` explicitly; no script-scoped state), dot-sourced by both
`review-coverage.ps1` and `fire-phase.ps1`:

- **`Get-ProjectPlan($Db, $Slug)`** — the structured project → phases → tasks → targets object (backs `project
  show`, the explorer, and the rollups).
- **`Get-PhaseFirePlan($Db, $Slug, $Position, $Only, $Exclude)`** — resolves the target phase's fireable tasks
  (status `planned`/`approved`), applies `-Only`/`-Exclude`, computes each task's **worktree name + branch**, and
  runs the **advisory intra-phase disjointness check** (returns collisions = pairs of tasks sharing an `owns`
  path). Returns splat-ready `Provision`/`Register` hashtables per task (mirroring `Get-BatchFirePlan`), so the
  fire step is *asserted in tests without launching a window*.

## 7. `new-project.ps1`

Entry point. Params: `-Name`, `-Intent`, `[-Slug]` (else derived), `[-NewRepo <owner/name>]`, `[-HubPath <dir>]`,
`[-NoLaunch]`, `[-DryRun]`.

1. Derive `slug` from `-Name` (reuse the `hub-lib.ps1` slug helper).
2. **If `-NewRepo`:** delegate to the deployment layer (§14) to create the repo + stand up the deployment
   (`-HubPath` chooses where; default a sibling `<name>-hub`). Set `repo_kind='new'`. Otherwise `existing`.
3. **`review-coverage.ps1 project new -Slug … -Name … -Intent … -RepoKind …`**.
4. Provision the **planner worktree** — `new-worktree.ps1 -Name planner-<slug> -Branch plan/<slug> -Install`
   (the planner writes to the ledger, not code; the branch is scratch). Copy `WORKTREE.md` in as usual.
5. **`register -Worktree planner-<slug> -WType planner -Project <id> -Branch plan/<slug>`**;
   `project set -Slug … -PlannerWorktree planner-<slug>`.
6. **Launch** the window through the windowed wrapper with the canonical **planner** seed prompt (§11), identity
   filled. `-NoLaunch` provisions without opening; `-DryRun` writes the launcher without launching.

## 8. `new-worktree.ps1 -Task` mode

A new mode parallel to `-Issue` (the provisioning script owns brief-writing, exactly as `-Issue` owns
`ISSUE.md`). `new-worktree.ps1 -Task <id>`:

- **Look up** the task → its phase → its project. **Gate:** refuse unless `project.status='approved'` **and** the
  task's `phase.status IN ('gated','active')` (print remediation; `-SkipReview` overrides).
- **Name:** folder `task-<id>-<taskslug>`, branch `feat/task-<id>-<taskslug>` (id is globally unique and
  scannable; the project/phase are shown by `monitor`/the ledger link). Base branch = the repo default (or the
  parent-phase base if ever needed).
- **Write `TASK.md`** (git-excluded, like `ISSUE.md`) from `task.brief` + the project `synopsis` + the task's
  owned/read paths, so the brief is force-includable via `@TASK.md`.
- **Stamp** `task set -Id <id> -Status in-progress -Worktree task-<id>-<taskslug> -Branch feat/…`.
- Copy env + `-Install` as usual. Prints the matching `register -Project` + launch command.

`fire-phase.ps1` calls this per task; it may also be run by hand to (re-)spawn a single task.

## 9. `fire-phase.ps1` — preview (default, read-only)

The phase wave driver. Dot-sources `hub-config.ps1` + `ledger-lib.ps1`. Params: `-Project <slug>`,
`[-Phase <position>]` (default = the current `gated` phase), `[-Only <ids>]`, `[-Exclude <ids>]`, `[-Fire]`,
`[-Yes]`, `[-NoLaunch]`, `[-SkipReview]`, `[-Force]`.

- Call `Get-PhaseFirePlan`. **Render** (colored `Write-Host`): a header (project · phase position/name · task
  count), then per task — id · name · track · worktree name it *will* get · owned paths. Then a warnings block:
  the **advisory intra-phase disjointness collisions**, any task not in a fireable status, and the **gate
  status** (project approved? phase gated? all prior phases merged?).
- **Read-only:** writes nothing to ledger/disk/GitHub, exits 0 — safe for the orchestrator to run and paste back.

## 10. `fire-phase.ps1` — fire

On **`-Fire`** (guarded by `Read-Host` "y" unless `-Yes`):

1. **Gate (hard):** project `approved`; the target phase is the current `gated` phase; **all prior phases
   `merged`/`done`**. Abort with remediation if not (`-Force` overrides ordering; `-SkipReview` overrides the
   project-approval gate — emergencies only). A **hard disjointness collision** (two fired tasks share an `owns`
   path) aborts unless `-Force` (this is the one place the "planner guarantees disjointness" invariant is
   enforced at the door).
2. **Per task** (each independent; a failure is reported and skipped, not rolled back):
   - **Provision:** `new-worktree.ps1 -Task <id> -Install` (reuses the gate, `TASK.md`, env, install).
   - **Register:** `review-coverage.ps1 register -Worktree <folder> -WType solver -Project <pid> -Branch <br>`.
   - **Launch** the window through the windowed wrapper (the generated launcher; launcher-spacing rule), seeded
     with the canonical **task-solver** prompt (§12), identity filled. Small stagger between launches.
3. **Transition:** phase `status='active'`; project `status='in-progress'`; each fired `task.status` is already
   `in-progress` (set by `new-worktree -Task`).
4. **Summarize:** which tasks fired (task · worktree · branch), which were skipped, and the phase; remind that
   `monitor` now shows the project and how to merge/advance.

## 11. Planner seed prompt (canonical)

Gated, like the complex prompt. Prepended with `complexPromptPreamble`. Skeleton (documented in `CLAUDE.md`,
rules in `WORKTREE.md`):

```text
<complexPromptPreamble, e.g. /superpowers:using-superpowers>

@WORKTREE.md

You are the PLANNER for project "<NAME>" (slug <SLUG>, project id <PID>) in repo <owner/repo>.
Worktree: <FOLDER>   Branch: <BRANCH>.  You write the DESIGN into the ledger, NOT product code.

WORKTREE.md is your operating manual. Produce a spec + plan + phase/task breakdown, STAGE IT IN THE LEDGER,
then STOP for my approval.

0. NECESSITY (stage zero): consult <ROUTED PERSONA, default hub-principal> — curate the intent + PRODUCT.md +
   any existing code — to confirm this initiative is worth doing and right-sized. Record the consult. HALT if not.
1. RESEARCH / ARCHITECT (subagents in parallel):
     • existing repo → map affected surfaces + constraints.
     • new / blank repo → design the architecture from PRODUCT.md (stack, modules, data, boundaries).
2. STAGE THE PLAN IN THE LEDGER:
     • Spec (problem, requirements, constraints, acceptance, the necessity verdict) → compose to spec.scratch.md, then
         & <hub>\review-coverage.ps1 project set-spec -Slug <SLUG> -File spec.scratch.md
     • Plan (architecture, phase breakdown, risks, test strategy) → plan.scratch.md, then project set-plan -File …
     • ORDERED PHASES:   & review-coverage.ps1 phase add -Slug <SLUG> -Position <k> -Name '…' -Goal '…'
     • Per phase, FILE-DISJOINT tasks (each task = one worktree). YOU OWN the disjointness guarantee: no two
       tasks in a phase may OWN the same file. Put work that must land first in an EARLIER phase.
         & review-coverage.ps1 task add -Phase <phaseId> -Name '…' -File task.scratch.md -Track simple|complex
         & review-coverage.ps1 task target -Task <taskId> -Targets '<owned;owned2>' -Reads '<shared/read>'   (owns + reads set together in ONE call — it replaces the task's whole set)
3. GATE:   & review-coverage.ps1 project set -Slug <SLUG> -Status plan-gate
   Present your key decisions + the phase/task breakdown as a completion report (format-report.ps1) and WAIT for
   my approval. Do NOT fire any phase or write product code. Mark the gate on the monitor:
         & review-coverage.ps1 progress -Worktree <FOLDER> -Status spec-gate
```

## 12. Task-solver seed prompt (canonical)

Like the autonomous solver, but sourced from a **task** (no per-task necessity gate — necessity was decided at
the project plan gate). Skeleton:

```text
@WORKTREE.md
@TASK.md

You are the autonomous task-solver for TASK #<TID> "<task name>" — project "<NAME>" (slug <SLUG>), phase <k>
(repo <owner/repo>).  Worktree: <FOLDER>   Branch: <BRANCH>.

WORKTREE.md is your manual; TASK.md is your brief. You OWN exactly these files: <owned paths>. Do NOT edit files
owned by a sibling task in this phase. The full project design is in the ledger if you need the bigger picture:
    & <hub>\review-coverage.ps1 project plan -Slug <SLUG>

Implement per repo conventions — root cause, not symptom; never paper over failures; surface problems honestly.
Prove it works: a test that fails without your change and passes with it. Then run the STAGE-TWO pre-PR
output-review gate (WORKTREE.md §6b): an independent hub-reviewer review of your diff; resolve findings; re-verify.

Open a PR (base <defaultBranch>); do NOT merge. Record progress:
    & review-coverage.ps1 task set -Id <TID> -Status pr-open -Pr <M>
    & review-coverage.ps1 progress -Worktree <FOLDER> -Status pr-open -Pr <M>
Finish with a completion report (format-report.ps1) + any out-of-scope recommendations (recommend …).
```

A `-Complex` task gets the gated complex preamble + the SPEC/PLAN steps on top (a task can itself be a complex
worktree that spawns child worktrees — the depth/siblings caps still apply).

## 13. Gates + merge/advance rollup (`CLAUDE.md` runbook)

- **Plan gate (hard):** no phase fires until `project.status='approved'` (enforced in `fire-phase.ps1` and in
  `new-worktree.ps1 -Task`).
- **Phase gate (hard):** `fire-phase.ps1` refuses phase N+1 until phase N is `merged` (`-Force` overrides).
- **Merge a task PR** = the existing **merge → migrate** steps, plus `task set -Id <TID> -Status merged` +
  `progress -Worktree <folder> -Status merged`. Render the per-task merge box-table as today.
- **Phase rollup:** when the **last** task of a phase merges, `phase set -Id <phaseId> -Status merged` and render
  a **phase box-table** (`format-report.ps1` fed by `project show` filtered to the phase): one row per task
  (name · worktree · PR · state), migrations applied in the phase, dropped tasks. Then **`phase advance -Slug
  <slug>`** (the human phase gate) → fire the next phase.
- **Project rollup:** when the last phase advances with no successor, the project flips `done`; render a
  **project box-table** (phases × their task counts × PRs) as the closing report.

## 14. Bootstrapping a new repo (`setup-hub.ps1` / `init-hub.ps1` — deployment layer)

A **`-NewRepo <owner/name>`** path where deployment provisioning already lives:

1. `gh repo create <owner/name> --private --add-readme` — the `--add-readme` gives an **initial commit + a
   default branch**, so the subsequent bare clone has a ref to track (avoids the empty-repo "no default branch"
   wrinkle). Seed `PRODUCT.md` (the planner's grounding) as a second commit.
2. Reuse the existing `init-hub.ps1` flow against the new remote: bare clone → `.git` pointer (BOM-free UTF-8/LF)
   → generate `hub.config.json` (repo/cloneUrl/defaultBranch/packageManager/commands — prompted or defaulted) →
   base worktree + upstream tracking → ledger `init`+`seed`.

`new-project.ps1 -NewRepo` delegates here (deployment dir via `-HubPath`, default sibling `<name>-hub`), then
runs its normal project-create + planner-launch **inside** the new deployment. The project tier is otherwise
identical for new vs existing repos; `repo_kind` just steers the planner's stage 1 (architect-from-scratch vs
map-existing).

## 15. `monitor` project awareness

`monitor` gains a `project` column on each worktree row (`COALESCE(project,'')`) and an **"Open projects"**
summary section: for each `status IN ('planning','plan-gate','approved','in-progress')` project — slug · status ·
current phase (position/name) · phase done/total · task in-progress/pr-open/merged counts. Purely presentational
(the passthrough `Query` helper; no bespoke renderer).

## 16. Explorer Project view (`ledger-explorer.ps1`)

A new **Project** entity, shaped like the existing ones:

- New queries for `project`/`phase`/`task`/`task_target`; add them to `dataJson`, the `IX` index maps, and the
  `ENTITIES`/`ORDER` lists; a sidebar Project view with a live open-count.
- **Relationship maps + drawer:** the project drawer traverses **project → phases → tasks → worktrees** (and each
  task → its owned/read paths); the worktree drawer gains a **"Project" chip** linking up. A **phase JOURNEY
  timeline** (reusing the per-issue JOURNEY component) shows pending → gated → active → merged → done across the
  phases, with per-phase task-status counts.
- **Spec/plan render:** the project drawer renders the `spec`/`plan` TEXT (the in-ledger docs) as formatted
  markdown — the payoff that makes "everything in the ledger" legible.
- Validated by exercising the embedded JS in node (traversal assertions) + a headless-browser drawer render
  (client-rendered rule; never string-match the static HTML).

## 17. Dashboard + digest

- **`ledger-to-html.ps1`** — an "Open projects" section (project · status · phase done/total · task counts),
  worktree rows linking to their project. Same client-rendered validation.
- **`Get-ImpactMetrics`** (`ledger-lib.ps1`) — add `ProjectsTotal`/`ProjectsDone`, `PhasesTotal`/`PhasesMerged`,
  `TasksTotal`/`TasksMerged`; **`review-coverage.ps1 impact`** and **`hub-digest.ps1`** render them (projects
  shipped, phases landed, the biggest multi-phase initiative).

## 18. Tests (Pester — `review-coverage.Tests.ps1` + helpers)

Seed a temp DB; assert row state + rendered output; run via the saved module at `C:\mydev\pester-modules`.

- **Schema/migration:** `init` creates the four tables + indexes; the ADD-COLUMN migration adds `worktree.project`
  to a pre-existing worktree table; both idempotent (re-run `init` — no error, no dup, existing rows intact with
  `project` NULL).
- **`project`/`phase`/`task` CRUD:** `new`/`add`/`set`/`target` write expected rows; `set-spec`/`set-plan`/
  `-File` import a file's full contents into the TEXT column; `project show`/`Get-ProjectPlan` return the
  full nested shape.
- **Gate state machines:** `project approve` requires `plan-gate` and flips phase 1 to `gated`; `phase advance`
  requires the current phase `merged`, flips it `done` + the next `gated`, and flips the project `done` at the
  end; `-Force` bypasses.
- **`register -Project`** stamps `worktree.project` (composes with `-Issue`/`-Batch`); omitting it leaves NULL.
- **`Get-PhaseFirePlan`:** task derivation from a phase; `-Only`/`-Exclude`; **worktree-name computation**; the
  **intra-phase disjointness check** flags two tasks sharing an `owns` path (and passes a `reads`-only overlap);
  the **exact command list** the fire step would run (`new-worktree -Task`, `register -Project`, phase/project
  `set`) is asserted **without launching a window**; and the **gate decision** (refuse unless project approved +
  phase gated + priors merged) is asserted directly.
- **`new-worktree.ps1 -Task`** (pure bits factored): folder/branch computation; the project/phase gate decision;
  `TASK.md` composition from a task brief; `task→in-progress` stamp. Provisioning/`git worktree add`/
  `Start-Process` stay integration-level and are not exercised in unit tests.
- **HTML surfaces:** node relationship assertions (project present in `DATA`; project→phase→task→worktree
  traversal resolves; spec/plan payload present) + a headless render of a Project drawer.
- **Impact:** the new project/phase/task counts appear in `Get-ImpactMetrics`.

## Error handling / edge cases

- **Fire before approval** → `fire-phase.ps1` (and `new-worktree -Task`) refuse with the remediation (`project
  approve`); `-SkipReview` override.
- **Fire a phase out of order** → refuse unless prior phases `merged` (`-Force` override).
- **Two tasks in a phase own the same path** → preview shows an advisory warning; **fire aborts** unless `-Force`
  (the planner's disjointness guarantee, enforced at the door). Different files in the same directory are *not* a
  collision (path-exact, like the issue lane's `owns` semantics); a `reads` overlap is expected and never blocks.
- **A task's provisioning fails mid-fire** (git/gh/install) → report + continue with the remaining tasks; the
  phase stays `active` with the tasks that fired. Re-run `fire-phase -Fire -Exclude <done ids>` or
  `new-worktree.ps1 -Task <id>` by hand for the rest.
- **Planner halts at necessity** → `project` left non-`approved`; nothing fires; the halt is recorded as a
  `consult` + activity (visible on `monitor`).
- **Empty phase** (no fireable tasks) → preview says so; fire is a no-op.
- **Non-interactive `-Fire` without `-Yes`** → refuse with a clear message (avoids a hung `Read-Host`).
- **New-repo bootstrap on an existing name** → `gh repo create` fails; surface it and stop before touching the
  deployment.
- **Existing worktrees / ungrouped hubs** → `project = NULL`; `monitor`/explorer/dashboard render exactly as
  today; the issue and batch lanes are untouched.

## Rollout

- **Additive:** four tables + one column (idempotent migration) + three verbs (`project`/`phase`/`task`) + one
  `register` param + two new scripts (`new-project.ps1`, `fire-phase.ps1`) + a `new-worktree.ps1 -Task` mode +
  a `setup-hub`/`init-hub` `-NewRepo` path + `monitor`/explorer/dashboard/digest surfaces + two seed prompts +
  docs + tests. **No destructive migration**; existing hubs run `.\review-coverage.ps1 init` once.
- **Behavior-compatible:** no existing table/column/command changes semantics; `project = NULL` worktrees behave
  as today; the issue lane, batch lane, recon, and complex-worktree flow are all unchanged (the project tier is
  strictly *new capability layered on top*).
- **Suggested build order** (for the implementation plan): (1) schema + migration + `project`/`phase`/`task` CRUD
  + `register -Project` + `Get-ProjectPlan` (the foundation, fully testable with no launching); (2)
  `Get-PhaseFirePlan` + `new-worktree.ps1 -Task` + `fire-phase.ps1` (execution); (3) planner + task-solver
  prompts + `new-project.ps1` + the gate/merge/advance runbook (workflow); (4) `-NewRepo` bootstrapping;
  (5) `monitor` + explorer + dashboard + digest (visibility); (6) docs. Each stage ships independently green.
- **`update-hub.ps1`:** the new tracked files (`new-project.ps1`, `fire-phase.ps1`) join the overlay
  automatically once committed (it enumerates via `git ls-files`); `HUB-STATE.md` stays preserved.

## Open questions / future hooks

- **Task → GitHub issue promotion.** Let a task optionally be filed as a public GH issue (reusing the issue lane)
  for external traceability, keeping the ledger the system of record.
- **DAG phase dependencies + intra-project parallelism.** A `phase_link`/`depends-on` edge so two independent
  phases can fire concurrently (v1 is strictly linear).
- **Auto-derived / auto-advanced status.** Flip phase→`merged` and project→`in-progress`/`done` automatically
  from child state instead of explicit `set`/`advance` (kept manual for predictability + the human gate).
- **Spec/plan revision history.** A `project_doc(project_id, kind, version, body, created_at)` table + an explorer
  diff view, so the in-ledger design gains git-like history (v1 is last-write-wins TEXT).
- **Full deployment scaffolding in `-NewRepo`.** Provision env/secrets/CI/database beyond repo + bare clone +
  config (v1 stops at repo + deployment + `PRODUCT.md` seed).
- **Multi-project concurrency ergonomics.** An active-project selector and **cross-project overlap awareness** —
  which would reintroduce an overlap engine over `task_target` across projects (deliberately deferred).
- **Planner → executor handoff** for the fire step (reuse `handoff.ps1`'s fresh-context idea so firing a phase
  doesn't inherit the planner's heavy context).
- **Cost guard.** A project fans out many worktrees across phases; a fleet-width / token-budget cap on
  `fire-phase.ps1` (capacity-aware, like the batch `-MaxSets` idea).
