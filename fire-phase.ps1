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
# ==== FIRE ====
if (-not @($plan.Fireable).Count) { throw "nothing to fire (no fireable tasks in $($proj.Slug) $phLabel)." }
if (-not $Yes) {
    # Confirm interactively. [Environment]::UserInteractive is unreliable (it can be $true while Read-Host
    # still fails under -NonInteractive), so treat a Read-Host failure itself as the non-interactive signal.
    $ni = "non-interactive: pass -Yes to fire $(@($plan.Fireable).Count) task(s) for $($proj.Slug)."
    if (-not [Environment]::UserInteractive) { throw $ni }
    try { $ans = Read-Host "Fire $(@($plan.Fireable).Count) task(s) for $($proj.Slug) $phLabel? [y/N]" }
    catch { throw $ni }
    if ($ans -ne 'y') { Write-Host "aborted." -ForegroundColor Yellow; return }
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
    $prov = $c.Provision.Clone(); if ($SkipReview -or $Force) { $prov.SkipReview = $true }
    # new-worktree.ps1 THROWS on a provisioning failure (stale folder/branch, git fault); catch it so one
    # bad task is reported + skipped, not fatal to the whole wave (spec 10: "reported and skipped, not rolled back").
    try { & $nw @prov }
    catch { Write-Host "  provisioning FAILED for t$($c.Task) (skipping): $($_.Exception.Message)" -ForegroundColor Red; continue }
    if ($LASTEXITCODE) { Write-Host "  provisioning FAILED - skipping t$($c.Task)." -ForegroundColor Red; continue }
    $reg = $c.Register
    & $rc register @reg | Out-Null
    # seed prompt + launcher (BOM-free per Lessons; title/name/prompt live INSIDE the launcher)
    $tab = "t$($c.Task) $($proj.Slug)"
    $promptBody = New-TaskSeedPrompt -Cmd $c -Proj $proj -PhasePos $ph.Position -Repo $Repo -Hub $Hub -DefaultBranch $defaultBranch
    $wtPath = Join-Path $Hub $c.Name
    $launcherPath = Join-Path $launchersDir "$($c.Name).ps1"
    $launcherContent = @"
# fire-phase launcher for '$($c.Name)' (project $($proj.Slug), phase $($ph.Position)) - generated by fire-phase.ps1. Re-runnable.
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
    & $rc phase set -Id $ph.Id -Status active | Out-Null
    & $rc project set -Slug $proj.Slug -Status in-progress | Out-Null
}
Write-Host "`n=== fired $fired/$(@($plan.Fireable).Count) task(s) for $($proj.Slug) phase $($ph.Position) ===" -ForegroundColor Green
Write-Host "watch:            & `"$Hub\review-coverage.ps1`" monitor" -ForegroundColor DarkGray
Write-Host "at each task PR:   & `"$Hub\review-coverage.ps1`" task set -Id <t> -Status merged" -ForegroundColor DarkGray
Write-Host "when phase done:   & `"$Hub\review-coverage.ps1`" phase set -Id $($ph.Id) -Status merged ; phase advance -Slug $($proj.Slug)" -ForegroundColor DarkGray
