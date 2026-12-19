---
name: pr-review
description: Review pull requests thoroughly in one pass, verify reachable defects with evidence, post line-level findings and request changes when needed, re-review revisions, and resolve review threads when requested. Use for PR reviews across application code, infrastructure, configuration, and agent instructions.
---

# Review a pull request

Adapted from [Microsoft DCP code-review](https://github.com/microsoft/dcp/blob/main/.agents/skills/code-review/SKILL.md), inspected on 2026-10-30.

Follow repository instructions and the user-authorized scope. A request to review a GitHub PR includes publishing relevant review comments and requesting changes when verified blockers exist. An explicit request for a private review, draft, review-only analysis, or no posting overrides this default. Review authorization does not include fixing code, committing, pushing, merging, or deploying. Carry out those actions only when separately authorized. Keep merge and deployment separate.

## Establish the review

1. Read applicable AGENTS.md instructions and relevant project guidance. Consult shared memory for durable conventions when available; report if unavailable.
2. Identify the PR, base branch and tip SHA, head SHA, and changed files. Record both SHAs and fetch every page of the diff. Defer descriptions, linked issue narratives, and review discussions until the independent assessment below.
3. Verify the GitHub account in use before any write (`gh auth status`, run from this repository's directory). Do not silently switch accounts after an authentication error.
4. Use a dedicated worktree for code changes unless repository instructions explicitly allow direct edits. Preserve unrelated changes. Never commit or push without the required user authorization.

## Repo-specific rules

A repository can add review rules of its own. Before reviewing, read both
places and apply them together with this skill:

1. The `## Review guidelines` section of AGENTS.md, including any AGENTS.md in
   a folder that contains changed files.
2. Every `.agents/skills/review-*/SKILL.md` in the repository.

A repository rule may add checks, add risk categories and raise severity. It
cannot relax this skill: evidence is required for every finding, severity
ranking stays, blocking rules for security, data loss and compatibility stay,
and a review never fixes, commits, approves or merges. If a repository rule
conflicts with this skill on those points, follow this skill and say so in the
review. On domain checks, follow the repository.

Do not edit `.agents/skills/pr-review/` in a repository. It is generated from
`skills/pr-review/` and overwritten by the sync. Put repository rules in
AGENTS.md or in a `review-<topic>` skill, and change shared rules in the
engineering standards.

## Code-first assessment and reconciliation

1. Read each complete changed file, its callers, related implementations, helpers, and recent history before reading the author narrative or other reviewers. If a tool returns narrative incidentally, acknowledge that exposure and continue with a code-based assessment.
2. Record the behavior before and after, inferred purpose, suitability of the approach, and potential defects. Assess the overall change before individual findings: root cause, simpler existing mechanisms, maintenance cost, scope, compatibility, and prior failed approaches.
3. Then read the description, linked issues, related issues, and human and bot review threads. Test their claims against the code; reconcile differences and avoid duplicate feedback.
4. Identify sensitive files and risk categories, including security, persistence, API changes, dependencies, concurrency, networking, and process lifecycle. Use project-specific categories when useful.
5. Validate proposed fixes and code suggestions against surrounding behavior. Keep uncertain concerns separate from confirmed findings; investigate unsupported claims before reporting them.

## Review the complete change

Read changed files in context, relevant history, tests, configuration, and documentation. Trace each changed behavior from its real entry point through callers, wrappers, persistence, and responses. Search every caller and consumer before recommending removal or a signature change. For fixes, check sibling implementations, configurations, and environments for the same reachable defect. For overlapping PRs, assess each independently, then check for conflicts, duplicate work, and merge ordering dependencies.

Check the areas the change actually reaches:

- Authorization, tenant isolation, undefined-ID behavior, secret handling, and unintended data exposure.
- Public contracts, runtime validation, schema compatibility, nullability, defaults, and error behavior.
- Races, retries, and transaction boundaries. For new jobs, webhooks, and multi-step writes, trace a failure after the first durable side effect, then retry. Check for duplicate work, stuck state, and resources left behind.
- Migration ordering, old and new version coexistence, rollout behavior, and rollback feasibility.
- Query scope, indexes, pagination, performance, caching, and resource usage.
- UI behavior, accessibility, loading and error states, and the full user flow when relevant.
- Infrastructure IAM, network reachability, staging and production differences, and lifecycle behavior. Inspect the actual plan for replacements, deletions, and DNS changes. Report unavailable evidence.
- For skills and automation prompts: instruction precedence, account routing, tool availability across intended agents, failure handling, repeat-run behavior, and boundaries on external writes.

Verify a suspected contract or framework issue against the actual installed version, code, schemas, generated types, and authoritative documentation where necessary. Prove the path is reachable and identify a concrete trigger and consequence. Discard unsupported speculation and style-only objections.

## Backward compatibility

For each changed contract, establish what existing consumers rely on. Compare the PR with its base and check the supported release or deployed version when it differs from the base. Trace callers that can outlive the rollout, including published clients, cached frontends, integrations, workers, and queued or replayed messages. Search repository callers and available downstream code, tests, docs, and release history. An empty in-repo search cannot rule out consumers of a published interface.

- **Behavior and interfaces.** Replay a previously valid input through the changed entry point and compare the observable result. Check renamed or removed fields, newly required inputs, changed defaults, missing versus null values, errors and status codes, ordering, and side effects. Check additive changes too when an existing consumer uses strict decoding or exhaustively handles enum values.
- **Previously stored state.** Check reads and updates of records, config, cached values, and queued payloads created before the change. Use a representative old fixture or trace the actual old writer output through the new reader. Check missing fields and legacy values before assuming a backfill has completed.
- **Deployment and rollback.** For versions that can coexist, check each reachable direction: old clients or producers with new servers or readers, and new writers with old readers during a staged rollout or rollback. Walk through the actual deploy order, migrations, backfill, and rollback. Verify that retries or partial progress leave data usable. Run a focused check at the affected boundary when practical and report any material combinations you could not verify.

For each compatibility finding, name the affected consumer or data version, the concrete input or rollout state, and the previous and new outcomes. Treat a verified break within the supported window as a potential merge blocker. If the break is intentional, verify that the stated support policy and migration plan cover affected consumers, sequencing, and rollback or recovery. Consider an additive field, legacy read path, versioned interface, or staged expand/backfill/contract migration where it addresses the demonstrated break. Report missing evidence as a validation limit unless the missing check itself creates a concrete deployment risk.

## Test cases and coverage

For executable behavior changes, read [test review](references/test-review.md)
and apply its risk-based case matrix. Trace tests to production entry points and
assertions, inspect coverage scope and missing branches, and report unverified
behavior. For bug fixes, exercise the same failing input through the production entry point on the base and head when practical. Verify that the base fails for the reported defect and the head passes. State when this check could not run.
Use existing repository thresholds; do not invent merge requirements during review.
For guidance-only changes, inspect instructions and installer behavior as relevant
rather than demanding artificial application tests.

## Maintaining this skill

This is a copy of a shared review skill, kept here so reviews of this repository
follow the same method. Change repository-specific rules in
`.agents/skills/review-notification-hub/SKILL.md`, not here.


## Validate and report

Run relevant tests, type checks, lint, or reproducible focused checks when practical. For infrastructure inspect the actual plan and job logs; do not apply infrastructure or deploy during a review. Do not run commands against production data merely to reproduce a defect. Record failed checks and distinguish pre-existing failures from failures caused by the change.

Report findings in severity order. Each finding needs:

- A short actionable title and calibrated priority: P0 critical, P1 high, P2 medium, P3 low.
- The smallest useful file and line location in the reviewed revision.
- A concrete trigger, reachable failure, user or operational impact, and supporting evidence.
- A concise fix direction when supported, without demanding an unnecessary redesign.

After the findings, briefly state the overall assessment and list high-risk files with their risk categories when that helps the reviewer. Base the assessment on evidence and proportional risk, rather than requiring justification for every routine change.

On re-review, revisit unresolved findings and changed code, then check for missed affected paths. Avoid duplicate findings with the same root cause. State when no actionable findings were found and include validation limits. Never invent a finding to fill a quota or claim an exhaustive guarantee.

## Publish the review and select its outcome

After verification, publish the relevant findings to GitHub as part of the review unless the user restricted posting. Do not stop at a chat summary or ask routine permission to post when the request already authorizes it.

- Anchor each code-specific finding to the smallest useful changed line or range at the reviewed head SHA. Use the exact repository path, line number, and diff side. Include severity, trigger, impact, evidence, and a concrete fix direction. One root cause per comment.
- Put findings in inline review comments, not only in a consolidated review body or top-level conversation comment. Use the review body for the overall decision, validation, and material limitations. Use a conversation comment only for a concern with no meaningful code location; explain that limitation.
- Read existing human and bot threads first. Reply to an existing thread when the same problem is still open, adding new evidence rather than duplicating it. If an outdated thread must be re-anchored to changed code, link it and explain what remains broken in the current revision.
- Submit REQUEST_CHANGES when at least one verified defect should block merge, including security flaws, broken behavior, destructive infrastructure changes, or missing critical validation. A P2 defect can be a blocker; priority alone does not determine the outcome. Identify what must be fixed. Use COMMENT when only non-blocking observations remain, or when no actionable defects were found. Do not approve automatically; approval requires explicit user authorization.
- Immediately before submission, verify the base branch, its tip SHA, and the head SHA. If any changed, refresh the diff, inspect the changes on the affected side, rerun affected checks, and revise findings and the decision. Recheck both revisions after any additional review work. Anchor the review to the inspected head. Repeat the revision check before an authorized merge. Use rebase-only merges when authorized. The Settlin merge method policy (`docs/merge-method-policy.md` in `settlin/engineering-standards`, with a Finbud counterpart) is rebase merge only (`gh pr merge N --rebase`), never squash or a merge commit. Knowing the policy is not authority to merge: this skill reviews and never merges.
- Verify the submitted state, author, revision, and inline comment locations through GitHub. Report the verified review link, decision, posted finding count, and validation limits. When separately authorized to fix or ship changes, verify and report each completed state: local fix, commit, push, merge, or deployment.

If asked to resolve comments, inspect human and bot threads, verify each fix against the current head, reply to each addressed thread, and resolve it through the available API. Explain invalid comments with evidence. Discuss audit findings before implementing fixes. Ask before breaking APIs or schemas and provide a migration path.
