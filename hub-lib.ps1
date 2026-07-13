<#
  hub-lib.ps1 - shared helpers for the claude-worktree-hub.
  Dot-source it:  . "$PSScriptRoot\hub-lib.ps1"
  Functions: ConvertTo-Slug, Get-IssueAttachmentUrls, Save-IssueImages,
             ConvertTo-LocalLinks, Save-IssueBundle, Save-IssuesIndex, Save-TaskBundle, New-TaskSeedPrompt, New-PlannerSeedPrompt,
             Get-RoutedPersona, New-SolverSeedPrompt, New-GroupedSeedPrompt, Resolve-NewRepoSpec, Resolve-ProjectCommands, Test-DeploymentBootstrapped, Add-HubExclude, Copy-HubExperts
  Requires $HubConfig in scope: dot-source hub-config.ps1 before hub-lib.ps1.
#>

function ConvertTo-Slug {
    param([string]$Text, [int]$MaxWords = 6, [int]$MaxLen = 48)
    if (-not $Text) { $Text = '' }
    $s = $Text.ToLowerInvariant()
    $s = [regex]::Replace($s, '[^a-z0-9]+', '-').Trim('-')
    $words = $s.Split('-') | Where-Object { $_ } | Select-Object -First $MaxWords
    $s = ($words -join '-')
    if ($s.Length -gt $MaxLen) { $s = $s.Substring(0, $MaxLen).Trim('-') }
    if (-not $s) { $s = 'issue' }
    return $s
}

function Get-ClusterName {
    # Folder/branch stem for a grouped wave: cluster-<lowest>-<slug-from-lowest-title>.
    param([Parameter(Mandatory)][int]$Lowest, [string]$Title)
    "cluster-$Lowest-$(ConvertTo-Slug $Title)"
}

function Get-TaskName {
    # Folder/branch stem for a project task worktree: task-<id>-<slug-from-task-name>.
    param([Parameter(Mandatory)][int]$Id, [string]$Name)
    "task-$Id-$(ConvertTo-Slug $Name)"
}

function Resolve-NewRepoSpec {
    <# Pure: derive the repo identity + HTTPS clone URL + target deployment dir for a -NewRepo bootstrap.
       -NewRepo is 'owner/name'. -HubPath overrides the deployment dir; otherwise it defaults to a
       SIBLING '<name>-hub' of -SiblingOf (the current hub root). No side effects, no I/O. #>
    param(
        [Parameter(Mandatory)][string]$NewRepo,
        [string]$HubPath,
        [string]$SiblingOf
    )
    $spec = "$NewRepo".Trim()
    # owner: GitHub login rules (alphanumeric + single hyphens, no leading/trailing hyphen).
    # name:  GitHub repo chars (alphanumeric . _ -). Exactly one slash => rejects 'a/b/c' and empty sides.
    if ($spec -notmatch '^[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?/[A-Za-z0-9._-]+$') {
        throw "-NewRepo must be 'owner/name' with a valid GitHub owner and repo (got '$NewRepo')."
    }
    $owner, $name = $spec.Split('/', 2)
    # the char-class above still admits path components and the reserved .git suffix; reject them
    # explicitly (a valid leading-dot name like '.github' is preserved — it is neither all-dots nor *.git).
    if ($name -match '^\.+$' -or $name -match '\.git$') {
        throw "-NewRepo repo name '$name' is invalid: a GitHub repo can't be '.', '..', or end in '.git'."
    }
    $hub = if ($HubPath) { $HubPath }
           elseif ($SiblingOf) { Join-Path (Split-Path $SiblingOf -Parent) "$name-hub" }
           else { "$name-hub" }
    [pscustomobject]@{
        Owner    = $owner
        Name     = $name
        Repo     = "$owner/$name"
        CloneUrl = "https://github.com/$owner/$name.git"
        HubPath  = $hub
    }
}

