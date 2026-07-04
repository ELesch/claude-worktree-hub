# Project Tier — Workflow (Milestone 3) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship the **operational workflow** of the project lane: `new-project.ps1` (create the ledger project + launch a gated planner worktree), the two **canonical seed prompts** (planner + task-solver) as pure, tested builders in `ledger`-adjacent `hub-lib.ps1`, and the **gate/merge/advance runbook** in `CLAUDE.md` — so an initiative can be stood up, planned, gated, fired, merged, and advanced end-to-end.

**Architecture:** M1 gave the ledger tier (`project`/`phase`/`task` CRUD + gates); M2 gave the execution machinery (`Get-PhaseFirePlan`, `new-worktree.ps1 -Task`, `fire-phase.ps1`). M3 adds the **entry point + the words**: a `new-project.ps1` driver modeled exactly on `new-batch.ps1`/`fire-phase.ps1` (dot-source config/libs → compose offline → `-DryRun` preview → create + windowed launch), two canonical prompt builders centralized in `hub-lib.ps1` (dot-sourceable + unit-testable — the planner prompt is **self-contained**, the task-solver prompt is **relocated from `fire-phase.ps1`** so both live in one place), and a `CLAUDE.md` runbook. No schema, no new ledger verbs — pure glue over M1/M2.

**Tech Stack:** PowerShell 7, SQLite (`sqlite3` CLI), Pester 5.7.1 (run from the saved module at `C:\mydev\pester-modules`; `Install-Module` does not work on this machine).

**Spec:** `docs/superpowers/specs/2026-07-03-projects-phases-tasks-design.md` — this plan implements **Milestone 3 of the spec's 6-stage build order** (Rollout → "Suggested build order" item 3: *planner + task-solver prompts + `new-project.ps1` + the gate/merge/advance runbook*). It consumes M1 (`docs/superpowers/plans/2026-07-03-project-tier-foundation.md`, merged PR #22) and M2 (`docs/superpowers/plans/2026-07-03-project-tier-execution.md`, merged PR #23).

---

## Scope & roadmap

This plan is **Milestone 3 (Workflow)** only — units **7, 11, 12, 13** of the spec's architecture table. It delivers everything needed to *operate a project on an existing repo end-to-end from the CLI*. The remaining milestones (each its own plan, written when reached) are:

- **M4 — Bootstrapping:** the `-NewRepo` path in `setup-hub.ps1`/`init-hub.ps1` (create the GH repo + initial commit + seed, then the normal bare-clone flow). `new-project.ps1 -NewRepo` merely *delegates* here; in M3 that flag is **guarded** (throws a clear "ships in M4" message) so the surface is forward-compatible.
- **M5 — Visibility:** `monitor` projects section; explorer Project view + phase JOURNEY; dashboard + digest project counts.
- **M6 — Docs:** the top-level **"Project lane"** conceptual section in `CLAUDE.md` (parallel to Issue lane / Batches), the **`WORKTREE.md` planner + task-solver standing rules**, and the **directory-structure / helper-list / command-cheatsheet** catalog entries (`new-project.ps1` + `fire-phase.ps1` are added to the tree here, matching how M2 left `fire-phase.ps1` out of the tree).

### Deliberate scope decisions (don't re-litigate during execution)

1. **The two canonical seed prompts live in `hub-lib.ps1`, not in the driver scripts.** hub-lib already hosts the pure, unit-tested worktree helpers (`Save-TaskBundle`, `Get-TaskName`, `Save-IssuesIndex`). Centralizing the prompts there makes them **dot-sourceable + directly testable** and keeps "the canonical prompts" (an M3 deliverable) in one place. Task 1 **relocates** `fire-phase.ps1`'s inline `New-TaskSeedPrompt` into hub-lib verbatim (then refines it); `fire-phase.ps1` already dot-sources hub-lib, so its call site is unchanged and its existing tests stay green.

2. **The M1 CLI verbs are the source of truth for the prompt commands — the spec's §11/§4 examples are stale.** M1 implemented `phase add -Slug <projslug> -Position N -Name`, `task add -Phase <phaseId> -Name -File <brief>`, and `task target -Task <id> -Targets 'a;b' -Reads 'c'`. The design spec's `phase add -Project`, `task add -BriefFile`, and `task target -Path` were pre-implementation sketches. **Every command in the planner prompt uses the real M1 verb.** (Verified against the merged M1 plan, Tasks 5/7/8.)

3. **The planner prompt is self-contained.** It `@`-mentions `WORKTREE.md`, but because the `WORKTREE.md` planner section is an M6 deliverable, the prompt carries every planner step inline (necessity → research/architect → stage-in-ledger → gate) so a planner fired after M3 operates correctly without it.

4. **`new-project.ps1`'s create+launch path is integration-level (not unit-tested), exactly like `fire-phase.ps1`'s fire path.** `project new` + `new-worktree.ps1` + `Start-Process` touch git and open windows, so unit tests cover the **offline, read-only** surface: the prompt builders, `-DryRun`, the `-NewRepo` guard, slug derivation, and the duplicate-slug guard (which throws *before* any mutation). The launch path is written complete and verified by a parse check + a whole-suite regression.

**Deferred out of M3 (YAGNI / later milestone):**
- Per-track (`-Complex`) task-solver prompt variance (spec §12 aside — a complex task can still self-escalate to `WORKTREE.md` §3). Future refinement; the M3 task-solver prompt is track-agnostic.
- Any `WORKTREE.md` edit and the CLAUDE.md "Project lane" conceptual overview + catalog entries (M6).
- The planner→executor `handoff.ps1` reuse for the fire step (spec Open Question).

