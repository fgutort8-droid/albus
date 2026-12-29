# App Store listing and review notes

Written 16 November 2026. Re-checked on 7 December against `main` at
`2fa6c26`, the code in build 1.0 (6). Since the first version, #60 (exam
type), #61 (purchase confirmation), #64–#67 (Grader criteria, AI permission,
free hours), #68 (hold to delete), #77 (a rubric's total is required, marking
on Sonnet) and #78 (no scale question) changed what a student and a reviewer
see. Build 1.0 (7), from `9864782`, adds only #81 (anonymous usage counts with
PostHog): a line on the sign-in screen and an Analytics switch in Settings.
The "no tracking" claims below were updated for it on 7 December; nothing a
reviewer is asked to do changed. The build after it, 1.0 (8), adds only the
removal of other companies' logos from the study tools (26 December): each tool
is now its name and one line about it. The description and the review notes
never mentioned the logos, so their text is the same. Build 1.0 (9) changes the
wording of the AI permission, asks for a PDF or the text when a student picks a
rich-text file, keeps an older text from being marked in place of a new file that
is still being read or couldn't be, and mends one tool's address; the review notes
gained a fuller last sentence about deleting the account (27 December), and nothing
a reviewer is asked to do changed. If anything else is in the submitted build,
re-check the review notes against it.

Text in a code block is ready to paste into App Store Connect. Lengths were
counted, not estimated.

## App information

| Field | Paste this | Length |
| --- | --- | --- |
| Name | `Albus: Study Planner` | 20 of 30 |
| Subtitle | `Study plans that fit your week` | 30 of 30 |
| Primary category | Education | |
| Secondary category | Productivity | |
| Support URL | `https://albus-app.netlify.app/support/` | |
| Privacy Policy URL | `https://albus-app.netlify.app/privacy/` | |
| Marketing URL (optional) | `https://albus-app.netlify.app/` | |
| Licence agreement | Apple's standard one. Do not upload a custom one: the app and the terms page both say Apple's standard licence applies (`AppLinks.swift`, `website/terms/index.html`). | |

The website was last published on 7 December 2026. The privacy policy here is
dated 28 December and the terms 27 December, so publish it again before
submitting, and after any later change to `website/`.

## Promotional text

118 of 170 characters. It can be changed later without a new review.

```text
Turn deadlines into a study plan that fits your week, see your next step, and rebuild the plan when your week changes.
```

## Keywords

97 of 100 characters. No competitor, tool or brand names, and no words already
in the name or subtitle, which Apple indexes separately.

```text
homework,revision,deadline,assignment,schedule,exam,rubric,essay,feedback,timetable,student,focus
```

## Description

