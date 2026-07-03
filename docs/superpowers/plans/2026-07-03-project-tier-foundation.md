# Project Tier — Foundation (Milestone 1) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add the persisted `project → phase → task` tier to the SQLite ledger with full CRUD, the two hard gates (plan gate, phase gate), owned-path recording, and a `worktree.project` link — so an initiative's spec + plan + phases + tasks can be staged, approved, and read back entirely from the CLI.

**Architecture:** Extend the existing single-file command dispatcher `review-coverage.ps1` (a `switch ($Command)` with `$Sub` sub-switches) and its Pester suite. Four new tables (`project`, `phase`, `task`, `task_target`) are added to the idempotent `init` schema; three new command verbs (`project`, `phase`, `task`) mirror the existing `batch`/`issue` verbs exactly (same `Exec`/`Query`/`Scalar`/`q` helpers, the same `$PSBoundParameters.ContainsKey('Status')` guard, the same activity-logging). No launching, no GitHub, no `hub.config.json` needed — every command works against a `-DbPath` temp DB, so the whole milestone is unit-testable.

**Tech Stack:** PowerShell 7, SQLite (`sqlite3` CLI), Pester 5.7.1 (run from the saved module at `C:\mydev\pester-modules`; `Install-Module` does not work on this machine).

**Spec:** `docs/superpowers/specs/2026-07-03-projects-phases-tasks-design.md` (§1–§5 + §13 gates). This plan implements **Milestone 1 of the spec's 6-stage build order** (Rollout → "Suggested build order").

---

## Scope & roadmap

This plan is **Milestone 1 (Foundation)** only. It delivers a complete, tested, launch-free ledger tier. The remaining milestones (each its own plan, written when reached) are:

- **M2 — Execution:** `Get-ProjectPlan` + `Get-PhaseFirePlan` in `ledger-lib.ps1`; `new-worktree.ps1 -Task` mode; `fire-phase.ps1` (preview + fire). *Consumes M1's tables.*
- **M3 — Workflow:** the canonical planner + task-solver seed prompts; `new-project.ps1`; the gate/merge/advance runbook in `CLAUDE.md`.
- **M4 — Bootstrapping:** the `-NewRepo` path in `setup-hub.ps1`/`init-hub.ps1`.
- **M5 — Visibility:** `monitor` projects section; explorer Project view + phase JOURNEY; dashboard + digest.
- **M6 — Docs:** the "Project lane" section in `CLAUDE.md`; `WORKTREE.md` planner/task rules; directory entries.

