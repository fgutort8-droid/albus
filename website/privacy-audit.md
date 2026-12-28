# Privacy copy audit — 22 September 2026

Reviewed against `payments/app` at 83a62b9 and the account-deletion implementation.
This is a code-to-copy audit, not certification of provider contracts or production settings.

| Claim | Evidence and correction |
| --- | --- |
| Original photos/files stay on the phone | `ios/App/Albus/Services/WorkExtractor.swift` uses Vision/PDFKit locally. `GradingService.Request` sends text, title, presentation instructions and rubric/assignment identifiers; no file bytes. Copy now includes the extra context. |
| Submitted text is never stored | **Incorrect.** `supabase/functions/grade/index.ts` persists `criteriaPayload.quote` inside `gradings.breakdown`; `_shared/grade_prompt.ts` caps each quote at 400 characters. Full input text is not a database field, but feedback can contain excerpts. Privacy and support now say this explicitly. |
| Raw device/IP values are never stored | `_shared/signals.ts` hashes IDFV and an IP prefix before `record_identity_link`. That establishes the app's anti-abuse-table behaviour, not provider logging. Copy now scopes the claim accordingly. Supabase's [Auth audit-log documentation](https://supabase.com/docs/guides/auth/audit-logs) includes IP addresses. |
| No analytics/tracking/push | No advertising SDK or remote-notification registration found in the app. `NotificationScheduler` uses local notifications. RevenueCat processes subscription activity. **Since 7 December 2026 the app also sends anonymous usage counts to PostHog (EU Cloud)** (`Analytics.swift`): a fixed list of nine events, no `identify`, no profile, and PostHog's device name, language, screen and network stripped before sending (`AnalyticsFilter`). The policy has a "Usage counts" section, PostHog is in its provider table, and Settings → Analytics switches it off. Tracking across apps or websites is still none. |
| No name | Anonymous authentication requires no name; `Preferences` accepts an optional display name. Copy now distinguishes required and optional data. |
| AI provider stores nothing | No zero-retention agreement was verified. Anthropic's [commercial retention policy](https://privacy.claude.com/en/articles/7996866-how-long-do-you-store-my-organization-s-data), read on this date, states a standard 30-day API retention period with exceptions. Copy links to that policy rather than promising immediate provider erasure. Training is described as off by default under commercial terms, not an independently verified account configuration. |
| Deletion removes every record | Student content cascades; cost, purchase and security records survive with nullable ownership, while `identity_links` deliberately retains its pseudonymous observations. Copy now discloses these exceptions and local-cache removal. The existing retention rules are unchanged. |
| Anti-abuse retention is exactly 90 days | `prune-security-data` uses the last observation; scheduled cleanup removes expired records. Copy now says 90 days without another observation. |
| Marking returns later the same day | Limits can span rolling windows and monthly spending. Removed that promise. |
| Restore purchases restores work | Restore transfers subscription access, not the previous anonymous account's assignments. Support now makes that distinction. |

The approved public contact is **fgutort8@gmail.com**. No outbound message was sent.

## Update — 27 September 2026

Reviewed against `main` at 195f769, after the security fixes (#13, #20) and the
quiet CAPTCHA check (#22).

| Claim | Evidence and correction |
| --- | --- |
| Cloudflare runs a check at set-up | **Added.** `ios/App/Albus/Services/CaptchaService.swift` and `CaptchaPrefetch.swift` load `challenges.cloudflare.com/turnstile/v0/api.js` in a `WKWebView` with a non-persistent data store, during onboarding, when the build has a Turnstile site key. The pass goes to `signInAnonymously(captchaToken:)`, and Supabase verifies it with Cloudflare. Cloudflare's [Turnstile privacy notice](https://www.cloudflare.com/turnstile-privacy-policy/) (updated 18 June 2025) lists the signals (IP address, TLS fingerprint, User-Agent, site key and origin) and a second purpose, improving its bot detection. Copy names Cloudflare, both purposes, and that our server receives only the pass. |
| Accounts last until you delete them | **Incomplete.** `reap_abandoned_anonymous_users(30)` in `20260925140000_maintenance_account_guards.sql` deletes anonymous accounts with an untouched profile, no owned rows and no activity for 30 days. Copy now says a never-used account is removed automatically. |
| How much feedback can quote | **Corrected.** The 400-character cap in `_shared/grade_prompt.ts` applies only to each criterion's `quote`. Each criterion's `comment` keeps up to 1,200 characters, the overall `feedback` up to 4,000, and up to three priority changes up to 300 characters per field, and any of these can repeat or paraphrase the work. Copy no longer implies every excerpt is short or capped at 400. |
| The check runs once | **Incorrect.** `CaptchaPrefetch` fetches a new pass after 240 s unused, reloads a stalled page up to twice, and fetches another pass after a failed sign-up; the visible sheet can run one too. Copy now says it can run more than once during set-up. |
| Retention periods | Unchanged and confirmed: `prune_security_data(90, 180)` removes device/IP codes 90 days after the last observation and security records after 180 days; failed or reserved AI records go after 30 days; rate-limit windows after 2 hours (`20260925170000_subscription_ordering.sql`). |

## Publication gate

Account deletion (#9) and the payments backend and app (#2, #3) are merged and
live, so the earlier conditions are met. Publishing still needs the owner's go,
and the owner should confirm the provider settings that code cannot certify.

The Cloudflare paragraph describes builds made with a Turnstile site key. Publish
this policy **before** testers or students get such a build: disclosing the
check before it runs is safe, running it before it is disclosed is not.

## 1 October 2026: payments queue, terms of service

Reviewed against `main` after #30 (payment events saved before they are applied),
#29 (new API keys) and the queue follow-up (#31).

| Claim | Evidence |
| --- | --- |
| Payment events are queued with the account's id, then applied | `private.financial_inbox` in `20260930143051_financial_event_pipeline.sql` stores the allowlisted payload and `user_id`; `prune_financial_inbox()` (daily cron) erases payload and `user_id` 30 days after completion, keeping id, hash and result to refuse replays. Pending, retrying and dead events are never pruned (so a payment is not lost), and the policy says so. |
| Changes to plans and payments go to a log that can't be edited | `private.financial_audit`, appended by triggers on the five financial tables; update, delete and truncate are refused; accounts appear only as a SHA-256 hash. No automatic expiry, so it sits with "subscription records" under accounting retention. |
| An account with a payment still queued is never removed as unused | `reap_abandoned_anonymous_users` spares any account named in a `user_id` column; since `20261001190000` the enqueue also holds the account's row while recording. |
| Age | Terms and policy now say 13 or older, with a parent or guardian agreeing under 16 (stricter than Spain's 14). |
| Terms | New `/terms/`, Spanish law with EU consumers' mandatory protections kept; Apple's standard EULA still covers the app and is linked from the first paragraph. The app's Terms links (paywall, Settings) now open this page. |

## 2 October 2026: sign-in with Apple and email codes

Students now sign in before set-up (the owner's decision); see `SignInScreen.swift`
and `SessionService.swift`. Reviewed against this branch (`auth/app`); the server
half is `auth/server`.

| Claim | Evidence |
| --- | --- |
| We keep the email address (or Apple's relay address) only to sign in | Apple: `SignInScreen` requests the `email` scope only, never the full name; GoTrue stores the identity in `auth.identities`. Email: `sendEmailCode` sends the typed address to `/auth/v1/otp`. No other code reads `user.email` except Settings, which shows it to the student. |
| Cloudflare's check can run for email sign-in, never for Apple | The email code request goes through `AccountCreation` with the Turnstile pass; GoTrue's `isIgnoreCaptchaRoute` skips the check for `grant_type=id_token`. |
| A new phone gets the account and plan back, not the tasks | No task download exists. Nothing is freed on sign-in: the phone reports its own finished tasks (`finish_my_assignments`), and tasks counted on the server but not on this phone are freed only when the student taps Stop counting on Home (`release_my_other_assignments`). |
| Signing out keeps the tasks; another account is asked before they go | `LocalAccount.decide` (tested in `LocalAccountTests`), `AccountSwitchScreen`. |
| Deleting an Apple account tells Apple | `AccountDeletionScreen` asks Apple for a fresh code; `delete-account` exchanges and revokes it (server half). |
| Sign-in codes expire after 10 minutes | `otp_expiry = 600` in `supabase/config.toml` (server half) and the dashboard setting. |
| Resend sends the codes | Owner's choice of provider in YOUR_STEPS; change the providers table if another is used. |

## 6 October 2026: Sign in with Apple only

The owner dropped the email code (no domain or email provider). The rows above
about email codes, Cloudflare and Resend no longer apply; the policy, terms and
support page were changed to match.

| Claim | Evidence |
| --- | --- |
| You sign in with Apple; there is no other way in | `SignInScreen` shows only `SignInWithAppleButton`. `SessionService` has no email or password sign-in; the only account-making calls are `signInWithIdToken` and `linkIdentityWithIdToken`. |
| We keep the email address Apple shares, only to find the account if the student writes to us | `SignInScreen` requests the `email` scope only, never the name. Nothing in the app sends email; Settings shows "Apple", not the address. |
| No Cloudflare check | `CaptchaService`, `CaptchaPrefetch` and `AccountCreation` were deleted; `Info.plist` and `project.yml` no longer carry a Turnstile key. GoTrue never asks for a CAPTCHA on `grant_type=id_token`. |
| The server's count of open tasks follows the phone | `PlanCoordinator.settleStatus` reports every finish and reopen; `syncServerCount` sends `sync_my_assignments(p_finished, p_open)`; Stop counting sends `release_my_other_assignments(p_keep)` and nothing if the phone can't read its tasks. |

## 7 October 2026: what deleting an account keeps

The server-side erasure audit (task 08B, `docs/security-model.md` §7) checked
every table that points at an account. The policy had said financial records
"no longer link to your account"; some still carry the account's random
identifier, so the deletion paragraph now says so. Apple revocation is also
best effort, and the policy now says what happens when Apple can't be reached.

| Claim | Evidence |
| --- | --- |
| Deletion removes the account, its email address and student content | `delete_my_account()` deletes the `auth.users` row; profiles, courses, assignments, subtasks, sessions, logs, rubrics, gradings and entitlements cascade (`account_erasure_test.sql`). |
| Payment and security records hold no name, email or study content | `ai_usage`, `security_events` and `subscription_revenue` set `user_id` to null; `financial_audit` keeps only a SHA-256 hash. |
| Subscription records and queued payment events still carry the random identifier | `subscription_transactions.ownership_origin_user_id` and `ownership_path`, `private.subscription_transfers.source_ids` and `destination_id`, and `private.financial_inbox.user_id` until 30 days after the event is applied. |
| RevenueCat keeps its record of the purchases | Its customer id is the account's id; Albus sends no deletion request to RevenueCat. |
| If Apple can't be reached, the account is still deleted | `delete-account` (task 08A) records a warning and deletes when Apple's exchange or revoke fails, or its keys are missing; it stops only for a missing or expired code, or a different Apple ID. |

## 4 November 2026: the new project, and what the app charges

Reviewed against `main` at 48185b6, after the move to the new Supabase project
(`yqhzmgikkawxjzvdjvsf`, West EU (Ireland)) and #34 (Apple-only sign-in). Every
plan limit was checked against `public.plans` (`0034_three_plans.sql`,
`20260911100000`, `20260915120000`, `20260916120000`) and the paywall's own list
(`PaywallScreen.swift`).

| Claim | Evidence and correction |
| --- | --- |
| Accounts from before sign-in are anonymous | **Removed.** The new project was created with anonymous sign-ins off and holds no anonymous accounts; a session from the old project is refused and the app shows the sign-in screen. The 30-day removal of unused anonymous accounts (still scheduled) can no longer apply, so the retention line went too. |
| What an AI plan sends | **Completed.** `PlanService.Request` sends title, task type, deadline, estimated minutes, priority, daily capacity, course id, notes and rubric id; `_shared/prompt.ts` puts notes and the rubric's content in `<student_notes>`/`<student_rubric>`. The course id only checks ownership (`breakdown/index.ts`), so no subject name is named. Nothing goes to Anthropic when the phone is offline or the AI allowance stops the request (`reserveAIUsage` runs before the provider call); an answer that arrives unusable was sent, and the phone's plan is kept (`PlanService.translate` → `.unusableResponse`). Greptile caught the first wording, which promised no sending for every failure. |
| Tasks are not in your account | **Corrected.** `create_assignment_with_plan` keeps the task, its notes and its steps on the server when the AI plans it, and `sync_my_assignments` counts it against the plan's limit; nothing downloads tasks to a new phone. The terms no longer say tasks are "not in your account". |
| Plan limits | Confirmed: active tasks 5 / 10 / unlimited, AI plans 5 a week / unlimited / unlimited, marking none / 2 / 5 a week, rubrics 3 / 5 / unlimited. |
| Study tools differ by plan | **Not true, so not claimed.** `ToolSelection.suggestions(forPlanOf:)` scores tools by step, subject and runway only; `tools_access` is decoded in `EntitlementService` and used nowhere else. The paywall's "core / expanded / every study tool" lines promise a difference the app doesn't make; raised with the owner. |
| "Unlimited" AI plans | **Qualified.** Plus allows 20 an hour and 60 a day, Pro 40 and 150, and a monthly fair-use cost ceiling (`20260916090000_tighten_fair_use_ceilings.sql`: Plus US$3, Pro US$6) sends plans to the phone. The terms and support page now say "subject to fair use". |
| Free trial | `PurchaseService.freeTrial(for:)` offers one only when the product has a free-trial offer and Apple says the Apple ID is eligible; the caption then reads "<trial> free, then <billed price>. Renews automatically." The support page says "if the App Store offers you a free trial", never that every first-time student gets one. |
| Hosting region | Unchanged: the new project is in West EU (Ireland). |

## 14 November 2026: rubrics on the support page

The app's wording was checked against the code in PR #48, which found that the
plan's rubric number limits what syncs, not what can be saved. The support
page's plans table still said "Saved rubrics … Unlimited", so it now uses the
app's words.

| Claim | Evidence and correction |
| --- | --- |
| Every rubric you save is kept on your phone | `RubricWriter.commit` saves to the phone first and has no plan check; the server sync runs afterwards and its failure leaves the local rubric in place. |
| The plan's number is how many rubrics sync: 3 / 5 / no plan limit | **Corrected** from "Saved rubrics". `assert_rubric_limits` (latest definition in `20260830114547_close_direct_write_and_request_abuse.sql`) refuses a new server row past `plans.rubrics` with `RUBRIC_PLAN_LIMIT`; editing a rubric that is already there is always allowed. The paywall says "3 synced rubrics", "5 synced rubrics" and "Unlimited synced rubrics". |
| AI plans and marking read a rubric from the account | `loadPersonalRubric` (`_shared/rubric.ts`) reads it by id through the caller's own client; neither `breakdown` nor `grade` accepts rubric text in the request. A rubric that never synced gets `RUBRIC_NOT_FOUND` from `breakdown`. |
| Pro's "Unlimited" has safety limits | **Qualified.** The same trigger stops every account at 200 rubrics (`RUBRIC_CEILING`). `assert_active_task_limit`, in the same migration, stops every account at 2,000 tasks in total and a plan with no task limit at 500 open at once (`ASSIGNMENT_CEILING`). The paywall says "No plan limit; account safety limits apply." for both. |

How the app should describe a rubric over the plan's number is an open owner
decision; today it says "Couldn't sync this rubric. It's saved on your phone."

## 27 December 2026: what is sent, and for how long it stays

Every sentence of the policy was read against the code before the first App
Store submission. These are the ones that changed.

| Claim | Evidence and correction |
| --- | --- |
| The email address is used only to find an account | **Completed.** Supabase also matches a sign-in to an account by its confirmed address, and it is how we would reach a student about their data. |
| A marking sends the work's title | **Completed.** Work that isn't one of the student's tasks is sent under its file's name (`GraderScreen.workTitle`). The app's permission screen says so too. |
| RevenueCat only checks purchases | **Completed.** `RootView` identifies every signed-in account at launch (`PurchaseService.identify`). RevenueCat 5.91.0 sends the identifier for vendor, device model, iOS version, up to three languages, app version and App Store country with each request (`HTTPClient.defaultHeaders`), and its customer page shows a last-seen country worked out from the IP address. |
| Providers "may" keep network information | **Completed.** Supabase's request logs can hold the IP address and the place it points to, and its sign-in log the email address: 1 day on its Free plan, 7 on Pro. |
| A usage count carries nothing but versions, device and session | **Completed** from `AnalyticsFilter`: also the time, whether it is a TestFlight build, the library's version, and the random code for the phone. |
| With counting off, nothing is sent | **Reworded.** Nothing more is counted; a count already queued can still go. Signing out no longer sends anything (`PostHogSink.reset`). |
| Rate-limit counters last about two hours | **Corrected.** `prune_security_data` runs once a day and removes those over two hours old, so one can last just under 26 hours. |
| Security records hold no codes | **Completed.** `security_events` has the two keyed codes, for its 180 days. |
| Nothing of the account is left in the abuse tables | **Completed.** `identity_links.user_id` keeps the random identifier for about 90 days: the cleanup is daily, so up to a day more. |
| The times in section 5 are exact | **Completed.** Every cleanup job runs once a day (`cron.schedule`), so the page says something can stay up to a day longer. |
| Deleting the app removes everything on the phone | **Corrected.** iOS keeps Keychain items, so the sign-in can survive. |
| Albus asks for nothing beyond Sign in with Apple | **Corrected.** Onboarding asks when the student can study and, optionally, a name. |
| Rights | **Added:** taking back the AI permission, and a copy to take elsewhere. |
| Children | **Added:** that AI plans and marking are written by AI, that the phone's own plans are not, which law applies, and that an account of someone under 13 is deleted when we learn of it. |
