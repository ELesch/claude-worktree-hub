<#
  claude-launch.ps1 - bundled session launcher for the hub.
  Forwards ALL arguments straight to `claude`. If the user has a personal
  tab-color hook (~/.claude/hooks/claude-color.ps1) AND launch.tabColor is true,
  it delegates to that hook (Windows Terminal tab coloring); otherwise it runs
  `claude` directly. This removes any hard dependency on a per-user hook.
#>
[CmdletBinding()]
param([Parameter(ValueFromRemainingArguments = $true)] $Rest)

# Refresh PATH from the registry (Machine + User) ahead of everything else. Start-Process spawns a child
# using the CALLING process's in-memory environment snapshot, not a fresh registry read - so a tool
# installed earlier in the same setup session (e.g. via winget or `pnpm setup`) is invisible to a freshly
# spawned worktree session even though a brand-new terminal window would see it fine. Every session goes
# through this launcher, so refreshing here (not per-caller) fixes it everywhere at once.
$machinePath = [System.Environment]::GetEnvironmentVariable('Path', 'Machine')
$userPath = [System.Environment]::GetEnvironmentVariable('Path', 'User')
$merged = @($machinePath, $userPath, $env:Path) -join ';'
$env:Path = (($merged -split ';' | Where-Object { $_ } | Select-Object -Unique) -join ';')

. (Join-Path $PSScriptRoot 'hub-config.ps1')

$personalHook = Join-Path $env:USERPROFILE '.claude\hooks\claude-color.ps1'
if ($HubConfig.launch.tabColor -and (Test-Path $personalHook)) {
    & $personalHook @Rest
}
else {
    & claude @Rest
}