**Deferred out of M1 (YAGNI):** `Get-ProjectPlan` (no consumer until M2 — M1's `project show` uses direct `Query` calls like `issue show`); anything that launches a window; the `monitor` projects section (M5).

## File structure

- **Modify `review-coverage.ps1`:**
  - Param block — add the shared project/phase/task params (Task 2).
  - `init` command — add the four `CREATE TABLE` statements + indexes + the `worktree.project` ADD-COLUMN migration (Task 1).
  - Add three new verbs to the top-level `switch ($Command)`: `'project'`, `'phase'`, `'task'` (each a `switch ($Sub)`), plus `-Project` on the existing `'register'` verb, plus four help lines in `default`.
- **Modify `review-coverage.Tests.ps1`:** one new `Describe` block per task (append at the end, before the final line).

No new files in this milestone.

---

## Task 1: Schema + migration (four tables + `worktree.project`)

**Files:**
- Modify: `review-coverage.ps1` (the `'init'` case — the `Exec @'…'@` heredoc ~lines 96–170, and the ADD-COLUMN migration ~lines 177–180)
- Test: `review-coverage.Tests.ps1` (append a new `Describe`)

- [ ] **Step 1: Write the failing test**

Append to `review-coverage.Tests.ps1`:

```powershell
Describe 'project tier schema' {
    It 'init creates the project, phase, task, and task_target tables' {
        $db = New-TempDb
        (& sqlite3 $db "SELECT count(*) FROM sqlite_master WHERE type='table' AND name IN ('project','phase','task','task_target');") | Should -Be '4'
    }
    It 'project has the expected columns' {
        $db = New-TempDb
        $cols = (& sqlite3 $db "SELECT name FROM pragma_table_info('project') ORDER BY name;") -join ','
        $cols | Should -Be 'created_at,id,intent,name,notes,plan,planner_worktree,repo_kind,slug,spec,status,synopsis,updated_at'
    }
    It 'status defaults are planning / pending / planned' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO project(slug,name) VALUES('p1','P1');" | Out-Null
        & sqlite3 $db "INSERT INTO phase(project_id,position,name) VALUES(1,1,'Ph1');" | Out-Null
        & sqlite3 $db "INSERT INTO task(project_id,phase_id,name) VALUES(1,1,'T1');" | Out-Null
        (& sqlite3 -separator '|' $db "SELECT (SELECT status FROM project WHERE id=1),(SELECT status FROM phase WHERE id=1),(SELECT status FROM task WHERE id=1);") | Should -Be 'planning|pending|planned'
    }
    It 'phase position is unique per project' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO project(slug,name) VALUES('p1','P1');" | Out-Null
        & sqlite3 $db "INSERT INTO phase(project_id,position,name) VALUES(1,1,'A');" | Out-Null
        { & sqlite3 $db "INSERT INTO phase(project_id,position,name) VALUES(1,1,'B');" 2>&1; if ($LASTEXITCODE -ne 0) { throw 'unique' } } | Should -Throw
    }
    It 'adds the worktree.project column and its index, idempotently' {
        $db = New-TempDb
        (& sqlite3 $db "SELECT count(*) FROM pragma_table_info('worktree') WHERE name='project';") | Should -Be '1'
        (& sqlite3 $db "SELECT count(*) FROM sqlite_master WHERE type='index' AND name='ix_worktree_project';") | Should -Be '1'
        { & $script:rc init -DbPath $db | Out-Null } | Should -Not -Throw
    }
    It 'migrates a pre-existing worktree table that lacks the project column' {
        $p = Join-Path $TestDrive ("oldp-" + [guid]::NewGuid().ToString('N') + ".db")
        & sqlite3 $p "CREATE TABLE worktree(id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE, wtype TEXT, issue INTEGER, branch TEXT, pr INTEGER, status TEXT DEFAULT 'registered', note TEXT);" | Out-Null
        & sqlite3 $p "INSERT INTO worktree(name,status) VALUES('old-wt','working');" | Out-Null
        & $script:rc init -DbPath $p | Out-Null
        (& sqlite3 $p "SELECT count(*) FROM pragma_table_info('worktree') WHERE name='project';") | Should -Be '1'
        (& sqlite3 -separator '|' $p "SELECT name,status,COALESCE(project,'null') FROM worktree WHERE name='old-wt';") | Should -Be 'old-wt|working|null'
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `Import-Module C:\mydev\pester-modules\Pester\5.7.1\Pester.psd1 -Force; Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*project tier schema*'`
Expected: FAIL — the four tables and the `worktree.project` column do not exist yet (`count(*) … IN (…)` returns `0`, not `4`).

- [ ] **Step 3: Add the tables + indexes to the `init` heredoc**

In `review-coverage.ps1`, inside the `Exec @'…'@` block, immediately **after** the `batch` table (the block ending `…created_at TEXT DEFAULT (datetime('now')), updated_at TEXT DEFAULT (datetime('now')));` for `batch`, ~line 157) and **before** the `CREATE INDEX` lines, insert:

```sql
CREATE TABLE IF NOT EXISTS project(
  id INTEGER PRIMARY KEY, slug TEXT NOT NULL UNIQUE, name TEXT NOT NULL, intent TEXT,
  status TEXT DEFAULT 'planning',        -- planning -> plan-gate -> approved -> in-progress -> done | aborted
  repo_kind TEXT DEFAULT 'existing',     -- existing | new
  spec TEXT, plan TEXT, synopsis TEXT, planner_worktree TEXT,
  created_at TEXT DEFAULT (datetime('now')), updated_at TEXT DEFAULT (datetime('now')), notes TEXT);
CREATE TABLE IF NOT EXISTS phase(
  id INTEGER PRIMARY KEY, project_id INTEGER NOT NULL, position INTEGER NOT NULL,
  name TEXT NOT NULL, goal TEXT,
  status TEXT DEFAULT 'pending',         -- pending -> gated -> active -> merged -> done | skipped
  gate_note TEXT,
  created_at TEXT DEFAULT (datetime('now')), updated_at TEXT DEFAULT (datetime('now')),
  UNIQUE(project_id, position));
CREATE TABLE IF NOT EXISTS task(
  id INTEGER PRIMARY KEY, project_id INTEGER NOT NULL, phase_id INTEGER NOT NULL,
  name TEXT NOT NULL, brief TEXT, track TEXT DEFAULT 'simple',
  status TEXT DEFAULT 'planned',         -- planned -> approved -> in-progress -> pr-open -> merged | dropped
  worktree TEXT, branch TEXT, pr INTEGER,
  created_at TEXT DEFAULT (datetime('now')), updated_at TEXT DEFAULT (datetime('now')), notes TEXT);
CREATE TABLE IF NOT EXISTS task_target(
  id INTEGER PRIMARY KEY, task_id INTEGER NOT NULL, path TEXT NOT NULL, ownership TEXT DEFAULT 'owns');
```

Then, alongside the other `CREATE INDEX IF NOT EXISTS` lines (before the closing `'@`), add:

```sql
CREATE INDEX IF NOT EXISTS ix_phase_project ON phase(project_id);
CREATE INDEX IF NOT EXISTS ix_task_phase ON task(phase_id);
CREATE INDEX IF NOT EXISTS ix_task_project ON task(project_id);
CREATE INDEX IF NOT EXISTS ix_task_target_task ON task_target(task_id);
```

- [ ] **Step 4: Add the `worktree.project` ADD-COLUMN migration**

In `review-coverage.ps1`, immediately **after** the existing `worktree.batch` migration lines (currently):

```powershell
        if ($wtHave -notcontains 'batch') { Exec "ALTER TABLE worktree ADD COLUMN batch INTEGER;" }
        Exec "CREATE INDEX IF NOT EXISTS ix_worktree_batch ON worktree(batch);"
```

insert (reusing the already-computed `$wtHave` snapshot):

```powershell
        if ($wtHave -notcontains 'project') { Exec "ALTER TABLE worktree ADD COLUMN project INTEGER;" }
        Exec "CREATE INDEX IF NOT EXISTS ix_worktree_project ON worktree(project);"
```

- [ ] **Step 5: Run the test to verify it passes, then commit**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*project tier schema*'`
Expected: PASS (6 tests).

```bash
git add review-coverage.ps1 review-coverage.Tests.ps1
git commit -m "feat(hub): project/phase/task ledger schema + worktree.project migration"
```

---

## Task 2: `project new` / `project list` (+ shared params)

**Files:**
- Modify: `review-coverage.ps1` (param block; add the `'project'` case to `switch ($Command)`)
- Test: `review-coverage.Tests.ps1`

- [ ] **Step 1: Write the failing test**

Append to `review-coverage.Tests.ps1`:

```powershell
Describe 'project new / list' {
    It 'creates a project with defaults (planning / existing)' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'neon-snake' -Name 'Neon Snake game' -Intent 'ship a playable game' | Out-Null
        (& sqlite3 -separator '|' $db "SELECT slug,name,status,repo_kind FROM project WHERE slug='neon-snake';") | Should -Be 'neon-snake|Neon Snake game|planning|existing'
    }
    It 'records repo_kind=new when requested' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p2' -Name 'P2' -RepoKind new | Out-Null
        (& sqlite3 $db "SELECT repo_kind FROM project WHERE slug='p2';") | Should -Be 'new'
    }
    It 'throws without -Name' {
        $db = New-TempDb
        { & $script:rc project new -DbPath $db -Slug 'x' } | Should -Throw
    }
    It 'writes a project activity row' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        (& sqlite3 $db "SELECT event FROM activity WHERE wtype='project' AND event='new';") | Should -Be 'new'
    }
    It 'list shows the project' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        $out = (& $script:rc project list -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'p1'
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*project new / list*'`
Expected: FAIL — there is no `'project'` command yet (the dispatcher hits `default`/help; no row is written, and the `-not $Name` case does not throw).

- [ ] **Step 3: Add the shared params**

In the `param(…)` block of `review-coverage.ps1`, add this line near the other typed params (e.g., after the `[string]$Expert, …$Rationale` line). These params serve **all** of the `project`/`phase`/`task` verbs in Tasks 2–10:

```powershell
    [string]$Slug, [string]$Name, [string]$Intent, [string]$RepoKind, [string]$Goal, [string]$Synopsis,   # project/phase fields
    [string]$Brief, [string]$File,                          # task brief (inline / imported); set-spec/set-plan file
    [int]$Position, [int]$Phase, [int]$Task, [int]$Project, # phase position; phase id; task id; worktree->project link
    [switch]$Force,                                         # override a gate (project approve / phase advance)
```

> Note: `-Worktree` (existing) doubles as `project set`'s planner-worktree field; `-Targets`/`-Reads` (existing) carry `task target`'s owned/read paths — no new params for those. **Do not** name any variable `$pid` — `$PID` is a PowerShell automatic variable; use `$projId` for a project id.

- [ ] **Step 4: Add the `'project'` verb with `new` + `list`**

In `review-coverage.ps1`, add a new case to the top-level `switch ($Command)` (place it after the `'batch'` case, before `'recommendations'`):

```powershell
    # ---- project tier: a persisted multi-phase initiative (project -> phase -> task -> worktree) ----
    'project' {
        switch ($Sub) {
            'new' {
                if (-not $Slug -or -not $Name) { throw "project new requires -Slug and -Name" }
                $rk = if ($RepoKind) { q $RepoKind } else { 'existing' }
                Exec "INSERT INTO project(slug,name,intent,repo_kind) VALUES('$(q $Slug)','$(q $Name)','$(q $Intent)','$rk');"
                $projId = (Scalar "SELECT id FROM project WHERE slug='$(q $Slug)';")
                Exec "INSERT INTO activity(worktree,wtype,event,detail) VALUES('orchestrator','project','new','$(q $Slug) (#$projId)');"
                Write-Host "project '$Slug' created (id $projId)." -ForegroundColor Green
            }
            'list' {
                Query @"
SELECT p.slug, substr(p.name,1,28) AS name, p.status,
  (SELECT count(*) FROM phase ph WHERE ph.project_id=p.id) AS phases,
  (SELECT count(*) FROM phase ph WHERE ph.project_id=p.id AND ph.status='done') AS ph_done,
  (SELECT count(*) FROM task t WHERE t.project_id=p.id) AS tasks,
  (SELECT count(*) FROM task t WHERE t.project_id=p.id AND t.status='merged') AS t_done
FROM project p ORDER BY p.id DESC LIMIT $N;
"@
            }
            default { Write-Host "project sub-commands: new -Slug s -Name n [-Intent i -RepoKind existing|new] | set -Slug s [...] | set-spec/set-plan -Slug s -File f | approve -Slug s | show -Slug s | list | plan -Slug s" }
        }
    }
```

- [ ] **Step 5: Run the test to verify it passes, then commit**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*project new / list*'`
Expected: PASS (5 tests).

```bash
git add review-coverage.ps1 review-coverage.Tests.ps1
git commit -m "feat(hub): project new/list verb + shared project-tier params"
```

---

## Task 3: `project set` / `project show` / `project plan`

**Files:**
- Modify: `review-coverage.ps1` (`'project'` sub-switch)
- Test: `review-coverage.Tests.ps1`

- [ ] **Step 1: Write the failing test**

Append to `review-coverage.Tests.ps1`:

```powershell
Describe 'project set / show' {
    It 'set does NOT change status unless -Status is bound (guards the proposed default)' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & $script:rc project set -DbPath $db -Slug 'p1' -Synopsis 'a game' | Out-Null
        (& sqlite3 -separator '|' $db "SELECT status,synopsis FROM project WHERE slug='p1';") | Should -Be 'planning|a game'
    }
    It 'set -Status transitions the project' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & $script:rc project set -DbPath $db -Slug 'p1' -Status plan-gate | Out-Null
        (& sqlite3 $db "SELECT status FROM project WHERE slug='p1';") | Should -Be 'plan-gate'
    }
    It 'set -Worktree records the planner worktree' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & $script:rc project set -DbPath $db -Slug 'p1' -Worktree 'planner-p1' | Out-Null
        (& sqlite3 $db "SELECT planner_worktree FROM project WHERE slug='p1';") | Should -Be 'planner-p1'
    }
    It 'show renders the project with its phases and tasks' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & sqlite3 $db "INSERT INTO phase(project_id,position,name) VALUES(1,1,'Scaffold');" | Out-Null
        & sqlite3 $db "INSERT INTO task(project_id,phase_id,name) VALUES(1,1,'init repo');" | Out-Null
        $out = (& $script:rc project show -DbPath $db -Slug 'p1' 6>&1) -join "`n"
        $out | Should -Match 'Scaffold'
        $out | Should -Match 'init repo'
    }
    It 'plan renders the spec and plan text' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & sqlite3 $db "UPDATE project SET spec='the-spec-body', plan='the-plan-body' WHERE slug='p1';" | Out-Null
        $out = (& $script:rc project plan -DbPath $db -Slug 'p1' 6>&1) -join "`n"
        $out | Should -Match 'the-spec-body'
        $out | Should -Match 'the-plan-body'
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*project set / show*'`
Expected: FAIL — `set`/`show`/`plan` subs are unimplemented (fall to the `project` `default` help; assertions fail).