function Resolve-ProjectCommands {
    <# Pure: pick the verify/test commands for a freshly-bootstrapped hub.config.json from the base
       worktree's package.json script NAMES + the package manager. Prefers an aggregate 'verify' script;
       otherwise composes verify from the checks the repo actually exposes (typecheck, lint) so hub-doctor
       does not warn about a missing 'verify' script and a solver's pre-PR gate does not run a command that
       fails. testCmd is emitted only when a 'test' script exists. Returns @{ VerifyCmd; TestCmd } with ''
       for anything unavailable. No I/O - the caller reads package.json and passes the script names in. #>
    param([string]$PackageManager = 'pnpm', [string[]]$Scripts = @())
    if ($null -eq $Scripts) { $Scripts = @() }
    $verify =
        if ($Scripts -contains 'verify') { "$PackageManager run verify" }
        else {
            $parts = @()
            if ($Scripts -contains 'typecheck') { $parts += "$PackageManager run typecheck" }
            if ($Scripts -contains 'lint')      { $parts += "$PackageManager run lint" }
            ($parts -join ' && ')
        }
    $test = if ($Scripts -contains 'test') { "$PackageManager test" } else { '' }
    [pscustomobject]@{ VerifyCmd = $verify; TestCmd = $test }
}

function Test-DeploymentBootstrapped {
    # True when a hub deployment dir has BOTH a bootstrapped bare repo (.bare) and its ledger (coverage.db).
    # This is the success criterion new-project.ps1 -NewRepo judges its bootstrap by — an existence check,
    # deliberately NOT setup-hub's global doctor verdict (a stray prereq / base-worktree blocker can fail that
    # even when the repo + ledger were created fine). Extracted here so the decision is unit-testable; the
    # overlay + gh-repo-create + re-dispatch around it are irreducibly integration-only.
    param([Parameter(Mandatory)][string]$HubPath)
    (Test-Path (Join-Path $HubPath '.bare')) -and (Test-Path (Join-Path $HubPath '.review\coverage.db'))
}

function Get-UnapprovedIssues {
    # The members NOT review_status='approved' in the ledger (the grouped provisioning gate).
    # Returns objects with .Issue and .Status ('not synced' when the issue isn't in the ledger).
    param([Parameter(Mandatory)][string]$DbPath, [Parameter(Mandatory)][int[]]$Numbers)
    $bad = @()
    foreach ($n in $Numbers) {
        $rs = (& sqlite3 -cmd ".timeout 8000" $DbPath "SELECT COALESCE(review_status,'') FROM issue WHERE number=$n;")
        if ($LASTEXITCODE -ne 0) { throw "sqlite3 read failed for issue $n (exit $LASTEXITCODE)" }
        if ($rs -ne 'approved') { $bad += [pscustomobject]@{ Issue = $n; Status = $(if ($rs) { $rs } else { 'not synced' }) } }
    }
    return $bad
}

function Get-IssueAttachmentUrls {
    param([string]$Text)
    if (-not $Text) { return @() }
    $patterns = @(
        'https://github\.com/user-attachments/assets/[0-9a-fA-F-]+',
        'https://(?:private-)?user-images\.githubusercontent\.com/[^\s")''>]+'
    )
    $urls = @()
    foreach ($p in $patterns) { $urls += [regex]::Matches($Text, $p) | ForEach-Object { $_.Value } }
    return ($urls | Select-Object -Unique)
}

function Save-IssueImages {
    param([Parameter(Mandatory)][string[]]$Urls, [Parameter(Mandatory)][string]$OutDir)
    New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
    $tok = (gh auth token).Trim()
    $map = @()
    $i = 0
    foreach ($u in $Urls) {
        $i++
        $tmp = Join-Path $OutDir "img-$i"
        # -f fails on HTTP >=400; -L follows the github.com 302 to the signed CDN URL
        # (curl drops the auth header on the cross-host hop, which is correct).
        $ct = (& curl.exe -fsSL -H "Authorization: Bearer $tok" -o $tmp -w "%{content_type}" $u)
        if ($LASTEXITCODE -ne 0) {
            Write-Host "    WARNING: failed to download $u (curl exit $LASTEXITCODE)" -ForegroundColor Yellow
            if (Test-Path $tmp) { Remove-Item $tmp -Force }
            continue
        }
        $ext = switch -Regex ($ct) {
            'png' { '.png'; break }
            'jpe?g' { '.jpg'; break }
            'gif' { '.gif'; break }
            'webp' { '.webp'; break }
            'svg' { '.svg'; break }
            default { '.bin' }
        }
        $final = "$tmp$ext"
        Move-Item -Force $tmp $final
        $map += [pscustomobject]@{ Url = $u; File = $final; Name = (Split-Path $final -Leaf); ContentType = $ct }
    }
    return $map
}

