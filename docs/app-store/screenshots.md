# Screenshots

**All of these show the look before the redesign of 29 December 2026**, the four
subscription review screenshots included. Take them again from the first build
with the new look, before submitting it.

Written 16 November 2026, updated 7 December. **Listing screenshots exist**
in `Albus AI/3 App Store/Listing screenshots/`: Home, an opened rubric, the
focus timer and an optional month view (the `Build 4 (6 Dec)` folder holds
the retakes from build 4), plus the marking result, `4-marking.png`, taken
on 7 December (see below). The four subscription review screenshots are in
`Albus AI/3 App Store/Review screenshots/Build 6 (7 Dec)/`, taken the same
day. The two September files beside them are out of date.

Take the final set from the build that will be submitted, after every wording
or label change has merged. A screenshot taken earlier can show text the app no
longer has. `Listing screenshots/how-they-were-made/` has the script that
retakes them in a few minutes.

**What changed on 30 November.**

- The Home cards read "PROBLEM_SET" and "LAB_REPORT" (the stored values) until
  the label fix. Screenshot 1 needs a build with that fix.
- The task screen (old screenshot 2) is left out. Under each step it showed
  other companies' tool logos (Scrivener, Ulysses, Gemini). The logos were
  removed on 26 December, but it still names the tools, so it stays out for the
  same reason as the Tools tab. The set is now five: Home, rubric,
  focus, marking, and the month if it looks full enough.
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
cp 1-home.png upload-1-home.png && sips --resampleHeight 2622 upload-1-home.png && sips --cropToHeightWidth 2622 1206 upload-1-home.png
```

```bash
sips -g pixelWidth -g pixelHeight -g hasAlpha upload-1-home.png
```

## The set, in order

Five screenshots, or four without the month. The caption is optional text to
put above the app's screen if a designed frame is used; each one is true of the
app as it is. With no frame, upload the plain captures in the same order.

| # | Screen | File | What must be on it | Caption |
| --- | --- | --- | --- | --- |
| 1 | Home | `1-home.png` (taken) | Three or four tasks in different subjects, today's session | `Your deadlines, planned into your week` |
| 2 | Rubrics tab, with a rubric opened | `2-rubric.png` (taken) | A rubric with four criteria | `Plans that follow your mark scheme` |
| 3 | Focus timer (FocusModeScreen) | `3-focus.png` (taken) | A step running | `One step at a time` |
| 4 | Marking result (GradeResultView) | `4-marking.png` (taken 7 Dec) | A real result from a sandbox marking: estimated mark, criteria, what to improve | `Feedback on your work, on Plus and Pro` |
| 5 | Month calendar (MonthCalendarScreen), optional | `optional-month.png` (taken) | Deadlines and study days across the month | `See the whole month at a glance` |

Why these and not others:

- **Not the Tools tab.** It is a list of other companies' product names. Showing
  them in the App Store's own artwork invites a trademark question in review,
  and the tools are other websites, not Albus. The listing describes them in
  words.
- **Not the paywall, the sign-in screen or Settings.** They show nothing a
  student would choose the app for.
- **Screenshot 4 says "on Plus and Pro"**, because marking is paid and the
  screenshot must not suggest it is free. It needs a genuine result: a
  sandbox purchase on a TestFlight build, then one marking. Never a made-up
  score, and never one written by hand into the app. If no real result is
  available in time, leave it out and upload the rest.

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
   `xcrun simctl io 8B7631E9-1DA0-4933-848E-A643A2F469CD screenshot 1-home.png`.
6. Look at every image before uploading: no debug text, no placeholder, and
   the plan reads sensibly.

These steps are made by the phone's own planner, which is real app output.
Albus may show a short note saying the plan was made on the phone; that is
true and can stay in the picture. No caption may say these steps were written
by AI.

## Screenshot 4 and the subscription review screenshots

Both were taken on 7 December 2026, after build 1.0 (6) was uploaded from
`main` at `2fa6c26`. Build 1.0 (7) (`9864782`, #81) changes only the sign-in
screen and Settings, and build 1.0 (8) only the study tools, on the Tools tab
and under a task's steps. No screenshot shows any of those, so all of them still
match.

**Screenshot 4** is a real marking made on the owner's iPhone on build 6 and
saved as `4-marking.png` (1320 × 2868, no transparency). It shows 7/16: an
essay about the First World War, marked against a theatre rubric, so the card
says the work answers a different assignment. The owner chose to keep it. To
replace it, mark an essay against a rubric it matches. Nothing on the picture
was changed; only its format. The phone's capture was 1170 × 2532 with
transparent screen corners, so the corners were filled from their neighbours,
the picture was scaled by 1.1327 and trimmed by 5 pixels across, and it was
saved as an opaque sRGB PNG (`how-they-were-made/fit.swift` in the listing
folder does this). It is a little softer than the simulator captures, and its
status bar shows the real time and battery, not a full battery. The sign-in
sheet would not work in the simulator (Apple's sheet said there was no
network while the Mac was online), so the simulator could not make a real
marking.

**The four review screenshots** (`plus-monthly`, `plus-yearly`, `pro-monthly`,
`pro-yearly`, each 1320 × 2868) came from the simulator, and they show the
App Store's own prices. The debug switch `-albus.debug.assumeSignedIn` makes
`PurchaseConfig.apiKey` return nil, so the plans screen then shows only
placeholder monthly prices and no Yearly choice. To get real prices, use a
throwaway debug worktree of the final commit and do not commit anything from
it:

1. Remove the `-albus.debug.assumeSignedIn` clause from
   `PurchaseConfig.apiKey(info:arguments:isDebug:)`.
2. Build for the iPhone 17 Pro Max simulator with the production RevenueCat
   key (read from a previous archive's `Info.plist`, never printed) as
   `REVENUECAT_API_KEY`, and `REVENUECAT_TEST_API_KEY=""` so the test key is
   not used.
3. Launch with `-albus.debug.assumeSignedIn -albus.debug.forcePlan free
   -albus.profile.onboarded YES -albus.debug.skipNotificationPrompt
   -albus.ai.allowed NO -albus.debug.openSettings`, tap See the plans, choose
   each plan and period, and capture each with `simctl io … screenshot`.

This fetches prices only and buys nothing, but it leaves a test customer in
RevenueCat (app user ID `00000000-0000-0000-0000-000000000001`). The prices
are US dollars because the simulator's store is the US one: Plus $8.99 a
month or $89.99 a year, Pro $14.99 or $149.99, Yearly "Save 16%". Delete the
worktree afterwards.
