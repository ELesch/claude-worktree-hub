# Pre-PR Output-Review Gate — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a mandatory worktree **stage-two pre-PR output-review gate** so every solver proves its fix
*works* and gets an *independent* code review of its diff before opening the PR — giving the merge checkpoint
a machine pre-filter on correctness it never had.

**Architecture:** One read-only `hub-reviewer` advisor agent (provisioned into every worktree by the existing
`hub-*` copy glob — no script change). `WORKTREE.md` gains a `§6b` gate run via the existing in-process
consult mechanism; the review is recorded with the existing `consult` verb (`area='code-review'`), so the
existing consult **refinement loop** captures reviewer misses/overrides. All recording reuses existing
verbs/schema — **no migration**. Spec: `docs/superpowers/specs/2026-07-03-output-review-gate-design.md`.

**Tech Stack:** Markdown agent definition (`.claude/agents/hub-reviewer.md`), PowerShell helpers, Pester v5
tests, SQLite ledger (`.review/coverage.db`).

**Pester on this machine** (standard install path is broken — module saved elsewhere):
```powershell
Import-Module C:\mydev\pester-modules\Pester\5.7.1\Pester.psd1 -Force
Invoke-Pester -Path .\<file>.Tests.ps1 -Output Detailed
```

**Branch:** `feature/output-review-gate`.

---

### Task 1: The `hub-reviewer` agent (+ structural test)

- [x] **Step 1: Write the failing structural test** — `hub-reviewer-agent.Tests.ps1`: asserts the file exists,
  read-only frontmatter (`name`/`tools: Read, Grep, Glob`/`model: opus`/`description`), the required output
  sections (Correctness / Acceptance criteria / Tests / Verdict / Also consult), the `ship|fix-first|needs-human`
  verdict vocabulary, independence (`diff` + `did not write|independent` + `never edit code`), and that it matches
  the `hub-*.md` provisioning glob.
- [x] **Step 2: Create `.claude/agents/hub-reviewer.md`** — the adversarial, read-only diff reviewer that also
  confirms each acceptance criterion; returns the fixed structure + verdict.
- [x] **Step 3: Run the test to green.**

### Task 2: Recording-convention guard test

The `consult` verb already accepts arbitrary `-Expert`/`-Area`, so no script change is needed. Lock in the
`code-review` convention (the refinement loop queries it) against a future allow-list regression.

- [x] Append `Describe 'code-review consult convention'` to `review-coverage.Tests.ps1` — a `hub-reviewer` /
  `area=code-review` consult round-trips (`ship` and `fix-first` cases). Passes on first run.

### Task 3: `WORKTREE.md` — the `§6b` gate

- [x] Add `### 6b. Independent code review — the stage-two pre-PR gate` after `§6a` (no top-level renumber, so
  every `(§N)` cross-ref stays valid): the two parts (behavioral proof by the solver; independent `hub-reviewer`
  review of the curated diff), the verdict-branching (`ship`/`fix-first`/`needs-human`), the `consult` record,
  and the PR `## Pre-PR review` evidence.
- [x] Wire the gate as the new step 6 in the simple track (`§2`, renumber 6→7/7→8/8→9) and complex track (`§3`,
  split old step 6 into gate + PR).
- [x] Add a grouped-wave delta (`§2a`): one review over the combined diff, per-member acceptance criteria.
- [x] Add `hub-reviewer` to the `§6` expert roster with the `§6b` pointer.
- [x] Add `Behavioral proof` + `Code review` rows to the `§4` completion report.
- [x] Add the `consult -Expert hub-reviewer -Area code-review` line to `§8` ledger recording.

### Task 4: `CLAUDE.md` — orchestrator awareness

- [x] Add the "Pre-PR output-review gate (stage two)" paragraph to the seed-prompt standards.
- [x] Add the one-line pre-PR-gate reminder to the simple, grouped-wave, and complex canonical seed prompts,
  and the two report rows to the complex prompt's completion-report block.
- [x] Merge runbook: add the `Pre-PR gate` merge-report row + the note that the PR's `## Pre-PR review` feeds
  the merge decision.
- [x] Extend the improvement loop to mine `area='code-review'` consults (reviewer misses/overrides).
- [x] Note in the `consult` schema description that the pre-PR code review is recorded there
  (`expert='hub-reviewer'`, `area='code-review'`).

### Task 5: Full verification + PR

- [ ] **Full Pester suite green** (`Invoke-Pester -Path . -Output Detailed`) — new `hub-reviewer-agent.Tests.ps1`
  + the appended `review-coverage.Tests.ps1` block + all pre-existing tests.
- [ ] **Spec-coverage check** — each spec unit maps to a task: agent (T1) · provisioning-no-change + glob
  assertion (T1 test) · `§6b` gate + report rows (T3) · recording reuse (T2) · orchestrator awareness (T4) ·
  refinement loop (T4).
- [ ] **Push + open the PR** to `main` (leave for the user's review — do not merge).

---

## Notes / out of scope (do not implement)

- **No `review-coverage.ps1` change** — recording reuses `consult`/`progress`; no schema migration.
- **No per-PR reviewer fan-out** — one `hub-reviewer` pass; it routes to `hub-security`/`hub-data` via
  "Also consult" only when a change needs that depth.
- **No structured `review` table** in v1 — free-text `advice` + `area='code-review'` + `followed` suffice for
  the refinement query (spec "Open questions").
- **No new human checkpoint** — the gate is autonomous; the two-checkpoint invariant (issue-approval + merge)
  is preserved.
