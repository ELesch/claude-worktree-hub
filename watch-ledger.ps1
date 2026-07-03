<#
.SYNOPSIS
  Watch the ledger SQLite DB and regenerate the offline HTML explorer (and optionally the open-items
  dashboard) whenever the ledger changes. Poll-based, no server, read-only w.r.t. the DB.

.DESCRIPTION
  Every -IntervalSeconds (default 60) it fingerprints the ledger files — coverage.db plus its -wal / -shm
  siblings (last-write time + length, so WAL writes are caught too). On any change it re-runs
  ledger-explorer.ps1 -NoOpen (and ledger-to-html.ps1 -NoOpen with -IncludeDashboard), so the HTML on
  disk always reflects the latest ledger. The last fingerprint is persisted to .review\.ledger-watch.fp
  so a change is only acted on once.

  The pages are static offline files by design, so a browser tab won't auto-reload — refresh it (Ctrl-R)
  to see the latest, or leave this running and refresh whenever you look.

  Run it in the background (stays on-subscription — this is plain PowerShell, never headless Claude):
      Start-Process pwsh -ArgumentList '-NoProfile','-File','<hub>\watch-ledger.ps1' -WindowStyle Hidden
  or fire it once a minute from a scheduled task with -Once (checks once, regenerates if changed, exits).

.PARAMETER IntervalSeconds  Poll cadence in the loop. Default 60.
.PARAMETER Database         Ledger path. Default <hub>\.review\coverage.db
.PARAMETER IncludeDashboard Also regenerate ledger-to-html.ps1 (the lightweight open-items dashboard).
.PARAMETER Once             Check a single time (regenerate iff changed since last run) and exit.
.PARAMETER Force            Regenerate on start / this run even if nothing changed.

.EXAMPLE
  .\watch-ledger.ps1                      # foreground loop, explorer only, every 60s
  .\watch-ledger.ps1 -IncludeDashboard    # also refresh the open-items dashboard
  .\watch-ledger.ps1 -Once                # one-shot (for a per-minute scheduled task)
#>
[CmdletBinding()]
param(
    [int]$IntervalSeconds = 60,
    [string]$Database,
    [switch]$IncludeDashboard,
    [switch]$Once,
    [switch]$Force
)
$ErrorActionPreference = 'Stop'
try { . (Join-Path $PSScriptRoot 'hub-config.ps1') } catch { $Hub = $PSScriptRoot; $HubConfig = $null }

$db = if ($Database) { $Database } else { Join-Path $Hub '.review\coverage.db' }
if (-not (Test-Path $db)) { throw "ledger DB not found: $db  (run review-coverage.ps1 init/seed first)" }
$explorer = Join-Path $PSScriptRoot 'ledger-explorer.ps1'
$dashboard = Join-Path $PSScriptRoot 'ledger-to-html.ps1'
$fpFile = Join-Path (Split-Path $db) '.ledger-watch.fp'

# Fingerprint = per ledger file (main + WAL + SHM): last-write ticks + byte length. Any commit moves one.
function Get-Fingerprint {
    $parts = foreach ($suffix in '', '-wal', '-shm') {
        $f = "$db$suffix"
        if (Test-Path $f) { $i = Get-Item -LiteralPath $f; '{0}:{1}:{2}' -f $suffix, $i.LastWriteTimeUtc.Ticks, $i.Length }
    }
    ($parts -join '|')
}
function Read-LastFp { if (Test-Path $fpFile) { (Get-Content -LiteralPath $fpFile -Raw) } else { '' } }
function Write-LastFp([string]$fp) { Set-Content -LiteralPath $fpFile -Value $fp -NoNewline }
function Invoke-Regen([string]$reason) {
    $ts = (Get-Date).ToString('HH:mm:ss')
    try {
        & $explorer -Database $db -NoOpen | Out-Null
        if ($IncludeDashboard -and (Test-Path $dashboard)) { & $dashboard -Database $db -NoOpen | Out-Null }
        Write-Host "[$ts] regenerated ($reason)" -ForegroundColor Green
    }
    catch { Write-Host "[$ts] regenerate FAILED: $($_.Exception.Message)" -ForegroundColor Red }
}

if ($Once) {
    $cur = Get-Fingerprint
    if ($Force -or $cur -ne (Read-LastFp)) { Invoke-Regen 'changed'; Write-LastFp $cur }
    else { Write-Host "no change." -ForegroundColor DarkGray }
    return
}

Write-Host "watching $db  (every ${IntervalSeconds}s; explorer$(if($IncludeDashboard){' + dashboard'})). Ctrl-C to stop." -ForegroundColor Cyan
$last = Read-LastFp
if ($Force -or (Get-Fingerprint) -ne $last) { Invoke-Regen 'startup'; $last = Get-Fingerprint; Write-LastFp $last }
while ($true) {
    Start-Sleep -Seconds $IntervalSeconds
    $fp = Get-Fingerprint
    if ($fp -ne $last) { $last = $fp; Invoke-Regen 'ledger changed'; Write-LastFp $fp }
}
