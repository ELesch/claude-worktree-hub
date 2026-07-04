BeforeAll {
    $script:rc = $PSCommandPath.Replace('.Tests.ps1', '.ps1')   # path to review-coverage.ps1
    function New-TempDb {
        $p = Join-Path $TestDrive ("cov-" + [guid]::NewGuid().ToString('N') + ".db")
        & $script:rc init -DbPath $p | Out-Null
        return $p
    }
}

Describe 'review-coverage foundation (runs without hub.config.json)' {
    It 'init -DbPath creates the ledger schema without a configured hub' {
        $db = New-TempDb
        (& sqlite3 $db "SELECT name FROM sqlite_master WHERE type='table' AND name='finding';") | Should -Be 'finding'
    }
    It 'monitor -DbPath runs without a configured hub (does not throw)' {
        $db = New-TempDb
        { & $script:rc monitor -DbPath $db | Out-Null } | Should -Not -Throw
    }
}

Describe 'hubfinding schema' {
    It 'init creates the hubfinding table with the expected columns' {
        $db = New-TempDb
        $cols = (& sqlite3 $db "SELECT name FROM pragma_table_info('hubfinding') ORDER BY name;") -join ','
        $cols | Should -Be 'category,created_at,detail,id,resolution,resolved_at,severity,source,status,target,title,wtype'
    }
    It 'hubfinding.status defaults to open' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO hubfinding(title) VALUES('x');" | Out-Null
        (& sqlite3 $db "SELECT status FROM hubfinding WHERE id=1;") | Should -Be 'open'
    }
}

Describe 'hubfind' {
    It 'records an open finding with source, category, severity' {
        $db = New-TempDb
        & $script:rc hubfind -DbPath $db -Worktree 'issue-9-x' -Category env -Title 'assumed bash' -Detail 'ran rm -rf' -Severity High | Out-Null
        (& sqlite3 -separator '|' $db "SELECT source,category,severity,status FROM hubfinding WHERE id=1;") | Should -Be 'issue-9-x|env|High|open'
    }
    It 'defaults severity to Medium and source wtype to solver for an unknown worktree' {
        $db = New-TempDb
        & $script:rc hubfind -DbPath $db -Worktree 'agent-z' -Category tool -Title 'missing tool' | Out-Null
        (& sqlite3 -separator '|' $db "SELECT severity,wtype FROM hubfinding WHERE id=1;") | Should -Be 'Medium|solver'
    }
    It "tags wtype 'orchestrator' when the source is orchestrator" {
        $db = New-TempDb
        & $script:rc hubfind -DbPath $db -Worktree orchestrator -Category prompt -Title 'unclear rule' | Out-Null
        (& sqlite3 $db "SELECT wtype FROM hubfinding WHERE id=1;") | Should -Be 'orchestrator'
    }
    It 'throws when -Title is missing' {
        $db = New-TempDb
        { & $script:rc hubfind -DbPath $db -Worktree 'w' -Category env } | Should -Throw
    }
}

Describe 'hub-resolve' {
    It 'stamps resolved with target, note, and resolved_at' {
        $db = New-TempDb
        & $script:rc hubfind -DbPath $db -Worktree 'w' -Category config -Title 'wrong pm' | Out-Null
        & $script:rc hub-resolve -DbPath $db -Id 1 -Target config -Note 'set packageManager=npm' | Out-Null
        (& sqlite3 -separator '|' $db "SELECT status,target,resolution,(resolved_at IS NOT NULL) FROM hubfinding WHERE id=1;") |
            Should -Be 'resolved|config|set packageManager=npm|1'
    }
    It 'marks dismissed without requiring -Target' {
        $db = New-TempDb
        & $script:rc hubfind -DbPath $db -Worktree 'w' -Category other -Title 'noise' | Out-Null
        & $script:rc hub-resolve -DbPath $db -Id 1 -Dismiss -Note 'not a real problem' | Out-Null
        (& sqlite3 $db "SELECT status FROM hubfinding WHERE id=1;") | Should -Be 'dismissed'
    }
    It 'throws when neither -Target nor -Dismiss is given' {
        $db = New-TempDb
        & $script:rc hubfind -DbPath $db -Worktree 'w' -Category env -Title 'x' | Out-Null
        { & $script:rc hub-resolve -DbPath $db -Id 1 } | Should -Throw
    }
    It 'throws when -Id is missing' {
        $db = New-TempDb
        { & $script:rc hub-resolve -DbPath $db -Target prompt } | Should -Throw
    }
}

Describe 'hub-findings' {
    It 'lists only open by default and includes resolved/dismissed with -All' {
        $db = New-TempDb
        & $script:rc hubfind -DbPath $db -Worktree 'w' -Category env -Title 'open one' | Out-Null
        & $script:rc hubfind -DbPath $db -Worktree 'w' -Category env -Title 'to dismiss' | Out-Null
        & $script:rc hub-resolve -DbPath $db -Id 2 -Dismiss | Out-Null
        $open = (& $script:rc hub-findings -DbPath $db) -join "`n"
        $open | Should -Match 'open one'
        $open | Should -Not -Match 'to dismiss'
        $all = (& $script:rc hub-findings -DbPath $db -All) -join "`n"
        $all | Should -Match 'to dismiss'
    }
}

