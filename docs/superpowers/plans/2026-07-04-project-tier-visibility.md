# Project Tier — Visibility (Milestone 5) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Surface the `project → phase → task` tier everywhere the hub is watched — an "Open projects" section + project column in `monitor`, a full **Project entity** in `ledger-explorer.ps1` (drawer traversal project→phase→task→worktree, a phase JOURNEY timeline, and spec/plan rendered as markdown), an "Open projects" section + worktree→project link in the `ledger-to-html.ps1` dashboard, and project/phase/task counts in `Get-ImpactMetrics` → `impact`/`hub-digest.ps1`.

**Architecture:** Pure read/render layer over the M1 tables — **no schema change, no new gate, no launching**. Each surface reuses an existing pattern: `monitor`/`impact` are passthrough `Query`/`format-report` rows; `Get-ImpactMetrics` gains six counts alongside the batch counts; the two HTML generators gain a Project entity/section shaped exactly like the existing Batch entity/section; the explorer's Project drawer reuses the issue-drawer JOURNEY timeline component and adds a compact self-contained `mdLite` markdown renderer for the in-ledger spec/plan text. Every surface renders `project = NULL` rows exactly as before (additive).

**Tech Stack:** PowerShell 7, SQLite (`sqlite3` CLI, `-json` for the HTML data), embedded browser JS (validated by running the pure functions in **node v24** + data-layer assertions on the embedded `DATA` JSON — never string-matching client-rendered `<table>` markup), Pester 5.7.1 (run from the saved module at `C:\mydev\pester-modules`; `Install-Module` does not work on this machine).

**Spec:** `docs/superpowers/specs/2026-07-03-projects-phases-tasks-design.md` — this plan implements **units 15, 16, 17** (and their slice of unit 18 tests). It is **Milestone 5 of the spec's 6-stage build order**.

---

## Scope & roadmap

This plan is **Milestone 5 (Visibility)** only. M1 (schema+CRUD+gates), M2 (execution helpers), M3 (workflow/prompts), and M4 (bootstrapping) are merged. The tables (`project`/`phase`/`task`/`task_target`) + `worktree.project` link already exist and are populated by the M1–M3 verbs. M5 adds only **read/render**. The remaining milestone (its own plan) is:

- **M6 — Docs:** the "Project lane" conceptual section in `CLAUDE.md`; `WORKTREE.md` planner/task-solver standing rules; directory-tree/helper-list/cheatsheet entries for `new-project.ps1`/`fire-phase.ps1`.

**Deferred out of M5 (YAGNI, per spec Open Questions §):** spec/plan **revision history** (a `project_doc` table + a diff view); a per-project `monitor` **summary block** beyond the "Open projects" table; any launching or gate change.

## File structure

- **Modify `review-coverage.ps1`:** the `'monitor'` case (add a `project` column to the worktrees query + an "Open projects" section — Task 1); the `'impact'` case (add a PROJECTS band — Task 3).
- **Modify `ledger-lib.ps1`:** `Get-ImpactMetrics` (add six project/phase/task counts — Task 2).
- **Modify `hub-digest.ps1`:** narrative + markdown "By the numbers" (add a conditional projects line — Task 3).
- **Modify `ledger-to-html.ps1`:** a `$qProjects` query + a `projects` **section** + a `project` column on the worktrees section/query (Task 4).
- **Modify `ledger-explorer.ps1`:** four new queries + `dataJson` + `project` on the worktrees query + `IX.project` + derived maps + a `projects` **entity** + `ORDER`/`VIEW_TYPE`/`openEntity` wiring + `DETAIL.project` + a worktree "Project" chip (Task 5); then a self-contained `mdLite` markdown renderer + `.md` CSS + a phase JOURNEY timeline + spec/plan render woven into `DETAIL.project` (Task 6).
- **Modify `review-coverage.Tests.ps1`:** one new `Describe` per task (append at the end).

No new files in this milestone.

---

## Task 1: `monitor` project awareness (spec unit 15)

**Files:**
- Modify: `review-coverage.ps1` (the `'monitor'` case — the worktrees `Query` heredoc and the section list, ~lines 472–501)
- Test: `review-coverage.Tests.ps1` (append a new `Describe`)

- [ ] **Step 1: Write the failing test**

Append to `review-coverage.Tests.ps1`:

```powershell
Describe 'monitor project awareness' {
    It 'shows an Open projects section, the current phase, and the project slug on a worktree row' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'neon' -Name 'Neon Snake' | Out-Null
        & sqlite3 $db "INSERT INTO phase(project_id,position,name,status) VALUES(1,1,'Scaffold','gated');" | Out-Null
        & sqlite3 $db "INSERT INTO project(slug,name,status) VALUES('done-one','Done One','done');" | Out-Null
        & $script:rc register -DbPath $db -Worktree 'task-1-x' -WType solver -Branch 'feat/task-1-x' -Project 1 | Out-Null
        $out = (& $script:rc monitor -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'Open projects'
        $out | Should -Match 'neon'         # the open project (planning/…/in-progress) is listed
        $out | Should -Match 'Scaffold'     # its current (gated) phase is shown
        $out | Should -Not -Match 'done-one' # a 'done' project is NOT in the open list
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `Import-Module C:\mydev\pester-modules\Pester\5.7.1\Pester.psd1 -Force; Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*monitor project awareness*'`
Expected: FAIL — there is no "Open projects" section (`$out` does not match `'Open projects'`).

- [ ] **Step 3: Add the `project` column to the monitor worktrees query**

In `review-coverage.ps1`, in the `'monitor'` case, find this line in the worktrees `Query` heredoc (it is the last computed column before `FROM worktree`):

```sql
  (SELECT count(*) FROM recommendation r WHERE r.worktree=worktree.name AND r.status='proposed') AS recs
FROM worktree
```

Replace it with (adds a project-slug column via a correlated subquery so `project = NULL` renders as empty):

```sql
  (SELECT count(*) FROM recommendation r WHERE r.worktree=worktree.name AND r.status='proposed') AS recs,
  COALESCE((SELECT slug FROM project WHERE id=worktree.project),'') AS project
FROM worktree
```

- [ ] **Step 4: Add the "Open projects" section**

In the same `'monitor'` case, find the Batches section header line:

```powershell
        Write-Host "`n=== Batches (open: in-process) ===" -ForegroundColor Cyan
```

Insert this **immediately before** it (so Open projects sits directly under the worktrees table):

```powershell
        Write-Host "`n=== Open projects (multi-phase initiatives) ===" -ForegroundColor Cyan
        Query @"
