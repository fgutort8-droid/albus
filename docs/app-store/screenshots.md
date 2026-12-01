# Screenshots

Written 16 November 2026, updated 30 November. **Draft listing screenshots
exist** in `Albus AI/3 App Store/Listing screenshots/` (Home, an opened rubric,
the focus timer, and an optional month view), taken on 30 November from `main`
at `33128e0` plus the task-type label fix. The marking result (4) is still
missing: it needs a sandbox purchase on TestFlight. The two in
`Albus AI/3 App Store/Review screenshots/` are paywall captures for the
subscription review, from September; they predate the paywall wording in #48,
so retake them too.

Take the final set from the build that will be submitted, after every wording
or label change has merged. A screenshot taken earlier can show text the app no
longer has. `Listing screenshots/how-they-were-made/` has the script that
retakes them in a few minutes.

**What changed on 30 November.**

- The Home cards read "PROBLEM_SET" and "LAB_REPORT" (the stored values) until
  the label fix. Screenshot 1 needs a build with that fix.
- The task screen (old screenshot 2) is left out. Under each step it shows
  other companies' tool logos (Scrivener, Ulysses, Gemini), which is the same
  trademark question as the Tools tab. The set is now five: Home, rubric,
  focus, marking, and the month if it looks full enough.
- The month view is optional. The planner puts sessions in the first days, so a
  month of sample work shows dots on only three days. It is only worth using
  with more tasks, or on a day when more of them fall in the month.

## Size

One set, 6.9-inch, portrait, 1320 × 2868 pixels, no transparency. App Store
Connect scales it down for smaller iPhones. Use the **iPhone 17 Pro Max**
simulator (`8B7631E9-1DA0-4933-848E-A643A2F469CD`), whose screenshots are that
size. Check each file's size before uploading:

```bash
sips -g pixelWidth -g pixelHeight -g hasAlpha screenshot.png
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
| 4 | Marking result (GradeResultView) | not taken | A real result from a sandbox marking: estimated mark, criteria, what to improve | `Feedback on your work, on Plus and Pro` |
| 5 | Month calendar (MonthCalendarScreen), optional | `optional-month.png` (taken) | Deadlines and study days across the month | `See the whole month at a glance` |

Why these and not others:

- **Not the Tools tab.** It is a wall of other companies' logos. Showing them
  in the App Store's own artwork invites a trademark question in review, and
  the tools are other websites, not Albus. The listing describes them in words.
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

Both need the TestFlight build and a sandbox Apple Account:

- Screenshot 4: buy Plus in the sandbox, mark a short invented essay against
  the rubric from screenshot 2, and capture the result.
- Review screenshots, one per product: open the plans screen with that plan
  and billing period selected, and capture it. These go with each product in
  App Store Connect, not in the listing.
