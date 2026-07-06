<#
.SYNOPSIS
  Bootstrap a colocated bare-repo worktree hub for a target GitHub repo.
.DESCRIPTION
  Run from the hub root. Bare-clones the target repo into .bare\, writes the BOM-free/LF
  .git redirect pointer, configures the fetch refspec + gc.auto=0, creates the base
  worktree (default 'main') with upstream tracking, and generates hub.config.json.
.EXAMPLE
  .\init-hub.ps1 -CloneUrl https://github.com/owner/repo.git         # bootstrap FROM an existing repo
  .\init-hub.ps1 -NewRepo owner/new-repo                             # CREATE a new private repo, then bootstrap it
  .\init-hub.ps1 -NewRepo owner/new-repo -DryRun                     # preview: prints the plan, creates nothing
#>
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
$ErrorActionPreference = 'Stop'
$Hub = $PSScriptRoot
. (Join-Path $Hub 'hub-lib.ps1')     # Resolve-NewRepoSpec (pure; defines functions only)

# Exactly one source: an existing repo (-CloneUrl) or a new one to create (-NewRepo).
if ($NewRepo -and $CloneUrl) { throw "Pass either -CloneUrl (existing repo) or -NewRepo owner/name (create a new repo), not both." }
if (-not $NewRepo -and -not $CloneUrl) { throw "Pass -CloneUrl <url> for an existing repo, or -NewRepo owner/name to create a new one." }
if ($NewRepo) {
    $spec = Resolve-NewRepoSpec -NewRepo $NewRepo
    $Repo = $spec.Repo; $CloneUrl = $spec.CloneUrl   # feed the derived values into the existing flow below
}

function Step([string]$desc, [scriptblock]$action) {
    Write-Host "==> $desc" -ForegroundColor Cyan
    if ($DryRun) { Write-Host "    (dry-run) $($action.ToString().Trim())" -ForegroundColor DarkGray }
    else { & $action }
}
function Invoke-Git { & git @args; if ($LASTEXITCODE -ne 0) { throw "git $($args -join ' ') failed (exit $LASTEXITCODE)" } }
function Invoke-Gh  { & gh  @args; if ($LASTEXITCODE -ne 0) { throw "gh $($args -join ' ') failed (exit $LASTEXITCODE)" } }

# derive repo slug from the clone URL if not supplied
if (-not $Repo) {
    if ($CloneUrl -match 'github\.com[:/]+([^/]+/[^/]+?)(?:\.git)?/?$') { $Repo = $Matches[1] }
    else { throw "Couldn't derive owner/repo from '$CloneUrl'; pass -Repo explicitly." }
}
Write-Host "Bootstrapping hub for $Repo at $Hub" -ForegroundColor Green

# preflight
foreach ($exe in 'git', 'gh') {
    if (-not (Get-Command $exe -ErrorAction SilentlyContinue)) { throw "$exe not found on PATH." }
}
if (-not $DryRun -and (Test-Path (Join-Path $Hub '.bare'))) { throw ".bare already exists - hub looks initialized. Aborting. (If a previous run half-finished, remove BOTH .bare and .git, then re-run.)" }

if ($NewRepo) {
    Write-Host "Creating a NEW private GitHub repo $Repo (seeded with an initial commit + default branch)..." -ForegroundColor Green
    Step "Creating GitHub repo $Repo (gh repo create --private --add-readme)" { Invoke-Gh repo create $Repo --private --add-readme }
}

Step "Bare-cloning $CloneUrl -> .bare\" { Invoke-Git clone --bare $CloneUrl (Join-Path $Hub '.bare') }

Step "Writing BOM-free/LF .git redirect pointer" {
    # A fresh `git clone` leaves `.git` as a DIRECTORY; [IO.File]::WriteAllText can't overwrite a
    # directory path (it throws "Access to the path ... is denied"). Remove any existing `.git` first
    # - the clone's own dir, or a stale pointer from a half-finished run. The hub root's own git
    # history is meant to be discarded here anyway, and `.gitignore` already ignores `/.git`.
    $dotGit = Join-Path $Hub '.git'
    if (Test-Path $dotGit) { Remove-Item $dotGit -Recurse -Force }
    [System.IO.File]::WriteAllText($dotGit, "gitdir: ./.bare`n", (New-Object System.Text.UTF8Encoding($false)))
}

