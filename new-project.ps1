<#
.SYNOPSIS
    Stand up a PROJECT: create the ledger project row and launch a gated PLANNER worktree that writes the
    spec + plan + phases + tasks into the ledger, then STOPS at the plan gate for your approval.
.DESCRIPTION
    The entry point of the project lane (project -> phase -> task). Derives a slug from -Name, creates the
    project (review-coverage.ps1 project new), provisions a planner worktree (new-worktree.ps1), registers it
    (-WType planner -Project), and launches it through the windowed wrapper with the canonical planner prompt.
    -DryRun previews everything (writes nothing); -NoLaunch provisions without opening the window.
    -NewRepo owner/name bootstraps a BRAND-NEW private repo and its own sibling hub deployment
    (<name>-hub, or -HubPath <dir>), then runs the project + planner inside it.
.EXAMPLE
    .\new-project.ps1 -Name 'Neon Snake game' -Intent 'ship a playable browser game'
    .\new-project.ps1 -Name 'Billing revamp' -DryRun     # preview the project + planner prompt, write nothing
    .\new-project.ps1 -Name 'Neon Snake' -NewRepo ELesch/neon-snake            # create the repo + deployment, then plan
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Name,   # the project's human name (drives the slug)
    [string]$Intent,                        # the one-line "why"
    [string]$Slug,                          # override the derived slug
    [string]$NewRepo,                       # owner/name to CREATE a new repo + its own sibling hub deployment
    [string]$HubPath,                       # deployment dir for -NewRepo (default: sibling <name>-hub of this hub)
    [string]$Source = 'C:\mydev\claude-worktree-hub',   # tooling source clone overlaid into the new deployment
    [string]$RepoKind = 'existing',         # stamped on the project row; the -NewRepo re-dispatch passes 'new'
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
    # 1. stand up the deployment dir + tooling (reuse update-hub's tested overlay; its main() is guarded off when
    #    dot-sourced). Capture $Source FIRST: dot-sourcing update-hub re-runs its own param() block in THIS scope,
    #    which would otherwise reset $Source to update-hub's default and silently void the -Source override.
    $toolingSource = $Source
    New-Item -ItemType Directory -Force -Path $spec.HubPath | Out-Null
    . (Join-Path $PSScriptRoot 'update-hub.ps1')
    Invoke-UpdateHub -Source $toolingSource -Target $spec.HubPath
    # 2. bootstrap the repo + deployment (creates the GH repo, bare clone, hub.config.json, ledger, PRODUCT.md).
    #    setup-hub EXITs with the doctor's GLOBAL readiness verdict (0 ready / 1 any blocker) - a non-bootstrap
    #    blocker (base-worktree upstream, a stray prereq) can make it 1 even when the repo+deployment were created
    #    fine. Judge success by the concrete artifacts (.bare + ledger), not that verdict; only a MISSING deployment
    #    is fatal here (and recovery is to finish inside the new hub, so name that command in the error).
    & (Join-Path $spec.HubPath 'setup-hub.ps1') -NewRepo $spec.Repo -Yes
    $setupExit = $LASTEXITCODE
    $innerDb = Join-Path $spec.HubPath '.review\coverage.db'
    if (-not (Test-Path (Join-Path $spec.HubPath '.bare')) -or -not (Test-Path $innerDb)) {
        throw "bootstrap did not produce a usable deployment at $($spec.HubPath) (setup-hub exit $setupExit; .bare or ledger missing). Fix the blockers it reported, then run inside it:  new-project.ps1 -Name '$Name' -RepoKind new"
    }
    if ($setupExit) { Write-Host "  note: setup-hub reported blockers (exit $setupExit) but the deployment exists; continuing. Run hub-doctor.ps1 in $($spec.HubPath) to review." -ForegroundColor Yellow }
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
if (-not (Test-Path $db)) { throw "ledger DB not found: $db  (run review-coverage.ps1 init first)." }

# identity (offline; same derivation for preview + real use, so the names match exactly)
$slug = if ($Slug) { ConvertTo-Slug $Slug } else { ConvertTo-Slug $Name }
$folder = "planner-$slug"
$branch = "plan/$slug"
$wtPath = Join-Path $Hub $folder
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

# ==== create + launch ====
# 1. create the project row (hashtable-splat the optional -Intent; array-splatting a named param binds
#    positionally in PS7 and fails - see the batch-lane hub finding)
$opt = @{}; if ($Intent) { $opt.Intent = $Intent }
if ($RepoKind -and $RepoKind -ne 'existing') { $opt.RepoKind = $RepoKind }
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
# Success = the worktree folder exists. Do NOT gate on $LASTEXITCODE: new-worktree.ps1 treats a non-zero
# install (peer-dep/ERESOLVE warnings) as NON-FATAL and leaks that code, and it THROWS (caught above) on a
# genuine git fault — so a leaked install code here is not a failure. (fire-phase's task worktrees mask this
# via their trailing `task set`; a plain planner worktree does not.)
if (-not (Test-Path $wtPath)) { throw "planner worktree not created at $wtPath (provisioning failed; the project row exists - remove it or retry: new-worktree.ps1 -Name $folder -Branch $branch)." }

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
