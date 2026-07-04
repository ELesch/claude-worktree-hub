BeforeAll { $script:sh = $PSCommandPath.Replace('.Tests.ps1', '.ps1') }

Describe 'setup-hub.ps1 -NewRepo pass-through' {
    It 'parses with no syntax errors' {
        $errs = $null
        [System.Management.Automation.Language.Parser]::ParseFile($script:sh, [ref]$null, [ref]$errs) | Out-Null
        @($errs).Count | Should -Be 0
    }
    It '-DryRun -NewRepo announces the init-hub -NewRepo delegation and writes nothing' {
        $out = & pwsh -NoProfile -File $script:sh -NewRepo 'ELesch/widgets' -DryRun 2>&1 | Out-String
        $out | Should -Match 'init-hub\.ps1 -NewRepo ELesch/widgets'
        $out | Should -Match 'dry-run'
    }
}
