# Database

24 tables in `public` and 9 in `private`. The four groups below are the ones the
app's features are built on; [Server-only tables](#server-only-tables) lists the
rest.

## Identity
| Table | Notes |
|---|---|
| `profiles` | 1:1 with `auth.users`, created by trigger. Study window and daily capacity — the scheduler's constraints. |

## The student's work — all owner-scoped
| Table | Notes |
|---|---|
| `courses` | A student's course, optionally linked to a template. |
| `assignments` | Title, deadline, estimated minutes, task type. |
| `subtasks` | The steps a breakdown produced. May cite a rubric criterion. |
| `plan_sessions` | Scheduler output. `is_fixed` marks classes the scheduler routes around. |
| `rubrics`, `rubric_items` | The rubrics and mark schemes a student saves, and their criteria. |
| `gradings` | Marks and feedback, with a one-way fingerprint of the work. Never the work itself. |

## Curriculum — global reference, read-only to clients
| Table | Notes |
|---|---|
| `curricula` | IB_DP, AP, GENERIC |
| `course_templates` | IB History HL, etc. |
| `assessment_types` | IA, Paper 1, EE, DBQ |
| `rubric_criteria` | Criterion name, marks, **our own paraphrased guidance** |
| `duration_priors` | Cold-start medians for the local estimator |

## Calibration and commerce
| Table | Notes |
|---|---|
| `completion_logs` | Estimated vs actual. **No free text, ever.** |
| `plans` | What Free, Plus and Pro each allow. Read-only to clients. |
| `entitlements` | Subscription tier. Server-written only. |
| `ai_usage` | Per-call model and token counts. Server-written only. |

## Why `completion_logs` looks like that

It mirrors the `/logs` payload exactly: curriculum, course code, task type,
estimated, actual, hour bucket, minutes late, confidence. No title, no notes,
no assignment id that could be joined back to content by anyone with only this
table.

That gives a complete calibration dataset while never recording what a student
is actually working on. Widening this schema later is easy; narrowing it after
launch is not. Don't widen it.

`confidence` is `high` only when a real timer produced the number. Completions
inferred from the session window are `low` and should be weighted down.

## Task status from the phone

`sync_my_assignments(p_finished uuid[], p_open uuid[]) → integer` updates only
the signed-in student's tasks. It finishes active rows first, then reopens
completed rows one at a time through the normal active-task trigger. A reopen
refused by the plan cap is skipped. Archived rows, foreign rows and IDs present
in both lists remain unchanged. The return value counts changed rows, so
repeating the same state is harmless.

`release_my_other_assignments(p_keep uuid[]) → integer` archives the student's
other active tasks after the app obtains their agreement. Empty/null keep lists
release every active place. Completed tasks and children/results remain intact.
Both RPCs derive the owner from `auth.uid()`, accept at most 500 entries per
array, and allow `authenticated` callers only. Neither changes the separate
weekly AI-plan allowance.

## Server-only tables

No one signed in or out can read or change these directly.

| Table | Notes |
|---|---|
| `app_config` | Spending and safety limits, including the AI emergency stop. |
| `subscription_products` | Which App Store products unlock which plan. |
| `subscription_transactions`, `subscription_revenue`, `subscription_webhook_events` | What RevenueCat reported: purchases, the money, and the event ids already seen. |
| `identity_links`, `security_events` | Keyed one-way codes and short records that limit abuse. |
| `private.financial_inbox`, `private.subscription_transfers` | The payment event queue, and purchases that moved between accounts. |
| `private.financial_audit` | The log of changes to plans, payments and limits. It refuses edits. |
| `private.ai_model_prices`, `private.ai_tier_budgets`, `private.api_rate_windows` | AI prices, the ceiling per account, and request counters. |
| `private.ai_usage_purchases`, `private.ai_usage_apple_ids` | Links that carry AI usage across a restored purchase or a deleted account. |
| `private.apple_refresh_tokens` | Which Vault secret holds an account's Apple token. |
