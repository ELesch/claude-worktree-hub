# Doc-consistency guards for the project-lane docs (Milestone 6). Stable anchors only
# (script filenames, section headings, load-bearing phrases) — never brittle full-prose matches.
BeforeAll {
    $script:root       = $PSScriptRoot
    $script:claude     = Get-Content -Raw (Join-Path $PSScriptRoot 'CLAUDE.md')
    $script:worktreeMd = Get-Content -Raw (Join-Path $PSScriptRoot 'WORKTREE.md')
    $script:designSpec = Get-Content -Raw (Join-Path $PSScriptRoot 'docs\superpowers\specs\2026-07-03-projects-phases-tasks-design.md')

    # the "## Directory structure" section, sliced to the next "## " header
    $s = $script:claude.IndexOf('## Directory structure')
    $e = $script:claude.IndexOf("`n## ", $s + 5)
    $script:treeBlock = $script:claude.Substring($s, $e - $s)
}

Describe 'Follow-up: the projects design spec uses the shipped CLI verbs (not the stale pre-impl sketches)' {
    # The spec's §11/§13 command sketches predated implementation; the shipped verbs (review-coverage.ps1) are
    # -Slug / -File / -Targets+-Reads. Guard against re-drift so the "Full design" doc stays trustworthy.
    It 'phase add/advance document -Slug, never the never-shipped -Project' {
        $script:designSpec | Should -Not -Match 'phase add -Project'
        $script:designSpec | Should -Not -Match 'phase advance -Project'
    }
    It 'task add documents -Brief/-File, never the never-shipped -BriefFile' {
        $script:designSpec | Should -Not -Match '-BriefFile'
    }
    It 'task target documents -Targets/-Reads, never the never-shipped per-call -Path' {
        $script:designSpec | Should -Not -Match 'task target[^\r\n]*-Path'
    }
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

Describe 'M6: project-lane cheatsheet in the ledger command fence' {
    It 'has a project-lane command block naming the drivers and gates' {
        $claude | Should -Match '# --- project lane'
        $claude | Should -Match 'new-project\.ps1 -Name'
        $claude | Should -Match 'fire-phase\.ps1 -Project'
        $claude | Should -Match 'project approve -Slug'
        $claude | Should -Match 'phase advance -Slug'
    }
}

Describe 'M6: Project lane conceptual overview' {
    It 'has a Project lane section heading' {
        $claude | Should -Match '### Project lane'
    }
    It 'covers the model, both gates, and the one-worktree-per-task rule' {
        $claude | Should -Match 'project . phase . task'   # "project -> phase -> task" (any dash/arrow)
        $claude | Should -Match 'plan gate'
        $claude | Should -Match 'phase gate'
        $claude | Should -Match 'one worktree per task'
    }
    It 'cross-links the existing seed-prompt and merge/advance runbook rather than duplicating them' {
        $claude | Should -Match 'Project-lane seed prompts'
        $claude | Should -Match 'task merge . phase rollup . advance'
    }
}

Describe 'M6: WORKTREE.md planner standing rules' {
    It 'has a 3a project-lane section pointed to from the intro' {
        $worktreeMd | Should -Match '§3a'
        $worktreeMd | Should -Match '## 3a\.'
    }
    It 'documents the planner: writes the plan into the ledger, stops at the plan gate, no product code' {
        $worktreeMd | Should -Match 'planner-<slug>'
        $worktreeMd | Should -Match 'into the ledger'
        $worktreeMd | Should -Match 'no product code'
        $worktreeMd | Should -Match 'plan gate'
    }
}

Describe 'M6: WORKTREE.md task-solver standing rules' {
    It 'documents the task-solver: sourced from a ledger task via TASK.md' {
        $worktreeMd | Should -Match 'Task-solver'
        $worktreeMd | Should -Match '@TASK.md'
        $worktreeMd | Should -Match 'task-<TID>-<slug>'
    }
    It 'documents the two project-task deltas: skips the necessity gate, no Fixes-# line, owns exact paths' {
        $worktreeMd | Should -Match 'SKIP the stage-one'
        $worktreeMd | Should -Match 'No `Fixes #`'
        $worktreeMd | Should -Match 'Own EXACTLY'
        $worktreeMd | Should -Match 'task set -Id'
    }
}

Describe 'Shell standard: PowerShell 7 (pwsh) is documented and configured hub-wide' {
    It 'WORKTREE.md steers every worktree to pwsh 7 — not 5.1, not bash' {
        $worktreeMd | Should -Match 'PowerShell 7'
        $worktreeMd | Should -Match 'pwsh'
        $worktreeMd | Should -Match 'powershell\.exe'   # the explicit "not Windows PowerShell 5.1" steer
    }
    It 'CLAUDE.md states the PowerShell 7 session standard' {
        $claude | Should -Match 'PowerShell 7'
        $claude | Should -Match 'pwsh'
    }
    It 'the committed .claude/settings.json pins the PowerShell tool + shell' {
        $settingsPath = Join-Path $root '.claude\settings.json'
        Test-Path $settingsPath | Should -BeTrue
        $s = Get-Content -Raw $settingsPath | ConvertFrom-Json
        $s.env.CLAUDE_CODE_USE_POWERSHELL_TOOL | Should -Be '1'
        $s.defaultShell | Should -Be 'powershell'
    }
}
