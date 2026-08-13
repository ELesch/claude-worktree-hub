# claude-worktree-hub — Multi-Agent Worktree Hub

> **New here? See `README.md`, then run `.\setup-hub.ps1` (idempotent first-run setup). Check readiness with `.\hub-doctor.ps1`.**

> **This directory (the hub root) is an orchestration HUB, not a working copy.**
> It holds a colocated **bare** git repository plus one isolated worktree per task.
> Each worktree is meant to host its own independent Claude Code session so multiple
> agents can work the repo (configured in `hub.config.json`) in parallel without colliding on files,
> hot-reloads, or git locks.
>
> **Do not run app/build/test commands or edit source from the hub root.** The hub root
> has no working tree — `git status` here will error (`this operation must be run in a
> work tree`). That is expected. All real work happens inside a worktree subfolder
> (`main\`, `agent-*\`, …), each of which has its own project-level `CLAUDE.md`.

## Updating the hub itself

This hub's **tooling** — the `.ps1` scripts, `CLAUDE.md`, `WORKTREE.md`, the `.claude\agents\hub-*` experts,
the docs — is tracked in the upstream repo **`ELesch/claude-worktree-hub`**. To pull the latest tooling into
**this deployment**, run `update-hub.ps1` **from this hub root**:

```powershell
.\update-hub.ps1 -DryRun   # preview exactly which files would change (writes nothing)
.\update-hub.ps1           # pull latest, then overlay the tracked tooling files
```

It reads from a pristine **source clone** (default `C:\mydev\claude-worktree-hub`; override with `-Source
<path>`, validated to be a clone of `ELesch/claude-worktree-hub`), refreshes it (`git pull --ff-only`; skip
with `-NoPull`), then copies only the **tracked** files onto this hub — reporting which changed and treating
files that differ only in line endings (CRLF vs LF) as unchanged. **Your runtime data is never touched:**
`hub.config.json`, the `.review\` ledger, the worktrees, `.env*`, and `PRODUCT.md` are gitignored upstream, so
they aren't part of the overlay — and **`HUB-STATE.md` is preserved** even though it's tracked, because it
holds this deployment's live state. Because this section lives in the tracked `CLAUDE.md`, it ships to every
deployment and survives the next update — so any change to the update process itself belongs **upstream**, not
in a deployment's copy.

## Repository

All repo-specific values come from `hub.config.json` (git-ignored; generated from `hub.config.example.json` during `.\setup-hub.ps1`, which calls `.\init-hub.ps1`).

| | |
|---|---|
| GitHub | `<owner/repo>` (from `hub.config.json` → `repo`) |
| Clone URL | `<cloneUrl>` (from config) |
| Default branch | `<defaultBranch>` (from config; default `main`) |
| Stack | your project's stack |
| Package manager | `<packageManager>` (from config; default `pnpm`) |
| Shell | **PowerShell 7 (`pwsh`)** — every `.ps1` script + agent session runs under PS7; `hub-doctor.ps1` blocks if PS7 is absent. See Critical rule #8. |
| Auth | git uses the `gh` CLI credential helper. Set up via `gh auth setup-git`. |

## Directory structure

```text
<hub root>\                  <- the hub (bare repo + worktrees live here)
├── .bare\                   <- the actual git repository data (bare clone)
├── .git                     <- pointer file: contains "gitdir: ./.bare"
├── .launchers\              <- generated per-worktree window launchers (re-runnable)
├── .issue-images\           <- issue screenshots downloaded with gh auth (untracked)
├── .review\                 <- coverage.db (SQLite ledger: topics, findings, activity; untracked)
├── .claude\                 <- hub-* expert advisor agents + settings.json (pins PowerShell 7 as the session shell/tool)
├── CLAUDE.md                <- this file (hub orchestration doc — durable rules/patterns/lessons)
├── HUB-STATE.md             <- LIVE volatile state (current-state one-liner + process notes); @-mention it, update it (not CLAUDE.md)
├── WORKTREE.md              <- canonical STANDING RULES copied into every worktree + @-mentioned in its seed prompt
├── hub.config.example.json  <- config template (tracked); copy to hub.config.json and edit
├── hub.config.json          <- your config (git-ignored); loaded by hub-config.ps1
├── hub-config.ps1           <- config loader: sets $Hub + $HubConfig, exposes Get-LaunchFlags
├── claude-launch.ps1        <- bundled session wrapper (delegates to personal tab-color hook if present)
├── init-hub.ps1             <- bootstrap: bare clone + .git pointer + base worktree + config gen
├── setup-hub.ps1            <- interactive first-run wizard (bootstrap + config + ledger + env + prereqs)
├── update-hub.ps1           <- helper: overlay this deployment's tracked tooling files from the source clone (self-update; -DryRun to preview)
├── hub-doctor.ps1           <- non-interactive readiness report (exit 0 ready / 1 blockers)
├── hub-checks.ps1           <- shared readiness-check library (single source of truth for "ready")
├── new-worktree.ps1         <- helper: provision a worktree (use -Issue <N> for issue work)
├── new-batch.ps1            <- helper: PLAN-AND-FIRE a batch — compose a wave, preview, fire the fleet (one worktree per set)
├── new-project.ps1          <- helper: stand up a PROJECT — create the ledger project + launch a GATED planner worktree (plans into the ledger, stops at the plan gate); -NewRepo bootstraps a brand-new repo+deployment first
├── fire-phase.ps1           <- helper: FIRE a project phase — one worktree per ledger-staged task (preview by default; -Fire to launch), the project-lane sibling of new-batch.ps1
├── remove-worktree.ps1      <- helper: tear a worktree down (worktree + branch only; leaves window + folder)
├── retire-worktree.ps1      <- helper: FULLY retire finished worktree(s) (kill terminal + remove + rm -rf + branch + prune)
├── cleanup-worktree-processes.ps1 <- helper: COMPLETE sweep of processes left by CLOSED worktrees (dry-run default; -Execute)
├── format-report.ps1        <- helper: render the completion / merge report as an aligned Unicode box table
├── fetch-issue-images.ps1   <- helper: download a private issue's images for an agent to Read
├── spawn-child.ps1          <- helper: a complex worktree creates + launches a CHILD worktree (depth-capped)
├── handoff.ps1              <- helper: after the gate, hand a planner off to a FRESH executor session (resets context)
├── new-recon.ps1            <- helper: create + launch a READ-ONLY recon (discovery) worktree (proposes/files issues)
├── launch-recon-fleet.ps1   <- helper: launch a FLEET of recon worktrees (one per surface) for a token burst
├── product.ps1              <- helper: view / append the product brief (PRODUCT.md) that the hub-product-* & hub-principal experts ground their advice in
├── review-coverage.ps1      <- helper: SQLite coverage ledger (topics/findings/activity) + scheduler
├── ledger-explorer.ps1      <- helper: render the ENTIRE ledger (all tables) to ONE interactive offline HTML dashboard (per-entity faceted views + a click-to-traverse detail drawer; Overview IMPACT band + per-issue JOURNEY; follows your OS dark/light) + open in Chrome
├── hub-digest.ps1           <- helper: one-screen shareable digest of hub activity + VALUE (narrative + impact/velocity boxes; -Markdown to paste to a teammate)
├── watch-ledger.ps1         <- helper: background watcher — regenerate the explorer HTML whenever the ledger changes (loops every 60s; -Once for a per-minute scheduled task)
├── hub-lib.ps1              <- shared functions for the helpers (issue bundle, slug, images)
├── ledger-lib.ps1          <- shared: q + Get-IssueClusterPlan + ConvertTo-BatchSets + Get-BatchFirePlan (dot-sourced by review-coverage.ps1 + new-batch.ps1)
├── main\                    <- base worktree, tracks the default branch
├── agent-*\                 <- one isolated worktree per parallel task (created on demand)
├── issue-<N>-*\             <- issue worktree; also contains ISSUE.md + issue-assets\ (git-excluded)
├── cluster-<lowest>-*\      <- grouped wave: one worktree owning several approved issues (ISSUE-<n>.md per member + ISSUES.md)
├── planner-<slug>\          <- gated PLANNER worktree: writes the spec+plan+phases+tasks into the ledger, stops at the plan gate (no product code; the plan/<slug> branch is scratch)
├── task-<TID>-*\            <- project TASK worktree; carries TASK.md (brief + owned/read paths, git-excluded); one PR to the default branch, no Fixes # line
├── recon-<surface>\         <- read-only recon (discovery) worktree; proposes issues, files on approval
└── <parent>--<piece>\       <- child worktree spawned by a complex parent (branch off parent)
```

How the plumbing works: the bare repo in `.bare\` stores all history. The `.git`
**file** (not a folder) at the hub root redirects any git command run from the hub to
`.bare\`. Each worktree folder has its own `.git` file pointing at
`.bare\worktrees\<name>`. The fetch refspec is configured normally
(`+refs/heads/*:refs/remotes/origin/*`) so `git fetch` / `git pull` behave like a
regular clone from inside any worktree.

## Worktree types

The pipeline: **recon/user files issue → `issue sync` → `issue review` (auto-scope) → you approve → `issue
next` (non-overlapping wave) → solver (issue → PR) → verify → gate → merge → migrate.** Human checkpoints at
issue-approval and merge; autonomous burn in between. **Every issue — recon-found OR user-filed — must be
ledger-`approved` before it gets a worktree** (the gate is enforced in `new-worktree.ps1`; see
[Issue lane](#issue-lane-github-issue--ledger--review--overlap-aware-deploy)).

- **Solver** (`issue-<N>-*`, `agent-*`) — picks up a GitHub issue or task and implements it → PR. Simple
  ones are autonomous; complex ones use the gated workflow. Created by `new-worktree.ps1`.
- **Recon / discovery** (`recon-<surface>`) — **read-only**. Deeply reviews ONE *surface* and PROPOSES
  GitHub issues; it changes no code and opens no PRs. Created by `new-recon.ps1 -Surface <surface>`; it
  gates with a `candidate-issues.md` list and files only the ones you approve (label `needs-triage,recon`).
  Surfaces: `app`, `module:<path>`, `database`, `logs`, `platform`, `security`, `performance`, `a11y`,
  `deps`, `tests`. **Token burst:** `launch-recon-fleet.ps1 -Surfaces a,b,c,…` spins up one deep recon
  (each `--effort max` + subagent fan-out) per surface at once — spend = fleet width × subagent depth.
- **Review** (`review-*`) — produces a findings *document* PR (a written audit) rather than a backlog of
  issues. Use when you want a report.

**Why recon is read-only (hard lesson):** discovery agents allowed to remediate will flood unreviewed
PRs — it happened in practice when "read-only" review agents opened ~9 DB/security PRs of their own. Recon
writes only to the coverage **ledger** (below) — never app code, branches, PRs, or even GitHub issues —
so *finding* problems never silently turns into *changing* code.

## Continuous review coverage (SQLite ledger)

`review-coverage.ps1` keeps a hub-local SQLite DB (`.review\coverage.db`) that turns recon from ad-hoc
bursts into a managed, **continuous** coverage program — and doubles as the **all-worktree activity
view** (worktrees log their lifecycle there, which is how you "see" what every session is doing without
reading its window).

Tables: **inventory** (modules/resources/surfaces, scanned from the repo) · **topic** (a coverage cell =
subject × lens, with priority + cadence + last_run) · **run** (history) · **finding** (what recon reviewers
record — staged candidate issues; lifecycle **proposed → verified → filed → completed**, carrying
`verdict`/`confidence`/`scope`/`fixed_by`/`verify_notes`/`orig_severity` + `created_at`/`verified_at`/`completed_at`
dates and a `github_issue` link) · **finding_link** (related/dependency edges between findings: `related` /
`duplicate-of` / `depends-on` / `blocks`) · **activity** (lifecycle event feed from every worktree) · **worktree**
(ONE row per worktree, status updated as it progresses = the live monitor) · **recommendation** (out-of-scope
follow-ups a SOLVER found while fixing its issue: proposed → filed as a GH issue / dismissed; same verify fields) · **hubfinding** (problems with the hub's OWN operating layer — prompts/config/scripts/memory/env — logged by any worktree or the orchestrator; lifecycle open → resolved/dismissed, fixed by editing a hub artifact, **never** a GH issue) · **consult** (one row per expert consultation a worktree logged — `expert`/`area`/`question`/`advice`/`decision`/`followed` (yes|partial|overridden)/`rationale`; append-only; the `overridden`+rationale rows are the signal for improving the experts; the stage-two pre-PR code review is recorded here too — `expert='hub-reviewer'`, `area='code-review'`).

**Monitoring every worktree:** the orchestrator `register`s each worktree at launch; the agent reports
`progress` (working → spec-gate → pr-open, or blocked) and `recommend`s any out-of-scope issues it found; then
`review-coverage.ps1 monitor` is the one-screen view of who's working / waiting / done plus the pending
follow-up backlog — so you watch all worktrees without reading their windows.

The loop: **`run` picks the due topics (priority × staleness) → launches recon → recon writes findings +
activity to the ledger → `verify` each finding (still-valid / already-fixed / out-of-scope; recalibrate
severity + scope; link related/dependent findings) → you triage the verified-still-valid → `promote` files
approved findings as GitHub issues → solver worktrees fix them → `resolve` stamps completion at merge.**
No per-window gate; the human checkpoint is one triage view over the DB. **Always `verify` before `promote`** —
verification reads the *current* code + merged PRs, so it catches findings already fixed or out of scope
before they become noise in the issue tracker. Verification is itself a read-only
fan-out (one subagent per finding); it writes only verdicts/links to the ledger, never code or GitHub.

```powershell
.\review-coverage.ps1 init ; .\review-coverage.ps1 seed     # one-time: schema + scan repo -> topics  (setup-hub.ps1 runs these automatically)
# existing hub upgrading to the hub-findings / consult channels? re-run init once (idempotent) to add the new tables:
.\review-coverage.ps1 init
.\review-coverage.ps1 due  -N 8                              # what's due now (priority x staleness)
.\review-coverage.ps1 run  -N 3                              # launch recon for the top-3 due topics
.\review-coverage.ps1 report                                 # coverage %, oldest unreviewed, by area
.\review-coverage.ps1 impact                                 # the hub's VALUE from the ledger (shipped / quality caught / work avoided / parallelism / coverage) as a shareable box-table
.\review-coverage.ps1 velocity                               # cycle-time (filed->reviewed->approved->merged) + throughput + open backlog, from the issue timestamps
.\review-coverage.ps1 status                                 # recent activity across ALL worktrees
.\review-coverage.ps1 findings -Unverified                   # the verify QUEUE (proposed findings not yet verified)
.\review-coverage.ps1 verify -Id 81 -Verdict still-valid -Severity High -Scope '<files+effort>' -Note '<evidence>' [-Related '93' -DependsOn '..' -FixedBy 'PR #N' -Confidence high -Dismiss]
.\review-coverage.ps1 verify-rec -Id 93 -Verdict already-fixed -FixedBy 'PR #N' -Note '<evidence>' [-Severity Low -Confidence high -Dismiss]   # verify a RECOMMENDATION (same fields as verify; already-fixed/out-of-scope auto-dismiss; no link edges)
.\review-coverage.ps1 findings ; .\review-coverage.ps1 promote -Id 5   # recon triage (verified) -> file as a GH issue
.\review-coverage.ps1 resolve -Id 81 -Issue 701              # stamp completed_at + status=completed when the fix merges
.\review-coverage.ps1 monitor                                # live status of EVERY worktree + pending follow-ups + recent consults
.\ledger-explorer.ps1                                        # render the ENTIRE ledger (every table) as ONE interactive offline HTML dashboard -- sidebar per entity, faceted filters, click-to-traverse detail drawer, Overview IMPACT band + per-issue JOURNEY timeline, follows your OS dark/light (-NoOpen to just write it)
.\hub-digest.ps1 [-Markdown]                                 # one-screen shareable digest: plain-English narrative + the impact & velocity boxes (-Markdown = paste-ready; -NoBoxes = narrative only)
.\watch-ledger.ps1                                           # background watcher: regenerate the explorer whenever the ledger DB changes; loops every 60s (-Once = one-shot for a scheduled task)
.\review-coverage.ps1 recommendations ; .\review-coverage.ps1 file-rec -Id 3   # solver follow-up triage -> GH issue
# --- hub findings (problems with the hub's OWN prompts/config/scripts/memory/env) ---
.\review-coverage.ps1 hubfind -Worktree <folder|orchestrator> -Category <env|tool|prompt|config|memory|other> -Title '..' -Detail '..' [-Severity ..]   # log one (any worktree or the orchestrator)
.\review-coverage.ps1 hub-findings [-All]                    # triage list (open by default)
.\review-coverage.ps1 hub-resolve -Id 4 -Target <prompt|config|script|memory> -Note '<what changed>'   # close after editing the real artifact (or -Dismiss)
# --- expert consultations (worktrees consult hub-* advisor agents; advisory; recorded for observability) ---
.\review-coverage.ps1 consult -Worktree <folder> -Expert hub-<x> -Question '..' -Decision '..' -Followed <yes|partial|overridden> [-Area .. -Advice '..' -Rationale '..' -Issue N]   # record a consultation + decision
.\product.ps1 -Show ; .\product.ps1 -Append '<product insight>'   # view / update the product brief the hub-dx-product & hub-principal experts ground their advice in
# --- issue lane (ALL GH issues -> ledger -> review -> approve -> overlap-aware deploy) ---
.\review-coverage.ps1 issue sync                             # pull every OPEN GH issue into the ledger (origin: user|recon|recommendation)
.\review-coverage.ps1 issue unreviewed                       # the review QUEUE (synced, not yet reviewed) -> drives the fan-out
.\review-coverage.ps1 issue record-review -Id 42 -Targets 'src/lib/page-queries.ts' -Severity Medium -Track simple -Verdict still-valid [-Reads '..' -Effort M -Note '..' -Related '7' -DependsOn '..']
.\review-coverage.ps1 issue list [-Status reviewed]          # triage table: origin, sev, track, #owned-paths, overlap count
.\review-coverage.ps1 issue show -Id 7                       # full review detail: owned/read paths + overlapping issues + links
.\review-coverage.ps1 issue approve -Id 42                   # human checkpoint: reviewed -> approved (clears the worktree gate)
.\review-coverage.ps1 issue next -N 8                        # the OVERLAP-AWARE selector: highest-priority approved wave, file-disjoint
.\review-coverage.ps1 issue clusters [-MaxIssues 4 -MaxFiles 8]  # GROUPED-WAVE proposal: bundle approved simple issues that overlap on owned files (capped) + advisory same-area proposed findings/recs (read-only; companion to 'next')
.\new-batch.ps1                                              # PREVIEW the next plan-and-fire wave (read-only); -Fire [-Yes] to launch; -Exclude/-Only/-MaxSets to edit
.\review-coverage.ps1 batch set -Id N [-Title l -Status in-process|merged|retired|aborted -Note '..'] | batch show -Id N | batch list   # batch tier
.\review-coverage.ps1 register -Worktree w -WType solver -Issue N -Branch b -Batch N   # stamp a worktree's batch (new-batch does this per set)
# --- project lane (multi-phase initiative: project -> phase -> task; the planner stages it, you gate, fire-phase fires it) ---
.\new-project.ps1 -Name 'Neon Snake game' -Intent '..'       # create the project + launch a GATED planner worktree (plans INTO the ledger, STOPS at the plan gate); -NewRepo owner/name bootstraps a brand-new repo+deployment first; -DryRun previews
.\review-coverage.ps1 project list | project show -Slug s | project plan -Slug s   # review the staged plan: phases, tasks, owned/read paths, spec/plan text
.\review-coverage.ps1 project approve -Slug s                # the PLAN GATE (human checkpoint): plan-gate -> approved; gates phase 1 (clears fire-phase)
.\fire-phase.ps1 -Project s [-Phase N]                       # PREVIEW the gated phase's tasks (read-only); -Fire [-Yes] provisions one worktree per task; -Only/-Exclude to edit the wave
.\review-coverage.ps1 phase set -Id N -Status merged | phase advance -Slug s        # per phase: mark merged, then advance = the PHASE GATE (phase N+1 waits until N merged)
.\review-coverage.ps1 task set -Id N -Status merged          # per task at merge (planner-facing CRUD stages the plan: project set-spec/set-plan, phase add, task add, task target)
```
Worktree-facing (recon agents call): `activity -Worktree w -WType recon -Event started`,
`finding -Worktree w -Topic t -Title … -Severity … …`, `complete -Topic t -Worktree w`.
Solver/orchestrator-facing (worktree monitoring): orchestrator `register -Worktree w -WType solver -Issue N
-Branch b` at launch; solver `progress -Worktree w -Status <working|spec-gate|pr-open|blocked|…> [-Pr M]` and
`recommend -Worktree w -Issue N -Title … [-Area … -Severity … -Detail …]`; orchestrator `progress -Status
merged` then `retired` at merge, and `file-rec -Id n` / `dismiss-rec -Id n` to triage the recommendations.

**Continuous cadence:** a scheduled task firing `.\review-coverage.ps1 run -N k` at a regular rate = rolling
coverage where the riskiest/stalest cells are always reviewed first; recon auto-records to the ledger, so
nothing piles up at a window and you triage async.

### Issue lane: GitHub issue → ledger → review → overlap-aware deploy

Recon findings are not the only source of work — issues also arrive **directly** (you file them) or as
**solver follow-ups** (`file-rec`). To make the ledger the **complete backlog of record** and turn the
"will these worktrees collide?" question into a *query* (instead of an ad-hoc subagent analysis every wave),
every open GitHub issue flows through the same review discipline before it earns a worktree:

1. **`issue sync`** — upserts every open GH issue into the `issue` table (caches number/title/labels/author,
   derives `origin` = user | recon | recommendation, back-links a finding/rec it came from, carries that
   severity as a hint). Closed issues are marked `closed`.
2. **Review fan-out (orchestrator-driven)** — `issue unreviewed` is the queue; the **orchestrator dispatches
   one read-only subagent per unreviewed issue** (NEVER a headless `claude` — Critical rule #7; these are
   in-session `Agent` subagents, subscription-covered, exactly how a batch's scope is mapped). Each reads the
   issue + codebase and calls **`issue record-review -Id N -Targets '<owned files>' -Severity .. -Track
   simple|complex -Verdict still-valid [-Reads .. -Related .. -DependsOn ..]`**, which records **structured
   owned/read paths** in `issue_target`, the review fields, and overlap edges in `issue_link`, setting
   `review_status='reviewed'`. Subagents write ONLY to the ledger (no code, no GitHub, no PRs).
   *No Agent tool in this session?* The fan-out doesn't lapse — review the issues sequentially yourself
   (same reads, same `issue record-review` calls) and say so in the summary; see sld-conventions
   § Review Runtime for the house-wide degradation rule (added 2026-08-13).
3. **You approve** — `issue list -Status reviewed` → `issue approve -Id N` (or `issue dismiss`). This is the
   **human checkpoint**; `approved` is what the worktree gate requires.
4. **`issue next -N k`** — the **overlap-aware selector**: from `approved` issues (user-origin first, then by
   severity), greedily pick the highest-priority wave whose **owned paths don't collide** with an
   already-picked issue OR any **active** worktree's owned paths (active worktree paths come from
   `worktree.issue → issue_target`). It prints the wave + a "deferred (overlap → file)" list. Selector only —
   you then provision with `new-worktree.ps1` / the batch driver.

**The hard gate:** `new-worktree.ps1 -Issue N` refuses to provision unless `issue.review_status='approved'`,
printing the remediation commands; `-SkipReview` overrides (emergencies only). `monitor` shows each active
worktree's owned-path count so file ownership across in-flight work is visible at a glance. The recon
`finding → verify → promote` path still feeds in — a promoted finding becomes a `synced` issue with its
scope/severity carried over. See the **Issue lane** section above for the full design.

**Overlap semantics:** two issues *conflict* when both **own** the same path (blocks co-scheduling);
different files in the same directory is a *soft* note (shown, non-blocking) — the judgement call stays yours.

**Shared surfaces (record as reads, not owns):** integration files that almost every feature touches — the
app entrypoint (e.g. `src/main.ts`), global styles (`src/style.css`), the HTML shell (`index.html`) — must be
recorded in **`-Reads`**, never `-Targets`. Recording them as *owns* makes the overlap graph collide on the
one file they all share and needlessly **serializes** a wave that is otherwise file-disjoint. Their conflicts
are additive unions reconciled at assembly, so when reviewing a UI issue, list these in `-Reads` and treat
them as *expected merge-reconciliation points* rather than blockers.

### Batches (plan-and-fire waves) — Phase 3

A **batch** is a persisted collection of worktree sessions fired as one wave; a **set** is the issues one
worktree owns (a singleton or a `worktree_issue` cluster). Where `issue next`/`issue clusters` only *propose*
a wave, **`new-batch.ps1`** persists and fires it:

- **`.\new-batch.ps1`** — read-only PREVIEW (the default): composes the overlap-aware wave (reusing
  `Get-IssueClusterPlan`) and prints each set → its issues, owned paths, advisory siblings, and deferrals.
  Safe to run and paste back. Edit the wave with **`-Exclude N,…` / `-Only N,…` / `-MaxSets k`** (+ `-MaxIssues`/`-MaxFiles` caps), then re-preview.
- **`.\new-batch.ps1 -Fire`** (interactive confirm) or **`-Fire -Yes`** (scripted) — creates the `batch` row,
  then per set: `new-worktree.ps1 -Issue`/`-Issues` (the approval gate still applies) → `register … -Batch` →
  a seeded launcher opened through the windowed wrapper (solver / grouped-wave prompt). `-NoLaunch` provisions
  without opening windows; `-SkipReview` bypasses the gate (emergencies only). Never headless (Critical rule #7).
- **Track it:** `review-coverage.ps1 monitor` shows an Open-batches section + a batch column; `batch show -Id N`
  lists the batch's worktrees and their member issues; the explorer has a Batch view/column.
- **Lifecycle:** `in-process → merged → retired | aborted`, set with `review-coverage.ps1 batch set -Id N -Status …`.

### Project lane: multi-phase initiatives (project → phase → task)

The **project lane** is the hub's top planning tier — a **parallel lane to the issue/batch lanes** (not a
wrapper) for work too big or too coherent to run as discrete backlog items: **highly complex / wide-blast-radius
initiatives** and **building a new app from scratch**. Where the issue lane deploys *individual* approved issues
and a batch fires a *wave* of them, a **project** stages one initiative as an ordered set of **phases**, each a
file-disjoint set of **tasks**, and fires it **one phase at a time** — with everything (spec, plan, phases,
tasks, owned paths) persisted in the ledger.

**The model.** `project → phase → task → worktree`. A project has ordered **phases** (linear by position); a
phase has **tasks** made **file-disjoint by construction**; each task becomes **one worktree → one PR**. The
`spec`/`plan` live as TEXT on the project row (single source of truth), so the whole initiative is readable from
the CLI (`project show` / `project plan`) and the explorer.

**The rhythm** (drivers: `new-project.ps1`, `fire-phase.ps1`; CLI: `review-coverage.ps1 project|phase|task`):

1. **Stand up** — `.\new-project.ps1 -Name '<initiative>' -Intent '<why>'` creates the project row and launches
   a **gated PLANNER worktree** (`planner-<slug>`). `-NewRepo owner/name` first bootstraps a brand-new repo +
   its own hub deployment, then plans inside it.
2. **Plan (gated)** — the planner confirms necessity (`hub-principal`), researches (existing repo) or architects
   from `PRODUCT.md` (new repo), and **stages the spec + plan + phases + tasks INTO the ledger** (`project
   set-spec/set-plan`, `phase add`, `task add`, `task target`). It **owns the guarantee that a phase's tasks are
   file-disjoint** (the hub runs no overlap engine — `fire-phase` warns on a same-path collision in preview and
   refuses to fire on it unless `-Force`). It writes **no product code**,
   opens **no PR**, and **STOPS at the plan gate**.
3. **Approve (the PLAN GATE — human checkpoint)** — review the staged plan (`project show -Slug <s>` / `project
   plan -Slug <s>`), then `project approve -Slug <s>` (transitions `plan-gate → approved` and gates phase 1). No
   phase fires until the project is `approved`.
4. **Fire a phase** — `.\fire-phase.ps1 -Project <s>` previews the gated phase (read-only); `-Fire -Yes`
   provisions **one worktree per task** (`task-<TID>-*`, via `new-worktree.ps1 -Task`) and launches each with the
   **task-solver prompt**. Task-solvers skip the stage-one necessity gate (decided at the plan gate) and add no
   `Fixes #` line; each still runs the stage-two pre-PR review and opens its own PR.
5. **Merge → advance** — merge each task PR (the usual **merge → migrate**), then `task set -Id <TID> -Status
   merged`. When the phase's **last** task merges, `phase set -Id <phaseId> -Status merged` then **`phase advance
   -Slug <s>`** (the **PHASE GATE**) marks it done and gates the next phase — which `fire-phase` then fires. The
   last phase advancing flips the project `done`.

**Two hard gates** bracket every phase: the **plan gate** (`project approve` — nothing fires until the project is
approved) and the **phase gate** (`phase advance` — phase N+1 can't fire until phase N is `merged`; `-Force`
overrides, emergencies only). Both are enforced in `fire-phase.ps1` and `new-worktree.ps1 -Task`.

**When to reach for it.** Use a project when one **coherent initiative** needs staged, gated, multi-wave
execution (or a **brand-new app**); use the **issue/batch lanes** for discrete, independently-shippable backlog
items. The lanes coexist — a project's tasks are ledger-native (no GitHub issue per task).

The canonical **planner** and **task-solver** seed prompts are under *"Project-lane seed prompts (planner &
task-solver)"* below; the **merge → rollup → advance** runbook is *"Project phases: task merge → phase rollup →
advance"* under Merging; the planner/task-solver **standing rules** are `WORKTREE.md` §3a. Full design:
`docs/superpowers/specs/2026-07-03-projects-phases-tasks-design.md` and the milestone plans under
`docs/superpowers/plans/`.

---

## Provisioning a new agent worktree

**Always run worktree management from the hub root**, so paths resolve correctly. The helper script does
this for you and also copies env files and (optionally) installs dependencies — the two steps that are easy
to forget because worktrees are physically separate folders.

### Preferred: the helper script

> **Review gate:** `new-worktree.ps1 -Issue N` refuses to provision unless the issue is
> **`review_status='approved'`** in the ledger (run `issue sync` → review fan-out → `issue approve` first;
> see [Issue lane](#issue-lane-github-issue--ledger--review--overlap-aware-deploy)). Bypass with `-SkipReview`
> only in emergencies. Non-issue worktrees (`-Name` only) are unaffected.

```powershell
# Work a GitHub issue (PREFERRED for issues): auto-names the worktree + branch from the
# issue title AND drops the issue's full resources into the worktree (ISSUE.md = text +
# comments + metadata; issue-assets\ = screenshots downloaded with gh auth):
.\new-worktree.ps1 -Issue 42 -Install        # requires the issue to be ledger-approved (gate)

# Work a GROUPED WAVE from an `issue clusters` proposal (one worktree owning several approved issues):
# auto-names cluster-<lowest>-<slug>, gates that EVERY member is approved, writes ISSUE-<n>.md per member +
# an ISSUES.md cover sheet, and prints the matching `register -Issues` command:
.\new-worktree.ps1 -Issues 12,15,19 -Install   # requires ALL members ledger-approved (gate)

# New task on a brand-new branch (branches off latest origin/<defaultBranch>), copy env, install deps:
.\new-worktree.ps1 -Name agent-my-task -Install

# New branch off a specific base:
.\new-worktree.ps1 -Name agent-my-fix -Branch fix/my-fix -BaseBranch main -Install

# Check OUT an existing remote branch into a worktree instead of creating one:
.\new-worktree.ps1 -Name wt-my-branch -Branch my-feature-branch -Existing -Install
```

`-Name` is the folder name (and, for new branches, the default branch suffix). The
script fetches origin, creates/checks out the branch, copies env files from the base worktree if
present (files listed in `hub.config.json` → `envFiles`), and runs `<installCmd>` (e.g. `pnpm install`)
when `-Install` is passed. It prints the next step.

### Issue worktrees (the issue's full resources come with it)

Pass `-Issue <N>` (or just name the worktree `issue-<N>-…` and the number is auto-detected).
On top of the normal steps, the script writes the issue's complete brief into the worktree:

- **`ISSUE.md`** — title, body, comments, labels, assignees, state, URL, with any image
  links rewritten to local paths.
- **`issue-assets\`** — every screenshot, downloaded **authenticated** via `gh`
  (private-repo attachment URLs 404 on a plain fetch — see Lessons).

Both are git-excluded through `.bare/info/exclude`, so they never get committed in any
worktree. The seed prompt **`@`-mentions `@ISSUE.md`** (alongside `@WORKTREE.md`) so the brief is
**force-included** in the agent's context at launch — the self-contained brief, screenshots included,
with no network/auth steps required (don't rely on the agent choosing to open it).

### Equivalent raw git (if you prefer to do it by hand)

```powershell
# from the hub root
git worktree add -b feature/<task> agent-<task> origin/main   # new branch
git worktree add wt-<branch> <existing-branch>                # existing branch
Copy-Item main\.env agent-<task>\.env -ErrorAction SilentlyContinue
cd agent-<task>; pnpm install   # replace with your installCmd from config
```

### Then launch the agent

Sessions here start through the **bundled launcher** `claude-launch.ps1`, which delegates to a personal
tab-color hook if present (paints the Windows Terminal tab by session state: idle / working / waiting)
and otherwise runs `claude` directly. It takes `[ValueFromRemainingArguments]` and passes all args
straight through. Standard invocation (**auto permission mode** + **max effort** — always use these for
new worktree sessions; configured via `hub.config.json` → `launch.*` and read by `Get-LaunchFlags`):

```powershell
cd <hub root>\agent-<task>
& ..\claude-launch.ps1 --permission-mode auto --effort max
```

**Why `--permission-mode auto` (not `--dangerously-skip-permissions`).** Auto mode runs a classifier
that auto-ALLOWS the routine solver workflow (install declared deps, edit files in project scope, run
tests, push to the session's own feature branch, open the PR the task asked for) while it **soft-denies**
the genuinely dangerous things — production deploys / DB migrations, force-push, pushing to the default
branch, `rm -rf` of pre-existing files, editing `.claude/*` config — and **hard-denies** data exfiltration.
A soft/hard-deny surfaces an approval **prompt in that worktree's window** (the wrapper is interactive), so
the session still runs unattended for normal work but you get real guardrails on the destructive edge —
strictly safer than bypassing every check. Inspect/tune the rules with `claude auto-mode defaults|config`.

Add `--name <label>` and an initial prompt as usual — they forward to `claude`. The generated
`.launchers\*.ps1` already invoke Claude this way. That session is fully isolated to its folder.

**Register it on the monitor.** Right after launching each worktree, add it to the SQLite ledger so
`.\review-coverage.ps1 monitor` tracks it from the start (the session then updates its own status):
```powershell
& .\review-coverage.ps1 register -Worktree <folder> -WType solver -Issue <N> -Branch <branch>
# grouped wave (one worktree, several issues) — links all members so in-flight/monitor see the full footprint:
& .\review-coverage.ps1 register -Worktree <folder> -WType solver -Issues <N,M,...> -Branch <branch>
```

### Seeding the agent's task prompt — two tracks

**Simple worktrees** (small, contained fix, clear acceptance — most issue picks): **autonomous**.
Prompt = `@WORKTREE.md` + `@ISSUE.md` (force-included) → `<installCmd>` (e.g. `pnpm install`) → implement per repo conventions →
`<verifyCmd>` (e.g. `pnpm verify`) + tests → commit, push, open a PR (don't merge). No gate.

**Force-include context with `@`-mentions, don't ask the agent to "read" it.** Every solver/child worktree
carries two git-excluded files that `new-worktree.ps1` / `spawn-child.ps1` drop in at creation: **`WORKTREE.md`**
(the canonical standing rules — copied from the hub-root `WORKTREE.md`) and, for issue worktrees, **`ISSUE.md`**
(the full brief). Seed prompts begin with the literal `@`-mentions `@WORKTREE.md` and `@ISSUE.md` so their
contents are **forced into the agent's context** rather than relying on the agent to open them. This keeps the
per-issue prompt **thin** — identity (`#<N>`/`<FOLDER>`/`<BRANCH>`) + issue-specific guidance + "follow
WORKTREE.md" — while all the durable rules live in one editable file. **Edit `<hub root>\WORKTREE.md`**
to change the rules for every future worktree (it covers the quality bar, the workflow, the report + ledger
format, the env note, the hard constraints, and the **merge→migrate** rule).

**Seed-prompt standards (BOTH tracks — always include).** Every solver prompt must hold the agent to the
standard of a **professional app-development team**: research/understand the root cause before writing code,
follow the repo's existing patterns and conventions, write clean maintainable code, and prove it works with
tests + verification. It must **explicitly forbid covering up, hiding, or papering over** errors, failures,
or problems — the agent surfaces them honestly (failing tests, build breaks, flawed assumptions, unclear
requirements, real root causes) and fixes the *cause*, not the symptom; if it can't fully solve it, say so
plainly. When the gate calls for design docs, require a **proper** SPEC.md + PLAN.md (problem, approach,
files, risks, test strategy) — never "short".

**Product-necessity gate (stage one) — pick the persona to route.** Every solver runs the stage-one
product-necessity gate in `WORKTREE.md` (§6a) before coding. When seeding, name the routed persona in the
prompt (default `hub-product-owner`), chosen from the item's labels/area:

| Issue is about… | Route to |
|---|---|
| UX, a11y, error messages, user-facing behavior/copy, onboarding | `hub-product-user` |
| feature scope, priority, roadmap fit, "should we even build this" | `hub-product-owner` (default) |
| perf, refactor, tech-debt, security, deps, observability, tests, internal tooling | `hub-product-maintenance` |

The routed persona's response includes an "Also consult" field when a sibling lens is warranted; the worktree runs that follow-up. One persona per item is the default.
User-origin issues are confirmed/right-sized, never auto-halted (the user's request outranks the persona).

**Pre-PR output-review gate (stage two) — always in the prompt.** Every solver also runs the stage-two pre-PR
gate in `WORKTREE.md` (§6b) after implementing, before the PR: it **proves the fix works** (a behavioral test)
and gets an **independent `hub-reviewer` code review** of the diff (which also confirms each acceptance
criterion), recorded as a `consult` (`area='code-review'`). It is autonomous — no new human checkpoint; the
human still merges, now with a diff that has already been vetted. Both canonical prompts below carry a one-line
reminder of it.

The **canonical autonomous (simple-track) solver prompt** — fill `<N>`/`<FOLDER>`/`<BRANCH>` and the
issue-specific guidance:

```text
@WORKTREE.md
@ISSUE.md

You are the autonomous solver for GitHub issue #<N> (repo <owner/repo>).
Worktree: <FOLDER>   Branch: <BRANCH>

WORKTREE.md (above) is your operating manual — follow it. ISSUE.md (above) is your brief.
Where WORKTREE.md shows <FOLDER>/<BRANCH>/<N>/<M>, use this worktree's values (<M> = the PR you open).

Stage one (before any code): run the stage-one product-necessity gate in WORKTREE.md — consult <ROUTED PERSONA, default hub-product-owner>, curating the issue + current code + origin + PRODUCT.md, to confirm this is real, necessary, and right-sized. HALT or ask me per that section if it isn't.

Before the PR (stage two): run the pre-PR output-review gate (WORKTREE.md §6b) — prove the fix works (a test that fails without it, passes with it) and get an independent hub-reviewer code review of your diff; resolve what it raises and re-verify, then open the PR.

Issue-specific steer: <issue-specific guidance>

Begin.
```

#### Grouped-wave solver prompt (one worktree → one PR closing N issues)

When you provisioned a cluster with `new-worktree.ps1 -Issues 12,15,19`, seed the worktree with this
variant — it `@`-mentions the `ISSUES.md` index plus every member brief, and tells the agent to close all
members in one PR:

```text
@WORKTREE.md
@ISSUES.md
@ISSUE-12.md
@ISSUE-15.md
@ISSUE-19.md

You are the autonomous solver for a GROUPED WAVE of GitHub issues #12, #15, #19 (repo <owner/repo>) — same
area. Worktree: <FOLDER>   Branch: <BRANCH>

WORKTREE.md (above) is your operating manual — follow it, especially §2a "Grouped waves". ISSUES.md is the
wave cover sheet; each ISSUE-<n>.md is that member's full brief (all force-included above).

You own ALL of these issues in this one worktree. Implement each member's fix on this branch, then open ONE
PR whose body has one `Fixes #<n>` line per member (#12, #15, #19) so they all auto-close on merge. DO NOT
merge.

Stage one (before any code): run the stage-one product-necessity gate (WORKTREE.md §6a) ONCE for the wave,
routed to <ROUTED PERSONA, default hub-product-owner>, judging EACH member. Drop or ask about any member the
persona flags as not-necessary (per §2a) — do not halt the whole wave.

Before the PR (stage two): run the pre-PR output-review gate (WORKTREE.md §6b) ONCE over the combined diff — prove each member's fix works and get an independent hub-reviewer review that confirms every member's acceptance criteria; resolve what it raises and re-verify, then open the single PR.

Wave-specific steer: <any per-member guidance>

Begin.
```

#### Project-lane seed prompts (planner & task-solver)

The **project lane** (`project → phase → task`; full design in `docs/superpowers/specs/2026-07-03-projects-phases-tasks-design.md`) uses two canonical seed prompts, both emitted for you by the drivers — you don't hand-write them. They live as pure builders in `hub-lib.ps1` (`New-PlannerSeedPrompt`, `New-TaskSeedPrompt`) so the driver and the docs never drift.

**Planner prompt** — emitted by `new-project.ps1` into the planner worktree's launcher. Gated: the planner writes the design **into the ledger** and STOPS at the plan gate; it writes no product code. Skeleton (identity/id filled in per project):

```text
<complexPromptPreamble, e.g. /superpowers:using-superpowers>

@WORKTREE.md

You are the PLANNER for project "<NAME>" (slug <SLUG>, project id <PID>) in repo <owner/repo>.
Worktree: planner-<SLUG>   Branch: plan/<SLUG>.  You write the DESIGN into the ledger, NOT product code.

0. NECESSITY: consult hub-principal (intent + PRODUCT.md + existing code); record the consult; HALT if not worth doing.
1. RESEARCH / ARCHITECT (subagents): existing repo -> map surfaces; new repo -> architect from PRODUCT.md.
2. STAGE THE PLAN IN THE LEDGER (compose to a scratch file, then import):
     project set-spec -Slug <SLUG> -File spec.scratch.md   ;   project set-plan -Slug <SLUG> -File plan.scratch.md
     phase add -Slug <SLUG> -Position <k> -Name '<phase>' -Goal '<done means>'
     task add -Phase <phaseId> -Name '<task>' -File task.scratch.md -Track simple|complex
     task target -Task <taskId> -Targets '<owned;owned2>' -Reads '<shared>'      # YOU guarantee intra-phase disjointness
3. GATE: project set -Slug <SLUG> -Status plan-gate  ;  progress -Worktree planner-<SLUG> -Status spec-gate
   Present the phase/task breakdown (format-report.ps1) and WAIT for approval. Fire nothing; write no code.
```

**Task-solver prompt** — emitted by `fire-phase.ps1` into each fired task's launcher. Autonomous, sourced from a **task** (not a GitHub issue): its necessity was decided at the plan gate, so it runs **no** stage-one product-necessity gate and adds **no `Fixes #`** line. Skeleton:

```text
@WORKTREE.md
@TASK.md

You are the autonomous task-solver for TASK #<TID> "<task name>" - project "<NAME>" (slug <SLUG>), phase <k> (repo <owner/repo>).
Worktree: task-<TID>-<slug>   Branch: feat/task-<TID>-<slug>

You OWN exactly these files: <owned paths>. Do NOT edit a sibling task's files. Full design: project plan -Slug <SLUG>.
This is a PROJECT TASK, not an issue: SKIP the stage-one necessity gate (WORKTREE.md §6a); add NO 'Fixes #' line.
Prove it works (a test that fails without the change, passes with it), run the stage-two hub-reviewer gate (§6b),
then open a PR (base <defaultBranch>); do NOT merge. Record: task set -Id <TID> -Status pr-open -Pr <M>.
```

A task worktree carries `@TASK.md` (the brief + owned/read paths, written from the ledger by `new-worktree.ps1 -Task`) exactly as an issue worktree carries `@ISSUE.md`.

**Complex worktrees** (multi-file / architectural / new subsystem / ambiguous or open-ended): use the
**gated workflow** in the next section. Their prompt is **prepended with the `complexPromptPreamble`** from
`hub.config.json` (default `/superpowers:using-superpowers` — requires the superpowers plugin; set to `""` to
omit) and tells the agent to plan-then-gate before building.

```powershell
$prompt = @'
/superpowers:using-superpowers   # or your hub.config.json complexPromptPreamble

You are an autonomous coding agent in a dedicated worktree for <owner/repo>.
Follow the Complex worktree workflow: research -> write SPEC.md + PLAN.md -> present your key
decisions and STOP for my approval -> then implement with subagents (and child worktrees only for
large independent pieces). ...rest of the brief...
'@
```

## Complex worktree workflow (research → spec → plan → gate → execute)

Complex worktrees run three phases; simple ones skip straight to implement → PR.

1. **Discovery** — research the relevant code; write **`SPEC.md`** (problem, requirements,
   constraints, acceptance criteria) and **`PLAN.md`** (approach, files to touch, risks, test
   strategy, and — for big work — a proposed breakdown into pieces).
2. **Gate** — present the key decisions and **STOP for the user to verify or correct** before any
   implementation. `SPEC.md`/`PLAN.md` are **git-excluded** per-worktree planning scratch (not committed —
   a committed root copy collides across worktrees on merge); the review happens live in the window. Wait
   in the window for "go" or changes. (Auto mode only prompts on *dangerous* actions, and most planning/implementation steps are
   auto-allowed, so this gate is a *behavioral* pause — the prompt must explicitly tell the agent to stop
   and wait here; don't rely on a permission prompt to enforce it.)
3. **Execution** (only after approval) — implement. Use **in-process subagents** for parallel work
   (the default). For genuinely large, **independent**, separately-reviewable pieces, spin up
   **child worktrees** (below).

**Decomposition — subagents first, child worktrees as the exception.** Subagents are cheap and
in-process; reach for a child worktree only when a piece is big and independent enough to deserve its
own branch/session/PR, and only after the user approved the breakdown at the gate.

Child worktrees are created **and launched** with **`spawn-child.ps1`** (run from inside the parent;
the parent passes its own folder name as `-Parent`):

```powershell
& <hub root>\spawn-child.ps1 -Parent <my-folder> -Name <piece> -Title "<tab>" `
    -Task "<the piece's brief / which PLAN.md section>" [-Complex] [-NoLaunch]
```

It branches the child off the **parent's** branch (so the parent integrates it), names it
`<parent>--<piece>`, copies env from the base worktree, writes a launcher, and opens the window (the parent
**auto-launches** children). `-Complex` gives the child the gated workflow too; otherwise the child
is a simple autonomous piece.

**Guardrails (prevent runaway recursion / sprawl):**
- **Depth cap** — `spawn-child.ps1` refuses past `-MaxDepth` (default 2; depth = count of `--` in the
  name). Beyond it, use subagents.
- **Gate first** — only decompose into child worktrees *after* the breakdown was approved.
- **Subagents are the default** — most parallelism should never create a worktree.
- Agent-spawned children appear in `git worktree list` (the source of truth); the ledger's `worktree`
  table is best-effort — reconcile from `git worktree list` when in doubt.

**Integration (child → parent → default branch):**
- Each child opens its PR with **base = the parent branch** (`gh pr create --base <parentBranch>`),
  not the default branch. `spawn-child.ps1` pushes the parent branch to origin so that base exists.
- The **parent assembles** — it merges the child PRs into its branch, reconciles, and opens the
  **single PR to the default branch**. Children never PR straight to the default branch.
- **Spawn from a clean parent.** Children branch off the parent's committed *tip*, so the parent must
  commit a baseline first — `spawn-child.ps1` **refuses a dirty parent** (override `-AllowDirtyParent`)
  and pushes the parent branch. Otherwise children build on a stale base.
- **File-disjoint pieces.** `PLAN.md` must assign file ownership per piece so two children don't edit
  the same files (else you get merge conflicts on assembly).

**More guardrails in `spawn-child.ps1`:** a **siblings cap** (`-MaxChildren`, default 6) on top of the
depth cap (prefer subagents past it); and `gc.auto = 0` is set on `.bare` so background gc can't fire
mid-commit across worktrees.

**Tearing down a complex tree:** close the parent **and every child window first** (CWD locks), then
remove the whole subtree — children are discoverable by the `<parent>--*` prefix: `git worktree remove
--force` each → Git Bash `rm -rf <parent>--*` → `git branch -D` the child branches → `git worktree prune`.

### Canonical complex seed prompt (makes the agent a "mini-me" orchestrator)

Use this (fill the placeholders) as the launcher prompt for any complex worktree — it tells the agent
*when* and *how* to decompose, with its own folder as `-Parent`, so it operates like this hub:

```text
/superpowers:using-superpowers   # or your hub.config.json complexPromptPreamble

@WORKTREE.md
@ISSUE.md

You are the lead engineer in a dedicated git worktree for <owner/repo>.
Worktree folder: <FOLDER>      (pass this as -Parent when spawning children)
Branch:          <BRANCH>      (every commit here lands on this branch)
Task: <summary; ISSUE.md is force-included above if this is an issue worktree - drop the @ISSUE.md line if not>

WORKTREE.md (above) is your operating manual — follow it. ISSUE.md (above) is your brief. Where WORKTREE.md
shows <FOLDER>/<BRANCH>/<N>/<M>, use this worktree's values. The steps below are the COMPLEX/gated specifics
on top of WORKTREE.md; the one rule to internalize is **STOP at the gate (step 3) before writing any code**.

Follow the gated COMPLEX workflow:
0. STAGE ONE — product-necessity gate (WORKTREE.md §6a): before researching the build, consult <ROUTED PERSONA, default hub-product-owner> (curate issue + current code + origin + PRODUCT.md) to confirm the work is necessary. If not necessary, HALT/ask me and record the consult — do not design a fix for work that isn't worth doing.
1. RESEARCH the relevant code (use subagents to explore in parallel).
2. Write SPEC.md (problem, requirements, constraints, acceptance, and a Product necessity section: the persona's verdict + the PRODUCT.md priority it serves) and PLAN.md (approach, the files
   each piece OWNS, risks, tests, and a proposed breakdown into independent pieces).
3. GATE: present your key decisions + the breakdown, then STOP and wait for my approval/correction
   before writing any implementation code. Mark the gate on the hub monitor so I see you're waiting:
       & <hub root>\review-coverage.ps1 progress -Worktree <FOLDER> -Status spec-gate
   (set -Status working at the start of step 1, and again after I approve.)
4. After approval, EXECUTE:
   - Use in-process SUBAGENTS for parallel work - this is the default.
   - For a genuinely large, independent, file-disjoint piece, create a CHILD worktree (started
     properly for you - wrapper, tab, seeded prompt):
         & <hub root>\spawn-child.ps1 -Parent <FOLDER> -Name <piece> -Title "<tab>" -Task "<brief>" [-Complex]
     Use -Complex only if the piece needs its own design gate; else leave it autonomous. Commit a
     clean baseline BEFORE spawning (the helper refuses a dirty parent and pushes your branch).
   - Children PR into YOUR branch (<BRANCH>); you merge/reconcile them, then open the SINGLE PR to the default branch.
5. Validate with <verifyCmd> (e.g. pnpm verify) + tests, then run the STAGE-TWO pre-PR output-review gate (WORKTREE.md §6b): prove the fix works and get an independent hub-reviewer review of the assembled diff (it confirms each acceptance criterion); resolve what it raises and re-verify. Then open your PR to the default branch; do NOT merge.
6. FINISH with a COMPLETION REPORT as your LAST output, via the shared box-table tool (same format every
   worktree uses; fill every field honestly - ✅/❌/⚠️):
       & <hub root>\format-report.ps1 -Title 'Issue #<N> "<short title>" - completion' -Rows `
         'Issue|#<N> - <one-line what was asked>',
         'Necessity|<persona> · <necessary|borderline|not-necessary> (<confidence>) - <one-line product rationale>',
         'Approach|<one line: the design you gated + built>',
         'Pieces|<subagents / child worktrees used, if any>',
         'Changes|<N> file(s): <key areas touched>',
         'Tests|<added/updated N> - <✅ pass / ❌ fail>',
         'Verify|<✅/❌> typecheck · <✅/❌> lint  (<verifyCmd>)',
         'Behavioral proof|<✅ test fails without fix / passes with · ⚠️ mocked (no live infra) · ❌ unproven>',
         'Code review|<hub-reviewer: ship / fix-first · <N> defect(s) resolved · acceptance <K/K>>',
         'Migration(s)|none  (OR: <file.sql> - review-only, NOT applied to prod)',
         'PR|#<M> <url>  (base <defaultBranch>, NOT merged)',
         'Status|✅ pushed · ✅ PR opened · ⏳ awaiting your review/merge',
         'Recommended follow-ups|<N found — see table below  /  none>'
   Then list any OUT-OF-SCOPE problems/improvements you found but did NOT fix as RECOMMENDED FOLLOW-UP ISSUES,
   as a SECOND box table, AND append them to your PR body under "## Recommended follow-up issues (out of scope)"
   so the user can choose to file them:
       & <hub root>\format-report.ps1 -Header1 'Recommended issue' -Header2 'Why out of scope · area · severity' -Rows `
         '<proposed title>|<what + where, why it matters, why out of scope for #<N>>', '<...>'
   Real follow-ups only — be specific. If none, say "Recommended follow-ups: none."
7. RECORD TO THE HUB LEDGER (system of record for monitoring + triage):
       & <hub root>\review-coverage.ps1 progress -Worktree <FOLDER> -Status pr-open -Pr <M>
       & <hub root>\review-coverage.ps1 recommend -Worktree <FOLDER> -Issue <N> -Title '<title>' -Area '<area>' -Severity '<Low|Medium|High>' -Detail '<what + where + why>'   (one per follow-up)
Prefer subagents over child worktrees; respect the depth (2) and siblings (6) caps.
NEVER apply a database migration to production, and NEVER run a headless `claude --print` session.
```

### Optional: hand off to a fresh executor session (reset context, cut tokens)

A complex *planning* session accumulates heavy context (research + the gate discussion). After the
gate, the planner can **hand off to a fresh execution session** so implementation starts with an empty
context window (just the on-disk plan) — resetting context and reducing token usage. Note that
**subagents already keep the executor lean** (they run in their own fresh contexts and return only
summaries); the handoff additionally drops the *planner's* accumulated context.

```powershell
& <hub root>\handoff.ps1 -Worktree <my-folder>     # after the gate, once SPEC.md/PLAN.md are written (git-excluded; no commit needed)
```

`handoff.ps1` requires `SPEC.md` + `PLAN.md` to exist and the worktree's **tracked files** to be
**clean/committed** (`SPEC.md`/`PLAN.md` are git-excluded and read from disk, so fold the gate corrections
into the files first); it launches a fresh executor in the same worktree/branch (seeded "read
SPEC.md/PLAN.md → implement via subagents → PR"),
then **closes the planner window only after confirming the executor is up** (a detached watcher;
fail-safe — if the executor never starts, the planner is left open). `-NoClose` hands off but keeps the
planner open; `-DryRun` generates the launchers without launching. This is the clean **Phase 1 (plan) →
Phase 2 (execute)** process boundary.

## Listing & removing

```powershell
git worktree list                       # show all active worktrees (run anywhere in the repo)

# PREFERRED for a FINISHED worktree — full Windows-safe teardown (kill terminal + remove + rm -rf + branch + prune):
.\retire-worktree.ps1 -Name issue-<N>-<slug> -VerifyMerged -DeleteBranch
.\retire-worktree.ps1 -Name recon-* -DeleteBranch          # batch; -Name accepts wildcards
.\retire-worktree.ps1 -Name issue-<N>-<slug> -DryRun       # preview what it would kill/remove (changes nothing)

# Partial teardown (worktree + branch ONLY — leaves the terminal window open AND the node_modules folder on disk):
.\remove-worktree.ps1 -Name agent-<task> -DeleteBranch

# raw equivalent:
git worktree remove agent-<task>
git worktree prune                      # clean up stale metadata if a folder was deleted manually
```

**Retiring a finished worktree + its terminal.** Use `retire-worktree.ps1` — it does the full teardown:
- It **kills the worktree's terminal session** (the launcher pwsh window + its `claude.exe` child, matched by
  the folder name in the process command line, always excluding the orchestrator's own PID + parent). Windowed
  sessions are interactive and do NOT auto-close when their work is done, so a finished worktree leaves a
  lingering window that holds a CWD lock and blocks deletion — killing it releases the lock.
- Then `worktree remove --force` → Git Bash `rm -rf` (git's own remove unregisters but leaves the
  `node_modules` folder on disk — see Lessons) → optional branch delete → `prune`.
- **Safety:** refuses a worktree with **uncommitted changes** unless `-Force` (a dirty tree usually means the
  session is still working); never touches the default branch; `-DryRun` previews and changes nothing; `-VerifyMerged`
  requires a **merged PR** first. Prefer `-VerifyMerged`: **squash-merged** PRs show as "ahead" in git
  ancestry, so the PR's GitHub merge status (`gh pr list --head <branch> --state merged`) is the authoritative
  "is it actually merged" check — NOT `git merge-base --is-ancestor`.

Only retire a worktree after its work is committed and pushed (open/merge the PR first); the clean-tree and
`-VerifyMerged` guards enforce this.

**Cleaning up processes left by CLOSED worktrees.** `retire-worktree.ps1` kills a worktree's session as part
of teardown, but it matches processes only by the folder name in the command line — so it can MISS `node`
build/test children (`tsc`/`eslint`/build runners) that don't carry the path, and it never runs at all for a
window you closed by hand. Use **`cleanup-worktree-processes.ps1`** for a guaranteed-complete sweep:

```powershell
.\cleanup-worktree-processes.ps1            # DRY RUN (default): show orphans + stale signal files, change nothing
.\cleanup-worktree-processes.ps1 -Execute   # kill every process bound to a CLOSED worktree (whole tree) + clear stale files
.\cleanup-worktree-processes.ps1 -IncludeStrayNode -Execute   # ALSO reap leaked never-exiting test/dev node (see below)
```

**Never-exiting test/dev node — purely a CLEANUP concern.** Test/dev runners (`vitest`/`jest` watch,
dev servers, nodemon, …) don't self-exit; when an agent leaves one running and its window is closed it
orphans. This is handled ONLY here, by `-IncludeStrayNode` — it reaps a `node` running a known
non-self-exiting runner whose **parent process is dead** and which binds to no open worktree. It does NOT
touch short-lived build workers (`tsc`/`eslint`/verify/typecheck — they finish on their own) or any
live session's dev server (bound while its window is open).

It stays **opt-in (not default)** for one reason: a *stray* node has no worktree fingerprint left, and
this machine may run other Node projects, so a blanket default-kill of "orphaned watcher node" could hit an
unrelated project's dev server. Passing `-IncludeStrayNode` is you asserting "reap the strays" — consistent
with the tool's rule of never killing what it can't prove is ours.

It treats `git worktree list` as the source of truth for what's OPEN, binds each `pwsh`/`claude`/`node` to a
worktree (by launcher path, `Worktree:`/`Set-Location` token, `…\<hub>\<wt>\…` path, OR inheritance from any
ancestor that named one), and kills only those bound to a worktree that is **not open** — killing the whole
descendant tree. It **always protects** the orchestrator (this session + its full ancestor/descendant chain)
and every OPEN worktree's tree, and it **never kills what it can't prove** is a closed-worktree process
(your other interactive `claude` sessions, MCP servers, unrelated `node`) — those are listed under "left
running" for manual review. It also removes stale `~/.claude/hooks/tab-color-signal-<pid>` files for dead PIDs.

---

## Merging a finished PR (merge → migrate)

> **When asked to merge a finished PR, ALSO apply its database migration(s) at that time** (if your
> hub configures a database — see `hub.config.json` → `database.enabled`). Merging does **not**
> auto-apply migrations — the SQL lands in the migrations directory but the schema change never runs on
> the DB. The merge request itself is the authorization to apply (solver agents are told to *never* apply
> migrations because they run pre-merge; application is this merge/migrate step only).

Steps when merging a finished PR:

1. **Merge** the PR (`gh pr merge <N> --squash --delete-branch`, or as the user directs).
   - **Grouped wave (one PR closing several issues):** the PR body carries one `Fixes #<n>` line per member,
     so the single squash-merge auto-closes **every** member. In the merge report, render the issue row as
     `Issues #12,#15,#19 (all auto-closed via Fixes)`. `progress -Status merged|retired` keys off the
     worktree name, so it covers the whole wave; the next `issue sync` flips the closed members to `closed`.
   - **Batch rollup.** If the merged worktree belongs to a **batch** (`worktree.batch` set; `batch show -Id N`),
     merge/report each member PR as usual; when the LAST set of the batch merges, flip it
     (`.\review-coverage.ps1 batch set -Id N -Status merged`, then `retired` after teardown) and render a batch
     box-table with `format-report.ps1` fed by `batch show -Id N` (one row per set: worktree · issues · PR ·
     state, plus migrations applied across the batch and any dropped/deferred members).
2. **Print the MERGE REPORT** — the final step, in the **same box-table format** the worktree used at
   completion, so each issue reads end-to-end. **Every issue's merge ends with this report.** The PR carries a
   `## Pre-PR review` section (the worktree's independent `hub-reviewer` verdict + behavioral proof) — read it
   and factor it into your merge decision alongside CI; it feeds the `Pre-PR gate` row. Render it with
   the shared tool, pulling real values (don't hand-wave a field) from
   `gh pr view <N> --json state,mergeStateStatus,mergeCommit,headRefName,closingIssuesReferences,statusCheckRollup`:
       & .\format-report.ps1 -Title 'Issue #<N> "<title>" - merge & migrate' -Rows `
         'PR|#<M> <title>',
         'Pre-PR gate|<✅ hub-reviewer: ship · behavioral proof ✅ (from the PR ## Pre-PR review) / ⚠️ pre-dates the gate>',
         'CI/build gate|<✅ pass / ❌ fail> ("<deployment/check status>") - checked before merging',
         'Mergeable state|<✅ MERGEABLE / CLEAN  or the real gh mergeStateStatus>',
         'Merge|✅ Squash-merged as <shortSHA>, confirmed on origin/<defaultBranch>',
         'Remote branch|<✅ deleted / kept>',
         'Issue #<N>|<✅ auto-closed (COMPLETED) via "Fixes #<N>"  /  closed manually>',
         'Migrations|<✅ none in this PR - nothing to apply  /  ✅ applied <file(s)> (verified)>',
         'Worktree|<✅ retired (window + folder + branch removed, pruned) / left active>'
   Use ✅ pass · ❌ fail · ⚠️ caveat, honestly (a red CI check or a non-CLEAN mergeable state shows as
   ❌/⚠️ with the reason, never glossed). If you merge several PRs at once, print one report per PR.
3. **Update the monitor + offer the recommended follow-ups.** Mark the worktree done in the ledger —
   `.\review-coverage.ps1 progress -Worktree <folder> -Status merged` (then `-Status retired` once you retire it).
   List the worktree's recommendations from the ledger (the system of record): `.\review-coverage.ps1
   recommendations` — fall back to the PR's "## Recommended follow-up issues (out of scope)" section only for
   sessions that pre-date the ledger. **Present them and ask which to file — NEVER auto-create.** File each
   approved one with `.\review-coverage.ps1 file-rec -Id <n>` (creates the GH issue, labels `needs-triage`, marks
   it filed); `dismiss-rec -Id <n>` the rest. Report the outcome as a small box table (proposed title | ✅ filed
   as #<new> / ⏭️ dismissed). This is how discovered-but-unfixed work becomes tracked backlog, not lost.
4. **Sweep the standing follow-up backlog so it can't rot (verify-before-stale).** Don't stop at the just-merged
   worktree's own recommendations — at each close, also glance at the WHOLE pending backlog and keep it fresh:
   `.\review-coverage.ps1 findings -Unverified` (recon findings not yet verified) + `.\review-coverage.ps1
   recommendations` (proposed solver follow-ups, `-N` high enough to see them all — the default is 8) +
   `.\review-coverage.ps1 hub-findings` (open problems with the hub's own prompts/config/scripts/env). Also
   glance at the merged worktree's **consults** (`.\review-coverage.ps1 monitor` shows recent ones) —
   especially `overridden` decisions — as part of triage.
   For each open hub finding, fix the real artifact — edit `WORKTREE.md`/`CLAUDE.md`/`hub.config.json`/the
   helper script, or write a memory file — then `hub-resolve -Id <n> -Target <prompt|config|script|memory>
   -Note '<what changed>'` (or `-Dismiss`).
   **Verify anything that has gone unreviewed against the CURRENT code now** — `verify -Id <n> -Verdict
   <still-valid|already-fixed|partially-fixed|out-of-scope> -Severity .. -Note ..` for a finding, or `verify-rec
   -Id <n> -Verdict .. [-FixedBy .. -Note ..]` for a recommendation (same verify fields; already-fixed/out-of-scope
   auto-dismiss). Follow-ups go stale FAST: every merge silently fixes or moots some of them, so a batch left even a few
   days untriaged is routinely ~10% already-fixed/out-of-scope noise. For a big backlog, verification is a cheap
   **read-only fan-out** (one in-session `Agent` subagent per surface/topic, NOT headless `claude`; each reads
   current code/DB and writes only verdicts to the ledger). Then promote the still-valid ones you want worked and
   dismiss the rest (as in step 3). **Never let findings/recs accumulate unreviewed across many merges** —
   reviewing a little at each close is what stops the pile-up.
   **Improvement loop:** outside the per-merge sweep, periodically review the consult log (which experts on what, the override rate,
   decisions that later correlated with findings/bugs) and use it to sharpen the `.claude\agents\hub-*.md`
   expert prompts. The data is structured so this is a query, not an archaeology dig.
   This includes the `hub-product-*` reviewer personas: filter to `area='product-necessity'` consults and treat `followed='overridden'` necessity calls (you proceeded despite a not-necessary verdict, or dropped one a persona thought necessary) as the signal to sharpen the personas or `PRODUCT.md`.
   It also includes `hub-reviewer`: filter to `area='code-review'` consults and treat a `ship` verdict on a PR that later needed fixes at review/merge (a reviewer miss), or an `overridden` call, as the signal to sharpen the `hub-reviewer` prompt.

### Project phases: task merge → phase rollup → advance

A **project** fires **one phase at a time**; each phase is a wave of task worktrees (one PR each). Two hard gates bracket it:

- **Plan gate:** no phase fires until `project.status='approved'` (enforced in `fire-phase.ps1` and `new-worktree.ps1 -Task`). You clear it after reviewing the planner's staged plan (`review-coverage.ps1 project show -Slug <slug>` / `project plan -Slug <slug>`) with `review-coverage.ps1 project approve -Slug <slug>`.
- **Phase gate:** `fire-phase.ps1` refuses phase N+1 until phase N is `merged` (all priors done/merged/skipped). `-Force` overrides (emergencies only).

**Merge a task PR** — the normal **merge → migrate** steps above, plus stamp the ledger:
```powershell
gh pr merge <M> --squash --delete-branch
& .\review-coverage.ps1 task set -Id <TID> -Status merged
& .\review-coverage.ps1 progress -Worktree task-<TID>-<slug> -Status merged
```
Render the per-task merge box-table exactly as for an issue — the task is the unit, so the top row reads `Task #<TID> (project <slug>, phase <k>)` instead of `Issue #<N>`.

**Phase rollup — when the LAST task of a phase merges:**
```powershell
& .\review-coverage.ps1 phase set -Id <phaseId> -Status merged
```
Render a **phase box-table** (`format-report.ps1` fed by `project show -Slug <slug>`, filtered to that phase): one row per task (name · worktree · PR · state), the migrations applied in the phase, and any dropped tasks. Then run the **human phase gate** and fire the next phase:
```powershell
& .\review-coverage.ps1 phase advance -Slug <slug>   # marks this phase done, gates the next (refuses unless merged; -Force overrides)
& .\fire-phase.ps1 -Project <slug>                    # preview the newly-gated phase; add -Fire -Yes to launch it
```

**Project rollup — when the last phase advances with no successor**, `phase advance` flips the project to `done`. Render the closing **project box-table** (one row per phase: position · name · task merged/total · state), then retire the planner worktree: `.\retire-worktree.ps1 -Name planner-<slug> -DeleteBranch` (the planner branch has no PR — it wrote to the ledger, not code). A per-project `monitor` summary section lands in Milestone 5.

### If `database.enabled` (e.g. Supabase): database migration steps

When `hub.config.json` → `database.enabled` is `true`, include these steps between merge and the merge report:

1. **Find the new migration(s)** the PR added under the migrations directory (e.g. `supabase/migrations/`
   — the `<timestamp>_*.sql` files not yet applied on the remote database; compare against the provider's
   migration list, e.g. via the Supabase MCP `list_migrations`).
2. **Read the SQL first.** If it is **destructive** (DROP TABLE/COLUMN, data deletion, irreversible) or
   touches anything **outside your project's own schema** (the database may be shared across apps), surface
   it and confirm before applying — judgment still applies.
3. **Apply** each new migration to the production database via your provider's tool. For Supabase, use
   the Supabase MCP **`apply_migration`** (name = the migration filename, query = its SQL). `supabase db push`
   is the CLI equivalent if the CLI is set up; the MCP path needs no CLI.
4. **Verify** it took (e.g. `list_migrations` / `list_tables` / a read-only catalog `execute_sql`).
5. Include the migration result in the merge report's `Migrations` field.

**Reminders:** if your database instance is **shared** across multiple apps, apply only migrations that
belong to your project's own schema. If no migration files changed in the PR, there is nothing to apply —
just merge. The `<verifyCmd>` (e.g. `pnpm verify`)'s migration-check step is a **collision check, not an apply**.

---

## Critical rules for agent worktrees

1. **Dependencies are per-folder.** Each worktree is a separate physical directory, so
   `node_modules` is NOT shared. The first command in any new worktree is `<installCmd>`
   (e.g. `pnpm install`). The `-Install` flag on `new-worktree.ps1` does this for you.
2. **`.env` is per-folder and git-ignored.** Real secrets live only on disk, never in
   git (`.env` and `.env.*` are gitignored; only `*.example` files are tracked). Seed a
   new worktree by copying env files from the base worktree (configured in `hub.config.json` → `envFiles`).
   **The base worktree (`<baseWorktree>`) is the canonical source of secrets for this hub** — create
   the env files once there from the example files and the helper script will propagate them.
3. **One branch per worktree.** A branch can only be checked out in one worktree at a
   time — that isolation is the whole point. Don't try to check out the default branch in two places.
4. **Don't edit code from the hub root.** Work inside a worktree.
5. **Pushing & PRs happen from inside the worktree** (auth is already configured):
   `git push -u origin <branch>` then `gh pr create`.
6. **Worktrees carry their rules + brief as `@`-mentioned files.** Every worktree gets a git-excluded
   **`WORKTREE.md`** (standing rules, copied from the hub root) and — for issue worktrees — **`ISSUE.md`**
   (full issue text, comments, screenshots in `issue-assets\`). Seed prompts **`@`-mention** both
   (`@WORKTREE.md @ISSUE.md`) to force them into context. All are git-excluded; don't commit them.
7. **🚫 NEVER run headless Claude (`claude --print` / `claude -p`) — it costs real money.**
   Non-interactive Claude is billed as **API usage OUTSIDE the user's Claude subscription**, so
   every `claude --print` invocation — single, looped, or as a background task — is an
   out-of-pocket charge. Interactive sessions opened through the **windowed wrapper**
   (`claude-launch.ps1`, launched with `Start-Process pwsh`) are covered by the subscription.
   **Rule:** launch ALL sessions — solver, recon, review, children, handoffs — only via the
   windowed wrapper. Do NOT use `claude --print` for "windowless"/headless recon,
   notification-driven loops, or any other orchestration. Accept window pile-up as the price of
   staying on-subscription. There is **no supported headless path** — `new-recon.ps1` had its
   `-Headless` flag removed for this reason; do not reintroduce one.
8. **Every session runs under PowerShell 7 (`pwsh`).** The hub's `.ps1` scripts use PS7 features, and the
   readiness check (`hub-doctor.ps1` / `hub-checks.ps1`) **blocks** if PS7 is absent. Claude Code auto-selects
   `pwsh` when it is on PATH (which the hub requires), so launcher windows (`Start-Process pwsh`) and every
   agent session resolve to PS7 — never Windows PowerShell 5.1 (`powershell.exe`), never bash. The committed
   `.claude\settings.json` makes PowerShell the session shell/tool (`CLAUDE_CODE_USE_POWERSHELL_TOOL=1` +
   `defaultShell: powershell`), so this holds without relying on any per-user setting; worktrees carry the same
   standard via `WORKTREE.md`. You **cannot** pin the PS *version* through settings — that's PATH + auto-detect —
   so keeping PS7 first on PATH is what guarantees pwsh over 5.1.

## Useful project scripts (run inside a worktree)

Commands come from `hub.config.json`. Examples using the pnpm defaults:

```text
pnpm dev          # dev server  (your installCmd / dev runner)
pnpm build        # production build
pnpm test         # test runner  (your testCmd)
pnpm typecheck    # tsc --noEmit (or equivalent)
pnpm lint         # linter
pnpm verify       # typecheck + lint  (your verifyCmd — good pre-PR gate)
```

Replace `pnpm` with your configured `packageManager` / `installCmd` / `verifyCmd` / `testCmd`.

## Naming conventions

- Worktree folder: `agent-<task>` for new work, `wt-<branch>` when parking an existing branch.
- Issue worktree: `issue-<N>-<slug>` with branch `fix/issue-<N>-<slug>` — created automatically
  by `new-worktree.ps1 -Issue <N>` (slug derived from the issue title).
- Grouped-wave worktree: `cluster-<lowest>-<slug>` with branch `fix/cluster-<lowest>-<slug>` — created by `new-worktree.ps1 -Issues <N,M,...>` (slug from the lowest member's title).
- New branch for a worktree: `feature/<task>` or `fix/<task>` (default `feature/<Name minus the agent- prefix>`).
- Keep folder name and branch related so `git worktree list` is self-explanatory.
- Session tab name (`claude --name`): `#<N> <1-2 words>` (e.g. `#42 Auth`) so Windows
  Terminal tabs are scannable at a glance. The generated `.launchers\*.ps1` set this.

---

## Live state → `@HUB-STATE.md` + the ledger

The **live, volatile hub state lives OUTSIDE this file** so `CLAUDE.md` stays a stable, PR-reviewed
rulebook (volatile edits here mean noisy diffs + merge collisions when parallel worktrees merge back):

- **Per-worktree registry / monitoring → the SQLite ledger** (`.review\coverage.db`). The `worktree`
  table is one row per worktree, status updated as it progresses; `.\review-coverage.ps1 monitor` is the
  live view. That is the source of truth for "who's working / waiting / done" — do **not** keep a parallel
  markdown registry table here.
- **Current-state one-liner + small process notes → `HUB-STATE.md`** at the hub root (the volatile bits the
  ledger doesn't capture: default-branch tip / what's staged or on hold / standing-backlog summary, plus a
  running scratch for small orchestrator notes). **`@`-mention it (`@HUB-STATE.md`)** at the start of an
  orchestrator session so it loads into context.

**Updating state — edit `HUB-STATE.md` (or record to the ledger), NEVER this file, when:** a worktree is
added/removed (ledger `register` / `progress` / `retired`), the default-branch tip moves, work advances, or
you need a small process note. Durable rules, patterns, and lessons still belong here in `CLAUDE.md` /
`WORKTREE.md`; only the volatile state + notes go in `HUB-STATE.md`.

---

## Notes for the managing session

- The hub root is intentionally a bare repo: never `git init` here or convert it.
- If `git worktree list` shows a worktree whose folder was deleted by hand, run
  `git worktree prune`.
- When you (the orchestrator) create or remove a worktree, record it in the **ledger** (`register` /
  `progress` / `retired`; `.\review-coverage.ps1 monitor` is the live registry) — not a table in this file.
  Put current-state + process notes in **`HUB-STATE.md`** (`@`-mentioned); never churn this file for
  volatile state.
- Helper scripts are `.ps1`; run them from the hub root.
- Hub configuration lives in `hub.config.json` (git-ignored). Edit it to change repo, commands, or
  database settings. Use `hub.config.example.json` as the template.

## Lessons learned & gotchas

Hard-won specifics from setting up and exercising this hub. Read these before touching the plumbing
or the helper scripts — each one cost a debugging cycle.

- **🚫 NEVER run headless Claude (`claude --print` / `claude -p`) — it bills outside the
  subscription (real money).** We tried a "headless recon" pattern: running `claude --print` as
  background tasks so recon ran windowless and notification-driven (no terminal pile-up). It
  works technically, but non-interactive Claude is metered as **API usage, separate from the
  Claude subscription** — i.e. an out-of-pocket charge per run. Only the windowed wrapper
  (`claude-launch.ps1` via `Start-Process pwsh`) is subscription-covered. Launch EVERY session
  (solver / recon / review / child / handoff) through the windowed wrapper; never `claude
  --print`. The `-Headless` flag was removed from `new-recon.ps1` — do not reintroduce a
  headless path. See Critical rule #7. (Cost > tidiness: tolerate window pile-up instead.)
- **The `.git` pointer must be BOM-free UTF-8 with LF endings.** PowerShell's
  `echo "gitdir: ./.bare" > .git` and `Set-Content` (without `-Encoding utf8`) write a
  UTF-16/BOM file that git silently fails to parse — the whole hub then looks like "not a
  git repository." Recreate it only with a writer that emits raw UTF-8/LF: a single line
  `gitdir: ./.bare`. `init-hub.ps1` handles this correctly with `[System.IO.File]::WriteAllText`.
- **A bare clone sets up NO upstream tracking.** The base worktree and every fresh worktree start with
  no `@{upstream}`, so `git pull` says "no tracking information" and `git status` shows no
  ahead/behind. Fixed for the base via `git branch --set-upstream-to=origin/<defaultBranch> <defaultBranch>`;
  `new-worktree.ps1` now does this for every worktree it creates. If you ever add one by
  hand, run `git branch --set-upstream-to=origin/<branch>` inside it.
- **A bare clone creates LOCAL heads for every remote branch**, so `git branch` lists
  branches nobody created here — that's expected, not corruption. Those heads are frozen at
  clone time and can go stale; `new-worktree.ps1 -Existing` fast-forwards the local ref from
  origin (`git fetch origin <br>:<br>`) before checkout so you never start from a stale commit.
- **Removing a worktree that holds a feature branch usually needs `-Force`.**
  `remove-worktree.ps1 -DeleteBranch` uses safe `git branch -d`, which refuses to delete a
  branch with commits not in the default branch (most feature branches) to protect unpushed work.
  After the branch is merged/pushed, use `-DeleteBranch -Force`.
- **Editing the `.ps1` helpers (PowerShell quirks):** native git exit codes do NOT trip
  `$ErrorActionPreference = 'Stop'` — check `$LASTEXITCODE` (the scripts wrap git in an
  `Invoke-Git` helper for exactly this). You cannot sequence statements with `;` inside
  an `if (...)` condition — it's a parse error; compute the boolean on a preceding line.
  And a comma-separated value to a native flag must be ONE quoted token
  (`gh ... --json 'body,comments'`, never `--json body, comments` — the space makes
  PowerShell pass two args and the command fails).
- **Private-repo issue screenshots need an authenticated fetch.** `gh issue view` returns the
  issue text and image *URLs*, but not the bytes — and those `github.com/user-attachments/assets/…`
  URLs return **404 to any unauthenticated request**, so an agent's plain web fetch can't see
  them. Verified: fetching the same URL with `gh auth token` (Bearer) 302-redirects to the
  signed CDN URL and returns the image. Use **`fetch-issue-images.ps1 -Issue <N>`** to download
  an issue's images (saved under `.issue-images\`, outside any worktree) and have the agent
  `Read` the local files. **`new-worktree.ps1 -Issue <N>` now does all of this automatically**
  at creation — it writes `ISSUE.md` + `issue-assets\` into the worktree — so
  `fetch-issue-images.ps1` is mainly for ad-hoc use or non-issue worktrees.
- **Removing a worktree on Windows is finicky — finish the folder delete with Git Bash `rm -rf`.**
  Two failure modes: (a) if the session **window is still open**, the live process holds the
  worktree as its current directory, so deletion fails — close the window first. (b) Even with the
  window closed, `git worktree remove --force` typically **unregisters** the worktree (it vanishes
  from `git worktree list`) but returns non-zero and **leaves the whole folder on disk** (a
  `node_modules` quirk). Reliable sequence: `git worktree remove --force <name>` (ignore its exit
  code) → Git Bash **`rm -rf <folder>`** (works where git's own delete didn't) → `git branch -D
  <branch>` → `git worktree prune`. Also: the PowerShell sandbox safety-guard false-positives on
  `Remove-Item` when the same command contains regex like `[^\]]` (it misreads `\]` as a path and
  blocks the whole command) — use Git Bash `rm -rf` for bulk folder deletes to avoid that.
  "Issue merged" does NOT mean the window is closed.
- **Force-killed worktree tabs only auto-close if Windows Terminal `closeOnExit` is `"always"`.**
  `retire-worktree.ps1` and `cleanup-worktree-processes.ps1` end a session with `Stop-Process -Force`, so the
  tab's shell exits with code `0xFFFFFFFF` (4294967295) — an *abnormal* exit. Windows Terminal's default
  `closeOnExit: "automatic"` closes a tab only on a **graceful** exit (code 0), so a force-killed tab lingers
  showing `[process exited with code 4294967295 (0xffffffff)]` instead of closing — and dead tabs pile up after
  each retire/cleanup. Fix: one line in WT `settings.json` → `profiles.defaults`: `"closeOnExit": "always"`.
  Safe globally — shells you close yourself with `exit` or the X button still exit 0 and close under either mode.
- **Launching worktree windows: keep everything *spaced* INSIDE the launcher.** The windowed wrapper is started
  as `Start-Process pwsh -ArgumentList '-NoExit','-NoProfile','-File',$launcher` — the ONLY things on the outer
  command line are fixed flags + the launcher path (no spaces); the window **title**, `--name`, and the
  **prompt** all live inside the generated `.launchers\*.ps1`. Never launch via `wt.exe new-tab --title
  '<spaced title>' pwsh …`, and never pass a spaced value as a single `Start-Process -ArgumentList` element:
  `Start-Process` does **not** quote array elements, so a spaced `--title '#42 Auth'` splits and the 2nd word
  (`Auth`) lands in the command-to-run slot → wt tries to run an exe named `Auth` → error `0x80070002` ("the
  system cannot find the file specified"). Put the title/name/prompt inside the launcher, not on the outer line.
- **A tool installed mid-session doesn't become usable mid-session.** `winget install`, `npm install -g pnpm`
  + `pnpm setup`, etc. all persist to the **user's registry PATH**, but this orchestrator's already-running
  process tree (and every child process/tool-call subprocess it spawns — `Bash`, `PowerShell`, background
  jobs) keeps the **stale PATH snapshot it started with**. The new tool silently "isn't found" even though
  install succeeded and a *brand-new* terminal window would see it fine. Confirmed for both `sqlite3`
  (winget) and `pnpm` (`pnpm setup`, which persists `PNPM_HOME` + a `%PNPM_HOME%\bin` PATH entry). Until the
  orchestrator session itself is restarted, **every single command** that needs the new tool — including
  ones that only *spawn a child* that needs it (e.g. `new-worktree.ps1 -Install` shelling out to `pnpm`) —
  must prefix the fix in-line, because tool-call shell state does **not** persist between calls either:
  `$env:Path = "<toolDir>;$env:Path"` (PowerShell) / `export PATH="<toolDir>:$PATH"` (bash). This bit a real
  provisioning run hard: 13 parallel background `new-worktree.ps1 -Install` jobs all reported exit code 0
  ("completed") but had silently done **nothing**, because the missing-PATH error threw immediately and the
  misleading clean exit code masked it — caught only by checking `git worktree list` against ground truth
  instead of trusting the notifications. **Don't trust a clean exit code alone after installing a new CLI
  mid-session — verify the actual output/side-effect happened.**
- **Windows Dev Drive + a shared `pnpm` store fixes parallel-worktree install contention — now a wired-in
  `setup-hub.ps1` option, not just a manual pattern.** `setup-hub.ps1`'s config phase offers to set this up
  (detects an existing Dev Drive, or walks you through creating one, then runs `pnpm config set store-dir
  --global` and records `hub.config.json` → `devDrive: {enabled, driveLetter, pnpmStoreSubdir}`);
  `hub-doctor.ps1` reports its status as a non-blocking **Optional** check ("pnpm store on Dev Drive").
  Running many
  `npm install`s concurrently (one per freshly-provisioned worktree, e.g. firing a batch/cluster wave) causes
  severe CPU/I/O contention on Windows — each install looks "stuck" but is just very slow (confirm via
  `Get-Process node` CPU-seconds climbing over repeated checks, not a hang). Two changes fix this together:
  (1) switch the hub to **pnpm** (`hub.config.json` → `packageManager`/`installCmd`/`verifyCmd`/`testCmd`,
  already defaulted to pnpm in `hub.config.example.json`) so installs hardlink from one **content-addressable
  store** instead of each worktree writing a full independent `node_modules` copy; (2) put that store on a
  **Windows Dev Drive** — a `.vhdx` file formatted ReFS and mounted as its own drive letter, which gets
  automatic Defender exclusions and faster small-file I/O, and is quick to create/delete since it's just a
  file. Creating one needs **admin elevation the orchestrator session cannot perform** — hand it to the user:
  Settings → System → Storage → Advanced storage settings → Disks & volumes → Create dev drive. **Gotcha:**
  the wizard can silently stall partway, leaving the VHDX attached (visible as a new disk in `Get-Disk`, GPT,
  right size) but with only the auto-created Reserved/MSR partition and **no formatted volume or drive
  letter** — `Get-Volume -DriveLetter <X>` comes back empty even though the disk exists. Verify with
  `Get-Disk` / `Get-Partition -DiskNumber N` / `Get-Volume` before assuming it's ready; if the wizard stalled,
  have the user reopen Settings and finish formatting the listed virtual disk. Once mounted, point pnpm at it
  once, hub-wide: `pnpm config set store-dir <Drive>:\pnpm-store --global`. **Migration gotcha:** pnpm's
  strict, isolated `node_modules` linking (unlike npm's flat hoisting) can surface **phantom dependencies** —
  a package imported directly in source but only ever installed transitively (e.g. via another package's own
  dependency) builds fine under npm and fails `Module not found` under pnpm. Verify a full `install` +
  production `build` + test suite in the **base worktree first**, fix any phantom-dependency declarations
  there, and only then roll the same `package.json` fix out (uncommitted is fine, mirror it into each
  worktree's working tree) to already-provisioned worktrees so their installs don't each rediscover the same
  break.
