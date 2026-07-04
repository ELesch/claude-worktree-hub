# Project Tier — Docs (Milestone 6) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking. NOTE: this is a **docs** milestone — the "tests" are lightweight **doc-consistency** guards (a new `docs.Tests.ps1`), and the real quality bar is **accuracy against the actual scripts** + an independent doc-review pass (Task 6). Because all edits land in two shared files (`CLAUDE.md`, `WORKTREE.md`), execute the doc tasks **sequentially** (never parallel implementers — they collide) and prefer **inline authorship** so the prose stays coherent across sections.

**Goal:** Land spec §8 (Docs) — a conceptual **"Project lane"** section in `CLAUDE.md`, the missing **directory-tree / cheatsheet** entries for the project-lane helpers, and **planner + task-solver standing rules** in `WORKTREE.md` — so the `project → phase → task` tier is documented end-to-end and the M3 seed prompts (`@WORKTREE.md`) have real planner/task content to lean on. This is the **last** milestone of the project tier.

**Architecture:** Pure documentation over already-shipped machinery (M1–M5). No script behavior changes. Two prose files get edited (`CLAUDE.md`, `WORKTREE.md`); one new Pester file (`docs.Tests.ps1`) adds **doc-consistency guards** that fail if a root helper is undocumented or a project-lane doc section goes missing (both real risks, since `update-hub.ps1` overlays these files). The guards use only **stable anchors** (script filenames, section headings, load-bearing phrases) — never brittle full-prose matches.

**Tech Stack:** Markdown (`CLAUDE.md`, `WORKTREE.md`), PowerShell 7 + Pester 5.7.1 (run from the saved module at `C:\mydev\pester-modules`; `Install-Module` does not work on this machine).

**Spec:** `docs/superpowers/specs/2026-07-03-projects-phases-tasks-design.md` §8 (Docs) + units 11–13. This plan implements **Milestone 6 of the spec's 6-stage build order** — the final milestone.

---

## Scope & roadmap

M6 is the **last** milestone; after it the project tier is complete. What M6 delivers, and what already exists:

- **Already landed (M3):** the canonical **planner + task-solver seed-prompt skeletons** (`CLAUDE.md` → *"Project-lane seed prompts (planner & task-solver)"*, ~L468) and the **merge → rollup → advance runbook** (`CLAUDE.md` → *"Project phases: task merge → phase rollup → advance"*, ~L813). Spec units 11–13's `CLAUDE.md` *runbook* content is therefore done. **Do not duplicate these** — the M6 overview **cross-links** them.
- **M6 adds (the genuine gaps):**
  1. **`CLAUDE.md` — a conceptual `### Project lane` section** (parallel to `### Issue lane` and `### Batches`) — the orientation that ties the tier together (Task 3).
  2. **`CLAUDE.md` — directory-tree entries**: `new-project.ps1`, `fire-phase.ps1`, **and `product.ps1`** (all three currently undocumented), plus the `planner-<slug>\` / `task-<TID>-*\` worktree folder types (Task 1).
  3. **`CLAUDE.md` — a project-lane cheatsheet block** in the ledger command fence (Task 2).
  4. **`WORKTREE.md` — planner standing rules** + an intro pointer (Task 4) and **task-solver standing rules** (Task 5) — today `WORKTREE.md` is entirely issue-solver-oriented, so the M3 seed prompts' `@WORKTREE.md` / "§6a" references have nothing project-specific to resolve against.

**Deliberate scope note (product.ps1):** the directory-tree **completeness** guard (Task 1) enumerates *every* root helper, so it also surfaces `product.ps1` (an older, undocumented helper). Documenting it is a one-line tree entry and squarely within spec §8's "directory entries" — a conscious, justified inclusion, not scope creep.

**Out of scope (YAGNI):** re-writing the M3 seed-prompt or merge/advance sections; any change to `review-coverage.ps1` / `new-project.ps1` / `fire-phase.ps1` behavior; `HUB-STATE.md` (volatile state, not rules).

## File structure

- **New file `docs.Tests.ps1`** (hub root) — doc-consistency guards. `BeforeAll` resolves `$claude`/`$worktreeMd`/`$root` from `$PSScriptRoot` and reads the two docs raw. One `Describe` per doc task (Tasks 1–5). This is a **new, isolated** test file so M6 never touches the 292-test `review-coverage.Tests.ps1` (no collision, clean home for "docs match reality").
- **Modify `CLAUDE.md`:** directory tree (Task 1), ledger cheatsheet fence (Task 2), a new `### Project lane` subsection after `### Batches` (Task 3).
- **Modify `WORKTREE.md`:** intro pointer + a new `## 3a.` planner subsection (Task 4) and task-solver subsection (Task 5). **Numbering:** insert as **`## 3a.`** (after §3, before §4) so §4–§12 are **not renumbered** — the seed prompts and this file reference §4/§5/§6/§6a/§6b/§8 by number, and those must stay valid.

