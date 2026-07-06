# Source guard: every project/phase/task status the ledger explorer can display must have an .st-<status> CSS
# rule, so it renders as a coloured badge and not the default/unstyled pill. The explorer derives the badge
# class as `st-${slug(status)}`; slug() lower-cases + hyphenates, and our statuses are already lower-hyphen
# (e.g. 'plan-gate' -> .st-plan-gate). Behavioural render tests (seeded DB -> HTML) live in
# review-coverage.Tests.ps1; this guards the CSS-completeness property those can't easily see.

# discovery-scope data (so -ForEach can bind it): the project/phase/task state machines (review-coverage.ps1).
$ProjectPhaseTaskStatuses = @(
    'planning', 'plan-gate', 'approved', 'in-progress', 'done', 'aborted',   # project
    'pending', 'gated', 'active', 'merged', 'skipped',                       # phase  (merged/done shared w/ project)
    'planned', 'pr-open', 'dropped'                                          # task   (approved/in-progress/merged shared)
)

BeforeAll {
    $script:explorer = Get-Content -Raw (Join-Path $PSScriptRoot 'ledger-explorer.ps1')
}

Describe 'ledger-explorer styles every project/phase/task status badge' {
    It "styles the '<_>' status (.st-<_>)" -ForEach $ProjectPhaseTaskStatuses {
        $script:explorer | Should -Match "\.st-$([regex]::Escape($_))\b" -Because "the explorer renders st-$_ and it must be coloured, not default"
    }
}
