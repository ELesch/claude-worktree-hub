<#
.SYNOPSIS
    Review-coverage ledger for the worktree hub (SQLite). Central store for review topics + schedule,
    findings, and all-worktree activity.
.DESCRIPTION
    DB: .review\coverage.db (hub-local, untracked). Tables:
      inventory  - modules + resources + surfaces (the coverage matrix source)
      topic      - a coverage cell (subject x lens) with priority, cadence, last_run
      run        - review-run history
      finding    - findings reviewers write (staged candidate issues): proposed -> verified -> filed -> completed
      finding_link - related/dependency edges between findings (kind: related|duplicate-of|depends-on|blocks)
      activity   - lifecycle events from EVERY worktree (recon/solver/...) = the live event feed
      worktree   - ONE row per worktree, status updated as it progresses = the live monitor view
      recommendation - out-of-scope follow-ups a SOLVER found: proposed -> filed (GH issue) / dismissed
    Commands:
      init | seed | due [-N k] | run [-N k] | report | status [-N k]
      activity -Worktree w -WType t -Event e [-Detail d]        (append a lifecycle event)
      finding  -Worktree w -Topic t -Title s [-Severity .. -Category .. -Detail .. -Suggestion ..]
      complete -Topic t -Worktree w [-Status s]                 (stamp topic last_run + finish run)
      findings [-Status proposed | -Unverified] | promote -Id n (recon triage + file as a GH issue)
      verify   -Id n -Verdict <still-valid|already-fixed|partially-fixed|out-of-scope|needs-info>
               [-Severity .. -Scope '..' -FixedBy '..' -Confidence .. -Note '..' -Related '12,15' -DependsOn '9' -Dismiss]
      resolve  -Id n [-Issue M]                                 (stamp completed_at + status=completed at merge)
      register -Worktree w -WType solver -Issue N -Branch b      (orchestrator: add a worktree to the monitor)
      register -Worktree w -WType solver -Issues N,M,.. -Branch b (grouped wave: links all members)
      progress -Worktree w -Status <working|spec-gate|pr-open|merged|retired|blocked|failed> [-Pr M] [-Note d]
      recommend -Worktree w -Issue N -Title '..' [-Area a -Severity s -Detail d]   (solver: out-of-scope issue)
      monitor | recommendations [-Status proposed] | file-rec -Id n | dismiss-rec -Id n
.EXAMPLE
    & .\review-coverage.ps1 init
    & .\review-coverage.ps1 seed
    & .\review-coverage.ps1 due -N 5
    & .\review-coverage.ps1 report
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)][string]$Command = 'help',
    [Parameter(Position = 1)][string]$Sub,          # sub-command for 'issue' (sync|review|record-review|list|show|approve|dismiss|next|unreviewed)
    [int]$N = 8,
    [int]$Id,
    [string]$Worktree, [string]$WType, [string]$Event, [string]$Detail,
    [string]$Topic, [string]$Title, [string]$Severity = 'Medium', [string]$Category, [string]$Suggestion,
    [string]$Status = 'proposed',
    [int]$Issue, [string[]]$Issues, [string]$Branch, [int]$Pr, [int]$Batch, [string]$Area, [string]$Note,   # -Issues: grouped-wave membership (comma list, quoted or not - see ConvertTo-IssueNumbers); -Batch: batch link (register)
    [string]$Verdict, [string]$Scope, [string]$FixedBy, [string]$Confidence, [string]$Related, [string]$DependsOn,
    [string]$Targets, [string]$Reads, [string]$Effort, [string]$Track,   # issue-review fields
    [int]$MaxIssues = 4, [int]$MaxFiles = 8,                              # issue clusters: per-cluster caps
    [switch]$Unverified, [switch]$Dismiss, [switch]$All,
    [string]$Repo,
    [string]$Target,    # hub-resolve: where the fix landed (prompt|config|script|memory). NB: distinct from -Targets (issue owned-paths).
    [string]$DbPath,    # override the ledger path (tests / pre-bootstrap); default <hub>\.review\coverage.db
    [string]$Expert, [string]$Question, [string]$Advice, [string]$Decision, [string]$Followed, [string]$Rationale,   # consult fields (-Followed: yes|partial|overridden)
    [string]$Slug, [string]$Name, [string]$Intent, [string]$RepoKind, [string]$Goal, [string]$Synopsis,   # project/phase fields
    [string]$Brief, [string]$File,                          # task brief (inline / imported); set-spec/set-plan file
    [int]$Position, [int]$Phase, [int]$Task, [int]$Project, # phase position; phase id; task id; worktree->project link
    [switch]$Force,                                         # override a gate (project approve / phase advance)
    [switch]$DryRun
)
$ErrorActionPreference = 'Stop'
# Ledger/monitor verbs are local SQLite and must work even before the hub is configured
# (no hub.config.json yet — tests, or `monitor` on a half-set-up hub). Only the GitHub/
# base-worktree verbs (seed / promote / file-rec / issue sync) actually need config.
try { . (Join-Path $PSScriptRoot 'hub-config.ps1') }   # sets $Hub + $HubConfig
catch { $Hub = $PSScriptRoot; $HubConfig = $null; $configError = $_ }
if (-not $Repo -and $HubConfig) { $Repo = $HubConfig.repo }
if (-not $HubConfig -and (($Command -in @('seed', 'promote', 'file-rec')) -or ($Command -eq 'issue' -and $Sub -eq 'sync'))) {
    throw $configError
}
$db = if ($DbPath) { $DbPath } else {
    $reviewDir = Join-Path $Hub '.review'
    if (-not (Test-Path $reviewDir)) { New-Item -ItemType Directory -Force -Path $reviewDir | Out-Null }
    Join-Path $reviewDir 'coverage.db'
}

. (Join-Path $PSScriptRoot 'ledger-lib.ps1')   # q + ActiveMemberIssuesSql + Get-IssueClusterPlan + ConvertTo-BatchSets
# .timeout makes concurrent writers (8+ solver worktrees) wait instead of failing with "database is locked"
# (silently, unlike `PRAGMA busy_timeout` which echoes the value).
function Exec([string]$sql) {
    $sql | & sqlite3 -cmd ".timeout 8000" $db
    # Native sqlite3 failures do NOT trip $ErrorActionPreference='Stop'; surface them instead of
    # silently dropping the write (a stamped topic with no rows is worse than a loud failure).
    if ($LASTEXITCODE -ne 0) { throw "sqlite3 write failed (exit $LASTEXITCODE): $($sql.Substring(0,[Math]::Min(160,$sql.Length)))" }
}
function Query([string]$sql) {
    & sqlite3 -cmd ".timeout 8000" -header -column $db $sql
    if ($LASTEXITCODE -ne 0) { Write-Warning "sqlite3 query failed (exit $LASTEXITCODE)" }
}
# Scalar read with the same busy-timeout; throws on a real sqlite error instead of returning '' (which
# would silently misclassify issue origin/severity in `issue sync` under concurrent write locks).
function Scalar([string]$sql) {
    $r = & sqlite3 -cmd ".timeout 8000" $db $sql
    if ($LASTEXITCODE -ne 0) { throw "sqlite3 read failed (exit $LASTEXITCODE): $sql" }
    return $r
}
function NullableInt([int]$v) { if ($v -gt 0) { "$v" } else { 'NULL' } }