**Run command (all tasks):**
```powershell
Import-Module C:\mydev\pester-modules\Pester\5.7.1\Pester.psd1 -Force
Invoke-Pester -Path .\docs.Tests.ps1 -Output Detailed          # focused
Invoke-Pester -Path . -Output Detailed                          # full suite (Task 6 regression)
```

---

## Task 1: Directory-tree entries + completeness guard

**Files:**
- Create: `docs.Tests.ps1`
- Modify: `CLAUDE.md` (directory tree, ~L72, ~L81, ~L92)

- [ ] **Step 1: Write the failing test**

Create `docs.Tests.ps1`:

```powershell
# Doc-consistency guards for the project-lane docs (Milestone 6). Stable anchors only
# (script filenames, section headings, load-bearing phrases) — never brittle full-prose matches.
BeforeAll {
    $script:root       = $PSScriptRoot
    $script:claude     = Get-Content -Raw (Join-Path $PSScriptRoot 'CLAUDE.md')
    $script:worktreeMd = Get-Content -Raw (Join-Path $PSScriptRoot 'WORKTREE.md')

    # the "## Directory structure" section, sliced to the next "## " header
    $s = $script:claude.IndexOf('## Directory structure')
    $e = $script:claude.IndexOf("`n## ", $s + 5)
    $script:treeBlock = $script:claude.Substring($s, $e - $s)
}