Describe 'monitor shows hub findings' {
    It 'includes the open hub-findings section and an open title' {
        $db = New-TempDb
        & $script:rc hubfind -DbPath $db -Worktree 'w' -Category env -Title 'pwsh-not-bash' | Out-Null
        $out = (& $script:rc monitor -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'Open hub findings'
        $out | Should -Match 'pwsh-not-bash'
    }
}

Describe 'ledger-to-html includes hub findings' {
    It 'renders a Hub findings section with an open finding (no hub.config.json needed)' {
        $db = New-TempDb
        & $script:rc hubfind -DbPath $db -Worktree 'w' -Category prompt -Title 'stale rule about pnpm' | Out-Null
        $html = Join-Path $TestDrive 'ledger.html'
        $renderer = $script:rc.Replace('review-coverage.ps1', 'ledger-to-html.ps1')
        & $renderer -Database $db -Out $html -Repo 'acme/widgets' -NoOpen | Out-Null
        $text = Get-Content $html -Raw
        $text | Should -Match 'Hub findings'
        $text | Should -Match 'stale rule about pnpm'
    }
}

Describe 'verify-rec' {
    It 'stamps verdict, verified_at, and recalibrated severity onto a recommendation (status stays proposed for still-valid)' {
        $db = New-TempDb
        & $script:rc recommend  -DbPath $db -Worktree 'issue-9-x' -Issue 9 -Title 'rec to verify' | Out-Null
        & $script:rc verify-rec -DbPath $db -Id 1 -Verdict still-valid -Severity High -Note 'still broken' | Out-Null
        (& sqlite3 -separator '|' $db "SELECT verdict,severity,(verified_at IS NOT NULL),status FROM recommendation WHERE id=1;") |
            Should -Be 'still-valid|High|1|proposed'
    }
    It 'auto-dismisses a recommendation on the already-fixed verdict' {
        $db = New-TempDb
        & $script:rc recommend  -DbPath $db -Worktree 'w' -Issue 9 -Title 'moot rec' | Out-Null
        & $script:rc verify-rec -DbPath $db -Id 1 -Verdict already-fixed -FixedBy 'PR #12' | Out-Null
        (& sqlite3 -separator '|' $db "SELECT verdict,status FROM recommendation WHERE id=1;") | Should -Be 'already-fixed|dismissed'
    }
    It 'throws when -Verdict is missing' {
        $db = New-TempDb
        & $script:rc recommend -DbPath $db -Worktree 'w' -Issue 9 -Title 'x' | Out-Null
        { & $script:rc verify-rec -DbPath $db -Id 1 } | Should -Throw
    }
    It 'throws when -Id is missing' {
        $db = New-TempDb
        { & $script:rc verify-rec -DbPath $db -Verdict still-valid } | Should -Throw
    }
}

Describe 'consult schema' {
    It 'init creates the consult table with the expected columns' {
        $db = New-TempDb
        $cols = (& sqlite3 $db "SELECT name FROM pragma_table_info('consult') ORDER BY name;") -join ','
        $cols | Should -Be 'advice,area,created_at,decision,expert,followed,id,issue,question,rationale,worktree,wtype'
    }
}

Describe 'consult verb' {
    It 'records a consultation with expert, area, issue, followed' {
        $db = New-TempDb
        & $script:rc consult -DbPath $db -Worktree 'issue-9-x' -Expert hub-architect -Area architecture -Question 'where does the cache layer live?' -Advice 'behind the repository interface' -Decision 'cache in the repository' -Followed yes -Issue 9 | Out-Null
        (& sqlite3 -separator '|' $db "SELECT worktree,expert,area,issue,followed FROM consult WHERE id=1;") | Should -Be 'issue-9-x|hub-architect|architecture|9|yes'
    }
    It 'captures an override with its rationale' {
        $db = New-TempDb
        & $script:rc consult -DbPath $db -Worktree 'w' -Expert hub-data -Question 'normalize tags?' -Advice 'separate tags table' -Decision 'inline JSON for now' -Followed overridden -Rationale 'YAGNI; under 100 rows expected' | Out-Null
        (& sqlite3 -separator '|' $db "SELECT followed,rationale FROM consult WHERE id=1;") | Should -Be 'overridden|YAGNI; under 100 rows expected'
    }
    It 'writes an activity row for the live feed' {
        $db = New-TempDb
        & $script:rc consult -DbPath $db -Worktree 'w' -Expert hub-security -Question 'sanitize this input?' | Out-Null
        (& sqlite3 $db "SELECT event FROM activity WHERE worktree='w' AND event='consult';") | Should -Be 'consult'
        (& sqlite3 $db "SELECT detail FROM activity WHERE worktree='w' AND event='consult';") | Should -Be 'hub-security: sanitize this input?'
    }
    It 'throws when -Worktree is missing' {
        $db = New-TempDb
        { & $script:rc consult -DbPath $db -Expert hub-architect -Question 'q' } | Should -Throw
    }
    It 'throws when -Expert is missing' {
        $db = New-TempDb
        { & $script:rc consult -DbPath $db -Worktree 'w' -Question 'q only' } | Should -Throw
    }
    It 'throws when -Question is missing' {
        $db = New-TempDb
        { & $script:rc consult -DbPath $db -Worktree 'w' -Expert hub-architect } | Should -Throw
    }
}

Describe 'monitor shows consults' {
    It 'includes the recent-consults section and a logged expert' {
        $db = New-TempDb
        & $script:rc consult -DbPath $db -Worktree 'w' -Expert hub-observability -Question 'what to log on retry?' -Followed yes | Out-Null
        $out = (& $script:rc monitor -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'Recent consults'
        $out | Should -Match 'hub-observability'
    }
}

Describe 'ledger-to-html includes consults' {
    It 'renders a Consults section with a logged decision (no hub.config.json needed)' {
        $db = New-TempDb
        & $script:rc consult -DbPath $db -Worktree 'w' -Expert hub-dx-product -Question 'flag name?' -Decision 'use --dry-run' -Followed yes | Out-Null
        $html = Join-Path $TestDrive 'ledger.html'
        $renderer = $script:rc.Replace('review-coverage.ps1', 'ledger-to-html.ps1')
        & $renderer -Database $db -Out $html -Repo 'acme/widgets' -NoOpen | Out-Null
        $text = Get-Content $html -Raw
        $text | Should -Match 'Consults'
        $text | Should -Match 'flag name\?'
    }
}

Describe 'ledger-to-html grouped worktree (+k) tag' {
    It 'renders (+k) and links only the primary issue number (valid href)' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO worktree(name,wtype,issue,status) VALUES('cluster-12-x','solver',12,'working');" | Out-Null
        & sqlite3 $db "INSERT INTO worktree_issue(worktree,issue_number) VALUES('cluster-12-x',12),('cluster-12-x',15),('cluster-12-x',19);" | Out-Null
        $html = Join-Path $TestDrive 'ledger-grouped.html'
        $renderer = $script:rc.Replace('review-coverage.ps1', 'ledger-to-html.ps1')
        & $renderer -Database $db -Out $html -Repo 'acme/widgets' -NoOpen | Out-Null
        $text = Get-Content $html -Raw
        $text | Should -Match 'Worktrees'
        $text | Should -Match '\(\+2\)'   # data layer: the grouped tag rides along in the embedded DATA JSON

        # The dashboard builds its table client-side, so the <a href> only exists after render() runs in a
        # browser. Evaluate the embedded cell() renderer in node to prove the grouped issue cell links the
        # BARE primary number (a valid href) rather than the whole "12 (+2)" string (which had produced a
        # malformed .../issues/12 (+2) URL). Falls back to the data-layer assertion if node is unavailable.
        if (Get-Command node -ErrorAction SilentlyContinue) {
            $js  = [regex]::Match($text, '(?s)<script>(.*?)</script>').Groups[1].Value
            $cut = $js.IndexOf('// sort on header click')   # keep the pure fns; drop the DOM tail + render() call
            $cut | Should -BeGreaterThan 0 -Because 'the script tail marker must exist to slice the pure renderer'
            $harness = $js.Substring(0, $cut) +
                "console.log(cell({type:'issuelink'}, '12 (+2)'));`n" +   # grouped wave
                "console.log(cell({type:'issuelink'}, '7'));`n" +         # plain single issue
                "console.log(cell({type:'issuelink'}, ''));`n"            # empty
            $jsFile = Join-Path $TestDrive 'cell-harness.js'
            [System.IO.File]::WriteAllText($jsFile, $harness, (New-Object System.Text.UTF8Encoding($false)))
            $out = (& node $jsFile 2>&1)
            $LASTEXITCODE | Should -Be 0 -Because "node should evaluate the extracted renderer: $out"
            $lines = @($out)
            $lines[0] | Should -Match 'href="https://github\.com/acme/widgets/issues/12"'  # clean primary href
            $lines[0] | Should -Match '\(\+2\)'                                            # suffix preserved...
            $lines[0] | Should -Not -Match 'issues/12 \(\+2\)'                             # ...but OUTSIDE the href
            $lines[1] | Should -Match 'href="https://github\.com/acme/widgets/issues/7"'   # plain case unchanged
            $lines[1] | Should -Match '#7</a>'
            $lines[2] | Should -Match 'muted'                                              # empty -> muted dot
        } else {
            Write-Warning 'node not found; skipped behavioral render check (data-layer (+2) still asserted)'
        }
    }
}

Describe 'product-necessity consult convention' {
    It 'records a hub-product persona review under area=product-necessity' {
        $db = New-TempDb
        & $script:rc consult -DbPath $db -Worktree 'issue-42-x' -Expert hub-product-owner -Area product-necessity `
            -Question 'Is #42 necessary for the product?' -Advice 'necessary, high' -Decision 'proceed' -Followed yes -Issue 42 | Out-Null
        (& sqlite3 -separator '|' $db "SELECT expert,area,followed,issue FROM consult WHERE id=1;") |
            Should -Be 'hub-product-owner|product-necessity|yes|42'
    }
    It 'captures a human override of a not-necessary verdict (the refinement signal)' {
        $db = New-TempDb
        & $script:rc consult -DbPath $db -Worktree 'issue-7-x' -Expert hub-product-owner -Area product-necessity `
            -Question 'Is #7 necessary?' -Advice 'not-necessary, high' -Decision 'user chose proceed' `
            -Followed overridden -Rationale 'user wants it for a launch demo' -Issue 7 | Out-Null
        (& sqlite3 -separator '|' $db "SELECT followed,rationale FROM consult WHERE id=1;") |
            Should -Be 'overridden|user wants it for a launch demo'
    }
}

Describe 'halted-unnecessary worktree status' {
    It 'progress records halted-unnecessary and it surfaces in monitor' {
        $db = New-TempDb
        & $script:rc progress -DbPath $db -Worktree 'issue-42-x' -Status halted-unnecessary -Note 'not necessary (recommend close)' | Out-Null
        (& sqlite3 $db "SELECT status FROM worktree WHERE name='issue-42-x';") | Should -Be 'halted-unnecessary'
        (& $script:rc monitor -DbPath $db | Out-String) | Should -Match 'halted-unnecessary'
    }
}

Describe 'code-review consult convention' {
    It 'records a hub-reviewer pre-PR review under area=code-review' {
        $db = New-TempDb
        & $script:rc consult -DbPath $db -Worktree 'issue-42-x' -Expert hub-reviewer -Area code-review `
            -Question 'Pre-PR review of the diff for #42' -Advice 'ship, 0 defects, acceptance 3/3' -Decision 'opened PR' -Followed yes -Issue 42 | Out-Null
        (& sqlite3 -separator '|' $db "SELECT expert,area,followed,issue FROM consult WHERE id=1;") |
            Should -Be 'hub-reviewer|code-review|yes|42'
    }
    It 'captures a fix-first review the solver resolved (verdict lives in advice)' {
        $db = New-TempDb
        & $script:rc consult -DbPath $db -Worktree 'issue-7-x' -Expert hub-reviewer -Area code-review `
            -Question 'Pre-PR review of the diff for #7' -Advice 'fix-first: null-deref in parse()' -Decision 'fixed 1 defect + re-verified' -Followed yes -Issue 7 | Out-Null
        (& sqlite3 -separator '|' $db "SELECT area,advice FROM consult WHERE id=1;") |
            Should -Be 'code-review|fix-first: null-deref in parse()'
    }
}

Describe 'issue clusters' {
    It 'prints the header, writes one activity row, and mutates nothing else (empty ledger)' {
        $db = New-TempDb
        $before = & sqlite3 $db "SELECT (SELECT count(*) FROM issue)||'/'||(SELECT count(*) FROM activity);"
        $out = (& $script:rc issue clusters -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'Proposed grouped waves'
        $out | Should -Match 'nothing approved to group'
        (& sqlite3 $db "SELECT event FROM activity WHERE event='clusters';") | Should -Be 'clusters'
        (& sqlite3 $db "SELECT count(*) FROM activity;") | Should -Be '1'
        $before | Should -Be '0/0'   # nothing existed before the run
    }

    It 'groups two simple approved issues that share an owned file into one cluster' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO issue(number,title,review_status,track,origin,severity) VALUES(12,'page n+1','approved','simple','user','High');" | Out-Null
        & sqlite3 $db "INSERT INTO issue(number,title,review_status,track,origin,severity) VALUES(15,'cache pages','approved','simple','recon','Medium');" | Out-Null
        & sqlite3 $db "INSERT INTO issue_target(issue_number,path,ownership) VALUES(12,'src/lib/page-queries.ts','owns'),(15,'src/lib/page-queries.ts','owns');" | Out-Null
        $out = (& $script:rc issue clusters -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'Cluster 1'
        $out | Should -Match '#12'
        $out | Should -Match '#15'
        $out | Should -Match 'new-worktree.ps1 -Issues 12,15'
    }

    It 'keeps file-disjoint simple issues as singletons (no cluster)' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO issue(number,title,review_status,track,origin,severity) VALUES(20,'a','approved','simple','user','High'),(21,'b','approved','simple','user','Low');" | Out-Null
        & sqlite3 $db "INSERT INTO issue_target(issue_number,path,ownership) VALUES(20,'src/a.ts','owns'),(21,'src/b.ts','owns');" | Out-Null
        $out = (& $script:rc issue clusters -DbPath $db 6>&1) -join "`n"
        $out | Should -Not -Match 'Cluster 1'
        $out | Should -Match 'Singletons'
        $out | Should -Match '#20'
        $out | Should -Match '#21'
    }

    It 'does not group a complex issue sharing a file - lists it as a not-grouped singleton' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO issue(number,title,review_status,track,origin,severity) VALUES(12,'simple','approved','simple','user','High'),(20,'big refactor','approved','complex','user','High');" | Out-Null
        & sqlite3 $db "INSERT INTO issue_target(issue_number,path,ownership) VALUES(12,'src/lib/x.ts','owns'),(20,'src/lib/x.ts','owns');" | Out-Null
        $out = (& $script:rc issue clusters -DbPath $db 6>&1) -join "`n"
        $out | Should -Not -Match 'Cluster 1'           # only one simple issue -> nothing to group
        $out | Should -Match '#20.*\[complex\]'
    }

    It 'groups a depends-on pair even with no shared file; ignores a related-only link' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO issue(number,title,review_status,track,origin,severity) VALUES(30,'dep a','approved','simple','user','High'),(31,'dep b','approved','simple','user','High'),(40,'rel a','approved','simple','user','Medium'),(41,'rel b','approved','simple','user','Medium');" | Out-Null
        & sqlite3 $db "INSERT INTO issue_target(issue_number,path,ownership) VALUES(30,'src/d1.ts','owns'),(31,'src/d2.ts','owns'),(40,'src/r1.ts','owns'),(41,'src/r2.ts','owns');" | Out-Null
        & sqlite3 $db "INSERT INTO issue_link(issue_number,related_number,kind) VALUES(30,31,'depends-on'),(40,41,'related');" | Out-Null
        $out = (& $script:rc issue clusters -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'new-worktree.ps1 -Issues 30,31'   # depends-on grouped
        $out | Should -Not -Match 'Issues 40,41'                # related NOT grouped
    }

    It 'caps an over-large component and defers the remainder' {
        $db = New-TempDb
        # five simple issues all sharing one hot file -> one component of 5; cap 2 -> cluster of 2, 3 deferred
        & sqlite3 $db "INSERT INTO issue(number,title,review_status,track,origin,severity) VALUES(50,'a','approved','simple','user','Critical'),(51,'b','approved','simple','user','High'),(52,'c','approved','simple','recon','Medium'),(53,'d','approved','simple','recon','Low'),(54,'e','approved','simple','recon','Low');" | Out-Null
        & sqlite3 $db "INSERT INTO issue_target(issue_number,path,ownership) VALUES(50,'src/hot.ts','owns'),(51,'src/hot.ts','owns'),(52,'src/hot.ts','owns'),(53,'src/hot.ts','owns'),(54,'src/hot.ts','owns');" | Out-Null
        $out = (& $script:rc issue clusters -DbPath $db -MaxIssues 2 6>&1) -join "`n"
        $out | Should -Match 'new-worktree.ps1 -Issues 50,51'   # top-priority 2 admitted
        $out | Should -Match 'Deferred:'
        $out | Should -Match '#52.*exceeds cap'
    }

    It 'defers an issue whose owned path is held by an active worktree (in-flight area)' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO issue(number,title,review_status,track,origin,severity) VALUES(30,'touches api','approved','simple','user','High');" | Out-Null
        & sqlite3 $db "INSERT INTO issue_target(issue_number,path,ownership) VALUES(30,'src/api/route.ts','owns'),(27,'src/api/route.ts','owns');" | Out-Null
        & sqlite3 $db "INSERT INTO worktree(name,wtype,issue,status) VALUES('issue-27-x','solver',27,'working');" | Out-Null
        $out = (& $script:rc issue clusters -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'Deferred:'
        $out | Should -Match "#30.*in-flight area"
    }

    It 'attaches a proposed finding whose scope mentions a cluster file (path match)' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO issue(number,title,review_status,track,origin,severity) VALUES(12,'a','approved','simple','user','High'),(15,'b','approved','simple','user','Medium');" | Out-Null
        & sqlite3 $db "INSERT INTO issue_target(issue_number,path,ownership) VALUES(12,'src/lib/page-queries.ts','owns'),(15,'src/lib/page-queries.ts','owns');" | Out-Null
        & sqlite3 $db "INSERT INTO finding(title,severity,status,scope,topic) VALUES('missing index hint','Medium','proposed','needs an index in src/lib/page-queries.ts','app/db');" | Out-Null
        $out = (& $script:rc issue clusters -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'advisory siblings'
        $out | Should -Match 'finding #1.*\[path\]'
    }

    It 'attaches a proposed recommendation by area token and excludes filed/dismissed rows' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO issue(number,title,review_status,track,origin,severity,labels) VALUES(12,'a','approved','simple','user','High',''),(15,'b','approved','simple','user','Medium','');" | Out-Null
        & sqlite3 $db "INSERT INTO issue_target(issue_number,path,ownership) VALUES(12,'src/lib/cache.ts','owns'),(15,'src/lib/cache.ts','owns');" | Out-Null
        & sqlite3 $db "INSERT INTO recommendation(title,severity,status,area) VALUES('extract helper','Low','proposed','src/lib');" | Out-Null
        & sqlite3 $db "INSERT INTO recommendation(title,severity,status,area) VALUES('already filed','High','filed','src/lib');" | Out-Null
        $out = (& $script:rc issue clusters -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'rec     #1.*\[area\]'
        $out | Should -Not -Match 'already filed'
    }

    It 'shows no advisory siblings when nothing matches' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO issue(number,title,review_status,track,origin,severity) VALUES(12,'a','approved','simple','user','High'),(15,'b','approved','simple','user','Medium');" | Out-Null
        & sqlite3 $db "INSERT INTO issue_target(issue_number,path,ownership) VALUES(12,'src/lib/x.ts','owns'),(15,'src/lib/x.ts','owns');" | Out-Null
        & sqlite3 $db "INSERT INTO finding(title,severity,status,scope,topic) VALUES('unrelated','High','proposed','src/auth/login.ts','app/auth');" | Out-Null
        $out = (& $script:rc issue clusters -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'Cluster 1'
        $out | Should -Not -Match 'advisory siblings'
    }

    It 'mutates only the activity table (read-only over the backlog)' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO issue(number,title,review_status,track,origin,severity) VALUES(12,'a','approved','simple','user','High'),(15,'b','approved','simple','user','Medium'),(20,'c','approved','complex','user','High');" | Out-Null
        & sqlite3 $db "INSERT INTO issue_target(issue_number,path,ownership) VALUES(12,'src/lib/x.ts','owns'),(15,'src/lib/x.ts','owns'),(20,'src/lib/x.ts','owns');" | Out-Null
        & sqlite3 $db "INSERT INTO finding(title,severity,status,scope,topic) VALUES('f','Medium','proposed','src/lib/x.ts','app/db');" | Out-Null
        & sqlite3 $db "INSERT INTO recommendation(title,severity,status,area) VALUES('r','Low','proposed','src/lib');" | Out-Null
        $sig = "SELECT (SELECT count(*) FROM issue)||'/'||(SELECT count(*) FROM issue_target)||'/'||(SELECT count(*) FROM finding)||'/'||(SELECT count(*) FROM recommendation)||'/'||(SELECT count(*) FROM worktree)||'/'||(SELECT count(*) FROM worktree_issue)||'|'||COALESCE((SELECT group_concat(status) FROM finding),'')||'|'||COALESCE((SELECT group_concat(status) FROM recommendation),'')||'|'||COALESCE((SELECT group_concat(review_status) FROM issue),'');"
        $before = & sqlite3 $db $sig
        & $script:rc issue clusters -DbPath $db 6>&1 | Out-Null
        $after = & sqlite3 $db $sig
        $after | Should -Be $before                                   # backlog rows + statuses unchanged
        (& sqlite3 $db "SELECT count(*) FROM activity WHERE event='clusters';") | Should -Be '1'
    }

    It 'lists a simple approved issue with no owned paths as not-grouped ([no owned paths] tag)' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO issue(number,title,review_status,track,origin,severity) VALUES(9,'orphan','approved','simple','user','High');" | Out-Null
        # no issue_target rows for issue 9
        $out = (& $script:rc issue clusters -DbPath $db 6>&1) -join "`n"
        $out | Should -Match '#9.*\[no owned paths\]'
        $out | Should -Not -Match 'Cluster 1'
    }

    It 'falls back to a 1-member cluster when every member individually exceeds MaxFiles' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO issue(number,title,review_status,track,origin,severity) VALUES(60,'a','approved','simple','user','High'),(61,'b','approved','simple','user','High');" | Out-Null
        & sqlite3 $db "INSERT INTO issue_target(issue_number,path,ownership) VALUES(60,'src/hot.ts','owns'),(60,'src/a.ts','owns'),(60,'src/b.ts','owns'),(61,'src/hot.ts','owns'),(61,'src/c.ts','owns'),(61,'src/d.ts','owns');" | Out-Null
        $out = (& $script:rc issue clusters -DbPath $db -MaxIssues 4 -MaxFiles 2 6>&1) -join "`n"
        $out | Should -Match 'Cluster 1'
        $out | Should -Match 'new-worktree.ps1 -Issues 60'   # fallback: top-priority member only
        $out | Should -Match 'Deferred:'
        $out | Should -Match '#61.*exceeds cap'
    }

    It 'matches an advisory sibling by issue-label area token (not just dir)' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO issue(number,title,review_status,track,origin,severity,labels) VALUES(12,'a','approved','simple','user','High','database'),(15,'b','approved','simple','user','Medium','');" | Out-Null
        & sqlite3 $db "INSERT INTO issue_target(issue_number,path,ownership) VALUES(12,'src/data/store.ts','owns'),(15,'src/data/store.ts','owns');" | Out-Null
        & sqlite3 $db "INSERT INTO recommendation(title,severity,status,area) VALUES('split the store','Low','proposed','database');" | Out-Null
        $out = (& $script:rc issue clusters -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'advisory siblings'
        $out | Should -Match 'rec     #1.*\[area\]'
    }
}