- [ ] **Step 3: Add `set`, `show`, `plan` to the `'project'` sub-switch**

Insert these three sub-cases into the `switch ($Sub)` of the `'project'` verb (before `default`):

```powershell
            'set' {
                if (-not $Slug) { throw "project set requires -Slug" }
                $sets = @("updated_at=datetime('now')")
                if ($PSBoundParameters.ContainsKey('Status')) { $sets += "status='$(q $Status)'" }
                if ($Synopsis) { $sets += "synopsis='$(q $Synopsis)'" }
                if ($Worktree) { $sets += "planner_worktree='$(q $Worktree)'" }
                if ($Note) { $sets += "notes='$(q $Note)'" }
                Exec "UPDATE project SET $($sets -join ', ') WHERE slug='$(q $Slug)';"
                $chg = if ($PSBoundParameters.ContainsKey('Status')) { " -> $(q $Status)" } else { '' }
                Exec "INSERT INTO activity(worktree,wtype,event,detail) VALUES('orchestrator','project','set','$(q $Slug)$chg');"
                Write-Host "project '$Slug' updated." -ForegroundColor Green
            }
            'show' {
                if (-not $Slug) { throw "project show requires -Slug" }
                Query "SELECT slug, name, status, repo_kind, COALESCE(synopsis,'') AS synopsis, COALESCE(planner_worktree,'') AS planner FROM project WHERE slug='$(q $Slug)';"
                Write-Host "`n-- phases --" -ForegroundColor DarkGray
                Query "SELECT position AS pos, name, status, COALESCE(goal,'') AS goal FROM phase WHERE project_id=(SELECT id FROM project WHERE slug='$(q $Slug)') ORDER BY position;"
                Write-Host "`n-- tasks --" -ForegroundColor DarkGray
                Query @"
