# Screenshots

Written 16 November 2026, updated 30 December. **Every picture on the listing and
on the subscriptions shows the new look** (`aee3d81`, #87, the code in build 1.0
(11)):

- **The four listing pictures** are in `Albus AI/2 Design/App Store screenshots
  (29 Dec, new look)/`, in both sizes, and on the listing since 29 December. The
  `how-they-were-made` folder there has the plain captures, the frame and the
  sample work.
- **The four subscription review screenshots** are in `Albus AI/3 App
  Store/Review screenshots/Build 11 (30 Dec)/`, and on the four subscriptions
  since 30 December.

The older sets beside them (28 December, `Listing screenshots/` with the optional
month, and `Build 6 (7 Dec)`) show the look before the redesign. Do not upload
them.

Take the final set from the build that will be submitted, after every wording
or label change has merged. A screenshot taken earlier can show text the app no
longer has.

**What changed on 30 November.**

- The Home cards read "PROBLEM_SET" and "LAB_REPORT" (the stored values) until
  the label fix. Screenshot 1 needs a build with that fix.
- The task screen (old screenshot 2) is left out. Under each step it showed
  other companies' tool logos (Scrivener, Ulysses, Gemini). The logos were
  removed on 26 December, but it still names the tools, so it stays out for the
  same reason as the Tools tab. The set is now Home, rubric, focus and
  marking, and the month if it looks full enough.
- The month view is optional. The planner puts sessions in the first days, so a
  month of sample work shows dots on only three days. It is only worth using
  with more tasks, or on a day when more of them fall in the month.

## Size

Two sizes, both portrait and without transparency:

- **Listing screenshots: 1206 × 2622.** App Store Connect's required slot,
  "iPhone with Dynamic Island (medium display)", took that size on 8 December
  2026 (or 1179 × 2556) and refused 1320 × 2868. Apple uses this one set for
  every iPhone.
- **Subscription review screenshots: 1320 × 2868**, as captured.

Capture on the **iPhone 17 Pro Max** simulator
(`8B7631E9-1DA0-4933-848E-A643A2F469CD`), whose screenshots are 1320 × 2868. For
the listing, make a smaller copy and check it before uploading:

```bash
cp 1-plan.png upload-1-plan.png && sips --resampleHeight 2622 upload-1-plan.png && sips --cropToHeightWidth 2622 1206 upload-1-plan.png
```

```bash
sips -g pixelWidth -g pixelHeight -g hasAlpha upload-1-plan.png
```

## The set, in order

Four pictures are on the listing. The month is an optional fifth and was not
taken again in the new look. The caption stands above the phone in the frame;
each one is true of the app as it is.

| # | Screen | File | What must be on it | Caption |
| --- | --- | --- | --- | --- |
| 1 | Home | `1-plan.png` (taken 29 Dec) | Three or four tasks in different subjects, today's session | `Your deadlines, planned into your week` |
| 2 | Rubrics tab, with a rubric opened | `2-rubric.png` (taken 29 Dec) | A rubric with four criteria | `Plans that follow your mark scheme` |
| 3 | Focus timer (FocusModeScreen) | `3-focus.png` (taken 29 Dec) | A step running | `One step at a time` |
| 4 | Marking result (GradeResultView) | `4-marking.png` (taken 29 Dec) | A real result from a sandbox marking: estimated mark, what to change | `Feedback on your work`, and under it `With Plus and Pro` |
| 5 | Month calendar (MonthCalendarScreen), optional | `optional-month.png` (old look: take it again before using it) | Deadlines and study days across the month | `See the whole month at a glance` |

Why these and not others:

- **Not the Tools tab.** It is a list of other companies' product names. Showing
  them in the App Store's own artwork invites a trademark question in review,
  and the tools are other websites, not Albus. The listing describes them in
  words.
- **Not the paywall, the sign-in screen or Settings.** They show nothing a
  student would choose the app for.
- **Screenshot 4 says "With Plus and Pro"**, because marking is paid and the
  screenshot must not suggest it is free. The mark and every word on it must
  come from a real marking: never a made-up score or comment. A real result may
  be copied word for word into a throwaway build to show it in a newer look (see
  below). If no real result is available, leave it out and upload the rest.

## Content to type in

Use invented tasks and subjects. No real names, schools or teachers. Deadlines
must be in the future on the day of capture, and spread over two or three
weeks so the plan has something to show. For example:

| Subject | Task | Deadline | Estimate |
| --- | --- | --- | --- |
| History | Essay: causes of the First World War | in 12 days | 6 hours |
| Biology | Lab report: enzyme activity | in 6 days | 3 hours |
| Maths | Problem set 4 | in 3 days | 2 hours |
| English | Read chapters 5–8 and write notes | in 9 days | 4 hours |