switch ($Command) {

    'init' {
        Exec @'
PRAGMA journal_mode=WAL;
CREATE TABLE IF NOT EXISTS inventory(
  id INTEGER PRIMARY KEY, kind TEXT NOT NULL, name TEXT NOT NULL UNIQUE, area TEXT, importance INTEGER DEFAULT 3);
CREATE TABLE IF NOT EXISTS topic(
  id INTEGER PRIMARY KEY, subject TEXT NOT NULL, lens TEXT NOT NULL, title TEXT,
  priority INTEGER DEFAULT 3, cadence_days INTEGER, enabled INTEGER DEFAULT 1,
  last_run_at TEXT, last_status TEXT, last_issues INTEGER DEFAULT 0, UNIQUE(subject,lens));
CREATE TABLE IF NOT EXISTS run(
  id INTEGER PRIMARY KEY, topic_id INTEGER, worktree TEXT,
  started_at TEXT DEFAULT (datetime('now')), finished_at TEXT, status TEXT DEFAULT 'running',
  candidates INTEGER DEFAULT 0, filed INTEGER DEFAULT 0);
CREATE TABLE IF NOT EXISTS finding(
  id INTEGER PRIMARY KEY, run_id INTEGER, worktree TEXT, topic TEXT, title TEXT NOT NULL,
  severity TEXT, category TEXT, evidence TEXT, suggestion TEXT, status TEXT DEFAULT 'proposed',
  github_issue INTEGER, created_at TEXT DEFAULT (datetime('now')),
  verdict TEXT, confidence TEXT, orig_severity TEXT, scope TEXT, fixed_by TEXT,
  verify_notes TEXT, verified_at TEXT, completed_at TEXT);
CREATE TABLE IF NOT EXISTS finding_link(
  id INTEGER PRIMARY KEY, finding_id INTEGER NOT NULL, related_id INTEGER NOT NULL,
  kind TEXT NOT NULL, note TEXT, created_at TEXT DEFAULT (datetime('now')));
CREATE TABLE IF NOT EXISTS activity(
  id INTEGER PRIMARY KEY, worktree TEXT, wtype TEXT, event TEXT, detail TEXT, at TEXT DEFAULT (datetime('now')));
CREATE TABLE IF NOT EXISTS worktree(
  id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE, wtype TEXT, issue INTEGER, branch TEXT, pr INTEGER,
  status TEXT DEFAULT 'registered', note TEXT,
  created_at TEXT DEFAULT (datetime('now')), updated_at TEXT DEFAULT (datetime('now')));
CREATE TABLE IF NOT EXISTS recommendation(
  id INTEGER PRIMARY KEY, worktree TEXT, source_issue INTEGER, title TEXT NOT NULL, detail TEXT,
  area TEXT, severity TEXT, status TEXT DEFAULT 'proposed', github_issue INTEGER,
  created_at TEXT DEFAULT (datetime('now')),
  verdict TEXT, confidence TEXT, orig_severity TEXT, scope TEXT, fixed_by TEXT,
  verify_notes TEXT, verified_at TEXT, completed_at TEXT);
CREATE TABLE IF NOT EXISTS issue(
  number INTEGER PRIMARY KEY, title TEXT, labels TEXT, author TEXT, origin TEXT,
  review_status TEXT DEFAULT 'synced',
  verdict TEXT, severity TEXT, orig_severity TEXT, effort TEXT, track TEXT,
  confidence TEXT, review_notes TEXT, finding_id INTEGER, recommendation_id INTEGER,
  synced_at TEXT DEFAULT (datetime('now')), reviewed_at TEXT, approved_at TEXT,
  updated_at TEXT DEFAULT (datetime('now')));
CREATE TABLE IF NOT EXISTS issue_target(
  id INTEGER PRIMARY KEY, issue_number INTEGER NOT NULL, path TEXT NOT NULL,
  ownership TEXT DEFAULT 'owns');
CREATE TABLE IF NOT EXISTS issue_link(
  id INTEGER PRIMARY KEY, issue_number INTEGER NOT NULL, related_number INTEGER NOT NULL,
  kind TEXT NOT NULL, note TEXT, created_at TEXT DEFAULT (datetime('now')));
CREATE TABLE IF NOT EXISTS worktree_issue(
  id INTEGER PRIMARY KEY, worktree TEXT NOT NULL, issue_number INTEGER NOT NULL,
  UNIQUE(worktree, issue_number));
CREATE TABLE IF NOT EXISTS hubfinding(
  id INTEGER PRIMARY KEY, source TEXT, wtype TEXT, category TEXT, title TEXT NOT NULL, detail TEXT,
  severity TEXT, status TEXT DEFAULT 'open', target TEXT, resolution TEXT,
  created_at TEXT DEFAULT (datetime('now')), resolved_at TEXT);
CREATE TABLE IF NOT EXISTS consult(
  id INTEGER PRIMARY KEY, worktree TEXT, wtype TEXT, expert TEXT NOT NULL, area TEXT, issue INTEGER,
  question TEXT NOT NULL, advice TEXT, decision TEXT, followed TEXT, rationale TEXT,
  created_at TEXT DEFAULT (datetime('now')));
CREATE TABLE IF NOT EXISTS batch(
  id INTEGER PRIMARY KEY,                          -- batch number (auto-assigned by new-batch.ps1; or explicit)
  label TEXT, status TEXT DEFAULT 'in-process',    -- in-process -> merged -> retired | aborted
  notes TEXT,                                      -- plan + results: anchors, migrations carried, what dropped/deferred
  created_at TEXT DEFAULT (datetime('now')), updated_at TEXT DEFAULT (datetime('now')));
CREATE TABLE IF NOT EXISTS project(
  id INTEGER PRIMARY KEY, slug TEXT NOT NULL UNIQUE, name TEXT NOT NULL, intent TEXT,
  status TEXT DEFAULT 'planning',        -- planning -> plan-gate -> approved -> in-progress -> done | aborted
  repo_kind TEXT DEFAULT 'existing',     -- existing | new
  spec TEXT, plan TEXT, synopsis TEXT, planner_worktree TEXT,
  created_at TEXT DEFAULT (datetime('now')), updated_at TEXT DEFAULT (datetime('now')), notes TEXT);
CREATE TABLE IF NOT EXISTS phase(
  id INTEGER PRIMARY KEY, project_id INTEGER NOT NULL, position INTEGER NOT NULL,
  name TEXT NOT NULL, goal TEXT,
  status TEXT DEFAULT 'pending',         -- pending -> gated -> active -> merged -> done | skipped
  gate_note TEXT,
  created_at TEXT DEFAULT (datetime('now')), updated_at TEXT DEFAULT (datetime('now')),
  UNIQUE(project_id, position));
CREATE TABLE IF NOT EXISTS task(
  id INTEGER PRIMARY KEY, project_id INTEGER NOT NULL, phase_id INTEGER NOT NULL,
  name TEXT NOT NULL, brief TEXT, track TEXT DEFAULT 'simple',
  status TEXT DEFAULT 'planned',         -- planned -> approved -> in-progress -> pr-open -> merged | dropped
  worktree TEXT, branch TEXT, pr INTEGER,
  created_at TEXT DEFAULT (datetime('now')), updated_at TEXT DEFAULT (datetime('now')), notes TEXT);
CREATE TABLE IF NOT EXISTS task_target(
  id INTEGER PRIMARY KEY, task_id INTEGER NOT NULL, path TEXT NOT NULL, ownership TEXT DEFAULT 'owns');
CREATE INDEX IF NOT EXISTS ix_activity_at ON activity(at);
CREATE INDEX IF NOT EXISTS ix_finding_status ON finding(status);
CREATE INDEX IF NOT EXISTS ix_worktree_status ON worktree(status);
CREATE INDEX IF NOT EXISTS ix_recommendation_status ON recommendation(status);
CREATE INDEX IF NOT EXISTS ix_finding_link_finding ON finding_link(finding_id);
CREATE INDEX IF NOT EXISTS ix_issue_status ON issue(review_status);
CREATE INDEX IF NOT EXISTS ix_issue_target_num ON issue_target(issue_number);
CREATE INDEX IF NOT EXISTS ix_issue_target_path ON issue_target(path);
CREATE INDEX IF NOT EXISTS ix_worktree_issue_wt ON worktree_issue(worktree);
CREATE INDEX IF NOT EXISTS ix_worktree_issue_issue ON worktree_issue(issue_number);
CREATE INDEX IF NOT EXISTS ix_hubfinding_status ON hubfinding(status);
CREATE INDEX IF NOT EXISTS ix_consult_expert ON consult(expert);
CREATE INDEX IF NOT EXISTS ix_phase_project ON phase(project_id);
CREATE INDEX IF NOT EXISTS ix_task_phase ON task(phase_id);
CREATE INDEX IF NOT EXISTS ix_task_project ON task(project_id);
CREATE INDEX IF NOT EXISTS ix_task_target_task ON task_target(task_id);
'@
        # migrate pre-existing DBs: CREATE TABLE IF NOT EXISTS won't add columns to an existing table.
        $verifyCols = [ordered]@{ verdict = 'TEXT'; confidence = 'TEXT'; orig_severity = 'TEXT'; scope = 'TEXT'; fixed_by = 'TEXT'; verify_notes = 'TEXT'; verified_at = 'TEXT'; completed_at = 'TEXT' }
        foreach ($t in 'finding', 'recommendation') {
            $have = @((& sqlite3 $db "SELECT name FROM pragma_table_info('$t');") -split "`r?`n" | ForEach-Object { $_.Trim() })
            foreach ($c in $verifyCols.Keys) { if ($have -notcontains $c) { Exec "ALTER TABLE $t ADD COLUMN $c $($verifyCols[$c]);" } }
        }
        # add worktree.batch (grouping link) + index if missing (pre-existing DBs); fresh DBs get it here too
        $wtHave = @((& sqlite3 $db "SELECT name FROM pragma_table_info('worktree');") -split "`r?`n" | ForEach-Object { $_.Trim() })
        if ($wtHave -notcontains 'batch') { Exec "ALTER TABLE worktree ADD COLUMN batch INTEGER;" }
        Exec "CREATE INDEX IF NOT EXISTS ix_worktree_batch ON worktree(batch);"
        if ($wtHave -notcontains 'project') { Exec "ALTER TABLE worktree ADD COLUMN project INTEGER;" }
        Exec "CREATE INDEX IF NOT EXISTS ix_worktree_project ON worktree(project);"
        Write-Host "initialized $db" -ForegroundColor Green
    }

    'seed' {
        # 1) inventory: scan modules from the base worktree
        $rows = @()
        foreach ($d in 'components', 'lib') {
            $p = Join-Path $Hub "$($HubConfig.baseWorktree)\$d"
            if (Test-Path $p) { Get-ChildItem -Directory $p | ForEach-Object { $rows += "INSERT OR IGNORE INTO inventory(kind,name,area) VALUES('module','$(q "$d/$($_.Name)")','$(q $_.Name)');" } }
        }
        # surfaces (generic)
        'app', 'database', 'logs', 'security', 'performance', 'a11y', 'deps', 'tests' | ForEach-Object {
            $rows += "INSERT OR IGNORE INTO inventory(kind,name,area,importance) VALUES('surface','$_','$_',4);"
        }
        # 2) generic starter topics (subject|lens|title|priority|cadence_days)
        # Edit $seedTopics for your project, or extend with a repo scan.
        $seedTopics = @(
            'app|security|App: authz, input validation, secrets, multi-tenant isolation|1|14',
            'app|performance|App: data-fetch waterfalls, heavy components, bundle size|2|30',
            'app|a11y|App: accessibility (roles, labels, focus, contrast)|3|30',
            'database|security|Database: access rules / RLS, integrity, exposure|1|14',
            'database|performance|Database: indexes, slow queries, N+1|2|30',
            'deps|security|Dependencies: known-vuln + supply-chain risk|2|30',
            'logs|errors|Runtime + build logs: errors & warnings by frequency|1|7',
            'tests|coverage|Test coverage gaps on critical paths|3|30'
        )
        foreach ($t in $seedTopics) {
            $s, $l, $ti, $pr, $cd = $t -split '\|'
            $rows += "INSERT OR IGNORE INTO topic(subject,lens,title,priority,cadence_days) VALUES('$(q $s)','$(q $l)','$(q $ti)',$pr,$cd);"
        }
        Exec ($rows -join "`n")
        $inv = (& sqlite3 $db "SELECT count(*) FROM inventory"); $tc = (& sqlite3 $db "SELECT count(*) FROM topic")
        Write-Host "seeded: $inv inventory rows, $tc topics (generic starter)." -ForegroundColor Green
    }

    'due' {
        Query "SELECT id, subject, lens, priority AS pri, COALESCE(last_run_at,'never') AS last_run,
                 CAST(julianday('now')-julianday(COALESCE(last_run_at,'2000-01-01')) AS INT) AS age_days
               FROM topic WHERE enabled=1
                 AND (last_run_at IS NULL OR julianday('now')-julianday(last_run_at) >=
                      COALESCE(cadence_days, CASE priority WHEN 1 THEN 7 WHEN 2 THEN 14 WHEN 3 THEN 30 WHEN 4 THEN 60 ELSE 90 END))
               ORDER BY (last_run_at IS NOT NULL), priority, age_days DESC LIMIT $N;"
    }

    'run' {
        $sel = "SELECT id||'|'||subject||'|'||lens FROM topic WHERE enabled=1
                  AND (last_run_at IS NULL OR julianday('now')-julianday(last_run_at) >=
                       COALESCE(cadence_days, CASE priority WHEN 1 THEN 7 WHEN 2 THEN 14 WHEN 3 THEN 30 WHEN 4 THEN 60 ELSE 90 END))
                ORDER BY (last_run_at IS NOT NULL), priority,
                  julianday('now')-julianday(COALESCE(last_run_at,'2000-01-01')) DESC LIMIT $N;"
        $due = @(& sqlite3 $db $sel)
        if (-not $due) { Write-Host 'Nothing due.' -ForegroundColor Yellow; break }
        foreach ($line in $due) {
            $tid, $subj, $lens = $line -split '\|'
            $surface = if ($subj -match '/') { "module:$subj" } else { $subj }
            Write-Host ("due -> {0} / {1}   (surface: {2})" -f $subj, $lens, $surface) -ForegroundColor Cyan
            if ($DryRun) { continue }
            & "$Hub\new-recon.ps1" -Surface $surface -Lens $lens
            Exec "UPDATE topic SET last_run_at=datetime('now'), last_status='running' WHERE id=$tid;"
            Exec "INSERT INTO run(topic_id,worktree,status) VALUES($tid,'recon','running');"
            Exec "INSERT INTO activity(worktree,wtype,event,detail) VALUES('scheduler','recon','launched','$(q "$subj/$lens")');"
        }
        Write-Host ("$($due.Count) topic(s) due." + $(if ($DryRun) { ' (DRY RUN - nothing launched)' } else { ' Recon launched.' })) -ForegroundColor Green
    }

    'report' {
        Write-Host "=== Coverage ===" -ForegroundColor Cyan
        Query "SELECT count(*) AS topics, sum(last_run_at IS NULL) AS never_run,
                 sum(last_run_at >= datetime('now','-30 day')) AS reviewed_30d FROM topic;"
        Write-Host "`n=== Due now (top 5) ===" -ForegroundColor Cyan
        & $PSCommandPath due -N 5
        Write-Host "`n=== Findings by status ===" -ForegroundColor Cyan
        Query "SELECT status, count(*) AS n FROM finding GROUP BY status;"
        Write-Host "`n=== Oldest unreviewed (top 5) ===" -ForegroundColor Cyan
        Query "SELECT subject, lens, priority FROM topic WHERE last_run_at IS NULL ORDER BY priority LIMIT 5;"
    }

    # ---- impact: the hub's VALUE synthesized from the ledger (what it shipped / caught / avoided) ----
    'impact' {
        $m = Get-ImpactMetrics $db
        $repo = if ($HubConfig) { $HubConfig.repo } else { '' }
        $gen = (Get-Date).ToString('yyyy-MM-dd HH:mm')
        $rows = @(
            'SHIPPED|'
            "  Issues closed|$($m.IssuesClosed)   ($($m.IssuesShipped) shipped through the hub pipeline)"
            "  PRs merged|$($m.PrsMerged)"
            "  Worktree sessions completed|$($m.WorktreesDone)   across $($m.BatchesRun) batch(es), $($m.BatchesDone) done"
            'QUALITY CAUGHT|'
            "  Findings recorded -> fixed|$($m.FindingsTotal) -> $($m.FindingsFixed)   ($($m.FindingsVerified) verified)"
            "  Noise caught before filing|$($m.FindingsMoot)   (verified already-fixed / out-of-scope; never became issues)"
            "  Defects surfaced|$($m.FindingsBugs) finding-bug(s) + $($m.RecsTotal) solver follow-up(s), $($m.RecsFiled) filed"
            "  Hub self-improvements|$($m.HubSelfFixes) resolved, $($m.HubOpen) open   (its own prompts / scripts / config)"
            'WORK AVOIDED|'
            "  Necessity gates run|$($m.NecessityGates)   (each build decision reviewed before any code)"
            "  Halted as unnecessary|$($m.NecessityHalts)"
            "  Expert overrides|$($m.ConsultsOverridden) of $($m.ConsultsTotal) consult(s)   (the signal for tuning advisors)"
            'PARALLELISM|'
            "  Peak wave width|$($m.PeakWave)-wide   ($($m.ParallelSessions) session(s) fired in batches, not one-at-a-time)"
            'PROJECTS (multi-phase initiatives)|'
            "  Projects shipped|$($m.ProjectsDone) of $($m.ProjectsTotal)   (each: a planner-gated plan -> phased task waves)"
            "  Phases landed|$($m.PhasesMerged) of $($m.PhasesTotal)"
            "  Tasks merged|$($m.TasksMerged) of $($m.TasksTotal)"
            'COVERAGE|'
            "  Surfaces reviewed|$($m.TopicsReviewed) of $($m.TopicsTotal)  ($($m.CoveragePct)%)"
        )
        & (Join-Path $PSScriptRoot 'format-report.ps1') -Title "Hub impact - $repo - $gen" -Header1 'What the hub did' -Header2 'Result' -Rows $rows
    }

    # ---- velocity: cycle-time + throughput + backlog, from the issue timestamps ----
    'velocity' {
        $v = Get-VelocityMetrics $db
        $repo = if ($HubConfig) { $HubConfig.repo } else { '' }
        $fmt = { param($x) if ($null -eq $x) { '-' } elseif ([double]$x -lt 90) { '{0:N0}m' -f [double]$x } else { '{0:N1}h' -f ([double]$x / 60) } }
        $days = if ($v.HistoryDays) { '{0:N1}' -f [double]$v.HistoryDays } else { '0' }
        $rows = @(
            'CYCLE TIME (avg per issue)|'
            "  Filed -> reviewed|$(& $fmt $v.ReviewMin)   (automated review fan-out)"
            "  Reviewed -> approved|$(& $fmt $v.ApproveMin)   (your approval gate)"
            "  Approved -> merged|$(& $fmt $v.BuildMin)   (autonomous build + PR + merge)"
            "  Full cycle filed -> merged|$(& $fmt $v.CycleMin)   over $($v.Closed) closed issue(s)"
            'THROUGHPUT|'
            "  Issues closed|$($v.Closed)   in $days day(s) of hub history"
            "  Reviewed / approved|$($v.Reviewed) / $($v.Approved)"
            'BACKLOG (open now)|'
            "  Issues|$($v.BacklogIssues)   ($($v.BacklogApproved) approved, $($v.BacklogUnreviewed) unreviewed)"
            "  Findings|$($v.BacklogFindings) proposed   ($($v.BacklogFindingsUnverified) not yet verified)"
            "  Recommendations / hub findings|$($v.BacklogRecs) / $($v.BacklogHubFindings)"
        )
        & (Join-Path $PSScriptRoot 'format-report.ps1') -Title "Hub velocity & flow - $repo" -Header1 'Flow metric' -Header2 'Value' -Rows $rows
    }

    'status' {
        Write-Host "=== Recent worktree activity ===" -ForegroundColor Cyan
        Query "SELECT at, worktree, wtype, event, substr(detail,1,50) AS detail FROM activity ORDER BY at DESC LIMIT $N;"
    }

    'activity' { Exec "INSERT INTO activity(worktree,wtype,event,detail) VALUES('$(q $Worktree)','$(q $WType)','$(q $Event)','$(q $Detail)');"; Write-Host "logged." }

    'finding' { Exec "INSERT INTO finding(worktree,topic,title,severity,category,evidence,suggestion) VALUES('$(q $Worktree)','$(q $Topic)','$(q $Title)','$(q $Severity)','$(q $Category)','$(q $Detail)','$(q $Suggestion)');"; Write-Host "finding recorded." }

    'complete' {
        Exec "UPDATE topic SET last_run_at=datetime('now'), last_status='$(q $Status)', last_issues=(SELECT count(*) FROM finding WHERE topic='$(q $Topic)') WHERE (subject||'/'||lens)='$(q $Topic)';"
        Exec "INSERT INTO activity(worktree,wtype,event,detail) VALUES('$(q $Worktree)','recon','completed','$(q $Topic)');"
        Write-Host "topic '$Topic' marked complete." -ForegroundColor Green
    }

    'findings' {
        $fwhere = if ($Unverified) { "status='proposed' AND verdict IS NULL" } else { "status='$(q $Status)'" }
        Query "SELECT id, severity AS sev, COALESCE(verdict,'-') AS verdict, status, COALESCE(github_issue,'') AS gh, substr(title,1,50) AS title FROM finding WHERE $fwhere ORDER BY CASE severity WHEN 'Critical' THEN 0 WHEN 'High' THEN 1 WHEN 'Medium' THEN 2 ELSE 3 END LIMIT $N;"
    }

    'promote' {
        if (-not $Id) { throw "promote requires -Id <finding id>" }
        # -json avoids separator collisions when evidence/suggestion contain '|'.
        $json = & sqlite3 -json $db "SELECT title, severity, category, evidence, suggestion, scope, verdict, confidence, verified_at FROM finding WHERE id=$Id AND status='proposed';"
        if (-not $json) { throw "no proposed finding with id $Id" }
        $f = $json | ConvertFrom-Json
        if ($f -is [array]) { $f = $f[0] }
        # gh issue create fails on unknown labels, so ensure each exists first (no-op if present).
        $labels = @('needs-triage', 'recon')
        if (-not [string]::IsNullOrWhiteSpace($f.category)) { $labels += ($f.category).Trim() }
        foreach ($l in $labels) { gh label create $l --repo $Repo --color BFD4F2 2>$null | Out-Null }
        $scopeLine = if ($f.scope) { "`n`n**Scope:** $($f.scope)" } else { '' }
        $verLine = if ($f.verdict) { "`n`n_Verified $($f.verified_at): $($f.verdict)$(if ($f.confidence) { " ($($f.confidence) confidence)" })._" } else { '' }
        $body = "**Severity:** $($f.severity)$scopeLine`n`n$($f.evidence)`n`n**Suggested fix:** $($f.suggestion)$verLine`n`n_(from recon finding #$Id)_"
        $url = gh issue create --repo $Repo --title $f.title --body $body --label ($labels -join ',') 2>&1
        $num = ([regex]::Match($url, '/issues/(\d+)')).Groups[1].Value
        if (-not $num) { throw "issue create failed for finding #$Id`: $url" }
        Exec "UPDATE finding SET status='filed', github_issue=$([int]($num)) WHERE id=$Id;"
        Write-Host "filed finding #$Id -> $url" -ForegroundColor Green
    }

    'verify' {
        if (-not $Id) { throw "verify requires -Id <finding id>" }
        if (-not $Verdict) { throw "verify requires -Verdict <still-valid|already-fixed|partially-fixed|out-of-scope|needs-info>" }
        $vw = if ($Worktree) { $Worktree } else { 'orchestrator' }
        $sets = @("verdict='$(q $Verdict)'", "verified_at=datetime('now')")
        if ($Confidence) { $sets += "confidence='$(q $Confidence)'" }
        if ($Scope) { $sets += "scope='$(q $Scope)'" }
        if ($FixedBy) { $sets += "fixed_by='$(q $FixedBy)'" }
        if ($Note) { $sets += "verify_notes='$(q $Note)'" }
        if ($PSBoundParameters.ContainsKey('Severity')) { $sets += "orig_severity=COALESCE(orig_severity,severity)"; $sets += "severity='$(q $Severity)'" }
        $dismissV = @('already-fixed', 'out-of-scope')
        if ($Dismiss -or $dismissV -contains $Verdict) { $sets += "status='dismissed'" }
        Exec "UPDATE finding SET $($sets -join ', ') WHERE id=$Id;"
        foreach ($r in @($Related -split '[\s,]+' | Where-Object { $_ -match '^\d+$' })) { Exec "INSERT INTO finding_link(finding_id,related_id,kind) VALUES($Id,$r,'related');" }
        foreach ($d in @($DependsOn -split '[\s,]+' | Where-Object { $_ -match '^\d+$' })) { Exec "INSERT INTO finding_link(finding_id,related_id,kind) VALUES($Id,$d,'depends-on');" }
        Exec "INSERT INTO activity(worktree,wtype,event,detail) VALUES('$(q $vw)','recon','verify','#$Id -> $(q $Verdict)');"
        $dis = if ($Dismiss -or $dismissV -contains $Verdict) { ' (dismissed)' } else { '' }
        Write-Host "verified finding #$Id -> $Verdict$dis." -ForegroundColor Green
    }

    # verify a RECOMMENDATION (solver out-of-scope follow-up) — same verdict vocabulary + auto-dismiss as
    # 'verify', but against the recommendation table (which carries the same verify columns). Lets the
    # orchestrator's verify-before-stale sweep stamp a rec without raw SQL. No link edges: there is no
    # recommendation_link table (finding_link is findings-only).
    'verify-rec' {
        if (-not $Id) { throw "verify-rec requires -Id <recommendation id>" }
        if (-not $Verdict) { throw "verify-rec requires -Verdict <still-valid|already-fixed|partially-fixed|out-of-scope|needs-info>" }
        $vw = if ($Worktree) { $Worktree } else { 'orchestrator' }
        $sets = @("verdict='$(q $Verdict)'", "verified_at=datetime('now')")
        if ($Confidence) { $sets += "confidence='$(q $Confidence)'" }
        if ($Scope) { $sets += "scope='$(q $Scope)'" }
        if ($FixedBy) { $sets += "fixed_by='$(q $FixedBy)'" }
        if ($Note) { $sets += "verify_notes='$(q $Note)'" }
        if ($PSBoundParameters.ContainsKey('Severity')) { $sets += "orig_severity=COALESCE(orig_severity,severity)"; $sets += "severity='$(q $Severity)'" }
        $dismissV = @('already-fixed', 'out-of-scope')
        if ($Dismiss -or $dismissV -contains $Verdict) { $sets += "status='dismissed'" }
        Exec "UPDATE recommendation SET $($sets -join ', ') WHERE id=$Id;"
        Exec "INSERT INTO activity(worktree,wtype,event,detail) VALUES('$(q $vw)','recon','verify-rec','#$Id -> $(q $Verdict)');"
        $dis = if ($Dismiss -or $dismissV -contains $Verdict) { ' (dismissed)' } else { '' }
        Write-Host "verified recommendation #$Id -> $Verdict$dis." -ForegroundColor Green
    }

    'resolve' {
        if (-not $Id) { throw "resolve requires -Id <finding id>" }
        $sets = @("completed_at=datetime('now')", "status='completed'")
        if ($Issue -gt 0) { $sets += "github_issue=$Issue" }
        Exec "UPDATE finding SET $($sets -join ', ') WHERE id=$Id;"
        Exec "INSERT INTO activity(worktree,wtype,event,detail) VALUES('orchestrator','recon','resolve','#$Id completed');"
        Write-Host "finding #$Id marked completed." -ForegroundColor Green
    }

    # ---- worktree status tracking (solver/recon/child worktrees report here; orchestrator monitors) ----

    'register' {
        if (-not $Worktree) { throw "register requires -Worktree" }
        $wt = q $Worktree; $wt2 = q $WType
        # Grouped wave: -Issues 12,15,19 records the lowest member as worktree.issue (display/back-compat)
        # plus one worktree_issue row per member (the full membership). Single -Issue is unchanged (no join rows).
        $members = @(ConvertTo-IssueNumbers $Issues | Where-Object { $_ -gt 0 })
        $primary = if ($members.Count) { [int]$members[0] } else { $Issue }
        $bCol = if ($Batch -gt 0) { ',batch' } else { '' }
        $bVal = if ($Batch -gt 0) { ",$Batch" } else { '' }
        $bSet = if ($Batch -gt 0) { ', batch=excluded.batch' } else { '' }
        $pCol = if ($Project -gt 0) { ',project' } else { '' }
        $pVal = if ($Project -gt 0) { ",$Project" } else { '' }
        $pSet = if ($Project -gt 0) { ', project=excluded.project' } else { '' }
        Exec "INSERT INTO worktree(name,wtype,issue,branch,status,note,updated_at$bCol$pCol) VALUES('$wt','$wt2',$(NullableInt $primary),'$(q $Branch)','registered','$(q $Note)',datetime('now')$bVal$pVal) ON CONFLICT(name) DO UPDATE SET wtype=excluded.wtype, issue=excluded.issue, branch=excluded.branch, updated_at=datetime('now')$bSet$pSet;"
        foreach ($m in $members) { Exec "INSERT OR IGNORE INTO worktree_issue(worktree,issue_number) VALUES('$wt',$m);" }
        Exec "INSERT INTO activity(worktree,wtype,event,detail) VALUES('$wt','$wt2','registered','$(q $Branch)');"
        $label = if ($members.Count -gt 1) { "issues $($members -join ',')" } else { "issue $primary" }
        Write-Host "registered worktree '$Worktree' ($label)." -ForegroundColor Green
    }

    'progress' {
        if (-not $Worktree -or -not $Status) { throw "progress requires -Worktree and -Status (e.g. working|spec-gate|pr-open|merged|retired|blocked|failed)" }
        $wt = q $Worktree
        $cols = @('name', 'status', 'updated_at'); $vals = @("'$wt'", "'$(q $Status)'", "datetime('now')"); $cset = @('status=excluded.status', "updated_at=datetime('now')")
        if ($Pr -gt 0) { $cols += 'pr'; $vals += "$Pr"; $cset += 'pr=excluded.pr' }
        if ($Note) { $cols += 'note'; $vals += "'$(q $Note)'"; $cset += 'note=excluded.note' }
        Exec "INSERT INTO worktree($($cols -join ',')) VALUES($($vals -join ',')) ON CONFLICT(name) DO UPDATE SET $($cset -join ', ');"
        Exec "INSERT INTO activity(worktree,wtype,event,detail) VALUES('$wt',COALESCE((SELECT wtype FROM worktree WHERE name='$wt'),'solver'),'$(q $Status)','$(q $Note)');"
        Write-Host "worktree '$Worktree' -> $Status$(if ($Pr -gt 0) { " (PR #$Pr)" })." -ForegroundColor Green
    }

    'recommend' {
        if (-not $Worktree -or -not $Title) { throw "recommend requires -Worktree and -Title (the proposed issue title); use -Issue <source>, -Area, -Severity, -Detail" }
        $wt = q $Worktree
        Exec "INSERT INTO recommendation(worktree,source_issue,title,area,severity,detail) VALUES('$wt',$(NullableInt $Issue),'$(q $Title)','$(q $Area)','$(q $Severity)','$(q $Detail)');"
        Exec "INSERT INTO activity(worktree,wtype,event,detail) VALUES('$wt','solver','recommend','$(q $Title)');"
        Write-Host "recommendation recorded: $Title" -ForegroundColor Green
    }

    'monitor' {
        Write-Host "=== Worktrees (live status) ===" -ForegroundColor Cyan
        Query @"
SELECT name, wtype AS type,
  CASE WHEN (SELECT count(*) FROM worktree_issue wi WHERE wi.worktree=worktree.name) > 1
       THEN COALESCE(CAST(issue AS TEXT),'') || ' (+' || ((SELECT count(*) FROM worktree_issue wi WHERE wi.worktree=worktree.name)-1) || ')'
       ELSE COALESCE(CAST(issue AS TEXT),'') END AS issue,
  COALESCE(pr,'') AS pr, status, COALESCE(batch,'') AS batch,
  CAST((julianday('now')-julianday(updated_at))*1440 AS INT) AS upd_min,
  (SELECT count(DISTINCT t.path) FROM issue_target t WHERE t.ownership='owns' AND t.issue_number IN (
     SELECT worktree.issue UNION SELECT wi.issue_number FROM worktree_issue wi WHERE wi.worktree=worktree.name)) AS owns,
  (SELECT count(*) FROM recommendation r WHERE r.worktree=worktree.name AND r.status='proposed') AS recs,
  COALESCE((SELECT slug FROM project WHERE id=worktree.project),'') AS project
FROM worktree
ORDER BY CASE status WHEN 'blocked' THEN 0 WHEN 'failed' THEN 1 WHEN 'spec-gate' THEN 2 WHEN 'working' THEN 3
  WHEN 'pr-open' THEN 4 WHEN 'merged' THEN 5 ELSE 6 END, updated_at DESC;
"@
        Write-Host "`n=== Open projects (multi-phase initiatives) ===" -ForegroundColor Cyan
        Query @"
SELECT p.slug, p.status,
  COALESCE((SELECT ph.position||' · '||ph.name FROM phase ph WHERE ph.project_id=p.id AND ph.status IN ('gated','active') ORDER BY ph.position LIMIT 1),'-') AS cur_phase,
  (SELECT count(*) FROM phase ph WHERE ph.project_id=p.id AND ph.status IN ('merged','done'))||'/'||(SELECT count(*) FROM phase ph WHERE ph.project_id=p.id) AS phases,
  (SELECT count(*) FROM task t WHERE t.project_id=p.id AND t.status='in-progress') AS active,
  (SELECT count(*) FROM task t WHERE t.project_id=p.id AND t.status='pr-open') AS pr_open,
  (SELECT count(*) FROM task t WHERE t.project_id=p.id AND t.status='merged') AS merged
FROM project p WHERE p.status IN ('planning','plan-gate','approved','in-progress') ORDER BY p.id DESC LIMIT $N;
"@
        Write-Host "`n=== Batches (open: in-process) ===" -ForegroundColor Cyan
        Query @"
SELECT b.id, COALESCE(b.label,'') AS label, b.status,
  (SELECT count(*) FROM worktree w WHERE w.batch=b.id) AS sets,
  (SELECT count(*) FROM worktree w WHERE w.batch=b.id AND w.status IN ('merged','retired')) AS done
FROM batch b WHERE b.status='in-process' ORDER BY b.id DESC LIMIT $N;
"@
        Write-Host "`n=== Proposed recommendations (out-of-scope follow-ups) ===" -ForegroundColor Cyan
        Query "SELECT id, COALESCE(source_issue,'') AS src, severity AS sev, substr(title,1,55) AS title, worktree FROM recommendation WHERE status='proposed' ORDER BY id LIMIT $N;"
        Write-Host "`n=== Open hub findings (prompt / env / config problems) ===" -ForegroundColor Cyan
        Query "SELECT id, source, category AS cat, severity AS sev, substr(title,1,55) AS title FROM hubfinding WHERE status='open' ORDER BY CASE severity WHEN 'High' THEN 0 WHEN 'Medium' THEN 1 ELSE 2 END, id LIMIT $N;"
        Write-Host "`n=== Recent consults (expert decisions; overrides flagged) ===" -ForegroundColor Cyan
        Query "SELECT id, worktree, expert, COALESCE(area,'') AS area, COALESCE(followed,'') AS followed, substr(question,1,45) AS question FROM consult ORDER BY id DESC LIMIT $N;"
    }

    # ---- batch tracking: a persisted collection of worktree sessions (a fired wave) ----
    'batch' {
        switch ($Sub) {
            'set' {
                if (-not $Id) { throw "batch set requires -Id <batch number>" }
                $cols = @('id'); $vals = @("$Id"); $cset = @("updated_at=datetime('now')")
                if ($Title) { $cols += 'label'; $vals += "'$(q $Title)'"; $cset += 'label=excluded.label' }
                if ($PSBoundParameters.ContainsKey('Status')) { $cols += 'status'; $vals += "'$(q $Status)'"; $cset += 'status=excluded.status' }
                if ($Note) { $cols += 'notes'; $vals += "'$(q $Note)'"; $cset += 'notes=excluded.notes' }
                $cols += 'updated_at'; $vals += "datetime('now')"
                Exec "INSERT INTO batch($($cols -join ',')) VALUES($($vals -join ',')) ON CONFLICT(id) DO UPDATE SET $($cset -join ', ');"
                $st = (& sqlite3 $db "SELECT status FROM batch WHERE id=$Id;")
                Exec "INSERT INTO activity(worktree,wtype,event,detail) VALUES('orchestrator','batch','$(q $st)','batch $Id');"
                Write-Host "batch $Id recorded ($st)." -ForegroundColor Green
            }
            'show' {
                if (-not $Id) { throw "batch show requires -Id <batch number>" }
                Query "SELECT id, COALESCE(label,'') AS label, status, datetime(updated_at) AS updated FROM batch WHERE id=$Id;"
                Write-Host "`n-- notes --" -ForegroundColor DarkGray
                Query "SELECT COALESCE(notes,'(none)') AS notes FROM batch WHERE id=$Id;"
                Write-Host "`n-- worktrees (sets) in batch $Id --" -ForegroundColor DarkGray
                Query @"
SELECT name,
  CASE WHEN (SELECT count(*) FROM worktree_issue wi WHERE wi.worktree=worktree.name) > 1
       THEN COALESCE(CAST(issue AS TEXT),'') || ' (+' || ((SELECT count(*) FROM worktree_issue wi WHERE wi.worktree=worktree.name)-1) || ')'
       ELSE COALESCE(CAST(issue AS TEXT),'') END AS issues,
  COALESCE(pr,'') AS pr, status
FROM worktree WHERE batch=$Id ORDER BY issue;
"@
            }
            'list' {
                Query @"
SELECT b.id, COALESCE(b.label,'') AS label, b.status,
  (SELECT count(*) FROM worktree w WHERE w.batch=b.id) AS sets,
  (SELECT count(*) FROM worktree w WHERE w.batch=b.id AND w.status IN ('merged','retired')) AS done,
  datetime(b.updated_at) AS updated
FROM batch b ORDER BY b.id DESC LIMIT $N;
"@
            }
            default { Write-Host "batch sub-commands: set -Id N [-Title label -Status in-process|merged|retired|aborted -Note '...'] | show -Id N | list" }
        }
    }

    # ---- project tier: a persisted multi-phase initiative (project -> phase -> task -> worktree) ----
    'project' {
        switch ($Sub) {
            'new' {
                if (-not $Slug -or -not $Name) { throw "project new requires -Slug and -Name" }
                if (Scalar "SELECT id FROM project WHERE slug='$(q $Slug)';") { throw "project '$Slug' already exists" }
                $rk = if ($RepoKind) { q $RepoKind } else { 'existing' }
                Exec "INSERT INTO project(slug,name,intent,repo_kind) VALUES('$(q $Slug)','$(q $Name)','$(q $Intent)','$rk');"
                $projId = (Scalar "SELECT id FROM project WHERE slug='$(q $Slug)';")
                Exec "INSERT INTO activity(worktree,wtype,event,detail) VALUES('orchestrator','project','new','$(q $Slug) (#$projId)');"
                Write-Host "project '$Slug' created (id $projId)." -ForegroundColor Green
            }
            'list' {
                Query @"
SELECT p.slug, substr(p.name,1,28) AS name, p.status,
  (SELECT count(*) FROM phase ph WHERE ph.project_id=p.id) AS phases,
  (SELECT count(*) FROM phase ph WHERE ph.project_id=p.id AND ph.status='done') AS ph_done,
  (SELECT count(*) FROM task t WHERE t.project_id=p.id) AS tasks,
  (SELECT count(*) FROM task t WHERE t.project_id=p.id AND t.status='merged') AS t_done
FROM project p ORDER BY p.id DESC LIMIT $N;
"@
            }
            'set' {
                if (-not $Slug) { throw "project set requires -Slug" }
                if (-not (Scalar "SELECT id FROM project WHERE slug='$(q $Slug)';")) { throw "no project with slug '$Slug'" }
                $sets = @("updated_at=datetime('now')")
                if ($PSBoundParameters.ContainsKey('Status')) { $sets += "status='$(q $Status)'" }
                if ($Synopsis) { $sets += "synopsis='$(q $Synopsis)'" }
                if ($Worktree) { $sets += "planner_worktree='$(q $Worktree)'" }
                if ($Note) { $sets += "notes='$(q $Note)'" }
                Exec "UPDATE project SET $($sets -join ', ') WHERE slug='$(q $Slug)';"
                $chg = if ($PSBoundParameters.ContainsKey('Status')) { " -> $(q $Status)" } else { '' }
                Exec "INSERT INTO activity(worktree,wtype,event,detail) VALUES('orchestrator','project','set','$(q $Slug)$chg');"
                Write-Host "project '$Slug' updated." -ForegroundColor Green
            }
            'show' {
                if (-not $Slug) { throw "project show requires -Slug" }
                Query "SELECT slug, name, status, repo_kind, COALESCE(synopsis,'') AS synopsis, COALESCE(planner_worktree,'') AS planner FROM project WHERE slug='$(q $Slug)';"
                Write-Host "`n-- phases --" -ForegroundColor DarkGray
                Query "SELECT position AS pos, name, status, COALESCE(goal,'') AS goal FROM phase WHERE project_id=(SELECT id FROM project WHERE slug='$(q $Slug)') ORDER BY position;"
                Write-Host "`n-- tasks --" -ForegroundColor DarkGray
                Query @"
SELECT ph.position AS ph, t.id, substr(t.name,1,30) AS name, t.track, t.status, COALESCE(t.worktree,'') AS worktree, COALESCE(t.pr,'') AS pr
FROM task t JOIN phase ph ON ph.id=t.phase_id
WHERE t.project_id=(SELECT id FROM project WHERE slug='$(q $Slug)') ORDER BY ph.position, t.id;
"@
                Write-Host "`n-- spec (first 400 chars) --" -ForegroundColor DarkGray
                Query "SELECT COALESCE(substr(spec,1,400),'(none)') AS spec FROM project WHERE slug='$(q $Slug)';"
            }
            'plan' {
                if (-not $Slug) { throw "project plan requires -Slug" }
                Write-Host "=== SPEC ===" -ForegroundColor Cyan
                Query "SELECT COALESCE(spec,'(no spec)') AS spec FROM project WHERE slug='$(q $Slug)';"
                Write-Host "`n=== PLAN ===" -ForegroundColor Cyan
                Query "SELECT COALESCE(plan,'(no plan)') AS plan FROM project WHERE slug='$(q $Slug)';"
            }
            'set-spec' {
                if (-not $Slug -or -not $File) { throw "project set-spec requires -Slug and -File <path>" }
                if (-not (Test-Path $File)) { throw "spec file not found: $File" }
                if (-not (Scalar "SELECT id FROM project WHERE slug='$(q $Slug)';")) { throw "no project with slug '$Slug'" }
                $content = Get-Content -Raw -Path $File
                Exec "UPDATE project SET spec='$(q $content)', updated_at=datetime('now') WHERE slug='$(q $Slug)';"
                Write-Host "project '$Slug' spec set ($("$content".Length) chars)." -ForegroundColor Green
            }
            'set-plan' {
                if (-not $Slug -or -not $File) { throw "project set-plan requires -Slug and -File <path>" }
                if (-not (Test-Path $File)) { throw "plan file not found: $File" }
                if (-not (Scalar "SELECT id FROM project WHERE slug='$(q $Slug)';")) { throw "no project with slug '$Slug'" }
                $content = Get-Content -Raw -Path $File
                Exec "UPDATE project SET plan='$(q $content)', updated_at=datetime('now') WHERE slug='$(q $Slug)';"
                Write-Host "project '$Slug' plan set ($("$content".Length) chars)." -ForegroundColor Green
            }
            'approve' {
                if (-not $Slug) { throw "project approve requires -Slug" }
                $cur = (Scalar "SELECT status FROM project WHERE slug='$(q $Slug)';")
                if (-not $cur) { throw "no project with slug '$Slug'" }
                if ($cur -ne 'plan-gate' -and -not $Force) { throw "project '$Slug' is '$cur', not 'plan-gate'; the planner must stage the plan and set -Status plan-gate first (or pass -Force)" }
                $projId = (Scalar "SELECT id FROM project WHERE slug='$(q $Slug)';")
                Exec "UPDATE project SET status='approved', updated_at=datetime('now') WHERE id=$projId;"
                Exec "UPDATE phase SET status='gated', updated_at=datetime('now') WHERE project_id=$projId AND position=(SELECT MIN(position) FROM phase WHERE project_id=$projId);"
                Exec "INSERT INTO activity(worktree,wtype,event,detail) VALUES('orchestrator','project','approve','$(q $Slug)');"
                Write-Host "project '$Slug' approved; phase 1 gated (clear to fire)." -ForegroundColor Green
            }
            default { Write-Host "project sub-commands: new -Slug s -Name n [-Intent i -RepoKind existing|new] | set -Slug s [...] | set-spec/set-plan -Slug s -File f | approve -Slug s | show -Slug s | list | plan -Slug s" }
        }
    }

    # ---- phases: ordered stages of a project (the fire unit) ----
    'phase' {
        switch ($Sub) {
            'add' {
                if (-not $Slug -or $Position -lt 1 -or -not $Name) { throw "phase add requires -Slug (project), -Position (>=1), -Name" }
                $projId = (Scalar "SELECT id FROM project WHERE slug='$(q $Slug)';")
                if (-not $projId) { throw "no project with slug '$Slug'" }
                Exec "INSERT INTO phase(project_id,position,name,goal) VALUES($projId,$Position,'$(q $Name)','$(q $Goal)');"
                Write-Host "phase $Position '$Name' added to '$Slug'." -ForegroundColor Green
            }
            'set' {
                if (-not $Id) { throw "phase set requires -Id <phase id>" }
                if (-not (Scalar "SELECT id FROM phase WHERE id=$Id;")) { throw "no phase with id $Id" }
                $sets = @("updated_at=datetime('now')")
                if ($PSBoundParameters.ContainsKey('Status')) { $sets += "status='$(q $Status)'" }
                if ($Name) { $sets += "name='$(q $Name)'" }
                if ($Goal) { $sets += "goal='$(q $Goal)'" }
                if ($Note) { $sets += "gate_note='$(q $Note)'" }
                Exec "UPDATE phase SET $($sets -join ', ') WHERE id=$Id;"
                Write-Host "phase #$Id updated." -ForegroundColor Green
            }
            'advance' {
                if (-not $Slug) { throw "phase advance requires -Slug (project)" }
                $projId = (Scalar "SELECT id FROM project WHERE slug='$(q $Slug)';")
                if (-not $projId) { throw "no project with slug '$Slug'" }
                $curLine = (Scalar "SELECT id||'|'||position||'|'||status FROM phase WHERE project_id=$projId AND status NOT IN ('done','skipped') ORDER BY position LIMIT 1;")
                if (-not $curLine) { throw "project '$Slug' has no advanceable phase (all done/skipped)" }
                $curId, $curPos, $curStatus = $curLine -split '\|'
                if ($curStatus -ne 'merged' -and -not $Force) { throw "phase $curPos is '$curStatus', not 'merged'; merge its tasks first, or pass -Force" }
                Exec "UPDATE phase SET status='done', updated_at=datetime('now') WHERE id=$curId;"
                $nextId = (Scalar "SELECT id FROM phase WHERE project_id=$projId AND position>$curPos AND status NOT IN ('done','skipped') ORDER BY position LIMIT 1;")
                if ($nextId) {
                    Exec "UPDATE phase SET status='gated', updated_at=datetime('now') WHERE id=$nextId;"
                    Exec "INSERT INTO activity(worktree,wtype,event,detail) VALUES('orchestrator','project','advance','$(q $Slug): phase $curPos done -> next gated');"
                    Write-Host "phase $curPos done; next phase gated." -ForegroundColor Green
                } else {
                    Exec "UPDATE project SET status='done', updated_at=datetime('now') WHERE id=$projId;"
                    Exec "INSERT INTO activity(worktree,wtype,event,detail) VALUES('orchestrator','project','done','$(q $Slug): all phases complete');"
                    Write-Host "phase $curPos done; project '$Slug' complete." -ForegroundColor Green
                }
            }
            default { Write-Host "phase sub-commands: add -Slug p -Position N -Name '..' [-Goal '..'] | set -Id N [-Status .. -Name .. -Goal .. -Note ..] | advance -Slug p" }
        }
    }

    # ---- tasks: a file-disjoint piece of a phase (one worktree each) ----
    'task' {
        switch ($Sub) {
            'add' {
                if (-not $Phase -or -not $Name) { throw "task add requires -Phase <phase id> and -Name" }
                $projId = (Scalar "SELECT project_id FROM phase WHERE id=$Phase;")
                if (-not $projId) { throw "no phase with id $Phase" }
                $briefText = if ($File) { if (-not (Test-Path $File)) { throw "brief file not found: $File" }; Get-Content -Raw -Path $File } else { $Brief }
                $tk = if ($Track) { q $Track } else { 'simple' }
                $taskId = ("INSERT INTO task(project_id,phase_id,name,brief,track) VALUES($projId,$Phase,'$(q $Name)','$(q $briefText)','$tk'); SELECT last_insert_rowid();" | & sqlite3 -cmd ".timeout 8000" $db)
                if ($LASTEXITCODE -ne 0) { throw "task insert failed (exit $LASTEXITCODE)" }
                Write-Host "task '$Name' added to phase $Phase (id $taskId)." -ForegroundColor Green
            }
            'set' {
                if (-not $Id) { throw "task set requires -Id <task id>" }
                if (-not (Scalar "SELECT id FROM task WHERE id=$Id;")) { throw "no task with id $Id" }
                $sets = @("updated_at=datetime('now')")
                if ($PSBoundParameters.ContainsKey('Status')) { $sets += "status='$(q $Status)'" }
                if ($Worktree) { $sets += "worktree='$(q $Worktree)'" }
                if ($Branch) { $sets += "branch='$(q $Branch)'" }
                if ($Pr -gt 0) { $sets += "pr=$Pr" }
                if ($Note) { $sets += "notes='$(q $Note)'" }
                Exec "UPDATE task SET $($sets -join ', ') WHERE id=$Id;"
                Write-Host "task #$Id updated." -ForegroundColor Green
            }
            'target' {
                if (-not $Task) { throw "task target requires -Task <task id>" }
                Exec "DELETE FROM task_target WHERE task_id=$Task;"
                foreach ($p in @($Targets -split '[;,]' | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
                    Exec "INSERT INTO task_target(task_id,path,ownership) VALUES($Task,'$(q $p)','owns');"
                }
                foreach ($p in @($Reads -split '[;,]' | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
                    Exec "INSERT INTO task_target(task_id,path,ownership) VALUES($Task,'$(q $p)','reads');"
                }
                $owns = (Scalar "SELECT count(*) FROM task_target WHERE task_id=$Task AND ownership='owns';")
                Write-Host "task #$Task targets set ($owns owned)." -ForegroundColor Green
            }
            default { Write-Host "task sub-commands: add -Phase <phaseId> -Name '..' [-Brief '..' | -File brief.md] [-Track simple|complex] | set -Id N [-Status .. -Worktree .. -Branch .. -Pr M -Note ..] | target -Task N -Targets 'a;b' [-Reads 'c']" }
        }
    }

    'recommendations' { Query "SELECT id, COALESCE(source_issue,'') AS src, severity AS sev, status, COALESCE(github_issue,'') AS gh, substr(title,1,55) AS title, worktree FROM recommendation WHERE status='$(q $Status)' ORDER BY id LIMIT $N;" }

    'file-rec' {
        if (-not $Id) { throw "file-rec requires -Id <recommendation id>" }
        $json = & sqlite3 -json $db "SELECT title, detail, area, severity, source_issue, worktree FROM recommendation WHERE id=$Id AND status='proposed';"
        if (-not $json) { throw "no proposed recommendation with id $Id" }
        $r = $json | ConvertFrom-Json; if ($r -is [array]) { $r = $r[0] }
        foreach ($l in @('needs-triage')) { gh label create $l --repo $Repo --color BFD4F2 2>$null | Out-Null }
        $src = if ($r.source_issue) { " (out-of-scope follow-up found while working #$($r.source_issue))" } else { '' }
        $body = "$($r.detail)`n`n**Area:** $($r.area)  ·  **Severity:** $($r.severity)`n`n_Recorded$src by worktree ``$($r.worktree)`` (recommendation #$Id)._"
        $url = gh issue create --repo $Repo --title $r.title --body $body --label 'needs-triage' 2>&1
        $num = ([regex]::Match($url, '/issues/(\d+)')).Groups[1].Value
        if (-not $num) { throw "issue create failed for recommendation #$Id`: $url" }
        Exec "UPDATE recommendation SET status='filed', github_issue=$([int]$num) WHERE id=$Id;"
        Write-Host "filed recommendation #$Id -> $url" -ForegroundColor Green
    }

    'dismiss-rec' { if (-not $Id) { throw "dismiss-rec requires -Id" }; Exec "UPDATE recommendation SET status='dismissed' WHERE id=$Id;"; Write-Host "recommendation #$Id dismissed." -ForegroundColor Yellow }

    # ---- hub findings: problems with the hub's OWN operating layer (prompts/config/scripts/memory/env) ----
    'hubfind' {
        if (-not $Worktree -or -not $Title) { throw "hubfind requires -Worktree (folder or 'orchestrator') and -Title; use -Category <env|tool|prompt|config|memory|other>, -Detail, -Severity" }
        $wt = q $Worktree
        $defWty = if ($Worktree -eq 'orchestrator') { 'orchestrator' } else { 'solver' }
        Exec "INSERT INTO hubfinding(source,wtype,category,title,detail,severity) VALUES('$wt',COALESCE((SELECT wtype FROM worktree WHERE name='$wt'),'$defWty'),'$(q $Category)','$(q $Title)','$(q $Detail)','$(q $Severity)');"
        Exec "INSERT INTO activity(worktree,wtype,event,detail) VALUES('$wt','hub','hubfind','$(q $Title)');"
        Write-Host "hub finding recorded: $Title" -ForegroundColor Green
    }

    'hub-findings' {
        $where = if ($All) { '1=1' } else { "status='open'" }
        Query "SELECT id, source, category AS cat, severity AS sev, status, COALESCE(target,'') AS target, substr(title,1,55) AS title FROM hubfinding WHERE $where ORDER BY CASE severity WHEN 'High' THEN 0 WHEN 'Medium' THEN 1 ELSE 2 END, id LIMIT $N;"
    }

    'hub-resolve' {
        if (-not $Id) { throw "hub-resolve requires -Id <hub finding id>" }
        if ($Dismiss) {
            Exec "UPDATE hubfinding SET status='dismissed', resolution='$(q $Note)', resolved_at=datetime('now') WHERE id=$Id;"
            Write-Host "hub finding #$Id dismissed." -ForegroundColor Yellow
        }
        else {
            if (-not $Target) { throw "hub-resolve requires -Target <prompt|config|script|memory> (or use -Dismiss)" }
            Exec "UPDATE hubfinding SET status='resolved', target='$(q $Target)', resolution='$(q $Note)', resolved_at=datetime('now') WHERE id=$Id;"
            Exec "INSERT INTO activity(worktree,wtype,event,detail) VALUES('orchestrator','hub','hub-resolve','#$Id -> $(q $Target)');"
            Write-Host "hub finding #$Id resolved (fixed in $Target)." -ForegroundColor Green
        }
    }

    # ---- expert consultation: a worktree records the advice it got from a hub-* expert + the decision it made ----
    'consult' {
        if (-not $Worktree -or -not $Expert -or -not $Question) { throw "consult requires -Worktree, -Expert (hub-<x>), and -Question; use -Area, -Advice, -Decision, -Followed <yes|partial|overridden>, -Rationale, -Issue" }
        $wt = q $Worktree
        Exec "INSERT INTO consult(worktree,wtype,expert,area,issue,question,advice,decision,followed,rationale) VALUES('$wt',COALESCE((SELECT wtype FROM worktree WHERE name='$wt'),'solver'),'$(q $Expert)','$(q $Area)',$(NullableInt $Issue),'$(q $Question)','$(q $Advice)','$(q $Decision)','$(q $Followed)','$(q $Rationale)');"
        Exec "INSERT INTO activity(worktree,wtype,event,detail) VALUES('$wt',COALESCE((SELECT wtype FROM worktree WHERE name='$wt'),'solver'),'consult','$(q $Expert): $(q $Question)');"
        Write-Host "consult recorded: $Expert ($(if ($Followed) { $Followed } else { 'noted' }))" -ForegroundColor Green
    }

    # ---- issue lane: GH issue -> ledger -> review (orchestrator subagent fan-out) -> approve -> overlap-aware deploy ----

    'issue' {
        $lim = if ($PSBoundParameters.ContainsKey('N')) { $N } else { 200 }
        switch ($Sub) {

            'sync' {
                $fetchLimit = 1000
                $raw = & gh issue list --repo $Repo --state open --limit $fetchLimit --json number,title,labels,author 2>$null
                if (-not $raw) { Write-Host "no data from gh issue list (auth / repo?)." -ForegroundColor Yellow; break }
                $json = @($raw | ConvertFrom-Json)
                # If the fetch hit the cap the open-issue list may be TRUNCATED; in that case the
                # "mark closed" sweep below must be skipped (fail safe) or it would wrongly flip the
                # still-open overflow (issues beyond the cap) to 'closed' and drop them from the pipeline.
                $truncated = ($json.Count -ge $fetchLimit)
                $open = @(); $new = 0; $upd = 0
                foreach ($i in $json) {
                    $num = [int]$i.number; $open += $num
                    $title = q $i.title
                    $labels = q (@($i.labels | ForEach-Object { $_.name }) -join ',')
                    $author = if ($i.author) { q $i.author.login } else { '' }
                    $isRecon = (@($i.labels | Where-Object { $_.name -eq 'recon' }).Count -gt 0)
                    $fid = (Scalar "SELECT id FROM finding WHERE github_issue=$num LIMIT 1;")
                    $rid = (Scalar "SELECT id FROM recommendation WHERE github_issue=$num LIMIT 1;")
                    $origin = if ($isRecon -or $fid) { 'recon' } elseif ($rid) { 'recommendation' } else { 'user' }
                    $sevHint = (Scalar "SELECT COALESCE((SELECT severity FROM finding WHERE github_issue=$num LIMIT 1),(SELECT severity FROM recommendation WHERE github_issue=$num LIMIT 1));")
                    $sevVal = if ($sevHint) { "'$(q $sevHint)'" } else { 'NULL' }
                    $fidVal = if ($fid) { "$fid" } else { 'NULL' }
                    $ridVal = if ($rid) { "$rid" } else { 'NULL' }
                    if (Scalar "SELECT 1 FROM issue WHERE number=$num;") { $upd++ } else { $new++ }
                    Exec @"
INSERT INTO issue(number,title,labels,author,origin,severity,finding_id,recommendation_id,synced_at,updated_at)
VALUES($num,'$title','$labels','$author','$origin',$sevVal,$fidVal,$ridVal,datetime('now'),datetime('now'))
ON CONFLICT(number) DO UPDATE SET
  title=excluded.title, labels=excluded.labels, author=excluded.author, origin=excluded.origin,
  finding_id=COALESCE(issue.finding_id,excluded.finding_id),
  recommendation_id=COALESCE(issue.recommendation_id,excluded.recommendation_id),
  severity=COALESCE(issue.severity,excluded.severity),
  review_status=CASE WHEN issue.review_status='closed' THEN 'synced' ELSE issue.review_status END,
  updated_at=datetime('now');
"@
                }
                $openList = ($open -join ',')
                if ($truncated) {
                    Write-Host "WARNING: open-issue list may be truncated at $fetchLimit; SKIPPING the 'mark closed' sweep to avoid corrupting the ledger." -ForegroundColor Yellow
                }
                elseif ($openList) {
                    Exec "UPDATE issue SET review_status='closed', updated_at=datetime('now') WHERE number NOT IN ($openList) AND review_status!='closed';"
                    # Prune scheduling metadata for closed issues: their owned/read paths + link edges are no
                    # longer schedulable, and leaving them makes the 'ov'/overlaps tallies (issue list/show,
                    # dashboards, cluster planner) count against merged work. The issue row (review fields,
                    # verdict, notes) is retained - only the overlap-graph rows are dropped.
                    Exec "DELETE FROM issue_target WHERE issue_number IN (SELECT number FROM issue WHERE review_status='closed');"
                    Exec "DELETE FROM issue_link WHERE issue_number IN (SELECT number FROM issue WHERE review_status='closed') OR related_number IN (SELECT number FROM issue WHERE review_status='closed');"
                }
                Exec "INSERT INTO activity(worktree,wtype,event,detail) VALUES('orchestrator','issue','sync','$($open.Count) open: $new new, $upd updated');"
                Write-Host "synced $($open.Count) open issues ($new new, $upd updated)." -ForegroundColor Green
            }

            'unreviewed' {
                Query "SELECT number AS num, origin, COALESCE(severity,'-') AS sev, COALESCE(labels,'') AS labels, substr(title,1,46) AS title
                       FROM issue WHERE review_status='synced' ORDER BY (origin='user') DESC, number LIMIT $lim;"
            }

            'record-review' {
                if (-not $Id) { throw "issue record-review requires -Id <issue number>" }
                Exec "DELETE FROM issue_target WHERE issue_number=$Id;"
                foreach ($p in @($Targets -split '[;,]' | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
                    Exec "INSERT INTO issue_target(issue_number,path,ownership) VALUES($Id,'$(q $p)','owns');"
                }
                foreach ($p in @($Reads -split '[;,]' | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
                    Exec "INSERT INTO issue_target(issue_number,path,ownership) VALUES($Id,'$(q $p)','reads');"
                }
                $sets = @("review_status='reviewed'", "reviewed_at=datetime('now')", "updated_at=datetime('now')")
                if ($Verdict) { $sets += "verdict='$(q $Verdict)'" }
                if ($Effort) { $sets += "effort='$(q $Effort)'" }
                if ($Track) { $sets += "track='$(q $Track)'" }
                if ($Confidence) { $sets += "confidence='$(q $Confidence)'" }
                if ($Note) { $sets += "review_notes='$(q $Note)'" }
                if ($PSBoundParameters.ContainsKey('Severity')) { $sets += "orig_severity=COALESCE(orig_severity,severity)"; $sets += "severity='$(q $Severity)'" }
                Exec "UPDATE issue SET $($sets -join ', ') WHERE number=$Id;"
                foreach ($r in @($Related -split '[\s,;]+' | Where-Object { $_ -match '^\d+$' })) { Exec "INSERT INTO issue_link(issue_number,related_number,kind) VALUES($Id,$r,'related');" }
                foreach ($d in @($DependsOn -split '[\s,;]+' | Where-Object { $_ -match '^\d+$' })) { Exec "INSERT INTO issue_link(issue_number,related_number,kind) VALUES($Id,$d,'depends-on');" }
                $vw = if ($Worktree) { q $Worktree } else { 'orchestrator' }
                Exec "INSERT INTO activity(worktree,wtype,event,detail) VALUES('$vw','issue','review','#$Id reviewed');"
                Write-Host "issue #$Id reviewed (targets recorded)." -ForegroundColor Green
            }

            'list' {
                $w = if ($PSBoundParameters.ContainsKey('Status')) { "review_status='$(q $Status)'" } else { "review_status!='closed'" }
                Query @"
SELECT number AS num, origin, COALESCE(severity,'-') AS sev, COALESCE(track,'-') AS track, review_status AS status,
  (SELECT count(*) FROM issue_target t WHERE t.issue_number=issue.number AND t.ownership='owns') AS owns,
  (SELECT count(DISTINCT t2.issue_number) FROM issue_target t1 JOIN issue_target t2 ON t1.path=t2.path
     WHERE t1.issue_number=issue.number AND t1.ownership='owns' AND t2.ownership='owns' AND t2.issue_number!=issue.number) AS ov,
  substr(title,1,42) AS title
FROM issue WHERE $w
ORDER BY (origin='user') DESC,
  CASE severity WHEN 'Critical' THEN 0 WHEN 'High' THEN 1 WHEN 'Medium' THEN 2 WHEN 'Low' THEN 3 ELSE 4 END, number
LIMIT $lim;
"@
            }

            'show' {
                if (-not $Id) { throw "issue show requires -Id <issue number>" }
                Query "SELECT number AS num, origin, review_status AS status, COALESCE(severity,'-') AS sev, COALESCE(orig_severity,'') AS orig, COALESCE(track,'-') AS track, COALESCE(effort,'-') AS effort, COALESCE(verdict,'-') AS verdict, COALESCE(confidence,'') AS conf FROM issue WHERE number=$Id;"
                Write-Host "`n-- title --" -ForegroundColor DarkGray; Query "SELECT title FROM issue WHERE number=$Id;"
                Write-Host "`n-- targets --" -ForegroundColor DarkGray; Query "SELECT ownership, path FROM issue_target WHERE issue_number=$Id ORDER BY ownership DESC, path;"
                Write-Host "`n-- links --" -ForegroundColor DarkGray; Query "SELECT kind, related_number AS issue FROM issue_link WHERE issue_number=$Id;"
                Write-Host "`n-- overlaps (share an owned path) --" -ForegroundColor DarkGray
                Query "SELECT DISTINCT t2.issue_number AS issue, t1.path FROM issue_target t1 JOIN issue_target t2 ON t1.path=t2.path WHERE t1.issue_number=$Id AND t1.ownership='owns' AND t2.ownership='owns' AND t2.issue_number!=$Id ORDER BY issue;"
                Write-Host "`n-- review notes --" -ForegroundColor DarkGray; Query "SELECT COALESCE(review_notes,'(none)') AS notes FROM issue WHERE number=$Id;"
            }

            'approve' {
                if (-not $Id) { throw "issue approve requires -Id <issue number>" }
                $cur = (& sqlite3 $db "SELECT review_status FROM issue WHERE number=$Id;")
                if (-not $cur) { throw "issue #$Id is not in the ledger - run 'issue sync' first." }
                if ($cur -eq 'synced') { Write-Host "WARNING: issue #$Id has not been reviewed yet (no targets recorded)." -ForegroundColor Yellow }
                Exec "UPDATE issue SET review_status='approved', approved_at=datetime('now'), updated_at=datetime('now') WHERE number=$Id;"
                Exec "INSERT INTO activity(worktree,wtype,event,detail) VALUES('orchestrator','issue','approve','#$Id');"
                Write-Host "issue #$Id approved (clear to provision a worktree)." -ForegroundColor Green
            }

            'dismiss' {
                if (-not $Id) { throw "issue dismiss requires -Id <issue number>" }
                Exec "UPDATE issue SET review_status='dismissed', updated_at=datetime('now') WHERE number=$Id;"
                Exec "INSERT INTO activity(worktree,wtype,event,detail) VALUES('orchestrator','issue','dismiss','#$Id');"
                Write-Host "issue #$Id dismissed." -ForegroundColor Yellow
            }

            'next' {
                $activeStatuses = "'registered','working','spec-gate','pr-open','blocked'"
                $activePaths = @(& sqlite3 $db "SELECT DISTINCT path FROM issue_target WHERE ownership='owns' AND issue_number IN ($(ActiveMemberIssuesSql $activeStatuses));")
                $claimed = [System.Collections.Generic.HashSet[string]]::new()
                foreach ($p in $activePaths) { if ($p) { [void]$claimed.Add($p) } }
                # candidates: approved issues NOT already in flight (no active worktree)
                $cands = @(& sqlite3 $db "SELECT number FROM issue WHERE review_status='approved' AND number NOT IN ($(ActiveMemberIssuesSql $activeStatuses)) ORDER BY (origin='user') DESC, CASE severity WHEN 'Critical' THEN 0 WHEN 'High' THEN 1 WHEN 'Medium' THEN 2 WHEN 'Low' THEN 3 ELSE 4 END, number;")
                $picked = @(); $deferred = @()
                foreach ($numStr in $cands) {
                    if (-not $numStr) { continue }
                    if ($picked.Count -ge $N) { break }
                    $num = [int]$numStr
                    $paths = @(& sqlite3 $db "SELECT path FROM issue_target WHERE issue_number=$num AND ownership='owns';" | Where-Object { $_ })
                    $hit = $null
                    foreach ($p in $paths) { if ($claimed.Contains($p)) { $hit = $p; break } }
                    if ($hit) { $deferred += [pscustomobject]@{ Issue = $num; Collision = $hit }; continue }
                    foreach ($p in $paths) { [void]$claimed.Add($p) }
                    $picked += $num
                }
                Write-Host "=== Next wave (approved, non-overlapping, <= $N) ===" -ForegroundColor Cyan
                if (-not $picked.Count) { Write-Host "  (no approved+non-overlapping issues - run 'issue list -Status reviewed' then 'issue approve -Id N')" -ForegroundColor Yellow }
                foreach ($num in $picked) {
                    $meta = (& sqlite3 $db "SELECT origin, COALESCE(severity,'-'), COALESCE(track,'simple'), substr(title,1,42) FROM issue WHERE number=$num;")
                    $o, $s, $tk, $ti = $meta -split '\|', 4
                    $owns = (& sqlite3 $db "SELECT count(*) FROM issue_target WHERE issue_number=$num AND ownership='owns';")
                    Write-Host ("  #{0,-5} [{1,-13}] {2,-8} {3,-7} owns:{4}  {5}" -f $num, $o, $s, $tk, $owns, $ti) -ForegroundColor Green
                }
                if ($deferred.Count) {
                    Write-Host "`n=== Deferred (file overlap with a pick or active worktree) ===" -ForegroundColor Cyan
                    foreach ($d in $deferred) { Write-Host ("  #{0} -> collides on {1}" -f $d.Issue, $d.Collision) -ForegroundColor DarkYellow }
                }
            }

            'clusters' {
                $maxI = if ($MaxIssues -ge 1) { $MaxIssues } else { 4 }
                $maxF = if ($MaxFiles  -ge 1) { $MaxFiles  } else { 8 }
                if ($PSBoundParameters.ContainsKey('MaxIssues') -and $MaxIssues -lt 1) { Write-Host "(-MaxIssues < 1 ignored; using 4)" -ForegroundColor DarkYellow }
                if ($PSBoundParameters.ContainsKey('MaxFiles')  -and $MaxFiles  -lt 1) { Write-Host "(-MaxFiles < 1 ignored; using 8)"  -ForegroundColor DarkYellow }

                $plan = Get-IssueClusterPlan -Db $db -MaxI $maxI -MaxF $maxF
                $meta = $plan.Meta; $own = $plan.OwnPaths
                $clusters = @($plan.Clusters); $singletons = @($plan.Singletons); $notGrouped = @($plan.NotGrouped)
                $overCap = @($plan.DeferOverCap); $inFlight = @($plan.DeferInFlight)
                $grouped = (@($clusters | ForEach-Object { @($_.Members).Count }) | Measure-Object -Sum).Sum; if (-not $grouped) { $grouped = 0 }
                $deferred = $overCap.Count + $inFlight.Count

                Write-Host "=== Proposed grouped waves (approved · simple-track · file-overlap) ===" -ForegroundColor Cyan
                if (-not $clusters.Count -and -not $singletons.Count -and -not $notGrouped.Count -and -not $deferred) {
                    Write-Host "  (nothing approved to group or schedule - approve simple-track issues first)" -ForegroundColor Yellow
                }
                $ci = 0
                foreach ($cl in $clusters) {
                    $ci++
                    $files = @($cl.Files)
                    $areaDirs = @($files | ForEach-Object { if ($_ -match '[\\/]') { ($_ -replace '[\\/][^\\/]*$', '') } else { '.' } })
                    $area = ($areaDirs | Group-Object | Sort-Object Count -Descending | Select-Object -First 1).Name
                    if (-not $area) { $area = '.' }
                    Write-Host ("`nCluster {0} - area: {1}  ({2} issues, {3} files)" -f $ci, $area, @($cl.Members).Count, $files.Count) -ForegroundColor Green
                    foreach ($m in $cl.Members) {
                        Write-Host ("  #{0,-5} [{1,-10}] {2,-7} owns:{3}  {4}" -f $m, $meta[$m].Origin, $meta[$m].Sev, @($own[$m]).Count, $meta[$m].Title) -ForegroundColor Green
                    }
                    Write-Host ("  files: {0}" -f ($files -join ', ')) -ForegroundColor DarkGray
                    $sibs = @($cl.Siblings)
                    if ($sibs.Count) {
                        Write-Host "  advisory siblings (proposed - verify before bundling):" -ForegroundColor DarkGray
                        foreach ($s in @($sibs | Select-Object -First 5)) {
                            Write-Host ("    {0,-7} #{1,-5} {2,-4} [{3}]  {4}" -f $s.Type, $s.Id, $s.Sev, $s.Why, $s.Title) -ForegroundColor DarkGray
                        }
                        if ($sibs.Count -gt 5) { Write-Host ("    +{0} more - see 'findings' / 'recommendations'" -f ($sibs.Count - 5)) -ForegroundColor DarkGray }
                    }
                    Write-Host ("  -> provision: new-worktree.ps1 -Issues {0}" -f (@($cl.Members) -join ',')) -ForegroundColor DarkCyan
                }
                if ($singletons.Count -or $notGrouped.Count) {
                    Write-Host "`nSingletons (approved, no overlap - use issue next / new-worktree -Issue N):" -ForegroundColor Cyan
                    foreach ($s in $singletons) {
                        Write-Host ("  #{0,-5} [{1,-10}] {2,-7} {3}" -f $s, $meta[$s].Origin, $meta[$s].Sev, $meta[$s].Title) -ForegroundColor Gray
                    }
                    foreach ($s in $notGrouped) {
                        Write-Host ("  #{0,-5} [{1,-10}] {2,-7} {3} {4}" -f $s.Issue, $meta[$s.Issue].Origin, $meta[$s.Issue].Sev, $s.Tag, $meta[$s.Issue].Title) -ForegroundColor Gray
                    }
                }
                if ($deferred) {
                    Write-Host "`nDeferred:" -ForegroundColor Cyan
                    foreach ($d in $overCap)  { Write-Host ("  #{0} - same area as Cluster {1}, exceeds cap; next wave after it merges" -f $d.Issue, $d.Cluster) -ForegroundColor DarkYellow }
                    foreach ($d in $inFlight) { Write-Host ("  #{0} - in-flight area (owned path '{1}' held by an active worktree)" -f $d.Issue, $d.Path) -ForegroundColor DarkYellow }
                }

                Exec "INSERT INTO activity(worktree,wtype,event,detail) VALUES('orchestrator','issue','clusters','$($clusters.Count) clusters, $grouped grouped issues, $deferred deferred');"
            }

            default { Write-Host "issue sub-commands: sync | unreviewed | record-review -Id N -Targets 'a;b' [-Reads 'c' -Severity .. -Effort .. -Track simple|complex -Verdict .. -Note .. -Related '1,2' -DependsOn '3'] | list [-Status s] | show -Id N | approve -Id N | dismiss -Id N | next [-N k] | clusters [-MaxIssues 4 -MaxFiles 8]" }
        }
    }

    default {
        Write-Host "review-coverage.ps1 commands:"
        Write-Host "  coverage : init | seed | due [-N k] | run [-N k] | report | status [-N k]"
        Write-Host "  recon    : activity | finding | complete | findings [-Status s | -Unverified] | verify -Id n -Verdict v [..] | resolve -Id n | promote -Id n"
        Write-Host "  worktree : register -Worktree w -WType solver -Issue N -Branch b   (grouped wave: -Issues N,M,..)"
        Write-Host "             progress -Worktree w -Status <working|spec-gate|pr-open|merged|retired|blocked|failed> [-Pr M] [-Note ..]"
        Write-Host "             recommend -Worktree w -Issue N -Title '..' [-Area a -Severity s -Detail d]"
        Write-Host "             monitor | recommendations [-Status proposed] | file-rec -Id n | dismiss-rec -Id n"
        Write-Host "  issue    : issue sync | issue unreviewed | issue list [-Status s] | issue show -Id N"
        Write-Host "             issue record-review -Id N -Targets 'a;b' [-Reads 'c' -Severity .. -Effort .. -Track simple|complex -Verdict .. -Note .. -Related '1,2' -DependsOn '3']"
        Write-Host "             issue approve -Id N | issue dismiss -Id N | issue next [-N k] | issue clusters [-MaxIssues 4 -MaxFiles 8]    (review fan-out is orchestrator-driven; gate enforced in new-worktree.ps1)"
        Write-Host "  project  : project new -Slug s -Name n [-Intent i -RepoKind existing|new] | set -Slug s [-Status .. -Synopsis .. -Worktree planner -Note ..]"
        Write-Host "             project set-spec -Slug s -File spec.md | set-plan -Slug s -File plan.md | approve -Slug s | show -Slug s | list | plan -Slug s"
        Write-Host "  phase    : phase add -Slug s -Position N -Name n [-Goal g] | set -Id N [-Status .. -Name .. -Goal .. -Note ..] | advance -Slug s"
        Write-Host "  task     : task add -Phase <phaseId> -Name n [-Brief '..' | -File brief.md -Track simple|complex] | set -Id N [-Status .. -Worktree .. -Branch .. -Pr M] | target -Task N -Targets 'a;b' [-Reads 'c']"
    }
}
