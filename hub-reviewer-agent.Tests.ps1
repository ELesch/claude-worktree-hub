BeforeAll {
    $script:AgentsDir = Join-Path $PSScriptRoot '.claude/agents'
    $script:Reviewer  = 'hub-reviewer'
}

Describe 'hub-reviewer pre-PR output-review agent' {
    It 'has the reviewer agent file' {
        (Test-Path (Join-Path $AgentsDir "$Reviewer.md")) | Should -BeTrue -Because "$Reviewer.md must exist"
    }

    It 'has valid read-only frontmatter (name, tools, opus, description)' {
        $c = Get-Content (Join-Path $AgentsDir "$Reviewer.md") -Raw
        $c | Should -Match "(?m)^name:\s*$Reviewer\s*$"
        $c | Should -Match "(?m)^tools:\s*Read,\s*Grep,\s*Glob\s*$"
        $c | Should -Match "(?m)^model:\s*opus\s*$"
        $c | Should -Match "(?m)^description:\s*\S"
    }

    It 'prompt has the required review output structure' {
        $c = Get-Content (Join-Path $AgentsDir "$Reviewer.md") -Raw
        $c | Should -Match '\*\*Correctness:\*\*'
        $c | Should -Match '\*\*Acceptance criteria:\*\*'
        $c | Should -Match '\*\*Tests:\*\*'
        $c | Should -Match '\*\*Verdict:\*\*'
        $c | Should -Match '\*\*Also consult:\*\*'
    }

    It 'offers the ship | fix-first | needs-human verdict vocabulary' {
        $c = Get-Content (Join-Path $AgentsDir "$Reviewer.md") -Raw
        $c | Should -Match 'ship'
        $c | Should -Match 'fix-first'
        $c | Should -Match 'needs-human'
    }

    It 'is independent (reviews a diff it did not write) and read-only' {
        $c = Get-Content (Join-Path $AgentsDir "$Reviewer.md") -Raw
        $c | Should -Match '(?i)diff'
        $c | Should -Match '(?i)did not write|independent'
        $c | Should -Match '(?i)never edit code'
    }

    It 'matches the hub-*.md provisioning glob (so worktrees receive it)' {
        $globbed = @(Get-ChildItem -Path $AgentsDir -Filter 'hub-*.md' -File).Name
        $globbed | Should -Contain "$Reviewer.md"
    }
}