Describe 'worktree_issue (grouped-wave membership)' {
    It 'init creates the worktree_issue table and is idempotent' {
        $db = New-TempDb
        & $script:rc init -DbPath $db | Out-Null    # re-run init on an already-init'd db
        (& sqlite3 $db "SELECT name FROM sqlite_master WHERE type='table' AND name='worktree_issue';") | Should -Be 'worktree_issue'
    }
    It 'register -Issues records the lowest as primary and one worktree_issue row per member' {
        $db = New-TempDb
        & $script:rc register -Worktree 'cluster-12-x' -WType solver -Issues 15,12,19 -Branch 'fix/cluster-12-x' -DbPath $db | Out-Null
        (& sqlite3 $db "SELECT issue FROM worktree WHERE name='cluster-12-x';") | Should -Be '12'
        (& sqlite3 $db "SELECT group_concat(issue_number) FROM (SELECT issue_number FROM worktree_issue WHERE worktree='cluster-12-x' ORDER BY issue_number);") | Should -Be '12,15,19'
    }
    It 'register -Issue (single) writes no worktree_issue rows' {
        $db = New-TempDb
        & $script:rc register -Worktree 'issue-42-y' -WType solver -Issue 42 -Branch 'fix/issue-42-y' -DbPath $db | Out-Null
        (& sqlite3 $db "SELECT count(*) FROM worktree_issue WHERE worktree='issue-42-y';") | Should -Be '0'
    }
}

Describe 'grouped-wave in-flight (membership union)' {
    It 'clusters defers an approved issue colliding on a NON-primary member of an active grouped worktree' {
        $db = New-TempDb
        # active grouped worktree owns {12,15,19}; member 19 owns src/c.ts. New approved issue 30 also owns src/c.ts.
        & sqlite3 $db "INSERT INTO issue(number,title,review_status,track,origin,severity) VALUES(30,'collides on c','approved','simple','user','High');" | Out-Null
        & sqlite3 $db "INSERT INTO issue_target(issue_number,path,ownership) VALUES(19,'src/c.ts','owns'),(30,'src/c.ts','owns');" | Out-Null
        & sqlite3 $db "INSERT INTO worktree(name,wtype,issue,status) VALUES('cluster-12-x','solver',12,'working');" | Out-Null
        & sqlite3 $db "INSERT INTO worktree_issue(worktree,issue_number) VALUES('cluster-12-x',12),('cluster-12-x',15),('cluster-12-x',19);" | Out-Null
        $out = (& $script:rc issue clusters -DbPath $db 6>&1) -join "`n"
        $out | Should -Match '#30.*in-flight area'
    }
    It 'issue next defers the same collision via the membership union' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO issue(number,title,review_status,track,origin,severity) VALUES(30,'collides on c','approved','simple','user','High');" | Out-Null
        & sqlite3 $db "INSERT INTO issue_target(issue_number,path,ownership) VALUES(19,'src/c.ts','owns'),(30,'src/c.ts','owns');" | Out-Null
        & sqlite3 $db "INSERT INTO worktree(name,wtype,issue,status) VALUES('cluster-12-x','solver',12,'working');" | Out-Null
        & sqlite3 $db "INSERT INTO worktree_issue(worktree,issue_number) VALUES('cluster-12-x',12),('cluster-12-x',15),('cluster-12-x',19);" | Out-Null
        $out = (& $script:rc issue next -DbPath $db 6>&1) -join "`n"
        $out | Should -Match '#30 -> collides on src/c.ts'
    }
    It 'monitor shows a grouped worktree with a (+k) issue tag' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO issue_target(issue_number,path,ownership) VALUES(12,'src/a.ts','owns'),(15,'src/b.ts','owns'),(19,'src/c.ts','owns');" | Out-Null
        & sqlite3 $db "INSERT INTO worktree(name,wtype,issue,status) VALUES('cluster-12-x','solver',12,'working');" | Out-Null
        & sqlite3 $db "INSERT INTO worktree_issue(worktree,issue_number) VALUES('cluster-12-x',12),('cluster-12-x',15),('cluster-12-x',19);" | Out-Null
        $out = (& $script:rc monitor -DbPath $db 6>&1) -join "`n"
        $out | Should -Match '12 \(\+2\)'
    }
}

Describe 'issue clusters sibling-precision hardening' {
    It 'matches a needle containing [ ] literally (no wildcard char-class)' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO issue(number,title,review_status,track,origin,severity) VALUES(12,'a','approved','simple','user','High'),(15,'b','approved','simple','user','Medium');" | Out-Null
        & sqlite3 $db "INSERT INTO issue_target(issue_number,path,ownership) VALUES(12,'src/app/[id].tsx','owns'),(15,'src/app/[id].tsx','owns');" | Out-Null
        & sqlite3 $db "INSERT INTO finding(title,severity,status,scope,topic) VALUES('dynamic route bug','Medium','proposed','fix src/app/[id].tsx render','app/route');" | Out-Null
        $out = (& $script:rc issue clusters -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'finding #1.*\[path\]'   # [id].tsx matched literally, not as a char class
    }
    It 'does not corrupt parsing when a finding scope contains a pipe' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO issue(number,title,review_status,track,origin,severity) VALUES(12,'a','approved','simple','user','High'),(15,'b','approved','simple','user','Medium');" | Out-Null
        & sqlite3 $db "INSERT INTO issue_target(issue_number,path,ownership) VALUES(12,'src/lib/q.ts','owns'),(15,'src/lib/q.ts','owns');" | Out-Null
        & sqlite3 $db "INSERT INTO finding(title,severity,status,scope,topic) VALUES('piped scope','Medium','proposed','a|b in src/lib/q.ts','app/db');" | Out-Null
        $out = (& $script:rc issue clusters -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'finding #1.*\[path\]'   # the pipe in scope did not shift the |-split parse
    }
    It 'demotes a generic basename to [path:base] but keeps a specific basename as [path]' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO issue(number,title,review_status,track,origin,severity) VALUES(12,'a','approved','simple','user','High'),(15,'b','approved','simple','user','Medium');" | Out-Null
        # 12 & 15 share src/lib/shared.ts -> one cluster; files include the generic index.ts and the specific page-queries.ts
        & sqlite3 $db "INSERT INTO issue_target(issue_number,path,ownership) VALUES(12,'src/lib/shared.ts','owns'),(12,'src/lib/index.ts','owns'),(15,'src/lib/shared.ts','owns'),(15,'src/lib/page-queries.ts','owns');" | Out-Null
        # finding mentions only the generic basename 'index.ts' (no dir) -> weak
        & sqlite3 $db "INSERT INTO finding(title,severity,status,scope,topic) VALUES('generic','Low','proposed','something in index.ts somewhere','x');" | Out-Null
        # rec mentions the specific basename 'page-queries.ts' -> strong
        & sqlite3 $db "INSERT INTO recommendation(title,severity,status,scope) VALUES('specific','Low','proposed','page-queries.ts needs work');" | Out-Null
        $out = (& $script:rc issue clusters -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'finding #1.*\[path:base\]'
        $out | Should -Match 'rec     #1.*\[path\]'
    }
}

Describe 'Save-IssuesIndex (grouped-wave cover sheet)' {
    BeforeAll { . (Join-Path $PSScriptRoot 'hub-lib.ps1') }
    It 'writes ISSUES.md listing members, shared files, advisory siblings, and the one-PR rule' {
        $dest = Join-Path $TestDrive ("wt-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Force -Path $dest | Out-Null
        $members = @(
            [pscustomobject]@{ Number = 12; Title = 'page n+1'; Origin = 'user'; Severity = 'High' },
            [pscustomobject]@{ Number = 15; Title = 'cache pages'; Origin = 'recon'; Severity = 'Medium' }
        )
        $sibs = @([pscustomobject]@{ Type = 'finding'; Id = 81; Sev = 'Medium'; Why = 'path'; Title = 'missing index' })
        $p = Save-IssuesIndex -Dest $dest -Members $members -SharedPaths @('src/lib/page-queries.ts') -Siblings $sibs -Area 'src/lib'
        Test-Path $p | Should -BeTrue
        $txt = Get-Content $p -Raw
        $txt | Should -Match 'issues #12, #15'
        $txt | Should -Match 'ISSUE-12\.md'
        $txt | Should -Match 'src/lib/page-queries\.ts'
        $txt | Should -Match 'finding #81'
        $txt | Should -Match 'Fixes #<n>'
    }
}

Describe 'grouped provisioning helpers' {
    BeforeAll { . (Join-Path $PSScriptRoot 'hub-lib.ps1') }
    It 'Get-ClusterName builds cluster-<lowest>-<slug>' {
        Get-ClusterName -Lowest 12 -Title 'Fix N+1 in page queries' | Should -Be 'cluster-12-fix-n-1-in-page-queries'
    }
    It 'Get-UnapprovedIssues returns only the non-approved members' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO issue(number,title,review_status) VALUES(12,'a','approved'),(15,'b','reviewed'),(19,'c','approved');" | Out-Null
        $bad = @(Get-UnapprovedIssues -DbPath $db -Numbers @(12,15,19))
        $bad.Count | Should -Be 1
        $bad[0].Issue | Should -Be 15
        $bad[0].Status | Should -Be 'reviewed'
    }
    It 'Get-UnapprovedIssues reports an unsynced member as not synced' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO issue(number,title,review_status) VALUES(12,'a','approved');" | Out-Null
        $bad = @(Get-UnapprovedIssues -DbPath $db -Numbers @(12,99))
        $bad.Count | Should -Be 1
        $bad[0].Issue | Should -Be 99
        $bad[0].Status | Should -Be 'not synced'
    }
}

Describe 'batch schema' {
    It 'init creates the batch table, worktree.batch column, and its index' {
        $db = New-TempDb
        (& sqlite3 $db "SELECT count(*) FROM sqlite_master WHERE type='table' AND name='batch';") | Should -Be '1'
        (& sqlite3 $db "SELECT count(*) FROM pragma_table_info('worktree') WHERE name='batch';") | Should -Be '1'
        (& sqlite3 $db "SELECT count(*) FROM sqlite_master WHERE type='index' AND name='ix_worktree_batch';") | Should -Be '1'
    }
    It 'is idempotent (re-init does not error or duplicate the batch table)' {
        $db = New-TempDb
        { & $script:rc init -DbPath $db | Out-Null } | Should -Not -Throw
        (& sqlite3 $db "SELECT count(*) FROM sqlite_master WHERE type='table' AND name='batch';") | Should -Be '1'
    }
    It 'migrates a pre-existing worktree table that lacks the batch column' {
        $p = Join-Path $TestDrive ("old-" + [guid]::NewGuid().ToString('N') + ".db")
        & sqlite3 $p "CREATE TABLE worktree(id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE, wtype TEXT, issue INTEGER, branch TEXT, pr INTEGER, status TEXT DEFAULT 'registered', note TEXT);" | Out-Null
        & sqlite3 $p "INSERT INTO worktree(name,status) VALUES('old-wt','working');" | Out-Null
        & $script:rc init -DbPath $p | Out-Null
        (& sqlite3 $p "SELECT count(*) FROM pragma_table_info('worktree') WHERE name='batch';") | Should -Be '1'
        (& sqlite3 -separator '|' $p "SELECT name,status,COALESCE(batch,'null') FROM worktree WHERE name='old-wt';") | Should -Be 'old-wt|working|null'
    }
}

Describe 'ledger-lib Get-IssueClusterPlan (direct)' {
    BeforeAll { . (Join-Path $PSScriptRoot 'ledger-lib.ps1') }
    It 'clusters two simple approved issues that share an owned file' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO issue(number,title,review_status,track,origin,severity) VALUES(12,'a','approved','simple','user','High'),(15,'b','approved','simple','recon','Medium');" | Out-Null
        & sqlite3 $db "INSERT INTO issue_target(issue_number,path,ownership) VALUES(12,'src/x.ts','owns'),(15,'src/x.ts','owns');" | Out-Null
        $plan = Get-IssueClusterPlan $db 4 8
        @($plan.Clusters).Count | Should -Be 1
        ($plan.Clusters[0].Members -join ',') | Should -Be '12,15'
        @($plan.Singletons).Count | Should -Be 0
    }
    It 'returns a singleton for a lone approved simple issue' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO issue(number,title,review_status,track,origin,severity) VALUES(30,'solo','approved','simple','user','High');" | Out-Null
        & sqlite3 $db "INSERT INTO issue_target(issue_number,path,ownership) VALUES(30,'src/solo.ts','owns');" | Out-Null
        $plan = Get-IssueClusterPlan $db 4 8
        @($plan.Singletons) | Should -Contain 30
    }
}