```text
Albus turns your deadlines into a study plan that fits your week.

Add a task, say when it is due and roughly how long it will take. Albus breaks it into steps, places them in the hours you study, and rebuilds the plan when your week changes.

PLAN YOUR WORK
• Add a task with its deadline, the kind of work (an essay, a lab report, an exam or test, and more) and your time estimate.
• Albus splits it into steps you can start straight away.
• Steps are written by AI when you have allowed it, are online and are within your plan's allowance. Otherwise your phone makes the plan, so you always get one.

A WEEK THAT FITS
• Set the hours you are free to study and your days off.
• Albus schedules across all your tasks, and tells you when something no longer fits before its deadline.
• Miss a session and Albus moves the work to time you still have.

ONE STEP AT A TIME
• Open a step and start a focus timer.
• Tick steps off and watch each task move toward its deadline.
• Reminders for deadlines and for the day's first session are scheduled on your phone, with quiet hours you choose.

YOUR MARK SCHEMES
• Save the rubrics and mark schemes your teachers give you, with the total marks they are out of, and attach one to a task so its AI plan follows the criteria.

MARKING, ON PLUS AND PRO
• Paste your work, import a PDF or choose a photo. The text is read on your phone and sent for marking; the file or photo is not.
• With a rubric, Albus returns an estimated mark out of the rubric's marks, a comment on each criterion and what to improve. If every criterion has its own marks, you can choose which criteria to mark. Without a rubric, it gives feedback without a mark.
• A mark from Albus is an estimate to help you improve. It is not your teacher's or an exam board's grade.

STUDY TOOLS
• A searchable list of more than 200 study tools. They are other companies' websites, and open in your browser when you choose one.

PLANS
• Free: 5 open tasks, 5 AI plans a week, 3 synced rubrics.
• Plus: 10 open tasks, unlimited AI plans within fair use, 5 synced rubrics, 2 markings a week.
• Pro: no plan limit on tasks or synced rubrics, unlimited AI plans within fair use, 5 markings a week.
Plus and Pro are auto-renewing subscriptions, monthly or yearly. Payment is taken from your Apple Account when you confirm. A subscription renews at the same price unless you cancel at least 24 hours before the period ends. Manage or cancel it in Settings on your iPhone, under your name, in Subscriptions.

GOOD TO KNOW
• You sign in with Apple. There is no password, and you can hide your email address.
• Albus asks before anything is sent to the AI. Say no and your phone still plans every task; change it any time in Settings.
• Your tasks are kept on your phone. Signing in on a new phone brings back your account and your subscription, not your tasks.
• No ads and no tracking across apps or websites. Anonymous usage counts, with no name and nothing you write, can be switched off in Settings.

Privacy policy: https://albus-app.netlify.app/privacy/
Terms of service: https://albus-app.netlify.app/terms/
Terms of use (EULA): https://www.apple.com/legal/internet-services/itunes/dev/stdeula/
```

### What each claim rests on