function ConvertTo-LocalLinks {
    param([string]$Text, $Map, [string]$Subdir)
    if (-not $Text) { return $Text }
    foreach ($m in $Map) { $Text = $Text.Replace($m.Url, "$Subdir/$($m.Name)") }
    return $Text
}

function Add-HubExclude {
    param([Parameter(Mandatory)][string]$CommonGitDir, [Parameter(Mandatory)][string[]]$Patterns)
    $infoDir = Join-Path $CommonGitDir 'info'
    New-Item -ItemType Directory -Force -Path $infoDir | Out-Null
    $excl = Join-Path $infoDir 'exclude'
    $existing = if (Test-Path $excl) { Get-Content $excl } else { @() }
    $toAdd = $Patterns | Where-Object { $existing -notcontains $_ }
    if ($toAdd) {
        Add-Content -Path $excl -Value (@('', '# worktree hub: per-worktree issue bundles (never commit)') + $toAdd)
    }
}

function Save-IssueBundle {
    <# Fetch an issue's full resources into $Dest: ISSUE.md (text + comments + metadata,
       with image links rewritten to local paths) and an issue-assets\ folder of images.
       Returns an object with IssueMd, AssetsDir, Images, Title, Number. #>
    # Requires $HubConfig in scope: dot-source hub-config.ps1 before hub-lib.ps1.
    param(
        [Parameter(Mandatory)][int]$Issue,
        [Parameter(Mandatory)][string]$Dest,
        [string]$Repo,   # defaults to $HubConfig.repo when called from a hub script
        [string]$AssetsSubdir = "issue-assets",
        [string]$FileName = "ISSUE.md"   # grouped waves pass ISSUE-<n>.md; single-issue default unchanged
    )
    if (-not $Repo) { $Repo = $HubConfig.repo }
    $fields = 'number,title,state,body,author,assignees,labels,milestone,url,createdAt,updatedAt,comments'
    $raw = & gh issue view $Issue --repo $Repo --json $fields
    if ($LASTEXITCODE -ne 0) { throw "gh issue view failed for #$Issue (exit $LASTEXITCODE)." }
    $j = $raw | ConvertFrom-Json

    $allText = $j.body
    if ($j.comments) { $allText += "`n" + (($j.comments | ForEach-Object { $_.body }) -join "`n") }
    $urls = Get-IssueAttachmentUrls $allText

    $map = @()
    if ($urls) { $map = Save-IssueImages -Urls $urls -OutDir (Join-Path $Dest $AssetsSubdir) }

    $nl = [Environment]::NewLine
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add("# Issue #$($j.number): $($j.title)")
    $lines.Add("")
    $lines.Add("- State: $($j.state)")
    $lines.Add("- Author: $($j.author.login)")
    if ($j.assignees) { $lines.Add("- Assignees: " + (($j.assignees | ForEach-Object { $_.login }) -join ', ')) }
    if ($j.labels) { $lines.Add("- Labels: " + (($j.labels | ForEach-Object { $_.name }) -join ', ')) }
    if ($j.milestone) { $lines.Add("- Milestone: $($j.milestone.title)") }
    $lines.Add("- URL: $($j.url)")
    $lines.Add("- Created: $($j.createdAt)   Updated: $($j.updatedAt)")
    $lines.Add("")
    $lines.Add("> Local copy fetched by the worktree hub. Git-excluded; safe to read, do not commit.")
    $lines.Add("")
    if ($map) {
        $lines.Add("## Attachments (downloaded locally - Read these to see the screenshots)")
        foreach ($m in $map) { $lines.Add("- ``$AssetsSubdir/$($m.Name)``  [$($m.ContentType)]") }
        $lines.Add("")
    }
    $lines.Add("## Description")
    $lines.Add("")
    $lines.Add((ConvertTo-LocalLinks $j.body $map $AssetsSubdir))
    $lines.Add("")
    if ($j.comments -and $j.comments.Count) {
        $lines.Add("## Comments ($($j.comments.Count))")
        $lines.Add("")
        foreach ($c in $j.comments) {
            $lines.Add("### $($c.author.login) - $($c.createdAt)")
            $lines.Add("")
            $lines.Add((ConvertTo-LocalLinks $c.body $map $AssetsSubdir))
            $lines.Add("")
        }
    }

    $issueMd = Join-Path $Dest $FileName
    [System.IO.File]::WriteAllText($issueMd, ($lines -join $nl), (New-Object System.Text.UTF8Encoding($false)))

    return [pscustomobject]@{
        IssueMd   = $issueMd
        AssetsDir = (Join-Path $Dest $AssetsSubdir)
        Images    = $map
        Title     = $j.title
        Number    = $j.number
        Labels    = @($j.labels | ForEach-Object { $_.name })
    }
}

