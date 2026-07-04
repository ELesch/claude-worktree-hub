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
$proj = $plan.Project; $ph = $plan.Phase
$phLabel = if ($ph) { "phase $($ph.Position) '$($ph.Name)' [$($ph.Status)]" } else { '(no gated/target phase)' }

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
# show only GENUINELY not-fireable tasks (wrong status); -Only/-Exclude are a deliberate user
# narrowing, so — like new-batch.ps1 — they are applied silently rather than listed as "skipped".
$notFireable = @($plan.Skipped | Where-Object { $_.Reason -like 'status=*' })
if ($notFireable.Count) {
    Write-Host "`n-- skipped (not fireable in this phase) --" -ForegroundColor DarkYellow
    foreach ($s in $notFireable) { Write-Host ("   t{0} {1}  ({2})" -f $s.Task, $s.Name, $s.Reason) -ForegroundColor DarkYellow }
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
