<#
.SYNOPSIS
    Shared ledger helpers for the worktree hub. Dot-sourced by review-coverage.ps1 and new-batch.ps1.
.DESCRIPTION
    Pure/read-only wave-composition logic (no script-scoped state):
      q                    - SQL single-quote escaper
      ActiveMemberIssuesSql- the membership-union SQL (worktree.issue UNION worktree_issue)
      Get-IssueClusterPlan - read-only overlap-aware wave engine (clusters/singletons/deferrals/siblings)
      ConvertTo-BatchSets  - map a wave plan -> ordered sets, applying -Only/-Exclude/-MaxSets (Task 3)
    sqlite3 must be on PATH. No writes; callers own all mutations.
#>

function q([string]$s) { if ($null -eq $s) { return '' } ($s -replace "'", "''") }
# Parse a -Issues arg into a clean int[]. Accepts BOTH the unquoted PowerShell array-literal form
# (-Issues 20,21,37,38, which the parser already splits into separate string elements) AND a single
# quoted comma string (-Issues "20,21,37,38"). Do NOT bind -Issues as [int[]] directly: PowerShell's
# string->int coercion treats ',' as a thousands separator, so a quoted list silently miscasts to ONE
# concatenated int ("20,21,37,38" -> 20213738) instead of erroring - a real incident that corrupted
# ledger rows. Binding as [string[]] and parsing explicitly here makes both call styles work and makes
# a genuinely malformed element (non-digits) a loud error instead of silent data corruption.
function ConvertTo-IssueNumbers([string[]]$Issues) {
    if (-not $Issues) { return @() }
    $parts = $Issues | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ }
    foreach ($p in $parts) { if ($p -notmatch '^\d+$') { throw "invalid -Issues element '$p' (expected a plain issue number, comma-separated)" } }
    @($parts | ForEach-Object { [int]$_ } | Sort-Object -Unique)
}
# SQL fragment: sanitize a SHORT free-text column for safe single-line, pipe-joined output. Replaces '|' -> '/'
# (so the field separator survives) AND CR/LF -> space (so an embedded newline can't split one logical row
# across physical lines and misalign the PowerShell -split). Large markdown columns (spec/plan/brief) are NOT
# read this way — they are fetched as separate raw scalar queries so their pipes/newlines round-trip intact.
function SqlText([string]$col) { "replace(replace(replace($col,'|','/'),char(10),' '),char(13),' ')" }
# Issue numbers owned by an ACTIVE worktree: the single worktree.issue UNION the worktree_issue
# join rows (grouped waves). The one in-flight/eligibility definition shared by clusters + next.
function ActiveMemberIssuesSql([string]$ActiveStatuses) {
    "SELECT issue FROM worktree WHERE issue IS NOT NULL AND status IN ($ActiveStatuses) " +
    "UNION SELECT wi.issue_number FROM worktree_issue wi JOIN worktree w ON w.name=wi.worktree WHERE w.status IN ($ActiveStatuses)"
}

