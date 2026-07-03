# Pre-PR Output-Review Gate — Design Spec

**Status:** approved design (conversation output) — ready for an implementation plan.

## Problem

Every review surface in the hub today sits on the **front end** of the work. Recon *discovers*; the fan-out
`verify` step asks "is this finding still real?"; issue `record-review` maps owned paths + severity for
overlap-aware scheduling; the stage-one **product-necessity** gate (`§6a`) asks "is this worth building?";
the complex `SPEC.md`/`PLAN.md` gate reviews the *plan*. All of these judge **inputs** to the work — the
finding, the issue, the plan, the necessity.

Nothing independently reviews the **output**: the code the solver actually writes. Between "solver says
done, PR open" and "the human merges," the only machine judgment is CI (`statusCheckRollup`) + mergeability —
and CI only runs *the tests the solver itself chose to write*. There is no independent check that the diff is
correct, that it covers the edge cases, that the tests are meaningful, or that the fix actually resolves the
issue's symptom rather than merely compiling. `<verifyCmd>` (typecheck + lint) proves the code is
*well-formed*, not that it *works*.

The result: the hub's most consequential human checkpoint — merge — has **no machine pre-filter on
correctness**. A solver that misreads the root cause, papers over a symptom, or writes a tautological test
sails straight to the human with a clean-looking completion report. The whole review architecture is
front-loaded; the back half is a single unaided human read of the diff.

## Goal

Give the hub a mandatory **pre-PR output-review gate** — the back-end mirror of the stage-one necessity gate
— that runs in every solver worktree after implementation + `<verifyCmd>`, before the PR is opened. It
proves the work is *correct* before a human sees it, bundling the three highest-value back-end checks into
one coherent gate:

1. **Behavioral verification** — the solver proves the fix actually resolves the issue's symptom (ideally a
   test that *fails without* the fix and *passes with* it), not merely that it typechecks.
2. **Independent code review** — a fresh, read-only `hub-reviewer` subagent reviews the *diff* adversarially
   (correctness, security, maintainability, test-adequacy). "Independent" = a subagent that did **not** write
   the code, prompted to find problems — not the solver re-reading its own reasoning.
3. **Acceptance-criteria conformance** — the same independent reviewer confirms the diff satisfies **each**
   acceptance criterion in the issue/`SPEC.md`, item by item.

The gate is **autonomous**: it writes evidence to the PR + completion report + ledger and lets the solver fix
what it surfaces, but it **adds no new human checkpoint** — the human still decides at merge, now with a
machine pre-filter in front of them. Decisions are recorded in the existing `consult` ledger
(`area='code-review'`) so reviewer-vs-outcome misses become a refinement signal, exactly as for the experts.

## Non-goals (YAGNI)

- **Not** a fan-out of N reviewers per PR. **One** `hub-reviewer` pass per PR, with an "Also consult" line to
  pull in an existing specialist (`hub-security`/`hub-data`) only when a change genuinely needs that depth.
  A per-PR panel would multiply token cost for marginal gain.
- **Not** a new human checkpoint. The gate is autonomous and preserves the hub's **two-checkpoint invariant**
  (issue-approval + merge). It can *surface* to the user like any blocker, but it does not gate the pipeline
  on a human by default.
- **Not** a replacement for CI or `<verifyCmd>`. Typecheck/lint/CI stay exactly as they are — they are the
  cheap well-formedness gate; this adds the *correctness* judgment they can't give.