## File structure

- **Modify `hub-lib.ps1`:** add two pure prompt builders — `New-TaskSeedPrompt` (relocated from `fire-phase.ps1`, then refined) and `New-PlannerSeedPrompt` (new) — placed together after `Save-TaskBundle`, before `Copy-HubExperts`; update the header function list (Task 1, Task 2).
- **Modify `fire-phase.ps1`:** delete the inline `New-TaskSeedPrompt` (lines ~43–70); the dot-sourced hub-lib one takes over with no call-site change (Task 1).
- **Create `new-project.ps1`:** the project entry point (Task 3 = param block + dot-sources + guards + slug + `-DryRun`; Task 4 = the create + launch path). One responsibility: stand up a project + its planner.
- **Modify `CLAUDE.md`:** add the two canonical prompt blocks (after the grouped-wave prompt subsection) and the phase merge/advance runbook (in the merge section) — Task 5.
- **Modify `review-coverage.Tests.ps1`:** one new `Describe` block per code task (append at the end, before the final line).

No schema changes, no new ledger verbs, no `hub.config.json` changes.

---

## Task 1: Relocate + finalize the task-solver seed prompt in `hub-lib.ps1`

Move `fire-phase.ps1`'s inline `New-TaskSeedPrompt` into `hub-lib.ps1` (so it is dot-sourceable + testable), then refine it: a project **task** is ledger-native (no GitHub issue) and its necessity was decided at the plan gate, so the prompt must tell the solver to **skip the stage-one necessity gate** and put **no `Fixes #`** in the PR.

**Files:**
- Modify: `hub-lib.ps1` (add `New-TaskSeedPrompt` after `Save-TaskBundle` ~line 261; update the header comment ~line 4–6)
- Modify: `fire-phase.ps1` (delete the inline `function New-TaskSeedPrompt {...}` and its comment, ~lines 43–70)
- Test: `review-coverage.Tests.ps1`

- [ ] **Step 1: Write the failing test**

Append to `review-coverage.Tests.ps1` (before the final line):

```powershell
Describe 'New-TaskSeedPrompt (project task-solver prompt, in hub-lib)' {
    BeforeAll { . (Join-Path $PSScriptRoot 'hub-lib.ps1') }
    It 'renders the task identity, owned files, ledger pointer, and PR rule' {
        $cmd = [pscustomobject]@{ Task = 7; TaskName = 'render loop'; Owns = @('src/render.ts', 'src/game.ts'); Name = 'task-7-render-loop'; Branch = 'feat/task-7-render-loop' }
        $proj = [pscustomobject]@{ Name = 'Neon Snake'; Slug = 'neon' }
        $p = New-TaskSeedPrompt $cmd $proj 2 'me/neon' 'C:\hub' 'main'
        $p | Should -Match '@WORKTREE.md'
        $p | Should -Match '@TASK.md'
        $p | Should -Match 'task-solver for TASK #7'
        $p | Should -Match 'src/render\.ts, src/game\.ts'
        $p | Should -Match 'task set -Id 7 -Status pr-open'
        $p | Should -Match 'base main'
        $p | Should -Match 'project plan -Slug neon'
    }
    It 'tells a task-solver to SKIP the necessity gate and add no Fixes line (ledger task, not an issue)' {
        $cmd = [pscustomobject]@{ Task = 3; TaskName = 't'; Owns = @('a.ts'); Name = 'task-3-t'; Branch = 'feat/task-3-t' }
        $proj = [pscustomobject]@{ Name = 'P'; Slug = 'p' }
        $p = New-TaskSeedPrompt $cmd $proj 1 'me/p' 'C:\hub' 'main'
        $p | Should -Match 'SKIP the stage-one'
        $p | Should -Match "no 'Fixes #'"
    }
    It 'falls back to (see TASK.md) when no owned paths are supplied' {
        $cmd = [pscustomobject]@{ Task = 1; TaskName = 't'; Owns = @(); Name = 'task-1-t'; Branch = 'feat/task-1-t' }
        $proj = [pscustomobject]@{ Name = 'P'; Slug = 'p' }
        (New-TaskSeedPrompt $cmd $proj 1 'me/p' 'C:\hub' 'main') | Should -Match 'see TASK.md'
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `Import-Module C:\mydev\pester-modules\Pester\5.7.1\Pester.psd1 -Force; Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*New-TaskSeedPrompt*'`
Expected: FAIL — `New-TaskSeedPrompt` is not defined in `hub-lib.ps1` (it currently lives inside `fire-phase.ps1`), so the call errors / the assertions can't run.

- [ ] **Step 3: Add the (refined) function to `hub-lib.ps1`**

In `hub-lib.ps1`, immediately **after** the `Save-TaskBundle` function (its closing `}` ~line 261) and **before** `function Copy-HubExperts`, insert:

```powershell
function New-TaskSeedPrompt($Cmd, $Proj, $PhasePos, $Repo, $Hub, $DefaultBranch) {
    # The canonical PROJECT task-solver seed prompt (design §12). A task is LEDGER-NATIVE (no GitHub issue) and
    # its necessity was already decided at the project plan gate, so — unlike an issue solver — it runs NO
    # stage-one necessity gate and puts NO 'Fixes #' in the PR. Pure/string-only so it is unit-testable;
    # emitted into the launcher by fire-phase.ps1. $Cmd = a Get-PhaseFireCommands row (.Task .TaskName .Owns
    # .Name .Branch); $Proj = the project object (.Name .Slug).
    $owns = if (@($Cmd.Owns).Count) { ($Cmd.Owns -join ', ') } else { '(see TASK.md)' }
    return @"
@WORKTREE.md
@TASK.md

You are the autonomous task-solver for TASK #$($Cmd.Task) "$($Cmd.TaskName)" - project "$($Proj.Name)" (slug $($Proj.Slug)), phase $PhasePos (repo $Repo).
Worktree: $($Cmd.Name)   Branch: $($Cmd.Branch)

WORKTREE.md is your operating manual; TASK.md is your brief (both force-included above). You OWN exactly these
files: $owns. Do NOT edit files owned by a sibling task in this phase. The full project design is in the ledger:
    & "$Hub\review-coverage.ps1" project plan -Slug $($Proj.Slug)

This is a PROJECT TASK, not a GitHub issue: its necessity was decided at the plan gate, so SKIP the stage-one
product-necessity gate (WORKTREE.md §6a), and there is no issue to close - add NO 'Fixes #' line to the PR.

Implement per repo conventions - research the root cause, follow existing patterns, write clean maintainable
code, and surface problems honestly; never paper over failures. Prove it works with a test that fails without
your change and passes with it. Then run the STAGE-TWO pre-PR output-review gate (WORKTREE.md §6b): get an
independent hub-reviewer review of your diff, resolve what it raises, and re-verify.

Open a PR (base $DefaultBranch); do NOT merge. Record progress on the ledger:
    & "$Hub\review-coverage.ps1" task set -Id $($Cmd.Task) -Status pr-open -Pr <PR#>
    & "$Hub\review-coverage.ps1" progress -Worktree $($Cmd.Name) -Status pr-open -Pr <PR#>
Finish with a completion report (format-report.ps1) and record any out-of-scope finds via recommend.

Begin.
"@
}
```

Also update the header comment near the top of `hub-lib.ps1` (the `Functions:` line ~line 5) to list the new builders — change it to end with `…, Save-IssuesIndex, Save-TaskBundle, New-TaskSeedPrompt, New-PlannerSeedPrompt, Add-HubExclude, Copy-HubExperts` (add `New-TaskSeedPrompt, New-PlannerSeedPrompt`; `New-PlannerSeedPrompt` arrives in Task 2 — listing it now is harmless).

- [ ] **Step 4: Delete the inline copy from `fire-phase.ps1`**

In `fire-phase.ps1`, delete the entire inline definition — the comment block and function spanning from:

```powershell
# The canonical task-solver seed prompt (spec §12): @-mentions WORKTREE.md + TASK.md, names the owned files,
# and points at the ledger for the full design. Built here because the launcher needs it (docs land in M3).
function New-TaskSeedPrompt($Cmd, $Proj, $PhasePos, $Repo, $Hub, $DefaultBranch) {
```

down through its closing `}` (the line `"@` then `}` at ~line 70). `fire-phase.ps1` already dot-sources `hub-lib.ps1` at the top (`. (Join-Path $PSScriptRoot 'hub-lib.ps1')`), so the relocated function is in scope; the call at `New-TaskSeedPrompt -Cmd $c -Proj $proj -PhasePos $ph.Position …` is unchanged.

- [ ] **Step 5: Run the tests to verify they pass (and fire-phase still parses + its tests are green)**

Run:
```
Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*New-TaskSeedPrompt*'
Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*fire-phase*'
```
Expected: PASS — the 3 new task-solver tests pass, **and** the existing `fire-phase preview` + `fire-phase fire guards` Describes still pass (the relocation didn't change fire-phase's behavior).

- [ ] **Step 6: Commit**

```bash
git add hub-lib.ps1 fire-phase.ps1 review-coverage.Tests.ps1
git commit -m "refactor(hub): relocate + finalize the task-solver seed prompt in hub-lib.ps1"
```

---

## Task 2: `New-PlannerSeedPrompt` in `hub-lib.ps1`

The canonical **gated planner** prompt (spec §11): self-contained, uses the real M1 verbs, and never names a variable `$Pid` (a PowerShell automatic variable) — the parameter is `-ProjectId`.

**Files:**
- Modify: `hub-lib.ps1` (add `New-PlannerSeedPrompt` right after `New-TaskSeedPrompt`)
- Test: `review-coverage.Tests.ps1`

- [ ] **Step 1: Write the failing test**

Append to `review-coverage.Tests.ps1`:

```powershell
Describe 'New-PlannerSeedPrompt (gated planner prompt, in hub-lib)' {
    BeforeAll { . (Join-Path $PSScriptRoot 'hub-lib.ps1') }
    It 'renders identity, the necessity gate, ledger-staging commands (real M1 verbs), and the gate stop' {
        $p = New-PlannerSeedPrompt -Name 'Neon Snake game' -Slug 'neon-snake' -ProjectId '4' `
            -Folder 'planner-neon-snake' -Branch 'plan/neon-snake' -Repo 'me/neon' -Hub 'C:\hub'
        $p | Should -Match '@WORKTREE.md'
        $p | Should -Match 'PLANNER for project "Neon Snake game"'
        $p | Should -Match 'slug neon-snake'
        $p | Should -Match 'project id 4'
        $p | Should -Match 'hub-principal'          # default necessity persona
        $p | Should -Match 'project set-spec -Slug neon-snake -File'
        $p | Should -Match 'project set-plan -Slug neon-snake -File'
        $p | Should -Match 'phase add -Slug neon-snake -Position'
        $p | Should -Match 'task add -Phase'
        $p | Should -Match 'task target -Task .* -Targets'
        $p | Should -Match '-Status plan-gate'
        $p | Should -Match 'progress -Worktree planner-neon-snake -Status spec-gate'
        $p | Should -Match 'Begin\.'
    }
    It 'prepends the preamble when given and omits it when empty' {
        $withPre = New-PlannerSeedPrompt -Name 'P' -Slug 'p' -Folder 'planner-p' -Branch 'plan/p' -Hub 'C:\hub' -Preamble '/superpowers:using-superpowers'
        $withPre | Should -Match '/superpowers:using-superpowers'
        $noPre = New-PlannerSeedPrompt -Name 'P' -Slug 'p' -Folder 'planner-p' -Branch 'plan/p' -Hub 'C:\hub' -Preamble ''
        ($noPre -split "`n")[0].Trim() | Should -Be '@WORKTREE.md'
    }
    It 'accepts a custom persona' {
        $p = New-PlannerSeedPrompt -Name 'P' -Slug 'p' -Folder 'planner-p' -Branch 'plan/p' -Hub 'C:\hub' -Persona 'hub-architect'
        $p | Should -Match 'hub-architect'
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*New-PlannerSeedPrompt*'`
Expected: FAIL — `New-PlannerSeedPrompt` is not defined yet.

- [ ] **Step 3: Add the function to `hub-lib.ps1`**

Insert immediately **after** the `New-TaskSeedPrompt` function added in Task 1 (before `Copy-HubExperts`):

```powershell
function New-PlannerSeedPrompt {
    # The canonical gated PLANNER seed prompt (design §11). The planner writes the DESIGN (spec + plan + phases
    # + file-disjoint tasks) INTO the ledger, then STOPS at the plan gate - it writes NO product code. Self-
    # contained (works before WORKTREE.md gains a planner section) and uses the REAL review-coverage.ps1 verbs
    # (phase add -Slug/-Position, task add -Phase/-File, task target -Targets/-Reads). Pure/string-only so it is
    # unit-testable; emitted into the launcher by new-project.ps1. NOTE: the id param is -ProjectId, never $Pid
    # ($PID is a PowerShell automatic variable).
    param(
        [Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string]$Slug,
        [string]$ProjectId = '<pid>',
        [Parameter(Mandatory)][string]$Folder, [Parameter(Mandatory)][string]$Branch,
        [string]$Repo = '<owner/repo>', [Parameter(Mandatory)][string]$Hub,
        [string]$Persona = 'hub-principal', [string]$Preamble = '/superpowers:using-superpowers'
    )
    $pre = if ($Preamble) { "$Preamble`n`n" } else { '' }
    return @"
$pre@WORKTREE.md

You are the PLANNER for project "$Name" (slug $Slug, project id $ProjectId) in repo $Repo.
Worktree: $Folder   Branch: $Branch.  You write the DESIGN into the ledger, NOT product code.

WORKTREE.md is your operating manual. Produce a spec + plan + phase/task breakdown, STAGE IT ALL IN THE LEDGER
via the commands below, then STOP for my approval. Use in-process subagents for parallel research - NEVER a
headless 'claude --print' (it bills off-subscription).

0. NECESSITY (stage zero): consult $Persona in-process (curate the intent + $Hub\PRODUCT.md + any existing
   code) to confirm this initiative is worth doing and right-sized. Record the consult. HALT and ask me if not.
1. RESEARCH / ARCHITECT (subagents in parallel):
     - existing repo -> map the affected surfaces, constraints, and conventions.
     - new / blank repo -> design the architecture from PRODUCT.md (stack, modules, data, boundaries).
2. STAGE THE PLAN IN THE LEDGER (compose long-form docs to a scratch file, then import - avoids CLI quoting):
     - Spec (problem, requirements, constraints, acceptance, the necessity verdict) -> spec.scratch.md, then
         & "$Hub\review-coverage.ps1" project set-spec -Slug $Slug -File spec.scratch.md
     - Plan (architecture, the phase breakdown, risks, test strategy) -> plan.scratch.md, then
         & "$Hub\review-coverage.ps1" project set-plan -Slug $Slug -File plan.scratch.md
     - ORDERED PHASES (position 1,2,3...; put work that must land first in an EARLIER phase):
         & "$Hub\review-coverage.ps1" phase add -Slug $Slug -Position <k> -Name '<phase>' -Goal '<what done means>'
     - FILE-DISJOINT TASKS per phase (each task = ONE worktree). YOU OWN the disjointness guarantee: no two
       tasks in the SAME phase may OWN the same file (put such work in different phases). One brief per task:
         & "$Hub\review-coverage.ps1" task add -Phase <phaseId> -Name '<task>' -File task.scratch.md -Track simple|complex
         & "$Hub\review-coverage.ps1" task target -Task <taskId> -Targets '<owned;owned2>' -Reads '<shared;read-only>'
3. GATE - move the project to the plan gate and STOP:
     & "$Hub\review-coverage.ps1" project set -Slug $Slug -Status plan-gate
     & "$Hub\review-coverage.ps1" progress -Worktree $Folder -Status spec-gate
   Present your key decisions + the phase/task breakdown as a completion report (format-report.ps1) and WAIT
   for my approval. Do NOT fire any phase, spawn any task worktree, or write product code.

Begin.
"@
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*New-PlannerSeedPrompt*'`
Expected: PASS (3 tests).

- [ ] **Step 5: Commit**

```bash
git add hub-lib.ps1 review-coverage.Tests.ps1
git commit -m "feat(hub): New-PlannerSeedPrompt (canonical gated planner prompt)"
```

---

## Task 3: `new-project.ps1` — preview (`-DryRun`) + guards

The offline, read-only core of the driver: param block, dot-sources, the `-NewRepo` M4 guard, slug derivation, the duplicate-slug read, and the `-DryRun` preview that prints the plan + the planner seed prompt and **writes nothing**. (The create + launch path is Task 4.)

**Files:**
- Create: `new-project.ps1`
- Test: `review-coverage.Tests.ps1`

- [ ] **Step 1: Write the failing test**

Append to `review-coverage.Tests.ps1`:

```powershell
Describe 'new-project.ps1 preview + guards (read-only)' {
    BeforeAll { $script:np = $PSCommandPath.Replace('review-coverage.Tests.ps1', 'new-project.ps1') }
    It 'parses with no syntax errors' {
        $errs = $null
        [System.Management.Automation.Language.Parser]::ParseFile($script:np, [ref]$null, [ref]$errs) | Out-Null
        @($errs).Count | Should -Be 0
    }
    It '-DryRun prints the plan + planner prompt and creates no project row' {
        $db = New-TempDb
        $out = (& $script:np -Name 'Neon Snake game' -Intent 'ship a game' -DryRun -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'planner-neon-snake-game'
        $out | Should -Match 'plan/neon-snake-game'
        $out | Should -Match 'PLANNER for project'
        $out | Should -Match '@WORKTREE.md'
        $out | Should -Match 'project set-spec'
        $out | Should -Match 'task target .* -Targets'
        $out | Should -Match 'plan-gate'
        $out | Should -Match 'dry-run'
        (& sqlite3 $db "SELECT count(*) FROM project;") | Should -Be '0'
    }
    It '-NewRepo throws a clear Milestone 4 guard (no bootstrapping yet)' {
        $db = New-TempDb
        { & $script:np -Name 'X' -NewRepo 'me/x' -DryRun -DbPath $db 6>$null } | Should -Throw -ExpectedMessage '*Milestone 4*'
    }
    It '-Slug overrides the derived slug' {
        $db = New-TempDb
        $out = (& $script:np -Name 'Neon Snake game' -Slug 'snake' -DryRun -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'planner-snake'
        $out | Should -Not -Match 'planner-neon-snake-game'
    }
    It '-DryRun notes an existing slug without creating anything' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO project(slug,name) VALUES('neon-snake-game','old');" | Out-Null
        $out = (& $script:np -Name 'Neon Snake game' -DryRun -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'already exists'
        (& sqlite3 $db "SELECT count(*) FROM project;") | Should -Be '1'
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*new-project.ps1 preview*'`
Expected: FAIL — `new-project.ps1` does not exist (`ParseFile` throws / the invocations fail).

- [ ] **Step 3: Create `new-project.ps1` (preview core only)**

Create `new-project.ps1` with exactly this content (the create + launch path is added in Task 4; for now the script ends at the `-DryRun` return + the duplicate-slug throw):

```powershell
<#
.SYNOPSIS
    Stand up a PROJECT: create the ledger project row and launch a gated PLANNER worktree that writes the
    spec + plan + phases + tasks into the ledger, then STOPS at the plan gate for your approval.
.DESCRIPTION
    The entry point of the project lane (project -> phase -> task). Derives a slug from -Name, creates the
    project (review-coverage.ps1 project new), provisions a planner worktree (new-worktree.ps1), registers it
    (-WType planner -Project), and launches it through the windowed wrapper with the canonical planner prompt.
    -DryRun previews everything (writes nothing); -NoLaunch provisions without opening the window.
    Bootstrapping a brand-new repo (-NewRepo) ships in Milestone 4 - use an existing repo for now.
.EXAMPLE
    .\new-project.ps1 -Name 'Neon Snake game' -Intent 'ship a playable browser game'
    .\new-project.ps1 -Name 'Billing revamp' -DryRun     # preview the project + planner prompt, write nothing
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Name,   # the project's human name (drives the slug)
    [string]$Intent,                        # the one-line "why"
    [string]$Slug,                          # override the derived slug
    [string]$NewRepo,                       # owner/name to bootstrap a NEW repo (Milestone 4 - guarded)
    [switch]$NoLaunch,                      # provision + register but do not open the planner window
    [switch]$DryRun,                        # preview only: print the plan + planner prompt, write nothing
    [switch]$SkipInstall,                   # skip the planner worktree's dependency install
    [string]$Repo, [string]$DbPath
)
$ErrorActionPreference = 'Stop'
try { . (Join-Path $PSScriptRoot 'hub-config.ps1') } catch { $Hub = $PSScriptRoot; $HubConfig = $null }
. (Join-Path $PSScriptRoot 'hub-lib.ps1')       # ConvertTo-Slug, New-PlannerSeedPrompt
if (-not $Repo -and $HubConfig) { $Repo = $HubConfig.repo }
if (-not $Repo) { $Repo = '<owner/repo>' }
$db = if ($DbPath) { $DbPath } else { Join-Path $Hub '.review\coverage.db' }

# -NewRepo bootstrapping is Milestone 4 (the setup-hub/init-hub deployment layer). Guard clearly (before any
# DB access, so the message is the same with or without a ledger).
if ($NewRepo) {
    throw "-NewRepo bootstrapping ('$NewRepo') ships in Milestone 4. For now, run new-project.ps1 inside an existing hub deployment (omit -NewRepo)."
}
if (-not (Test-Path $db)) { throw "ledger DB not found: $db  (run review-coverage.ps1 init first)." }

# identity (offline; same derivation for preview + real use, so the names match exactly)
$slug = if ($Slug) { ConvertTo-Slug $Slug } else { ConvertTo-Slug $Name }
$folder = "planner-$slug"
$branch = "plan/$slug"
$preamble = if ($HubConfig -and $HubConfig.PSObject.Properties['complexPromptPreamble']) { $HubConfig.complexPromptPreamble } else { '/superpowers:using-superpowers' }

$rc = Join-Path $Hub 'review-coverage.ps1'
$nw = Join-Path $Hub 'new-worktree.ps1'

# refuse a duplicate slug up front (read-only; slugs are [a-z0-9-] so no SQL-escaping needed)
$existsRaw = (& sqlite3 $db "SELECT id FROM project WHERE slug='$slug';")
if ($LASTEXITCODE -ne 0) { throw "ledger read failed (sqlite3 exit $LASTEXITCODE)." }
$exists = if ($existsRaw) { [int]$existsRaw } else { 0 }

# ---- preview ----
Write-Host "=== new-project: $Name  (slug $slug) ===" -ForegroundColor Cyan
Write-Host "    planner worktree: $folder   branch: $branch   repo: $Repo" -ForegroundColor DarkGray
if ($exists) { Write-Host "    NOTE: a project with slug '$slug' already exists (id $exists) - pass a different -Slug to make a new one." -ForegroundColor Yellow }

$promptBody = New-PlannerSeedPrompt -Name $Name -Slug $slug -ProjectId $(if ($exists) { "$exists" } else { '(assigned on create)' }) `
    -Folder $folder -Branch $branch -Repo $Repo -Hub $Hub -Preamble $preamble

if ($DryRun) {
    Write-Host "`n-- would run (in order) --" -ForegroundColor DarkYellow
    Write-Host "   1. review-coverage.ps1 project new -Slug $slug -Name '$Name'$(if ($Intent) { " -Intent '$Intent'" })" -ForegroundColor Gray
    Write-Host "   2. new-worktree.ps1 -Name $folder -Branch $branch$(if (-not $SkipInstall) { ' -Install' })" -ForegroundColor Gray
    Write-Host "   3. review-coverage.ps1 register -Worktree $folder -WType planner -Project <id> -Branch $branch" -ForegroundColor Gray
    Write-Host "   4. review-coverage.ps1 project set -Slug $slug -Worktree $folder" -ForegroundColor Gray
    Write-Host "   5. launch $folder through claude-launch.ps1 with the planner seed prompt below" -ForegroundColor Gray
    Write-Host "`n-- planner seed prompt --" -ForegroundColor DarkYellow
    Write-Host $promptBody -ForegroundColor DarkGray
    Write-Host "`n(dry-run - nothing created. Re-run without -DryRun to create the project + launch the planner.)" -ForegroundColor Cyan
    return
}
if ($exists) { throw "project '$slug' already exists (id $exists). Pass a different -Slug, or work the existing one: review-coverage.ps1 project show -Slug $slug" }

# ==== create + launch (Task 4 appends here) ====
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*new-project.ps1 preview*'`
Expected: PASS (5 tests).

- [ ] **Step 5: Commit**

```bash
git add new-project.ps1 review-coverage.Tests.ps1
git commit -m "feat(hub): new-project.ps1 preview (-DryRun) + -NewRepo/slug guards"
```

---

## Task 4: `new-project.ps1` — create + launch

Append the mutation + windowed-launch path: `project new` → provision the planner worktree → `register -WType planner -Project` → `project set -Worktree` → generate a BOM-free launcher (title/name/prompt **inside** it, per the launcher-spacing rule) → `Start-Process`. The launch path is integration-level (git + windows); the **duplicate-slug guard on the real path** (throws before any mutation) is the unit-tested behavior.

**Files:**
- Modify: `new-project.ps1` (append after the `# ==== create + launch (Task 4 appends here) ====` marker)
- Test: `review-coverage.Tests.ps1`

- [ ] **Step 1: Write the failing test**

Append to `review-coverage.Tests.ps1`:

```powershell
Describe 'new-project.ps1 create-path guards (real, non-dry-run)' {
    BeforeAll { $script:np = $PSCommandPath.Replace('review-coverage.Tests.ps1', 'new-project.ps1') }
    It 'refuses a duplicate slug on the real path and mutates nothing (throws before provisioning)' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO project(slug,name) VALUES('neon-snake-game','old');" | Out-Null
        $before = & sqlite3 $db "SELECT (SELECT count(*) FROM project)||'/'||(SELECT count(*) FROM worktree);"
        { & $script:np -Name 'Neon Snake game' -NoLaunch -DbPath $db 6>$null } | Should -Throw -ExpectedMessage '*already exists*'
        (& sqlite3 $db "SELECT (SELECT count(*) FROM project)||'/'||(SELECT count(*) FROM worktree);") | Should -Be $before
    }
    It 'declares the create + windowed-launch pieces (integration path)' {
        $src = Get-Content $script:np -Raw
        $src | Should -Match 'project new -Slug'
        $src | Should -Match 'New-PlannerSeedPrompt'
        $src | Should -Match 'register -Worktree \$folder -WType planner -Project'
        $src | Should -Match 'project set -Slug \$slug -Worktree \$folder'
        $src | Should -Match 'Start-Process'
        $src | Should -Match 'claude-launch\.ps1'
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*new-project.ps1 create-path*'`
Expected: FAIL — the create + launch code isn't in the script yet (the grep assertions fail; the duplicate-slug throw *does* already work from Task 3's `if ($exists) { throw }`, but the "declares the pieces" test fails).