function Save-IssuesIndex {
    <# Write the grouped-wave cover sheet ISSUES.md into $Dest: the member issues (each with its own
       ISSUE-<n>.md brief), the shared owned paths (why these are one wave), and any advisory siblings to
       fold in opportunistically. Pure (no gh / no $HubConfig) so it is unit-testable. Returns the path. #>
    param(
        [Parameter(Mandatory)][string]$Dest,
        [Parameter(Mandatory)][object[]]$Members,   # objects with .Number .Title .Origin .Severity
        [string[]]$SharedPaths = @(),
        [object[]]$Siblings = @(),                   # objects with .Type .Id .Sev .Why .Title
        [string]$Area = ''
    )
    $nl = [Environment]::NewLine
    $lines = New-Object System.Collections.Generic.List[string]
    $nums = @($Members | ForEach-Object { $_.Number })
    $lines.Add("# Grouped wave: issues #" + ($nums -join ', #'))
    $lines.Add("")
    if ($Area) { $lines.Add("- Area: $Area") }
    $lines.Add("- Members: " + $Members.Count)
    $lines.Add("")
    $lines.Add("> Local cover sheet fetched by the worktree hub. Git-excluded; safe to read, do not commit.")
    $lines.Add("> You own ALL of these issues in this one worktree: implement each, then open ONE PR whose")
    $lines.Add("> body carries one ``Fixes #<n>`` line per member. Read each ``ISSUE-<n>.md`` for the full brief.")
    $lines.Add("")
    $lines.Add("## Members")
    $lines.Add("")
    foreach ($m in $Members) {
        $lines.Add("- **#$($m.Number)** [$($m.Origin) - $($m.Severity)] $($m.Title)  (brief: ``ISSUE-$($m.Number).md``)")
    }
    $lines.Add("")
    if ($SharedPaths.Count) {
        $lines.Add("## Shared owned files (why these are one wave)")
        $lines.Add("")
        foreach ($p in $SharedPaths) { $lines.Add("- ``$p``") }
        $lines.Add("")
    }
    if ($Siblings.Count) {
        $lines.Add("## Advisory siblings (proposed findings/recs - verify before bundling; fold in only if cheap & in scope)")
        $lines.Add("")
        foreach ($s in $Siblings) { $lines.Add("- $($s.Type) #$($s.Id) [$($s.Sev)] ($($s.Why)) - $($s.Title)") }
        $lines.Add("")
    }
    $issuesMd = Join-Path $Dest "ISSUES.md"
    [System.IO.File]::WriteAllText($issuesMd, ($lines -join $nl), (New-Object System.Text.UTF8Encoding($false)))
    return $issuesMd
}

