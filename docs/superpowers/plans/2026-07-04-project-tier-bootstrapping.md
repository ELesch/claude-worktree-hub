# Project Tier — Milestone 4 (Bootstrapping `-NewRepo`) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Wire the `-NewRepo` bootstrapping path so the hub can stand up a brand-new GitHub repo *and its own deployment* from nothing, then run the project lane inside it — the design spec's unit 14 (`init-hub`/`setup-hub` `-NewRepo`) plus the unit-7 `new-project.ps1 -NewRepo` delegation deferred from M3.

**Architecture:** All URL/path derivation lives in one **pure, unit-tested helper** (`Resolve-NewRepoSpec` in `hub-lib.ps1`). `init-hub.ps1` gains a `-NewRepo owner/name` mode that runs `gh repo create --private --add-readme` and then its *existing, unchanged* bare-clone bootstrap. `setup-hub.ps1` threads `-NewRepo` through its Phase-2 bootstrap. `new-project.ps1 -NewRepo` replaces its M3 guard with a delegation that (1) stands up a sibling deployment's tooling by reusing the already-tested `Invoke-UpdateHub -Source -Target`, (2) runs that deployment's `setup-hub.ps1 -NewRepo -Yes` (repo + bare clone + config + ledger + `PRODUCT.md`), then (3) re-dispatches to that deployment's own `new-project.ps1` (normal path, `-RepoKind new`) so the project + planner are created **inside** the new hub.

**Tech Stack:** PowerShell 7, `gh` CLI, `git`, SQLite (`sqlite3` CLI), Pester 5.7.1 (run via the saved module at `C:\mydev\pester-modules\Pester\5.7.1\Pester.psd1` — standard `Install-Module` fails on this machine).

---

## Scope & roadmap

M4 is milestone 4 of the 6-milestone project-tier build (design: `docs/superpowers/specs/2026-07-03-projects-phases-tasks-design.md`; roadmap: `docs/superpowers/plans/2026-07-03-project-tier-foundation.md`).