- [ ] **Step 3: Append the create + launch path**

In `new-project.ps1`, replace the trailing marker line `# ==== create + launch (Task 4 appends here) ====` with:

```powershell
# ==== create + launch ====
# 1. create the project row (hashtable-splat the optional -Intent; array-splatting a named param binds
#    positionally in PS7 and fails - see the batch-lane hub finding)
$opt = @{}; if ($Intent) { $opt.Intent = $Intent }
& $rc project new -Slug $slug -Name $Name -DbPath $db @opt | Out-Null
if ($LASTEXITCODE) { throw "project new failed (exit $LASTEXITCODE)." }
$idRaw = (& sqlite3 $db "SELECT id FROM project WHERE slug='$slug';")
if (-not $idRaw) { throw "project row not found after create (slug $slug)." }
$projId = [int]$idRaw

# 2. provision the planner worktree (a plain -Name worktree: new-worktree copies WORKTREE.md + the hub-*
#    experts in; the planner writes to the ledger, not code, so plan/<slug> is scratch)
Write-Host "`n>>> provisioning planner worktree $folder..." -ForegroundColor Cyan
try {
    if ($SkipInstall) { & $nw -Name $folder -Branch $branch }
    else { & $nw -Name $folder -Branch $branch -Install }
}
catch { throw "planner worktree provisioning failed: $($_.Exception.Message)  (the project row exists; remove it or retry: new-worktree.ps1 -Name $folder -Branch $branch)" }
if ($LASTEXITCODE) { throw "planner worktree provisioning failed (new-worktree exit $LASTEXITCODE)." }

