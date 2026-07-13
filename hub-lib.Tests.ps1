BeforeAll {
    . $PSCommandPath.Replace('.Tests.ps1', '.ps1')   # dot-source hub-lib.ps1
}

Describe 'Copy-HubExperts' {
    It 'copies only hub-*.md into <wt>\.claude\agents and returns the count' {
        $hub = Join-Path $TestDrive 'hub'; $wt = Join-Path $TestDrive 'wt'
        $src = Join-Path $hub '.claude\agents'
        New-Item -ItemType Directory -Force -Path $src | Out-Null
        Set-Content (Join-Path $src 'hub-architect.md') 'a'
        Set-Content (Join-Path $src 'hub-data.md') 'b'
        Set-Content (Join-Path $src 'app-own.md') 'c'   # must NOT be copied
        $n = Copy-HubExperts -Hub $hub -WtPath $wt
        $n | Should -Be 2
        (Test-Path (Join-Path $wt '.claude\agents\hub-architect.md')) | Should -BeTrue
        (Test-Path (Join-Path $wt '.claude\agents\app-own.md')) | Should -BeFalse
    }
    It 'returns 0 when the hub has no expert agents' {
        $hub = Join-Path $TestDrive 'hub2'; $wt = Join-Path $TestDrive 'wt2'
        New-Item -ItemType Directory -Force -Path $hub | Out-Null
        (Copy-HubExperts -Hub $hub -WtPath $wt) | Should -Be 0
    }
}

Describe 'Resolve-ProjectCommands' {
    It 'prefers an aggregate verify script when present' {
        $c = Resolve-ProjectCommands -PackageManager 'pnpm' -Scripts @('verify', 'typecheck', 'lint', 'test')
        $c.VerifyCmd | Should -Be 'pnpm run verify'
        $c.TestCmd   | Should -Be 'pnpm test'
    }
    It 'composes verify from typecheck + lint when there is no verify script' {
        $c = Resolve-ProjectCommands -PackageManager 'pnpm' -Scripts @('lint', 'typecheck', 'test')
        $c.VerifyCmd | Should -Be 'pnpm run typecheck && pnpm run lint'
        $c.TestCmd   | Should -Be 'pnpm test'
    }
    It 'uses whichever single check exists' {
        (Resolve-ProjectCommands -Scripts @('typecheck')).VerifyCmd | Should -Be 'pnpm run typecheck'
        (Resolve-ProjectCommands -Scripts @('lint')).VerifyCmd      | Should -Be 'pnpm run lint'
    }
    It 'honors the package manager' {
        (Resolve-ProjectCommands -PackageManager 'npm' -Scripts @('typecheck', 'lint')).VerifyCmd |
            Should -Be 'npm run typecheck && npm run lint'
    }
    It 'returns empty strings when nothing usable exists' {
        $c = Resolve-ProjectCommands -Scripts @('build', 'start')
        $c.VerifyCmd | Should -Be ''
        $c.TestCmd   | Should -Be ''
    }
    It 'tolerates an empty / null script list' {
        (Resolve-ProjectCommands -Scripts @()).VerifyCmd | Should -Be ''
        (Resolve-ProjectCommands).TestCmd                | Should -Be ''
    }
}