- **Not** a discovery role. `hub-reviewer` reviews **only the diff it is given** for the issue at hand; it
  does not sweep the codebase for unrelated problems (that is recon's job). Genuinely out-of-scope problems it
  notices become `§5` recommended follow-ups, never scope-creep on this PR.
- **Not** a new schema. Recording reuses the existing `consult` verb (`area='code-review'`) — no
  `review-coverage.ps1` migration, so existing hubs need no `init` re-run.
- **Not** a self-attestation checkbox. The reviewer is a *separate* subagent so the review is independent; a
  solver marking its own diff "reviewed ✅" would recreate the exact gap this closes.
- **Not** binding beyond honesty. A confirmed defect must be fixed or **surfaced** (never hidden — `§1`); but
  when the environment genuinely can't run the behavioral proof (no `.env`/live infra, `§9`), the gate says so
  plainly and falls back to the strongest available proof rather than faking a pass.

## Constraints (these shape the design)

- **Headless Claude is banned** (Critical rule #7 — bills outside the subscription). `hub-reviewer` MUST be
  an in-process `Agent`/subagent call inside the worktree's own interactive session, never `claude --print`.
  This is exactly how `WORKTREE.md` `§6`/`§6a` already consult experts.
- **Worktree subagent file-resolution bug:** subagents spawned inside a git worktree can resolve file reads
  to the *main* repo root rather than the worktree CWD (Claude Code #31546/#44557). So the design does **not**
  depend on the reviewer running `git diff` or reliably reading the worktree's files. The solver's **main
  session** — which has the diff in hand — **curates the evidence** (the unified diff, the issue + acceptance
  criteria, relevant surrounding code) *into* the reviewer prompt. The reviewer has `Read/Grep/Glob` as a
  fallback but reasons primarily about the provided diff. Same resolution the expert channel already uses.
- **Read-only reviewer:** `hub-reviewer` has `tools: Read, Grep, Glob` only — it reviews, never edits code or
  writes the ledger. The solver applies the fixes and records the consult (same fence as every `hub-*` agent).
- **Per-worktree provisioning is established:** `new-worktree.ps1`/`spawn-child.ps1` already copy
  `<hub>/.claude/agents/hub-*.md` into each worktree and git-exclude them via the `hub-*` glob, so a new
  `hub-reviewer.md` is provisioned automatically with **no script change**.

## Architecture overview

Six units, each independently understandable/testable:

| # | Unit | Responsibility | Interface |
|---|------|----------------|-----------|
| 1 | Reviewer agent definition | The adversarial diff-review lens | `.claude/agents/hub-reviewer.md` (frontmatter + system prompt) |
| 2 | Provisioning | Get the reviewer into each worktree session | **none** — existing `hub-*` copy/exclude already covers it |
| 3 | Pre-PR gate | *When* + *how* a worktree reviews its output before the PR | `WORKTREE.md` new `§6b` + workflow-step wiring (`§2`/`§2a`/`§3`) |
| 4 | Recording + evidence | Queryable review log; evidence on the PR | reuse `consult` verb (`area='code-review'`); completion report rows + PR `## Pre-PR review` |
| 5 | Orchestrator awareness | Seed prompts name the gate; merge factors it in | `CLAUDE.md` seed-prompt standards + merge runbook |
| 6 | Refinement loop | Sharpen the reviewer from misses | `CLAUDE.md` (reuse the consult improvement loop, `area='code-review'`) |

## 1. Reviewer agent definition

One Markdown agent at `.claude/agents/hub-reviewer.md` (committed, versioned), namespaced `hub-` so it never
collides with agents the target app ships and so the existing `hub-*` provisioning glob picks it up.

Frontmatter matches the existing experts (`tools: Read, Grep, Glob` · `model: opus`). System-prompt shape:
*you are a senior reviewer examining ONE diff for ONE issue; the worktree gives you the unified diff, the
issue + its acceptance criteria, and relevant context — reason about what you are given; be adversarial,
your job is to find what's wrong before a human does.* It weighs correctness (does it fix the real root
cause; edge cases; error paths), security (the `hub-security` concerns, briefly), maintainability (fit with
repo conventions; needless complexity), and **test adequacy** (do the tests actually exercise the fix, or are
they tautological / absent). It returns a fixed structure:

- **Correctness:** the defects that would produce wrong behavior — each as `file:line — problem — why it's
  wrong`, ranked; or "none found."
- **Acceptance criteria:** each criterion → `met | not-met | unclear`, with the evidence in the diff.
- **Tests:** do they genuinely cover the fix (a test that would fail without it)? gaps?
- **Other:** security / maintainability / convention notes worth raising (kept proportionate).
- **Verdict:** `ship` (no blocking issues) | `fix-first` (blocking defects listed above) | `needs-human`
  (a judgment call the human should make), one-line rationale.
- **Also consult:** `hub-security` / `hub-data` / etc. if a change needs that depth, or "none."

It must be **honest about uncertainty** and must not invent problems to look thorough — "none found" is a
valid, valuable answer.

## 2. Provisioning

**No change.** `new-worktree.ps1`/`spawn-child.ps1` already `Copy-HubExperts` (`<hub>/.claude/agents/hub-*.md`)
and `Add-HubExclude /.claude/agents/hub-*.md`. `hub-reviewer.md` matches that glob, so it is copied +
git-excluded automatically. (A test asserts it is among the copied files.)

## 3. Pre-PR gate (`WORKTREE.md`)

A new **mandatory gate** runs in **both** tracks, after implementation + `<verifyCmd>` + the solver's own
tests, **before** the PR is opened. It is distinct from `§6a` (necessity, *before* code) — this is
correctness, *after* code.

**The flow:**
1. The solver finishes implementing and passes `<verifyCmd>` (typecheck + lint) and its own tests.
2. **Behavioral proof (solver does this — it has the repro):** demonstrate the fix resolves the symptom.
   Gold standard = a test that fails on the pre-fix code and passes on the post-fix code. Where live infra is
   required and absent (`§9`), say so plainly and fall back to the strongest available proof (unit test with
   mocked externals); never fake a pass.
3. **Independent review (fresh `hub-reviewer` subagent):** dispatch it in-process, **curating in** the
   unified diff (`git diff <base>...HEAD`), the issue + its acceptance criteria, and any context it needs.
   It returns correctness defects, per-criterion conformance, test-adequacy, and a verdict.
4. **Act on the review:**
   - **`ship`** → proceed to open the PR.
   - **`fix-first`** → fix the blocking defects (in scope), re-run `<verifyCmd>` + the behavioral proof, and
     **re-review if the change was material**. Treat the review with rigor: verify each claim before acting —
     don't blindly comply with a wrong critique, don't blindly dismiss a right one.
   - **`needs-human`** → surface the judgment call to the user before opening the PR (status `spec-gate`).
   - Any genuinely **out-of-scope** problem the reviewer flags → a `§5` recommended follow-up, not scope-creep.
5. **Record it** and put the evidence on the PR (see Unit 4).

**Complex track:** the gate runs once over the **assembled** branch (after child PRs are merged into the
parent), before the single PR to `<defaultBranch>`. **Grouped waves (`§2a`):** one review over the combined
diff, confirming **each member's** acceptance criteria.

`hub-reviewer` is also added to the `§6` expert roster (a consultable read-only advisor), with a pointer that
its **mandatory** use is this `§6b` gate.

## 4. Recording + evidence (reuse `consult`)

**No schema change.** Each pre-PR review is recorded with the existing `consult` verb:
```powershell
& <hub>\review-coverage.ps1 consult -Worktree <FOLDER> -Expert hub-reviewer -Area code-review `
    -Issue <N> -Question 'Pre-PR review of the diff for #<N>' `
    -Advice '<verdict: ship|fix-first|needs-human · N defects · acceptance K/K · test-adequacy>' `
    -Decision '<resolved M defects + re-verified | opened PR on ship | gated → user>' `
    -Followed <yes|partial|overridden> -Rationale '<why, esp. if you overrode a reviewer call>'
```
- `area='code-review'` makes these consults filterable for the refinement loop + reporting.
- The **review verdict** lives in `-Advice`; the **action taken** in `-Decision`; **agreement** in `-Followed`
  (`overridden` + rationale = the reviewer-was-wrong-or-ignored signal).
- **Evidence on the PR:** a `## Pre-PR review` section in the PR body (behavioral proof + reviewer verdict +
  acceptance-criteria checklist) so the human merges informed — the same way `## Design decisions` carries the
  consult rationale.
- **Completion report (`§4`):** two new rows — `Behavioral proof` and `Code review` (the latter folds in the
  acceptance-criteria tally). `format-report.ps1` needs no change (it renders arbitrary rows).

## 5. Orchestrator awareness (`CLAUDE.md`)

- **Seed-prompt standards:** a short "Pre-PR output-review gate (stage two)" paragraph (mirroring the
  stage-one routing block) tells the orchestrator every solver runs `§6b`; both canonical seed prompts
  (simple + grouped + complex) gain a one-line pre-PR-gate instruction.
- **Merge runbook:** the PR now carries the `## Pre-PR review` evidence; the merge report gains a `Pre-PR
  gate` row, and the human's merge decision factors it in. (Still a human decision — the gate informs, it
  doesn't auto-merge.)

## 6. Refinement loop (`CLAUDE.md`)

Reuse the **existing consult improvement loop** — no new machinery. `area='code-review'` consults appear in
the per-merge sweep alongside the others. The high-value signal: a review that returned `ship` but the PR
**later needed fixes** in review/merge (a reviewer *miss*), or an `overridden` verdict. Periodically query
`consult WHERE area='code-review'` — verdict distribution, misses, override rate — and sharpen the
`hub-reviewer` system prompt. Structured so it's a query, not archaeology.

## Error handling / edge cases

- **No `hub-reviewer.md` present** (old worktree / provisioning skipped): the gate degrades to the solver
  doing a careful self-review of its own diff against the issue + acceptance criteria and *saying so* in the
  report ("independent reviewer unavailable — self-reviewed"), rather than blocking — same fallback as `§6`.
- **Reviewer can't see the code** (file-resolution bug): the solver has already curated the diff into the
  prompt, so the review proceeds on the pasted diff; the reviewer notes any place it needed more context.
- **Reviewer and solver disagree:** the solver applies review-with-rigor — verify the claim against the code,
  act only if it's real, and record an `overridden` consult with rationale when it declines a critique.
- **Behavioral proof genuinely impossible here** (needs live infra, `§9`): report `⚠️` with the reason and the
  fallback proof used; never a fake `✅`.
- **`needs-human` verdict:** surface to the user (status `spec-gate`) before the PR — do not silently proceed.
- **App ships its own `.claude/agents/`:** `hub-` namespacing + copy-only-`hub-*` guarantees no clobber.

## Testing

- **Structural (`hub-reviewer-agent.Tests.ps1`):** `hub-reviewer.md` exists; read-only frontmatter
  (`name`/`tools: Read, Grep, Glob`/`model: opus`/`description`); the required output sections
  (Correctness / Acceptance criteria / Tests / Verdict / Also consult); matches the `hub-*.md` provisioning glob.
- **Recording convention (`review-coverage.Tests.ps1` append):** a `consult` row with `expert='hub-reviewer'`
  and `area='code-review'` round-trips (asserts the convention — the verb already supports it, no new code).
- **Reviewer prompt** is judgment, not unit-tested — validated by use + the refinement loop.
- **`WORKTREE.md`/`CLAUDE.md`** changes are doc edits — covered by review, not unit tests.

## Rollout

- Add `.claude/agents/hub-reviewer.md` + the `WORKTREE.md`/`CLAUDE.md` edits + the two test files. **No
  `review-coverage.ps1` schema migration** (recording reuses `consult`), so existing hubs need no `init`
  re-run. `update-hub.ps1` overlays the new tracked files onto each deployment.
- Existing worktrees don't get the reviewer retroactively (only newly-provisioned ones do) — acceptable; the
  gate is a per-session behavior.

## Open questions / future

- A structured `review` table (verdict / defect-count / criteria-met columns) if querying `code-review`
  outcomes by free-text `advice` proves too weak for the refinement loop.
- An orchestrator-side **second** independent review at merge for high-risk PRs (security-labeled, large
  diffs), on top of the worktree's gate — deferred until the worktree gate proves insufficient.
- A distinct `progress -Status reviewing` value for finer monitor granularity (free-text today; the consult
  row already surfaces the review in `monitor`).
- Outcome-linking: correlate `ship` reviews with PRs that later needed fixes to measure reviewer quality over
  time (the miss rate).