# 3. register the planner on the monitor + record it on the project
& $rc register -Worktree $folder -WType planner -Project $projId -Branch $branch -DbPath $db | Out-Null
& $rc project set -Slug $slug -Worktree $folder -DbPath $db | Out-Null

# 4. seed prompt (now with the real project id) + BOM-free launcher (title/name/prompt live INSIDE it) + launch
$promptBody = New-PlannerSeedPrompt -Name $Name -Slug $slug -ProjectId "$projId" `
    -Folder $folder -Branch $branch -Repo $Repo -Hub $Hub -Preamble $preamble
$launchersDir = Join-Path $Hub '.launchers'
if (-not (Test-Path $launchersDir)) { New-Item -ItemType Directory -Force -Path $launchersDir | Out-Null }
$flags = if (Get-Command Get-LaunchFlags -ErrorAction SilentlyContinue) { Get-LaunchFlags } else { '--permission-mode auto --effort max' }
$tab = "plan $slug"
$wtPath = Join-Path $Hub $folder
$launcherPath = Join-Path $launchersDir "$folder.ps1"
$launcherContent = @"
# new-project launcher for planner '$folder' (project $slug) - generated by new-project.ps1. Re-runnable.
`$Host.UI.RawUI.WindowTitle = '$tab'
Set-Location '$wtPath'
`$prompt = @'
$promptBody
'@
& "$Hub\claude-launch.ps1" $flags --name '$tab' `$prompt
"@
[System.IO.File]::WriteAllText($launcherPath, $launcherContent, (New-Object System.Text.UTF8Encoding($false)))
if ($NoLaunch) { Write-Host "  (-NoLaunch) launcher written: $launcherPath" -ForegroundColor DarkGray }
else { Start-Process -FilePath 'pwsh' -ArgumentList '-NoExit', '-File', $launcherPath | Out-Null; Write-Host "  launched planner '$tab'." -ForegroundColor Green }

