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