SELECT p.slug, p.status,
  COALESCE((SELECT ph.position||' · '||ph.name FROM phase ph WHERE ph.project_id=p.id AND ph.status IN ('gated','active') ORDER BY ph.position LIMIT 1),'-') AS cur_phase,
  (SELECT count(*) FROM phase ph WHERE ph.project_id=p.id AND ph.status IN ('merged','done'))||'/'||(SELECT count(*) FROM phase ph WHERE ph.project_id=p.id) AS phases,
  (SELECT count(*) FROM task t WHERE t.project_id=p.id AND t.status='in-progress') AS active,
  (SELECT count(*) FROM task t WHERE t.project_id=p.id AND t.status='pr-open') AS pr_open,
  (SELECT count(*) FROM task t WHERE t.project_id=p.id AND t.status='merged') AS merged
FROM project p WHERE p.status IN ('planning','plan-gate','approved','in-progress') ORDER BY p.id DESC LIMIT $N;
"@
```

- [ ] **Step 5: Run the test to verify it passes, then commit**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*monitor project awareness*'`
Expected: PASS (1 test).

```bash
git add review-coverage.ps1 review-coverage.Tests.ps1
git commit -m "feat(hub): monitor project awareness — Open projects section + worktree project column"
```

---

## Task 2: `Get-ImpactMetrics` project/phase/task counts (spec unit 17)

**Files:**
- Modify: `ledger-lib.ps1` (`Get-ImpactMetrics`, ~lines 349–401)
- Test: `review-coverage.Tests.ps1`

- [ ] **Step 1: Write the failing test**

Append to `review-coverage.Tests.ps1`:

```powershell
Describe 'Get-ImpactMetrics project/phase/task counts' {
    BeforeAll { . (Join-Path $PSScriptRoot 'ledger-lib.ps1') }
    It 'counts projects, phases, and tasks with their done/merged subsets' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO project(slug,name,status) VALUES('a','A','done'),('b','B','in-progress');" | Out-Null
        & sqlite3 $db "INSERT INTO phase(project_id,position,name,status) VALUES(1,1,'p1','merged'),(1,2,'p2','done'),(2,1,'p3','gated');" | Out-Null
        & sqlite3 $db "INSERT INTO task(project_id,phase_id,name,status) VALUES(1,1,'t1','merged'),(1,1,'t2','merged'),(2,3,'t3','planned');" | Out-Null
        $m = Get-ImpactMetrics $db
        $m.ProjectsTotal | Should -Be 2
        $m.ProjectsDone  | Should -Be 1
        $m.PhasesTotal   | Should -Be 3
        $m.PhasesMerged  | Should -Be 2   # 'merged' + 'done' both count as landed
        $m.TasksTotal    | Should -Be 3
        $m.TasksMerged   | Should -Be 2
    }
    It 'returns zeros on a fresh ledger with no projects' {
        $db = New-TempDb
        $m = Get-ImpactMetrics $db
        $m.ProjectsTotal | Should -Be 0
        $m.PhasesTotal   | Should -Be 0
        $m.TasksTotal    | Should -Be 0
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*Get-ImpactMetrics project*'`
Expected: FAIL — `Get-ImpactMetrics` has no `ProjectsTotal`/`PhasesTotal`/`TasksTotal` member (the property access returns `$null`, not the expected count).

- [ ] **Step 3: Compute the six counts**

In `ledger-lib.ps1`, inside `Get-ImpactMetrics`, find the coverage block and the start of the return object:

```powershell
    # --- coverage ---
    $topics = & $I "SELECT count(*) FROM topic;"
    $topicsReviewed = & $I "SELECT count(*) FROM topic WHERE last_run_at IS NOT NULL;"

    [pscustomobject]@{
```

Insert the projects block **between** the coverage lines and the `[pscustomobject]@{`:

```powershell
    # --- projects (multi-phase initiatives) ---
    $projTotal   = & $I "SELECT count(*) FROM project;"
    $projDone    = & $I "SELECT count(*) FROM project WHERE status='done';"
    $phaseTotal  = & $I "SELECT count(*) FROM phase;"
    $phaseMerged = & $I "SELECT count(*) FROM phase WHERE status IN ('merged','done');"
    $taskTotal   = & $I "SELECT count(*) FROM task;"
    $taskMerged  = & $I "SELECT count(*) FROM task WHERE status='merged';"

```

- [ ] **Step 4: Add the six fields to the returned object**

In the same function, find the coverage line at the end of the `[pscustomobject]@{ … }` literal:

```powershell
        TopicsTotal = $topics; TopicsReviewed = $topicsReviewed
        CoveragePct = if ($topics) { [int]([math]::Round($topicsReviewed / $topics * 100)) } else { 0 }
    }
```

Insert the projects fields **between** the `TopicsTotal…` line and the `CoveragePct…` line:

```powershell
        TopicsTotal = $topics; TopicsReviewed = $topicsReviewed
        ProjectsTotal = $projTotal; ProjectsDone = $projDone
        PhasesTotal = $phaseTotal; PhasesMerged = $phaseMerged
        TasksTotal = $taskTotal; TasksMerged = $taskMerged
        CoveragePct = if ($topics) { [int]([math]::Round($topicsReviewed / $topics * 100)) } else { 0 }
    }
```

- [ ] **Step 5: Run the test to verify it passes, then commit**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*Get-ImpactMetrics project*'`
Expected: PASS (2 tests).

```bash
git add ledger-lib.ps1 review-coverage.Tests.ps1
git commit -m "feat(hub): Get-ImpactMetrics — project/phase/task counts"
```

---

## Task 3: `impact` band + `hub-digest.ps1` render (spec unit 17)

**Files:**
- Modify: `review-coverage.ps1` (the `'impact'` case, ~lines 290–313)
- Modify: `hub-digest.ps1` (narrative ~lines 41–48; markdown block ~lines 50–65)
- Test: `review-coverage.Tests.ps1`

- [ ] **Step 1: Write the failing test**

Append to `review-coverage.Tests.ps1`:

```powershell
Describe 'impact + digest render project counts' {
    BeforeAll { $script:dig = $PSCommandPath.Replace('review-coverage.Tests.ps1','hub-digest.ps1') }
    It 'impact shows a PROJECTS band with phases-landed / tasks-merged rows' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'neon' -Name 'Neon' | Out-Null
        & sqlite3 $db "INSERT INTO phase(project_id,position,name,status) VALUES(1,1,'A','merged');" | Out-Null
        & sqlite3 $db "INSERT INTO task(project_id,phase_id,name,status) VALUES(1,1,'t','merged');" | Out-Null
        $out = (& $script:rc impact -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'PROJECTS'
        $out | Should -Match 'Phases landed'
        $out | Should -Match 'Tasks merged'
    }
    It 'the markdown digest gains a Projects line when a project exists' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'neon' -Name 'Neon' | Out-Null
        & sqlite3 $db "INSERT INTO phase(project_id,position,name,status) VALUES(1,1,'A','merged');" | Out-Null
        & sqlite3 $db "INSERT INTO task(project_id,phase_id,name,status) VALUES(1,1,'t','merged');" | Out-Null
        $out = (& $script:dig -Database $db -Repo 'acme/widgets' -Markdown) -join "`n"
        $out | Should -Match 'Projects: \*\*1\*\* total'
        $out | Should -Match 'phases landed'
    }
    It 'the markdown digest omits the Projects line when there are no projects' {
        $db = New-TempDb
        $out = (& $script:dig -Database $db -Repo 'acme/widgets' -Markdown) -join "`n"
        $out | Should -Not -Match 'Projects: \*\*'
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*impact + digest render project*'`
Expected: FAIL — the impact box has no `PROJECTS` band and the digest has no `Projects:` line.

- [ ] **Step 3: Add the PROJECTS band to `impact`**

In `review-coverage.ps1`, in the `'impact'` case, find the PARALLELISM/COVERAGE boundary in the `$rows` array:

```powershell
            'PARALLELISM|'
            "  Peak wave width|$($m.PeakWave)-wide   ($($m.ParallelSessions) session(s) fired in batches, not one-at-a-time)"
            'COVERAGE|'
```

Insert the PROJECTS band **between** the PARALLELISM row and `'COVERAGE|'`:

```powershell
            'PARALLELISM|'
            "  Peak wave width|$($m.PeakWave)-wide   ($($m.ParallelSessions) session(s) fired in batches, not one-at-a-time)"
            'PROJECTS (multi-phase initiatives)|'
            "  Projects shipped|$($m.ProjectsDone) of $($m.ProjectsTotal)   (each: a planner-gated plan -> phased task waves)"
            "  Phases landed|$($m.PhasesMerged) of $($m.PhasesTotal)"
            "  Tasks merged|$($m.TasksMerged) of $($m.TasksTotal)"
            'COVERAGE|'
```

- [ ] **Step 4: Add a conditional projects clause to the digest narrative**

In `hub-digest.ps1`, find the end of the narrative assignment:

```powershell
        "Open now: $($v.BacklogIssues) issue(s), $($v.BacklogFindings) finding(s), $($v.BacklogRecs) rec(s)."
    ) -join ' ')
```

Insert **immediately after** it (appends to the narrative used by BOTH markdown and console modes):

```powershell
if ($m.ProjectsTotal -gt 0) {
    $narr += " It also ran $($m.ProjectsTotal) multi-phase project(s) — $($m.ProjectsDone) shipped, $($m.PhasesMerged) phase(s) and $($m.TasksMerged) task(s) merged."
}
```

- [ ] **Step 5: Add a conditional Projects line to the markdown "By the numbers"**

In `hub-digest.ps1`, find the end of the markdown `$out` array and the emit loop:

```powershell
        "- Open backlog: **$($v.BacklogIssues)** issues · **$($v.BacklogFindings)** findings · **$($v.BacklogRecs)** recs · **$($m.HubOpen)** hub findings"
    )
    $out | ForEach-Object { Write-Output $_ }
    return
```

Insert the conditional append **between** the closing `)` of the array and `$out | ForEach-Object`:

```powershell
        "- Open backlog: **$($v.BacklogIssues)** issues · **$($v.BacklogFindings)** findings · **$($v.BacklogRecs)** recs · **$($m.HubOpen)** hub findings"
    )
    if ($m.ProjectsTotal -gt 0) {
        $out += "- Projects: **$($m.ProjectsTotal)** total (**$($m.ProjectsDone)** shipped) · **$($m.PhasesMerged)** phases landed · **$($m.TasksMerged)** tasks merged"
    }
    $out | ForEach-Object { Write-Output $_ }
    return
```

- [ ] **Step 6: Run the test to verify it passes, then commit**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*impact + digest render project*'`
Expected: PASS (3 tests).

```bash
git add review-coverage.ps1 hub-digest.ps1 review-coverage.Tests.ps1
git commit -m "feat(hub): impact PROJECTS band + hub-digest projects line"
```

---

## Task 4: dashboard "Open projects" section + worktree link (spec unit 17)

**Files:**
- Modify: `ledger-to-html.ps1` (queries ~lines 113–138; `$dataJson` ~141–148; `SECTIONS` ~249–317; console counts ~438–440)
- Test: `review-coverage.Tests.ps1`

- [ ] **Step 1: Write the failing test**

Append to `review-coverage.Tests.ps1`:

```powershell
Describe 'ledger-to-html project section' {
    BeforeAll { $script:l2h = $PSCommandPath.Replace('review-coverage.Tests.ps1','ledger-to-html.ps1') }
    It 'embeds an open-projects dataset, declares the worktrees project column, and links a worktree to its project slug' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'neon' -Name 'Neon Snake' | Out-Null
        & sqlite3 $db "INSERT INTO phase(project_id,position,name,status) VALUES(1,1,'Scaffold','merged');" | Out-Null
        & sqlite3 $db "INSERT INTO task(project_id,phase_id,name,status) VALUES(1,1,'t','merged');" | Out-Null
        & sqlite3 $db "INSERT INTO worktree(name,wtype,status,project) VALUES('planner-neon','planner','working',1);" | Out-Null
        $html = Join-Path $TestDrive 'proj-dash.html'
        & $script:l2h -Database $db -Out $html -Repo 'acme/widgets' -NoOpen | Out-Null
        $txt = Get-Content $html -Raw
        $txt | Should -Match '"projects"\s*:'            # the open-projects data rides in DATA
        $txt | Should -Match 'Neon Snake'
        $txt | Should -Match "\{k:'project'"            # worktrees section declares the project column
        $txt | Should -Match '"project"\s*:\s*"neon"'   # the worktree carries its project slug in DATA
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*ledger-to-html project section*'`
Expected: FAIL — there is no `"projects":` dataset and no `{k:'project'` column.

- [ ] **Step 3: Add the `$qProjects` query and the `project` column to `$qWorktrees`**

In `ledger-to-html.ps1`, find the consults query and the worktrees query header:

```powershell
FROM consult
ORDER BY id DESC;
"@

$qWorktrees = Get-Json @"
SELECT name, wtype AS type,
```

Insert the `$qProjects` query **between** them (an "open projects" set: not done/aborted):

```powershell
FROM consult
ORDER BY id DESC;
"@

$qProjects = Get-Json @"
SELECT p.slug, COALESCE(p.name,'') AS name, p.status, COALESCE(p.synopsis,'') AS synopsis,
  COALESCE(p.repo_kind,'') AS repo_kind,
  (SELECT count(*) FROM phase ph WHERE ph.project_id=p.id AND ph.status IN ('merged','done'))||'/'||(SELECT count(*) FROM phase ph WHERE ph.project_id=p.id) AS phases,
  (SELECT count(*) FROM task t WHERE t.project_id=p.id AND t.status='merged')||'/'||(SELECT count(*) FROM task t WHERE t.project_id=p.id) AS tasks,
  COALESCE(planner_worktree,'') AS planner,
  substr(COALESCE(updated_at,''),1,10) AS updated
FROM project p WHERE p.status NOT IN ('done','aborted') ORDER BY p.id DESC;
"@

$qWorktrees = Get-Json @"
SELECT name, wtype AS type,
```

Then, in `$qWorktrees`, find the final column line before `FROM worktree`:

```sql
  COALESCE(branch,'') AS branch, COALESCE(batch,'') AS batch, COALESCE(note,'') AS note
FROM worktree
```

Replace it with (adds the project slug via a subquery):

```sql
  COALESCE(branch,'') AS branch, COALESCE(batch,'') AS batch,
  COALESCE((SELECT slug FROM project WHERE id=worktree.project),'') AS project,
  COALESCE(note,'') AS note
FROM worktree
```

- [ ] **Step 4: Add `projects` to `$dataJson`**

In `ledger-to-html.ps1`, find the data-object assembly:

```powershell
$dataJson = "{`n" + (@(
        '"issues": ' + $qIssues
```

Insert the projects entry as the first dataset (right after the opening line):

```powershell
$dataJson = "{`n" + (@(
        '"projects": ' + $qProjects
        '"issues": ' + $qIssues
```

- [ ] **Step 5: Add the `projects` SECTION and the worktrees `project` column**

In the embedded `SECTIONS` array (single-quoted here-string — `$`/backticks are literal), find the opening of the issues section:

```javascript
const SECTIONS = [
  { id:'issues', title:'Issues', desc:'review_status ≠ closed', rows:DATA.issues, cols:[
```

Insert the projects section as the **first** entry:

```javascript
const SECTIONS = [
  { id:'projects', title:'Open projects', desc:'multi-phase initiatives (status ≠ done/aborted)', rows:DATA.projects, cols:[
    {k:'slug',label:'Project',type:'title'},
    {k:'name',label:'Name'},
    {k:'status',label:'Status',type:'status'},
    {k:'phases',label:'Phases ✓/total'},
    {k:'tasks',label:'Tasks ✓/total'},
    {k:'planner',label:'Planner'},
    {k:'synopsis',label:'Synopsis',type:'long'},
    {k:'updated',label:'Updated'},
  ]},
  { id:'issues', title:'Issues', desc:'review_status ≠ closed', rows:DATA.issues, cols:[
```

Then, in the worktrees section, find the batch column line:

```javascript
    {k:'branch',label:'Branch'},
    {k:'batch',label:'Batch'},
    {k:'note',label:'Note',type:'long'},
```

Insert the project column **between** batch and note:

```javascript
    {k:'branch',label:'Branch'},
    {k:'batch',label:'Batch'},
    {k:'project',label:'Project'},
    {k:'note',label:'Note',type:'long'},
```

- [ ] **Step 6: Add projects to the console summary**

In `ledger-to-html.ps1`, find the counts + summary lines:

```powershell
$ci = Count-Rows $qIssues; $cf = Count-Rows $qFindings; $cr = Count-Rows $qRecs; $ch = Count-Rows $qHubFindings; $cc = Count-Rows $qConsults; $cw = Count-Rows $qWorktrees
Write-Host ("wrote {0}" -f $Out) -ForegroundColor Green
Write-Host ("  issues {0} · findings {1} · recommendations {2} · hub-findings {3} · consults {4} · worktrees {5}" -f $ci, $cf, $cr, $ch, $cc, $cw) -ForegroundColor DarkGray
```

Replace those three lines with (adds a project count):

```powershell
$ci = Count-Rows $qIssues; $cf = Count-Rows $qFindings; $cr = Count-Rows $qRecs; $ch = Count-Rows $qHubFindings; $cc = Count-Rows $qConsults; $cw = Count-Rows $qWorktrees; $cp = Count-Rows $qProjects
Write-Host ("wrote {0}" -f $Out) -ForegroundColor Green
Write-Host ("  projects {6} · issues {0} · findings {1} · recommendations {2} · hub-findings {3} · consults {4} · worktrees {5}" -f $ci, $cf, $cr, $ch, $cc, $cw, $cp) -ForegroundColor DarkGray
```

- [ ] **Step 7: Run the test to verify it passes, then commit**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*ledger-to-html project section*'`
Expected: PASS (1 test).

```bash
git add ledger-to-html.ps1 review-coverage.Tests.ps1
git commit -m "feat(hub): dashboard Open projects section + worktree project column"
```

---

## Task 5: explorer Project entity + drawer traversal (spec unit 16)

**Files:**
- Modify: `ledger-explorer.ps1` (queries ~146–198; worktrees query ~117–127; `IX`/derived maps ~435–488; `ENTITIES`/`ORDER` ~491–570; `DETAIL`/`openEntity`/`VIEW_TYPE` ~806–968)
- Test: `review-coverage.Tests.ps1`

- [ ] **Step 1: Write the failing test**

Append to `review-coverage.Tests.ps1`:

```powershell
Describe 'ledger-explorer project entity' {
    BeforeAll { $script:expl = $PSCommandPath.Replace('review-coverage.Tests.ps1','ledger-explorer.ps1') }
    It 'embeds project/phase/task/task_target data, wires the entity, and links a worktree to its project' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'neon' -Name 'Neon Snake' | Out-Null
        & sqlite3 $db "INSERT INTO phase(project_id,position,name,status) VALUES(1,1,'Scaffold','gated');" | Out-Null
        & sqlite3 $db "INSERT INTO task(project_id,phase_id,name,status,worktree) VALUES(1,1,'toolchain','pr-open','task-1-toolchain');" | Out-Null
        & sqlite3 $db "INSERT INTO task_target(task_id,path,ownership) VALUES(1,'package.json','owns');" | Out-Null
        & sqlite3 $db "INSERT INTO worktree(name,wtype,status,project) VALUES('task-1-toolchain','solver','pr-open',1);" | Out-Null
        $html = Join-Path $TestDrive 'expl-proj.html'
        & $script:expl -Database $db -Out $html -Repo 'acme/widgets' -NoOpen | Out-Null
        $txt = Get-Content $html -Raw
        $txt | Should -Match '"projects"\s*:'
        $txt | Should -Match '"phases"\s*:'
        $txt | Should -Match '"tasks"\s*:'
        $txt | Should -Match '"task_targets"\s*:'
        $txt | Should -Match 'Neon Snake'
        $txt | Should -Match "'projects'"              # ORDER / VIEW_TYPE / openEntity wiring is present
        $txt | Should -Match 'DETAIL\.project|project\(r\)' # the project drawer renderer exists
        $txt | Should -Match '"project"\s*:\s*"?1'     # the worktree carries its project id in DATA
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*ledger-explorer project entity*'`
Expected: FAIL — there is no `"projects":` dataset (the four queries and the entity do not exist yet).

- [ ] **Step 3: Add the four queries and put them in `$dataJson`; add `project` to the worktrees query**

In `ledger-explorer.ps1`, find the activity query and the data-object comment:

```powershell
FROM activity ORDER BY at DESC, id DESC;
"@

# --- assemble the embedded data object ------------------------------------------------
```

Insert the four project-tier queries **between** them:

```powershell
FROM activity ORDER BY at DESC, id DESC;
"@

$qProjects = Get-Json @"
SELECT id, slug, COALESCE(name,'') AS name, status, COALESCE(repo_kind,'') AS repo_kind,
  COALESCE(synopsis,'') AS synopsis, COALESCE(planner_worktree,'') AS planner, COALESCE(intent,'') AS intent,
  COALESCE(spec,'') AS spec, COALESCE(plan,'') AS plan,
  substr(COALESCE(created_at,''),1,16) AS created_at, substr(COALESCE(updated_at,''),1,16) AS updated_at,
  (SELECT count(*) FROM phase ph WHERE ph.project_id=project.id) AS phases,
  (SELECT count(*) FROM phase ph WHERE ph.project_id=project.id AND ph.status IN ('merged','done')) AS phases_done,
  (SELECT count(*) FROM task t WHERE t.project_id=project.id) AS tasks,
  (SELECT count(*) FROM task t WHERE t.project_id=project.id AND t.status='merged') AS tasks_done
FROM project ORDER BY id DESC;
"@

$qPhases = Get-Json @"
SELECT id, project_id, position, COALESCE(name,'') AS name, status, COALESCE(goal,'') AS goal,
  (SELECT count(*) FROM task t WHERE t.phase_id=phase.id) AS tasks,
  (SELECT count(*) FROM task t WHERE t.phase_id=phase.id AND t.status='merged') AS tasks_done
FROM phase ORDER BY project_id, position;
"@

$qTasks = Get-Json @"
SELECT id, project_id, phase_id, COALESCE(name,'') AS name, COALESCE(track,'') AS track, status,
  COALESCE(worktree,'') AS worktree, COALESCE(branch,'') AS branch, COALESCE(pr,'') AS pr,
  COALESCE(brief,'') AS brief
FROM task ORDER BY phase_id, id;
"@

$qTaskTargets = Get-Json "SELECT task_id, path, COALESCE(ownership,'owns') AS ownership FROM task_target ORDER BY task_id, path;"

# --- assemble the embedded data object ------------------------------------------------
```

Then find the `$dataJson` assembly's activity line:

```powershell
        '"activity": ' + $qActivity
    ) -join ",`n") + "`n}"
```

Replace it with (adds the four datasets):

```powershell
        '"activity": ' + $qActivity
        '"projects": ' + $qProjects
        '"phases": ' + $qPhases
        '"tasks": ' + $qTasks
        '"task_targets": ' + $qTaskTargets
    ) -join ",`n") + "`n}"
```

Then find the worktrees query's batch column:

```sql
  COALESCE(pr,'') AS pr, status, COALESCE(batch,'') AS batch, COALESCE(note,'') AS note,
```

Replace it with (adds `project`):

```sql
  COALESCE(pr,'') AS pr, status, COALESCE(batch,'') AS batch, COALESCE(project,'') AS project, COALESCE(note,'') AS note,
```

- [ ] **Step 4: Add `IX.project` and the derived relationship maps**

In the embedded JS (single-quoted here-string), find the end of the `IX` map:

```javascript
  inventory:new Map(DATA.inventory.map(r=>[String(r.id), r])),
  activity:new Map(DATA.activity.map(r=>[String(r.id), r])),
};
```

Insert `project` into the map (before the closing `};`):

```javascript
  inventory:new Map(DATA.inventory.map(r=>[String(r.id), r])),
  activity:new Map(DATA.activity.map(r=>[String(r.id), r])),
  project:new Map(DATA.projects.map(r=>[String(r.id), r])),
};
```

Then find the last derived-map line (the findings-by-topic map) that ends the relationship block:

```javascript
const findByTopic=new Map(); DATA.findings.forEach(f=>{ if(has(f.topic)) (findByTopic.get(f.topic)||findByTopic.set(f.topic,[]).get(f.topic)).push(f); });
```

Insert the project-tier maps **immediately after** it:

```javascript
// project tier: project -> phases -> tasks -> (worktrees + owned/read paths)
const phasesByProject = new Map();  // project id -> [phase] (ordered by position)
DATA.phases.forEach(ph=>{ (phasesByProject.get(String(ph.project_id))||phasesByProject.set(String(ph.project_id),[]).get(String(ph.project_id))).push(ph); });
const tasksByPhase = new Map();     // phase id -> [task]
DATA.tasks.forEach(t=>{ (tasksByPhase.get(String(t.phase_id))||tasksByPhase.set(String(t.phase_id),[]).get(String(t.phase_id))).push(t); });
const targetsByTask = new Map();    // task id -> [{path,ownership}]
DATA.task_targets.forEach(tt=>{ (targetsByTask.get(String(tt.task_id))||targetsByTask.set(String(tt.task_id),[]).get(String(tt.task_id))).push(tt); });
const wtByProject = new Map();      // project id -> [worktree]
DATA.worktrees.forEach(w=>{ if(has(w.project)) (wtByProject.get(String(w.project))||wtByProject.set(String(w.project),[]).get(String(w.project))).push(w); });
```

- [ ] **Step 5: Add the `projects` entity, wire `ORDER`/`VIEW_TYPE`/`openEntity`**

In `ENTITIES`, find the batches entity (it ends just before the `topics:` entity):

```javascript
  batches: { title:'Batches', icon:'🧺', key:'id', rows:DATA.batches,
    open:r=>r.status!=='retired'&&r.status!=='aborted',
    cols:[
      {k:'id',label:'Batch',type:'title'},{k:'label',label:'Label'},{k:'status',label:'Status',...B_ST},
      {k:'sets',label:'Sets',type:'num'},{k:'done',label:'Done',type:'num'},
      {k:'created_at',label:'Created',type:'date'},{k:'updated_at',label:'Updated',type:'date'}],
    facets:['status'] },
```

Insert the projects entity **immediately after** it (before `topics:`):

```javascript
  projects: { title:'Projects', icon:'🏗️', key:'id', rows:DATA.projects,
    open:r=>r.status!=='done'&&r.status!=='aborted',
    cols:[
      {k:'slug',label:'Project',type:'title'},{k:'name',label:'Name'},{k:'status',label:'Status',...B_ST},
      {k:'repo_kind',label:'Repo'},{k:'phases',label:'Phases',type:'num'},{k:'phases_done',label:'Ph✓',type:'num'},
      {k:'tasks',label:'Tasks',type:'num'},{k:'tasks_done',label:'T✓',type:'num'},
      {k:'planner',label:'Planner'},{k:'updated_at',label:'Updated',type:'date'}],
    facets:['status','repo_kind'] },
```

Then find the `ORDER` list and put `projects` first:

```javascript
const ORDER = ['issues','findings','recommendations','hubfindings','consults','worktrees','batches','topics','runs','inventory','activity'];
```

Replace it with:

```javascript
const ORDER = ['projects','issues','findings','recommendations','hubfindings','consults','worktrees','batches','topics','runs','inventory','activity'];
```

Then find the `openEntity` getter/bucket maps:

```javascript
function openEntity(type,key,push=true){
  const getter={issue:'issue',finding:'finding',rec:'rec',worktree:'worktree',batch:'batch',hubfinding:'hubfinding',consult:'consult',topic:'topic',run:'run',inventory:'inventory',activity:'activity'}[type];
  const bucket={issue:'issue',finding:'finding',rec:'rec',worktree:'worktree',batch:'batch',hubfinding:'hubfinding',consult:'consult',topic:'topic',run:'run',inventory:'inventory',activity:'activity'}[type];
```

Replace both lines with (adds `project:'project'` to each map):

```javascript
function openEntity(type,key,push=true){
  const getter={issue:'issue',finding:'finding',rec:'rec',worktree:'worktree',batch:'batch',hubfinding:'hubfinding',consult:'consult',topic:'topic',run:'run',inventory:'inventory',activity:'activity',project:'project'}[type];
  const bucket={issue:'issue',finding:'finding',rec:'rec',worktree:'worktree',batch:'batch',hubfinding:'hubfinding',consult:'consult',topic:'topic',run:'run',inventory:'inventory',activity:'activity',project:'project'}[type];
```

Then find the `VIEW_TYPE` map:

```javascript
const VIEW_TYPE={issues:'issue',findings:'finding',recommendations:'rec',hubfindings:'hubfinding',consults:'consult',worktrees:'worktree',batches:'batch',topics:'topic',runs:'run',inventory:'inventory',activity:'activity'};
```

Replace it with (adds `projects:'project'`):

```javascript
const VIEW_TYPE={projects:'project',issues:'issue',findings:'finding',recommendations:'rec',hubfindings:'hubfinding',consults:'consult',worktrees:'worktree',batches:'batch',topics:'topic',runs:'run',inventory:'inventory',activity:'activity'};
```

- [ ] **Step 6: Add `DETAIL.project` (traversal) and the worktree "Project" chip**

In the `DETAIL` object, find the batch renderer (it ends just before `topic(r){`):

```javascript
      + chipRow('Issues in this batch', issues.map(n=>chip('issue',n,'#'+n+' · '+((IX.issue.get(String(n))||{}).title||'').slice(0,36))).join('')) };
  },
  topic(r){
```

Insert the project renderer **between** the batch renderer's closing `},` and `topic(r){`:

```javascript
      + chipRow('Issues in this batch', issues.map(n=>chip('issue',n,'#'+n+' · '+((IX.issue.get(String(n))||{}).title||'').slice(0,36))).join('')) };
  },
  project(r){
    const pid=String(r.id);
    const phs=phasesByProject.get(pid)||[];
    const wts=wtByProject.get(pid)||[];
    // phases -> tasks (each task chip navigates to its spawned worktree if one exists)
    const phaseBlocks = phs.map(ph=>{
      const tks=tasksByPhase.get(String(ph.id))||[];
      const taskChips = tks.map(t=>{
        const label='#'+t.id+' '+(t.name||'').slice(0,30)+' · '+t.status;
        return (has(t.worktree)&&IX.worktree.has(t.worktree)) ? chip('worktree',t.worktree,label,t.track) : `<span class="chip dead">${esc(label)}</span>`;
      }).join('');
      return chipRow(`Phase ${esc(ph.position)} · ${esc(ph.name)} (${esc(ph.status)}) — tasks`, taskChips);
    }).join('');
    return { kind:'Project', title:`${r.slug} · ${r.name}`,
      html: fields([
        ['Status',badge(r.status,'st'),true],['Repo kind',r.repo_kind],['Synopsis',r.synopsis],
        ['Planner',r.planner],['Phases',`${r.phases_done}/${r.phases} done`],['Tasks',`${r.tasks_done}/${r.tasks} merged`],
        ['Intent',r.intent],['Created',r.created_at],['Updated',r.updated_at]])
      + phaseBlocks
      + chipRow('Worktrees', wts.map(w=>chip('worktree',w.name,w.name,w.status)).join('')) };
  },
  topic(r){
```

Then find the worktree renderer's Batch chip line:

```javascript
      + (has(r.batch)?chipRow('Batch', chip('batch', r.batch, 'batch '+r.batch)):'')
```

Insert the Project chip **immediately after** it:

```javascript
      + (has(r.batch)?chipRow('Batch', chip('batch', r.batch, 'batch '+r.batch)):'')
      + (has(r.project)?chipRow('Project', chip('project', r.project, (IX.project.get(String(r.project))||{}).slug||('project '+r.project))):'')
```

- [ ] **Step 7: Run the test to verify it passes, then commit**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*ledger-explorer project entity*'`
Expected: PASS (1 test). The Project view now appears in the sidebar (ORDER-driven) with a live open-count, an overview tile, a faceted table, and a drawer that traverses project → phase → task → worktree; each worktree drawer links back up via a Project chip.

```bash
git add ledger-explorer.ps1 review-coverage.Tests.ps1
git commit -m "feat(hub): explorer Project entity + drawer traversal + worktree Project chip"
```

---

## Task 6: explorer phase JOURNEY + spec/plan markdown (spec unit 16)

**Files:**
- Modify: `ledger-explorer.ps1` (`.md` CSS ~line 393; a self-contained `mdLite` fn ~before `DETAIL` line 806; `DETAIL.project` return — the function added in Task 5)
- Test: `review-coverage.Tests.ps1`

- [ ] **Step 1: Write the failing test**

Append to `review-coverage.Tests.ps1`:

```powershell
Describe 'ledger-explorer project journey + spec/plan markdown' {
    BeforeAll { $script:expl = $PSCommandPath.Replace('review-coverage.Tests.ps1','ledger-explorer.ps1') }
    It 'embeds the spec payload + journey/mdLite renderers and (in node) renders markdown headings/bold/lists' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'neon' -Name 'Neon Snake' | Out-Null
        & sqlite3 $db "INSERT INTO phase(project_id,position,name,status) VALUES(1,1,'Scaffold','gated'),(1,2,'Play','pending');" | Out-Null
        $f = Join-Path $TestDrive 'spec.md'
        Set-Content -Path $f -Value "# Goal`n`nShip **it**.`n- one`n- two"
        & $script:rc project set-spec -DbPath $db -Slug 'neon' -File $f | Out-Null
        $html = Join-Path $TestDrive 'expl-md.html'
        & $script:expl -Database $db -Out $html -Repo 'acme/widgets' -NoOpen | Out-Null
        $txt = Get-Content $html -Raw
        $txt | Should -Match 'Phase journey'      # the JOURNEY section title is in the drawer source
        $txt | Should -Match 'function mdLite'    # the markdown renderer is present
        $txt | Should -Match '# Goal'             # the spec payload rides in DATA

        # Behavioral check: mdLite is a pure, self-contained fn — extract it between its markers and run in node.
        if (Get-Command node -ErrorAction SilentlyContinue) {
            $js = [regex]::Match($txt, '(?s)<script>(.*?)</script>').Groups[1].Value
            $s = $js.IndexOf('/* __MDLITE_START__ */'); $e = $js.IndexOf('/* __MDLITE_END__ */')
            $s | Should -BeGreaterThan 0 -Because 'the mdLite start marker must exist'
            $e | Should -BeGreaterThan $s -Because 'the mdLite end marker must follow the start'
            $fn = $js.Substring($s, $e - $s)
            $harness = $fn + "`nconsole.log(mdLite('# Goal\n\nShip **it**.\n- one\n- two'));"
            $jsFile = Join-Path $TestDrive 'md-harness.js'
            [System.IO.File]::WriteAllText($jsFile, $harness, (New-Object System.Text.UTF8Encoding($false)))
            $out = (& node $jsFile 2>&1) -join "`n"
            $LASTEXITCODE | Should -Be 0 -Because "node should evaluate mdLite: $out"
            $out | Should -Match '<h1>Goal</h1>'
            $out | Should -Match '<b>it</b>'
            $out | Should -Match '<li>one</li>'
            $out | Should -Match '<li>two</li>'
        } else {
            Write-Warning 'node not found; skipped mdLite behavioral render (spec payload + renderer presence still asserted)'
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*project journey + spec/plan markdown*'`
Expected: FAIL — there is no `mdLite` function and no "Phase journey" section yet.

- [ ] **Step 3: Add the `.md` CSS**

In `ledger-explorer.ps1`'s `<style>` block, find the `.longtext` rule:

```css
  .longtext{white-space:pre-wrap;background:#f8fafc;border:1px solid var(--line2);border-radius:8px;padding:10px 12px;
```

Insert the `.md` rules **immediately before** it (a compact style for rendered markdown):

```css
  .md{font-size:13px;line-height:1.5;color:#33405a}
  .md h1,.md h2,.md h3,.md h4{margin:.6em 0 .3em;color:#1c2330;line-height:1.25}
  .md h1{font-size:16px}.md h2{font-size:14.5px}.md h3{font-size:13.5px}.md h4{font-size:12.5px}
  .md p{margin:.4em 0}.md ul{margin:.3em 0 .3em 1.1em;padding:0}.md li{margin:.15em 0}
  .md code{background:#eef1f6;border-radius:4px;padding:0 4px;font-size:12px}
  .md pre{background:#f4f6fa;border:1px solid var(--line);border-radius:6px;padding:8px 10px;overflow:auto}
  .md pre code{background:none;padding:0}
```

- [ ] **Step 4: Add the self-contained `mdLite` markdown renderer**

In the embedded JS, find the `/* ---------- detail drawer ---------- */` marker and the `fields` helper that follows it:

```javascript
/* ---------- detail drawer ---------- */
function fields(pairs){ return `<div class="fields">`+pairs.filter(p=>has(p[1])||p[2]).map(p=>
```

Insert `mdLite` **between** the marker comment and `function fields`. It is deliberately self-contained (its own local `esc`) so the Pester node harness can run it in isolation, bounded by the two marker comments:

```javascript
/* ---------- detail drawer ---------- */
/* __MDLITE_START__ */
function mdLite(src){
  const esc=s=>String(s==null?'':s).replace(/[&<>]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;'}[c]));
  const inl=s=>esc(s).replace(/`([^`]+)`/g,'<code>$1</code>').replace(/\*\*([^*]+)\*\*/g,'<b>$1</b>');
  const lines=String(src==null?'':src).split(/\r?\n/); const out=[]; let inUl=false, inCode=false, buf=[];
  const flushP=()=>{ if(buf.length){ out.push('<p>'+buf.join(' ')+'</p>'); buf=[]; } };
  const closeUl=()=>{ if(inUl){ out.push('</ul>'); inUl=false; } };
  for(const ln of lines){
    if(/^```/.test(ln)){ if(inCode){ out.push('</code></pre>'); inCode=false; } else { flushP(); closeUl(); out.push('<pre><code>'); inCode=true; } continue; }
    if(inCode){ out.push(esc(ln)); continue; }
    const h=ln.match(/^(#{1,4})\s+(.*)$/);
    if(h){ flushP(); closeUl(); out.push('<h'+h[1].length+'>'+inl(h[2])+'</h'+h[1].length+'>'); continue; }
    const li=ln.match(/^\s*[-*]\s+(.*)$/);
    if(li){ flushP(); if(!inUl){ out.push('<ul>'); inUl=true; } out.push('<li>'+inl(li[1])+'</li>'); continue; }
    if(/^\s*$/.test(ln)){ flushP(); closeUl(); continue; }
    buf.push(inl(ln));
  }
  flushP(); closeUl(); if(inCode){ out.push('</code></pre>'); }
  return out.join('');
}
/* __MDLITE_END__ */
function fields(pairs){ return `<div class="fields">`+pairs.filter(p=>has(p[1])||p[2]).map(p=>
```

- [ ] **Step 5: Weave the phase JOURNEY and the spec/plan render into `DETAIL.project`**

In `DETAIL.project` (added in Task 5), find the `phaseBlocks` const and the `return {` that follows it:

```javascript
      return chipRow(`Phase ${esc(ph.position)} · ${esc(ph.name)} (${esc(ph.status)}) — tasks`, taskChips);
    }).join('');
    return { kind:'Project', title:`${r.slug} · ${r.name}`,
```

Insert the phase-JOURNEY builder **between** the `phaseBlocks` assignment and `return {` (reuses the issue-drawer `.tl/.ev/.when/.kk` timeline classes):

```javascript
      return chipRow(`Phase ${esc(ph.position)} · ${esc(ph.name)} (${esc(ph.status)}) — tasks`, taskChips);
    }).join('');
    // phase JOURNEY: pending -> gated -> active -> merged -> done, with per-phase task counts
    const journey = phs.length ? `<div class="dsec"><h4>Phase journey <span style="color:#c8cdd6">${phs.length}</span></h4><div class="tl">`+
      phs.map(ph=>{ const tks=tasksByPhase.get(String(ph.id))||[]; const merged=tks.filter(t=>t.status==='merged').length;
        return `<div class="ev"><b>P${esc(ph.position)} · ${esc(ph.name)}</b> <span class="badge st-${slug(ph.status)}">${esc(ph.status)}</span>${has(ph.goal)?' — '+esc(ph.goal):''}<span class="kk" style="color:#8a94a4"> · ${tks.length} task(s), ${merged} merged</span></div>`; }).join('')+`</div></div>` : '';
    return { kind:'Project', title:`${r.slug} · ${r.name}`,
```

Then find the end of `DETAIL.project`'s return value (the Worktrees chipRow that closes the object):

```javascript
      + phaseBlocks
      + chipRow('Worktrees', wts.map(w=>chip('worktree',w.name,w.name,w.status)).join('')) };
  },
  topic(r){
```

Replace it with (inserts the journey before the phase blocks and appends the markdown-rendered spec/plan):

```javascript
      + journey
      + phaseBlocks
      + chipRow('Worktrees', wts.map(w=>chip('worktree',w.name,w.name,w.status)).join(''))
      + (has(r.spec)?`<div class="dsec"><h4>Spec</h4><div class="md">${mdLite(r.spec)}</div></div>`:'')
      + (has(r.plan)?`<div class="dsec"><h4>Plan</h4><div class="md">${mdLite(r.plan)}</div></div>`:'') };
  },
  topic(r){
```

- [ ] **Step 6: Run the test to verify it passes**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*project journey + spec/plan markdown*'`
Expected: PASS (1 test — including the node behavioral render of `mdLite`).

- [ ] **Step 7: Run the WHOLE suite for a no-regression check, then commit**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed`
Expected: PASS — the six new project-visibility Describes pass **and every pre-existing Describe still passes** (the four surfaces are additive; `project = NULL` rows render exactly as before).

```bash
git add ledger-explorer.ps1 review-coverage.Tests.ps1
git commit -m "feat(hub): explorer phase JOURNEY + spec/plan markdown (mdLite) in the Project drawer"
```

---

## Self-review (done while writing — verify before executing)

**Spec coverage (Milestone 5 scope):**
- §15 `monitor` — project column on worktree rows + "Open projects" section → **Task 1**. ✅
- §16 explorer — Project entity + queries/dataJson/IX/ENTITIES/ORDER + drawer traversal project→phase→task→worktree + worktree "Project" chip → **Task 5**; phase JOURNEY timeline + spec/plan markdown render → **Task 6**. ✅
- §17 dashboard — "Open projects" section + worktree→project link → **Task 4**; `Get-ImpactMetrics` counts → **Task 2**; `impact` + `hub-digest.ps1` render → **Task 3**. ✅
- §18 tests — HTML node relationship/render assertions (Tasks 4–6), impact counts (Task 2) → covered. ✅
- §6/§9–14 (helpers, fire, prompts, bootstrapping) → shipped in M2–M4. §M6 docs → deferred (documented in Scope & roadmap). ✅

**Known gotchas encoded (from reading the codebase):**
- The two HTML generators embed data in a **single-quoted** here-string (`@'…'@`) where `$`/backticks are literal — all new JS goes inside it; all new `Get-Json` queries + `$dataJson` edits go in the PowerShell section above the template. Each task's steps place edits on the correct side. ✅
- Client-rendered surfaces are validated by **data-layer assertions on the embedded `DATA` JSON** (matching the existing batch-view/column tests) + a **node** exec of the pure `mdLite` fn (matching the existing `cell-harness.js` pattern) — never by string-matching post-`render()` `<table>` HTML. ✅
- `mdLite` is **self-contained** (its own local `esc`) and bounded by `/* __MDLITE_START__ */`…`/* __MDLITE_END__ */` so the node harness extracts + runs it with zero external deps (no fragile brace-counting). ✅
- The sidebar entry, overview tile, faceted table, and per-view `state` are all **`ORDER`-driven**, so adding `'projects'` to `ORDER` + the `projects` entity yields them automatically — no bespoke sidebar/overview code. ✅
- The monitor/dashboard project columns use `COALESCE((SELECT slug FROM project WHERE id=worktree.project),'')` so `project = NULL` renders empty (additive; no regression on ungrouped hubs). ✅
- `Get-ImpactMetrics` runs against an **init'd** ledger (the project/phase/task tables always exist post-`init`), so the new `count(*)` probes never hit a missing table. ✅
- `PhasesMerged` counts `status IN ('merged','done')` (a phase is "landed" once merged or advanced to done); `TasksMerged`/`ProjectsDone` use the exact terminal statuses (`'merged'`/`'done'`). Asserted in Task 2. ✅

**Type/name consistency:** the SQL column aliases (`phases`/`phases_done`/`tasks`/`tasks_done`/`planner`/`repo_kind`/`spec`/`plan`) match the JS field reads in the `projects` entity cols and `DETAIL.project`; the derived maps (`phasesByProject`/`tasksByPhase`/`targetsByTask`/`wtByProject`) are keyed by the same id strings used to look them up; `IX.project` is keyed by `id` (matching the entity `key:'id'`, `VIEW_TYPE.projects='project'`, and `openEntity` getter/bucket `project:'project'`). The impact object's six new members (`ProjectsTotal`/`ProjectsDone`/`PhasesTotal`/`PhasesMerged`/`TasksTotal`/`TasksMerged`) are the exact names read by `impact` (Task 3), `hub-digest.ps1` (Task 3), and the Task 2 test. No signature drift. ✅

---

## Execution handoff

Implement with **subagent-driven-development** (recommended) — one fresh subagent per task, two-stage review between tasks. The six tasks are independent and additive: Tasks 1–4 each touch one render surface + its test; Tasks 5–6 build the explorer Project view (5 = entity+traversal, 6 = journey+markdown), both ending green + committed. All run fully offline against `-DbPath`/`-Database` temp DBs (the HTML tasks additionally exec `node` when present, with a data-layer fallback). Each task ends green + committed on the `feat/project-tier-visibility` branch; after Task 6 the whole `review-coverage.Tests.ps1` suite is the regression gate. Then proceed to the Milestone 6 plan (Docs).
