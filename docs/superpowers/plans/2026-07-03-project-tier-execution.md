# Project Tier — Execution (Milestone 2) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Turn the ledger-staged `project → phase → task` tables (Milestone 1) into live worktrees — add the read/compose helpers (`Get-ProjectPlan`, `Get-TaskDetail`, `Get-PhaseFirePlan`, `Get-PhaseFireCommands`) to `ledger-lib.ps1`, a `new-worktree.ps1 -Task` provisioning mode, and the `fire-phase.ps1` driver (read-only preview + guarded fire) that provisions + registers + launches one worktree per fireable task in a phase.

**Architecture:** Mirror the proven **batch** execution split exactly. Pure DB-read/compose logic (no launching, no GitHub) lives in `ledger-lib.ps1`, dot-sourced by both `review-coverage.ps1` and the new `fire-phase.ps1`. `fire-phase.ps1` owns only the compose/preview/orchestrate glue — it shells out to `new-worktree.ps1` (a new `-Task` mode that writes `TASK.md`, gates, and stamps the task row) and `review-coverage.ps1` (`register -Project`, `phase set`, `project set`), exactly the split `new-batch.ps1` uses. Worktree naming lives in `hub-lib.ps1` next to `Get-ClusterName`. The four `ledger-lib` helpers and the two `hub-lib` helpers are fully unit-testable against a `-DbPath` temp DB with no launching; the provisioning scripts (`new-worktree.ps1`, `fire-phase.ps1` fire path) stay integration-level, exactly like the batch lane.

**Tech Stack:** PowerShell 7, SQLite (`sqlite3` CLI), Pester 5.7.1 (run from the saved module at `C:\mydev\pester-modules`; `Install-Module` does not work on this machine).

**Spec:** `docs/superpowers/specs/2026-07-03-projects-phases-tasks-design.md` (§6 helpers, §8 `new-worktree.ps1 -Task`, §9–§10 `fire-phase.ps1`, §12 task-solver prompt, §18 tests). This plan implements **Milestone 2 of the spec's 6-stage build order** (Rollout → "Suggested build order", stage 2: "`Get-PhaseFirePlan` + `new-worktree.ps1 -Task` + `fire-phase.ps1` (execution)").

---

## Corrections applied during execution

Independent review + TDD during execution surfaced four defects **in this plan's own code/tests**. The
**committed code on `feat/project-tier-execution` is the source of truth**; the task code blocks below predate
these fixes (kept for provenance). The corrections:

1. **Task 5 test regex** — `Save-TaskBundle`'s slug assertion `'slug ..neon'` (two chars) contradicted the
   single-backtick code-span output `` (slug `neon`) ``; fixed to `` 'slug `neon`' ``.
2. **Task 7 `$phase`/`$Phase` collision (serious)** — the `[int]$Phase` parameter and the local phase-object
   `$phase = $plan.Phase` are the *same* variable (PowerShell is case-insensitive), so assigning the object to
   the int-typed variable threw on every run. Fixed by renaming the local object to **`$ph`** throughout
   `fire-phase.ps1` (the `-Phase <position>` parameter is unchanged). Applies to the Task 8 fire block too.
3. **Task 7 skipped render** — the driver listed `-Only`/`-Exclude` narrowing under "skipped (not fireable)",
   which is dishonest (a narrowed task IS fireable). Fixed to show only genuine `status=*` skips; `-Only`/
   `-Exclude` narrow silently, matching `new-batch.ps1`.
4. **Task 8 non-interactive guard** — `[Environment]::UserInteractive` is unreliable (can be `$true` while
   `Read-Host` still fails under `-NonInteractive`), so the guard now wraps `Read-Host` in try/catch and treats
   its failure as the non-interactive signal, yielding the clear message.

Additionally, an early hardening pass (`fix(hub): harden M2 ledger-lib readers`) fixed three input-robustness
gaps in the Task 1–4 helpers (newline-in-short-field misalignment via a new `SqlText` SQL helper; a dup-owns
self-collision via a `HashSet`; a defensive throw on a missing name-map key), each with regression tests.

## Scope & roadmap

This plan is **Milestone 2 (Execution)** only. It consumes M1's tables (`project`/`phase`/`task`/`task_target` + `worktree.project`, all merged in PR #22) and delivers the "create worktrees from ledger staging" machinery. The remaining milestones (each its own plan, written when reached) are unchanged from the M1 roadmap:

- **M3 — Workflow:** the canonical planner + task-solver seed prompts (documented); `new-project.ps1`; the gate/merge/advance runbook in `CLAUDE.md`.
- **M4 — Bootstrapping:** the `-NewRepo` path in `setup-hub.ps1`/`init-hub.ps1`.
- **M5 — Visibility:** `monitor` projects section; explorer Project view + phase JOURNEY; dashboard + digest.
- **M6 — Docs:** the "Project lane" section in `CLAUDE.md`; `WORKTREE.md` planner/task rules; directory entries.

**Deviation from spec §6 (deliberate, documented in Self-review):** the spec folds naming + splat-building into `Get-PhaseFirePlan`. This plan **splits** it into `Get-PhaseFirePlan` (read + filter + disjointness + gate, **name-agnostic**) and `Get-PhaseFireCommands` (splat-ready `Provision`/`Register` hashtables from tasks + a caller-supplied name map) — to mirror the proven `Get-IssueClusterPlan`/`ConvertTo-BatchSets` → `Get-BatchFirePlan` split, keep `ledger-lib.ps1` free of the `ConvertTo-Slug` dependency (naming lives in `hub-lib.ps1`), and let the exact command list be asserted in tests without launching (spec §18).

**Deferred out of M2 (YAGNI):** the planner + task-solver *documentation* in `CLAUDE.md`/`WORKTREE.md` (M3 — but `fire-phase.ps1` does emit the canonical task-solver seed prompt into its launchers, since it must); `new-project.ps1` (M3); the `monitor`/explorer/dashboard project surfaces (M5); `-NewRepo` (M4). `Get-ProjectPlan` is built here (M2) because `Get-PhaseFirePlan` consumes it and the fire path needs it.

## File structure

- **Modify `ledger-lib.ps1`** (Tasks 1–4): add four pure read/compose functions after `Get-BatchFirePlan`, before `Get-ImpactMetrics`:
  - `Get-ProjectPlan($Db,$Slug)` — the full nested project → phases → tasks → targets shape (Task 1).
  - `Get-TaskDetail($Db,$TaskId)` — one task + its phase + project + owned/read paths (Task 2).
  - `Get-PhaseFirePlan($Db,$Slug,$Position,$Only,$Exclude)` — a phase's fireable tasks + collisions + gate (Task 3).
  - `Get-PhaseFireCommands($Tasks,$NameMap,$ProjectId)` — splat-ready provision/register per task (Task 4).
- **Modify `hub-lib.ps1`** (Task 5): `Get-TaskName($Id,$Name)` (next to `Get-ClusterName`) + `Save-TaskBundle($Dest,$Detail)` (next to `Save-IssuesIndex`).
- **Modify `new-worktree.ps1`** (Task 6): a `-Task <id>` mode parallel to `-Issue` (dot-source `ledger-lib.ps1`; gate; derive name; write `TASK.md`; stamp `task set -Status in-progress`).
- **Create `fire-phase.ps1`** (Tasks 7–8): the phase-wave driver — preview (Task 7) + fire (Task 8), mirroring `new-batch.ps1`.
- **Modify `review-coverage.Tests.ps1`:** one new `Describe` block per task (append at the end), mirroring the `ledger-lib Get-IssueClusterPlan` / `Get-BatchFirePlan` / `new-batch preview` / `new-batch fire guards` blocks.

---

## Task 1: `Get-ProjectPlan` (the nested project reader)

**Files:**
- Modify: `ledger-lib.ps1` (insert after `Get-BatchFirePlan`, ~line 212, before `Get-ImpactMetrics`)
- Test: `review-coverage.Tests.ps1` (append a new `Describe`)

- [ ] **Step 1: Write the failing test**

Append to `review-coverage.Tests.ps1`:

```powershell
Describe 'ledger-lib Get-ProjectPlan' {
    BeforeAll { . (Join-Path $PSScriptRoot 'ledger-lib.ps1') }
    It 'returns the nested project -> phases -> tasks -> targets shape' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO project(slug,name,status,synopsis) VALUES('neon','Neon Snake','approved','a game');" | Out-Null
        & sqlite3 $db "INSERT INTO phase(project_id,position,name,status) VALUES(1,1,'Scaffold','gated'),(1,2,'Play','pending');" | Out-Null
        & sqlite3 $db "INSERT INTO task(project_id,phase_id,name,track,status) VALUES(1,1,'toolchain','simple','planned'),(1,1,'render loop','complex','planned');" | Out-Null
        & sqlite3 $db "INSERT INTO task_target(task_id,path,ownership) VALUES(1,'package.json','owns'),(2,'src/render.ts','owns'),(2,'index.html','reads');" | Out-Null
        $p = Get-ProjectPlan $db 'neon'
        $p.Name | Should -Be 'Neon Snake'
        $p.Status | Should -Be 'approved'
        $p.Synopsis | Should -Be 'a game'
        @($p.Phases).Count | Should -Be 2
        $p.Phases[0].Name | Should -Be 'Scaffold'
        @($p.Phases[0].Tasks).Count | Should -Be 2
        $p.Phases[0].Tasks[1].Name | Should -Be 'render loop'
        ($p.Phases[0].Tasks[1].Owns -join ',') | Should -Be 'src/render.ts'
        ($p.Phases[0].Tasks[1].Reads -join ',') | Should -Be 'index.html'
        @($p.Phases[1].Tasks).Count | Should -Be 0
    }
    It 'reads spec and plan safely even when they contain pipe characters (markdown tables)' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO project(slug,name,status) VALUES('p1','P1','planning');" | Out-Null
        & sqlite3 $db "UPDATE project SET spec='| col | col |', plan='phase 1' WHERE slug='p1';" | Out-Null
        $p = Get-ProjectPlan $db 'p1'
        $p.Spec | Should -Match '\| col \| col \|'
        $p.Plan | Should -Be 'phase 1'
    }
    It 'returns $null for an unknown slug' {
        $db = New-TempDb
        (Get-ProjectPlan $db 'ghost') | Should -Be $null
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `Import-Module C:\mydev\pester-modules\Pester\5.7.1\Pester.psd1 -Force; Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*Get-ProjectPlan*'`
Expected: FAIL — `Get-ProjectPlan` is undefined (the call errors / returns nothing).