# Read-only: compute a grouped-wave PROPOSAL from the ledger (no writes). Returns clusters (file-overlapping
# approved+simple issues, capped), singletons, not-grouped (complex/no-path), and deferrals, plus lookup maps.
function Get-IssueClusterPlan([string]$Db, [int]$MaxI, [int]$MaxF) {
    $activeStatuses = "'registered','working','spec-gate','pr-open','blocked'"
    $sevCase = "CASE severity WHEN 'Critical' THEN 0 WHEN 'High' THEN 1 WHEN 'Medium' THEN 2 WHEN 'Low' THEN 3 ELSE 4 END"

    # paths owned by an ACTIVE worktree (in-flight) - same semantics as 'issue next'
    $claimed = [System.Collections.Generic.HashSet[string]]::new()
    foreach ($p in @(& sqlite3 -cmd ".timeout 8000" $Db "SELECT DISTINCT path FROM issue_target WHERE ownership='owns' AND issue_number IN ($(ActiveMemberIssuesSql $activeStatuses));")) {
        if ($p) { [void]$claimed.Add($p) }
    }

    # approved issues not already owned by an active worktree, priority-ordered (user-origin, severity, number)
    $rows = @(& sqlite3 -cmd ".timeout 8000" -separator '|' $Db "SELECT number, COALESCE(track,''), origin, COALESCE(severity,'-'), substr(replace(title,'|','/'),1,42) FROM issue WHERE review_status='approved' AND number NOT IN ($(ActiveMemberIssuesSql $activeStatuses)) ORDER BY (origin='user') DESC, $sevCase, number;")

    $meta = @{}; $ownPaths = @{}; $rank = @{}
    $eligible = [System.Collections.Generic.List[int]]::new()
    $notGrouped = @(); $deferInFlight = @()
    $idx = 0
    foreach ($r in $rows) {
        if (-not $r) { continue }
        $f = $r -split '\|', 5
        $num = [int]$f[0]; $track = $f[1]
        $meta[$num] = [pscustomobject]@{ Origin = $f[2]; Sev = $f[3]; Title = $f[4] }
        $rank[$num] = $idx; $idx++
        if ($track -ne 'simple') { $notGrouped += [pscustomobject]@{ Issue = $num; Tag = '[complex]' }; continue }
        $paths = @(& sqlite3 -cmd ".timeout 8000" $Db "SELECT path FROM issue_target WHERE issue_number=$num AND ownership='owns';" | Where-Object { $_ })
        if (-not $paths.Count) { $notGrouped += [pscustomobject]@{ Issue = $num; Tag = '[no owned paths]' }; continue }
        $blocked = $null
        foreach ($p in $paths) { if ($claimed.Contains($p)) { $blocked = $p; break } }
        if ($blocked) { $deferInFlight += [pscustomobject]@{ Issue = $num; Path = $blocked }; continue }
        $ownPaths[$num] = $paths
        [void]$eligible.Add($num)
    }

    # overlap graph over eligible issues: shared owned path OR depends-on (both endpoints eligible)
    $adj = @{}
    foreach ($num in $eligible) { $adj[$num] = [System.Collections.Generic.HashSet[int]]::new() }
    $byPath = @{}
    foreach ($num in $eligible) {
        foreach ($p in $ownPaths[$num]) {
            if (-not $byPath.ContainsKey($p)) { $byPath[$p] = [System.Collections.Generic.List[int]]::new() }
            [void]$byPath[$p].Add($num)
        }
    }
    foreach ($p in $byPath.Keys) {
        $grp = $byPath[$p]
        foreach ($a in $grp) { foreach ($b in $grp) { if ($a -ne $b) { [void]$adj[$a].Add($b) } } }
    }
    $eligSet = [System.Collections.Generic.HashSet[int]]::new()
    foreach ($n in $eligible) { [void]$eligSet.Add($n) }
    foreach ($num in $eligible) {
        foreach ($dStr in @(& sqlite3 -cmd ".timeout 8000" $Db "SELECT related_number FROM issue_link WHERE issue_number=$num AND kind='depends-on';" | Where-Object { $_ })) {
            $d = [int]$dStr
            if ($eligSet.Contains($d)) { [void]$adj[$num].Add($d); [void]$adj[$d].Add($num) }
        }
    }

    # connected components (BFS)
    $seen = [System.Collections.Generic.HashSet[int]]::new()
    $components = [System.Collections.Generic.List[object]]::new()
    foreach ($num in $eligible) {
        if ($seen.Contains($num)) { continue }
        $comp = [System.Collections.Generic.List[int]]::new()
        $queue = [System.Collections.Generic.Queue[int]]::new()
        $queue.Enqueue($num); [void]$seen.Add($num)
        while ($queue.Count) {
            $cur = $queue.Dequeue(); [void]$comp.Add($cur)
            foreach ($nb in $adj[$cur]) { if (-not $seen.Contains($nb)) { [void]$seen.Add($nb); $queue.Enqueue($nb) } }
        }
        [void]$components.Add($comp)
    }

    # caps -> clusters / singletons / over-cap deferrals
    $ordered = @($components | Sort-Object { ($_ | ForEach-Object { $rank[$_] } | Measure-Object -Minimum).Minimum })
    $clusters = [System.Collections.Generic.List[object]]::new()
    $singletons = @(); $deferOverCap = @()
    foreach ($comp in $ordered) {
        $members = @($comp | Sort-Object { $rank[$_] })
        if ($members.Count -le 1) { $singletons += [int]$members[0]; continue }
        $union = [System.Collections.Generic.HashSet[string]]::new()
        foreach ($m in $members) { foreach ($p in $ownPaths[$m]) { [void]$union.Add($p) } }
        if ($members.Count -le $MaxI -and $union.Count -le $MaxF) {
            [void]$clusters.Add([pscustomobject]@{ Members = $members; Files = @($union); Siblings = @() }); continue
        }
        # over a cap: greedily admit highest-priority members within both caps; defer the rest
        $pick = [System.Collections.Generic.List[int]]::new()
        $pf = [System.Collections.Generic.HashSet[string]]::new()
        foreach ($m in $members) {
            if ($pick.Count -ge $MaxI) { break }
            $t = [System.Collections.Generic.HashSet[string]]::new($pf)
            foreach ($p in $ownPaths[$m]) { [void]$t.Add($p) }
            if ($t.Count -le $MaxF) { [void]$pick.Add($m); $pf = $t }
        }
        if (-not $pick.Count) { [void]$pick.Add($members[0]); foreach ($p in $ownPaths[$members[0]]) { [void]$pf.Add($p) } }
        [void]$clusters.Add([pscustomobject]@{ Members = @($pick); Files = @($pf); Siblings = @() })
        $ci = $clusters.Count
        foreach ($m in $members) { if (-not $pick.Contains($m)) { $deferOverCap += [pscustomobject]@{ Issue = $m; Cluster = $ci } } }
    }

    # advisory siblings: open (proposed) findings/recs matched to a cluster by scope-path (strong) or area (weak)
    $sib = @()
    foreach ($r in @(& sqlite3 -cmd ".timeout 8000" -separator '|' $Db "SELECT id, COALESCE(severity,'-'), replace(COALESCE(scope,''),'|','/'), replace(COALESCE(topic,''),'|','/'), substr(replace(title,'|','/'),1,40) FROM finding WHERE status='proposed';")) {
        if ($r) { $g = $r -split '\|', 5; $sib += [pscustomobject]@{ Type = 'finding'; Id = [int]$g[0]; Sev = $g[1]; Scope = $g[2]; Area = $g[3]; Title = $g[4] } }
    }
    foreach ($r in @(& sqlite3 -cmd ".timeout 8000" -separator '|' $Db "SELECT id, COALESCE(severity,'-'), replace(COALESCE(scope,''),'|','/'), replace(COALESCE(area,''),'|','/'), substr(replace(title,'|','/'),1,40) FROM recommendation WHERE status='proposed';")) {
        if ($r) { $g = $r -split '\|', 5; $sib += [pscustomobject]@{ Type = 'rec'; Id = [int]$g[0]; Sev = $g[1]; Scope = $g[2]; Area = $g[3]; Title = $g[4] } }
    }
    $sevRank = @{ 'Critical' = 0; 'High' = 1; 'Medium' = 2; 'Low' = 3 }
    foreach ($cl in $clusters) {
        # generic basenames are too common to be a STRONG path signal on their own -> demote to weak [path:base]
        $genericBase = @('index.ts','index.tsx','index.js','index.jsx','types.ts','utils.ts','helpers.ts','constants.ts','config.ts','mod.ts','main.ts','__init__.py')
        $strongNeedles = @(); $weakNeedles = @(); $dirs = @()
        foreach ($p in $cl.Files) {
            $strongNeedles += $p                                            # full path: always strong
            $base = ($p -split '[\\/]')[-1]
            if ($genericBase -contains $base.ToLowerInvariant()) { $weakNeedles += $base } else { $strongNeedles += $base }
            if ($p -match '[\\/]') { $dirs += ($p -replace '[\\/][^\\/]*$', '') }   # containing dir
        }
        $labelTokens = @()
        foreach ($m in $cl.Members) {
            $lab = (& sqlite3 -cmd ".timeout 8000" $Db "SELECT COALESCE(labels,'') FROM issue WHERE number=$m;")
            $labelTokens += @($lab -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
        }
        $areaNeedles = @(@($dirs + $labelTokens) | Where-Object { $_ } | Sort-Object -Unique)
        $matched = @()
        foreach ($s in $sib) {
            $why = $null
            foreach ($n in $strongNeedles) { if ($n) { $en = [System.Management.Automation.WildcardPattern]::Escape($n); if ($s.Scope -like "*$en*") { $why = 'path'; break } } }
            if (-not $why) { foreach ($n in $weakNeedles) { if ($n) { $en = [System.Management.Automation.WildcardPattern]::Escape($n); if ($s.Scope -like "*$en*") { $why = 'path:base'; break } } } }
            if (-not $why -and $s.Area) { foreach ($n in $areaNeedles) { if ($n) { $en = [System.Management.Automation.WildcardPattern]::Escape($n); if ($s.Area -like "*$en*") { $why = 'area'; break } } } }
            if ($why) { $matched += [pscustomobject]@{ Type = $s.Type; Id = $s.Id; Sev = $s.Sev; Title = $s.Title; Why = $why } }
        }
        $whyRank = @{ 'path' = 0; 'area' = 1; 'path:base' = 2 }
        $cl.Siblings = @($matched | Sort-Object `
            @{ e = { if ($sevRank.ContainsKey($_.Sev)) { $sevRank[$_.Sev] } else { 4 } } }, `
            @{ e = { $whyRank[$_.Why] } }, Id)
    }

    return [pscustomobject]@{
        Clusters = $clusters; Singletons = $singletons; NotGrouped = $notGrouped
        DeferOverCap = $deferOverCap; DeferInFlight = $deferInFlight
        Meta = $meta; OwnPaths = $ownPaths
    }
}

# Pure: turn a Get-IssueClusterPlan result into an ordered list of SETS (each = one worktree),
# applying the -Only/-Exclude/-MaxSets edit filters. Clusters first (engine priority), then singletons.
# A set reduced to one member by filtering becomes Kind='single'. Returns { Sets=[..]; Deferred=[..] }.
function ConvertTo-BatchSets {
    param([Parameter(Mandatory)]$Plan, [int[]]$Only, [int[]]$Exclude, [int]$MaxSets = 0)
    $only = @($Only | Where-Object { $_ -gt 0 })
    $excl = @($Exclude | Where-Object { $_ -gt 0 })
    $raw = [System.Collections.Generic.List[object]]::new()
    foreach ($cl in @($Plan.Clusters)) { $raw.Add([pscustomobject]@{ Members = @($cl.Members); Files = @($cl.Files); Siblings = @($cl.Siblings) }) }
    foreach ($n in @($Plan.Singletons)) { $raw.Add([pscustomobject]@{ Members = @([int]$n); Files = @(); Siblings = @() }) }
    $out = [System.Collections.Generic.List[object]]::new()
    foreach ($s in $raw) {
        $m = @($s.Members)
        if ($only.Count) { $m = @($m | Where-Object { $only -contains $_ }) }
        if ($excl.Count) { $m = @($m | Where-Object { $excl -notcontains $_ }) }
        if (-not $m.Count) { continue }
        $m = @($m | Sort-Object -Unique)
        $out.Add([pscustomobject]@{
            Kind = if ($m.Count -gt 1) { 'cluster' } else { 'single' }
            Members = $m; Lowest = [int]$m[0]; Files = @($s.Files); Siblings = @($s.Siblings)
        })
    }
    $fired = @($out); $deferred = @()
    if ($MaxSets -gt 0 -and $out.Count -gt $MaxSets) {
        $fired = @($out[0..($MaxSets - 1)]); $deferred = @($out[$MaxSets..($out.Count - 1)])
    }
    [pscustomobject]@{ Sets = $fired; Deferred = $deferred }
}

# Pure: given composed sets + a resolved name-map (Lowest -> @{Name;Branch}) + a batch id, return per-set
# SPLAT-READY hashtables the fire step passes directly to new-worktree.ps1 and review-coverage.ps1 register.
# Single -> -Issue (int); cluster -> -Issues (int[]). Register always carries -Batch.
function Get-BatchFirePlan {
    param([Parameter(Mandatory)]$Sets, [Parameter(Mandatory)][hashtable]$NameMap, [int]$BatchId)
    $out = [System.Collections.Generic.List[object]]::new()
    foreach ($s in @($Sets)) {
        $nm = $NameMap[$s.Lowest]; $isCluster = $s.Kind -eq 'cluster'
        $prov = @{ Name = $nm.Name; Install = $true }
        $reg = @{ Worktree = $nm.Name; WType = 'solver'; Branch = $nm.Branch; Batch = $BatchId }
        if ($isCluster) { $prov.Issues = @($s.Members); $reg.Issues = @($s.Members) }
        else { $prov.Issue = [int]$s.Lowest; $reg.Issue = [int]$s.Lowest }
        $out.Add([pscustomobject]@{ Kind = $s.Kind; Name = $nm.Name; Branch = $nm.Branch
                Members = @($s.Members); Lowest = [int]$s.Lowest; Provision = $prov; Register = $reg })
    }
    @($out)
}

# Read-only: the full nested project -> phases -> tasks -> targets shape (no launching, no GitHub). Returns
# $null if no such slug. The one project read engine — backs Get-PhaseFirePlan, and (later) the explorer +
# rollups. Short free-text fields are pipe-joined (| -> / , the existing convention); spec/plan are read raw.
function Get-ProjectPlan([string]$Db, [string]$Slug) {
    $s = q $Slug
    $row = (& sqlite3 -cmd ".timeout 8000" -separator '|' $Db "SELECT id, slug, $(SqlText 'name'), $(SqlText "COALESCE(intent,'')"), status, repo_kind, $(SqlText "COALESCE(synopsis,'')"), COALESCE(planner_worktree,'') FROM project WHERE slug='$s';")
    if (-not $row) { return $null }
    $f = $row -split '\|', 8
    $projId = [int]$f[0]
    $spec = (& sqlite3 -cmd ".timeout 8000" $Db "SELECT COALESCE(spec,'') FROM project WHERE id=$projId;") -join "`n"
    $plan = (& sqlite3 -cmd ".timeout 8000" $Db "SELECT COALESCE(plan,'') FROM project WHERE id=$projId;") -join "`n"
    $phases = [System.Collections.Generic.List[object]]::new()
    foreach ($pr in @(& sqlite3 -cmd ".timeout 8000" -separator '|' $Db "SELECT id, position, $(SqlText 'name'), $(SqlText "COALESCE(goal,'')"), status, $(SqlText "COALESCE(gate_note,'')") FROM phase WHERE project_id=$projId ORDER BY position;")) {
        if (-not $pr) { continue }
        $pf = $pr -split '\|', 6
        $phaseId = [int]$pf[0]
        $tasks = [System.Collections.Generic.List[object]]::new()
        foreach ($tr in @(& sqlite3 -cmd ".timeout 8000" -separator '|' $Db "SELECT id, $(SqlText 'name'), track, status, COALESCE(worktree,''), COALESCE(branch,''), COALESCE(pr,'') FROM task WHERE phase_id=$phaseId ORDER BY id;")) {
            if (-not $tr) { continue }
            $tf = $tr -split '\|', 7
            $taskId = [int]$tf[0]
            $owns  = @(& sqlite3 -cmd ".timeout 8000" $Db "SELECT path FROM task_target WHERE task_id=$taskId AND ownership='owns'  ORDER BY path;" | Where-Object { $_ })
            $reads = @(& sqlite3 -cmd ".timeout 8000" $Db "SELECT path FROM task_target WHERE task_id=$taskId AND ownership='reads' ORDER BY path;" | Where-Object { $_ })
            $tasks.Add([pscustomobject]@{ Id = $taskId; Name = $tf[1]; Track = $tf[2]; Status = $tf[3]; Worktree = $tf[4]; Branch = $tf[5]; Pr = $tf[6]; Owns = $owns; Reads = $reads })
        }
        $phases.Add([pscustomobject]@{ Id = $phaseId; Position = [int]$pf[1]; Name = $pf[2]; Goal = $pf[3]; Status = $pf[4]; GateNote = $pf[5]; Tasks = @($tasks) })
    }
    [pscustomobject]@{ Id = $projId; Slug = $f[1]; Name = $f[2]; Intent = $f[3]; Status = $f[4]; RepoKind = $f[5]; Synopsis = $f[6]; PlannerWorktree = $f[7]; Spec = $spec; Plan = $plan; Phases = @($phases) }
}

# Read-only: one task flattened with its phase + project + owned/read paths. Returns $null if no such task.
# Backs new-worktree.ps1 -Task (the gate decision + worktree naming + TASK.md), which only knows the task id.
function Get-TaskDetail([string]$Db, [int]$TaskId) {
    $row = (& sqlite3 -cmd ".timeout 8000" -separator '|' $Db @"
SELECT t.id, $(SqlText 't.name'), t.track, t.status, COALESCE(t.worktree,''), COALESCE(t.branch,''), COALESCE(t.pr,''),
       ph.id, ph.position, $(SqlText 'ph.name'), ph.status,
       p.id, p.slug, $(SqlText 'p.name'), p.status, $(SqlText "COALESCE(p.synopsis,'')")
FROM task t JOIN phase ph ON ph.id=t.phase_id JOIN project p ON p.id=t.project_id WHERE t.id=$TaskId;
"@)
    if (-not $row) { return $null }
    $f = $row -split '\|', 16
    $brief = (& sqlite3 -cmd ".timeout 8000" $Db "SELECT COALESCE(brief,'') FROM task WHERE id=$TaskId;") -join "`n"
    $owns  = @(& sqlite3 -cmd ".timeout 8000" $Db "SELECT path FROM task_target WHERE task_id=$TaskId AND ownership='owns'  ORDER BY path;" | Where-Object { $_ })
    $reads = @(& sqlite3 -cmd ".timeout 8000" $Db "SELECT path FROM task_target WHERE task_id=$TaskId AND ownership='reads' ORDER BY path;" | Where-Object { $_ })
    [pscustomobject]@{
        Id = [int]$f[0]; Name = $f[1]; Brief = $brief; Track = $f[2]; Status = $f[3]; Worktree = $f[4]; Branch = $f[5]; Pr = $f[6]
        PhaseId = [int]$f[7]; PhasePosition = [int]$f[8]; PhaseName = $f[9]; PhaseStatus = $f[10]
        ProjectId = [int]$f[11]; ProjectSlug = $f[12]; ProjectName = $f[13]; ProjectStatus = $f[14]; ProjectSynopsis = $f[15]
        Owns = $owns; Reads = $reads
    }
}

# Read-only: for a project's target phase, its fireable tasks (status planned|approved after -Only/-Exclude),
# the advisory intra-phase owns-path collisions, and the hard gate decision. NO worktree naming (the driver
# owns that, via hub-lib Get-TaskName). $Position 0 = the current gated phase. Returns $null if no such project.
function Get-PhaseFirePlan([string]$Db, [string]$Slug, [int]$Position, [int[]]$Only, [int[]]$Exclude) {
    $proj = Get-ProjectPlan $Db $Slug
    if (-not $proj) { return $null }
    $only = @($Only | Where-Object { $_ -gt 0 })
    $excl = @($Exclude | Where-Object { $_ -gt 0 })

    # target phase: explicit position, else the lowest-position 'gated' phase
    $phase = if ($Position -gt 0) { @($proj.Phases | Where-Object { $_.Position -eq $Position })[0] }
    else { @($proj.Phases | Where-Object { $_.Status -eq 'gated' } | Sort-Object Position)[0] }

    $fireable = [System.Collections.Generic.List[object]]::new()
    $skipped = @(); $collisions = @()
    if ($phase) {
        foreach ($t in @($phase.Tasks)) {
            $drop = $null
            if ($t.Status -notin @('planned', 'approved')) { $drop = "status=$($t.Status)" }
            elseif ($only.Count -and ($only -notcontains $t.Id)) { $drop = 'not in -Only' }
            elseif ($excl.Count -and ($excl -contains $t.Id)) { $drop = 'excluded' }
            if ($drop) { $skipped += [pscustomobject]@{ Task = $t.Id; Name = $t.Name; Reason = $drop }; continue }
            $fireable.Add($t)
        }
        # advisory: two FIREABLE tasks that OWN the same path (the planner's disjointness guarantee, checked).
        # A HashSet per path dedups a single task's repeated owns rows, so a task never "collides" with itself
        # and a real collision reports DISTINCT task ids (not a doubled id).
        $byPath = @{}
        foreach ($t in $fireable) {
            foreach ($p in @($t.Owns)) {
                if (-not $byPath.ContainsKey($p)) { $byPath[$p] = [System.Collections.Generic.HashSet[int]]::new() }
                [void]$byPath[$p].Add([int]$t.Id)
            }
        }
        foreach ($p in ($byPath.Keys | Sort-Object)) {
            if ($byPath[$p].Count -gt 1) { $collisions += [pscustomobject]@{ Path = $p; Tasks = @($byPath[$p] | Sort-Object) } }
        }
    }

    # gate: project approved/in-progress + target phase gated + every prior phase merged/done/skipped
    $reasons = @()
    $projOk = $proj.Status -in @('approved', 'in-progress')
    if (-not $projOk) { $reasons += "project status=$($proj.Status) (need approved)" }
    if (-not $phase) { $reasons += 'no gated/target phase' }
    elseif ($phase.Status -ne 'gated') { $reasons += "phase $($phase.Position) status=$($phase.Status) (need gated)" }
    $phaseOk = [bool]($phase -and $phase.Status -eq 'gated')
    $priorsOk = $true
    if ($phase) {
        foreach ($ph in @($proj.Phases)) {
            if ($ph.Position -lt $phase.Position -and $ph.Status -notin @('merged', 'done', 'skipped')) {
                $priorsOk = $false; $reasons += "phase $($ph.Position) not merged (status=$($ph.Status))"
            }
        }
    }
    $gate = [pscustomobject]@{ ProjectApproved = $projOk; PhaseGated = $phaseOk; PriorsMerged = $priorsOk; Ok = ($projOk -and $phaseOk -and $priorsOk); Reasons = @($reasons) }

    [pscustomobject]@{ Project = $proj; Phase = $phase; Fireable = @($fireable); Skipped = @($skipped); Collisions = @($collisions); Gate = $gate }
}

# Pure: given fireable task objects + a resolved name-map (taskId -> @{Name;Branch}) + the project id, return
# per-task SPLAT-READY hashtables for new-worktree.ps1 (-Task <id>) and review-coverage.ps1 register (-Project).
# Mirrors Get-BatchFirePlan; lets the exact fire command list be asserted in tests without launching a window.
function Get-PhaseFireCommands {
    param([Parameter(Mandatory)]$Tasks, [Parameter(Mandatory)][hashtable]$NameMap, [int]$ProjectId)
    $out = [System.Collections.Generic.List[object]]::new()
    foreach ($t in @($Tasks)) {
        $nm = $NameMap[$t.Id]
        if (-not $nm) { throw "Get-PhaseFireCommands: no name-map entry for task $($t.Id) — the caller must supply a name for every fireable task." }
        $prov = @{ Task = [int]$t.Id; Name = $nm.Name; Install = $true }
        $reg = @{ Worktree = $nm.Name; WType = 'solver'; Branch = $nm.Branch; Project = $ProjectId }
        $out.Add([pscustomobject]@{ Task = [int]$t.Id; TaskName = $t.Name; Name = $nm.Name; Branch = $nm.Branch; Owns = @($t.Owns); Provision = $prov; Register = $reg })
    }
    @($out)
}

# Read-only: synthesize the hub's VALUE/impact from the ledger — what it SHIPPED, the quality it CAUGHT,
# the work it AVOIDED, the PARALLELISM it gained, and coverage. Returns a flat pscustomobject; rendered by
# 'review-coverage.ps1 impact' and reused by hub-digest.ps1. Every field is a plain count (0 when empty).
function Get-ImpactMetrics([string]$Db) {
    $I = { param($sql) $r = (& sqlite3 -cmd ".timeout 8000" $Db $sql); if ([string]::IsNullOrWhiteSpace("$r")) { 0 } else { [int]$r } }
    $done = "('merged','retired')"

    # --- shipped ---
    $issuesClosed = & $I "SELECT count(*) FROM issue WHERE review_status='closed';"
    $issuesShipped = & $I "SELECT count(DISTINCT n) FROM (SELECT issue AS n FROM worktree WHERE status IN $done AND issue IS NOT NULL UNION SELECT wi.issue_number FROM worktree_issue wi JOIN worktree w ON w.name=wi.worktree WHERE w.status IN $done);"
    $prsMerged = & $I "SELECT count(DISTINCT pr) FROM worktree WHERE pr IS NOT NULL AND pr!='' AND status IN $done;"
    $wtDone = & $I "SELECT count(*) FROM worktree WHERE status IN $done;"
    $batchesRun = & $I "SELECT count(*) FROM batch;"
    $batchesDone = & $I "SELECT count(*) FROM batch WHERE status IN $done;"

    # --- quality caught ---
    $fTotal = & $I "SELECT count(*) FROM finding;"
    $fVerified = & $I "SELECT count(*) FROM finding WHERE verified_at IS NOT NULL;"
    $fFixed = & $I "SELECT count(*) FROM finding WHERE status='completed';"
    $fMoot = & $I "SELECT count(*) FROM finding WHERE verdict IN ('already-fixed','out-of-scope');"
    $fBugs = & $I "SELECT count(*) FROM finding WHERE lower(category)='bug';"
    $rTotal = & $I "SELECT count(*) FROM recommendation;"
    $rFiled = & $I "SELECT count(*) FROM recommendation WHERE status='filed';"
    $rOpen = & $I "SELECT count(*) FROM recommendation WHERE status='proposed';"
    $hubFixes = & $I "SELECT count(*) FROM hubfinding WHERE status='resolved';"
    $hubOpen = & $I "SELECT count(*) FROM hubfinding WHERE status='open';"

    # --- work avoided ---
    $halts = & $I "SELECT count(*) FROM worktree WHERE status='halted-unnecessary';"
    $necGates = & $I "SELECT count(*) FROM consult WHERE area='product-necessity';"
    $necOverride = & $I "SELECT count(*) FROM consult WHERE area='product-necessity' AND followed='overridden';"
    $consultsTotal = & $I "SELECT count(*) FROM consult;"
    $consultsOverride = & $I "SELECT count(*) FROM consult WHERE followed='overridden';"

    # --- parallelism ---
    $peakWave = & $I "SELECT COALESCE(MAX(c),0) FROM (SELECT count(*) c FROM worktree WHERE batch IS NOT NULL GROUP BY batch);"
    $parallelSessions = & $I "SELECT count(*) FROM worktree WHERE batch IS NOT NULL;"

    # --- coverage ---
    $topics = & $I "SELECT count(*) FROM topic;"
    $topicsReviewed = & $I "SELECT count(*) FROM topic WHERE last_run_at IS NOT NULL;"

    # --- projects (multi-phase initiatives) ---
    $projTotal   = & $I "SELECT count(*) FROM project;"
    $projDone    = & $I "SELECT count(*) FROM project WHERE status='done';"
    $phaseTotal  = & $I "SELECT count(*) FROM phase;"
    $phaseMerged = & $I "SELECT count(*) FROM phase WHERE status IN ('merged','done');"
    $taskTotal   = & $I "SELECT count(*) FROM task;"
    $taskMerged  = & $I "SELECT count(*) FROM task WHERE status='merged';"

    [pscustomobject]@{
        IssuesClosed = $issuesClosed; IssuesShipped = $issuesShipped; PrsMerged = $prsMerged
        WorktreesDone = $wtDone; BatchesRun = $batchesRun; BatchesDone = $batchesDone
        FindingsTotal = $fTotal; FindingsVerified = $fVerified; FindingsFixed = $fFixed
        FindingsMoot = $fMoot; FindingsBugs = $fBugs
        RecsTotal = $rTotal; RecsFiled = $rFiled; RecsOpen = $rOpen
        HubSelfFixes = $hubFixes; HubOpen = $hubOpen
        NecessityHalts = $halts; NecessityGates = $necGates; NecessityOverrides = $necOverride
        ConsultsTotal = $consultsTotal; ConsultsOverridden = $consultsOverride
        PeakWave = $peakWave; ParallelSessions = $parallelSessions
        TopicsTotal = $topics; TopicsReviewed = $topicsReviewed
        ProjectsTotal = $projTotal; ProjectsDone = $projDone
        PhasesTotal = $phaseTotal; PhasesMerged = $phaseMerged
        TasksTotal = $taskTotal; TasksMerged = $taskMerged
        CoveragePct = if ($topics) { [int]([math]::Round($topicsReviewed / $topics * 100)) } else { 0 }
    }
}

# Read-only: flow/cycle-time metrics from the issue timestamps (synced -> reviewed -> approved -> merged)
# plus throughput and current backlog. Durations are AVG minutes (null when no sample). Reused by hub-digest.ps1.
function Get-VelocityMetrics([string]$Db) {
    $F = { param($sql) $r = (& sqlite3 -cmd ".timeout 8000" $Db $sql); if ([string]::IsNullOrWhiteSpace("$r")) { $null } else { [double]$r } }
    $I = { param($sql) $r = (& sqlite3 -cmd ".timeout 8000" $Db $sql); if ([string]::IsNullOrWhiteSpace("$r")) { 0 } else { [int]$r } }

    # avg stage durations (minutes) over issues that have both endpoints
    $reviewMin = & $F "SELECT AVG((julianday(reviewed_at)-julianday(synced_at))*1440) FROM issue WHERE synced_at IS NOT NULL AND reviewed_at IS NOT NULL;"
    $approveMin = & $F "SELECT AVG((julianday(approved_at)-julianday(reviewed_at))*1440) FROM issue WHERE reviewed_at IS NOT NULL AND approved_at IS NOT NULL;"
    $buildMin = & $F "SELECT AVG((julianday(updated_at)-julianday(approved_at))*1440) FROM issue WHERE approved_at IS NOT NULL AND review_status='closed';"
    $cycleMin = & $F "SELECT AVG((julianday(updated_at)-julianday(synced_at))*1440) FROM issue WHERE synced_at IS NOT NULL AND review_status='closed';"

    # samples / throughput
    $reviewed = & $I "SELECT count(*) FROM issue WHERE reviewed_at IS NOT NULL;"
    $approved = & $I "SELECT count(*) FROM issue WHERE approved_at IS NOT NULL;"
    $closed = & $I "SELECT count(*) FROM issue WHERE review_status='closed';"
    $span = & $F "SELECT (julianday(MAX(at))-julianday(MIN(at))) FROM activity;"   # days of hub history

    # backlog now (open work)
    $blIssues = & $I "SELECT count(*) FROM issue WHERE review_status NOT IN ('closed','dismissed');"
    $blApproved = & $I "SELECT count(*) FROM issue WHERE review_status='approved';"
    $blUnreviewed = & $I "SELECT count(*) FROM issue WHERE review_status='synced';"
    $blFindings = & $I "SELECT count(*) FROM finding WHERE status='proposed';"
    $blFindingsUnver = & $I "SELECT count(*) FROM finding WHERE verified_at IS NULL AND status NOT IN ('completed','dismissed');"
    $blRecs = & $I "SELECT count(*) FROM recommendation WHERE status='proposed';"
    $blHub = & $I "SELECT count(*) FROM hubfinding WHERE status='open';"

    [pscustomobject]@{
        ReviewMin = $reviewMin; ApproveMin = $approveMin; BuildMin = $buildMin; CycleMin = $cycleMin
        Reviewed = $reviewed; Approved = $approved; Closed = $closed; HistoryDays = $span
        BacklogIssues = $blIssues; BacklogApproved = $blApproved; BacklogUnreviewed = $blUnreviewed
        BacklogFindings = $blFindings; BacklogFindingsUnverified = $blFindingsUnver
        BacklogRecs = $blRecs; BacklogHubFindings = $blHub
    }
}