Describe 'M6: directory tree documents every helper + the project worktree types' {
    It 'names every root helper script in the directory tree' {
        $helpers = Get-ChildItem -Path $root -Filter *.ps1 | Where-Object { $_.Name -notlike '*.Tests.ps1' }
        $helpers.Count | Should -BeGreaterThan 20   # sanity: we actually found the helpers
        foreach ($h in $helpers) {
            $treeBlock | Should -Match ([regex]::Escape($h.Name)) -Because "$($h.Name) must be in the CLAUDE.md directory tree"
        }
    }
    It 'lists the planner and task project-lane worktree folder types' {
        $treeBlock | Should -Match 'planner-<slug>'
        $treeBlock | Should -Match 'task-<TID>'
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `Invoke-Pester -Path .\docs.Tests.ps1 -Output Detailed -FullNameFilter '*directory tree*'`
Expected: FAIL — `product.ps1`, `new-project.ps1`, `fire-phase.ps1` are absent from the tree block, and `planner-<slug>` / `task-<TID>` are not listed.

- [ ] **Step 3: Add the three helper lines + two worktree-type lines to the tree**

In `CLAUDE.md`, in the directory-structure `text` block, **after** the `new-batch.ps1` line, insert the two project-lane drivers (siblings of `new-batch.ps1`):

```text
├── new-project.ps1          <- helper: stand up a PROJECT — create the ledger project + launch a GATED planner worktree (plans into the ledger, stops at the plan gate); -NewRepo bootstraps a brand-new repo+deployment first
├── fire-phase.ps1           <- helper: FIRE a project phase — one worktree per ledger-staged task (preview by default; -Fire to launch), the project-lane sibling of new-batch.ps1
```

**After** the `launch-recon-fleet.ps1` line (and before `review-coverage.ps1`), insert:

```text
├── product.ps1              <- helper: view / append the product brief (PRODUCT.md) that the hub-product-* & hub-principal experts ground their advice in
```

**After** the `cluster-<lowest>-*\` line (and before `recon-<surface>\`), insert the two project-lane worktree types:

```text
├── planner-<slug>\          <- gated PLANNER worktree: writes the spec+plan+phases+tasks into the ledger, stops at the plan gate (no product code; the plan/<slug> branch is scratch)
├── task-<TID>-*\            <- project TASK worktree; carries TASK.md (brief + owned/read paths, git-excluded); one PR to the default branch, no `Fixes #`
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `Invoke-Pester -Path .\docs.Tests.ps1 -Output Detailed -FullNameFilter '*directory tree*'`
Expected: PASS (2 tests).

- [ ] **Step 5: Commit**

```bash
git add docs.Tests.ps1 CLAUDE.md
git commit -m "docs(hub): directory-tree entries for project-lane helpers + completeness guard"
```

---

## Task 2: Project-lane cheatsheet block

**Files:**
- Modify: `docs.Tests.ps1` (append a `Describe`)
- Modify: `CLAUDE.md` (the ledger command fence, after the issue-lane block ~L197)

- [ ] **Step 1: Write the failing test**

Append to `docs.Tests.ps1`:

```powershell
Describe 'M6: project-lane cheatsheet in the ledger command fence' {
    It 'has a project-lane command block naming the drivers and gates' {
        $claude | Should -Match '# --- project lane'
        $claude | Should -Match 'new-project\.ps1 -Name'
        $claude | Should -Match 'fire-phase\.ps1 -Project'
        $claude | Should -Match 'project approve -Slug'
        $claude | Should -Match 'phase advance -Slug'
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `Invoke-Pester -Path .\docs.Tests.ps1 -Output Detailed -FullNameFilter '*project-lane cheatsheet*'`
Expected: FAIL — there is no `# --- project lane` block yet.

- [ ] **Step 3: Add the cheatsheet block**

In `CLAUDE.md`, inside the big ledger `powershell` fence, **after** the issue-lane block's last line (`.\review-coverage.ps1 register -Worktree w -WType solver -Issue N -Branch b -Batch N …`) and **before** the closing ` ``` `, insert:

```text
# --- project lane (multi-phase initiative: project -> phase -> task; the planner stages it, you gate, fire-phase fires it) ---
.\new-project.ps1 -Name 'Neon Snake game' -Intent '..'       # create the project + launch a GATED planner worktree (plans INTO the ledger, STOPS at the plan gate); -NewRepo owner/name bootstraps a brand-new repo+deployment first; -DryRun previews
.\review-coverage.ps1 project list | project show -Slug s | project plan -Slug s   # review the staged plan: phases, tasks, owned/read paths, spec/plan text
.\review-coverage.ps1 project approve -Slug s                # the PLAN GATE (human checkpoint): plan-gate -> approved; gates phase 1 (clears fire-phase)
.\fire-phase.ps1 -Project s [-Phase N]                       # PREVIEW the gated phase's tasks (read-only); -Fire [-Yes] provisions one worktree per task; -Only/-Exclude to edit the wave
.\review-coverage.ps1 phase set -Id N -Status merged | phase advance -Slug s        # per phase: mark merged, then advance = the PHASE GATE (phase N+1 waits until N merged)
.\review-coverage.ps1 task set -Id N -Status merged          # per task at merge (planner-facing CRUD stages the plan: project set-spec/set-plan, phase add, task add, task target)
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `Invoke-Pester -Path .\docs.Tests.ps1 -Output Detailed -FullNameFilter '*project-lane cheatsheet*'`
Expected: PASS (1 test).

- [ ] **Step 5: Commit**

```bash
git add docs.Tests.ps1 CLAUDE.md
git commit -m "docs(hub): project-lane command cheatsheet block"
```

---

## Task 3: The `### Project lane` conceptual section

**Files:**
- Modify: `docs.Tests.ps1` (append a `Describe`)
- Modify: `CLAUDE.md` (insert after the `### Batches` subsection, before the `---` that closes the ledger section ~L268)

- [ ] **Step 1: Write the failing test**

Append to `docs.Tests.ps1`:

```powershell
Describe 'M6: Project lane conceptual overview' {
    It 'has a Project lane section heading' {
        $claude | Should -Match '### Project lane'
    }
    It 'covers the model, both gates, and the one-worktree-per-task rule' {
        $claude | Should -Match 'project . phase . task'   # "project → phase → task" (any dash/arrow)
        $claude | Should -Match 'plan gate'
        $claude | Should -Match 'phase gate'
        $claude | Should -Match 'one worktree per task'
    }
    It 'cross-links the existing seed-prompt and merge/advance runbook rather than duplicating them' {
        $claude | Should -Match 'Project-lane seed prompts'
        $claude | Should -Match 'task merge . phase rollup . advance'
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `Invoke-Pester -Path .\docs.Tests.ps1 -Output Detailed -FullNameFilter '*Project lane conceptual*'`
Expected: FAIL — no `### Project lane` section exists.

- [ ] **Step 3: Insert the section**

In `CLAUDE.md`, immediately **after** the `### Batches (plan-and-fire waves) — Phase 3` subsection's last bullet (the `**Lifecycle:** in-process → merged → …` line) and **before** the `---` that ends the ledger section, insert:

```markdown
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
   file-disjoint** (the hub runs no overlap engine — `fire-phase` only warns). It writes **no product code**,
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
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `Invoke-Pester -Path .\docs.Tests.ps1 -Output Detailed -FullNameFilter '*Project lane conceptual*'`
Expected: PASS (3 tests).

- [ ] **Step 5: Commit**

```bash
git add docs.Tests.ps1 CLAUDE.md
git commit -m "docs(hub): Project lane conceptual overview (parallel to Issue lane / Batches)"
```

---

## Task 4: `WORKTREE.md` planner standing rules (+ intro pointer)

**Files:**
- Modify: `docs.Tests.ps1` (append a `Describe`)
- Modify: `WORKTREE.md` (intro lines ~6–8; insert `## 3a.` after §3 step 7 ~L100, before `## 4.`)

- [ ] **Step 1: Write the failing test**

Append to `docs.Tests.ps1`:

```powershell
Describe 'M6: WORKTREE.md planner standing rules' {
    It 'has a 3a project-lane section pointed to from the intro' {
        $worktreeMd | Should -Match '§3a'
        $worktreeMd | Should -Match '## 3a\.'
    }
    It 'documents the planner: writes the plan into the ledger, stops at the plan gate, no product code' {
        $worktreeMd | Should -Match 'planner-<slug>'
        $worktreeMd | Should -Match 'into the ledger'
        $worktreeMd | Should -Match 'no product code'
        $worktreeMd | Should -Match 'plan gate'
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `Invoke-Pester -Path .\docs.Tests.ps1 -Output Detailed -FullNameFilter '*planner standing rules*'`
Expected: FAIL — `WORKTREE.md` has no §3a / planner content.

- [ ] **Step 3a: Generalize the intro brief line + add the pointer**

In `WORKTREE.md`, replace the intro sentence:

```markdown
This file and `ISSUE.md` are **force-included** in your launch prompt via `@`-mentions — read and follow
them exactly.
```

with:

```markdown
This file and your **brief** — `ISSUE.md` for an issue, or `TASK.md` for a project task — are
**force-included** in your launch prompt via `@`-mentions — read and follow them exactly. **If your launch
prompt makes you a project _planner_ or _task-solver_ (not an issue solver), read §3a first — it replaces the
issue-specific parts of §2/§3.**
```

- [ ] **Step 3b: Insert the `## 3a.` planner subsection**

In `WORKTREE.md`, immediately **after** §3's step 7 (`7. Open your PR to <defaultBranch>, do NOT merge, then report + record.`) and **before** `## 4. Completion report`, insert the section header, the shared intro, and the **Planner** subsection (the Task-solver subsection is added in Task 5):

```markdown
## 3a. Project-lane worktrees (planner & task-solver)

If your launch prompt makes you a **project PLANNER** or a **project TASK-SOLVER** (the project lane — a
multi-phase initiative staged in the hub ledger, not a single GitHub issue), these deltas apply **on top of**
§1 and §4–§12 and **replace** the issue-specific parts of §2/§3. You'll know which you are from the launch
prompt (folder `planner-<slug>` vs `task-<TID>-<slug>`).

### Planner — you write the PLAN into the ledger, then STOP (folder `planner-<slug>`, branch `plan/<slug>`)

You produce the **design**, not product code. You write the spec + plan + phase/task breakdown **into the hub
ledger**; you commit **no product code** and open **no PR** (`plan/<slug>` is scratch).

1. **Necessity at the PROJECT level (stage one — §6a in spirit, but for the whole initiative).** Consult
   **`hub-principal`** with the initiative's intent + `<hub>\PRODUCT.md` + the existing code, to confirm the whole
   thing is worth doing. **HALT/ask** if it isn't; record the consult.
2. **Research / architect (subagents).** Existing repo → map the relevant surfaces in parallel. New repo
   (`repo_kind=new`) → architect from `PRODUCT.md`.
3. **Stage the plan in the ledger.** Compose long-form docs to scratch files and import them, then add the phases
   and tasks:
   ```powershell
   & <hub>\review-coverage.ps1 project set-spec -Slug <slug> -File spec.scratch.md
   & <hub>\review-coverage.ps1 project set-plan -Slug <slug> -File plan.scratch.md
   & <hub>\review-coverage.ps1 phase add -Slug <slug> -Position <k> -Name '<phase>' -Goal '<what done means>'
   & <hub>\review-coverage.ps1 task add  -Phase <phaseId> -Name '<task>' -File task.scratch.md -Track simple|complex
   & <hub>\review-coverage.ps1 task target -Task <taskId> -Targets '<owned;owned2>' -Reads '<shared>'
   ```
   **You own intra-phase file-disjointness.** The hub runs **no** overlap engine for tasks — `fire-phase.ps1`
   only emits an advisory warning if two tasks in a phase declare the same owned path. Right-size each task so it
   is **one file-disjoint worktree**; list shared/integration files as **`-Reads`**, never `-Targets`.
4. **GATE — stage the plan, then STOP.** Set the gate and wait for the user's approval; fire nothing, write no
   product code:
   ```powershell
   & <hub>\review-coverage.ps1 project set -Slug <slug> -Status plan-gate
   & <hub>\review-coverage.ps1 progress    -Worktree planner-<slug> -Status spec-gate
   ```
   Present the phase/task breakdown (use `format-report.ps1`) and **wait**. The orchestrator approves
   (`project approve`) and fires the phases (`fire-phase.ps1`) — **not you**. (Auto-mode won't prompt here — most
   planning steps are auto-allowed — so this is a *behavioral* gate: you must actually stop and wait.)
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `Invoke-Pester -Path .\docs.Tests.ps1 -Output Detailed -FullNameFilter '*planner standing rules*'`
Expected: PASS (2 tests).

- [ ] **Step 5: Commit**

```bash
git add docs.Tests.ps1 WORKTREE.md
git commit -m "docs(hub): WORKTREE.md planner standing rules (§3a) + intro pointer"
```

---

## Task 5: `WORKTREE.md` task-solver standing rules

**Files:**
- Modify: `docs.Tests.ps1` (append a `Describe`)
- Modify: `WORKTREE.md` (append the **Task-solver** subsection to §3a, before `## 4.`)

- [ ] **Step 1: Write the failing test**

Append to `docs.Tests.ps1`:

```powershell
Describe 'M6: WORKTREE.md task-solver standing rules' {
    It 'documents the task-solver: sourced from a ledger task via TASK.md' {
        $worktreeMd | Should -Match 'Task-solver'
        $worktreeMd | Should -Match '@TASK.md'
        $worktreeMd | Should -Match 'task-<TID>-<slug>'
    }
    It 'documents the two project-task deltas: skips the necessity gate, no Fixes-# line, owns exact paths' {
        $worktreeMd | Should -Match 'SKIP the stage-one'
        $worktreeMd | Should -Match 'No `Fixes #`'
        $worktreeMd | Should -Match 'Own EXACTLY'
        $worktreeMd | Should -Match 'task set -Id'
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `Invoke-Pester -Path .\docs.Tests.ps1 -Output Detailed -FullNameFilter '*task-solver standing rules*'`
Expected: FAIL — §3a has no Task-solver subsection yet.

- [ ] **Step 3: Append the Task-solver subsection to §3a**

In `WORKTREE.md`, immediately **after** the §3a **Planner** subsection (from Task 4) and **before** `## 4. Completion report`, insert:

```markdown
### Task-solver — one file-disjoint task of a phase (folder `task-<TID>-<slug>`, branch `feat/task-<TID>-<slug>`, carries `@TASK.md`)

You are the autonomous solver for **one ledger TASK**, sourced from the approved plan — **not** a GitHub issue.
`@TASK.md` (force-included) is your brief; it lists the exact files you **own** and **read**. Follow §2 (simple
track) with these deltas:

1. **SKIP the stage-one product-necessity gate (§6a).** The initiative's necessity was decided at the **plan
   gate**; do **not** consult a product persona and do **not** HALT on necessity.
2. **Own EXACTLY your declared paths.** Never edit a sibling task's files — the planner made the phase
   file-disjoint precisely so the wave assembles without conflicts, and breaking that causes cross-task merge
   collisions. Touch a shared/integration file only as a **read** / merge-reconciliation point; don't claim it.
3. **No `Fixes #` line.** There is no GitHub issue — omit it from the PR body (nothing to auto-close).
4. **Everything else is §2:** `<installCmd>` → mark `working` → root-cause → implement **within your owned
   paths** → `<verifyCmd>` + tests → the **stage-two pre-PR gate (§6b)** (prove the fix works + an independent
   `hub-reviewer` review of your diff) → open a **PR to `<defaultBranch>`**, **do NOT merge**.
5. **Record to the ledger with the TASK verbs**, not the issue ones:
   ```powershell
   & <hub>\review-coverage.ps1 task set -Id <TID> -Status pr-open -Pr <M>
   ```
   plus the §8 consult/recommend records. In the **completion report** (§4) the top row reads
   `Task #<TID> (project <slug>, phase <k>)` in place of `Issue #<N>`, and the `Necessity` row reads
   `Necessity|decided at the plan gate` (no per-item persona verdict).
6. **A `-Complex` task** additionally runs the §3 gated flow (write `SPEC.md`/`PLAN.md`, gate, then execute) and
   may spawn child worktrees — the depth (2) / siblings (6) caps still apply.
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `Invoke-Pester -Path .\docs.Tests.ps1 -Output Detailed -FullNameFilter '*task-solver standing rules*'`
Expected: PASS (2 tests).

- [ ] **Step 5: Commit**

```bash
git add docs.Tests.ps1 WORKTREE.md
git commit -m "docs(hub): WORKTREE.md task-solver standing rules (§3a)"
```

---

## Task 6: Full-suite regression + independent doc-accuracy review

**Files:** none (verification + review only), then any fold-in fixes.

- [ ] **Step 1: Run the WHOLE Pester suite (no regression)**

Run: `Invoke-Pester -Path . -Output Detailed`
Expected: PASS — the new `docs.Tests.ps1` (9 `It`s across 5 `Describe`s) passes **and every pre-existing test still passes** (M6 changed only prose + added one isolated test file; `review-coverage.Tests.ps1` = 292 is untouched).

- [ ] **Step 2: Independent doc-accuracy review (the milestone-closing adversarial pass)**

Dispatch a fresh **`hub-reviewer`** subagent (in-process; NEVER headless `claude`). Curate INTO the request: the M6 diff (`git diff main...HEAD -- CLAUDE.md WORKTREE.md docs.Tests.ps1`), the spec §8 + units 11–13, and the **actual** `new-project.ps1` / `fire-phase.ps1` / `review-coverage.ps1` param + verb signatures. Ask it to verify, specifically:
- **Accuracy:** every command, flag, verb, status name, folder/branch name, and section cross-reference in the new prose matches the real scripts (e.g. `project approve` / `phase advance` / `fire-phase.ps1 -Project` / `new-worktree.ps1 -Task` / `task set -Status pr-open`; the `plan-gate → approved`, `pending → gated → … → merged → done` state names).
- **Consistency:** the `WORKTREE.md` §3a numbering does not break any existing §N reference; the overview cross-links (not duplicates) the M3 seed-prompt + merge/advance sections.
- **Completeness:** spec §8 (a Project-lane section, planner + task-solver rules, both seed prompts documented) is fully covered.

- [ ] **Step 3: Fold in findings, re-run, commit**

Fix anything the reviewer confirms (verify each claim against the scripts first — don't blindly comply). Re-run `Invoke-Pester -Path .\docs.Tests.ps1`. Commit any fixes:

```bash
git add -A
git commit -m "docs(hub): fold in doc-accuracy review of the project-lane docs"
```

---

## Self-review (done while writing — verify before executing)

**Spec coverage (§8 / units 11–13):**
- §8 "Project lane section in `CLAUDE.md`" → Task 3 (conceptual overview) + Task 1 (tree) + Task 2 (cheatsheet). ✅
- §8 "planner + task-solver operating rules in `WORKTREE.md`" → Tasks 4 (planner) + 5 (task-solver). ✅
- §8 "both new canonical seed prompts documented" → **already landed in M3** (`CLAUDE.md` *"Project-lane seed prompts"*); the overview cross-links it (Task 3), no duplication. ✅
- Units 11/12/13 `CLAUDE.md` *runbook* content → **already landed in M3**; not re-touched. ✅

**Known gotchas encoded:**
- **No renumbering.** §3a is inserted as `## 3a.` between §3 and §4 so §4–§12 (and the seed prompts' §6a/§6b references) stay valid. A test asserts `## 3a.` exists (Task 4). ✅
- **Doc tests use stable anchors only** — script filenames, section headings, load-bearing phrases (`plan gate`, `no product code`, `SKIP the stage-one`, `@TASK.md`, `No \`Fixes #\``). No brittle full-sentence matches. ✅
- **`-Match` is case-insensitive** in PowerShell/Pester, so `plan gate` matches `PLAN GATE` — intentional. ✅
- **The completeness guard enumerates real files** (`Get-ChildItem … *.ps1` minus `*.Tests.ps1`) so it self-updates as helpers are added — and it correctly forced `product.ps1` into scope (a real, pre-existing gap). ✅
- **Isolated test file.** `docs.Tests.ps1` is new, so M6 never edits the 292-test `review-coverage.Tests.ps1` — no merge collision, clean home. ✅

**Type/name consistency:** the same driver names (`new-project.ps1`, `fire-phase.ps1`), verbs (`project approve`, `phase advance`, `task set -Status pr-open`), folder names (`planner-<slug>`, `task-<TID>-<slug>`), and gate names (plan gate / phase gate) are used identically across the tree, cheatsheet, overview, and WORKTREE rules — matching `new-project.ps1` / `fire-phase.ps1` / the M3 seed prompts. Verified against the scripts in Task 6. ✅

---

## Execution handoff

This is a **docs** milestone: all changes are prose in two shared files plus one isolated test file. **Inline execution** (this session authoring the sections in order, running `docs.Tests.ps1` as the per-task gate) is preferred over subagent fan-out here — the value of subagents is fresh-context code isolation, whereas these edits need **cross-section prose coherence** and would have to run **sequentially anyway** (parallel implementers collide on `CLAUDE.md`/`WORKTREE.md`). Keep the milestone's quality bar with **Task 6's independent `hub-reviewer` doc-accuracy pass** — the same adversarial close every prior milestone used. Then finish the branch (push → PR → squash-merge to `main`) as with M1–M5. After M6 merges, the project tier is **complete**.
