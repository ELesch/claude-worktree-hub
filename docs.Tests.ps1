# Doc-consistency guards for the project-lane docs (Milestone 6). Stable anchors only
# (script filenames, section headings, load-bearing phrases) — never brittle full-prose matches.
BeforeAll {
    $script:root       = $PSScriptRoot
    $script:claude     = Get-Content -Raw (Join-Path $PSScriptRoot 'CLAUDE.md')
    $script:worktreeMd = Get-Content -Raw (Join-Path $PSScriptRoot 'WORKTREE.md')

    # the "## Directory structure" section, sliced to the next "## " header
    $s = $script:claude.IndexOf('## Directory structure')
    $e = $script:claude.IndexOf("`n## ", $s + 5)
    $script:treeBlock = $script:claude.Substring($s, $e - $s)
}

Describe 'M6: directory tree documents every helper + the project worktree types' {
    It 'names every root helper script in the directory tree' {
        $helpers = Get-ChildItem -Path $root -Filter *.ps1 | Where-Object { $_.Name -notlike '*.Tests.ps1' }
        $helpers.Count | Should -BeGreaterThan 20   # sanity: we actually found the helpers
        foreach ($h in $helpers) {
            $treeBlock | Should -Match ([regex]::Escape($h.Name)) -Because "$($h.Name) must be in the CLAUDE.md directory tree"
        }
    }
    It 'lists the planner and task project-lane worktree folder types' {
        $treeBlock | Should -Match 'planner-<slug>'
        $treeBlock | Should -Match 'task-<TID>'
    }
}