SELECT ph.position AS ph, t.id, substr(t.name,1,30) AS name, t.track, t.status, COALESCE(t.worktree,'') AS worktree, COALESCE(t.pr,'') AS pr
FROM task t JOIN phase ph ON ph.id=t.phase_id
WHERE t.project_id=(SELECT id FROM project WHERE slug='$(q $Slug)') ORDER BY ph.position, t.id;
"@
                Write-Host "`n-- spec (first 400 chars) --" -ForegroundColor DarkGray
                Query "SELECT COALESCE(substr(spec,1,400),'(none)') AS spec FROM project WHERE slug='$(q $Slug)';"
            }
            'plan' {
                if (-not $Slug) { throw "project plan requires -Slug" }
                Write-Host "=== SPEC ===" -ForegroundColor Cyan
                Query "SELECT COALESCE(spec,'(no spec)') AS spec FROM project WHERE slug='$(q $Slug)';"
                Write-Host "`n=== PLAN ===" -ForegroundColor Cyan
                Query "SELECT COALESCE(plan,'(no plan)') AS plan FROM project WHERE slug='$(q $Slug)';"
            }
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*project set / show*'`
Expected: PASS (5 tests).

- [ ] **Step 5: Commit**

```bash
git add review-coverage.ps1 review-coverage.Tests.ps1
git commit -m "feat(hub): project set/show/plan verbs"
```

---

## Task 4: `project set-spec` / `project set-plan` (file import)

**Files:**
- Modify: `review-coverage.ps1` (`'project'` sub-switch)
- Test: `review-coverage.Tests.ps1`

- [ ] **Step 1: Write the failing test**

Append to `review-coverage.Tests.ps1`:

```powershell
Describe 'project set-spec / set-plan (file import)' {
    It 'imports a multi-line markdown file (with an apostrophe) into the spec column' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        $f = Join-Path $TestDrive 'spec.md'
        Set-Content -Path $f -Value "# Spec`n`nGoal: build it.`nIt's got an apostrophe."
        & $script:rc project set-spec -DbPath $db -Slug 'p1' -File $f | Out-Null
        $spec = (& sqlite3 $db "SELECT spec FROM project WHERE slug='p1';") -join "`n"
        $spec | Should -Match '# Spec'
        $spec | Should -Match 'apostrophe'
    }
    It 'set-plan imports into the plan column' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        $f = Join-Path $TestDrive 'plan.md'
        Set-Content -Path $f -Value 'phase 1: scaffold'
        & $script:rc project set-plan -DbPath $db -Slug 'p1' -File $f | Out-Null
        ((& sqlite3 $db "SELECT plan FROM project WHERE slug='p1';") -join "`n") | Should -Match 'scaffold'
    }
    It 'throws when the file does not exist' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        { & $script:rc project set-spec -DbPath $db -Slug 'p1' -File (Join-Path $TestDrive 'nope.md') } | Should -Throw
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*set-spec / set-plan*'`
Expected: FAIL — `set-spec`/`set-plan` are unimplemented.

- [ ] **Step 3: Add `set-spec` and `set-plan`**

Insert into the `'project'` `switch ($Sub)` (before `default`). The content is piped to `sqlite3` via stdin inside `Exec`, so multi-line/large markdown is safe; `q` escapes embedded single-quotes:

```powershell
            'set-spec' {
                if (-not $Slug -or -not $File) { throw "project set-spec requires -Slug and -File <path>" }
                if (-not (Test-Path $File)) { throw "spec file not found: $File" }
                $content = Get-Content -Raw -Path $File
                Exec "UPDATE project SET spec='$(q $content)', updated_at=datetime('now') WHERE slug='$(q $Slug)';"
                Write-Host "project '$Slug' spec set ($("$content".Length) chars)." -ForegroundColor Green
            }
            'set-plan' {
                if (-not $Slug -or -not $File) { throw "project set-plan requires -Slug and -File <path>" }
                if (-not (Test-Path $File)) { throw "plan file not found: $File" }
                $content = Get-Content -Raw -Path $File
                Exec "UPDATE project SET plan='$(q $content)', updated_at=datetime('now') WHERE slug='$(q $Slug)';"
                Write-Host "project '$Slug' plan set ($("$content".Length) chars)." -ForegroundColor Green
            }
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*set-spec / set-plan*'`
Expected: PASS (3 tests).

- [ ] **Step 5: Commit**

```bash
git add review-coverage.ps1 review-coverage.Tests.ps1
git commit -m "feat(hub): project set-spec/set-plan (in-ledger doc import)"
```

---

## Task 5: `phase add` / `phase set`

**Files:**
- Modify: `review-coverage.ps1` (new `'phase'` verb)
- Test: `review-coverage.Tests.ps1`

- [ ] **Step 1: Write the failing test**

Append to `review-coverage.Tests.ps1`:

```powershell
Describe 'phase add / set' {
    It 'adds a phase (pending by default) to a project' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 1 -Name 'Scaffold' -Goal 'repo + CI' | Out-Null
        (& sqlite3 -separator '|' $db "SELECT position,name,status,goal FROM phase WHERE project_id=1 AND position=1;") | Should -Be '1|Scaffold|pending|repo + CI'
    }
    It 'rejects a duplicate position' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 1 -Name 'A' | Out-Null
        { & $script:rc phase add -DbPath $db -Slug 'p1' -Position 1 -Name 'B' } | Should -Throw
    }
    It 'set updates a phase status' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 1 -Name 'A' | Out-Null
        & $script:rc phase set -DbPath $db -Id 1 -Status merged | Out-Null
        (& sqlite3 $db "SELECT status FROM phase WHERE id=1;") | Should -Be 'merged'
    }
    It 'throws when the project is unknown' {
        $db = New-TempDb
        { & $script:rc phase add -DbPath $db -Slug 'ghost' -Position 1 -Name 'A' } | Should -Throw
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*phase add / set*'`
Expected: FAIL — no `'phase'` command yet.

