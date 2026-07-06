# Source-structure guard for new-batch.ps1's fire loop. That loop provisions worktrees + launches windows, so
# it is integration-only (can't be unit-run — same accepted limitation as the other fleet drivers); this guards
# the two safety properties a regression or an update-hub overlay could silently drop — the properties
# fire-phase.ps1's fire loop already has:
#   1. the per-set `& $nw` provisioning call is wrapped in try/catch, so one bad set is reported + skipped, not
#      fatal to the whole batch (ErrorActionPreference=Stop would else abort the loop on a new-worktree.ps1 throw
#      — e.g. the approval gate, a stale folder/branch, a git fault), and
#   2. provisioning success is gated on the worktree FOLDER existing (Test-Path $wtPath), NOT $LASTEXITCODE: in
#      issue mode new-worktree.ps1 has no trailing ledger write to reset $LASTEXITCODE, so a non-fatal install
#      exit (peer-dep/ERESOLVE) leaks its code and would else false-skip a successfully-provisioned worktree.
BeforeAll {
    $script:src = Get-Content -Raw (Join-Path $PSScriptRoot 'new-batch.ps1')
}
Describe 'new-batch.ps1 fire loop isolates per-set provisioning failures' {
    It 'wraps the & $nw provisioning call in a try/catch that skips (not aborts)' {
        $script:src | Should -Match 'try\s*\{\s*&\s*\$nw'
        $script:src | Should -Match 'catch\s*\{[^\r\n]*skipping'
    }
    It 'gates provisioning success on Test-Path $wtPath, not the leaky $LASTEXITCODE check' {
        $script:src | Should -Match 'Test-Path \$wtPath'
        $script:src | Should -Not -Match 'if \(\$LASTEXITCODE\)'
    }
}