function Save-TaskBundle {
    <# Write TASK.md into $Dest for a project task: the brief + owned/read paths + project/phase context, so the
       brief is force-includable via @TASK.md (the task's equivalent of a solver's ISSUE.md). Pure (no gh / no DB
       / no $HubConfig) so it is unit-testable. $Detail is a Get-TaskDetail object. Returns the path. #>
    param([Parameter(Mandatory)][string]$Dest, [Parameter(Mandatory)][object]$Detail)
    $nl = [Environment]::NewLine
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add("# Task #$($Detail.Id): $($Detail.Name)")
    $lines.Add("")
    $lines.Add("- Project: $($Detail.ProjectName)  (slug ``$($Detail.ProjectSlug)``)")
    $lines.Add("- Phase: $($Detail.PhasePosition) - $($Detail.PhaseName)")
    $lines.Add("- Track: $($Detail.Track)")
    if ($Detail.ProjectSynopsis) { $lines.Add("- Project synopsis: $($Detail.ProjectSynopsis)") }
    $lines.Add("")
    $lines.Add("> Local brief written by the worktree hub from the ledger. Git-excluded; safe to read, do not commit.")
    $lines.Add("")
    if (@($Detail.Owns).Count) {
        $lines.Add("## You OWN these files (edit only these; a sibling task owns the rest of the phase)")
        $lines.Add("")
        foreach ($p in $Detail.Owns) { $lines.Add("- ``$p``") }
        $lines.Add("")
    }
    if (@($Detail.Reads).Count) {
        $lines.Add("## Shared / read-only (reconciled at assembly - do not claim ownership)")
        $lines.Add("")
        foreach ($p in $Detail.Reads) { $lines.Add("- ``$p``") }
        $lines.Add("")
    }
    $lines.Add("## Brief")
    $lines.Add("")
    $lines.Add($(if ($Detail.Brief) { $Detail.Brief } else { '(no brief recorded)' }))
    $lines.Add("")
    $taskMd = Join-Path $Dest "TASK.md"
    [System.IO.File]::WriteAllText($taskMd, ($lines -join $nl), (New-Object System.Text.UTF8Encoding($false)))
    return $taskMd
}

function New-TaskSeedPrompt($Cmd, $Proj, $PhasePos, $Repo, $Hub, $DefaultBranch) {
    # The canonical PROJECT task-solver seed prompt (design §12). A task is LEDGER-NATIVE (no GitHub issue) and
    # its necessity was already decided at the project plan gate, so — unlike an issue solver — it runs NO
    # stage-one necessity gate and puts NO 'Fixes #' in the PR. Pure/string-only so it is unit-testable;
    # emitted into the launcher by fire-phase.ps1. $Cmd = a Get-PhaseFireCommands row (.Task .TaskName .Owns
    # .Name .Branch); $Proj = the project object (.Name .Slug).
    $owns = if (@($Cmd.Owns).Count) { ($Cmd.Owns -join ', ') } else { '(see TASK.md)' }
    return @"
@WORKTREE.md
@TASK.md

You are the autonomous task-solver for TASK #$($Cmd.Task) "$($Cmd.TaskName)" - project "$($Proj.Name)" (slug $($Proj.Slug)), phase $PhasePos (repo $Repo).
Worktree: $($Cmd.Name)   Branch: $($Cmd.Branch)

WORKTREE.md is your operating manual; TASK.md is your brief (both force-included above). You OWN exactly these
files: $owns. Do NOT edit files owned by a sibling task in this phase. The full project design is in the ledger:
    & "$Hub\review-coverage.ps1" project plan -Slug $($Proj.Slug)

This is a PROJECT TASK, not a GitHub issue: its necessity was decided at the plan gate, so SKIP the stage-one
product-necessity gate (WORKTREE.md §6a), and there is no issue to close - add NO 'Fixes #' line to the PR.

Implement per repo conventions - research the root cause, follow existing patterns, write clean maintainable
code, and surface problems honestly; never paper over failures. Prove it works with a test that fails without
your change and passes with it. Then run the STAGE-TWO pre-PR output-review gate (WORKTREE.md §6b): get an
independent hub-reviewer review of your diff, resolve what it raises, and re-verify.

Open a PR (base $DefaultBranch); do NOT merge. Record progress on the ledger:
    & "$Hub\review-coverage.ps1" task set -Id $($Cmd.Task) -Status pr-open -Pr <PR#>
    & "$Hub\review-coverage.ps1" progress -Worktree $($Cmd.Name) -Status pr-open -Pr <PR#>
Finish with a completion report (format-report.ps1) and record any out-of-scope finds via recommend.

Begin.
"@
}