# 5. summary + next steps
Write-Host "`n=== project '$slug' created (id $projId); planner $folder up ===" -ForegroundColor Green
Write-Host "the planner stages the spec + plan + phases + tasks, then sets -Status plan-gate and STOPS." -ForegroundColor DarkGray
Write-Host "watch:            & `"$rc`" monitor" -ForegroundColor DarkGray
Write-Host "review the plan:  & `"$rc`" project show -Slug $slug   ;   project plan -Slug $slug" -ForegroundColor DarkGray
Write-Host "approve + fire:   & `"$rc`" project approve -Slug $slug   ;   & `"$Hub\fire-phase.ps1`" -Project $slug" -ForegroundColor DarkGray
```

- [ ] **Step 4: Run the test to verify it passes, and run the WHOLE suite for a no-regression check**

Run:
```
Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*new-project.ps1 create-path*'
Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed
```
Expected: PASS — the create-path Describe passes **and every pre-existing Describe still passes** (the relocation in Task 1, the new hub-lib function in Task 2, and the new script don't regress anything).

- [ ] **Step 5: Commit**

```bash
git add new-project.ps1 review-coverage.Tests.ps1
git commit -m "feat(hub): new-project.ps1 create + launch the gated planner worktree"
```

---

## Task 5: `CLAUDE.md` — canonical prompts + the gate/merge/advance runbook

A documentation task (no TDD): add the two canonical seed-prompt blocks and the phase merge/advance runbook to `CLAUDE.md`, using the **real M1 verbs**. Verification is the whole-suite regression (no code changes → still green) plus a self-check that every command shown matches an implemented verb.

**Files:**
- Modify: `CLAUDE.md`
- (No test file change.)

- [ ] **Step 1: Add the canonical seed-prompt subsection**

In `CLAUDE.md`, find the end of the `#### Grouped-wave solver prompt (one worktree → one PR closing N issues)` subsection — it ends with a fenced ```text ... Begin.``` block, immediately **before** the line that begins `**Complex worktrees** (multi-file / architectural / new subsystem …`. Insert this new subsection there:

````markdown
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
````

- [ ] **Step 2: Add the phase merge/advance runbook**

In `CLAUDE.md`, in the `## Merging a finished PR (merge → migrate)` section, find the subsection `### If \`database.enabled\` (e.g. Supabase): database migration steps`. Insert this new subsection immediately **before** it (so it sits after the issue/batch merge steps and before the DB steps):

````markdown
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
````