Describe 'ConvertTo-BatchSets' {
    BeforeAll {
        . (Join-Path $PSScriptRoot 'ledger-lib.ps1')
        function FakePlan($clusters, $singletons) {
            [pscustomobject]@{ Clusters = @($clusters); Singletons = @($singletons)
                NotGrouped = @(); DeferOverCap = @(); DeferInFlight = @(); Meta = @{}; OwnPaths = @{} }
        }
    }
    It 'maps clusters then singletons to sets, in order' {
        $plan = FakePlan @([pscustomobject]@{ Members=@(12,15); Files=@('src/x.ts'); Siblings=@() }) @(20,22)
        $r = ConvertTo-BatchSets -Plan $plan
        @($r.Sets).Count | Should -Be 3
        $r.Sets[0].Kind | Should -Be 'cluster'
        ($r.Sets[0].Members -join ',') | Should -Be '12,15'
        $r.Sets[1].Kind | Should -Be 'single'
        $r.Sets[1].Lowest | Should -Be 20
    }
    It '-Exclude drops issues and demotes a reduced cluster to a single' {
        $plan = FakePlan @([pscustomobject]@{ Members=@(12,15); Files=@(); Siblings=@() }) @(20)
        $r = ConvertTo-BatchSets -Plan $plan -Exclude @(15)
        @($r.Sets).Count | Should -Be 2
        $r.Sets[0].Kind | Should -Be 'single'
        ($r.Sets[0].Members -join ',') | Should -Be '12'
    }
    It '-Only restricts sets to the listed issues' {
        $plan = FakePlan @([pscustomobject]@{ Members=@(12,15); Files=@(); Siblings=@() }) @(20)
        $r = ConvertTo-BatchSets -Plan $plan -Only @(12,20)
        @($r.Sets).Count | Should -Be 2
        ($r.Sets[0].Members -join ',') | Should -Be '12'
        $r.Sets[1].Lowest | Should -Be 20
    }
    It '-MaxSets caps the fired sets and defers the rest (priority order)' {
        $plan = FakePlan @() @(20,22,24)
        $r = ConvertTo-BatchSets -Plan $plan -MaxSets 2
        @($r.Sets).Count | Should -Be 2
        @($r.Deferred).Count | Should -Be 1
        $r.Deferred[0].Lowest | Should -Be 24
    }
}

Describe 'batch verb' {
    It 'batch set creates a batch (in-process by default)' {
        $db = New-TempDb
        & $script:rc batch set -DbPath $db -Id 5 -Title 'auth hardening' | Out-Null
        (& sqlite3 -separator '|' $db "SELECT id,label,status FROM batch WHERE id=5;") | Should -Be '5|auth hardening|in-process'
    }
    It 'batch set -Status updates the lifecycle without touching the label' {
        $db = New-TempDb
        & $script:rc batch set -DbPath $db -Id 5 -Title 'keep me' | Out-Null
        & $script:rc batch set -DbPath $db -Id 5 -Status merged | Out-Null
        (& sqlite3 -separator '|' $db "SELECT label,status FROM batch WHERE id=5;") | Should -Be 'keep me|merged'
    }
    It 'batch set requires -Id' {
        $db = New-TempDb
        { & $script:rc batch set -DbPath $db -Title 'x' } | Should -Throw
    }
    It 'batch list shows the batch and its set/done counts' {
        $db = New-TempDb
        & $script:rc batch set -DbPath $db -Id 5 | Out-Null
        & sqlite3 $db "INSERT INTO worktree(name,status,batch) VALUES('w1','working',5),('w2','merged',5);" | Out-Null
        $out = (& $script:rc batch list -DbPath $db 6>&1) -join "`n"
        $out | Should -Match '\b5\b'
        (& sqlite3 $db "SELECT (SELECT count(*) FROM worktree WHERE batch=5)||'/'||(SELECT count(*) FROM worktree WHERE batch=5 AND status IN ('merged','retired'));") | Should -Be '2/1'
    }
    It 'batch show lists the member worktrees' {
        $db = New-TempDb
        & $script:rc batch set -DbPath $db -Id 7 | Out-Null
        & sqlite3 $db "INSERT INTO worktree(name,status,batch,issue) VALUES('issue-9-x','working',7,9);" | Out-Null
        $out = (& $script:rc batch show -DbPath $db -Id 7 6>&1) -join "`n"
        $out | Should -Match 'issue-9-x'
    }
}

Describe 'register -Batch' {
    It 'stamps worktree.batch' {
        $db = New-TempDb
        & $script:rc register -DbPath $db -Worktree 'issue-9-x' -WType solver -Issue 9 -Branch 'fix/issue-9-x' -Batch 5 | Out-Null
        (& sqlite3 $db "SELECT batch FROM worktree WHERE name='issue-9-x';") | Should -Be '5'
    }
    It 'without -Batch leaves batch NULL' {
        $db = New-TempDb
        & $script:rc register -DbPath $db -Worktree 'w' -WType solver -Issue 9 -Branch 'b' | Out-Null
        (& sqlite3 $db "SELECT COALESCE(batch,'null') FROM worktree WHERE name='w';") | Should -Be 'null'
    }
    It 'composes with -Issues (grouped set) and still stamps batch' {
        $db = New-TempDb
        & $script:rc register -DbPath $db -Worktree 'cluster-9-x' -WType solver -Issues 9,11 -Branch 'b' -Batch 5 | Out-Null
        (& sqlite3 $db "SELECT batch FROM worktree WHERE name='cluster-9-x';") | Should -Be '5'
        (& sqlite3 $db "SELECT count(*) FROM worktree_issue WHERE worktree='cluster-9-x';") | Should -Be '2'
    }
}

Describe 'monitor batch awareness' {
    It 'still lists worktrees (no regression)' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO worktree(name,wtype,issue,status,batch) VALUES('issue-9-x','solver',9,'working',5);" | Out-Null
        $out = (& $script:rc monitor -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'issue-9-x'
    }
    It 'shows an Open batches section listing open batches by label' {
        $db = New-TempDb
        & $script:rc batch set -DbPath $db -Id 5 -Title 'wave5' | Out-Null
        & sqlite3 $db "INSERT INTO worktree(name,status,batch) VALUES('w1','working',5);" | Out-Null
        $out = (& $script:rc monitor -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'Batches'
        $out | Should -Match 'wave5'
    }
}

Describe 'Get-BatchFirePlan' {
    BeforeAll { . (Join-Path $PSScriptRoot 'ledger-lib.ps1') }
    It 'builds provision + register splats per set (single and cluster)' {
        $sets = @(
            [pscustomobject]@{ Kind = 'single'; Members = @(9); Lowest = 9 },
            [pscustomobject]@{ Kind = 'cluster'; Members = @(12, 15); Lowest = 12 }
        )
        $names = @{ 9 = @{ Name = 'issue-9-x'; Branch = 'fix/issue-9-x' }; 12 = @{ Name = 'cluster-12-y'; Branch = 'fix/cluster-12-y' } }
        $p = Get-BatchFirePlan -Sets $sets -NameMap $names -BatchId 5
        @($p).Count | Should -Be 2
        $p[0].Provision.Name  | Should -Be 'issue-9-x'
        $p[0].Provision.Issue | Should -Be 9
        $p[0].Provision.ContainsKey('Issues') | Should -BeFalse
        $p[0].Register.Issue  | Should -Be 9
        $p[0].Register.Batch  | Should -Be 5
        ($p[1].Provision.Issues -join ',') | Should -Be '12,15'
        $p[1].Provision.ContainsKey('Issue') | Should -BeFalse
        ($p[1].Register.Issues -join ',') | Should -Be '12,15'
        $p[1].Register.Batch | Should -Be 5
    }
}

Describe 'new-batch preview (read-only)' {
    BeforeAll { $script:nb = $PSCommandPath.Replace('review-coverage.Tests.ps1', 'new-batch.ps1') }
    It 'previews the approved wave without provisioning or mutating the ledger' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO issue(number,title,review_status,track,origin,severity) VALUES(12,'page n+1','approved','simple','user','High'),(15,'cache pages','approved','simple','recon','Medium'),(30,'solo fix','approved','simple','user','High');" | Out-Null
        & sqlite3 $db "INSERT INTO issue_target(issue_number,path,ownership) VALUES(12,'src/page-queries.ts','owns'),(15,'src/page-queries.ts','owns'),(30,'src/solo.ts','owns');" | Out-Null
        $sig = "SELECT (SELECT count(*) FROM worktree)||'/'||(SELECT count(*) FROM batch)||'/'||(SELECT count(*) FROM worktree_issue);"
        $before = & sqlite3 $db $sig
        $out = (& $script:nb -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'Batch 1 preview'
        $out | Should -Match '#12'
        $out | Should -Match '#15'
        $out | Should -Match '#30'
        $out | Should -Match 'preview only'
        (& sqlite3 $db $sig) | Should -Be $before
    }
    It '-Exclude removes an issue from the previewed wave' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO issue(number,title,review_status,track,origin,severity) VALUES(12,'a','approved','simple','user','High'),(15,'b','approved','simple','recon','Medium');" | Out-Null
        & sqlite3 $db "INSERT INTO issue_target(issue_number,path,ownership) VALUES(12,'src/x.ts','owns'),(15,'src/x.ts','owns');" | Out-Null
        $out = (& $script:nb -DbPath $db -Exclude 15 6>&1) -join "`n"
        $out | Should -Match '#12'
        $out | Should -Not -Match '#15'
    }
    It 'reports no eligible wave when nothing is approved' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO issue(number,title,review_status,track,origin,severity) VALUES(40,'wip','synced','simple','user','High');" | Out-Null
        $out = (& $script:nb -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'no eligible'
    }
}

Describe 'new-batch fire guards' {
    BeforeAll { $script:nb = $PSCommandPath.Replace('review-coverage.Tests.ps1', 'new-batch.ps1') }
    It 'with -Yes on an empty wave: aborts with "nothing to fire" and creates no batch row' {
        $db = New-TempDb
        { & $script:nb -DbPath $db -Fire -Yes 6>$null } | Should -Throw -ExpectedMessage '*nothing to fire*'
        (& sqlite3 $db "SELECT count(*) FROM batch;") | Should -Be '0'
    }
}

Describe 'ledger-explorer batch view' {
    BeforeAll { $script:expl = $PSCommandPath.Replace('review-coverage.Tests.ps1', 'ledger-explorer.ps1') }
    It 'embeds the batch entity and links a worktree to its batch' {
        $db = New-TempDb
        & $script:rc batch set -DbPath $db -Id 5 -Title 'wave5' | Out-Null
        & sqlite3 $db "INSERT INTO worktree(name,wtype,issue,status,batch) VALUES('issue-9-x','solver',9,'working',5);" | Out-Null
        $html = Join-Path $TestDrive 'expl.html'
        & $script:expl -Database $db -Out $html -Repo 'acme/widgets' -NoOpen | Out-Null
        $txt = Get-Content $html -Raw
        $txt | Should -Match '"batches"\s*:'
        $txt | Should -Match 'wave5'
        $txt | Should -Match '"batch"\s*:\s*"?5'
    }
}

Describe 'ledger-to-html batch column' {
    BeforeAll { $script:l2h = $PSCommandPath.Replace('review-coverage.Tests.ps1', 'ledger-to-html.ps1') }
    It 'carries batch in the worktrees data and declares the column' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO worktree(name,wtype,issue,status,batch) VALUES('issue-9-x','solver',9,'working',7);" | Out-Null
        $html = Join-Path $TestDrive 'oi.html'
        & $script:l2h -Database $db -Out $html -Repo 'acme/widgets' -NoOpen | Out-Null
        $txt = Get-Content $html -Raw
        $txt | Should -Match '"batch"\s*:\s*"?7'
        $txt | Should -Match "\{k:'batch'"
    }
}

Describe 'project tier schema' {
    It 'init creates the project, phase, task, and task_target tables' {
        $db = New-TempDb
        (& sqlite3 $db "SELECT count(*) FROM sqlite_master WHERE type='table' AND name IN ('project','phase','task','task_target');") | Should -Be '4'
    }
    It 'project has the expected columns' {
        $db = New-TempDb
        $cols = (& sqlite3 $db "SELECT name FROM pragma_table_info('project') ORDER BY name;") -join ','
        $cols | Should -Be 'created_at,id,intent,name,notes,plan,planner_worktree,repo_kind,slug,spec,status,synopsis,updated_at'
    }
    It 'status defaults are planning / pending / planned' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO project(slug,name) VALUES('p1','P1');" | Out-Null
        & sqlite3 $db "INSERT INTO phase(project_id,position,name) VALUES(1,1,'Ph1');" | Out-Null
        & sqlite3 $db "INSERT INTO task(project_id,phase_id,name) VALUES(1,1,'T1');" | Out-Null
        (& sqlite3 -separator '|' $db "SELECT (SELECT status FROM project WHERE id=1),(SELECT status FROM phase WHERE id=1),(SELECT status FROM task WHERE id=1);") | Should -Be 'planning|pending|planned'
    }
    It 'phase position is unique per project' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO project(slug,name) VALUES('p1','P1');" | Out-Null
        & sqlite3 $db "INSERT INTO phase(project_id,position,name) VALUES(1,1,'A');" | Out-Null
        { & sqlite3 $db "INSERT INTO phase(project_id,position,name) VALUES(1,1,'B');" 2>&1; if ($LASTEXITCODE -ne 0) { throw 'unique' } } | Should -Throw
    }
    It 'adds the worktree.project column and its index, idempotently' {
        $db = New-TempDb
        (& sqlite3 $db "SELECT count(*) FROM pragma_table_info('worktree') WHERE name='project';") | Should -Be '1'
        (& sqlite3 $db "SELECT count(*) FROM sqlite_master WHERE type='index' AND name='ix_worktree_project';") | Should -Be '1'
        { & $script:rc init -DbPath $db | Out-Null } | Should -Not -Throw
    }
    It 'migrates a pre-existing worktree table that lacks the project column' {
        $p = Join-Path $TestDrive ("oldp-" + [guid]::NewGuid().ToString('N') + ".db")
        & sqlite3 $p "CREATE TABLE worktree(id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE, wtype TEXT, issue INTEGER, branch TEXT, pr INTEGER, status TEXT DEFAULT 'registered', note TEXT);" | Out-Null
        & sqlite3 $p "INSERT INTO worktree(name,status) VALUES('old-wt','working');" | Out-Null
        & $script:rc init -DbPath $p | Out-Null
        (& sqlite3 $p "SELECT count(*) FROM pragma_table_info('worktree') WHERE name='project';") | Should -Be '1'
        (& sqlite3 -separator '|' $p "SELECT name,status,COALESCE(project,'null') FROM worktree WHERE name='old-wt';") | Should -Be 'old-wt|working|null'
    }
}

