# Source guard: every project/phase/task status a ledger renderer can display must have an .st-<status> CSS
# rule, so it renders as a coloured badge and not the default/unstyled pill. Both renderers derive the badge
# class as `st-${slug(status)}`; slug() lower-cases + hyphenates, and our statuses are already lower-hyphen
# (e.g. 'plan-gate' -> .st-plan-gate). Behavioural render tests (seeded DB -> HTML) live in
# review-coverage.Tests.ps1; this guards the CSS-completeness property those can't easily see.

# discovery-scope data (so -ForEach can bind it): the project/phase/task state machines (review-coverage.ps1).
$ProjectPhaseTaskStatuses = @(
    'planning', 'plan-gate', 'approved', 'in-progress', 'done', 'aborted',   # project
    'pending', 'gated', 'active', 'merged', 'skipped',                       # phase  (merged/done shared w/ project)
    'planned', 'pr-open', 'dropped'                                          # task   (approved/in-progress/merged shared)
)
# ledger-to-html's "Open projects" section shows only non-terminal PROJECT statuses (status != done/aborted),
# as project-level badges (phases/tasks are rendered as counts there, not status badges).
$OpenProjectStatuses = @('planning', 'plan-gate', 'approved', 'in-progress')

BeforeAll {
    $script:explorer  = Get-Content -Raw (Join-Path $PSScriptRoot 'ledger-explorer.ps1')
    $script:dashboard = Get-Content -Raw (Join-Path $PSScriptRoot 'ledger-to-html.ps1')
}

Describe 'ledger-explorer styles every project/phase/task status badge' {
    It "styles the '<_>' status (.st-<_>)" -ForEach $ProjectPhaseTaskStatuses {
        $script:explorer | Should -Match "\.st-$([regex]::Escape($_))\b" -Because "the explorer renders st-$_ and it must be coloured, not default"
    }
}

Describe 'ledger-to-html styles the open project status badges it can show' {
    It "styles the '<_>' project status (.st-<_>)" -ForEach $OpenProjectStatuses {
        $script:dashboard | Should -Match "\.st-$([regex]::Escape($_))\b" -Because "the Open projects section renders st-$_ and it must be coloured, not default"
    }
}