- **M1 (Foundation) — MERGED** (PR #22): ledger schema + CRUD + gates. **The `project.repo_kind` column (`existing|new`) and `project new -RepoKind new` already exist and are tested here — M4 does not touch the ledger.**
- **M2 (Execution) — MERGED** (PR #23): `ledger-lib.ps1` read/compose helpers, `new-worktree.ps1 -Task`, `fire-phase.ps1`.
- **M3 (Workflow) — MERGED** (PR #24): canonical planner + task-solver prompts, `new-project.ps1`, the gate/merge/advance runbook. `new-project.ps1 -NewRepo` currently **throws a "ships in Milestone 4" guard**.
- **M4 (Bootstrapping) — THIS PLAN**: unit 14 (`init-hub`/`setup-hub` `-NewRepo`) + the unit-7 `new-project.ps1 -NewRepo` delegation.
- **Remaining after M4:** M5 (visibility — `monitor` projects section, explorer Project view + phase JOURNEY, dashboard + digest), M6 (docs — the CLAUDE.md "Project lane" overview, `WORKTREE.md` planner/task rules, directory/cheatsheet entries). Each ships independently green.

### Deliberate scope decisions (don't re-litigate)

1. **The ledger is done.** `repo_kind` exists and is tested (M1). M4 only wires the *deployment layer* and stamps `repo_kind='new'` via the existing `project new -RepoKind new`.
2. **Reuse `Invoke-UpdateHub`, don't re-implement.** `update-hub.ps1` already overlays every tracked tooling file from a source clone into any `-Target` dir, and its `main` is guarded off when dot-sourced. `new-project.ps1 -NewRepo` dot-sources it to stand up the new deployment's tooling — no new copy engine.
3. **Delegate to `setup-hub -NewRepo -Yes`, not `init-hub` alone.** A new deployment needs repo + bare clone + config **and** ledger `init`/`seed` + `PRODUCT.md` before a project can be created in it. `setup-hub` already orchestrates all of that; calling `init-hub` directly would force `new-project` to re-implement the rest. DRY.
4. **`new-project -NewRepo` re-dispatches to the inner `new-project`.** After the deployment is up, it invokes `<hubPath>\new-project.ps1 -Name … -RepoKind new` (no `-NewRepo`), so the normal project-create + planner-launch runs entirely inside the new hub (its `$PSScriptRoot`, its config, its ledger, its `new-worktree`). Clean recursion; one code path for the project itself.
5. **The real create path is integration-only.** `gh repo create` + `git clone` + a live planner window can't run in a unit test. TDD covers the **pure helper**, every **`-DryRun` plan**, the **guards/validation**, and **parse-validity**; the real create path is asserted by source-matching (exactly as M2's `fire-phase` fire and M3's `new-project` create path are).
6. **v1 non-goals honored.** `-NewRepo` provisions **repo + deployment + seed only** — no CI, secrets, cloud infra, or database (explicit Open Questions in the spec).

---

## File structure

| File | Change | Responsibility |
|---|---|---|
| `hub-lib.ps1` | **Modify** — add `Resolve-NewRepoSpec` (near the other pure name/stem helpers) + update the `Functions:` header | Pure derivation: validate `owner/name`, build the HTTPS clone URL, compute the default sibling `<name>-hub` deployment dir |
| `hub-lib.Tests.ps1` | **Modify** — add a `Resolve-NewRepoSpec` Describe block | Unit-test the pure helper exhaustively |
| `init-hub.ps1` | **Modify** — `-CloneUrl` optional, add `-NewRepo`, exactly-one-of guard, an `Invoke-Gh` helper + a `gh repo create` Step, SYNOPSIS/EXAMPLE | The deployment-layer primitive: create the GH repo, then the existing bare-clone bootstrap unchanged |
| `init-hub.Tests.ps1` | **Create** | Parse guard + `-NewRepo` guards + `-DryRun` plan (no side effects) |
| `setup-hub.ps1` | **Modify** — add `-NewRepo`, thread it through Phase 2, SYNOPSIS/EXAMPLE | Full guided/non-interactive setup for a new repo (delegates Phase 2 to `init-hub -NewRepo`) |
| `setup-hub.Tests.ps1` | **Create** | Parse guard + `-DryRun -NewRepo` pass-through (run in a child pwsh to isolate its `exit`) |
| `new-project.ps1` | **Modify** — replace the M4 guard with the delegation; add `-HubPath`/`-Source`/`-RepoKind`; thread `-RepoKind` into `project new`; SYNOPSIS/EXAMPLE | Stand up the sibling deployment, then re-dispatch the project into it |
| `review-coverage.Tests.ps1` | **Modify** — flip the M4-guard test; add `-NewRepo` preview/guard/source-match tests | Cover `new-project.ps1 -NewRepo` at the `-DryRun`/guard/integration-declared level |

No schema migration. No changes to any existing command's semantics.

---

## Task 1: `Resolve-NewRepoSpec` pure helper (`hub-lib.ps1`)

**Files:**
- Modify: `hub-lib.ps1` (add the function after `Get-TaskName`, ~line 31; update the `Functions:` comment at line 5)
- Test: `hub-lib.Tests.ps1` (add a Describe block at end of file)

- [ ] **Step 1: Write the failing tests**

Add to the end of `hub-lib.Tests.ps1`:

```powershell
Describe 'Resolve-NewRepoSpec' {
    It 'derives owner, name, repo, and HTTPS clone URL from owner/name' {
        $s = Resolve-NewRepoSpec -NewRepo 'ELesch/neon-snake'
        $s.Owner    | Should -Be 'ELesch'
        $s.Name     | Should -Be 'neon-snake'
        $s.Repo     | Should -Be 'ELesch/neon-snake'
        $s.CloneUrl | Should -Be 'https://github.com/ELesch/neon-snake.git'
    }
    It 'defaults HubPath to a sibling <name>-hub of -SiblingOf' {
        $s = Resolve-NewRepoSpec -NewRepo 'ELesch/neon-snake' -SiblingOf 'C:\mydev\claude-worktree-hub'
        $s.HubPath | Should -Be 'C:\mydev\neon-snake-hub'
    }
    It '-HubPath overrides the sibling default' {
        $s = Resolve-NewRepoSpec -NewRepo 'ELesch/neon-snake' -HubPath 'D:\deploys\snake' -SiblingOf 'C:\mydev\claude-worktree-hub'
        $s.HubPath | Should -Be 'D:\deploys\snake'
    }
    It 'falls back to a bare <name>-hub when neither -HubPath nor -SiblingOf is given' {
        (Resolve-NewRepoSpec -NewRepo 'me/widgets').HubPath | Should -Be 'widgets-hub'
    }
    It 'allows dots, underscores, and hyphens in the repo name' {
        { Resolve-NewRepoSpec -NewRepo 'me/my_cool.app-2' } | Should -Not -Throw
    }
    It 'throws on a missing slash' {
        { Resolve-NewRepoSpec -NewRepo 'notaslug' } | Should -Throw -ExpectedMessage '*owner/name*'
    }
    It 'throws on an empty owner or empty name' {
        { Resolve-NewRepoSpec -NewRepo '/name' } | Should -Throw -ExpectedMessage '*owner/name*'
        { Resolve-NewRepoSpec -NewRepo 'owner/' } | Should -Throw -ExpectedMessage '*owner/name*'
    }
    It 'throws on more than one slash (a path, not owner/name)' {
        { Resolve-NewRepoSpec -NewRepo 'a/b/c' } | Should -Throw -ExpectedMessage '*owner/name*'
    }
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `Import-Module C:\mydev\pester-modules\Pester\5.7.1\Pester.psd1; Invoke-Pester -Path C:\mydev\claude-worktree-hub\hub-lib.Tests.ps1`
Expected: FAIL — `The term 'Resolve-NewRepoSpec' is not recognized`.

- [ ] **Step 3: Implement the helper**

In `hub-lib.ps1`, insert after the `Get-TaskName` function (which ends at ~line 31, before `Get-UnapprovedIssues`):

```powershell
function Resolve-NewRepoSpec {
    <# Pure: derive the repo identity + HTTPS clone URL + target deployment dir for a -NewRepo bootstrap.
       -NewRepo is 'owner/name'. -HubPath overrides the deployment dir; otherwise it defaults to a
       SIBLING '<name>-hub' of -SiblingOf (the current hub root). No side effects, no I/O. #>
    param(
        [Parameter(Mandatory)][string]$NewRepo,
        [string]$HubPath,
        [string]$SiblingOf
    )
    $spec = "$NewRepo".Trim()
    # owner: GitHub login rules (alphanumeric + single hyphens, no leading/trailing hyphen).
    # name:  GitHub repo chars (alphanumeric . _ -). Exactly one slash => rejects 'a/b/c' and empty sides.
    if ($spec -notmatch '^[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?/[A-Za-z0-9._-]+$') {
        throw "-NewRepo must be 'owner/name' with a valid GitHub owner and repo (got '$NewRepo')."
    }
    $owner, $name = $spec.Split('/', 2)
    $hub = if ($HubPath) { $HubPath }
           elseif ($SiblingOf) { Join-Path (Split-Path $SiblingOf -Parent) "$name-hub" }
           else { "$name-hub" }
    [pscustomobject]@{
        Owner    = $owner
        Name     = $name
        Repo     = "$owner/$name"
        CloneUrl = "https://github.com/$owner/$name.git"
        HubPath  = $hub
    }
}
```

Then update the `Functions:` header comment (line 5) to append `Resolve-NewRepoSpec`:

```powershell
  Functions: ConvertTo-Slug, Get-ClusterName, Get-TaskName, Resolve-NewRepoSpec, Get-UnapprovedIssues,
             Get-IssueAttachmentUrls, Save-IssueImages, ConvertTo-LocalLinks, Save-IssueBundle,
             Save-IssuesIndex, Save-TaskBundle, New-TaskSeedPrompt, New-PlannerSeedPrompt, Add-HubExclude, Copy-HubExperts
```

*(Match the actual current function list when editing — the point is to add `Resolve-NewRepoSpec`, keep the comment honest.)*

- [ ] **Step 4: Run the tests to verify they pass**

Run: `Import-Module C:\mydev\pester-modules\Pester\5.7.1\Pester.psd1; Invoke-Pester -Path C:\mydev\claude-worktree-hub\hub-lib.Tests.ps1`
Expected: PASS — all `Resolve-NewRepoSpec` tests green; the existing `Copy-HubExperts` tests still green.

- [ ] **Step 5: Commit**

```bash
git add hub-lib.ps1 hub-lib.Tests.ps1
git commit -m "feat(hub): Resolve-NewRepoSpec — pure owner/name → clone URL + sibling hub path (M4)"
```

---

## Task 2: `init-hub.ps1 -NewRepo` (create the GH repo, then the existing bootstrap)

**Files:**
- Modify: `init-hub.ps1` (param block ~lines 12-20; add `Invoke-Gh` near `Invoke-Git` ~line 29; add the resolution + create Step; SYNOPSIS/EXAMPLE ~lines 8-11)
- Test: `init-hub.Tests.ps1` (create)

- [ ] **Step 1: Write the failing tests**

Create `init-hub.Tests.ps1`:

```powershell
BeforeAll { $script:ih = $PSCommandPath.Replace('.Tests.ps1', '.ps1') }

Describe 'init-hub.ps1 -NewRepo (bootstrap a brand-new repo)' {
    It 'parses with no syntax errors' {
        $errs = $null
        [System.Management.Automation.Language.Parser]::ParseFile($script:ih, [ref]$null, [ref]$errs) | Out-Null
        @($errs).Count | Should -Be 0
    }
    It 'throws when neither -CloneUrl nor -NewRepo is given' {
        { & $script:ih -DryRun 6>$null } | Should -Throw -ExpectedMessage '*-NewRepo*'
    }
    It 'throws when BOTH -CloneUrl and -NewRepo are given' {
        { & $script:ih -CloneUrl 'https://github.com/o/r.git' -NewRepo 'o/r' -DryRun 6>$null } |
            Should -Throw -ExpectedMessage '*not both*'
    }
    It '-DryRun -NewRepo prints the gh repo create step + the derived clone URL, and writes nothing' {
        $out = (& $script:ih -NewRepo 'ELesch/widgets' -DryRun 6>&1) -join "`n"
        $out | Should -Match 'gh repo create'
        $out | Should -Match 'ELesch/widgets'
        $out | Should -Match 'widgets\.git'   # the derived clone URL feeds the bare-clone step
        $out | Should -Match 'dry-run'
    }
    It '-DryRun -NewRepo validates owner/name (a bad slug throws)' {
        { & $script:ih -NewRepo 'notaslug' -DryRun 6>$null } | Should -Throw -ExpectedMessage '*owner/name*'
    }
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `Import-Module C:\mydev\pester-modules\Pester\5.7.1\Pester.psd1; Invoke-Pester -Path C:\mydev\claude-worktree-hub\init-hub.Tests.ps1`
Expected: FAIL — `-NewRepo` is not a parameter yet (the "not both" / "-NewRepo" guard tests fail; `-CloneUrl` is still Mandatory so the neither-given test errors on a missing mandatory param instead of our message).

- [ ] **Step 3: Implement `-NewRepo` in `init-hub.ps1`**

**3a.** Make `-CloneUrl` optional and add `-NewRepo`. Change the param block (lines 13-20) from `[Parameter(Mandatory)][string]$CloneUrl,` to:

```powershell
[CmdletBinding()]
param(
    [string]$CloneUrl,                   # existing repo to bootstrap FROM (mutually exclusive with -NewRepo)
    [string]$NewRepo,                    # owner/name of a NEW repo to CREATE, then bootstrap (gh repo create)
    [string]$Repo,                       # owner/repo for gh; derived from CloneUrl/NewRepo if omitted
    [string]$DefaultBranch = 'main',
    [string]$BaseWorktree  = 'main',
    [string]$PackageManager = 'pnpm',
    [switch]$DryRun
)
```

**3b.** Add an `Invoke-Gh` helper next to `Invoke-Git` (after line 29):

```powershell
function Invoke-Gh  { & gh  @args; if ($LASTEXITCODE -ne 0) { throw "gh $($args -join ' ') failed (exit $LASTEXITCODE)" } }
```

**3c.** Dot-source `hub-lib.ps1` for `Resolve-NewRepoSpec`, add the exactly-one-of guard, and resolve `-NewRepo` — insert immediately after `$Hub = $PSScriptRoot` (line 22):

```powershell
. (Join-Path $Hub 'hub-lib.ps1')     # Resolve-NewRepoSpec (pure; defines functions only)

# Exactly one source: an existing repo (-CloneUrl) or a new one to create (-NewRepo).
if ($NewRepo -and $CloneUrl) { throw "Pass either -CloneUrl (existing repo) or -NewRepo owner/name (create a new repo), not both." }
if (-not $NewRepo -and -not $CloneUrl) { throw "Pass -CloneUrl <url> for an existing repo, or -NewRepo owner/name to create a new one." }
if ($NewRepo) {
    $spec = Resolve-NewRepoSpec -NewRepo $NewRepo
    $Repo = $spec.Repo; $CloneUrl = $spec.CloneUrl   # feed the derived values into the existing flow below
}
```

**3d.** Add the create Step so it runs **before** the bare clone. Insert right after the preflight `.bare`-exists check (after line 42, before the `Step "Bare-cloning …"`):

```powershell
if ($NewRepo) {
    Write-Host "Creating a NEW private GitHub repo $Repo (seeded with an initial commit + default branch)..." -ForegroundColor Green
    Step "Creating GitHub repo $Repo (gh repo create --private --add-readme)" { Invoke-Gh repo create $Repo --private --add-readme }
}
```

**3e.** Update the SYNOPSIS/EXAMPLE header (lines 8-11) to document `-NewRepo`:

```powershell
.EXAMPLE
  .\init-hub.ps1 -CloneUrl https://github.com/owner/repo.git         # bootstrap FROM an existing repo
  .\init-hub.ps1 -NewRepo owner/new-repo                             # CREATE a new private repo, then bootstrap it
  .\init-hub.ps1 -NewRepo owner/new-repo -DryRun                     # preview: prints the plan, creates nothing
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `Import-Module C:\mydev\pester-modules\Pester\5.7.1\Pester.psd1; Invoke-Pester -Path C:\mydev\claude-worktree-hub\init-hub.Tests.ps1`
Expected: PASS — all five tests green. (The `-DryRun -NewRepo` run prints the plan and touches no disk/network because every side-effecting line is inside a `Step`, which only prints under `-DryRun`.)

- [ ] **Step 5: Commit**

```bash
git add init-hub.ps1 init-hub.Tests.ps1
git commit -m "feat(hub): init-hub.ps1 -NewRepo — gh repo create, then the existing bare-clone bootstrap (M4)"
```

---

## Task 3: `setup-hub.ps1 -NewRepo` pass-through

**Files:**
- Modify: `setup-hub.ps1` (param block ~lines 15-19; `Invoke-BootstrapPhase` ~lines 78-99; SYNOPSIS/EXAMPLE ~lines 9-12)
- Test: `setup-hub.Tests.ps1` (create)

- [ ] **Step 1: Write the failing tests**

Create `setup-hub.Tests.ps1`. The script ends with `exit`, so run it in a **child pwsh** to isolate that from the Pester host:

```powershell
BeforeAll { $script:sh = $PSCommandPath.Replace('.Tests.ps1', '.ps1') }

Describe 'setup-hub.ps1 -NewRepo pass-through' {
    It 'parses with no syntax errors' {
        $errs = $null
        [System.Management.Automation.Language.Parser]::ParseFile($script:sh, [ref]$null, [ref]$errs) | Out-Null
        @($errs).Count | Should -Be 0
    }
    It '-DryRun -NewRepo announces the init-hub -NewRepo delegation and writes nothing' {
        $out = & pwsh -NoProfile -File $script:sh -NewRepo 'ELesch/widgets' -DryRun 2>&1 | Out-String
        $out | Should -Match 'init-hub\.ps1 -NewRepo ELesch/widgets'
        $out | Should -Match 'dry-run'
    }
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `Import-Module C:\mydev\pester-modules\Pester\5.7.1\Pester.psd1; Invoke-Pester -Path C:\mydev\claude-worktree-hub\setup-hub.Tests.ps1`
Expected: FAIL — `-NewRepo` is not a parameter, so the child pwsh errors and the output does not contain the delegation line.

- [ ] **Step 3: Implement the pass-through**

**3a.** Add `-NewRepo` to the param block (after line 16, `[string]$CloneUrl,`):

```powershell
[CmdletBinding()]
param(
    [string]$CloneUrl,       # used for the bootstrap phase on a fresh hub (existing repo)
    [string]$NewRepo,        # owner/name to CREATE a new repo, then bootstrap it (delegates to init-hub -NewRepo)
    [switch]$DryRun,         # show intended actions, change nothing
    [switch]$Yes             # accept the safe default for every prompt (non-interactive)
)
```

**3b.** In `Invoke-BootstrapPhase`, delegate to `init-hub -NewRepo` when it is set — insert right after the git/gh PATH preflight loop (after line 89, before `$url = $CloneUrl`):

```powershell
    if ($NewRepo) {
        Write-Note ("{0}Running init-hub.ps1 -NewRepo {1} (creates the GitHub repo, then bootstraps this hub)" -f `
            $(if ($DryRun) { '(dry-run) would: ' } else { '' }), $NewRepo)
        if (-not $DryRun) { & (Join-Path $Hub 'init-hub.ps1') -NewRepo $NewRepo }
        return
    }
```

**3c.** Update the SYNOPSIS/EXAMPLE (lines 9-12):

```powershell
.EXAMPLE
  .\setup-hub.ps1
  .\setup-hub.ps1 -CloneUrl https://github.com/acme/widgets.git    # existing repo
  .\setup-hub.ps1 -NewRepo acme/widgets                            # CREATE a new private repo, then set the hub up
  .\setup-hub.ps1 -DryRun
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `Import-Module C:\mydev\pester-modules\Pester\5.7.1\Pester.psd1; Invoke-Pester -Path C:\mydev\claude-worktree-hub\setup-hub.Tests.ps1`
Expected: PASS — both tests green. (Phase 2's `Test-BareRepo` is false in this source clone, so the bootstrap branch is reached; the `-NewRepo` branch prints the would-line and returns before any `Read-Host`.)

- [ ] **Step 5: Commit**

```bash
git add setup-hub.ps1 setup-hub.Tests.ps1
git commit -m "feat(hub): setup-hub.ps1 -NewRepo — thread the new-repo bootstrap through Phase 2 (M4)"
```

---

## Task 4: `new-project.ps1 -NewRepo` delegation (replace the M3 guard)

**Files:**
- Modify: `new-project.ps1` (param block lines 15-25; the guard lines 33-37; the `project new` call lines 80-82; SYNOPSIS/EXAMPLE lines 9-13)
- Test: `review-coverage.Tests.ps1` (flip the guard test at lines 1590-1593; add `-NewRepo` tests)

- [ ] **Step 1: Rewrite the failing tests**

In `review-coverage.Tests.ps1`, **replace** the existing M4-guard test (lines 1590-1593):

```powershell
    It '-NewRepo throws a clear Milestone 4 guard (no bootstrapping yet)' {
        $db = New-TempDb
        { & $script:np -Name 'X' -NewRepo 'me/x' -DryRun -DbPath $db 6>$null } | Should -Throw -ExpectedMessage '*Milestone 4*'
    }
```

with these tests (inside the same `Describe 'new-project.ps1 preview + guards (read-only)'` block):

```powershell
    It '-NewRepo -DryRun previews the deployment stand-up (sibling hub) and creates nothing' {
        $db = New-TempDb
        $out = (& $script:np -Name 'Widgets App' -NewRepo 'ELesch/widgets' -DryRun -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'new-project -NewRepo'
        $out | Should -Match 'ELesch/widgets'
        $out | Should -Match 'widgets-hub'            # default sibling deployment dir
        $out | Should -Match 'setup-hub\.ps1 -NewRepo'
        $out | Should -Match 'RepoKind new'
        $out | Should -Match 'dry-run'
        (& sqlite3 $db "SELECT count(*) FROM project;") | Should -Be '0'
    }
    It '-NewRepo -HubPath overrides the sibling deployment dir in the preview' {
        $db = New-TempDb
        $target = Join-Path $TestDrive 'custom-deploy'
        $out = (& $script:np -Name 'Widgets' -NewRepo 'ELesch/widgets' -HubPath $target -DryRun -DbPath $db 6>&1) -join "`n"
        $out | Should -Match ([regex]::Escape($target))
    }
    It '-NewRepo validates owner/name (a bad slug throws before any work)' {
        $db = New-TempDb
        { & $script:np -Name 'X' -NewRepo 'notaslug' -DryRun -DbPath $db 6>$null } | Should -Throw -ExpectedMessage '*owner/name*'
    }
```

And in the `Describe 'new-project.ps1 create-path guards (real, non-dry-run)'` block, add a source-match test for the integration-only delegation (after the existing `declares the create + windowed-launch pieces` test, ~line 1624):

```powershell
    It '-NewRepo declares the deployment stand-up + inner re-dispatch (integration path)' {
        $src = Get-Content $script:np -Raw
        $src | Should -Match 'Resolve-NewRepoSpec'
        $src | Should -Match 'Invoke-UpdateHub'
        $src | Should -Match "setup-hub\.ps1'\) -NewRepo"
        $src | Should -Match "RepoKind = 'new'"
        $src | Should -Match '@inner'
    }
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `Import-Module C:\mydev\pester-modules\Pester\5.7.1\Pester.psd1; Invoke-Pester -Path C:\mydev\claude-worktree-hub\review-coverage.Tests.ps1 -FullNameFilter '*new-project*'`
Expected: FAIL — `new-project.ps1` still throws the Milestone-4 guard, so the preview/`-HubPath` tests fail and the source-match test finds none of the new tokens.

- [ ] **Step 3: Implement the delegation in `new-project.ps1`**

**3a.** Add `-HubPath`, `-Source`, `-RepoKind` to the param block (after line 20, `[string]$NewRepo,`):

```powershell
    [string]$NewRepo,                       # owner/name to bootstrap a NEW repo + its own deployment (Milestone 4)
    [string]$HubPath,                       # deployment dir for -NewRepo (default: sibling <name>-hub of this hub)
    [string]$Source = 'C:\mydev\claude-worktree-hub',   # tooling source clone overlaid into the new deployment
    [string]$RepoKind = 'existing',         # stamped on the project row; the -NewRepo re-dispatch passes 'new'
    [switch]$NoLaunch,                       # provision + register but do not open the planner window
    [switch]$DryRun,                         # preview only: print the plan + planner prompt, write nothing
    [switch]$SkipInstall,                    # skip the planner worktree's dependency install
    [string]$Repo, [string]$DbPath
```

**3b.** Replace the M4 guard (lines 33-37) with the delegation. The current block is:

```powershell
if ($NewRepo) {
    throw "-NewRepo bootstrapping ('$NewRepo') ships in Milestone 4. For now, run new-project.ps1 inside an existing hub deployment (omit -NewRepo)."
}
```

Replace it with:

```powershell
# -NewRepo: bootstrap a brand-new repo + its own hub deployment, then run THIS project inside it.
# (Runs before the ledger-exists check below: the new deployment has no ledger yet — it gets one from setup-hub.)
if ($NewRepo) {
    $spec = Resolve-NewRepoSpec -NewRepo $NewRepo -HubPath $HubPath -SiblingOf $Hub
    Write-Host "=== new-project -NewRepo: $($spec.Repo)  ->  deployment $($spec.HubPath) ===" -ForegroundColor Cyan
    if (Test-Path (Join-Path $spec.HubPath '.bare')) {
        throw "a deployment already exists at $($spec.HubPath) (.bare present). Pass -HubPath <dir> for a fresh location, or run new-project.ps1 (no -NewRepo) inside that hub."
    }
    if ($DryRun) {
        Write-Host "`n-- would (in order) --" -ForegroundColor DarkYellow
        Write-Host "   1. mkdir $($spec.HubPath)" -ForegroundColor Gray
        Write-Host "   2. overlay the hub tooling from $Source into it   (Invoke-UpdateHub)" -ForegroundColor Gray
        Write-Host "   3. $($spec.HubPath)\setup-hub.ps1 -NewRepo $($spec.Repo) -Yes   (gh repo create + bare clone + config + ledger + PRODUCT.md)" -ForegroundColor Gray
        Write-Host "   4. $($spec.HubPath)\new-project.ps1 -Name '$Name' -RepoKind new   (create the project + launch the planner INSIDE the new hub)" -ForegroundColor Gray
        Write-Host "`n(dry-run - nothing created. Re-run without -DryRun to bootstrap the repo + deployment.)" -ForegroundColor Cyan
        return
    }
    # 1. stand up the deployment dir + tooling (reuse update-hub's tested overlay; its main() is guarded off when dot-sourced)
    New-Item -ItemType Directory -Force -Path $spec.HubPath | Out-Null
    . (Join-Path $PSScriptRoot 'update-hub.ps1')
    Invoke-UpdateHub -Source $Source -Target $spec.HubPath
    # 2. bootstrap the repo + deployment (creates the GH repo, bare clone, hub.config.json, ledger, PRODUCT.md)
    & (Join-Path $spec.HubPath 'setup-hub.ps1') -NewRepo $spec.Repo -Yes
    if ($LASTEXITCODE) { throw "setup-hub -NewRepo failed in $($spec.HubPath) (exit $LASTEXITCODE)." }
    # 3. run the project + planner INSIDE the new deployment (repo_kind=new steers the planner to architect-from-scratch)
    $inner = @{ Name = $Name; RepoKind = 'new' }
    if ($Intent)      { $inner.Intent = $Intent }
    if ($Slug)        { $inner.Slug = $Slug }
    if ($NoLaunch)    { $inner.NoLaunch = $true }
    if ($SkipInstall) { $inner.SkipInstall = $true }
    & (Join-Path $spec.HubPath 'new-project.ps1') @inner
    Write-Host "`n=== new repo $($spec.Repo) bootstrapped; project launched in $($spec.HubPath) ===" -ForegroundColor Green
    return
}
```

**3c.** Thread `-RepoKind` into the normal-path `project new` call. Change lines 80-81 from:

```powershell
$opt = @{}; if ($Intent) { $opt.Intent = $Intent }
& $rc project new -Slug $slug -Name $Name -DbPath $db @opt | Out-Null
```

to:

```powershell
$opt = @{}; if ($Intent) { $opt.Intent = $Intent }
if ($RepoKind -and $RepoKind -ne 'existing') { $opt.RepoKind = $RepoKind }
& $rc project new -Slug $slug -Name $Name -DbPath $db @opt | Out-Null
```

**3d.** Update the SYNOPSIS/EXAMPLE (lines 9-13) — drop the "ships in Milestone 4" line and document `-NewRepo`:

```powershell
    -DryRun previews everything (writes nothing); -NoLaunch provisions without opening the window.
    -NewRepo owner/name bootstraps a BRAND-NEW private repo and its own sibling hub deployment
    (<name>-hub, or -HubPath <dir>), then runs the project + planner inside it.
.EXAMPLE
    .\new-project.ps1 -Name 'Neon Snake game' -Intent 'ship a playable browser game'
    .\new-project.ps1 -Name 'Neon Snake' -NewRepo ELesch/neon-snake            # create the repo + deployment, then plan
    .\new-project.ps1 -Name 'Billing revamp' -DryRun     # preview the project + planner prompt, write nothing
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `Import-Module C:\mydev\pester-modules\Pester\5.7.1\Pester.psd1; Invoke-Pester -Path C:\mydev\claude-worktree-hub\review-coverage.Tests.ps1 -FullNameFilter '*new-project*'`
Expected: PASS — the three `-NewRepo` preview/guard tests and the source-match test are green; the pre-existing `-DryRun`, `-Slug`, existing-slug, and create-path guard tests still pass (the `-NewRepo` branch sits above them and only fires when `-NewRepo` is set).

- [ ] **Step 5: Commit**

```bash
git add new-project.ps1 review-coverage.Tests.ps1
git commit -m "feat(hub): new-project.ps1 -NewRepo — stand up a sibling deployment, then run the project inside it (M4)"
```

---

## Task 5: Full-suite verification, plan self-review, and memory update

**Files:**
- Modify: `docs/superpowers/plans/2026-07-03-project-tier-foundation.md` (optional: tick M4 in the roadmap)
- Modify: `C:\Users\elesc\.claude\projects\C--mydev-claude-worktree-hub\memory\project-tier-milestones.md` + `MEMORY.md` (mark M4 done, continue at M5) — **after** merge, matching the M1–M3 rhythm

- [ ] **Step 1: Run the entire Pester suite**

Run: `Import-Module C:\mydev\pester-modules\Pester\5.7.1\Pester.psd1; Invoke-Pester -Path C:\mydev\claude-worktree-hub`
Expected: PASS — the full suite is green. M4 adds Task 1's `Resolve-NewRepoSpec` block (8 tests) to `hub-lib.Tests.ps1`, the new `init-hub.Tests.ps1` (5) and `setup-hub.Tests.ps1` (2), and a net **+3** in `review-coverage.Tests.ps1` (remove 1 guard test, add 4). Total ≈ **183 → 200** (confirm the exact number from the run; the milestone note records the real count).

- [ ] **Step 2: Spec-coverage self-review**

Re-read design §7 (steps 1-2, `-NewRepo` delegation) and §14 (bootstrapping). Confirm each is covered:
- §14 create GH repo `--private --add-readme` → Task 2 (`Invoke-Gh repo create $Repo --private --add-readme`). ✅
- §14 "then the existing bare-clone bootstrap unchanged" → Task 2 leaves the existing Steps untouched; `-NewRepo` only prepends the create Step + sets `$Repo`/`$CloneUrl`. ✅
- §14 "`new-project.ps1 -NewRepo` delegates here (deployment dir via `-HubPath`, default sibling `<name>-hub`)" → Task 4 + Task 1's sibling default. ✅
- §7 step 2 "Set `repo_kind='new'`" → Task 4's inner re-dispatch passes `-RepoKind new` → the normal path threads it into `project new`. ✅
- §7 "runs its normal project-create + planner-launch inside the new deployment" → Task 4's inner `<hubPath>\new-project.ps1 @inner`. ✅
- v1 non-goal "repo + deployment + seed only" → `setup-hub -NewRepo -Yes` stops at repo/config/ledger/`PRODUCT.md`; no CI/secrets/DB touched. ✅

Fix any gap inline.

- [ ] **Step 3: Placeholder + consistency scan**

Grep the diff for red flags. Confirm the helper name is spelled `Resolve-NewRepoSpec` everywhere (hub-lib, init-hub, new-project, both test files); the property names (`Repo`, `CloneUrl`, `HubPath`) match between the helper and every consumer; and `Invoke-UpdateHub`/`Invoke-Gh` are the exact names defined in `update-hub.ps1`/`init-hub.ps1`. Fix inline.

- [ ] **Step 4: Final adversarial review**

Dispatch one independent read-only reviewer (`hub-reviewer`) over the full M4 diff — focus areas: the exactly-one-of guard ordering in `init-hub.ps1` (does `$Repo` derivation stay correct?), the `-NewRepo` branch placement in `new-project.ps1` (does it correctly precede the ledger-exists check?), the `$LASTEXITCODE` handling around `setup-hub`, and whether the `-DryRun` paths truly write nothing. Resolve anything it confirms, re-run the suite.

- [ ] **Step 5: Commit any review fixes**

```bash
git add -A
git commit -m "fix(hub): M4 review — <what changed>"
```

*(Skip if the review found nothing.)*

---

## Execution handoff

After the plan is saved: dispatch a fresh subagent per task (subagent-driven-development), two-stage review between tasks, then finish the branch (push → PR → squash-merge to main → merge report → memory update), exactly as M1-M3.