For screenshot 2, a rubric such as "Essay rubric" with criteria "Argument",
"Use of evidence", "Structure" and "Style", each out of 5.

## How to capture without an account (screenshots 1, 2, 3 and 5)

This uses a Debug build and makes no server calls, so nothing is paid for and
no account is made. The debug switches below are compiled out of the release
build (`#if DEBUG`).

1. In a worktree of the final commit, copy `ios/App/Config.example.xcconfig`
   to `ios/App/Config.xcconfig` (the example has no keys, so the app has no
   server and its phone planner makes every plan), then run
   `xcodegen generate --spec project.yml` in `ios/`.
2. Build for the iPhone 17 Pro Max simulator and launch with
   `-albus.debug.assumeSignedIn -albus.debug.forcePlan pro
   -albus.debug.skipNotificationPrompt -albus.profile.onboarded YES`.
   `forcePlan pro` only lifts the open-task limit so four tasks fit; it buys
   nothing.
3. Set the simulator's clock in the status bar to the real time of day (the greeting and "Happening now" use the real clock, so a 9:41 status bar disagrees with them) and full battery:
   `xcrun simctl status_bar 8B7631E9-1DA0-4933-848E-A643A2F469CD override --time "$(date +%H:%M)" --batteryState charged --batteryLevel 100`.
4. Add the tasks above with + on Home, and the rubric on the Rubrics tab.
5. Capture each screen with
   `xcrun simctl io 8B7631E9-1DA0-4933-848E-A643A2F469CD screenshot 1-plan.png`.
6. Look at every image before uploading: no debug text, no placeholder, and
   the plan reads sensibly.

These steps are made by the phone's own planner, which is real app output.
Albus may show a short note saying the plan was made on the phone; that is
true and can stay in the picture. No caption may say these steps were written
by AI.

## Screenshot 4 and the subscription review screenshots

Taken from `main` at `aee3d81`, the code in build 1.0 (11): screenshot 4 on 29
December 2026, the review screenshots on 30 December.

**Screenshot 4** shows a real marking, made on the owner's iPhone on build 6 on
7 December: 7/16, an essay about the First World War marked against a theatre
rubric, so the card says the work answers a different assignment. The owner
chose to keep it. To replace it, mark an essay against a rubric it matches.

The simulator cannot sign in, so it cannot make a real marking. With the owner's
agreement, the mark and the words were copied one for one from the phone's own
screenshot of 7 December into a throwaway build, and the marking page was
captured there. That screenshot cut off the reason for the second change, so
nothing was written in its place; on this picture it lies below the screen's
edge. The seed is `StoreSeed.swift` in `how-they-were-made`. Never commit it.

**The four review screenshots** (`plus-monthly`, `plus-yearly`, `pro-monthly`,
`pro-yearly`, each 1320 × 2868) came from the simulator, and they show the
App Store's own prices. The debug switch `-albus.debug.assumeSignedIn` makes
`PurchaseConfig.apiKey` return nil, so the plans screen then shows only
placeholder monthly prices and no Yearly choice. To get real prices, use a
throwaway debug copy of the final commit and do not commit anything from it:

1. Export the final commit to a scratch folder (`git archive`). It has no local
   config and no Xcode project, so do step 1 of the section above there: copy
   the example config to `ios/App/Config.xcconfig` and run `xcodegen generate
   --spec project.yml` in `ios/`. Then remove the `-albus.debug.assumeSignedIn`
   clause from `PurchaseConfig.apiKey(info:arguments:isDebug:)`.
2. Build for the simulator with the production RevenueCat key (read from a
   previous archive's `Info.plist`, never printed) as `REVENUECAT_API_KEY`, and
   `REVENUECAT_TEST_API_KEY=""` so the test key is not used.
3. Launch with `-albus.debug.assumeSignedIn -albus.debug.forcePlan free
   -albus.profile.onboarded YES -albus.debug.skipNotificationPrompt
   -albus.ai.allowed NO -albus.debug.openSettings`, tap See the plans, choose
   each plan and period, and capture each with `simctl io … screenshot`.

This fetches prices only and buys nothing, but it leaves a test customer in
RevenueCat (app user ID `00000000-0000-0000-0000-000000000001`). The prices
are US dollars because the simulator's store is the US one: Plus $8.99 a
month or $89.99 a year, Pro $14.99 or $149.99, Yearly "Save 16%". Prices only
load under the app's real bundle ID, so use a new, temporary iPhone 17 Pro Max
simulator to leave the app on the usual one alone. Delete that simulator, the copy and its key
afterwards.