Step "Configuring fetch refspec + gc.auto=0" {
    Invoke-Git -C $Hub config remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*'
    Invoke-Git -C $Hub config gc.auto 0
    Invoke-Git -C $Hub fetch origin --prune
}

Step "Creating base worktree '$BaseWorktree' tracking origin/$DefaultBranch" {
    # `git clone --bare` already created a local head for the default branch, so a bare
    # `worktree add <path> origin/<default>` can't create a same-named branch and would land on a
    # DETACHED HEAD (no upstream -> hub-doctor's "base worktree + upstream" blocker, and setup-hub
    # would exit non-zero on a clean first run). Create/reset the local branch AT origin/<default> and
    # check it out WITH tracking in one step, so the base worktree comes up on-branch, tracking origin.
    Invoke-Git -C $Hub worktree add --track -B $DefaultBranch $BaseWorktree "origin/$DefaultBranch"
    # Belt-and-suspenders for older gits: re-affirm the upstream; warn (don't fail) if it didn't take.
    & git -C (Join-Path $Hub $BaseWorktree) branch --set-upstream-to="origin/$DefaultBranch" $DefaultBranch 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0) {
        Write-Host "    note: could not set upstream for '$DefaultBranch' - verify with: git -C $BaseWorktree status -sb (run 'git branch --set-upstream-to=origin/$DefaultBranch $DefaultBranch' inside it if needed)." -ForegroundColor Yellow
    }
}

Step "Generating hub.config.json" {
    $cfgPath = Join-Path $Hub 'hub.config.json'
    if (Test-Path $cfgPath) { Write-Host "    hub.config.json exists; leaving it untouched." -ForegroundColor Yellow; return }
    $tpl = Get-Content (Join-Path $Hub 'hub.config.example.json') -Raw | ConvertFrom-Json
    $tpl.repo = $Repo; $tpl.cloneUrl = $CloneUrl; $tpl.defaultBranch = $DefaultBranch
    $tpl.baseWorktree = $BaseWorktree; $tpl.packageManager = $PackageManager
    $tpl.installCmd = "$PackageManager install"
    # Derive verify/test from the base worktree's ACTUAL package.json scripts rather than hard-coding a
    # 'verify' script many repos lack (hub-doctor would warn, and a solver's pre-PR gate would fail).
    # Fall back to the package-manager defaults only when there's no package.json to read.
    $pkgJson = Join-Path (Join-Path $Hub $BaseWorktree) 'package.json'
    if (Test-Path $pkgJson) {
        $scripts = @()
        try {
            $sObj = (Get-Content $pkgJson -Raw | ConvertFrom-Json).scripts
            if ($sObj) { $scripts = @($sObj.PSObject.Properties.Name) }
        }
        catch { $scripts = @() }
        $cmds = Resolve-ProjectCommands -PackageManager $PackageManager -Scripts $scripts
        $tpl.verifyCmd = $cmds.VerifyCmd; $tpl.testCmd = $cmds.TestCmd
    }
    else {
        $tpl.verifyCmd = "$PackageManager run verify"; $tpl.testCmd = "$PackageManager test"
    }
    ($tpl | ConvertTo-Json -Depth 6) | Set-Content -Path $cfgPath -Encoding utf8
}

Write-Host ""
Write-Host "Hub bootstrapped for $Repo." -ForegroundColor Green
Write-Host "Finish setup (idempotent - does config, ledger, env scaffold, prereq checks):" -ForegroundColor Green
Write-Host "  .\setup-hub.ps1" -ForegroundColor Green
Write-Host "Check readiness anytime:" -ForegroundColor Green
Write-Host "  .\hub-doctor.ps1" -ForegroundColor Green