| Claim | Where it is true |
| --- | --- |
| Kinds of work, including "Exam or test" | `TaskType.title` (#60; still stored as `revision`). |
| Steps by AI when allowed and within the allowance, otherwise by the phone | `PlanCoordinator.addAssignment` plans on the phone first and replaces the steps when the AI answers; `PlanService.Failure.plansLocally`; `preferences.mayUseAI`. |
| Asks before anything goes to the AI | `AIPermissionView`, shown in onboarding before the first plan, once as a sheet for older accounts (`RootView`), and in the Grader if the answer was Not now; Settings > "Plans and marking with AI" (#67). |
| Free hours | Onboarding's "When are you free to study?" (#67); the scheduler places sessions only inside them. |
| Tells you when something no longer fits | `PlanCoordinator.unplacedItems`; Home's "N steps don't fit before their deadlines" card and the task's own "doesn't fit" line (#69). |
| Miss a session and the work moves | `PlanCoordinator.sweepMissedSessions`, run at launch and on return to the app (`AlbusApp.catchUp`). It can only move work to time that exists, which is why the sentence says "time you still have". |
| Reminders scheduled on the phone, with quiet hours | `NotificationScheduler`, `NotificationPlanner.movedOutOfQuietHours`; no push service. |
| An AI plan follows the rubric's criteria | `breakdown/index.ts` loads the attached rubric; `prompt.ts` `buildSystemPrompt`. Only for a rubric that has synced, and only for an AI plan. |
| Text read on the phone; file or photo not sent | `WorkExtractor`; `GradingService.Request` carries text only. |
| "Choose a photo" | The Grader opens the photo library (`photosPicker`), not the camera. Its two photo rows read "Choose a photo" and "Choose a photo of a rubric" (audit finding A13, fixed). `GraderPhotoRowTests` fails if a row promises a camera. |
| Estimated mark, a comment per criterion, what to improve | `grade_prompt.ts`, `GradeResultView`. Without a rubric the server strips marks. |
| Choose which criteria to mark | The Grader's "Criteria to mark" list (#66), shown only when the rubric has two or more criteria and each carries 1 to 1000 marks (`GraderScreen.canNarrow`, #78); the total covers only the ticked criteria. |
| A rubric is marked out of its marks | The editor requires "Total marks" (`RubricDraft.isSavable`, #77). A marking comes back out of the sum of the marked criteria's own marks when any carry marks, and out of the entered total only otherwise or when the whole rubric is marked with none (`Rubric.markedOutOf`, which mirrors `statedTotal` in `grade_prompt.ts`). The Grader never asks for a scale (#78). An older rubric without a total gets "Add its total", which opens its editor. |
| More than 200 study tools | 221 (`StudyTool`, counted 26 December, when the logos were removed; no tool or link changed); `ToolCatalogTests` requires at least 200. |
| Plan limits | `public.plans` (`0034_three_plans.sql`, `20260915120000`) and the paywall's own list (`PaywallScreen` `lines`), which match. |
| Fair use | `20260916090000_tighten_fair_use_ceilings.sql`; the hourly and daily limits in `public.plans`. |
| Tasks stay on the phone | `LocalAccount`; nothing downloads tasks. |
| No ads, no tracking across apps or websites; anonymous usage counts that can be switched off | No ad SDK. `PrivacyInfo.xcprivacy` declares tracking false. The only analytics is PostHog (EU Cloud, #81): the nine events in `AnalyticsEvent`, never `identify`, no person profile (`personProfiles = .never`), and `AnalyticsFilter` drops every other event and property, including the device's name. Settings > "Share usage counts" switches it off (`Preferences.analyticsAllowed`). `AnalyticsOutgoingTests` runs the real SDK and checks what it sends. |

### Left out on purpose

- No promise of better grades, and no "real grade" or "teacher-level" marking.
- No "unlimited" without "within fair use".
- No claim that tools differ by plan. They don't.
- No length for the free trial. The App Store shows the trial when the Apple
  Account is eligible, and the app shows it only then.
- No IB, AP or exam-board names. Albus is no longer an IB product.
- Nothing about syncing tasks between devices.
- No promise about how fast or how available marking is. See audit finding A2:
  at launch the shared AI budget allowed about five to eight rubric markings a
  day; marking has run on Sonnet since #77, which should allow several times
  more (an estimate, not measured).

## Subscriptions

One group, `Albus`, with Pro above Plus (Pro is level 1).

Group display name (English):

```text
Albus
```

Each of the four products needs its own English localisation. On 8 December the
form allowed 35 characters for the display name and 55 for the description.

| Product ID | Display name | Description | Lengths |
| --- | --- | --- | --- |
| `com.felipegutierrez.albus.plus.monthly` | `Albus Plus Monthly` | `10 tasks, AI plans, 2 markings a week` | 18, 37 |
| `com.felipegutierrez.albus.plus.annual` | `Albus Plus Yearly` | `10 tasks, AI plans, 2 markings a week` | 17, 37 |
| `com.felipegutierrez.albus.pro.monthly` | `Albus Pro Monthly` | `No task limit, AI plans, 5 markings a week` | 17, 42 |
| `com.felipegutierrez.albus.pro.annual` | `Albus Pro Yearly` | `No task limit, AI plans, 5 markings a week` | 16, 42 |

The descriptions say "AI plans", not "unlimited AI plans": there is no room for
"within fair use", and the word must not appear without it. This
replaces the wording in the owner's steps of September, which said "Unlimited
AI plans".

Each product needs a review screenshot: a capture of the paywall with that
plan's card selected. Taken on 7 December 2026 from `main` at `2fa6c26` (the
code in build 1.0 (6); builds 1.0 (7) and (8) do not change the plans screen) and saved in
`Albus AI/3 App Store/Review screenshots/Build 6 (7 Dec)/` as `plus-monthly.png`,
`plus-yearly.png`, `pro-monthly.png` and `pro-yearly.png`, each 1320 × 2868
with no transparency. They show the App Store's own prices, in US dollars
because the simulator's store is the US one (Plus $8.99 a month or $89.99 a
year, Pro $14.99 or $149.99), with Free as the current plan and the button
reading "Start 3 days free". The two September files beside them predate
**(#48)** and are out of date. How they were taken is in `screenshots.md`.

Each product has a 3-day free trial as an introductory offer. The paywall says
"Start 3 days free" only when the App Store reports the offer and the Apple
Account is eligible (`RevenueCatStore.freeTrial`), so all four offers must
exist before submission.

Each product also has **Purchase Options**, where Apple lets a buyer pay for
several people at once unless you switch it off. Choose **Edit** and **No** on
all four: a plan belongs to one student's account, and neither the app nor the
terms cover buying for a group.

## Where Albus is offered

Plans and marking come from Anthropic's API, which may be used only in the
countries on [Anthropic's list](https://platform.claude.com/docs/en/api/supported-regions).
On 27 December 2026 ten of the App Store's countries and regions were not on it.
In Pricing and Availability choose specific countries or regions, and leave these
unticked: Afghanistan, Belarus, China mainland, Hong Kong, Kosovo, Macau,
Myanmar, Russia, Venezuela and Yemen. Leave "new countries or regions" off too,
so a new one is added only after a look at the list.

## App Review information

### Sign-in required

Leave **Sign-in required** unticked, with no user name and no password. The
only way in is Sign in with Apple, so there is no account to hand over.

### Contact

First name, last name, phone and email are the owner's to fill in. The phone
number is in no file and must not be invented.

### Notes

```text
Albus is a study planner for students. Thank you for reviewing it.

SIGNING IN
Sign in with Apple is the only way to sign in, so there is no demo account to give you: your own Apple Account works, and you can hide your email. An account comes first because the study plans and the marking are written by an AI model on our server, and each account has its own limits on them, which reinstalling the app would otherwise reset. Nothing else is asked for: no password and no phone number.

FIRST RUN
1. Tap Continue with Apple.
2. Three short screens: your name (optional) and daily study hours; when you are free to study; a first task with a deadline.
3. Albus asks permission before sending anything to the AI (guideline 5.1.2(i)). It names Anthropic and lists what a plan and a marking send. Please tap Allow to see AI plans and marking. With Not now, the phone makes every plan and the Grader asks again. Settings > "Plans and marking with AI" changes it.
4. Albus builds the first plan, shows one short screen about it, and opens Home.

BUYING A PLAN IN THE SANDBOX
Settings > See the plans. Choose Plus or Pro, monthly or yearly, and tap the button ("Start 3 days free", or "Subscribe to Plus" if the trial has been used). Confirm in Apple's sheet. When our server has confirmed the plan, normally within a few seconds, the plans screen shows "You're on Plus" with what the plan includes; tap Start planning. If it says "Albus hasn't confirmed Plus yet", wait a moment and pull down on Settings to refresh.

PAID FEATURES
- Marking (Plus: 2 a week, Pro: 5 a week): Tools > Albus Grader > Grade a piece of work. Paste a few paragraphs (more than 30 words), or import a PDF or a photo, and tap Continue. Then choose "No extra rubric" for feedback without a mark, or add a rubric with "Type or paste a rubric" (a name, its text and its total marks, which the editor requires) and select it. If every criterion has its own marks you can untick criteria you don't want marked. Tap Mark my work. Marking takes up to a minute and returns an estimated mark with feedback. Inside a task, "Mark my work" opens the same flow for that task.
- More open tasks: Free keeps 5 open, Plus 10, Pro has no plan limit. Add tasks with + on Home.
- AI plans: Free has 5 a week; Plus and Pro are unlimited within fair use. When the allowance is used, or offline, the phone makes the plan and says so.
- Synced rubrics: the Rubrics tab. Free syncs 3, Plus 5, Pro has no plan limit.

RESTORE AND MANAGE
- Restore: Settings > Restore purchases, and "Restore" at the bottom of the plans screen.
- Manage or cancel: Settings > Manage subscription (shown on a paid plan), or choose Free on the plans screen. Both open Apple's subscription sheet.
- Terms and Privacy are at the bottom of the plans screen and of Settings.

DELETING THE ACCOUNT
Settings > Delete account, at the bottom. Press and hold Hold to delete. No typing is needed. If the account has no saved Apple token, Apple's confirmation sheet opens before deletion continues. The account and its content are deleted on our server, Sign in with Apple is revoked for Albus, and the phone is cleared. The screen warns that an Apple subscription has to be cancelled separately. What stays: payment and AI-cost records, short security records, one-way device codes, and for up to 30 days a one-way code of the Apple sign-in, so deleting and signing in again cannot reset the free limits. The privacy policy lists them.

OTHER THINGS YOU MAY NOTICE
- Reminders are local notifications. Albus does not use push.
- A plan made on the phone (offline, AI switched off, or the week's AI plans used) says so on its task card.
- The Tools tab lists other companies' study websites. Each opens in the browser only after you confirm.
- Marks are estimates, and the app says so wherever one is shown.
- The AI models are Anthropic's Claude models, called from our server. Students do not chat with a model: they get a study plan, or feedback on work they submit.
```

The notes are 3,983 characters; App Store Connect allows 4,000, so there is
little room left: cut something before adding anything. The description is
3,194 of 4,000.

**These notes describe the look of December 2026** ("Mark my work" in a task, and
Settings without its AI and About headings). Paste them again when a build with
that look is the one submitted; builds 1 to 10 have the old labels.

Before pasting, check against the submitted build:

1. Every label quoted above. On 7 December each one was found in the code
   at `2fa6c26`, and again at `9864782` (build 1.0 (7)): "Continue with Apple" (`SignInWithAppleButton(.continue)`),
   "Allow" and "Not now" (`AIPermissionView`), "Start 3 days free" and
   "Subscribe to Plus" (`PaywallScreen.callToAction`), "You're on Plus" and
   "Start planning" (`PurchaseConfirmation`), "Grade a piece of work",
   "No extra rubric", "Type or paste a rubric" and "Mark my work"
   (`GraderScreen`, and `TaskDetailScreen`), "Total marks"
   (`RubricEditorSheet`), "Hold to delete"
   (`AccountDeletionScreen`), "Restore purchases" and "Manage subscription"
   (`SettingsScreen`).
2. Done 21 November: revoking Sign in with Apple is on (`set-apple-secrets.sh`
   ran, audit finding A7), and a sandbox purchase reaches the server
   (`REVENUECAT_APP_IDS` set, audit finding A6). A sandbox purchase on a
   TestFlight build went through end to end on 6 December 2026 (build 1.0
   (4)): the plan arrived, slowly, and the confirmation animation was not
   seen. Buy once more on the build that is submitted if time allows.
3. That the reviewer can mark something. With no paid income yet, the paid AI
   pool's daily floor is US$1 across every paid and trial account (audit
   finding A2). That was about six to eight markings a day on Opus; marking
   has run on Sonnet since #77 (about US$0.03 a marking, against about
   US$0.08), so the same floor should allow roughly four times as many. Both
   figures are estimates, not measured. If testers have used it that day, the
   reviewer sees "Albus is at capacity right now". Don't test marking on the
   day the app goes into review, or raise the floor for the review window.
   Raising it is the owner's money decision.

### If Apple asks for a demo account

Reply in the Resolution Center:

```text
Thank you. Albus has no user names or passwords: Sign in with Apple is the only sign-in method, so we cannot create a demo account that someone else can sign in to. Any Apple Account works, including a sandbox one, and nothing is requested beyond what Sign in with Apple shares. Every paid feature can be reached with a sandbox purchase from Settings > See the plans; the steps are in the review notes. If it would help, we can send a screen recording of the whole flow, from sign-in to purchase, marking, restore and account deletion.
```

### If Apple asks why an account is needed

```text
Albus's study plans and marking are generated on our server by an AI model, and each has a per-account allowance (for example 5 AI plans a week on the free plan). The account is what those allowances and the subscription belong to, and what the student deletes in Settings > Delete account. Sign in with Apple is the only method, it takes one tap, and the student can hide their email address. The app cannot produce an AI plan or a marking without a server request, so there is no account-free mode that would offer the same features.
```

## Age rating

Apple works out the rating from the questionnaire. These are the answers the
code supports. If the live form words a question differently, answer by the
"why" column.

| Question | Answer | Why |
| --- | --- | --- |
| Parental controls | No | No parent role or parent-managed limits. |
| Age assurance | No | The sign-in screen states an age rule; nothing verifies it. |
| Unrestricted web access | No | Tools open in the browser outside the app. There is no in-app browser. |
| User-generated content | No | Tasks, rubrics and work are private to the student. Nothing is shared or shown to others. |
| Social media | No | No feed, profiles, followers or sharing. |
| Social media switched off for under-13s | No | There is no social feature to switch off. |
| Shared location | No | Albus never asks for the phone's location. |
| Dating and relationships | No | No contact between people. |
| Messaging and chat | No | No communication between people. Students do not chat with the AI either: they receive a plan or feedback. |
| Advertising | No | No ads and no ad SDK. |
| Profanity or crude humour | None | Reminders are deadpan and contain no profanity (`Corpus*.swift`). |
| Horror or fear themes | None | |
| Alcohol, tobacco or drug use or references | None | |
| Medical or treatment information | None | |
| Health or wellness topics | None | The Tools list links to a few wellbeing websites. Albus has no health content of its own. |
| Mature or suggestive themes | None | |
| Sexual content or nudity | None | |
| Graphic sexual content and nudity | None | |
| Cartoon or fantasy violence | None | |
| Realistic violence | None | |
| Prolonged graphic or sadistic realistic violence | None | |
| Guns or other weapons | None | |
| Gambling | No | |
| Simulated gambling | None | |
| Contests | None | |
| Loot boxes | No | |

Two things the questionnaire cannot settle, for the owner to know:

- AI feedback is written about whatever a student submits. A refusal by the
  model is shown as a refusal (`anthropic.ts`), but nobody has reviewed a
  sample of real output for mature content. No paid model call was made for
  this document.
- The sign-in screen and the terms say students must be 13 or older, and under
  16 need a parent's or guardian's agreement. The rating Apple works out from
  these answers is lower, and Apple asks for a higher one when an app's own
  terms set a higher age. So on the last step choose **Override to Higher Age
  Rating** and **13+**. It applies in every country.

Do not choose the Kids category.

## Export compliance and content rights

- Encryption: the app uses only the operating system's encryption (HTTPS and
  the Keychain). `ITSAppUsesNonExemptEncryption` is `NO` in the build, so App
  Store Connect should not ask. If it does, the app qualifies for the
  exemption. See `verification.md`.
- Content rights: the Tools list shows other companies' names, each only to
  identify the website it opens. So the answer to "does the app contain, show
  or access third-party content" is Yes. The next question asks you to confirm
  you have the rights to it. That confirmation is yours to make, not something
  this document can settle. What the code does: each of the 221 tools shows its
  name, one line written for Albus, and, before it opens, the site's address.
  No tool has a logo, a letter, an icon or a colour. The only picture file in
  the app's own code is its icon. The cactus, on the Tools tab, elsewhere in the
  app and in notifications, is Albus's own and is drawn by the app. Builds 1.0
  (1) to (7) showed 170 of the sites' own logos; they were removed on 26 December
  because Albus had no permission to use them (guideline 5.2.1). Two sets of
  tests guard against one coming back; `scripts/tools/README.md` says what each
  covers.
- Trader status under the EU's Digital Services Act is the account holder's to
  answer in App Store Connect, and is not settled here.
