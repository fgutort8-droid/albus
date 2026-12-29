# App Privacy answers

Written 16 November 2026, checked against `main` at `1509386` with the open
pull requests merged on top, and against the privacy policy dated 4 November
(`website/privacy/index.html`). Production settings were not inspected.

**Updated 7 December 2026 for PostHog usage counts** (`Analytics.swift`): one
more data type, Other Usage Data, and a second purpose on Product Interaction.
The policy is dated 7 December. Nothing else on this page changed.

**Updated 27 December 2026** for what RevenueCat and Supabase work out from the
IP address: one more data type, Coarse Location, and a second purpose on
Purchase History, as RevenueCat's own guide asks. The app's manifest changed
with it, from build 9.

App Store Connect asks these in order. Each answer below says what to tick.

## 1. Data collection

**Do you or your third-party partners collect data from this app?** Yes.

## 2. Data types to tick

Tick exactly these ten. They are the ten in the app's privacy manifest
(`ios/App/Albus/PrivacyInfo.xcprivacy`), which `scripts/verify-app-privacy.py`
checks against the built app.

| Section in App Store Connect | Tick | What it is in Albus |
| --- | --- | --- |
| Contact Info | **Email Address** | The address Sign in with Apple shares, which can be a private relay address. Kept with the account: Supabase matches a sign-in to it, and we use it to find the account when the student writes to support. Albus sends no newsletters or marketing. |
| User Content | **Other User Content** | Task details, subjects, saved rubrics, notes, marking results with their quotes (up to 400 characters each), work titles, the text sent to Anthropic for a plan or a marking (for a marking, including the rubric's total marks), and which of a rubric's criteria the student chose to be marked on. |
| Identifiers | **User ID** | The account's random identifier, and the identifier Apple makes for Albus. RevenueCat is given the account identifier too. The Apple refresh token kept at sign-in (in Vault, encrypted) belongs here too: it is tied to the account, used only to revoke Sign in with Apple when the account is deleted, and deleted with it. After a deletion, an HMAC of the Apple identifier (pepper in Vault) stays linked to the deleted account's AI request records from its last 30 days, until each is 30 days old, so signing in again with the same Apple ID cannot reset limits. |
| Identifiers | **Device ID** | The identifier Apple gives apps from one developer (IDFV), sent to stop repeated free accounts and stored only as a keyed one-way code. Not the advertising identifier. |
| Purchases | **Purchase History** | Subscription product, dates, status and transaction identifiers, from RevenueCat, whose dashboard also adds them up. |
| Location | **Coarse Location** | Worked out from the IP address, never from the phone's location, which Albus doesn't ask for. RevenueCat keeps the country each account was last seen in; Supabase's request logs can hold the rough place for up to a week. |
| Usage Data | **Product Interaction** | A record of each AI request: its kind, model, size and cost, used to apply plan limits and to cap spending. No content. Also, since 7 Dec 2026, the anonymous usage counts sent to PostHog (a task was added, a plan was made, the plans screen opened, a purchase, a marking, a focus timer). Those carry no name, account or content. |
| Usage Data | **Other Usage Data** | The version of Albus and of iOS, the kind of device and a random session code, which ride on each PostHog usage count. PostHog's own manifest declares this type, so Albus does too. |
| Diagnostics | **Other Diagnostic Data** | Short security and error records: which feature, an error code, a refusal kind. No content. |
| Other Data | **Other Data Types** | The network part of the IP address, stored only as a keyed one-way code, for abuse prevention. |

Leave every other type unticked. The ones a reviewer might expect, and why
they are not ticked:

| Type | Why not |
| --- | --- |
| Name | Sign in with Apple is asked for the email only, never the name (`SignInScreen.swift`). The optional name typed in onboarding stays on the phone, for the greeting (`Preferences.firstName`). |
| Photos or Videos | A photo or PDF is turned into text on the phone (`WorkExtractor`). Only the text is sent. |
| Precise Location | Albus never asks for the phone's location. |
| Customer Support | There is no support form in the app. A support email goes through the student's own mail app. See the note at the end. |
| Crash Data, Performance Data | No crash reporter. PostHog's crash capture is off (`errorTrackingConfig.autoCapture = false`). PostHog 3.98.2 does bundle PLCrashReporter (`PostHog_PHPLCrashReporter.bundle` in the archive), and that library's own manifest declares Crash Data and Other Diagnostic Data (App Functionality, not linked). The SDK starts it only through its error-tracking integration, which it installs only when `autoCapture` is true (`PostHogConfig.getIntegrations`); PostHog's remote config can switch an installed one off but cannot install one. So the crash reporter collects nothing: Crash Data stays unticked and out of Albus's manifest. Other Diagnostic Data is still ticked and declared (linked, App Functionality, row above), but only for Albus's own security and error records; the crash reporter adds nothing to it. A privacy report made from the archive in Xcode may still list the library's two types as unlinked, because it gathers every bundled manifest. Supabase's SDK includes OpenTelemetry's API only to pass a trace header from a span the app starts; Albus starts none and has no exporter. |
| Browsing History, Search History | Study tools open in the browser outside Albus. Searching the tool list happens on the phone. |
| Payment Info | Apple takes the payment. Albus never sees card details. |

## 3. For each ticked type

App Store Connect asks three questions per type. The answers are the same for
all but four of them:

| Question | Answer |
| --- | --- |
| Purposes | **App Functionality** only. Not Analytics, not Product Personalization, not Developer's Advertising or Marketing, not Third-Party Advertising. |
| Is it linked to the user's identity? | **Yes.** Every one is stored with, or can be matched to, the account. Hashing the device identifier or the IP address does not make it unlinked, because the code is kept with the account. |
| Is it used for tracking? | **No.** Nothing is combined with other companies' data for advertising, and nothing goes to a data broker. |

Purchase History and Coarse Location differ because of RevenueCat, and the two
Usage Data types because of PostHog:

| Type | Purposes | Linked? | Tracking? |
| --- | --- | --- | --- |
| Purchase History | **App Functionality** and **Analytics** | **Yes.** | **No.** |
| Coarse Location | **App Functionality** and **Analytics** | **Yes.** RevenueCat keeps the country with the account's identifier. | **No.** |
| Product Interaction | **App Functionality** and **Analytics** | **Yes.** App Store Connect takes one answer per type, and the AI request records on this type are linked. The PostHog counts themselves are not: no `identify` call, no person profile, a random id replaced on sign-out. | **No.** |
| Other Usage Data | **Analytics** only | **No.** Not tied to the account. | **No.** |

PostHog's counts are first-party analytics. They are not combined with other
companies' data and PostHog is not given anything to build a profile (it is
configured with `personProfiles = .never`), so they are not tracking in
Apple's sense and `NSPrivacyTracking` stays false. The sign-in screen tells
the student before the first count and "Share usage counts" in Settings switches
it off.

