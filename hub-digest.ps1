<#
.SYNOPSIS
  A one-screen, shareable digest of the hub's activity and value: a plain-English narrative synthesized
  from the ledger, followed by the Impact and Velocity boxes. Read-only.

.DESCRIPTION
  Composes Get-ImpactMetrics + Get-VelocityMetrics (ledger-lib.ps1) into a narrative you can skim in ~20s
  or hand to a teammate, then prints the two detail boxes (via review-coverage.ps1 impact / velocity).
  Use -Markdown to emit a clean, ANSI-free markdown block (heading + narrative + "By the numbers") suitable
  for pasting into Slack / a PR / email; -NoBoxes for just the narrative.

.PARAMETER Database  Ledger path. Default: <hub>\.review\coverage.db
.PARAMETER Repo      owner/repo for the heading. Default: from hub.config.json.
.PARAMETER Markdown  Emit shareable markdown instead of the colored console digest.
.PARAMETER NoBoxes   Console mode only: print the narrative but skip the Impact/Velocity boxes.

.EXAMPLE
  .\hub-digest.ps1
  .\hub-digest.ps1 -Markdown | Set-Clipboard
#>
[CmdletBinding()]
param([string]$Database, [string]$Repo, [switch]$Markdown, [switch]$NoBoxes)
$ErrorActionPreference = 'Stop'
try { . (Join-Path $PSScriptRoot 'hub-config.ps1') } catch { $Hub = $PSScriptRoot; $HubConfig = $null }
. (Join-Path $PSScriptRoot 'ledger-lib.ps1')

if (-not $Repo) { $Repo = if ($HubConfig) { $HubConfig.repo } else { 'owner/repo' } }
$db = if ($Database) { $Database } else { Join-Path $Hub '.review\coverage.db' }
if (-not (Test-Path $db)) { throw "ledger DB not found: $db  (run review-coverage.ps1 init/seed first)" }
if (-not (Get-Command sqlite3 -ErrorAction SilentlyContinue)) { throw "sqlite3 not found on PATH." }

$m = Get-ImpactMetrics $db
$v = Get-VelocityMetrics $db
$dur = { param($x) if ($null -eq $x) { 'n/a' } elseif ([double]$x -lt 90) { '{0:N0}m' -f [double]$x } else { '{0:N1}h' -f ([double]$x / 60) } }
$days = if ($v.HistoryDays -and [double]$v.HistoryDays -ge 0.05) { '{0:N1}' -f [double]$v.HistoryDays } else { '<1' }
$cyc = & $dur $v.CycleMin
$appr = & $dur $v.ApproveMin
$gen = (Get-Date).ToString('yyyy-MM-dd HH:mm')

# --- the narrative (same words in both modes) ---
$narr = (@(
        "In $days day(s) of history, the hub took $($v.Closed) issue(s) from filed to merged"
        "(avg $cyc each, ~$appr of that your approval gate), shipping $($m.PrsMerged) PR(s) across"
        "$($m.BatchesRun) batch(es) at up to $($m.PeakWave)-wide parallelism. It ran $($m.NecessityGates)"
        "necessity gate(s) before any code, surfaced $($m.RecsTotal) solver follow-up(s) + $($m.FindingsTotal)"
        "review finding(s) as tracked backlog, and fixed $($m.HubSelfFixes) problem(s) in its own tooling."
        "Open now: $($v.BacklogIssues) issue(s), $($v.BacklogFindings) finding(s), $($v.BacklogRecs) rec(s)."
    ) -join ' ')
if ($m.ProjectsTotal -gt 0) {
    $narr += " It also ran $($m.ProjectsTotal) multi-phase project(s) — $($m.ProjectsDone) shipped, $($m.PhasesMerged) phase(s) and $($m.TasksMerged) task(s) merged."
}

if ($Markdown) {
    $out = @(
        "## Hub digest — $Repo"
        "_${gen}_"
        ""
        $narr
        ""
        "**By the numbers**"
        "- Shipped: **$($m.IssuesClosed)** issues closed · **$($m.PrsMerged)** PRs merged · **$($m.BatchesRun)** batches (peak **$($m.PeakWave)-wide**)"
        "- Cycle time: filed→merged **$cyc** avg (review $(& $dur $v.ReviewMin) · approve $appr · build $(& $dur $v.BuildMin))"
        "- Quality: **$($m.FindingsTotal)** findings · **$($m.RecsTotal)** follow-ups ($($m.RecsFiled) filed) · **$($m.HubSelfFixes)** hub self-fixes"
        "- Guardrails: **$($m.NecessityGates)** necessity gates · **$($m.NecessityHalts)** halted · **$($m.ConsultsOverridden)/$($m.ConsultsTotal)** expert overrides"
        "- Open backlog: **$($v.BacklogIssues)** issues · **$($v.BacklogFindings)** findings · **$($v.BacklogRecs)** recs · **$($m.HubOpen)** hub findings"
    )
    if ($m.ProjectsTotal -gt 0) {
        $out += "- Projects: **$($m.ProjectsTotal)** total (**$($m.ProjectsDone)** shipped) · **$($m.PhasesMerged)** phases landed · **$($m.TasksMerged)** tasks merged"
    }
    $out | ForEach-Object { Write-Output $_ }
    return
}

# --- console mode ---
$wrap = {
    param($text, $width = 92)
    $line = '  '
    foreach ($w in ($text -split ' ')) {
        if (($line.Length + $w.Length) -gt $width) { Write-Host $line; $line = '  ' }
        $line += "$w "
    }
    if ($line.Trim()) { Write-Host $line }
}
Write-Host ""
Write-Host "  HUB DIGEST  ·  $Repo" -ForegroundColor Cyan
Write-Host "  $gen" -ForegroundColor DarkGray
Write-Host ""
& $wrap $narr
Write-Host ""
if (-not $NoBoxes) {
    & (Join-Path $PSScriptRoot 'review-coverage.ps1') impact -DbPath $db
    Write-Host ""
    & (Join-Path $PSScriptRoot 'review-coverage.ps1') velocity -DbPath $db
}