- [ ] **Step 3: Add `Get-ProjectPlan` to `ledger-lib.ps1`**

Insert immediately **after** the `Get-BatchFirePlan` function's closing `}` (~line 212) and **before** `# Read-only: synthesize the hub's VALUE/impact …` (the `Get-ImpactMetrics` comment). This is a pure read: short free-text columns are pipe-joined with `replace(x,'|','/')` (the existing convention, safe because pipes in a name/goal are pathological), while the large markdown columns (`spec`/`plan`) are read as **separate raw scalar queries** so embedded pipes (markdown tables) survive intact. `q` is defined at the top of this file.

```powershell
# Read-only: the full nested project -> phases -> tasks -> targets shape (no launching, no GitHub). Returns
# $null if no such slug. The one project read engine — backs Get-PhaseFirePlan, and (later) the explorer +
# rollups. Short free-text fields are pipe-joined (| -> / , the existing convention); spec/plan are read raw.
function Get-ProjectPlan([string]$Db, [string]$Slug) {
    $s = q $Slug
    $row = (& sqlite3 -separator '|' $Db "SELECT id, slug, replace(name,'|','/'), replace(COALESCE(intent,''),'|','/'), status, repo_kind, replace(COALESCE(synopsis,''),'|','/'), COALESCE(planner_worktree,'') FROM project WHERE slug='$s';")
    if (-not $row) { return $null }
    $f = $row -split '\|', 8
    $projId = [int]$f[0]
    $spec = (& sqlite3 $Db "SELECT COALESCE(spec,'') FROM project WHERE id=$projId;") -join "`n"
    $plan = (& sqlite3 $Db "SELECT COALESCE(plan,'') FROM project WHERE id=$projId;") -join "`n"
    $phases = [System.Collections.Generic.List[object]]::new()
    foreach ($pr in @(& sqlite3 -separator '|' $Db "SELECT id, position, replace(name,'|','/'), replace(COALESCE(goal,''),'|','/'), status, replace(COALESCE(gate_note,''),'|','/') FROM phase WHERE project_id=$projId ORDER BY position;")) {
        if (-not $pr) { continue }
        $pf = $pr -split '\|', 6
        $phaseId = [int]$pf[0]
        $tasks = [System.Collections.Generic.List[object]]::new()
        foreach ($tr in @(& sqlite3 -separator '|' $Db "SELECT id, replace(name,'|','/'), track, status, COALESCE(worktree,''), COALESCE(branch,''), COALESCE(pr,'') FROM task WHERE phase_id=$phaseId ORDER BY id;")) {
            if (-not $tr) { continue }
            $tf = $tr -split '\|', 7
            $taskId = [int]$tf[0]
            $owns  = @(& sqlite3 $Db "SELECT path FROM task_target WHERE task_id=$taskId AND ownership='owns'  ORDER BY path;" | Where-Object { $_ })
            $reads = @(& sqlite3 $Db "SELECT path FROM task_target WHERE task_id=$taskId AND ownership='reads' ORDER BY path;" | Where-Object { $_ })
            $tasks.Add([pscustomobject]@{ Id = $taskId; Name = $tf[1]; Track = $tf[2]; Status = $tf[3]; Worktree = $tf[4]; Branch = $tf[5]; Pr = $tf[6]; Owns = $owns; Reads = $reads })
        }
        $phases.Add([pscustomobject]@{ Id = $phaseId; Position = [int]$pf[1]; Name = $pf[2]; Goal = $pf[3]; Status = $pf[4]; GateNote = $pf[5]; Tasks = @($tasks) })
    }
    [pscustomobject]@{ Id = $projId; Slug = $f[1]; Name = $f[2]; Intent = $f[3]; Status = $f[4]; RepoKind = $f[5]; Synopsis = $f[6]; PlannerWorktree = $f[7]; Spec = $spec; Plan = $plan; Phases = @($phases) }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*Get-ProjectPlan*'`
Expected: PASS (3 tests).

- [ ] **Step 5: Commit**

```bash
git add ledger-lib.ps1 review-coverage.Tests.ps1
git commit -m "feat(hub): Get-ProjectPlan (nested project read engine)"
```

---

## Task 2: `Get-TaskDetail` (single-task reader for `new-worktree -Task`)

**Files:**
- Modify: `ledger-lib.ps1` (insert after `Get-ProjectPlan`)
- Test: `review-coverage.Tests.ps1`

- [ ] **Step 1: Write the failing test**

Append to `review-coverage.Tests.ps1`:

```powershell
Describe 'ledger-lib Get-TaskDetail' {
    BeforeAll { . (Join-Path $PSScriptRoot 'ledger-lib.ps1') }
    It 'returns the task flattened with its phase + project + owned/read paths' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO project(slug,name,status,synopsis) VALUES('neon','Neon Snake','approved','a game');" | Out-Null
        & sqlite3 $db "INSERT INTO phase(project_id,position,name,status) VALUES(1,1,'Scaffold','gated');" | Out-Null
        & sqlite3 $db "INSERT INTO task(project_id,phase_id,name,track,status,brief) VALUES(1,1,'render loop','complex','planned','Draw the grid | tick the snake.');" | Out-Null
        & sqlite3 $db "INSERT INTO task_target(task_id,path,ownership) VALUES(1,'src/render.ts','owns'),(1,'src/game.ts','owns'),(1,'index.html','reads');" | Out-Null
        $d = Get-TaskDetail $db 1
        $d.Id | Should -Be 1
        $d.Name | Should -Be 'render loop'
        $d.Track | Should -Be 'complex'
        $d.Brief | Should -Match 'tick the snake'
        $d.PhasePosition | Should -Be 1
        $d.PhaseStatus | Should -Be 'gated'
        $d.ProjectSlug | Should -Be 'neon'
        $d.ProjectStatus | Should -Be 'approved'
        $d.ProjectSynopsis | Should -Be 'a game'
        $d.ProjectId | Should -Be 1
        ($d.Owns -join ',') | Should -Be 'src/game.ts,src/render.ts'
        ($d.Reads -join ',') | Should -Be 'index.html'
    }
    It 'returns $null for an unknown task id' {
        $db = New-TempDb
        (Get-TaskDetail $db 99) | Should -Be $null
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*Get-TaskDetail*'`
Expected: FAIL — `Get-TaskDetail` is undefined.

- [ ] **Step 3: Add `Get-TaskDetail` to `ledger-lib.ps1`**

Insert immediately **after** `Get-ProjectPlan`. Same pipe-safety rule: short fields joined with `replace`, the large `brief` read as a separate raw scalar.

```powershell
# Read-only: one task flattened with its phase + project + owned/read paths. Returns $null if no such task.
# Backs new-worktree.ps1 -Task (the gate decision + worktree naming + TASK.md), which only knows the task id.
function Get-TaskDetail([string]$Db, [int]$TaskId) {
    $row = (& sqlite3 -separator '|' $Db @"
SELECT t.id, replace(t.name,'|','/'), t.track, t.status, COALESCE(t.worktree,''), COALESCE(t.branch,''), COALESCE(t.pr,''),
       ph.id, ph.position, replace(ph.name,'|','/'), ph.status,
       p.id, p.slug, replace(p.name,'|','/'), p.status, replace(COALESCE(p.synopsis,''),'|','/')
FROM task t JOIN phase ph ON ph.id=t.phase_id JOIN project p ON p.id=t.project_id WHERE t.id=$TaskId;
"@)
    if (-not $row) { return $null }
    $f = $row -split '\|', 16
    $brief = (& sqlite3 $Db "SELECT COALESCE(brief,'') FROM task WHERE id=$TaskId;") -join "`n"
    $owns  = @(& sqlite3 $Db "SELECT path FROM task_target WHERE task_id=$TaskId AND ownership='owns'  ORDER BY path;" | Where-Object { $_ })
    $reads = @(& sqlite3 $Db "SELECT path FROM task_target WHERE task_id=$TaskId AND ownership='reads' ORDER BY path;" | Where-Object { $_ })
    [pscustomobject]@{
        Id = [int]$f[0]; Name = $f[1]; Brief = $brief; Track = $f[2]; Status = $f[3]; Worktree = $f[4]; Branch = $f[5]; Pr = $f[6]
        PhaseId = [int]$f[7]; PhasePosition = [int]$f[8]; PhaseName = $f[9]; PhaseStatus = $f[10]
        ProjectId = [int]$f[11]; ProjectSlug = $f[12]; ProjectName = $f[13]; ProjectStatus = $f[14]; ProjectSynopsis = $f[15]
        Owns = $owns; Reads = $reads
    }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*Get-TaskDetail*'`
Expected: PASS (2 tests).

- [ ] **Step 5: Commit**

```bash
git add ledger-lib.ps1 review-coverage.Tests.ps1
git commit -m "feat(hub): Get-TaskDetail (single task + ancestry read)"
```

---

## Task 3: `Get-PhaseFirePlan` (fireable tasks + collisions + gate)

**Files:**
- Modify: `ledger-lib.ps1` (insert after `Get-TaskDetail`)
- Test: `review-coverage.Tests.ps1`

- [ ] **Step 1: Write the failing test**

Append to `review-coverage.Tests.ps1`. A small `SeedProject` helper builds an approved project with a gated phase 1 (two disjoint planned tasks) so the assertions are readable:

```powershell
Describe 'ledger-lib Get-PhaseFirePlan' {
    BeforeAll {
        . (Join-Path $PSScriptRoot 'ledger-lib.ps1')
        # An approved project, phase 1 gated with two file-disjoint planned tasks (t1 owns a.ts, t2 owns b.ts).
        function SeedProject($db, $projStatus = 'approved', $ph1Status = 'gated') {
            & sqlite3 $db "INSERT INTO project(slug,name,status) VALUES('neon','Neon','$projStatus');" | Out-Null
            & sqlite3 $db "INSERT INTO phase(project_id,position,name,status) VALUES(1,1,'Scaffold','$ph1Status'),(1,2,'Play','pending');" | Out-Null
            & sqlite3 $db "INSERT INTO task(project_id,phase_id,name,status) VALUES(1,1,'a-task','planned'),(1,1,'b-task','planned');" | Out-Null
            & sqlite3 $db "INSERT INTO task_target(task_id,path,ownership) VALUES(1,'src/a.ts','owns'),(2,'src/b.ts','owns');" | Out-Null
        }
    }
    It 'resolves the current gated phase by default and lists its fireable tasks' {
        $db = New-TempDb; SeedProject $db
        $fp = Get-PhaseFirePlan $db 'neon' 0 @() @()
        $fp.Phase.Position | Should -Be 1
        @($fp.Fireable).Count | Should -Be 2
        ($fp.Fireable.Id | Sort-Object) -join ',' | Should -Be '1,2'
        $fp.Gate.Ok | Should -BeTrue
    }
    It 'includes only planned/approved tasks; skips others with a reason' {
        $db = New-TempDb; SeedProject $db
        & sqlite3 $db "UPDATE task SET status='merged' WHERE id=2;" | Out-Null
        $fp = Get-PhaseFirePlan $db 'neon' 0 @() @()
        @($fp.Fireable).Count | Should -Be 1
        $fp.Fireable[0].Id | Should -Be 1
        @($fp.Skipped).Count | Should -Be 1
        $fp.Skipped[0].Task | Should -Be 2
        $fp.Skipped[0].Reason | Should -Match 'merged'
    }
    It '-Only and -Exclude filter the fireable set' {
        $db = New-TempDb; SeedProject $db
        (Get-PhaseFirePlan $db 'neon' 0 @(1) @()).Fireable.Id | Should -Be 1
        (Get-PhaseFirePlan $db 'neon' 0 @() @(1)).Fireable.Id | Should -Be 2
    }
    It 'accepts an explicit -Position' {
        $db = New-TempDb; SeedProject $db
        $fp = Get-PhaseFirePlan $db 'neon' 2 @() @()
        $fp.Phase.Position | Should -Be 2
        @($fp.Fireable).Count | Should -Be 0
    }
    It 'flags an intra-phase owned-path collision (two fireable tasks own the same file)' {
        $db = New-TempDb; SeedProject $db
        & sqlite3 $db "UPDATE task_target SET path='src/shared.ts' WHERE task_id IN (1,2);" | Out-Null
        $fp = Get-PhaseFirePlan $db 'neon' 0 @() @()
        @($fp.Collisions).Count | Should -Be 1
        $fp.Collisions[0].Path | Should -Be 'src/shared.ts'
        ($fp.Collisions[0].Tasks | Sort-Object) -join ',' | Should -Be '1,2'
    }
    It 'a reads-only overlap is NOT a collision' {
        $db = New-TempDb; SeedProject $db
        & sqlite3 $db "INSERT INTO task_target(task_id,path,ownership) VALUES(1,'index.html','reads'),(2,'index.html','reads');" | Out-Null
        $fp = Get-PhaseFirePlan $db 'neon' 0 @() @()
        @($fp.Collisions).Count | Should -Be 0
    }
    It 'gate is not Ok when the project is not approved' {
        $db = New-TempDb; SeedProject $db 'plan-gate'
        $fp = Get-PhaseFirePlan $db 'neon' 0 @() @()
        $fp.Gate.Ok | Should -BeFalse
        $fp.Gate.ProjectApproved | Should -BeFalse
        ($fp.Gate.Reasons -join ' ') | Should -Match 'project status'
    }
    It 'gate is Ok for phase 2 once phase 1 is merged and the project is in-progress' {
        $db = New-TempDb; SeedProject $db 'in-progress' 'merged'
        & sqlite3 $db "UPDATE phase SET status='gated' WHERE position=2;" | Out-Null
        $fp = Get-PhaseFirePlan $db 'neon' 0 @() @()
        $fp.Phase.Position | Should -Be 2
        $fp.Gate.Ok | Should -BeTrue
        $fp.Gate.PriorsMerged | Should -BeTrue
    }
    It 'gate.PriorsMerged is false when an earlier phase has not merged' {
        $db = New-TempDb; SeedProject $db 'in-progress' 'active'
        & sqlite3 $db "UPDATE phase SET status='gated' WHERE position=2;" | Out-Null
        $fp = Get-PhaseFirePlan $db 'neon' 2 @() @()
        $fp.Gate.PriorsMerged | Should -BeFalse
        $fp.Gate.Ok | Should -BeFalse
    }
    It 'returns $null for an unknown project' {
        $db = New-TempDb
        (Get-PhaseFirePlan $db 'ghost' 0 @() @()) | Should -Be $null
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*Get-PhaseFirePlan*'`
Expected: FAIL — `Get-PhaseFirePlan` is undefined.

- [ ] **Step 3: Add `Get-PhaseFirePlan` to `ledger-lib.ps1`**

Insert immediately **after** `Get-TaskDetail`. It composes on top of `Get-ProjectPlan` (the one read engine), so it stays a pure in-memory transform over that shape. `-in`/`-notin` are PS7 operators. A `$Position` of 0 means "the current gated phase."

```powershell
# Read-only: for a project's target phase, its fireable tasks (status planned|approved after -Only/-Exclude),
# the advisory intra-phase owns-path collisions, and the hard gate decision. NO worktree naming (the driver
# owns that, via hub-lib Get-TaskName). $Position 0 = the current gated phase. Returns $null if no such project.
function Get-PhaseFirePlan([string]$Db, [string]$Slug, [int]$Position, [int[]]$Only, [int[]]$Exclude) {
    $proj = Get-ProjectPlan $Db $Slug
    if (-not $proj) { return $null }
    $only = @($Only | Where-Object { $_ -gt 0 })
    $excl = @($Exclude | Where-Object { $_ -gt 0 })

    # target phase: explicit position, else the lowest-position 'gated' phase
    $phase = if ($Position -gt 0) { @($proj.Phases | Where-Object { $_.Position -eq $Position })[0] }
    else { @($proj.Phases | Where-Object { $_.Status -eq 'gated' } | Sort-Object Position)[0] }

    $fireable = [System.Collections.Generic.List[object]]::new()
    $skipped = @(); $collisions = @()
    if ($phase) {
        foreach ($t in @($phase.Tasks)) {
            $drop = $null
            if ($t.Status -notin @('planned', 'approved')) { $drop = "status=$($t.Status)" }
            elseif ($only.Count -and ($only -notcontains $t.Id)) { $drop = 'not in -Only' }
            elseif ($excl.Count -and ($excl -contains $t.Id)) { $drop = 'excluded' }
            if ($drop) { $skipped += [pscustomobject]@{ Task = $t.Id; Name = $t.Name; Reason = $drop }; continue }
            $fireable.Add($t)
        }
        # advisory: two FIREABLE tasks that OWN the same path (the planner's disjointness guarantee, checked)
        $byPath = @{}
        foreach ($t in $fireable) {
            foreach ($p in @($t.Owns)) {
                if (-not $byPath.ContainsKey($p)) { $byPath[$p] = [System.Collections.Generic.List[int]]::new() }
                [void]$byPath[$p].Add([int]$t.Id)
            }
        }
        foreach ($p in ($byPath.Keys | Sort-Object)) {
            if ($byPath[$p].Count -gt 1) { $collisions += [pscustomobject]@{ Path = $p; Tasks = @($byPath[$p]) } }
        }
    }

    # gate: project approved/in-progress + target phase gated + every prior phase merged/done/skipped
    $reasons = @()
    $projOk = $proj.Status -in @('approved', 'in-progress')
    if (-not $projOk) { $reasons += "project status=$($proj.Status) (need approved)" }
    if (-not $phase) { $reasons += 'no gated/target phase' }
    elseif ($phase.Status -ne 'gated') { $reasons += "phase $($phase.Position) status=$($phase.Status) (need gated)" }
    $phaseOk = [bool]($phase -and $phase.Status -eq 'gated')
    $priorsOk = $true
    if ($phase) {
        foreach ($ph in @($proj.Phases)) {
            if ($ph.Position -lt $phase.Position -and $ph.Status -notin @('merged', 'done', 'skipped')) {
                $priorsOk = $false; $reasons += "phase $($ph.Position) not merged (status=$($ph.Status))"
            }
        }
    }
    $gate = [pscustomobject]@{ ProjectApproved = $projOk; PhaseGated = $phaseOk; PriorsMerged = $priorsOk; Ok = ($projOk -and $phaseOk -and $priorsOk); Reasons = @($reasons) }

    [pscustomobject]@{ Project = $proj; Phase = $phase; Fireable = @($fireable); Skipped = @($skipped); Collisions = @($collisions); Gate = $gate }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*Get-PhaseFirePlan*'`
Expected: PASS (10 tests).

- [ ] **Step 5: Commit**

```bash
git add ledger-lib.ps1 review-coverage.Tests.ps1
git commit -m "feat(hub): Get-PhaseFirePlan (fireable tasks + disjointness + gate)"
```

---

## Task 4: `Get-PhaseFireCommands` (splat-ready provision/register)

**Files:**
- Modify: `ledger-lib.ps1` (insert after `Get-PhaseFirePlan`)
- Test: `review-coverage.Tests.ps1`

- [ ] **Step 1: Write the failing test**

Append to `review-coverage.Tests.ps1`. This mirrors the existing `Get-BatchFirePlan` test — build fake task objects + a name map, assert the exact splat shapes (so the fire step is asserted without launching a window, spec §18):

```powershell
Describe 'ledger-lib Get-PhaseFireCommands' {
    BeforeAll { . (Join-Path $PSScriptRoot 'ledger-lib.ps1') }
    It 'builds -Task provision + -Project register splats per fireable task' {
        $tasks = @(
            [pscustomobject]@{ Id = 1; Name = 'toolchain'; Owns = @('package.json') },
            [pscustomobject]@{ Id = 2; Name = 'render loop'; Owns = @('src/render.ts') }
        )
        $names = @{ 1 = @{ Name = 'task-1-toolchain'; Branch = 'feat/task-1-toolchain' }; 2 = @{ Name = 'task-2-render-loop'; Branch = 'feat/task-2-render-loop' } }
        $c = Get-PhaseFireCommands -Tasks $tasks -NameMap $names -ProjectId 7
        @($c).Count | Should -Be 2
        $c[0].Task | Should -Be 1
        $c[0].TaskName | Should -Be 'toolchain'
        $c[0].Name | Should -Be 'task-1-toolchain'
        $c[0].Provision.Task | Should -Be 1
        $c[0].Provision.Name | Should -Be 'task-1-toolchain'
        $c[0].Provision.Install | Should -BeTrue
        $c[0].Register.Worktree | Should -Be 'task-1-toolchain'
        $c[0].Register.WType | Should -Be 'solver'
        $c[0].Register.Branch | Should -Be 'feat/task-1-toolchain'
        $c[0].Register.Project | Should -Be 7
        ($c[1].Owns -join ',') | Should -Be 'src/render.ts'
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*Get-PhaseFireCommands*'`
Expected: FAIL — `Get-PhaseFireCommands` is undefined.

- [ ] **Step 3: Add `Get-PhaseFireCommands` to `ledger-lib.ps1`**

Insert immediately **after** `Get-PhaseFirePlan`. This is the exact parallel of `Get-BatchFirePlan`: a pure function that combines fireable tasks + a caller-computed name map into the hashtables the fire loop splats to `new-worktree.ps1 -Task` and `review-coverage.ps1 register -Project`.

```powershell
# Pure: given fireable task objects + a resolved name-map (taskId -> @{Name;Branch}) + the project id, return
# per-task SPLAT-READY hashtables for new-worktree.ps1 (-Task <id>) and review-coverage.ps1 register (-Project).
# Mirrors Get-BatchFirePlan; lets the exact fire command list be asserted in tests without launching a window.
function Get-PhaseFireCommands {
    param([Parameter(Mandatory)]$Tasks, [Parameter(Mandatory)][hashtable]$NameMap, [int]$ProjectId)
    $out = [System.Collections.Generic.List[object]]::new()
    foreach ($t in @($Tasks)) {
        $nm = $NameMap[$t.Id]
        $prov = @{ Task = [int]$t.Id; Name = $nm.Name; Install = $true }
        $reg = @{ Worktree = $nm.Name; WType = 'solver'; Branch = $nm.Branch; Project = $ProjectId }
        $out.Add([pscustomobject]@{ Task = [int]$t.Id; TaskName = $t.Name; Name = $nm.Name; Branch = $nm.Branch; Owns = @($t.Owns); Provision = $prov; Register = $reg })
    }
    @($out)
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*Get-PhaseFireCommands*'`
Expected: PASS (1 test).

- [ ] **Step 5: Commit**

```bash
git add ledger-lib.ps1 review-coverage.Tests.ps1
git commit -m "feat(hub): Get-PhaseFireCommands (splat-ready fire plan)"
```

---

## Task 5: `Get-TaskName` + `Save-TaskBundle` (hub-lib)

**Files:**
- Modify: `hub-lib.ps1` (`Get-TaskName` after `Get-ClusterName` ~line 25; `Save-TaskBundle` after `Save-IssuesIndex` ~line 218)
- Test: `review-coverage.Tests.ps1`

- [ ] **Step 1: Write the failing tests**

Append to `review-coverage.Tests.ps1`. These mirror the existing `Get-ClusterName` and `Save-IssuesIndex` tests (both dot-source `hub-lib.ps1`; `ConvertTo-Slug` and `New-TempDb` are already available):

```powershell
Describe 'Get-TaskName' {
    BeforeAll { . (Join-Path $PSScriptRoot 'hub-lib.ps1') }
    It 'builds task-<id>-<slug> from the task name' {
        Get-TaskName -Id 5 -Name 'Scaffold the Vite toolchain' | Should -Be 'task-5-scaffold-the-vite-toolchain'
    }
    It 'falls back to a stable stem when the name has no word characters' {
        Get-TaskName -Id 9 -Name '///' | Should -Be 'task-9-issue'
    }
}

Describe 'Save-TaskBundle (TASK.md)' {
    BeforeAll { . (Join-Path $PSScriptRoot 'hub-lib.ps1') }
    It 'writes TASK.md with the brief, owned + read paths, and project context' {
        $dest = Join-Path $TestDrive ("wt-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Force -Path $dest | Out-Null
        $detail = [pscustomobject]@{
            Id = 3; Name = 'render loop'; Track = 'complex'
            Brief = "Draw the grid.`nTick the snake."
            PhasePosition = 1; PhaseName = 'Scaffold'
            ProjectSlug = 'neon'; ProjectName = 'Neon Snake'; ProjectSynopsis = 'a playable game'
            Owns = @('src/render.ts', 'src/game.ts'); Reads = @('index.html')
        }
        $p = Save-TaskBundle -Dest $dest -Detail $detail
        Test-Path $p | Should -BeTrue
        $txt = Get-Content $p -Raw
        $txt | Should -Match 'Task #3: render loop'
        $txt | Should -Match 'slug `neon`'
        $txt | Should -Match 'Phase: 1 - Scaffold'
        $txt | Should -Match 'src/render\.ts'
        $txt | Should -Match 'index\.html'
        $txt | Should -Match 'Tick the snake'
    }
    It 'handles a task with no brief and no paths' {
        $dest = Join-Path $TestDrive ("wt2-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Force -Path $dest | Out-Null
        $detail = [pscustomobject]@{
            Id = 4; Name = 't'; Track = 'simple'; Brief = ''
            PhasePosition = 2; PhaseName = 'P'; ProjectSlug = 'p'; ProjectName = 'P'; ProjectSynopsis = ''
            Owns = @(); Reads = @()
        }
        $p = Save-TaskBundle -Dest $dest -Detail $detail
        (Get-Content $p -Raw) | Should -Match 'no brief recorded'
    }
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*Get-TaskName*'` then `... -FullNameFilter '*Save-TaskBundle*'`
Expected: FAIL — both functions are undefined.

- [ ] **Step 3: Add `Get-TaskName` to `hub-lib.ps1`**

Insert immediately **after** the `Get-ClusterName` function (~line 25), mirroring it exactly:

```powershell
function Get-TaskName {
    # Folder/branch stem for a project task worktree: task-<id>-<slug-from-task-name>.
    param([Parameter(Mandatory)][int]$Id, [string]$Name)
    "task-$Id-$(ConvertTo-Slug $Name)"
}
```

- [ ] **Step 4: Add `Save-TaskBundle` to `hub-lib.ps1`**

Insert immediately **after** the `Save-IssuesIndex` function (~line 218), before `Copy-HubExperts`. It is pure (no `gh`, no DB, no `$HubConfig`) — it takes a `Get-TaskDetail`-shaped object and writes `TASK.md` with the same BOM-free UTF-8 writer `Save-IssuesIndex` uses:

```powershell
function Save-TaskBundle {
    <# Write TASK.md into $Dest for a project task: the brief + owned/read paths + project/phase context, so the
       brief is force-includable via @TASK.md (the task's equivalent of a solver's ISSUE.md). Pure (no gh / no DB
       / no $HubConfig) so it is unit-testable. $Detail is a Get-TaskDetail object. Returns the path. #>
    param([Parameter(Mandatory)][string]$Dest, [Parameter(Mandatory)][object]$Detail)
    $nl = [Environment]::NewLine
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add("# Task #$($Detail.Id): $($Detail.Name)")
    $lines.Add("")
    $lines.Add("- Project: $($Detail.ProjectName)  (slug ``$($Detail.ProjectSlug)``)")
    $lines.Add("- Phase: $($Detail.PhasePosition) - $($Detail.PhaseName)")
    $lines.Add("- Track: $($Detail.Track)")
    if ($Detail.ProjectSynopsis) { $lines.Add("- Project synopsis: $($Detail.ProjectSynopsis)") }
    $lines.Add("")
    $lines.Add("> Local brief written by the worktree hub from the ledger. Git-excluded; safe to read, do not commit.")
    $lines.Add("")
    if (@($Detail.Owns).Count) {
        $lines.Add("## You OWN these files (edit only these; a sibling task owns the rest of the phase)")
        $lines.Add("")
        foreach ($p in $Detail.Owns) { $lines.Add("- ``$p``") }
        $lines.Add("")
    }
    if (@($Detail.Reads).Count) {
        $lines.Add("## Shared / read-only (reconciled at assembly - do not claim ownership)")
        $lines.Add("")
        foreach ($p in $Detail.Reads) { $lines.Add("- ``$p``") }
        $lines.Add("")
    }
    $lines.Add("## Brief")
    $lines.Add("")
    $lines.Add($(if ($Detail.Brief) { $Detail.Brief } else { '(no brief recorded)' }))
    $lines.Add("")
    $taskMd = Join-Path $Dest "TASK.md"
    [System.IO.File]::WriteAllText($taskMd, ($lines -join $nl), (New-Object System.Text.UTF8Encoding($false)))
    return $taskMd
}
```

- [ ] **Step 5: Run the tests to verify they pass**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*Get-TaskName*'` then `... -FullNameFilter '*Save-TaskBundle*'`
Expected: PASS (2 + 2 tests).

- [ ] **Step 6: Commit**

```bash
git add hub-lib.ps1 review-coverage.Tests.ps1
git commit -m "feat(hub): Get-TaskName + Save-TaskBundle (task worktree naming + TASK.md)"
```

---

## Task 6: `new-worktree.ps1 -Task` mode

**Files:**
- Modify: `new-worktree.ps1` (six small, anchored edits — see below)
- Test: `review-coverage.Tests.ps1` (a parse guard only)

**Why no execution unit test:** `new-worktree.ps1` dot-sources `hub-config.ps1` at load and then runs real `git worktree add`, so it cannot execute against a temp DB with no hub config — exactly like its `-Issue` mode, which also has no unit test. Its correctness rests on the **already-tested** helpers it wires (`Get-TaskDetail` Task 2, `Get-TaskName` + `Save-TaskBundle` Task 5) plus a **syntax-parse guard** (below) and code review. This matches the batch lane precedent (only `Get-*` helpers + `new-batch` preview are unit-tested; `new-worktree.ps1` provisioning is integration).

- [ ] **Step 1: Write the failing test (parse guard)**

Append to `review-coverage.Tests.ps1`:

```powershell
Describe 'new-worktree.ps1 -Task (parse guard; execution is integration-only)' {
    It 'new-worktree.ps1 parses with no syntax errors after the -Task edits' {
        $p = $script:rc.Replace('review-coverage.ps1', 'new-worktree.ps1')
        $errs = $null
        [System.Management.Automation.Language.Parser]::ParseFile($p, [ref]$null, [ref]$errs) | Out-Null
        @($errs).Count | Should -Be 0
    }
    It 'declares a -Task parameter and a Get-TaskDetail call' {
        $p = $script:rc.Replace('review-coverage.ps1', 'new-worktree.ps1')
        $src = Get-Content $p -Raw
        $src | Should -Match '\[int\]\$Task'
        $src | Should -Match 'Get-TaskDetail'
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*new-worktree.ps1 -Task*'`
Expected: FAIL — the second test fails (`-Task` / `Get-TaskDetail` not present yet). The parse test passes trivially (the file already parses).

- [ ] **Step 3a: Add the `-Task` param**

In the `param(…)` block, after the `[switch]$SkipReview` line (currently the last param, ~line 31), add a comma to that line and a new param:

```powershell
    [switch]$SkipReview,                # bypass the ledger review gate (emergencies only)
    [int]$Task = 0                      # project task id -> provisions a task worktree (TASK.md + ledger gate/stamp)
```

- [ ] **Step 3b: Dot-source `ledger-lib.ps1`**

After the existing `. (Join-Path $Hub 'hub-lib.ps1')` (~line 36), add:

```powershell
. (Join-Path $Hub 'ledger-lib.ps1')   # Get-TaskDetail (project-task provisioning)
```

- [ ] **Step 3c: Task resolution + name + gate (place BEFORE the `-not $Name` check)**

Immediately **after** the issue-name-derivation block that ends at line 71 (the block `if ($Issue -gt 0 -and -not $Name) { … Write-Host "==> Issue #$Issue -> worktree '$Name'" … }`) and **before** line 73 (`if (-not $Name) { throw "Provide -Name <folder> or -Issue <number>." }`), insert:

```powershell
# --- project-task mode: resolve the task from the ledger, derive the name, gate on project+phase state ---
$isTask = $Task -gt 0
if ($isTask -and ($Issue -gt 0 -or $isGrouped)) { throw "Pass either -Task (project task) or -Issue/-Issues, not both." }
$taskDetail = $null
if ($isTask) {
    $covDb = Join-Path $Hub '.review\coverage.db'
    if (-not (Test-Path $covDb)) { throw "Ledger DB not found: $covDb  (run .\review-coverage.ps1 init first)." }
    $taskDetail = Get-TaskDetail $covDb $Task
    if (-not $taskDetail) { throw "No task #$Task in the ledger. Inspect with: .\review-coverage.ps1 project show -Slug <project>" }
    if (-not $Name) {
        $Name = Get-TaskName -Id $Task -Name $taskDetail.Name
        Write-Host "==> Task #$Task -> worktree '$Name'" -ForegroundColor Cyan
    }
    if (-not $SkipReview) {
        $projOk = $taskDetail.ProjectStatus -in @('approved', 'in-progress')
        $phaseOk = $taskDetail.PhaseStatus -in @('gated', 'active')
        if (-not ($projOk -and $phaseOk)) {
            throw @"
Task #$Task is not fireable: project '$($taskDetail.ProjectSlug)' is '$($taskDetail.ProjectStatus)', phase $($taskDetail.PhasePosition) is '$($taskDetail.PhaseStatus)'.
A task worktree needs the project approved/in-progress AND its phase gated/active. From the hub root:
    .\review-coverage.ps1 project show -Slug $($taskDetail.ProjectSlug)
    .\review-coverage.ps1 project approve -Slug $($taskDetail.ProjectSlug)   # if it is at plan-gate
    .\fire-phase.ps1 -Project $($taskDetail.ProjectSlug)                      # the normal fire path
...or pass -SkipReview to bypass the gate (emergencies only).
"@
        }
    }
}
```

Also update the `-not $Name` throw on line 73 to mention `-Task`:

```powershell
if (-not $Name) { throw "Provide -Name <folder>, -Issue <number>, or -Task <id>." }
```

- [ ] **Step 3d: Branch naming for a task (`feat/…`)**

In the new-branch resolution (~line 142), add a `-Task` arm so a task branch is `feat/task-<id>-<slug>`:

```powershell
    $br = if ($Branch) { $Branch } elseif ($Issue -gt 0 -or $isGrouped) { "fix/$Name" } elseif ($isTask) { "feat/$Name" } else { "feature/$([regex]::Replace($Name, '^agent-', ''))" }
```

- [ ] **Step 3e: Write `TASK.md` (after the WORKTREE.md copy block)**

Immediately **after** the `# --- gated-track planning docs …` `Add-HubExclude … '/SPEC.md','/PLAN.md'` line (~line 219), insert:

```powershell
# --- task brief: write TASK.md from the ledger (git-excluded; force-included via @TASK.md) ---
if ($isTask -and $taskDetail) {
    Save-TaskBundle -Dest $WtPath -Detail $taskDetail | Out-Null
    Add-HubExclude -CommonGitDir (Join-Path $Hub '.bare') -Patterns @('/TASK.md')
    Write-Host "==> TASK.md written (git-excluded; @-mention it in the seed prompt)" -ForegroundColor Green
}
```

- [ ] **Step 3f: Stamp the task row + print the register hint**

Immediately **before** the final `Write-Host ""` / `Write-Host "Worktree ready: …"` block (~line 251), insert the ledger stamp:

```powershell
# --- ledger: mark the task in-progress and record its worktree/branch ---
if ($isTask) {
    $rc = Join-Path $Hub 'review-coverage.ps1'
    & $rc task set -Id $Task -Status in-progress -Worktree $Name -Branch $br | Out-Null
    Write-Host "==> ledger: task #$Task -> in-progress (worktree $Name)" -ForegroundColor Green
}
```

Then, in the final "Next" hints block (after the `if ($isGrouped) { … }` block, ~line 264), add a task register hint:

```powershell
if ($isTask -and $taskDetail) {
    Write-Host "Register on the monitor:" -ForegroundColor Green
    Write-Host "    & `"$Hub\review-coverage.ps1`" register -Worktree $Name -WType solver -Project $($taskDetail.ProjectId) -Branch $br" -ForegroundColor Green
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*new-worktree.ps1 -Task*'`
Expected: PASS (2 tests) — the file parses and declares `-Task` + `Get-TaskDetail`.

- [ ] **Step 5: Commit**

```bash
git add new-worktree.ps1 review-coverage.Tests.ps1
git commit -m "feat(hub): new-worktree.ps1 -Task mode (ledger gate + TASK.md + task stamp)"
```

---

## Task 7: `fire-phase.ps1` — preview (default, read-only)

**Files:**
- Create: `fire-phase.ps1`
- Test: `review-coverage.Tests.ps1`

This delivers a complete, read-only previewer, structured exactly like `new-batch.ps1` (dot-source config with a test-tolerant `try/catch`, resolve `$db`, compose, render, `return` before any fire). The full param block (including `-Fire`/`-Yes`/…) ships now so the file is stable; the fire block below the `if (-not $Fire) { return }` guard is added in **Task 8**.

- [ ] **Step 1: Write the failing test**

Append to `review-coverage.Tests.ps1`. This mirrors the `new-batch preview (read-only)` block — run the script against a temp DB, assert the rendered lines and that the ledger is untouched:

```powershell
Describe 'fire-phase preview (read-only)' {
    BeforeAll {
        $script:fp = $PSCommandPath.Replace('review-coverage.Tests.ps1', 'fire-phase.ps1')
        function SeedFire($db, $projStatus = 'approved', $ph1 = 'gated') {
            & sqlite3 $db "INSERT INTO project(slug,name,status) VALUES('neon','Neon Snake','$projStatus');" | Out-Null
            & sqlite3 $db "INSERT INTO phase(project_id,position,name,status) VALUES(1,1,'Scaffold','$ph1');" | Out-Null
            & sqlite3 $db "INSERT INTO task(project_id,phase_id,name,status) VALUES(1,1,'toolchain','planned'),(1,1,'render loop','planned');" | Out-Null
            & sqlite3 $db "INSERT INTO task_target(task_id,path,ownership) VALUES(1,'package.json','owns'),(2,'src/render.ts','owns');" | Out-Null
        }
    }
    It 'previews the phase wave without provisioning or mutating the ledger' {
        $db = New-TempDb; SeedFire $db
        $sig = "SELECT (SELECT count(*) FROM worktree)||'/'||(SELECT count(*) FROM activity)||'/'||(SELECT count(*) FROM task WHERE status='in-progress');"
        $before = & sqlite3 $db $sig
        $out = (& $script:fp -Project 'neon' -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'fire-phase'
        $out | Should -Match 'neon'
        $out | Should -Match 'toolchain'
        $out | Should -Match 'render loop'
        $out | Should -Match 'task-1-toolchain'
        $out | Should -Match 'clear to fire'
        $out | Should -Match 'preview only'
        (& sqlite3 $db $sig) | Should -Be $before
    }
    It '-Only narrows the previewed wave' {
        $db = New-TempDb; SeedFire $db
        $out = (& $script:fp -Project 'neon' -Only 1 -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'toolchain'
        $out | Should -Not -Match 'render loop'
    }
    It 'shows an advisory collision when two tasks own the same path' {
        $db = New-TempDb; SeedFire $db
        & sqlite3 $db "UPDATE task_target SET path='src/shared.ts' WHERE task_id IN (1,2);" | Out-Null
        $out = (& $script:fp -Project 'neon' -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'collision'
        $out | Should -Match 'src/shared\.ts'
    }
    It 'shows the gate reason when the project is not approved' {
        $db = New-TempDb; SeedFire $db 'plan-gate'
        $out = (& $script:fp -Project 'neon' -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'not clear to fire'
        $out | Should -Match 'project status'
    }
    It 'throws for an unknown project' {
        $db = New-TempDb
        { & $script:fp -Project 'ghost' -DbPath $db 6>$null } | Should -Throw
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*fire-phase preview*'`
Expected: FAIL — `fire-phase.ps1` does not exist yet.

- [ ] **Step 3: Create `fire-phase.ps1`**

Write this exact content (mirrors `new-batch.ps1`'s config/dot-source/`$db`-resolution and colored preview):

```powershell
<#
.SYNOPSIS
    Fire a project PHASE: turn a phase's ledger-staged tasks into live worktrees (one worktree per task).
.DESCRIPTION
    Default run = read-only PREVIEW (no writes, no windows) — safe for the orchestrator to run and show.
    Edit the wave with -Only / -Exclude / -Phase, then -Fire to launch. Each fireable task (status planned|
    approved in the target phase) becomes one worktree via new-worktree.ps1 -Task, registered with -Project.
    Delegates provisioning to new-worktree.ps1 and ledger writes to review-coverage.ps1 (the batch-lane split).
.EXAMPLE
    .\fire-phase.ps1 -Project neon-snake                 # preview the current gated phase
    .\fire-phase.ps1 -Project neon-snake -Phase 2        # preview a specific phase
    .\fire-phase.ps1 -Project neon-snake -Fire -Yes      # provision + launch the phase's task worktrees
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Project,   # project slug
    [int]$Phase = 0,                           # target phase POSITION (0 = the current gated phase)
    [int[]]$Only, [int[]]$Exclude,             # edit the wave: restrict to / drop these task ids
    [switch]$Fire,                             # provision + launch (default = preview only)
    [switch]$Yes,                              # skip the interactive confirm (scripted fire)
    [switch]$NoLaunch,                         # provision + register but do not open windows
    [switch]$SkipReview,                       # bypass the project-approval gate (emergencies only)
    [switch]$Force,                            # override the phase-ordering + collision gates (emergencies only)
    [string]$Repo, [string]$DbPath
)
$ErrorActionPreference = 'Stop'
try { . (Join-Path $PSScriptRoot 'hub-config.ps1') } catch { $Hub = $PSScriptRoot; $HubConfig = $null }
. (Join-Path $PSScriptRoot 'ledger-lib.ps1')   # Get-ProjectPlan, Get-PhaseFirePlan, Get-PhaseFireCommands
. (Join-Path $PSScriptRoot 'hub-lib.ps1')       # Get-TaskName
if (-not $Repo -and $HubConfig) { $Repo = $HubConfig.repo }
$db = if ($DbPath) { $DbPath } else { Join-Path $Hub '.review\coverage.db' }
if (-not (Test-Path $db)) { throw "ledger DB not found: $db  (run review-coverage.ps1 init first)" }

# ---- compose the phase wave (read-only) ----
$plan = Get-PhaseFirePlan $db $Project $Phase $Only $Exclude
if (-not $plan) { throw "no project with slug '$Project' (list with: review-coverage.ps1 project list)." }
$proj = $plan.Project; $phase = $plan.Phase
$phLabel = if ($phase) { "phase $($phase.Position) '$($phase.Name)' [$($phase.Status)]" } else { '(no gated/target phase)' }

# name each fireable task the same way the fire step will (so preview == fire)
function Resolve-TaskName($t) { $n = Get-TaskName -Id $t.Id -Name $t.Name; [pscustomobject]@{ Name = $n; Branch = "feat/$n" } }

# ---- preview ----
Write-Host "=== fire-phase: $($proj.Slug) - $phLabel ===" -ForegroundColor Cyan
Write-Host ("    project '{0}' [{1}]  -  {2} fireable task(s)" -f $proj.Name, $proj.Status, @($plan.Fireable).Count) -ForegroundColor DarkGray
if (-not @($plan.Fireable).Count) { Write-Host "  no fireable tasks (planned/approved) in this phase." -ForegroundColor Yellow }
foreach ($t in @($plan.Fireable)) {
    $nm = Resolve-TaskName $t
    Write-Host ("  [t{0}] {1}  ({2})  worktree {3}  branch {4}" -f $t.Id, $t.Name, $t.Track, $nm.Name, $nm.Branch) -ForegroundColor Green
    if (@($t.Owns).Count) { Write-Host ("       owns: {0}" -f ($t.Owns -join ', ')) -ForegroundColor DarkGray }
    if (@($t.Reads).Count) { Write-Host ("       reads: {0}" -f ($t.Reads -join ', ')) -ForegroundColor DarkGray }
}
if (@($plan.Skipped).Count) {
    Write-Host "`n-- skipped (not fireable) --" -ForegroundColor DarkYellow
    foreach ($s in $plan.Skipped) { Write-Host ("   t{0} {1}  ({2})" -f $s.Task, $s.Name, $s.Reason) -ForegroundColor DarkYellow }
}
if (@($plan.Collisions).Count) {
    Write-Host "`n-- ADVISORY: intra-phase owned-path collision(s) (the planner should make tasks disjoint) --" -ForegroundColor Red
    foreach ($c in $plan.Collisions) { Write-Host ("   {0}  <- tasks {1}" -f $c.Path, ($c.Tasks -join ', ')) -ForegroundColor Red }
}
if ($plan.Gate.Ok) { Write-Host "`n-- GATE: clear to fire --" -ForegroundColor Green }
else {
    Write-Host "`n-- GATE: not clear to fire --" -ForegroundColor Yellow
    foreach ($r in $plan.Gate.Reasons) { Write-Host "   - $r" -ForegroundColor Yellow }
}
Write-Host ""
if (-not $Fire) {
    Write-Host "(preview only - nothing provisioned. Re-run with -Fire to launch; -Only/-Exclude/-Phase to edit.)" -ForegroundColor Cyan
    return
}
# (fire block added in Task 8)
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*fire-phase preview*'`
Expected: PASS (5 tests).

- [ ] **Step 5: Commit**

```bash
git add fire-phase.ps1 review-coverage.Tests.ps1
git commit -m "feat(hub): fire-phase.ps1 preview (read-only phase wave)"
```

---

## Task 8: `fire-phase.ps1` — fire (guarded provision + launch)

**Files:**
- Modify: `fire-phase.ps1` (add the fire block + a `New-TaskSeedPrompt` helper)
- Test: `review-coverage.Tests.ps1`

Only the **guards** are unit-testable (they throw before touching `new-worktree.ps1`/git): empty wave, gate-fail, and non-interactive-without-`-Yes`. A successful fire calls `new-worktree.ps1` (needs hub config + a real repo) so it stays integration-level — exactly the `new-batch fire guards` precedent.

- [ ] **Step 1: Write the failing test**

Append to `review-coverage.Tests.ps1`:

```powershell
Describe 'fire-phase fire guards' {
    BeforeAll {
        $script:fp = $PSCommandPath.Replace('review-coverage.Tests.ps1', 'fire-phase.ps1')
        function SeedFireG($db, $projStatus = 'approved', $ph1 = 'gated') {
            & sqlite3 $db "INSERT INTO project(slug,name,status) VALUES('neon','Neon Snake','$projStatus');" | Out-Null
            & sqlite3 $db "INSERT INTO phase(project_id,position,name,status) VALUES(1,1,'Scaffold','$ph1');" | Out-Null
            & sqlite3 $db "INSERT INTO task(project_id,phase_id,name,status) VALUES(1,1,'toolchain','planned');" | Out-Null
            & sqlite3 $db "INSERT INTO task_target(task_id,path,ownership) VALUES(1,'package.json','owns');" | Out-Null
        }
    }
    It 'with -Yes on a phase with no fireable tasks: throws and provisions nothing' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO project(slug,name,status) VALUES('neon','Neon','approved');" | Out-Null
        & sqlite3 $db "INSERT INTO phase(project_id,position,name,status) VALUES(1,1,'Scaffold','gated');" | Out-Null
        { & $script:fp -Project 'neon' -Fire -Yes -DbPath $db 6>$null } | Should -Throw -ExpectedMessage '*nothing to fire*'
        (& sqlite3 $db "SELECT count(*) FROM worktree;") | Should -Be '0'
    }
    It 'with -Yes when the project is not approved: throws at the gate and provisions nothing' {
        $db = New-TempDb; SeedFireG $db 'plan-gate'
        { & $script:fp -Project 'neon' -Fire -Yes -DbPath $db 6>$null } | Should -Throw
        (& sqlite3 $db "SELECT count(*) FROM worktree;") | Should -Be '0'
        (& sqlite3 $db "SELECT status FROM phase WHERE position=1;") | Should -Be 'gated'
    }
    It 'refuses -Fire without -Yes in a non-interactive session' {
        $db = New-TempDb; SeedFireG $db
        { & $script:fp -Project 'neon' -Fire -DbPath $db 6>$null } | Should -Throw -ExpectedMessage '*non-interactive*'
    }
    It 'with a collision and no -Force: throws and provisions nothing' {
        $db = New-TempDb; SeedFireG $db
        & sqlite3 $db "INSERT INTO task(project_id,phase_id,name,status) VALUES(1,1,'other','planned');" | Out-Null
        & sqlite3 $db "INSERT INTO task_target(task_id,path,ownership) VALUES(2,'package.json','owns');" | Out-Null
        { & $script:fp -Project 'neon' -Fire -Yes -DbPath $db 6>$null } | Should -Throw -ExpectedMessage '*collision*'
        (& sqlite3 $db "SELECT count(*) FROM worktree;") | Should -Be '0'
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*fire-phase fire guards*'`
Expected: FAIL — the fire block does not exist, so `-Fire` falls off the end of the script (returns without throwing); the `Should -Throw` assertions fail.

- [ ] **Step 3: Replace the placeholder with the fire block + seed-prompt helper**

In `fire-phase.ps1`, first add the `New-TaskSeedPrompt` helper immediately **before** the `# ---- preview ----` header (next to `Resolve-TaskName`):

```powershell
# The canonical task-solver seed prompt (spec §12): @-mentions WORKTREE.md + TASK.md, names the owned files,
# and points at the ledger for the full design. Built here because the launcher needs it (docs land in M3).
function New-TaskSeedPrompt($Cmd, $Proj, $PhasePos, $Repo, $Hub, $DefaultBranch) {
    $owns = if (@($Cmd.Owns).Count) { ($Cmd.Owns -join ', ') } else { '(see TASK.md)' }
    return @"
@WORKTREE.md
@TASK.md

You are the autonomous task-solver for TASK #$($Cmd.Task) "$($Cmd.TaskName)" - project "$($Proj.Name)" (slug $($Proj.Slug)), phase $PhasePos (repo $Repo).
Worktree: $($Cmd.Name)   Branch: $($Cmd.Branch)

WORKTREE.md is your operating manual; TASK.md is your brief (both force-included above). You OWN exactly these
files: $owns. Do NOT edit files owned by a sibling task in this phase. The full project design is in the ledger:
    & "$Hub\review-coverage.ps1" project plan -Slug $($Proj.Slug)

Implement per repo conventions - research the root cause, follow existing patterns, write clean maintainable
code, and surface problems honestly; never paper over failures. Prove it works with a test that fails without
your change and passes with it. Then run the STAGE-TWO pre-PR output-review gate (WORKTREE.md 6b): get an
independent hub-reviewer review of your diff, resolve what it raises, and re-verify.

Open a PR (base $DefaultBranch); do NOT merge. Record progress on the ledger:
    & "$Hub\review-coverage.ps1" task set -Id $($Cmd.Task) -Status pr-open -Pr <PR#>
    & "$Hub\review-coverage.ps1" progress -Worktree $($Cmd.Name) -Status pr-open -Pr <PR#>
Finish with a completion report (format-report.ps1) and record any out-of-scope finds via recommend.

Begin.
"@
}
```

Then replace the trailing `# (fire block added in Task 8)` line with:

```powershell
# ==== FIRE ====
if (-not @($plan.Fireable).Count) { throw "nothing to fire (no fireable tasks in $($proj.Slug) $phLabel)." }
if (-not $Yes) {
    if (-not [Environment]::UserInteractive) { throw "non-interactive: pass -Yes to fire $(@($plan.Fireable).Count) task(s) for $($proj.Slug)." }
    if ((Read-Host "Fire $(@($plan.Fireable).Count) task(s) for $($proj.Slug) $phLabel? [y/N]") -ne 'y') { Write-Host "aborted." -ForegroundColor Yellow; return }
}

# hard gate: project approval (override -SkipReview), phase ordering + collisions (override -Force)
if (-not $plan.Gate.ProjectApproved -and -not $SkipReview) {
    throw "project '$($proj.Slug)' is '$($proj.Status)', not approved. Run: review-coverage.ps1 project approve -Slug $($proj.Slug)  (or pass -SkipReview)."
}
if ((-not $plan.Gate.PhaseGated -or -not $plan.Gate.PriorsMerged) -and -not $Force) {
    throw "phase gate not clear: $($plan.Gate.Reasons -join '; '). Merge + advance prior phases first, or pass -Force."
}
if (@($plan.Collisions).Count -and -not $Force) {
    $cl = ($plan.Collisions | ForEach-Object { "$($_.Path) [tasks $($_.Tasks -join ',')]" }) -join '; '
    throw "intra-phase owned-path collision(s): $cl. The planner must make the tasks file-disjoint, or pass -Force."
}

$rc = Join-Path $Hub 'review-coverage.ps1'
$nw = Join-Path $Hub 'new-worktree.ps1'
$launchersDir = Join-Path $Hub '.launchers'
if (-not (Test-Path $launchersDir)) { New-Item -ItemType Directory -Force -Path $launchersDir | Out-Null }
$flags = if (Get-Command Get-LaunchFlags -ErrorAction SilentlyContinue) { Get-LaunchFlags } else { '--permission-mode auto --effort max' }
$defaultBranch = if ($HubConfig) { $HubConfig.defaultBranch } else { 'main' }

# resolve names + build the splat-ready fire plan (asserted in tests via Get-PhaseFireCommands)
$nameMap = @{}; foreach ($t in @($plan.Fireable)) { $r = Resolve-TaskName $t; $nameMap[$t.Id] = @{ Name = $r.Name; Branch = $r.Branch } }
$cmds = Get-PhaseFireCommands -Tasks @($plan.Fireable) -NameMap $nameMap -ProjectId $proj.Id

$fired = 0
foreach ($c in $cmds) {
    Write-Host "`n>>> task t$($c.Task)  $($c.TaskName)  ->  $($c.Name)" -ForegroundColor Cyan
    $prov = $c.Provision.Clone(); if ($SkipReview) { $prov.SkipReview = $true }
    & $nw @prov
    if ($LASTEXITCODE) { Write-Host "  provisioning FAILED - skipping t$($c.Task)." -ForegroundColor Red; continue }
    $reg = $c.Register
    & $rc register @reg | Out-Null
    # seed prompt + launcher (BOM-free per Lessons; title/name/prompt live INSIDE the launcher)
    $tab = "t$($c.Task) $($proj.Slug)"
    $promptBody = New-TaskSeedPrompt -Cmd $c -Proj $proj -PhasePos $phase.Position -Repo $Repo -Hub $Hub -DefaultBranch $defaultBranch
    $wtPath = Join-Path $Hub $c.Name
    $launcherPath = Join-Path $launchersDir "$($c.Name).ps1"
    $launcherContent = @"
# fire-phase launcher for '$($c.Name)' (project $($proj.Slug), phase $($phase.Position)) - generated by fire-phase.ps1. Re-runnable.
`$Host.UI.RawUI.WindowTitle = '$tab'
Set-Location '$wtPath'
`$prompt = @'
$promptBody
'@
& "$Hub\claude-launch.ps1" $flags --name '$tab' `$prompt
"@
    [System.IO.File]::WriteAllText($launcherPath, $launcherContent, (New-Object System.Text.UTF8Encoding($false)))
    if ($NoLaunch) { Write-Host "  (-NoLaunch) launcher: $launcherPath" -ForegroundColor DarkGray }
    else { Start-Process -FilePath 'pwsh' -ArgumentList '-NoExit', '-File', $launcherPath | Out-Null; Write-Host "  launched '$tab'." -ForegroundColor Green }
    $fired++
}

# transitions: phase -> active, project -> in-progress (only when something actually fired)
if ($fired -gt 0) {
    & $rc phase set -Id $phase.Id -Status active | Out-Null
    & $rc project set -Slug $proj.Slug -Status in-progress | Out-Null
}
Write-Host "`n=== fired $fired/$(@($plan.Fireable).Count) task(s) for $($proj.Slug) phase $($phase.Position) ===" -ForegroundColor Green
Write-Host "watch:            & `"$Hub\review-coverage.ps1`" monitor" -ForegroundColor DarkGray
Write-Host "at each task PR:   & `"$Hub\review-coverage.ps1`" task set -Id <t> -Status merged" -ForegroundColor DarkGray
Write-Host "when phase done:   & `"$Hub\review-coverage.ps1`" phase set -Id $($phase.Id) -Status merged ; phase advance -Slug $($proj.Slug)" -ForegroundColor DarkGray
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*fire-phase fire guards*'`
Expected: PASS (4 tests).

- [ ] **Step 5: Run the WHOLE suite for a no-regression check**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed`
Expected: PASS — every new M2 `Describe` passes **and every pre-existing Describe (M1 + earlier) still passes** (no regression from the `ledger-lib.ps1` / `hub-lib.ps1` / `new-worktree.ps1` edits).

- [ ] **Step 6: Commit**

```bash
git add fire-phase.ps1 review-coverage.Tests.ps1
git commit -m "feat(hub): fire-phase.ps1 fire (guarded provision + register + launch)"
```

---

## Self-review (done while writing — verify before executing)

**Spec coverage (Milestone 2 scope):**
- §6 `Get-ProjectPlan` → Task 1. ✅
- §6 `Get-PhaseFirePlan` (fire command list + disjointness check + gate) → Tasks 3 (plan + disjointness + gate) + 4 (the splat command list), plus `Get-TaskDetail` (Task 2) for the single-task read `new-worktree -Task` needs. ✅ (split documented below)
- §8 `new-worktree.ps1 -Task` (name/branch, `TASK.md`, project/phase gate, `task→in-progress`) → Task 6, backed by `Get-TaskName`/`Save-TaskBundle` (Task 5) + `Get-TaskDetail` (Task 2). ✅
- §9 `fire-phase.ps1` preview (resolve phase → list tasks/paths → disjointness warning → worktree names; read-only) → Task 7. ✅
- §10 `fire-phase.ps1` fire (per task: `new-worktree -Task` + `register -Project` + windowed launch; phase→active, project→in-progress) → Task 8. ✅
- §12 task-solver seed prompt (the launcher must emit it) → Task 8 `New-TaskSeedPrompt`. ✅
- §18 tests: schema/migration + CRUD + gates were **M1**; M2 adds the fire-plan/disjointness/gate assertions (Task 3), the exact command list "without launching a window" (Task 4), `new-worktree -Task` pure bits (Tasks 2/5 helpers + Task 6 parse guard), and the driver preview + fire guards (Tasks 7/8). ✅
- Out of M2 (deferred, documented in **Scope & roadmap**): §7 `new-project.ps1`, §11 planner prompt, §13 runbook (M3); §14 `-NewRepo` (M4); §15–17 monitor/explorer/dashboard/digest (M5). ✅

**Deliberate deviation from the spec (documented in Scope & roadmap):** the spec's single `Get-PhaseFirePlan` (that "computes each task's worktree name + branch … Returns splat-ready Provision/Register hashtables") is split into a **name-agnostic** `Get-PhaseFirePlan` (read + filter + disjointness + gate) and `Get-PhaseFireCommands` (splats from a caller-supplied name map). This mirrors the proven `Get-IssueClusterPlan`/`ConvertTo-BatchSets` → `Get-BatchFirePlan` split, keeps `ledger-lib.ps1` free of the `ConvertTo-Slug` dependency (naming stays in `hub-lib.ps1`), and keeps each half independently testable.

**Known gotchas encoded (from reading the codebase):**
- **Pipe-split safety** — `sqlite3 -separator '|'` corrupts rows whose fields contain `|` (esp. markdown tables in `spec`/`plan`/`brief`). Every reader (Tasks 1, 2) pipe-joins only **short** fields (with the existing `replace(x,'|','/')` convention) and reads `spec`/`plan`/`brief` as **separate raw scalar queries** (`-join "`n"` to preserve newlines). A test asserts a pipe-bearing spec round-trips (Task 1). ✅
- **`q` availability** — `Get-ProjectPlan`/`Get-PhaseFirePlan` call `q` (SQL-escaper); `q` is defined at the top of `ledger-lib.ps1`, so it is in scope wherever these functions live (and wherever the file is dot-sourced). ✅
- **`ConvertTo-Slug` availability** — `Get-TaskName` calls it; both live in `hub-lib.ps1`. `fire-phase.ps1` dot-sources `hub-lib.ps1`; `new-worktree.ps1` already does. ✅
- **`-in`/`-notin`** are PS7 operators used for status-set checks (Tasks 3, 6) — fine on this machine's pwsh 7. ✅
- **Empty-array indexing** — `@(… | Where-Object {…})[0]` yields `$null` when no match (Task 3 phase resolution); `[bool]($phase -and …)` guards the null (Task 3 gate). ✅
- **`new-worktree.ps1` can't run headless in tests** (dot-sources `hub-config.ps1`, then real `git`), so Task 6 has a **parse guard + content assertion** only (batch-lane precedent); its logic is covered by the tested helpers it wires. ✅
- **Driver test-tolerance** — `fire-phase.ps1` uses the `new-batch.ps1` `try { . hub-config.ps1 } catch { $Hub = $PSScriptRoot; $HubConfig = $null }` pattern + `-DbPath`, so preview + the fire **guards** run against a temp DB with no config. The successful-fire path (calls `new-worktree.ps1`/git) is not unit-tested (matches `new-batch fire guards`). ✅
- **Splat a hashtable, not an array** — the fire loop does `$reg = $c.Register; & $rc register @reg` (Task 8), never `@($c.Register)`. ✅
- **Launcher spacing rule** — title/`--name`/prompt live **inside** the generated `.launchers\*.ps1`; `Start-Process pwsh -ArgumentList '-NoExit','-File',$launcher` only (Task 8), copied verbatim from `new-batch.ps1`. BOM-free UTF-8 writer. ✅
- **Gate accepts `in-progress`** — once phase 1 fires, the project is `in-progress`; phase 2's gate must still pass, so both `new-worktree -Task` (Task 6) and `Get-PhaseFirePlan` (Task 3) treat `approved` **and** `in-progress` as approved. A test covers phase-2 firing (Task 3). ✅
- **Reads-overlap is not a collision** — the disjointness check keys only on `owns` paths; a test asserts a shared `reads` path does not collide (Task 3). ✅

**Type/name consistency across tasks:**
- Task shape is uniform: `Get-ProjectPlan`'s per-task object and `Get-TaskDetail` share `Id/Name/Track/Status/Worktree/Branch/Pr/Owns/Reads`; `Get-TaskDetail` adds the flattened `Phase*`/`Project*` fields; `Save-TaskBundle` (Task 5) consumes exactly those `Project*`/`Phase*`/`Owns`/`Reads`/`Brief` fields; the Task 5 test builds that shape by hand and the Task 2 test proves `Get-TaskDetail` produces it. ✅
- `Get-PhaseFireCommands` output (`Task/TaskName/Name/Branch/Owns/Provision/Register`) is consumed by Task 8's fire loop (`$c.Provision`, `$c.Register`, `$c.TaskName`, `$c.Owns`) and `New-TaskSeedPrompt($Cmd,…)`. Names match. ✅
- Worktree naming is single-sourced: `Get-TaskName` → `task-<id>-<slug>`, branch `feat/<name>`. `fire-phase.ps1`'s `Resolve-TaskName`, `Get-PhaseFireCommands` (via the name map), and `new-worktree.ps1 -Task`'s `feat/$Name` arm all produce the identical folder + branch, so **preview == fire == provisioned** names. ✅
- The `register` splat uses `-Project` (wired in M1 Task 10) + `-WType solver` + `-Worktree` + `-Branch`; `new-worktree -Task` stamps the **task** row (`task set`), `fire-phase` registers the **worktree** row — different tables, no double-write. ✅

**No placeholders:** every step contains the exact code/command/expected output; no "TBD"/"similar to". The only literal comment placeholder in shipped code — `# (fire block added in Task 8)` (Task 7) — is intentional and **replaced** in Task 8 Step 3. ✅

---

## Execution handoff

Implement with **subagent-driven-development** (recommended) — one fresh subagent per task, two-stage review (spec compliance, then code quality) between tasks. Order is dependency-correct: Tasks 1→4 build the `ledger-lib.ps1` helpers (each fully unit-tested against a `-DbPath` temp DB, no launching), Task 5 the `hub-lib.ps1` naming/`TASK.md` helpers, Task 6 the `new-worktree.ps1 -Task` wiring (parse-guarded), Tasks 7→8 the `fire-phase.ps1` driver (preview, then guarded fire). All tests live in `review-coverage.Tests.ps1` (run via the saved Pester module at `C:\mydev\pester-modules\Pester\5.7.1\Pester.psd1`). Each task ends green + committed on a `feat/project-tier-execution` branch cut from `main`. After Task 8 the whole suite (M1 133 + the ~28 new M2 tests) is the regression gate. Then proceed to the Milestone 3 plan (Workflow: `new-project.ps1` + the planner/task-solver prompts + the gate/merge/advance runbook).