- [ ] **Step 3: Verify (documentation task — regression + command self-check)**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed`
Expected: PASS — the full suite is unchanged (this task edits only `CLAUDE.md`, so the green count matches Task 4's). Then **self-check**: every command shown in the two new blocks is a real, implemented verb — `project new/set/set-spec/set-plan/approve/show/plan`, `phase add -Slug -Position / set / advance -Slug`, `task add -Phase -File -Track / set / target -Targets -Reads`, `register -Worktree -WType -Project`, `progress`, `fire-phase.ps1 -Project`, `retire-worktree.ps1 -Name -DeleteBranch`. (Confirm against the M1 foundation plan Tasks 2–10 and M2's `fire-phase.ps1`.)

- [ ] **Step 4: Commit**

```bash
git add CLAUDE.md
git commit -m "docs(hub): project-lane seed prompts + phase merge/advance runbook"
```

---

## Self-review (done while writing — verify before executing)

**Spec coverage (Milestone 3 scope = units 7, 11, 12, 13):**
- §7 `new-project.ps1` (create project → launch planner → register; `-NewRepo` guarded to M4) → Tasks 3, 4. ✅
- §11 planner seed prompt → `New-PlannerSeedPrompt` (Task 2) + documented (Task 5). ✅
- §12 task-solver seed prompt → relocated + finalized `New-TaskSeedPrompt` (Task 1) + documented (Task 5). ✅
- §13 gates + merge/advance rollup runbook → Task 5. ✅
- §14 `-NewRepo` bootstrapping, §15–17 monitor/explorer/dashboard, the `WORKTREE.md` rules + CLAUDE.md "Project lane" overview → **deferred to M4/M5/M6** (documented in Scope & roadmap). ✅

**Interface reconciliation (the spec examples are stale; the code is truth):** the planner prompt (Task 2) + the CLAUDE.md block (Task 5) use `phase add -Slug -Position`, `task add -Phase -File -Track`, and `task target -Targets/-Reads` — the verbs M1 actually implemented (foundation plan Tasks 5/7/8), **not** the spec's `-Project`/`-BriefFile`/`-Path`. A Task 2 assertion pins `task target … -Targets`. ✅

**Known gotchas encoded (from the codebase + prior milestones):**
- **`$PID` is a PowerShell automatic variable** → the planner-prompt id param is `-ProjectId`, and `new-project.ps1` reads the id into `$projId` (never `$pid`). ✅
- **Array-splatting a named param binds positionally in PS7 and fails** (batch-lane hub finding) → `project new`'s optional `-Intent` is passed via a **hashtable splat** (`@opt`), and every other `& $rc …` call uses literal named args. ✅
- **Native `sqlite3`/`git` don't trip `$ErrorActionPreference`** → `new-project.ps1` checks `$LASTEXITCODE` after the `sqlite3` read and after `project new`; provisioning is wrapped in try/catch **and** an exit-code check (mirroring `fire-phase.ps1`). ✅
- **Launcher-spacing rule** → title/`--name`/prompt live **inside** the generated `.launchers\*.ps1`; the outer line is only `Start-Process pwsh -NoExit -File <launcher>`; the file is written BOM-free via `UTF8Encoding($false)`. Copied verbatim from `fire-phase.ps1`. ✅
- **Single quotes in the prompt body** (e.g. `-Goal '<done means>'`) are safe: the launcher wraps `$promptBody` in a **single-quoted** here-string `@'…'@`, whose only terminator is a line starting with `'@`. ✅
- **Slugs are `[a-z0-9-]`** (from `ConvertTo-Slug`) → the duplicate-slug `sqlite3` read needs no SQL-escaping. ✅
- **`WORKTREE.md` + hub experts arrive for free** → `new-worktree.ps1` copies both into *every* worktree (lines 240–264), so the `@WORKTREE.md`-mention resolves and the planner can consult `hub-principal` for the necessity gate. ✅

**Type/name consistency across tasks:** `New-TaskSeedPrompt($Cmd,$Proj,$PhasePos,$Repo,$Hub,$DefaultBranch)` keeps its exact signature through the relocation (so `fire-phase.ps1`'s call is unchanged); `New-PlannerSeedPrompt` uses named params throughout; `new-project.ps1` derives `$slug`/`$folder`/`$branch` once and reuses them in the preview, the prompt, the provisioning call, and the launcher — no drift. Test conventions match the suite: `$script:np = $PSCommandPath.Replace('review-coverage.Tests.ps1','new-project.ps1')`, `. (Join-Path $PSScriptRoot 'hub-lib.ps1')` for pure functions, `6>&1` capture, `Should -Throw -ExpectedMessage`. ✅

**Ships green + additive:** Task 1 is a behavior-preserving relocation (fire-phase tests are the regression guard); Tasks 2–4 are additive (new function + new script); Task 5 is docs-only. Each task ends with a committed, green suite. No existing verb, table, or script changes semantics.

---

## Execution handoff

Implement with **subagent-driven-development** (recommended) — one fresh subagent per task, review between tasks. Tasks touch `hub-lib.ps1`, `fire-phase.ps1`, `new-project.ps1`, `CLAUDE.md`, and `review-coverage.Tests.ps1`; the code tasks (1–4) are TDD and run fully offline against `-DbPath` temp DBs (the create/launch path is integration-level, guarded by a parse + duplicate-slug + regression check), and Task 5 is a documentation task verified by the whole-suite regression. All commits land on the `feat/project-tier-workflow` branch. After Task 5, the full suite is the regression gate; then finish the branch (push → PR → squash-merge, as with M1/M2). The next milestone is **M4 (Bootstrapping — `-NewRepo`)**, written when reached.
