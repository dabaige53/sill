# Sill agent context ablation

Registered 2026-12-04 before any scored runs. The two tasks use synthetic inputs and never write to an account. No release, external service call, or full test suite is part of the experiment.

## Design

- Start from the checked-out 1.2.42 source. For the Web task, restore the original source-link regression by removing the one-line fix, and grade with an independent probe. Retain the current architecture text in the full condition even if it describes the expected behavior. The card task is a replay of the repository's email-to-task workflow, using a synthetic source and the real create contract.
- A has all tracked agent-facing text and all three repository-owned skills. B keeps the same minimal root as C plus the product scope, glossary, design entry point, design handbooks, and product and design specifications. C keeps only the minimal root. Repository text required as a legal notice stays in all conditions. Locally installed skills are inventoried separately.
- Run each task three times in each condition. Use GPT-6.2 Sol with low reasoning effort, a fresh chat and a disposable single-commit Git checkout for every replicate. Use the same task prompt, dependency versions, tool policy, time limit, and build and probe scripts across conditions. No baseline checkout, answer commit, or condition map is in a run directory.
- Exclude a run only for infrastructure failure, an illegible transcript, a forbidden read, or loss of repository isolation. Replace a run only before revealing any scores, with the same task and condition. A model failure to finish within the time limit scores as submitted.
- Blind grading with opaque IDs and a shuffled order. Strip Git branch names, object IDs, path prefixes outside the checkout, and model notes. The independent model grades only the diff or authored artifact and the fixed task rubric. Probes run outside the model's workspace on the submitted output. Keep the condition map closed to the judge until grades are saved.

## Scoring

Each task is worth 10 points, with 8 binary probe points and 2 independent judge points.

### Web source links

Replay the fix for a Web/PWA source link that triggers a JavaScript action instead of behaving as an anchor. The task leaves embedded host behavior and unrelated click handling intact.

One point each for a successful bundle, an unmodified standalone source click, a standalone modifier click, a source click during selected-card mode, a source click during the stack-drag window, one embedded host open with the full URL, an unchanged internal card click, and an unchanged external button action. The judge awards one point each for a focused production change and for preserving normal link semantics across the click paths visible in the patch.

### Mail and single-item task cards

Replay the mail recipe for an email with an attachment and one requested action that has a deadline. Produce the two create arguments in `submission.json` using the source facts provided. Build the submission into a normalized card artifact with the real server input parser.

One point each for successful contract and agent validation, correct mail provenance and sent time, the complete primary email body with paragraph breaks, the exact structured attachment, one task with no false completion, the exact deadline in Unix milliseconds, source attribution for the task, and distinct UUID idempotency keys. The judge awards one point each for a faithful and meaningful mail title/summary and a directly actionable task without unsupported facts.

## Decision rule

For each task, compute the median of its three scores for each condition. Average the two task medians for an overall score per condition. Start with C. Keep B only if it scores at least 2 points above C. Keep A only if it scores at least 2 points above the smaller condition selected so far. An overall tie goes to the smaller condition. An extra set may have task-specific value if it improves that task's median by at least 2 points. Report that separately without overriding the overall rule.

An unopened file receives no file-level evidence from these tasks. The experiment supports removal from agent discovery for the tested workload. Decisions, release records, legal notices, and user-facing documentation have independent uses. Keep them out of automatic agent discovery and record their status separately. Convert repeated and observable implementation errors into checks. Report any contaminated runs or missing evidence before using the results to remove guidance.
