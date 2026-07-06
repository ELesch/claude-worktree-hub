# Source-consistency guards for ledger-lib.ps1 (the shared read/compose ledger library, dot-sourced by
# review-coverage.ps1 / new-batch.ps1 / fire-phase.ps1). Behavioral tests for its functions live in
# review-coverage.Tests.ps1 (they share the sqlite DB harness); this file guards a source-level property
# those behavioral tests can't see: that every reader is concurrency-safe.
BeforeAll {
    $script:src = Get-Content -Raw (Join-Path $PSScriptRoot 'ledger-lib.ps1')
}

Describe 'ledger-lib sqlite readers set a busy-timeout' {
    It 'has no `& sqlite3` reader without -cmd ".timeout ..." (concurrent-writer safety)' {
        # A write-locked DB (8+ solver worktrees writing the ledger) makes a bare read fail immediately
        # with "database is locked". Every invocation must pass the busy-timeout so the read waits instead,
        # mirroring review-coverage.ps1's Exec/Query/Scalar. ledger-lib can't borrow those wrappers — it's
        # dot-sourced by new-batch.ps1 / fire-phase.ps1, which don't define them — so it sets -cmd inline.
        $bare = [regex]::Matches($script:src, '&\s+sqlite3\b(?![^\r\n]*\.timeout)')
        $bare.Count | Should -Be 0 -Because 'each ledger-lib sqlite3 call must include -cmd ".timeout 8000"'
    }
    It 'uses the same 8000ms timeout value as review-coverage.ps1' {
        $script:src | Should -Match '\.timeout 8000'
    }
}