Describe 'project new / list' {
    It 'creates a project with defaults (planning / existing)' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'neon-snake' -Name 'Neon Snake game' -Intent 'ship a playable game' | Out-Null
        (& sqlite3 -separator '|' $db "SELECT slug,name,status,repo_kind FROM project WHERE slug='neon-snake';") | Should -Be 'neon-snake|Neon Snake game|planning|existing'
        (& sqlite3 $db "SELECT intent FROM project WHERE slug='neon-snake';") | Should -Be 'ship a playable game'
    }
    It 'records repo_kind=new when requested' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p2' -Name 'P2' -RepoKind new | Out-Null
        (& sqlite3 $db "SELECT repo_kind FROM project WHERE slug='p2';") | Should -Be 'new'
    }
    It 'throws without -Name' {
        $db = New-TempDb
        { & $script:rc project new -DbPath $db -Slug 'x' } | Should -Throw
    }
    It 'throws on a duplicate slug' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        { & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1 again' } | Should -Throw
    }
    It 'writes a project activity row' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        (& sqlite3 $db "SELECT event FROM activity WHERE wtype='project' AND event='new';") | Should -Be 'new'
    }
    It 'list shows the project' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        $out = (& $script:rc project list -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'p1'
    }
}

Describe 'project set / show' {
    It 'set does NOT change status unless -Status is bound (guards the proposed default)' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & $script:rc project set -DbPath $db -Slug 'p1' -Synopsis 'a game' | Out-Null
        (& sqlite3 -separator '|' $db "SELECT status,synopsis FROM project WHERE slug='p1';") | Should -Be 'planning|a game'
    }
    It 'set throws when the project does not exist' {
        $db = New-TempDb
        { & $script:rc project set -DbPath $db -Slug 'ghost' -Synopsis 'x' } | Should -Throw
    }
    It 'set -Status transitions the project' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & $script:rc project set -DbPath $db -Slug 'p1' -Status plan-gate | Out-Null
        (& sqlite3 $db "SELECT status FROM project WHERE slug='p1';") | Should -Be 'plan-gate'
    }
    It 'set -Worktree records the planner worktree' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & $script:rc project set -DbPath $db -Slug 'p1' -Worktree 'planner-p1' | Out-Null
        (& sqlite3 $db "SELECT planner_worktree FROM project WHERE slug='p1';") | Should -Be 'planner-p1'
    }
    It 'show renders the project with its phases and tasks' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & sqlite3 $db "INSERT INTO phase(project_id,position,name) VALUES(1,1,'Scaffold');" | Out-Null
        & sqlite3 $db "INSERT INTO task(project_id,phase_id,name) VALUES(1,1,'init repo');" | Out-Null
        $out = (& $script:rc project show -DbPath $db -Slug 'p1' 6>&1) -join "`n"
        $out | Should -Match 'Scaffold'
        $out | Should -Match 'init repo'
    }
    It 'plan renders the spec and plan text' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & sqlite3 $db "UPDATE project SET spec='the-spec-body', plan='the-plan-body' WHERE slug='p1';" | Out-Null
        $out = (& $script:rc project plan -DbPath $db -Slug 'p1' 6>&1) -join "`n"
        $out | Should -Match 'the-spec-body'
        $out | Should -Match 'the-plan-body'
    }
}

Describe 'project set-spec / set-plan (file import)' {
    It 'imports a multi-line markdown file (with an apostrophe) into the spec column' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        $f = Join-Path $TestDrive 'spec.md'
        Set-Content -Path $f -Value "# Spec`n`nGoal: build it.`nIt's got an apostrophe."
        & $script:rc project set-spec -DbPath $db -Slug 'p1' -File $f | Out-Null
        $spec = (& sqlite3 $db "SELECT spec FROM project WHERE slug='p1';") -join "`n"
        $spec | Should -Match '# Spec'
        $spec | Should -Match 'apostrophe'
    }
    It 'set-plan imports into the plan column' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        $f = Join-Path $TestDrive 'plan.md'
        Set-Content -Path $f -Value 'phase 1: scaffold'
        & $script:rc project set-plan -DbPath $db -Slug 'p1' -File $f | Out-Null
        ((& sqlite3 $db "SELECT plan FROM project WHERE slug='p1';") -join "`n") | Should -Match 'scaffold'
    }
    It 'throws when the file does not exist' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        { & $script:rc project set-spec -DbPath $db -Slug 'p1' -File (Join-Path $TestDrive 'nope.md') } | Should -Throw
    }
}

Describe 'phase add / set' {
    It 'adds a phase (pending by default) to a project' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 1 -Name 'Scaffold' -Goal 'repo + CI' | Out-Null
        (& sqlite3 -separator '|' $db "SELECT position,name,status,goal FROM phase WHERE project_id=1 AND position=1;") | Should -Be '1|Scaffold|pending|repo + CI'
    }
    It 'rejects a duplicate position' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 1 -Name 'A' | Out-Null
        { & $script:rc phase add -DbPath $db -Slug 'p1' -Position 1 -Name 'B' } | Should -Throw
    }
    It 'set updates a phase status' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 1 -Name 'A' | Out-Null
        & $script:rc phase set -DbPath $db -Id 1 -Status merged | Out-Null
        (& sqlite3 $db "SELECT status FROM phase WHERE id=1;") | Should -Be 'merged'
    }
    It 'throws when the project is unknown' {
        $db = New-TempDb
        { & $script:rc phase add -DbPath $db -Slug 'ghost' -Position 1 -Name 'A' } | Should -Throw
    }
}

Describe 'phase advance (phase gate)' {
    It 'advances a merged phase to done and gates the next' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 1 -Name 'A' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 2 -Name 'B' | Out-Null
        & $script:rc phase set -DbPath $db -Id 1 -Status merged | Out-Null
        & $script:rc phase advance -DbPath $db -Slug 'p1' | Out-Null
        (& sqlite3 -separator '|' $db "SELECT (SELECT status FROM phase WHERE position=1 AND project_id=1),(SELECT status FROM phase WHERE position=2 AND project_id=1);") | Should -Be 'done|gated'
    }
    It 'refuses to advance a phase that is not merged (without -Force)' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 1 -Name 'A' | Out-Null
        { & $script:rc phase advance -DbPath $db -Slug 'p1' } | Should -Throw
    }
    It 'advances a non-merged phase with -Force' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 1 -Name 'A' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 2 -Name 'B' | Out-Null
        & $script:rc phase advance -DbPath $db -Slug 'p1' -Force | Out-Null
        (& sqlite3 $db "SELECT status FROM phase WHERE position=2 AND project_id=1;") | Should -Be 'gated'
    }
    It 'marks the project done when the last phase advances' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 1 -Name 'A' | Out-Null
        & $script:rc phase set -DbPath $db -Id 1 -Status merged | Out-Null
        & $script:rc phase advance -DbPath $db -Slug 'p1' | Out-Null
        (& sqlite3 $db "SELECT status FROM project WHERE slug='p1';") | Should -Be 'done'
    }
}

Describe 'task add / set' {
    It 'adds a simple task (planned) to a phase' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 1 -Name 'A' | Out-Null
        & $script:rc task add -DbPath $db -Phase 1 -Name 'scaffold vite' -Brief 'set up the toolchain' | Out-Null
        (& sqlite3 -separator '|' $db "SELECT project_id,phase_id,name,track,status FROM task WHERE id=1;") | Should -Be '1|1|scaffold vite|simple|planned'
    }
    It 'imports a brief from a file and records the track' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 1 -Name 'A' | Out-Null
        $f = Join-Path $TestDrive 'brief.md'
        Set-Content -Path $f -Value "Build the renderer.`nUse canvas."
        & $script:rc task add -DbPath $db -Phase 1 -Name 'renderer' -File $f -Track complex | Out-Null
        (& sqlite3 $db "SELECT track FROM task WHERE id=1;") | Should -Be 'complex'
        ((& sqlite3 $db "SELECT brief FROM task WHERE id=1;") -join "`n") | Should -Match 'canvas'
    }
    It 'set records the spawned worktree, branch, pr, and status' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 1 -Name 'A' | Out-Null
        & $script:rc task add -DbPath $db -Phase 1 -Name 't' | Out-Null
        & $script:rc task set -DbPath $db -Id 1 -Status pr-open -Worktree 'task-1-t' -Branch 'feat/task-1-t' -Pr 42 | Out-Null
        (& sqlite3 -separator '|' $db "SELECT status,worktree,branch,pr FROM task WHERE id=1;") | Should -Be 'pr-open|task-1-t|feat/task-1-t|42'
    }
    It 'throws when the phase is unknown' {
        $db = New-TempDb
        { & $script:rc task add -DbPath $db -Phase 99 -Name 't' } | Should -Throw
    }
}

Describe 'task target' {
    It 'records owned and read paths (separator-split, like issue record-review)' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 1 -Name 'A' | Out-Null
        & $script:rc task add -DbPath $db -Phase 1 -Name 't' | Out-Null
        & $script:rc task target -DbPath $db -Task 1 -Targets 'src/a.ts; src/b.ts' -Reads 'src/main.ts' | Out-Null
        (& sqlite3 $db "SELECT count(*) FROM task_target WHERE task_id=1 AND ownership='owns';") | Should -Be '2'
        (& sqlite3 $db "SELECT path FROM task_target WHERE task_id=1 AND ownership='reads';") | Should -Be 'src/main.ts'
    }
    It 're-running replaces the prior targets (idempotent)' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 1 -Name 'A' | Out-Null
        & $script:rc task add -DbPath $db -Phase 1 -Name 't' | Out-Null
        & $script:rc task target -DbPath $db -Task 1 -Targets 'src/a.ts' | Out-Null
        & $script:rc task target -DbPath $db -Task 1 -Targets 'src/c.ts' | Out-Null
        (& sqlite3 $db "SELECT group_concat(path) FROM task_target WHERE task_id=1;") | Should -Be 'src/c.ts'
    }
    It 'throws without -Task' {
        $db = New-TempDb
        { & $script:rc task target -DbPath $db -Targets 'src/a.ts' } | Should -Throw
    }
}

Describe 'project tier review hardening (final-review nits)' {
    It 'phase set throws on an unknown id' {
        $db = New-TempDb
        { & $script:rc phase set -DbPath $db -Id 999 -Status merged } | Should -Throw
    }
    It 'task set throws on an unknown id' {
        $db = New-TempDb
        { & $script:rc task set -DbPath $db -Id 999 -Status merged } | Should -Throw
    }
    It 'advance does not complete the project while a later non-pending phase is still open' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 1 -Name 'A' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 2 -Name 'B' | Out-Null
        & $script:rc phase set -DbPath $db -Id 1 -Status merged | Out-Null
        & $script:rc phase set -DbPath $db -Id 2 -Status gated | Out-Null
        & $script:rc phase advance -DbPath $db -Slug 'p1' | Out-Null
        (& sqlite3 $db "SELECT status FROM project WHERE slug='p1';") | Should -Not -Be 'done'
        (& sqlite3 $db "SELECT status FROM phase WHERE id=1;") | Should -Be 'done'
    }
}

Describe 'project approve (plan gate)' {
    It 'transitions plan-gate -> approved and gates the first phase only' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 1 -Name 'A' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 2 -Name 'B' | Out-Null
        & $script:rc project set -DbPath $db -Slug 'p1' -Status plan-gate | Out-Null
        & $script:rc project approve -DbPath $db -Slug 'p1' | Out-Null
        (& sqlite3 -separator '|' $db "SELECT (SELECT status FROM project WHERE slug='p1'),(SELECT status FROM phase WHERE position=1 AND project_id=1),(SELECT status FROM phase WHERE position=2 AND project_id=1);") | Should -Be 'approved|gated|pending'
    }
    It 'refuses to approve a project not at plan-gate (without -Force)' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        { & $script:rc project approve -DbPath $db -Slug 'p1' } | Should -Throw
    }
    It 'approves from any status with -Force' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'p1' -Name 'P1' | Out-Null
        & $script:rc phase add -DbPath $db -Slug 'p1' -Position 1 -Name 'A' | Out-Null
        & $script:rc project approve -DbPath $db -Slug 'p1' -Force | Out-Null
        (& sqlite3 $db "SELECT status FROM project WHERE slug='p1';") | Should -Be 'approved'
    }
}

Describe 'register -Project' {
    It 'stamps worktree.project' {
        $db = New-TempDb
        & $script:rc register -DbPath $db -Worktree 'planner-p1' -WType planner -Branch 'plan/p1' -Project 3 | Out-Null
        (& sqlite3 $db "SELECT project FROM worktree WHERE name='planner-p1';") | Should -Be '3'
    }
    It 'without -Project leaves project NULL' {
        $db = New-TempDb
        & $script:rc register -DbPath $db -Worktree 'w' -WType solver -Issue 9 -Branch 'b' | Out-Null
        (& sqlite3 $db "SELECT COALESCE(project,'null') FROM worktree WHERE name='w';") | Should -Be 'null'
    }
    It 'composes with -Batch (both stamped)' {
        $db = New-TempDb
        & $script:rc register -DbPath $db -Worktree 'w' -WType solver -Issue 9 -Branch 'b' -Batch 5 -Project 3 | Out-Null
        (& sqlite3 -separator '|' $db "SELECT batch,project FROM worktree WHERE name='w';") | Should -Be '5|3'
    }
}

Describe 'help lists the project lane' {
    It 'the default help mentions project / phase / task' {
        $db = New-TempDb
        $out = (& $script:rc help -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'project new'
        $out | Should -Match 'phase add'
        $out | Should -Match 'task add'
    }
}

Describe 'ledger-lib Get-ProjectPlan' {
    BeforeAll { . (Join-Path $PSScriptRoot 'ledger-lib.ps1') }
    It 'returns the nested project -> phases -> tasks -> targets shape' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO project(slug,name,status,synopsis) VALUES('neon','Neon Snake','approved','a game');" | Out-Null
        & sqlite3 $db "INSERT INTO phase(project_id,position,name,status) VALUES(1,1,'Scaffold','gated'),(1,2,'Play','pending');" | Out-Null
        & sqlite3 $db "INSERT INTO task(project_id,phase_id,name,track,status) VALUES(1,1,'toolchain','simple','planned'),(1,1,'render loop','complex','planned');" | Out-Null
        & sqlite3 $db "INSERT INTO task_target(task_id,path,ownership) VALUES(1,'package.json','owns'),(2,'src/render.ts','owns'),(2,'index.html','reads');" | Out-Null
        $p = Get-ProjectPlan $db 'neon'
        $p.Name | Should -Be 'Neon Snake'
        $p.Status | Should -Be 'approved'
        $p.Synopsis | Should -Be 'a game'
        @($p.Phases).Count | Should -Be 2
        $p.Phases[0].Name | Should -Be 'Scaffold'
        @($p.Phases[0].Tasks).Count | Should -Be 2
        $p.Phases[0].Tasks[1].Name | Should -Be 'render loop'
        ($p.Phases[0].Tasks[1].Owns -join ',') | Should -Be 'src/render.ts'
        ($p.Phases[0].Tasks[1].Reads -join ',') | Should -Be 'index.html'
        @($p.Phases[1].Tasks).Count | Should -Be 0
    }
    It 'reads spec and plan safely even when they contain pipe characters (markdown tables)' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO project(slug,name,status) VALUES('p1','P1','planning');" | Out-Null
        & sqlite3 $db "UPDATE project SET spec='| col | col |', plan='phase 1' WHERE slug='p1';" | Out-Null
        $p = Get-ProjectPlan $db 'p1'
        $p.Spec | Should -Match '\| col \| col \|'
        $p.Plan | Should -Be 'phase 1'
    }
    It 'returns $null for an unknown slug' {
        $db = New-TempDb
        (Get-ProjectPlan $db 'ghost') | Should -Be $null
    }
}