Describe 'Resolve-NewRepoSpec' {
    It 'derives owner, name, repo, and HTTPS clone URL from owner/name' {
        $s = Resolve-NewRepoSpec -NewRepo 'ELesch/neon-snake'
        $s.Owner    | Should -Be 'ELesch'
        $s.Name     | Should -Be 'neon-snake'
        $s.Repo     | Should -Be 'ELesch/neon-snake'
        $s.CloneUrl | Should -Be 'https://github.com/ELesch/neon-snake.git'
    }
    It 'defaults HubPath to a sibling <name>-hub of -SiblingOf' {
        $s = Resolve-NewRepoSpec -NewRepo 'ELesch/neon-snake' -SiblingOf 'C:\mydev\claude-worktree-hub'
        $s.HubPath | Should -Be 'C:\mydev\neon-snake-hub'
    }
    It '-HubPath overrides the sibling default' {
        $s = Resolve-NewRepoSpec -NewRepo 'ELesch/neon-snake' -HubPath 'D:\deploys\snake' -SiblingOf 'C:\mydev\claude-worktree-hub'
        $s.HubPath | Should -Be 'D:\deploys\snake'
    }
    It 'falls back to a bare <name>-hub when neither -HubPath nor -SiblingOf is given' {
        (Resolve-NewRepoSpec -NewRepo 'me/widgets').HubPath | Should -Be 'widgets-hub'
    }
    It 'allows dots, underscores, and hyphens in the repo name' {
        { Resolve-NewRepoSpec -NewRepo 'me/my_cool.app-2' } | Should -Not -Throw
    }
    It 'throws on a missing slash' {
        { Resolve-NewRepoSpec -NewRepo 'notaslug' } | Should -Throw -ExpectedMessage '*owner/name*'
    }
    It 'throws on an empty owner or empty name' {
        { Resolve-NewRepoSpec -NewRepo '/name' } | Should -Throw -ExpectedMessage '*owner/name*'
        { Resolve-NewRepoSpec -NewRepo 'owner/' } | Should -Throw -ExpectedMessage '*owner/name*'
    }
    It 'throws on more than one slash (a path, not owner/name)' {
        { Resolve-NewRepoSpec -NewRepo 'a/b/c' } | Should -Throw -ExpectedMessage '*owner/name*'
    }
    It "rejects a repo name of '.' or '..' (path components, not valid repos)" {
        { Resolve-NewRepoSpec -NewRepo 'me/.' }  | Should -Throw
        { Resolve-NewRepoSpec -NewRepo 'me/..' } | Should -Throw
    }
    It "rejects a '.git' repo name and a *.git name (GitHub reserves the .git suffix)" {
        { Resolve-NewRepoSpec -NewRepo 'me/.git' }     | Should -Throw
        { Resolve-NewRepoSpec -NewRepo 'me/repo.git' } | Should -Throw
    }
    It 'still allows a valid leading-dot name like .github' {
        { Resolve-NewRepoSpec -NewRepo 'me/.github' } | Should -Not -Throw
    }
}

Describe 'Test-DeploymentBootstrapped' {
    # the success criterion new-project.ps1 -NewRepo judges its bootstrap by (M4 nit #4): a usable deployment
    # has BOTH a bare repo (.bare) and its ledger (.review\coverage.db). Existence, not setup-hub's global
    # doctor verdict (a stray prereq blocker can fail that even when the repo+ledger were created fine).
    It 'is true only when both .bare and the ledger exist' {
        $hub = Join-Path $TestDrive 'dep'
        New-Item -ItemType Directory -Force -Path (Join-Path $hub '.bare') | Out-Null
        New-Item -ItemType Directory -Force -Path (Join-Path $hub '.review') | Out-Null
        Test-DeploymentBootstrapped -HubPath $hub | Should -BeFalse   # ledger still missing
        Set-Content (Join-Path $hub '.review\coverage.db') 'x'
        Test-DeploymentBootstrapped -HubPath $hub | Should -BeTrue    # both present
    }
    It 'is false when .bare is missing even if the ledger exists' {
        $hub = Join-Path $TestDrive 'dep2'
        New-Item -ItemType Directory -Force -Path (Join-Path $hub '.review') | Out-Null
        Set-Content (Join-Path $hub '.review\coverage.db') 'x'
        Test-DeploymentBootstrapped -HubPath $hub | Should -BeFalse
    }
    It 'is false for a nonexistent deployment path' {
        Test-DeploymentBootstrapped -HubPath (Join-Path $TestDrive 'nope') | Should -BeFalse
    }
}