function New-PlannerSeedPrompt {
    # The canonical gated PLANNER seed prompt (design §11). The planner writes the DESIGN (spec + plan + phases
    # + file-disjoint tasks) INTO the ledger, then STOPS at the plan gate - it writes NO product code. Self-
    # contained (works before WORKTREE.md gains a planner section) and uses the REAL review-coverage.ps1 verbs
    # (phase add -Slug/-Position, task add -Phase/-File, task target -Targets/-Reads). Pure/string-only so it is
    # unit-testable; emitted into the launcher by new-project.ps1. NOTE: the id param is -ProjectId, never $Pid
    # ($PID is a PowerShell automatic variable).
    param(
        [Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string]$Slug,
        [string]$ProjectId = '<pid>',
        [Parameter(Mandatory)][string]$Folder, [Parameter(Mandatory)][string]$Branch,
        [string]$Repo = '<owner/repo>', [Parameter(Mandatory)][string]$Hub,
        [string]$Persona = 'hub-principal', [string]$Preamble = '/superpowers:using-superpowers'
    )
    $pre = if ($Preamble) { "$Preamble`n`n" } else { '' }
    return @"
$pre@WORKTREE.md

You are the PLANNER for project "$Name" (slug $Slug, project id $ProjectId) in repo $Repo.
Worktree: $Folder   Branch: $Branch.  You write the DESIGN into the ledger, NOT product code.

WORKTREE.md is your operating manual. Produce a spec + plan + phase/task breakdown, STAGE IT ALL IN THE LEDGER
via the commands below, then STOP for my approval. Use in-process subagents for parallel research - NEVER a
headless 'claude --print' (it bills off-subscription).

0. NECESSITY (stage zero): consult $Persona in-process (curate the intent + $Hub\PRODUCT.md + any existing
   code) to confirm this initiative is worth doing and right-sized. Record the consult. HALT and ask me if not.
1. RESEARCH / ARCHITECT (subagents in parallel):
     - existing repo -> map the affected surfaces, constraints, and conventions.
     - new / blank repo -> design the architecture from PRODUCT.md (stack, modules, data, boundaries).
2. STAGE THE PLAN IN THE LEDGER (compose long-form docs to a scratch file, then import - avoids CLI quoting):
     - Spec (problem, requirements, constraints, acceptance, the necessity verdict) -> spec.scratch.md, then
         & "$Hub\review-coverage.ps1" project set-spec -Slug $Slug -File spec.scratch.md
     - Plan (architecture, the phase breakdown, risks, test strategy) -> plan.scratch.md, then
         & "$Hub\review-coverage.ps1" project set-plan -Slug $Slug -File plan.scratch.md
     - ORDERED PHASES (position 1,2,3...; put work that must land first in an EARLIER phase):
         & "$Hub\review-coverage.ps1" phase add -Slug $Slug -Position <k> -Name '<phase>' -Goal '<what done means>'
     - FILE-DISJOINT TASKS per phase (each task = ONE worktree). YOU OWN the disjointness guarantee: no two
       tasks in the SAME phase may OWN the same file (put such work in different phases). One brief per task:
         & "$Hub\review-coverage.ps1" task add -Phase <phaseId> -Name '<task>' -File task.scratch.md -Track simple|complex
         & "$Hub\review-coverage.ps1" task target -Task <taskId> -Targets '<owned;owned2>' -Reads '<shared;read-only>'
3. GATE - move the project to the plan gate and STOP:
     & "$Hub\review-coverage.ps1" project set -Slug $Slug -Status plan-gate
     & "$Hub\review-coverage.ps1" progress -Worktree $Folder -Status spec-gate
   Present your key decisions + the phase/task breakdown as a completion report (format-report.ps1) and WAIT
   for my approval. Do NOT fire any phase, spawn any task worktree, or write product code.

Begin.
"@
}

function Get-RoutedPersona {
    <# Route an issue to the stage-one product-necessity persona per CLAUDE.md's label table
       ("Product-necessity gate (stage one)"): UX/a11y/copy -> hub-product-user; perf/tech-debt/
       security/deps/observability/tests/tooling -> hub-product-maintenance; else the default,
       hub-product-owner. Pure/string-only so it is unit-testable. #>
    param([string[]]$Labels = @())
    $userWords = @('a11y', 'accessibility', 'ux', 'ui', 'design', 'onboarding', 'copy', 'error-message', 'usability')
    $maintWords = @('performance', 'perf', 'refactor', 'tech-debt', 'techdebt', 'security', 'deps', 'dependencies',
                    'observability', 'tests', 'testing', 'tooling', 'infra', 'ci')
    $l = @($Labels | Where-Object { $_ } | ForEach-Object { $_.ToLowerInvariant() })
    if (@($l | Where-Object { $userWords -contains $_ }).Count -gt 0) { return 'hub-product-user' }
    if (@($l | Where-Object { $maintWords -contains $_ }).Count -gt 0) { return 'hub-product-maintenance' }
    return 'hub-product-owner'
}