Describe 'ledger-lib Get-TaskDetail' {
    BeforeAll { . (Join-Path $PSScriptRoot 'ledger-lib.ps1') }
    It 'returns the task flattened with its phase + project + owned/read paths' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO project(slug,name,status,synopsis) VALUES('neon','Neon Snake','approved','a game');" | Out-Null
        & sqlite3 $db "INSERT INTO phase(project_id,position,name,status) VALUES(1,1,'Scaffold','gated');" | Out-Null
        & sqlite3 $db "INSERT INTO task(project_id,phase_id,name,track,status,brief) VALUES(1,1,'render loop','complex','planned','Draw the grid | tick the snake.');" | Out-Null
        & sqlite3 $db "INSERT INTO task_target(task_id,path,ownership) VALUES(1,'src/render.ts','owns'),(1,'src/game.ts','owns'),(1,'index.html','reads');" | Out-Null
        $d = Get-TaskDetail $db 1
        $d.Id | Should -Be 1
        $d.Name | Should -Be 'render loop'
        $d.Track | Should -Be 'complex'
        $d.Brief | Should -Match 'tick the snake'
        $d.PhasePosition | Should -Be 1
        $d.PhaseStatus | Should -Be 'gated'
        $d.ProjectSlug | Should -Be 'neon'
        $d.ProjectStatus | Should -Be 'approved'
        $d.ProjectSynopsis | Should -Be 'a game'
        $d.ProjectId | Should -Be 1
        ($d.Owns -join ',') | Should -Be 'src/game.ts,src/render.ts'
        ($d.Reads -join ',') | Should -Be 'index.html'
    }
    It 'returns $null for an unknown task id' {
        $db = New-TempDb
        (Get-TaskDetail $db 99) | Should -Be $null
    }
}

Describe 'ledger-lib Get-PhaseFirePlan' {
    BeforeAll {
        . (Join-Path $PSScriptRoot 'ledger-lib.ps1')
        # An approved project, phase 1 gated with two file-disjoint planned tasks (t1 owns a.ts, t2 owns b.ts).
        function SeedProject($db, $projStatus = 'approved', $ph1Status = 'gated') {
            & sqlite3 $db "INSERT INTO project(slug,name,status) VALUES('neon','Neon','$projStatus');" | Out-Null
            & sqlite3 $db "INSERT INTO phase(project_id,position,name,status) VALUES(1,1,'Scaffold','$ph1Status'),(1,2,'Play','pending');" | Out-Null
            & sqlite3 $db "INSERT INTO task(project_id,phase_id,name,status) VALUES(1,1,'a-task','planned'),(1,1,'b-task','planned');" | Out-Null
            & sqlite3 $db "INSERT INTO task_target(task_id,path,ownership) VALUES(1,'src/a.ts','owns'),(2,'src/b.ts','owns');" | Out-Null
        }
    }
    It 'resolves the current gated phase by default and lists its fireable tasks' {
        $db = New-TempDb; SeedProject $db
        $fp = Get-PhaseFirePlan $db 'neon' 0 @() @()
        $fp.Phase.Position | Should -Be 1
        @($fp.Fireable).Count | Should -Be 2
        ($fp.Fireable.Id | Sort-Object) -join ',' | Should -Be '1,2'
        $fp.Gate.Ok | Should -BeTrue
    }
    It 'includes only planned/approved tasks; skips others with a reason' {
        $db = New-TempDb; SeedProject $db
        & sqlite3 $db "UPDATE task SET status='merged' WHERE id=2;" | Out-Null
        $fp = Get-PhaseFirePlan $db 'neon' 0 @() @()
        @($fp.Fireable).Count | Should -Be 1
        $fp.Fireable[0].Id | Should -Be 1
        @($fp.Skipped).Count | Should -Be 1
        $fp.Skipped[0].Task | Should -Be 2
        $fp.Skipped[0].Reason | Should -Match 'merged'
    }
    It '-Only and -Exclude filter the fireable set' {
        $db = New-TempDb; SeedProject $db
        (Get-PhaseFirePlan $db 'neon' 0 @(1) @()).Fireable.Id | Should -Be 1
        (Get-PhaseFirePlan $db 'neon' 0 @() @(1)).Fireable.Id | Should -Be 2
    }
    It 'accepts an explicit -Position' {
        $db = New-TempDb; SeedProject $db
        $fp = Get-PhaseFirePlan $db 'neon' 2 @() @()
        $fp.Phase.Position | Should -Be 2
        @($fp.Fireable).Count | Should -Be 0
    }
    It 'flags an intra-phase owned-path collision (two fireable tasks own the same file)' {
        $db = New-TempDb; SeedProject $db
        & sqlite3 $db "UPDATE task_target SET path='src/shared.ts' WHERE task_id IN (1,2);" | Out-Null
        $fp = Get-PhaseFirePlan $db 'neon' 0 @() @()
        @($fp.Collisions).Count | Should -Be 1
        $fp.Collisions[0].Path | Should -Be 'src/shared.ts'
        ($fp.Collisions[0].Tasks | Sort-Object) -join ',' | Should -Be '1,2'
    }
    It 'a reads-only overlap is NOT a collision' {
        $db = New-TempDb; SeedProject $db
        & sqlite3 $db "INSERT INTO task_target(task_id,path,ownership) VALUES(1,'index.html','reads'),(2,'index.html','reads');" | Out-Null
        $fp = Get-PhaseFirePlan $db 'neon' 0 @() @()
        @($fp.Collisions).Count | Should -Be 0
    }
    It 'gate is not Ok when the project is not approved' {
        $db = New-TempDb; SeedProject $db 'plan-gate'
        $fp = Get-PhaseFirePlan $db 'neon' 0 @() @()
        $fp.Gate.Ok | Should -BeFalse
        $fp.Gate.ProjectApproved | Should -BeFalse
        ($fp.Gate.Reasons -join ' ') | Should -Match 'project status'
    }
    It 'gate is Ok for phase 2 once phase 1 is merged and the project is in-progress' {
        $db = New-TempDb; SeedProject $db 'in-progress' 'merged'
        & sqlite3 $db "UPDATE phase SET status='gated' WHERE position=2;" | Out-Null
        $fp = Get-PhaseFirePlan $db 'neon' 0 @() @()
        $fp.Phase.Position | Should -Be 2
        $fp.Gate.Ok | Should -BeTrue
        $fp.Gate.PriorsMerged | Should -BeTrue
    }
    It 'gate.PriorsMerged is false when an earlier phase has not merged' {
        $db = New-TempDb; SeedProject $db 'in-progress' 'active'
        & sqlite3 $db "UPDATE phase SET status='gated' WHERE position=2;" | Out-Null
        $fp = Get-PhaseFirePlan $db 'neon' 2 @() @()
        $fp.Gate.PriorsMerged | Should -BeFalse
        $fp.Gate.Ok | Should -BeFalse
    }
    It 'returns $null for an unknown project' {
        $db = New-TempDb
        (Get-PhaseFirePlan $db 'ghost' 0 @() @()) | Should -Be $null
    }
}

Describe 'ledger-lib Get-PhaseFireCommands' {
    BeforeAll { . (Join-Path $PSScriptRoot 'ledger-lib.ps1') }
    It 'builds -Task provision + -Project register splats per fireable task' {
        $tasks = @(
            [pscustomobject]@{ Id = 1; Name = 'toolchain'; Owns = @('package.json') },
            [pscustomobject]@{ Id = 2; Name = 'render loop'; Owns = @('src/render.ts') }
        )
        $names = @{ 1 = @{ Name = 'task-1-toolchain'; Branch = 'feat/task-1-toolchain' }; 2 = @{ Name = 'task-2-render-loop'; Branch = 'feat/task-2-render-loop' } }
        $c = Get-PhaseFireCommands -Tasks $tasks -NameMap $names -ProjectId 7
        @($c).Count | Should -Be 2
        $c[0].Task | Should -Be 1
        $c[0].TaskName | Should -Be 'toolchain'
        $c[0].Name | Should -Be 'task-1-toolchain'
        $c[0].Provision.Task | Should -Be 1
        $c[0].Provision.Name | Should -Be 'task-1-toolchain'
        $c[0].Provision.Install | Should -BeTrue
        $c[0].Register.Worktree | Should -Be 'task-1-toolchain'
        $c[0].Register.WType | Should -Be 'solver'
        $c[0].Register.Branch | Should -Be 'feat/task-1-toolchain'
        $c[0].Register.Project | Should -Be 7
        ($c[1].Owns -join ',') | Should -Be 'src/render.ts'
    }
}

Describe 'ledger-lib M2 review hardening' {
    BeforeAll { . (Join-Path $PSScriptRoot 'ledger-lib.ps1') }
    It 'Get-ProjectPlan: a newline in a short field does not misalign the row (status stays correct)' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO project(slug,name,status,synopsis,planner_worktree) VALUES('p1','line1'||char(10)||'line2','approved','syn'||char(10)||'two','pw-123');" | Out-Null
        $p = Get-ProjectPlan $db 'p1'
        $p.Status | Should -Be 'approved'
        $p.RepoKind | Should -Be 'existing'
        $p.PlannerWorktree | Should -Be 'pw-123'
    }
    It 'Get-ProjectPlan: a newline in a phase goal / task name does not shift the phase or task fields' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO project(slug,name,status) VALUES('p1','P1','approved');" | Out-Null
        & sqlite3 $db "INSERT INTO phase(project_id,position,name,goal,status) VALUES(1,1,'A','line1'||char(10)||'line2','gated');" | Out-Null
        & sqlite3 $db "INSERT INTO task(project_id,phase_id,name,status) VALUES(1,1,'na'||char(10)||'me','planned');" | Out-Null
        $p = Get-ProjectPlan $db 'p1'
        $p.Phases[0].Status | Should -Be 'gated'
        $p.Phases[0].Tasks[0].Status | Should -Be 'planned'
    }
    It 'Get-TaskDetail: a newline in the task name does not crash or shift the phase/project fields' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO project(slug,name,status) VALUES('p1','P1','approved');" | Out-Null
        & sqlite3 $db "INSERT INTO phase(project_id,position,name,status) VALUES(1,1,'Scaffold','gated');" | Out-Null
        & sqlite3 $db "INSERT INTO task(project_id,phase_id,name,status) VALUES(1,1,'na'||char(10)||'me','planned');" | Out-Null
        $d = Get-TaskDetail $db 1
        $d.PhasePosition | Should -Be 1
        $d.PhaseStatus | Should -Be 'gated'
        $d.ProjectStatus | Should -Be 'approved'
    }
    It 'Get-PhaseFirePlan: a task owning the same path twice is NOT a self-collision' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO project(slug,name,status) VALUES('p1','P1','approved');" | Out-Null
        & sqlite3 $db "INSERT INTO phase(project_id,position,name,status) VALUES(1,1,'A','gated');" | Out-Null
        & sqlite3 $db "INSERT INTO task(project_id,phase_id,name,status) VALUES(1,1,'solo','planned');" | Out-Null
        & sqlite3 $db "INSERT INTO task_target(task_id,path,ownership) VALUES(1,'src/a.ts','owns'),(1,'src/a.ts','owns');" | Out-Null
        $fp = Get-PhaseFirePlan $db 'p1' 0 @() @()
        @($fp.Collisions).Count | Should -Be 0
    }
    It 'Get-PhaseFirePlan: a real 2-task collision reports distinct ids even when one task has a duplicate owns row' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO project(slug,name,status) VALUES('p1','P1','approved');" | Out-Null
        & sqlite3 $db "INSERT INTO phase(project_id,position,name,status) VALUES(1,1,'A','gated');" | Out-Null
        & sqlite3 $db "INSERT INTO task(project_id,phase_id,name,status) VALUES(1,1,'t1','planned'),(1,1,'t2','planned');" | Out-Null
        & sqlite3 $db "INSERT INTO task_target(task_id,path,ownership) VALUES(1,'src/x.ts','owns'),(1,'src/x.ts','owns'),(2,'src/x.ts','owns');" | Out-Null
        $fp = Get-PhaseFirePlan $db 'p1' 0 @() @()
        @($fp.Collisions).Count | Should -Be 1
        ($fp.Collisions[0].Tasks | Sort-Object) -join ',' | Should -Be '1,2'
    }
    It 'Get-PhaseFireCommands: a task id missing from the name map throws (no null-identity provision)' {
        $tasks = @([pscustomobject]@{ Id = 1; Name = 't'; Owns = @('a.ts') })
        { Get-PhaseFireCommands -Tasks $tasks -NameMap @{ 99 = @{ Name = 'x'; Branch = 'y' } } -ProjectId 1 } | Should -Throw
    }
}

Describe 'Get-TaskName' {
    BeforeAll { . (Join-Path $PSScriptRoot 'hub-lib.ps1') }
    It 'builds task-<id>-<slug> from the task name' {
        Get-TaskName -Id 5 -Name 'Scaffold the Vite toolchain' | Should -Be 'task-5-scaffold-the-vite-toolchain'
    }
    It 'falls back to a stable stem when the name has no word characters' {
        Get-TaskName -Id 9 -Name '///' | Should -Be 'task-9-issue'
    }
}