- [ ] **Step 3: Add the `'phase'` verb with `add` + `set`**

Add a new case to the top-level `switch ($Command)` (after `'project'`):

```powershell
    # ---- phases: ordered stages of a project (the fire unit) ----
    'phase' {
        switch ($Sub) {
            'add' {
                if (-not $Slug -or $Position -lt 1 -or -not $Name) { throw "phase add requires -Slug (project), -Position (>=1), -Name" }
                $projId = (Scalar "SELECT id FROM project WHERE slug='$(q $Slug)';")
                if (-not $projId) { throw "no project with slug '$Slug'" }
                Exec "INSERT INTO phase(project_id,position,name,goal) VALUES($projId,$Position,'$(q $Name)','$(q $Goal)');"
                Write-Host "phase $Position '$Name' added to '$Slug'." -ForegroundColor Green
            }
            'set' {
                if (-not $Id) { throw "phase set requires -Id <phase id>" }
                $sets = @("updated_at=datetime('now')")
                if ($PSBoundParameters.ContainsKey('Status')) { $sets += "status='$(q $Status)'" }
                if ($Name) { $sets += "name='$(q $Name)'" }
                if ($Goal) { $sets += "goal='$(q $Goal)'" }
                if ($Note) { $sets += "gate_note='$(q $Note)'" }
                Exec "UPDATE phase SET $($sets -join ', ') WHERE id=$Id;"
                Write-Host "phase #$Id updated." -ForegroundColor Green
            }
            default { Write-Host "phase sub-commands: add -Slug p -Position N -Name '..' [-Goal '..'] | set -Id N [-Status .. -Name .. -Goal .. -Note ..] | advance -Slug p" }
        }
    }
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*phase add / set*'`
Expected: PASS (4 tests).

- [ ] **Step 5: Commit**

```bash
git add review-coverage.ps1 review-coverage.Tests.ps1
git commit -m "feat(hub): phase add/set verb"
```

---

## Task 6: `phase advance` (the phase gate)

**Files:**
- Modify: `review-coverage.ps1` (`'phase'` sub-switch)
- Test: `review-coverage.Tests.ps1`

- [ ] **Step 1: Write the failing test**

Append to `review-coverage.Tests.ps1`:

```powershell
Describe 'phase advance (phase gate)' {
    It 'advances a merged phase to done and gates the next' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 1 -Name 'A' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 2 -Name 'B' | Out-Null
        & $script:rc phase set -DbPath $db -Id 1 -Status merged | Out-Null
        & $script:rc phase advance -DbPath $db -Slug 'p1' | Out-Null
        (& sqlite3 -separator '|' $db "SELECT (SELECT status FROM phase WHERE position=1 AND project_id=1),(SELECT status FROM phase WHERE position=2 AND project_id=1);") | Should -Be 'done|gated'
    }
    It 'refuses to advance a phase that is not merged (without -Force)' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 1 -Name 'A' | Out-Null
        { & $script:rc phase advance -DbPath $db -Slug 'p1' } | Should -Throw
    }
    It 'advances a non-merged phase with -Force' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 1 -Name 'A' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 2 -Name 'B' | Out-Null
        & $script:rc phase advance -DbPath $db -Slug 'p1' -Force | Out-Null
        (& sqlite3 $db "SELECT status FROM phase WHERE position=2 AND project_id=1;") | Should -Be 'gated'
    }
    It 'marks the project done when the last phase advances' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 1 -Name 'A' | Out-Null
        & $script:rc phase set -DbPath $db -Id 1 -Status merged | Out-Null
        & $script:rc phase advance -DbPath $db -Slug 'p1' | Out-Null
        (& sqlite3 $db "SELECT status FROM project WHERE slug='p1';") | Should -Be 'done'
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*phase advance*'`
Expected: FAIL — `advance` is unimplemented.

- [ ] **Step 3: Add `advance` to the `'phase'` sub-switch**

Insert into the `'phase'` `switch ($Sub)` (before `default`):

```powershell
            'advance' {
                if (-not $Slug) { throw "phase advance requires -Slug (project)" }
                $projId = (Scalar "SELECT id FROM project WHERE slug='$(q $Slug)';")
                if (-not $projId) { throw "no project with slug '$Slug'" }
                $curLine = (Scalar "SELECT id||'|'||position||'|'||status FROM phase WHERE project_id=$projId AND status NOT IN ('done','skipped') ORDER BY position LIMIT 1;")
                if (-not $curLine) { throw "project '$Slug' has no advanceable phase (all done/skipped)" }
                $curId, $curPos, $curStatus = $curLine -split '\|'
                if ($curStatus -ne 'merged' -and -not $Force) { throw "phase $curPos is '$curStatus', not 'merged'; merge its tasks first, or pass -Force" }
                Exec "UPDATE phase SET status='done', updated_at=datetime('now') WHERE id=$curId;"
                $nextId = (Scalar "SELECT id FROM phase WHERE project_id=$projId AND position>$curPos AND status='pending' ORDER BY position LIMIT 1;")
                if ($nextId) {
                    Exec "UPDATE phase SET status='gated', updated_at=datetime('now') WHERE id=$nextId;"
                    Exec "INSERT INTO activity(worktree,wtype,event,detail) VALUES('orchestrator','project','advance','$(q $Slug): phase $curPos done -> next gated');"
                    Write-Host "phase $curPos done; next phase gated." -ForegroundColor Green
                } else {
                    Exec "UPDATE project SET status='done', updated_at=datetime('now') WHERE id=$projId;"
                    Exec "INSERT INTO activity(worktree,wtype,event,detail) VALUES('orchestrator','project','done','$(q $Slug): all phases complete');"
                    Write-Host "phase $curPos done; project '$Slug' complete." -ForegroundColor Green
                }
            }
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*phase advance*'`
Expected: PASS (4 tests).

- [ ] **Step 5: Commit**

```bash
git add review-coverage.ps1 review-coverage.Tests.ps1
git commit -m "feat(hub): phase advance (phase gate + project completion)"
```

