BeforeAll { $script:ih = $PSCommandPath.Replace('.Tests.ps1', '.ps1') }

Describe 'init-hub.ps1 -NewRepo (bootstrap a brand-new repo)' {
    It 'parses with no syntax errors' {
        $errs = $null
        [System.Management.Automation.Language.Parser]::ParseFile($script:ih, [ref]$null, [ref]$errs) | Out-Null
        @($errs).Count | Should -Be 0
    }
    It 'throws when neither -CloneUrl nor -NewRepo is given' {
        { & $script:ih -DryRun 6>$null } | Should -Throw -ExpectedMessage '*-NewRepo*'
    }
    It 'throws when BOTH -CloneUrl and -NewRepo are given' {
        { & $script:ih -CloneUrl 'https://github.com/o/r.git' -NewRepo 'o/r' -DryRun 6>$null } |
            Should -Throw -ExpectedMessage '*not both*'
    }
    It '-DryRun -NewRepo prints the gh repo create step + the derived clone URL, and writes nothing' {
        $out = (& $script:ih -NewRepo 'ELesch/widgets' -DryRun 6>&1) -join "`n"
        $out | Should -Match 'gh repo create'
        $out | Should -Match 'ELesch/widgets'
        $out | Should -Match 'widgets\.git'
        $out | Should -Match 'dry-run'
    }
    It '-DryRun -NewRepo validates owner/name (a bad slug throws)' {
        { & $script:ih -NewRepo 'notaslug' -DryRun 6>$null } | Should -Throw -ExpectedMessage '*owner/name*'
    }
}