Describe 'Save-TaskBundle (TASK.md)' {
    BeforeAll { . (Join-Path $PSScriptRoot 'hub-lib.ps1') }
    It 'writes TASK.md with the brief, owned + read paths, and project context' {
        $dest = Join-Path $TestDrive ("wt-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Force -Path $dest | Out-Null
        $detail = [pscustomobject]@{
            Id = 3; Name = 'render loop'; Track = 'complex'
            Brief = "Draw the grid.`nTick the snake."
            PhasePosition = 1; PhaseName = 'Scaffold'
            ProjectSlug = 'neon'; ProjectName = 'Neon Snake'; ProjectSynopsis = 'a playable game'
            Owns = @('src/render.ts', 'src/game.ts'); Reads = @('index.html')
        }
        $p = Save-TaskBundle -Dest $dest -Detail $detail
        Test-Path $p | Should -BeTrue
        $txt = Get-Content $p -Raw
        $txt | Should -Match 'Task #3: render loop'
        $txt | Should -Match 'slug `neon`'
        $txt | Should -Match 'Phase: 1 - Scaffold'
        $txt | Should -Match 'src/render\.ts'
        $txt | Should -Match 'index\.html'
        $txt | Should -Match 'Tick the snake'
    }
    It 'handles a task with no brief and no paths' {
        $dest = Join-Path $TestDrive ("wt2-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Force -Path $dest | Out-Null
        $detail = [pscustomobject]@{
            Id = 4; Name = 't'; Track = 'simple'; Brief = ''
            PhasePosition = 2; PhaseName = 'P'; ProjectSlug = 'p'; ProjectName = 'P'; ProjectSynopsis = ''
            Owns = @(); Reads = @()
        }
        $p = Save-TaskBundle -Dest $dest -Detail $detail
        (Get-Content $p -Raw) | Should -Match 'no brief recorded'
    }
}

Describe 'new-worktree.ps1 -Task (parse guard; execution is integration-only)' {
    It 'new-worktree.ps1 parses with no syntax errors after the -Task edits' {
        $p = $script:rc.Replace('review-coverage.ps1', 'new-worktree.ps1')
        $errs = $null
        [System.Management.Automation.Language.Parser]::ParseFile($p, [ref]$null, [ref]$errs) | Out-Null
        @($errs).Count | Should -Be 0
    }
    It 'declares a -Task parameter and a Get-TaskDetail call' {
        $p = $script:rc.Replace('review-coverage.ps1', 'new-worktree.ps1')
        $src = Get-Content $p -Raw
        $src | Should -Match '\[int\]\$Task'
        $src | Should -Match 'Get-TaskDetail'
    }
}

Describe 'fire-phase preview (read-only)' {
    BeforeAll {
        $script:fp = $PSCommandPath.Replace('review-coverage.Tests.ps1', 'fire-phase.ps1')
        function SeedFire($db, $projStatus = 'approved', $ph1 = 'gated') {
            & sqlite3 $db "INSERT INTO project(slug,name,status) VALUES('neon','Neon Snake','$projStatus');" | Out-Null
            & sqlite3 $db "INSERT INTO phase(project_id,position,name,status) VALUES(1,1,'Scaffold','$ph1');" | Out-Null
            & sqlite3 $db "INSERT INTO task(project_id,phase_id,name,status) VALUES(1,1,'toolchain','planned'),(1,1,'render loop','planned');" | Out-Null
            & sqlite3 $db "INSERT INTO task_target(task_id,path,ownership) VALUES(1,'package.json','owns'),(2,'src/render.ts','owns');" | Out-Null
        }
    }
    It 'previews the phase wave without provisioning or mutating the ledger' {
        $db = New-TempDb; SeedFire $db
        $sig = "SELECT (SELECT count(*) FROM worktree)||'/'||(SELECT count(*) FROM activity)||'/'||(SELECT count(*) FROM task WHERE status='in-progress');"
        $before = & sqlite3 $db $sig
        $out = (& $script:fp -Project 'neon' -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'fire-phase'
        $out | Should -Match 'neon'
        $out | Should -Match 'toolchain'
        $out | Should -Match 'render loop'
        $out | Should -Match 'task-1-toolchain'
        $out | Should -Match 'clear to fire'
        $out | Should -Match 'preview only'
        (& sqlite3 $db $sig) | Should -Be $before
    }
    It '-Only narrows the previewed wave' {
        $db = New-TempDb; SeedFire $db
        $out = (& $script:fp -Project 'neon' -Only 1 -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'toolchain'
        $out | Should -Not -Match 'render loop'
    }
    It 'shows an advisory collision when two tasks own the same path' {
        $db = New-TempDb; SeedFire $db
        & sqlite3 $db "UPDATE task_target SET path='src/shared.ts' WHERE task_id IN (1,2);" | Out-Null
        $out = (& $script:fp -Project 'neon' -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'collision'
        $out | Should -Match 'src/shared\.ts'
    }
    It 'shows the gate reason when the project is not approved' {
        $db = New-TempDb; SeedFire $db 'plan-gate'
        $out = (& $script:fp -Project 'neon' -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'not clear to fire'
        $out | Should -Match 'project status'
    }
    It 'throws for an unknown project' {
        $db = New-TempDb
        { & $script:fp -Project 'ghost' -DbPath $db 6>$null } | Should -Throw
    }
}

Describe 'fire-phase fire guards' {
    BeforeAll {
        $script:fp = $PSCommandPath.Replace('review-coverage.Tests.ps1', 'fire-phase.ps1')
        function SeedFireG($db, $projStatus = 'approved', $ph1 = 'gated') {
            & sqlite3 $db "INSERT INTO project(slug,name,status) VALUES('neon','Neon Snake','$projStatus');" | Out-Null
            & sqlite3 $db "INSERT INTO phase(project_id,position,name,status) VALUES(1,1,'Scaffold','$ph1');" | Out-Null
            & sqlite3 $db "INSERT INTO task(project_id,phase_id,name,status) VALUES(1,1,'toolchain','planned');" | Out-Null
            & sqlite3 $db "INSERT INTO task_target(task_id,path,ownership) VALUES(1,'package.json','owns');" | Out-Null
        }
    }
    It 'with -Yes on a phase with no fireable tasks: throws and provisions nothing' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO project(slug,name,status) VALUES('neon','Neon','approved');" | Out-Null
        & sqlite3 $db "INSERT INTO phase(project_id,position,name,status) VALUES(1,1,'Scaffold','gated');" | Out-Null
        { & $script:fp -Project 'neon' -Fire -Yes -DbPath $db 6>$null } | Should -Throw -ExpectedMessage '*nothing to fire*'
        (& sqlite3 $db "SELECT count(*) FROM worktree;") | Should -Be '0'
    }
    It 'with -Yes when the project is not approved: throws at the gate and provisions nothing' {
        $db = New-TempDb; SeedFireG $db 'plan-gate'
        { & $script:fp -Project 'neon' -Fire -Yes -DbPath $db 6>$null } | Should -Throw
        (& sqlite3 $db "SELECT count(*) FROM worktree;") | Should -Be '0'
        (& sqlite3 $db "SELECT status FROM phase WHERE position=1;") | Should -Be 'gated'
    }
    It 'without -Yes, -Fire provisions nothing and leaves the phase gated (unconfirmed fire refused in any host mode)' {
        $db = New-TempDb; SeedFireG $db
        # Host-agnostic: under -NonInteractive Read-Host throws (-> the non-interactive guard); interactively it
        # returns '' (-> graceful abort). Either way the invariant holds: nothing provisioned, phase untouched.
        try { & $script:fp -Project 'neon' -Fire -DbPath $db 6>$null } catch {}
        (& sqlite3 $db "SELECT count(*) FROM worktree;") | Should -Be '0'
        (& sqlite3 $db "SELECT status FROM phase WHERE position=1;") | Should -Be 'gated'
    }
    It 'with a collision and no -Force: throws and provisions nothing' {
        $db = New-TempDb; SeedFireG $db
        & sqlite3 $db "INSERT INTO task(project_id,phase_id,name,status) VALUES(1,1,'other','planned');" | Out-Null
        & sqlite3 $db "INSERT INTO task_target(task_id,path,ownership) VALUES(2,'package.json','owns');" | Out-Null
        { & $script:fp -Project 'neon' -Fire -Yes -DbPath $db 6>$null } | Should -Throw -ExpectedMessage '*collision*'
        (& sqlite3 $db "SELECT count(*) FROM worktree;") | Should -Be '0'
    }
}

Describe 'New-TaskSeedPrompt (project task-solver prompt, in hub-lib)' {
    BeforeAll { . (Join-Path $PSScriptRoot 'hub-lib.ps1') }
    It 'renders the task identity, owned files, ledger pointer, and PR rule' {
        $cmd = [pscustomobject]@{ Task = 7; TaskName = 'render loop'; Owns = @('src/render.ts', 'src/game.ts'); Name = 'task-7-render-loop'; Branch = 'feat/task-7-render-loop' }
        $proj = [pscustomobject]@{ Name = 'Neon Snake'; Slug = 'neon' }
        $p = New-TaskSeedPrompt $cmd $proj 2 'me/neon' 'C:\hub' 'main'
        $p | Should -Match '@WORKTREE.md'
        $p | Should -Match '@TASK.md'
        $p | Should -Match 'task-solver for TASK #7'
        $p | Should -Match 'src/render\.ts, src/game\.ts'
        $p | Should -Match 'task set -Id 7 -Status pr-open'
        $p | Should -Match 'base main'
        $p | Should -Match 'project plan -Slug neon'
    }
    It 'tells a task-solver to SKIP the necessity gate and add no Fixes line (ledger task, not an issue)' {
        $cmd = [pscustomobject]@{ Task = 3; TaskName = 't'; Owns = @('a.ts'); Name = 'task-3-t'; Branch = 'feat/task-3-t' }
        $proj = [pscustomobject]@{ Name = 'P'; Slug = 'p' }
        $p = New-TaskSeedPrompt $cmd $proj 1 'me/p' 'C:\hub' 'main'
        $p | Should -Match 'SKIP the stage-one'
        $p | Should -Match "no 'Fixes #'"
    }
    It 'falls back to (see TASK.md) when no owned paths are supplied' {
        $cmd = [pscustomobject]@{ Task = 1; TaskName = 't'; Owns = @(); Name = 'task-1-t'; Branch = 'feat/task-1-t' }
        $proj = [pscustomobject]@{ Name = 'P'; Slug = 'p' }
        (New-TaskSeedPrompt $cmd $proj 1 'me/p' 'C:\hub' 'main') | Should -Match 'see TASK.md'
    }
}

Describe 'New-PlannerSeedPrompt (gated planner prompt, in hub-lib)' {
    BeforeAll { . (Join-Path $PSScriptRoot 'hub-lib.ps1') }
    It 'renders identity, the necessity gate, ledger-staging commands (real M1 verbs), and the gate stop' {
        $p = New-PlannerSeedPrompt -Name 'Neon Snake game' -Slug 'neon-snake' -ProjectId '4' `
            -Folder 'planner-neon-snake' -Branch 'plan/neon-snake' -Repo 'me/neon' -Hub 'C:\hub'
        $p | Should -Match '@WORKTREE.md'
        $p | Should -Match 'PLANNER for project "Neon Snake game"'
        $p | Should -Match 'slug neon-snake'
        $p | Should -Match 'project id 4'
        $p | Should -Match 'hub-principal'          # default necessity persona
        $p | Should -Match 'project set-spec -Slug neon-snake -File'
        $p | Should -Match 'project set-plan -Slug neon-snake -File'
        $p | Should -Match 'phase add -Slug neon-snake -Position'
        $p | Should -Match 'task add -Phase'
        $p | Should -Match 'task target -Task .* -Targets'
        $p | Should -Match '-Status plan-gate'
        $p | Should -Match 'progress -Worktree planner-neon-snake -Status spec-gate'
        $p | Should -Match 'Begin\.'
    }
    It 'prepends the preamble when given and omits it when empty' {
        $withPre = New-PlannerSeedPrompt -Name 'P' -Slug 'p' -Folder 'planner-p' -Branch 'plan/p' -Hub 'C:\hub' -Preamble '/superpowers:using-superpowers'
        $withPre | Should -Match '/superpowers:using-superpowers'
        $noPre = New-PlannerSeedPrompt -Name 'P' -Slug 'p' -Folder 'planner-p' -Branch 'plan/p' -Hub 'C:\hub' -Preamble ''
        ($noPre -split "`n")[0].Trim() | Should -Be '@WORKTREE.md'
    }
    It 'accepts a custom persona' {
        $p = New-PlannerSeedPrompt -Name 'P' -Slug 'p' -Folder 'planner-p' -Branch 'plan/p' -Hub 'C:\hub' -Persona 'hub-architect'
        $p | Should -Match 'hub-architect'
    }
}

Describe 'new-project.ps1 preview + guards (read-only)' {
    BeforeAll { $script:np = $PSCommandPath.Replace('review-coverage.Tests.ps1', 'new-project.ps1') }
    It 'parses with no syntax errors' {
        $errs = $null
        [System.Management.Automation.Language.Parser]::ParseFile($script:np, [ref]$null, [ref]$errs) | Out-Null
        @($errs).Count | Should -Be 0
    }
    It '-DryRun prints the plan + planner prompt and creates no project row' {
        $db = New-TempDb
        $out = (& $script:np -Name 'Neon Snake game' -Intent 'ship a game' -DryRun -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'planner-neon-snake-game'
        $out | Should -Match 'plan/neon-snake-game'
        $out | Should -Match 'PLANNER for project'
        $out | Should -Match '@WORKTREE.md'
        $out | Should -Match 'project set-spec'
        $out | Should -Match 'task target .* -Targets'
        $out | Should -Match 'plan-gate'
        $out | Should -Match 'dry-run'
        (& sqlite3 $db "SELECT count(*) FROM project;") | Should -Be '0'
    }
    It '-NewRepo -DryRun previews the deployment stand-up (sibling hub) and creates nothing' {
        $db = New-TempDb
        $out = (& $script:np -Name 'Widgets App' -NewRepo 'ELesch/widgets' -DryRun -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'new-project -NewRepo'
        $out | Should -Match 'ELesch/widgets'
        $out | Should -Match 'widgets-hub'
        $out | Should -Match 'setup-hub\.ps1 -NewRepo'
        $out | Should -Match 'RepoKind new'
        $out | Should -Match 'dry-run'
        (& sqlite3 $db "SELECT count(*) FROM project;") | Should -Be '0'
    }
    It '-NewRepo -HubPath overrides the sibling deployment dir in the preview' {
        $db = New-TempDb
        $target = Join-Path $TestDrive 'custom-deploy'
        $out = (& $script:np -Name 'Widgets' -NewRepo 'ELesch/widgets' -HubPath $target -DryRun -DbPath $db 6>&1) -join "`n"
        $out | Should -Match ([regex]::Escape($target))
    }
    It '-NewRepo validates owner/name (a bad slug throws before any work)' {
        $db = New-TempDb
        { & $script:np -Name 'X' -NewRepo 'notaslug' -DryRun -DbPath $db 6>$null } | Should -Throw -ExpectedMessage '*owner/name*'
    }
    It '-Slug overrides the derived slug' {
        $db = New-TempDb
        $out = (& $script:np -Name 'Neon Snake game' -Slug 'snake' -DryRun -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'planner-snake'
        $out | Should -Not -Match 'planner-neon-snake-game'
    }
    It '-DryRun notes an existing slug without creating anything' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO project(slug,name) VALUES('neon-snake-game','old');" | Out-Null
        $out = (& $script:np -Name 'Neon Snake game' -DryRun -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'already exists'
        (& sqlite3 $db "SELECT count(*) FROM project;") | Should -Be '1'
    }
}

Describe 'new-project.ps1 create-path guards (real, non-dry-run)' {
    BeforeAll { $script:np = $PSCommandPath.Replace('review-coverage.Tests.ps1', 'new-project.ps1') }
    It 'refuses a duplicate slug on the real path and mutates nothing (throws before provisioning)' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO project(slug,name) VALUES('neon-snake-game','old');" | Out-Null
        $before = & sqlite3 $db "SELECT (SELECT count(*) FROM project)||'/'||(SELECT count(*) FROM worktree);"
        { & $script:np -Name 'Neon Snake game' -NoLaunch -DbPath $db 6>$null } | Should -Throw -ExpectedMessage '*already exists*'
        (& sqlite3 $db "SELECT (SELECT count(*) FROM project)||'/'||(SELECT count(*) FROM worktree);") | Should -Be $before
    }
    It 'declares the create + windowed-launch pieces (integration path)' {
        $src = Get-Content $script:np -Raw
        $src | Should -Match 'project new -Slug'
        $src | Should -Match 'New-PlannerSeedPrompt'
        $src | Should -Match 'register -Worktree \$folder -WType planner -Project'
        $src | Should -Match 'project set -Slug \$slug -Worktree \$folder'
        $src | Should -Match 'Start-Process'
        $src | Should -Match 'claude-launch\.ps1'
    }
    It '-NewRepo declares the deployment stand-up + inner re-dispatch (integration path)' {
        $src = Get-Content $script:np -Raw
        $src | Should -Match 'Resolve-NewRepoSpec'
        # #1 (review): capture $Source before dot-sourcing update-hub (whose param() block would else clobber it)
        $src | Should -Match '\$toolingSource = \$Source'
        $src | Should -Match 'Invoke-UpdateHub -Source \$toolingSource'
        $src | Should -Match "setup-hub\.ps1'\) -NewRepo"
        # #2 (review): judge bootstrap success by the deployment artifacts, not setup-hub's global doctor verdict
        $src | Should -Match '\$setupExit = \$LASTEXITCODE'
        $src | Should -Match 'did not produce a usable deployment'
        $src | Should -Match "RepoKind = 'new'"
        $src | Should -Match '@inner'
    }
}

Describe 'monitor project awareness' {
    It 'shows an Open projects section, the current phase, and the project slug on a worktree row' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'neon' -Name 'Neon Snake' | Out-Null
        & sqlite3 $db "INSERT INTO phase(project_id,position,name,status) VALUES(1,1,'Scaffold','gated');" | Out-Null
        # a 'done' project (id 2) EXCLUDED from the Open-projects list but linked to the worktree, so its slug can
        # appear ONLY via the worktree-row project column — isolating that column from the section.
        & sqlite3 $db "INSERT INTO project(slug,name,status) VALUES('archived-x','Archived','done');" | Out-Null
        # a 'done' project linked to nothing — must never appear anywhere.
        & sqlite3 $db "INSERT INTO project(slug,name,status) VALUES('done-one','Done One','done');" | Out-Null
        & $script:rc register -DbPath $db -Worktree 'task-1-x' -WType solver -Branch 'feat/task-1-x' -Project 2 | Out-Null
        $out = (& $script:rc monitor -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'Open projects'
        $out | Should -Match 'neon'          # the open project is listed in the section
        $out | Should -Match 'Scaffold'      # its current (gated) phase
        $out | Should -Match 'archived-x'    # ONLY reachable via the worktree-row project column (done -> not in the section)
        $out | Should -Not -Match 'done-one' # a done project linked to nothing never appears
    }
}

Describe 'Get-ImpactMetrics project/phase/task counts' {
    BeforeAll { . (Join-Path $PSScriptRoot 'ledger-lib.ps1') }
    It 'counts projects, phases, and tasks with their done/merged subsets' {
        $db = New-TempDb
        & sqlite3 $db "INSERT INTO project(slug,name,status) VALUES('a','A','done'),('b','B','in-progress');" | Out-Null
        & sqlite3 $db "INSERT INTO phase(project_id,position,name,status) VALUES(1,1,'p1','merged'),(1,2,'p2','done'),(2,1,'p3','gated');" | Out-Null
        & sqlite3 $db "INSERT INTO task(project_id,phase_id,name,status) VALUES(1,1,'t1','merged'),(1,1,'t2','merged'),(2,3,'t3','planned');" | Out-Null
        $m = Get-ImpactMetrics $db
        $m.ProjectsTotal | Should -Be 2
        $m.ProjectsDone  | Should -Be 1
        $m.PhasesTotal   | Should -Be 3
        $m.PhasesMerged  | Should -Be 2
        $m.TasksTotal    | Should -Be 3
        $m.TasksMerged   | Should -Be 2
    }
    It 'returns zeros on a fresh ledger with no projects' {
        $db = New-TempDb
        $m = Get-ImpactMetrics $db
        $m.ProjectsTotal | Should -Be 0
        $m.PhasesTotal   | Should -Be 0
        $m.TasksTotal    | Should -Be 0
    }
}

Describe 'impact + digest render project counts' {
    BeforeAll { $script:dig = $PSCommandPath.Replace('review-coverage.Tests.ps1','hub-digest.ps1') }
    It 'impact shows a PROJECTS band with phases-landed / tasks-merged rows' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'neon' -Name 'Neon' | Out-Null
        & sqlite3 $db "INSERT INTO phase(project_id,position,name,status) VALUES(1,1,'A','merged');" | Out-Null
        & sqlite3 $db "INSERT INTO task(project_id,phase_id,name,status) VALUES(1,1,'t','merged');" | Out-Null
        $out = (& $script:rc impact -DbPath $db 6>&1) -join "`n"
        $out | Should -Match 'PROJECTS'
        $out | Should -Match 'Phases landed'
        $out | Should -Match 'Tasks merged'
    }
    It 'the markdown digest gains a Projects line when a project exists' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'neon' -Name 'Neon' | Out-Null
        & sqlite3 $db "INSERT INTO phase(project_id,position,name,status) VALUES(1,1,'A','merged');" | Out-Null
        & sqlite3 $db "INSERT INTO task(project_id,phase_id,name,status) VALUES(1,1,'t','merged');" | Out-Null
        $out = (& $script:dig -Database $db -Repo 'acme/widgets' -Markdown) -join "`n"
        $out | Should -Match 'Projects: \*\*1\*\* total'
        $out | Should -Match 'phases landed'
    }
    It 'the markdown digest omits the Projects line when there are no projects' {
        $db = New-TempDb
        $out = (& $script:dig -Database $db -Repo 'acme/widgets' -Markdown) -join "`n"
        $out | Should -Not -Match 'Projects: \*\*'
    }
}

Describe 'ledger-to-html project section' {
    BeforeAll { $script:l2h = $PSCommandPath.Replace('review-coverage.Tests.ps1','ledger-to-html.ps1') }
    It 'embeds an open-projects dataset, declares the worktrees project column, and links a worktree to its project slug' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'neon' -Name 'Neon Snake' | Out-Null
        & sqlite3 $db "INSERT INTO phase(project_id,position,name,status) VALUES(1,1,'Scaffold','merged');" | Out-Null
        & sqlite3 $db "INSERT INTO task(project_id,phase_id,name,status) VALUES(1,1,'t','merged');" | Out-Null
        & sqlite3 $db "INSERT INTO worktree(name,wtype,status,project) VALUES('planner-neon','planner','working',1);" | Out-Null
        $html = Join-Path $TestDrive 'proj-dash.html'
        & $script:l2h -Database $db -Out $html -Repo 'acme/widgets' -NoOpen | Out-Null
        $txt = Get-Content $html -Raw
        $txt | Should -Match '"projects"\s*:'
        $txt | Should -Match 'Neon Snake'
        $txt | Should -Match "\{k:'project'"
        $txt | Should -Match '"project"\s*:\s*"neon"'
    }
}

Describe 'ledger-explorer project entity' {
    BeforeAll { $script:expl = $PSCommandPath.Replace('review-coverage.Tests.ps1','ledger-explorer.ps1') }
    It 'embeds project/phase/task/task_target data, wires the entity, and links a worktree to its project' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'neon' -Name 'Neon Snake' | Out-Null
        & sqlite3 $db "INSERT INTO phase(project_id,position,name,status) VALUES(1,1,'Scaffold','gated');" | Out-Null
        & sqlite3 $db "INSERT INTO task(project_id,phase_id,name,status,worktree) VALUES(1,1,'toolchain','pr-open','task-1-toolchain');" | Out-Null
        & sqlite3 $db "INSERT INTO task_target(task_id,path,ownership) VALUES(1,'package.json','owns');" | Out-Null
        & sqlite3 $db "INSERT INTO worktree(name,wtype,status,project) VALUES('task-1-toolchain','solver','pr-open',1);" | Out-Null
        $html = Join-Path $TestDrive 'expl-proj.html'
        & $script:expl -Database $db -Out $html -Repo 'acme/widgets' -NoOpen | Out-Null
        $txt = Get-Content $html -Raw
        $txt | Should -Match '"projects"\s*:'
        $txt | Should -Match '"phases"\s*:'
        $txt | Should -Match '"tasks"\s*:'
        $txt | Should -Match '"task_targets"\s*:'
        $txt | Should -Match 'Neon Snake'
        $txt | Should -Match "'projects'"
        $txt | Should -Match 'DETAIL\.project|project\(r\)'
        $txt | Should -Match '"project"\s*:\s*"?1'
        # the whole embedded explorer <script> must be valid JS: the generator only string-substitutes,
        # so a syntax error in any renderer (e.g. DETAIL.project) would otherwise ship silently.
        if (Get-Command node -ErrorAction SilentlyContinue) {
            $js = [regex]::Match($txt, '(?s)<script>(.*?)</script>').Groups[1].Value
            $jsFile = Join-Path $TestDrive 'expl-script.js'
            [System.IO.File]::WriteAllText($jsFile, $js, (New-Object System.Text.UTF8Encoding($false)))
            & node --check $jsFile 2>&1 | Out-Null
            $LASTEXITCODE | Should -Be 0 -Because 'the embedded explorer <script> must parse as valid JavaScript'
        } else {
            Write-Warning 'node not found; skipped embedded-script syntax check'
        }
    }
}

Describe 'ledger-explorer project journey + spec/plan markdown' {
    BeforeAll { $script:expl = $PSCommandPath.Replace('review-coverage.Tests.ps1','ledger-explorer.ps1') }
    It 'embeds the spec payload + journey/mdLite renderers and (in node) renders markdown headings/bold/lists' {
        $db = New-TempDb
        & $script:rc project new -DbPath $db -Slug 'neon' -Name 'Neon Snake' | Out-Null
        & sqlite3 $db "INSERT INTO phase(project_id,position,name,status) VALUES(1,1,'Scaffold','gated'),(1,2,'Play','pending');" | Out-Null
        $f = Join-Path $TestDrive 'spec.md'
        Set-Content -Path $f -Value "# Goal`n`nShip **it**.`n- one`n- two"
        & $script:rc project set-spec -DbPath $db -Slug 'neon' -File $f | Out-Null
        $html = Join-Path $TestDrive 'expl-md.html'
        & $script:expl -Database $db -Out $html -Repo 'acme/widgets' -NoOpen | Out-Null
        $txt = Get-Content $html -Raw
        $txt | Should -Match 'Phase journey'
        $txt | Should -Match 'function mdLite'
        $txt | Should -Match '# Goal'

        if (Get-Command node -ErrorAction SilentlyContinue) {
            $js = [regex]::Match($txt, '(?s)<script>(.*?)</script>').Groups[1].Value
            $s = $js.IndexOf('/* __MDLITE_START__ */'); $e = $js.IndexOf('/* __MDLITE_END__ */')
            $s | Should -BeGreaterThan 0 -Because 'the mdLite start marker must exist'
            $e | Should -BeGreaterThan $s -Because 'the mdLite end marker must follow the start'
            $fn = $js.Substring($s, $e - $s)
            $harness = $fn + "`nconsole.log(mdLite('# Goal\n\nShip **it**.\n- one\n- two'));"
            $jsFile = Join-Path $TestDrive 'md-harness.js'
            [System.IO.File]::WriteAllText($jsFile, $harness, (New-Object System.Text.UTF8Encoding($false)))
            $out = (& node $jsFile 2>&1) -join "`n"
            $LASTEXITCODE | Should -Be 0 -Because "node should evaluate mdLite: $out"
            $out | Should -Match '<h1>Goal</h1>'
            $out | Should -Match '<b>it</b>'
            $out | Should -Match '<li>one</li>'
            $out | Should -Match '<li>two</li>'
        } else {
            Write-Warning 'node not found; skipped mdLite behavioral render (spec payload + renderer presence still asserted)'
        }
    }
}