function New-SolverSeedPrompt {
    <# The canonical autonomous (simple-track) solver seed prompt from CLAUDE.md ("the canonical
       autonomous (simple-track) solver prompt"). Pure/string-only so it is unit-testable; emitted
       into the launcher by new-worktree.ps1 for a single -Issue worktree. #>
    param(
        [Parameter(Mandatory)][int]$Issue, [Parameter(Mandatory)][string]$Folder, [Parameter(Mandatory)][string]$Branch,
        [Parameter(Mandatory)][string]$Repo, [string]$Persona = 'hub-product-owner'
    )
    return @"
@WORKTREE.md
@ISSUE.md

You are the autonomous solver for GitHub issue #$Issue (repo $Repo).
Worktree: $Folder   Branch: $Branch

WORKTREE.md (above) is your operating manual - follow it. ISSUE.md (above) is your brief.
Where WORKTREE.md shows <FOLDER>/<BRANCH>/<N>/<M>, use this worktree's values ($Folder / $Branch / $Issue / the PR you open).

Stage one (before any code): run the stage-one product-necessity gate in WORKTREE.md - consult $Persona, curating the issue + current code + origin + PRODUCT.md, to confirm this is real, necessary, and right-sized. HALT or ask me per that section if it isn't.

Before the PR (stage two): run the pre-PR output-review gate (WORKTREE.md section 6b) - prove the fix works (a test that fails without it, passes with it) and get an independent hub-reviewer code review of your diff; resolve what it raises and re-verify, then open the PR.

Begin.
"@
}

function New-GroupedSeedPrompt {
    <# The canonical grouped-wave solver seed prompt from CLAUDE.md ("Grouped-wave solver prompt").
       Pure/string-only so it is unit-testable; emitted into the launcher by new-worktree.ps1 for a
       -Issues N,M,... worktree. #>
    param(
        [Parameter(Mandatory)][int[]]$Issues, [Parameter(Mandatory)][string]$Folder, [Parameter(Mandatory)][string]$Branch,
        [Parameter(Mandatory)][string]$Repo, [string]$Persona = 'hub-product-owner'
    )
    $mentions = ($Issues | ForEach-Object { "@ISSUE-$_.md" }) -join "`n"
    $numList = ($Issues | ForEach-Object { "#$_" }) -join ', '
    return @"
@WORKTREE.md
@ISSUES.md
$mentions

You are the autonomous solver for a GROUPED WAVE of GitHub issues $numList (repo $Repo) - same area.
Worktree: $Folder   Branch: $Branch

WORKTREE.md (above) is your operating manual - follow it, especially section 2a "Grouped waves". ISSUES.md is the wave cover sheet; each ISSUE-<n>.md is that member's full brief (all force-included above).

You own ALL of these issues in this one worktree. Implement each member's fix on this branch, then open ONE PR whose body has one ``Fixes #<n>`` line per member ($numList) so they all auto-close on merge. DO NOT merge.

Stage one (before any code): run the stage-one product-necessity gate (WORKTREE.md section 6a) ONCE for the wave, routed to $Persona, judging EACH member. Drop or ask about any member the persona flags as not-necessary (per section 2a) - do not halt the whole wave.

Before the PR (stage two): run the pre-PR output-review gate (WORKTREE.md section 6b) ONCE over the combined diff - prove each member's fix works and get an independent hub-reviewer review that confirms every member's acceptance criteria; resolve what it raises and re-verify, then open the single PR.

Begin.
"@
}

function Copy-HubExperts {
    # Copy the hub's hub-*.md advisory agents into a worktree's .claude\agents (creating it).
    # Returns the number copied (0 if the hub has none). Leaves any app-owned agents untouched.
    param([Parameter(Mandatory)][string]$Hub, [Parameter(Mandatory)][string]$WtPath)
    $src = Join-Path $Hub '.claude\agents'
    $agents = @(Get-ChildItem -Path $src -Filter 'hub-*.md' -File -ErrorAction SilentlyContinue)
    if (-not $agents) { return 0 }
    $dest = Join-Path $WtPath '.claude\agents'
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    foreach ($a in $agents) { Copy-Item $a.FullName (Join-Path $dest $a.Name) -Force }
    return $agents.Count
}
