import SwiftUI
import SwiftData
import AlbusCore

/// The fourth tab, and the answer to two questions a student could not ask
/// before: *what am I on*, and *where do I change this*.
///
/// Every setting in the app was previously reachable only by finding one small
/// button on Home.
struct SettingsScreen: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(EntitlementService.self) private var entitlements
    @Environment(Preferences.self) private var preferences
    @Environment(SessionService.self) private var session
    @Environment(PurchaseService.self) private var purchases
    @Environment(FocusSession.self) private var focus
    @Environment(NotificationCoordinator.self) private var notifications
    @Environment(LocalAccount.self) private var localAccount
    @Environment(\.openURL) private var openURL
    @Query(sort: \Course.displayName) private var courses: [Course]

    @State private var showingPaywall = false
    @State private var showingAccountDeletion = false
    @State private var showingSaveAccount = false
    @State private var confirmingSignOut = false
    @State private var isSigningOut = false
    @State private var signOutError: String?
    @State private var isRestoring = false
    @State private var purchaseNotice: PurchaseFlow.Notice?
    @State private var showingLicences = false

    var body: some View {
        @Bindable var preferences = preferences

        WindowPage(WindowLook(top: .title("Settings"))) {
            plan
            profile($preferences)
            if !courses.isEmpty { subjects }
            switches
            if session.signInMethod == .anonymous { unsaved }
            everythingElse
            TextLink("Delete account", color: Tokens.Palette.red, style: .bodyStrong) {
                showingAccountDeletion = true
            }
            .accessibilityIdentifier("deleteAccount")
            .padding(.leading, Tokens.Space.inside)
            .padding(.top, 6)
        }
        .sheet(isPresented: $showingPaywall) { PaywallScreen() }
        .sheet(isPresented: $showingAccountDeletion) { AccountDeletionScreen() }
        .sheet(isPresented: $showingSaveAccount) { SignInScreen(savingAccount: true) }
        .sheet(isPresented: $showingLicences) { LicencesSheet() }
        .question("Sign out?",
                  message: "Your tasks stay on this phone and come back when you sign in again with the same account.",
                  isPresented: $confirmingSignOut,
                  choices: [DialogChoice(title: "Sign out") { signOut() }, .cancel()])
        .task { await entitlements.refresh() }
        .refreshable { await entitlements.refresh() }
    }

    // MARK: - Plan

    /// What they are on, what is left of it, and the way to change it.
    ///
    /// The meters read the same `my_plan()` call the gate enforces, so the
    /// number here cannot disagree with the number that refuses a request —
    /// which is exactly the bug migration 0033 existed to fix on one feature
    /// and this screen would otherwise reintroduce on four.
    private var plan: some View {
        VStack(spacing: Tokens.Space.betweenBoxes) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(entitlements.plan.displayName)
                        .style(.sheetTitle)
                        .foregroundStyle(Tokens.Palette.ink)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    // Free's price is its name: "Free … Free" said nothing
                    // the first word hadn't.
                    if entitlements.isPaid {
                        Text("Reference: \(entitlements.plan.priceLabel)/month")
                            .style(.line.digits)
                            .foregroundStyle(Tokens.Palette.grey)
                    }
                }
                if let renews = entitlements.plan.expiresAt, entitlements.isPaid {
                    Text("Access until \(renews.formatted(date: .abbreviated, time: .omitted))")
                        .style(.line.digits)
                        .foregroundStyle(Tokens.Palette.grey)
                }

                VStack(spacing: 0) {
                    allowanceRow("Active tasks", entitlements.plan.tasks)
                    if let aiPlans = entitlements.plan.aiPlans {
                        allowanceRow(aiPlans.isUnlimited ? "AI plans (fair use)" : "AI plans", aiPlans,
                                     unit: "this week")
                    }
                    allowanceRow("Marking", entitlements.plan.grader, unit: "this week")
                    allowanceRow("Synced rubrics", entitlements.plan.rubrics)
                }
                .padding(.top, 8)
                .padding(.bottom, 14)

                // One main button on the page: saving an account that could be
                // lost comes before changing a plan.
                AlbusButton(title: entitlements.isPaid ? "Change plan" : "See the plans",
                            kind: session.signInMethod == .anonymous ? .soft : .main) {
                    showingPaywall = true
                }

                // Cancelling lives in Apple's subscription settings; this
                // is the shortest honest way there. Restore is for a new
                // phone, which Albus sees as a new account.
                HStack(spacing: 28) {
                    if entitlements.isPaid {
                        TextLink("Manage subscription") {
                            Task {
                                await PurchaseFlow.manageSubscription(purchases: purchases) {
                                    openURL($0)
                                }
                            }
                        }
                    }
                    if isRestoring {
                        WorkingLine(text: "Restoring…")
                    } else {
                        TextLink("Restore purchases") { restorePurchases() }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 6)
                .padding(.bottom, -10)
            }
            .box()

            if entitlements.refreshFailed {
                EntitlementRefreshNotice()
            }
            if let purchaseNotice {
                if purchaseNotice.tone == .good {
                    HStack(spacing: 12) {
                        DoneTick()
                        Text(purchaseNotice.text)
                            .style(.bodyBold)
                            .foregroundStyle(Tokens.Palette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .box()
                    .accessibilityElement(children: .combine)
                    .onAppear { AccessibilityNotification.Announcement(purchaseNotice.text).post() }
                } else {
                    ProblemBox(sentence: purchaseNotice.text)
                }
            }
        }
        // The plan warning arrives and leaves with its own short move, and
        // what is below makes room smoothly; nothing changes the flag inside
        // an animation of its own.
        .animation(Tokens.Motion.quick, value: entitlements.refreshFailed)
    }

    private func restorePurchases() {
        guard !isRestoring else { return }
        purchaseNotice = nil
        Task {
            isRestoring = true
            defer { isRestoring = false }
            purchaseNotice = await PurchaseFlow.restore(purchases: purchases,
                                                        entitlements: entitlements)
        }
    }

    /// One metered line. Three states, because there are genuinely three:
    /// not on this plan, unlimited, or a number left.
    private func allowanceRow(_ label: String,
                              _ allowance: EntitlementService.Allowance,
                              unit: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .style(.body)
                .foregroundStyle(Tokens.Palette.ink)
            Spacer(minLength: 0)

            // `isIncluded` before `remaining`, always. A limit of zero has a
            // remaining of zero, and rendering "0 left" to somebody who never
            // had any promises a Monday that is not coming.
            if !allowance.isIncluded {
                Text("Not included")
                    .style(.body)
                    .foregroundStyle(Tokens.Palette.grey)
            } else if allowance.isUnlimited {
                Text("No plan limit")
                    .style(.bodyStrong)
                    .foregroundStyle(Tokens.Palette.ink)
            } else if let left = allowance.remaining, let limit = allowance.limit {
                Text("\(left) of \(limit) left\(unit.map { " \($0)" } ?? "")")
                    .style(left > 0 ? .bodyStrong.digits : .bodyBold.digits)
                    .foregroundStyle(left > 0 ? Tokens.Palette.ink : Tokens.Palette.red)
            }
        }
        .frame(minHeight: 34)
        .accessibilityElement(children: .combine)
    }

    // MARK: - You

    /// The answers onboarding asked for, editable afterwards -- they were
    /// write-once until now, so a wrong tap on first launch was permanent.
    @ViewBuilder private func profile(_ preferences: Bindable<Preferences>) -> some View {
        SectionTitle("You")
        Field("Name") {
            FieldInput(label: "Name", prompt: "Your name", text: preferences.name)
                .textInputAutocapitalization(.words)
        }
        HStack(spacing: 10) {
            // One programme is not a question, so the control hides
            // itself rather than presenting a list of length one.
            if Preferences.Program.offered.count > 1 {
                MenuField(label: "Programme",
                          options: Preferences.Program.offered.map { (value: $0, title: $0.rawValue) },
                          selection: preferences.program)
            }
            MenuField(label: "Work in a day",
                      options: Preferences.StudyLoad.allCases.map { (value: $0, title: $0.title) },
                      selection: preferences.load)
        }
    }

    // MARK: - Subjects

    @ViewBuilder private var subjects: some View {
        SectionTitle("Your subjects")
        VStack(spacing: 0) {
            ForEach(courses) { ListRow($0.displayName, minHeight: 38) }
        }
        .box(isTight: true)
    }

    // MARK: - Switches

    @ViewBuilder private var switches: some View {
        // The answer to the question asked before the first plan
        // (`AIPermissionView`), which the student can change here either way.
        SwitchBox(title: "Plans and marking with AI",
                  line: "Sends what each one needs to Anthropic, which runs the AI. "
                      + "Off, your phone still plans your study sessions; marking needs it.",
                  isOn: Binding(get: { preferences.mayUseAI },
                                set: { preferences.aiAllowed = $0 }))
            .padding(.top, Tokens.Space.betweenGroups - Tokens.Space.betweenBoxes)

        // On until the student switches it off: Albus counts which features
        // get used (`Analytics`), with no name, no account and nothing they
        // wrote. The sign-in screen says so before the first count; this is
        // where it stops.
        SwitchBox(title: "Share usage counts",
                  line: "Counts which features get used, never your name, your account "
                      + "or anything you write. Off, nothing is counted.",
                  isOn: Binding(get: { preferences.analyticsAllowed },
                                set: { preferences.analyticsAllowed = $0 }))
    }

    // MARK: - Account

    /// An account made before sign-in existed cannot sign back in, so it is
    /// offered saving instead of signing out.
    private var unsaved: some View {
        VStack(alignment: .leading, spacing: 16) {
            BoxWords(title: "Account not saved",
                     line: "Add Apple so you can sign back in if you change phones. Your tasks stay on this phone.",
                     tone: .amber)
            AlbusButton(title: "Save your account") { showingSaveAccount = true }
                .accessibilityIdentifier("saveAccount")
        }
        .box(.amber)
        .padding(.top, Tokens.Space.betweenGroups - Tokens.Space.betweenBoxes)
    }

    private var everythingElse: some View {
        VStack(spacing: 0) {
            NavigationLink { Screen { NotificationSettingsScreen() } } label: {
                ListRow("Notifications", line: "When Albus speaks") { RowArrow() }
            }
            .buttonStyle(PressStyle())

            if session.signInMethod != .anonymous { account }

            linkRow("Help and support", AppLinks.support)
            linkRow("Privacy policy", AppLinks.privacy)
            linkRow("Terms of service", AppLinks.terms)
            Button { showingLicences = true } label: {
                ListRow("Licences") { RowArrow() }
            }
            .buttonStyle(PressStyle())
            ListRow("Version") {
                Text(Self.version)
                    .style(.body.digits)
                    .foregroundStyle(Tokens.Palette.grey)
            }
            .accessibilityElement(children: .combine)
        }
        .box(isTight: true)
        .padding(.top, session.signInMethod == .anonymous
                 ? 0 : Tokens.Space.betweenGroups - Tokens.Space.betweenBoxes)
    }

    /// How the student signs in, and the way out. A sign-out that failed turns
    /// this row amber, right where it was asked for.
    @ViewBuilder private var account: some View {
        let row = ListRow(signInLabel) {
            if isSigningOut {
                WorkingLine(text: "Signing out…")
            } else if session.signInMethod != nil {
                TextLink("Sign out") { confirmingSignOut = true }
                    .accessibilityIdentifier("signOut")
            }
        }
        if let signOutError {
            VStack(alignment: .leading, spacing: 0) {
                row
                Text(signOutError)
                    .style(.line)
                    .foregroundStyle(Tokens.Palette.onAmber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 10)
            .padding(.top, 2)
            .padding(.bottom, 12)
            .background(Tokens.Palette.amberBox,
                        in: RoundedRectangle(cornerRadius: Tokens.Radius.row, style: .continuous))
            .padding(.horizontal, -10)
            .padding(.vertical, 4)
            .onAppear { AccessibilityNotification.Announcement(signOutError).post() }
        } else {
            row
        }
    }

    private func linkRow(_ label: String, _ url: URL) -> some View {
        Link(destination: url) {
            ListRow(label) { RowArrow(icon: .outside) }
        }
        .buttonStyle(PressStyle())
    }

    /// Never the user id. It identifies nothing to the student and is the one
    /// string on this screen worth not putting on a shared screenshot.
    private var signInLabel: String {
        switch session.signInMethod {
        case .apple: "Signed in with Apple"
        case .anonymous: "Not saved"
        case .other: "Signed in"
        case nil: "Not signed in"
        }
    }

    private func signOut() {
        guard !isSigningOut else { return }
        signOutError = nil
        isSigningOut = true
        Task {
            defer { isSigningOut = false }
            do {
                try await AccountSignOut.perform(session: session, focus: focus,
                                                 notifications: notifications,
                                                 context: modelContext,
                                                 localAccount: localAccount)
            } catch {
                signOutError = "You're still signed in. Try signing out again."
            }
        }
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let short = info["CFBundleShortVersionString"] as? String ?? "—"
        let build = info["CFBundleVersion"] as? String ?? "—"
        return "\(short) (\(build))"
    }
}

/// The typefaces and icons Albus is drawn with, under the terms their authors
/// ask to be shown.
private struct LicencesSheet: View {
    @Environment(\.dismiss) private var dismiss

    private static let text: String = {
        guard let url = Bundle.main.url(forResource: "Licences", withExtension: "txt") else { return "" }
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }()

    var body: some View {
        AlbusSheet("Licences", close: .done { dismiss() }) {
            // Paragraph by paragraph: one text this long is slow to lay out.
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(Array(Self.text.components(separatedBy: "\n\n").enumerated()), id: \.offset) { _, paragraph in
                    Text(paragraph)
                        .style(.line)
                        .foregroundStyle(Tokens.Palette.grey)
                }
            }
            .padding(.horizontal, Tokens.Space.inside)
        }
    }
}