---

## Task 7: `task add` / `task set`

**Files:**
- Modify: `review-coverage.ps1` (new `'task'` verb)
- Test: `review-coverage.Tests.ps1`

- [ ] **Step 1: Write the failing test**

Append to `review-coverage.Tests.ps1`:

```powershell
Describe 'task add / set' {
    It 'adds a simple task (planned) to a phase' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 1 -Name 'A' | Out-Null
        & $script:rc task add -DbPath $db -Phase 1 -Name 'scaffold vite' -Brief 'set up the toolchain' | Out-Null
        (& sqlite3 -separator '|' $db "SELECT project_id,phase_id,name,track,status FROM task WHERE id=1;") | Should -Be '1|1|scaffold vite|simple|planned'
    }
    It 'imports a brief from a file and records the track' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 1 -Name 'A' | Out-Null
        $f = Join-Path $TestDrive 'brief.md'
        Set-Content -Path $f -Value "Build the renderer.`nUse canvas."
        & $script:rc task add -DbPath $db -Phase 1 -Name 'renderer' -File $f -Track complex | Out-Null
        (& sqlite3 $db "SELECT track FROM task WHERE id=1;") | Should -Be 'complex'
        ((& sqlite3 $db "SELECT brief FROM task WHERE id=1;") -join "`n") | Should -Match 'canvas'
    }
    It 'set records the spawned worktree, branch, pr, and status' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 1 -Name 'A' | Out-Null
        & $script:rc task add -DbPath $db -Phase 1 -Name 't' | Out-Null
        & $script:rc task set -DbPath $db -Id 1 -Status pr-open -Worktree 'task-1-t' -Branch 'feat/task-1-t' -Pr 42 | Out-Null
        (& sqlite3 -separator '|' $db "SELECT status,worktree,branch,pr FROM task WHERE id=1;") | Should -Be 'pr-open|task-1-t|feat/task-1-t|42'
    }
    It 'throws when the phase is unknown' {
        $db = New-TempDb
        { & $script:rc task add -DbPath $db -Phase 99 -Name 't' } | Should -Throw
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*task add / set*'`
Expected: FAIL — no `'task'` command yet.

- [ ] **Step 3: Add the `'task'` verb with `add` + `set`**

Add a new case to the top-level `switch ($Command)` (after `'phase'`). Note: `task add` reads back the new id via `last_insert_rowid()` **in the same `sqlite3` connection** as the INSERT (a separate `Scalar` call is a new connection and would return 0), because `task` has no natural unique key:

```powershell
    # ---- tasks: a file-disjoint piece of a phase (one worktree each) ----
    'task' {
        switch ($Sub) {
            'add' {
                if (-not $Phase -or -not $Name) { throw "task add requires -Phase <phase id> and -Name" }
                $projId = (Scalar "SELECT project_id FROM phase WHERE id=$Phase;")
                if (-not $projId) { throw "no phase with id $Phase" }
                $briefText = if ($File) { if (-not (Test-Path $File)) { throw "brief file not found: $File" }; Get-Content -Raw -Path $File } else { $Brief }
                $tk = if ($Track) { q $Track } else { 'simple' }
                $taskId = ("INSERT INTO task(project_id,phase_id,name,brief,track) VALUES($projId,$Phase,'$(q $Name)','$(q $briefText)','$tk'); SELECT last_insert_rowid();" | & sqlite3 -cmd ".timeout 8000" $db)
                if ($LASTEXITCODE -ne 0) { throw "task insert failed (exit $LASTEXITCODE)" }
                Write-Host "task '$Name' added to phase $Phase (id $taskId)." -ForegroundColor Green
            }
            'set' {
                if (-not $Id) { throw "task set requires -Id <task id>" }
                $sets = @("updated_at=datetime('now')")
                if ($PSBoundParameters.ContainsKey('Status')) { $sets += "status='$(q $Status)'" }
                if ($Worktree) { $sets += "worktree='$(q $Worktree)'" }
                if ($Branch) { $sets += "branch='$(q $Branch)'" }
                if ($Pr -gt 0) { $sets += "pr=$Pr" }
                if ($Note) { $sets += "notes='$(q $Note)'" }
                Exec "UPDATE task SET $($sets -join ', ') WHERE id=$Id;"
                Write-Host "task #$Id updated." -ForegroundColor Green
            }
            default { Write-Host "task sub-commands: add -Phase <phaseId> -Name '..' [-Brief '..' | -File brief.md] [-Track simple|complex] | set -Id N [-Status .. -Worktree .. -Branch .. -Pr M -Note ..] | target -Task N -Targets 'a;b' [-Reads 'c']" }
        }
    }
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*task add / set*'`
Expected: PASS (4 tests).

- [ ] **Step 5: Commit**

```bash
git add review-coverage.ps1 review-coverage.Tests.ps1
git commit -m "feat(hub): task add/set verb"
```

---

## Task 8: `task target` (owned/read paths)

**Files:**
- Modify: `review-coverage.ps1` (`'task'` sub-switch)
- Test: `review-coverage.Tests.ps1`

- [ ] **Step 1: Write the failing test**

Append to `review-coverage.Tests.ps1`:

```powershell
Describe 'task target' {
    It 'records owned and read paths (separator-split, like issue record-review)' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 1 -Name 'A' | Out-Null
        & $script:rc task add -DbPath $db -Phase 1 -Name 't' | Out-Null
        & $script:rc task target -DbPath $db -Task 1 -Targets 'src/a.ts; src/b.ts' -Reads 'src/main.ts' | Out-Null
        (& sqlite3 $db "SELECT count(*) FROM task_target WHERE task_id=1 AND ownership='owns';") | Should -Be '2'
        (& sqlite3 $db "SELECT path FROM task_target WHERE task_id=1 AND ownership='reads';") | Should -Be 'src/main.ts'
    }
    It 're-running replaces the prior targets (idempotent)' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 1 -Name 'A' | Out-Null
        & $script:rc task add -DbPath $db -Phase 1 -Name 't' | Out-Null
        & $script:rc task target -DbPath $db -Task 1 -Targets 'src/a.ts' | Out-Null
        & $script:rc task target -DbPath $db -Task 1 -Targets 'src/c.ts' | Out-Null
        (& sqlite3 $db "SELECT group_concat(path) FROM task_target WHERE task_id=1;") | Should -Be 'src/c.ts'
    }
    It 'throws without -Task' {
        $db = New-TempDb
        { & $script:rc task target -DbPath $db -Targets 'src/a.ts' } | Should -Throw
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*task target*'`
Expected: FAIL — `target` is unimplemented.

- [ ] **Step 3: Add `target` to the `'task'` sub-switch**

Insert into the `'task'` `switch ($Sub)` (before `default`). This mirrors `issue record-review`'s path handling (delete-then-insert, `[;,]`-split):

```powershell
            'target' {
                if (-not $Task) { throw "task target requires -Task <task id>" }
                Exec "DELETE FROM task_target WHERE task_id=$Task;"
                foreach ($p in @($Targets -split '[;,]' | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
                    Exec "INSERT INTO task_target(task_id,path,ownership) VALUES($Task,'$(q $p)','owns');"
                }
                foreach ($p in @($Reads -split '[;,]' | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
                    Exec "INSERT INTO task_target(task_id,path,ownership) VALUES($Task,'$(q $p)','reads');"
                }
                $owns = (Scalar "SELECT count(*) FROM task_target WHERE task_id=$Task AND ownership='owns';")
                Write-Host "task #$Task targets set ($owns owned)." -ForegroundColor Green
            }
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*task target*'`
Expected: PASS (3 tests).

- [ ] **Step 5: Commit**

```bash
git add review-coverage.ps1 review-coverage.Tests.ps1
git commit -m "feat(hub): task target (owned/read path recording)"
```

---

## Task 9: `project approve` (the plan gate)

**Files:**
- Modify: `review-coverage.ps1` (`'project'` sub-switch)
- Test: `review-coverage.Tests.ps1`

- [ ] **Step 1: Write the failing test**

Append to `review-coverage.Tests.ps1`:

```powershell
Describe 'project approve (plan gate)' {
    It 'transitions plan-gate -> approved and gates the first phase only' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 1 -Name 'A' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 2 -Name 'B' | Out-Null
        & $script:rc project set -DbPath $db -Slug 'p1' -Status plan-gate | Out-Null
        & $script:rc project approve -DbPath $db -Slug 'p1' | Out-Null
        (& sqlite3 -separator '|' $db "SELECT (SELECT status FROM project WHERE slug='p1'),(SELECT status FROM phase WHERE position=1 AND project_id=1),(SELECT status FROM phase WHERE position=2 AND project_id=1);") | Should -Be 'approved|gated|pending'
    }
    It 'refuses to approve a project not at plan-gate (without -Force)' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        { & $script:rc project approve -DbPath $db -Slug 'p1' } | Should -Throw
    }
    It 'approves from any status with -Force' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 1 -Name 'A' | Out-Null
        & $script:rc project approve -DbPath $db -Slug 'p1' -Force | Out-Null
        (& sqlite3 $db "SELECT status FROM project WHERE slug='p1';") | Should -Be 'approved'
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*project approve*'`
Expected: FAIL — `approve` is unimplemented.

- [ ] **Step 3: Add `approve` to the `'project'` sub-switch**

Insert into the `'project'` `switch ($Sub)` (before `default`):

```powershell
            'approve' {
                if (-not $Slug) { throw "project approve requires -Slug" }
                $cur = (Scalar "SELECT status FROM project WHERE slug='$(q $Slug)';")
                if (-not $cur) { throw "no project with slug '$Slug'" }
                if ($cur -ne 'plan-gate' -and -not $Force) { throw "project '$Slug' is '$cur', not 'plan-gate'; the planner must stage the plan and set -Status plan-gate first (or pass -Force)" }
                $projId = (Scalar "SELECT id FROM project WHERE slug='$(q $Slug)';")
                Exec "UPDATE project SET status='approved', updated_at=datetime('now') WHERE id=$projId;"
                Exec "UPDATE phase SET status='gated', updated_at=datetime('now') WHERE project_id=$projId AND position=(SELECT MIN(position) FROM phase WHERE project_id=$projId);"
                Exec "INSERT INTO activity(worktree,wtype,event,detail) VALUES('orchestrator','project','approve','$(q $Slug)');"
                Write-Host "project '$Slug' approved; phase 1 gated (clear to fire)." -ForegroundColor Green
            }
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*project approve*'`
Expected: PASS (3 tests).

- [ ] **Step 5: Commit**

```bash
git add review-coverage.ps1 review-coverage.Tests.ps1
git commit -m "feat(hub): project approve (plan gate -> gates phase 1)"
```

---

## Task 10: `register -Project` (worktree link)

**Files:**
- Modify: `review-coverage.ps1` (the existing `'register'` case, ~lines 402–417)
- Test: `review-coverage.Tests.ps1`

- [ ] **Step 1: Write the failing test**

Append to `review-coverage.Tests.ps1`:

```powershell
Describe 'register -Project' {
    It 'stamps worktree.project' {
        $db = New-TempDb
        & $script:rc register -DbPath $db -Worktree 'planner-p1' -WType planner -Branch 'plan/p1' -Project 3 | Out-Null
        (& sqlite3 $db "SELECT project FROM worktree WHERE name='planner-p1';") | Should -Be '3'
    }
    It 'without -Project leaves project NULL' {
        $db = New-TempDb
        & $script:rc register -DbPath $db -Worktree 'w' -WType solver -Issue 9 -Branch 'b' | Out-Null
        (& sqlite3 $db "SELECT COALESCE(project,'null') FROM worktree WHERE name='w';") | Should -Be 'null'
    }
    It 'composes with -Batch (both stamped)' {
        $db = New-TempDb
        & $script:rc register -DbPath $db -Worktree 'w' -WType solver -Issue 9 -Branch 'b' -Batch 5 -Project 3 | Out-Null
        (& sqlite3 -separator '|' $db "SELECT batch,project FROM worktree WHERE name='w';") | Should -Be '5|3'
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*register -Project*'`
Expected: FAIL — `-Project` is ignored (column populated as NULL / the compose test returns `5|null`). (`$Project` was already added to the param block in Task 2, so the call binds but has no effect yet.)

- [ ] **Step 3: Wire `-Project` into the `register` upsert**

In the `'register'` case, find the batch-column helpers:

```powershell
        $bCol = if ($Batch -gt 0) { ',batch' } else { '' }
        $bVal = if ($Batch -gt 0) { ",$Batch" } else { '' }
        $bSet = if ($Batch -gt 0) { ', batch=excluded.batch' } else { '' }
```

Add the parallel project helpers right after them:

```powershell
        $pCol = if ($Project -gt 0) { ',project' } else { '' }
        $pVal = if ($Project -gt 0) { ",$Project" } else { '' }
        $pSet = if ($Project -gt 0) { ', project=excluded.project' } else { '' }
```

Then update the `Exec "INSERT INTO worktree(…)"` statement to include `$pCol`/`$pVal`/`$pSet` alongside the batch ones — the columns list becomes `…updated_at$bCol$pCol)`, the values list `…datetime('now')$bVal$pVal)`, and the `DO UPDATE SET` tail `…updated_at=datetime('now')$bSet$pSet;`:

```powershell
        Exec "INSERT INTO worktree(name,wtype,issue,branch,status,note,updated_at$bCol$pCol) VALUES('$wt','$wt2',$(NullableInt $primary),'$(q $Branch)','registered','$(q $Note)',datetime('now')$bVal$pVal) ON CONFLICT(name) DO UPDATE SET wtype=excluded.wtype, issue=excluded.issue, branch=excluded.branch, updated_at=datetime('now')$bSet$pSet;"
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*register -Project*'`
Expected: PASS (3 tests).

- [ ] **Step 5: Commit**

```bash
git add review-coverage.ps1 review-coverage.Tests.ps1
git commit -m "feat(hub): register -Project (worktree->project link)"
```

---

## Task 11: Help text for the project lane

**Files:**
- Modify: `review-coverage.ps1` (the `default` case, ~lines 794–805)
- Test: `review-coverage.Tests.ps1`

- [ ] **Step 1: Write the failing test**

Append to `review-coverage.Tests.ps1`:

```powershell
Describe 'help lists the project lane' {
    It 'the default help mentions project / phase / task' {
        $db = New-TempDb
        $out = (& $script:rc help -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'project new'
        $out | Should -Match 'phase add'
        $out | Should -Match 'task add'
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed -FullNameFilter '*help lists the project lane*'`
Expected: FAIL — the help block does not mention the project lane yet.

- [ ] **Step 3: Add the help lines**

In the `default` case's `Write-Host` block (after the existing `issue …` help lines), add:

```powershell
        Write-Host "  project  : project new -Slug s -Name n [-Intent i -RepoKind existing|new] | set -Slug s [-Status .. -Synopsis .. -Worktree planner -Note ..]"
        Write-Host "             project set-spec -Slug s -File spec.md | set-plan -Slug s -File plan.md | approve -Slug s | show -Slug s | list | plan -Slug s"
        Write-Host "  phase    : phase add -Slug s -Position N -Name n [-Goal g] | set -Id N [-Status .. -Name .. -Goal .. -Note ..] | advance -Slug s"
        Write-Host "  task     : task add -Phase <phaseId> -Name n [-Brief '..' | -File brief.md -Track simple|complex] | set -Id N [-Status .. -Worktree .. -Branch .. -Pr M] | target -Task N -Targets 'a;b' [-Reads 'c']"
```

- [ ] **Step 4: Run the test to verify it passes, and run the WHOLE suite for a no-regression check**

Run: `Invoke-Pester -Path .\review-coverage.Tests.ps1 -Output Detailed`
Expected: PASS — the new project-lane Describe passes **and every pre-existing Describe still passes** (no regression from the schema/param/register changes).

- [ ] **Step 5: Commit**

```bash
git add review-coverage.ps1 review-coverage.Tests.ps1
git commit -m "feat(hub): project-lane help text"
```

---

## Self-review (done while writing — verify before executing)

**Spec coverage (Milestone 1 scope):**
- §1 schema + `worktree.project` migration → Task 1. ✅
- §2 `project new/set/set-spec/set-plan/approve/show/list/plan` → Tasks 2, 3, 4, 9. ✅
- §3 `phase add/set/advance` → Tasks 5, 6. ✅
- §4 `task add/set/target` → Tasks 7, 8. ✅
- §5 `register -Project` → Task 10. ✅
- §13 plan gate (`project approve`) + phase gate (`phase advance`) → Tasks 9, 6. ✅
- §6 `Get-ProjectPlan`, §9–10 `fire-phase`, §11–12 prompts, §14 bootstrapping, §15–17 monitor/explorer/dashboard, §18 the fire-plan tests → **deferred to M2–M6** (documented in Scope & roadmap). ✅

**Known gotchas encoded (from reading the codebase):**
- `$Status` defaults to `'proposed'` → every `set`/`add` guards with `$PSBoundParameters.ContainsKey('Status')` (Tasks 3, 5, 7). A test asserts status is untouched by a non-status `set` (Task 3). ✅
- `$PID` is a PowerShell automatic variable → the plan uses `$projId`, never `$pid` (Task 2 note). ✅
- `last_insert_rowid()` is per-connection → `task add` reads it back **inside the same `sqlite3` invocation** as the INSERT (Task 7); `project`/`phase` use natural keys (`slug`, `project_id`+`position`) that work across connections. ✅
- Native `sqlite3` failure does not trip `$ErrorActionPreference` → `Exec` checks `$LASTEXITCODE`; the one raw invocation in Task 7 checks it explicitly. ✅
- Multi-line/large doc import is piped via stdin (not a CLI arg) → safe for big markdown; `q` escapes single-quotes (Task 4 test asserts an apostrophe round-trips). ✅

**Type/name consistency:** `Get-Content -Raw` used for both spec/plan and task-brief import; `$Targets`/`$Reads` reused for `task target` (matching `issue record-review`); slug is the project handle throughout; phase identified by `-Slug`+`-Position` (add) or `-Id` (set); task by `-Phase` (add) or `-Id` (set) or `-Task` (target). No signature drift between tasks. ✅

---

## Execution handoff

Implement with **subagent-driven-development** (recommended) — one fresh subagent per task, review between tasks. All 11 tasks touch only `review-coverage.ps1` + `review-coverage.Tests.ps1`, run fully offline against `-DbPath` temp DBs, and each ends green + committed on the `feat/project-phase-tier` branch. After Task 11 the whole suite is the regression gate. Then proceed to the Milestone 2 plan (Execution).