Describe 'Get-RoutedPersona' {
    It 'defaults to hub-product-owner with no labels' {
        Get-RoutedPersona -Labels @() | Should -Be 'hub-product-owner'
    }
    It 'routes a11y/ux labels to hub-product-user' {
        Get-RoutedPersona -Labels @('bug', 'a11y') | Should -Be 'hub-product-user'
        Get-RoutedPersona -Labels @('UX') | Should -Be 'hub-product-user'
    }
    It 'routes perf/security/tests/deps labels to hub-product-maintenance' {
        Get-RoutedPersona -Labels @('performance') | Should -Be 'hub-product-maintenance'
        Get-RoutedPersona -Labels @('security', 'bug') | Should -Be 'hub-product-maintenance'
        Get-RoutedPersona -Labels @('tests') | Should -Be 'hub-product-maintenance'
    }
    It 'falls back to hub-product-owner for an unrecognized label' {
        Get-RoutedPersona -Labels @('needs-triage') | Should -Be 'hub-product-owner'
    }
}

Describe 'New-SolverSeedPrompt' {
    It 'force-includes WORKTREE.md and ISSUE.md and names the routed persona' {
        $p = New-SolverSeedPrompt -Issue 42 -Folder 'issue-42-foo' -Branch 'fix/issue-42-foo' -Repo 'me/app' -Persona 'hub-product-user'
        $p | Should -Match '(?m)^@WORKTREE\.md\r?$'
        $p | Should -Match '(?m)^@ISSUE\.md\r?$'
        $p | Should -Match 'issue #42'
        $p | Should -Match 'issue-42-foo'
        $p | Should -Match 'fix/issue-42-foo'
        $p | Should -Match 'consult hub-product-user'
        $p | Should -Match 'pre-PR output-review gate'
    }
    It 'defaults the persona to hub-product-owner' {
        (New-SolverSeedPrompt -Issue 1 -Folder 'issue-1-x' -Branch 'fix/issue-1-x' -Repo 'me/app') | Should -Match 'consult hub-product-owner'
    }
}

Describe 'New-GroupedSeedPrompt' {
    It 'force-includes ISSUES.md and one ISSUE-<n>.md per member, and lists every Fixes # target' {
        $p = New-GroupedSeedPrompt -Issues @(12, 15, 19) -Folder 'cluster-12-foo' -Branch 'fix/cluster-12-foo' -Repo 'me/app' -Persona 'hub-product-maintenance'
        $p | Should -Match '(?m)^@ISSUES\.md\r?$'
        $p | Should -Match '(?m)^@ISSUE-12\.md\r?$'
        $p | Should -Match '(?m)^@ISSUE-15\.md\r?$'
        $p | Should -Match '(?m)^@ISSUE-19\.md\r?$'
        $p | Should -Match '#12, #15, #19'
        $p | Should -Match 'routed to hub-product-maintenance'
        $p | Should -Match 'DO NOT merge'
    }
}

Describe 'hub-lib sqlite readers set a busy-timeout' {
    # Get-UnapprovedIssues reads the ledger on the grouped-provisioning / batch approval-recheck path, racing
    # solver worktrees writing it — the same concurrency exposure ledger-lib was hardened for. Every hub-lib
    # `& sqlite3` must pass -cmd ".timeout 8000" so a write-locked DB waits instead of failing the read.
    It 'has no `& sqlite3` reader without -cmd ".timeout ..." (concurrent-writer safety)' {
        $src = Get-Content -Raw (Join-Path $PSScriptRoot 'hub-lib.ps1')
        $bare = [regex]::Matches($src, '&\s+sqlite3\b(?![^\r\n]*\.timeout)')
        $bare.Count | Should -Be 0 -Because 'each hub-lib sqlite3 call must include -cmd ".timeout 8000" (as ledger-lib and review-coverage do)'
    }
}