Why App Functionality covers the security and cost records: Apple's
definition includes preventing fraud, implementing security measures and
minimising server costs.

## 4. Partners

The answers above already include them.

- **PostHog** (EU Cloud, `eu.i.posthog.com`): receives the usage counts in
  `AnalyticsEvent`, nothing else. Only those nine event names and a short list
  of properties leave the phone (`AnalyticsFilter`), and the device's name,
  language, screen size and network are stripped. Its own manifest declares
  Product Interaction and Other Usage Data, unlinked, for Analytics; the app's
  matches. Session replay, surveys, crash capture, screen views and autocapture
  are off. Counting starts only after the sign-in screen has shown its notice
  (`Analytics.noticeWasShown`), so a student whose session is restored when
  Albus updates is not counted until they next sign in. Needs "Discard client IP data" switched on in the PostHog project
  (a setting on PostHog's side, which cannot be checked from the repo). The
  SDK also downloads its own settings from `eu-assets.i.posthog.com` (a GET
  with the project token in the address and no body; 3.98.2 has no switch for
  it). `AnalyticsOutgoingTests` pins that this is the only request besides
  event batches to `eu.i.posthog.com`; the privacy policy says it shows the
  IP address for that moment.
- **RevenueCat**: its SDK's own manifest declares Purchase History only, and its
  [App Privacy guide](https://www.revenuecat.com/docs/platform-resources/apple-platform-resources/apple-app-privacy)
  asks for App Functionality and Analytics on it, and says Coarse Location may
  apply to the country it works out. In Albus both are linked, because every
  signed-in account's identifier is given to RevenueCat at launch
  (`PurchaseService.identify`), whether or not the student ever subscribes.
- **Anthropic**: receives the plan or marking text from the server, not from
  the app. Covered by Other User Content. The app asks first (guideline
  5.1.2(i)): `AIPermissionView`, in onboarding before the first plan and once
  for anyone who joined earlier. Without a yes nothing is sent; plans are made
  on the phone and marking stays off. "Plans and marking with AI" in Settings
  changes the answer.
  What a marking sends: the work's text, its title (or its file's name, for
  work that isn't one of the student's tasks), the task's type, the rubric with
  its total marks, and the criteria ticked. The in-app disclosure
  (`AIPermissionView`) and the privacy policy list exactly that. Since the
  Grader's scale question was removed (6 Dec 2026), the app sends no typed
  note about how the result should be shown; TestFlight builds 1–5 still can,
  the server still accepts one, and the privacy policy says so. The note only
  ever reached the prompt and the reuse fingerprint (`work_hash`), never a
  stored column.
- **Supabase**: hosts the database and functions. Its own logs can keep IP
  addresses, the rough place they point to, the email address of a sign-in and
  request details, for 1 day on its Free plan and 7 on Pro; the privacy policy
  says so. Those logs were not inspected (no production access).

## 5. Support email

The policy names a support address. A student who writes there chooses to, in
their own mail app, and Albus collects nothing through the app. That is why
Customer Support and Name are not ticked. If Albus ever adds a support form or
a "contact us" screen that sends from inside the app, tick Customer Support
(and Name, if it asks for one).

## 6. After answering

The App Store's privacy summary will read roughly: "Data Linked to You:
Contact Info, User Content, Identifiers, Purchases, Location, Usage Data,
Diagnostics, Other Data", "Data Not Linked to You: Usage Data" and "Data Used to Track You:
none". That matches the policy's "No ads, no advertising identifier and no
tracking across apps or websites".

Re-check this page if any of these change: a new SDK, a new `AnalyticsEvent`,
a support form, crash reporting, or anything that sends a photo or file
instead of its text.
