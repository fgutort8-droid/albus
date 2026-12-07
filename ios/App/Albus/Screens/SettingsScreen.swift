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
    @State private var purchaseNotice: String?

    var body: some View {
        @Bindable var preferences = preferences

        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Spacing.xl) {
                header
                planSection
                profileSection($preferences)
                if !courses.isEmpty { subjectsSection }
                aiSection
                analyticsSection
                notificationsSection
                accountSection
                aboutSection
                Divider()
                Button("Delete account", role: .destructive) {
                    showingAccountDeletion = true
                }
                .font(Tokens.Typography.body)
                .foregroundStyle(Tokens.Palette.danger)
                .accessibilityIdentifier("deleteAccount")
            }
            // The same top inset as the other tabs, so the title sits where
            // theirs do when switching between them.
            .padding(.horizontal, Tokens.Spacing.xl)
            .padding(.top, Tokens.Spacing.s)
            .padding(.bottom, Tokens.Spacing.xl)
        }
        .scrollContentBackground(.hidden)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showingPaywall) { PaywallScreen() }
        .sheet(isPresented: $showingAccountDeletion) { AccountDeletionScreen() }
        .sheet(isPresented: $showingSaveAccount) { SignInScreen(savingAccount: true) }
        .task { await entitlements.refresh() }
        .refreshable { await entitlements.refresh() }
    }

    /// Said once. A small "SETTINGS" above the big one repeated it.
    private var header: some View {
        Text("Settings")
            .font(Tokens.Typography.displayLarge)
            .tracking(Tokens.Tracking.display)
            .foregroundStyle(Tokens.Palette.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Plan

    /// What they are on, what is left of it, and the way to change it.
    ///
    /// The meters read the same `my_plan()` call the gate enforces, so the
    /// number here cannot disagree with the number that refuses a request —
    /// which is exactly the bug migration 0033 existed to fix on one feature
    /// and this screen would otherwise reintroduce on four.
    private var planSection: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
            SectionHeader(label: "Your plan") { EmptyView() }

            if entitlements.refreshFailed {
                EntitlementRefreshNotice()
            }

            GlassCard(isProminent: entitlements.isPaid) {
                VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(entitlements.plan.displayName)
                            .font(Tokens.Typography.cardTitle)
                            .foregroundStyle(Tokens.Palette.ink)
                        Spacer()
                        // Free's price is its name: "Free … Free" said nothing
                        // the first word hadn't.
                        if entitlements.isPaid {
                            Text("Reference: \(entitlements.plan.priceLabel)/month")
                                .font(Tokens.Typography.body)
                                .foregroundStyle(Tokens.Palette.inkSecondary)
                        }
                    }

                    if let renews = entitlements.plan.expiresAt, entitlements.isPaid {
                        Text("Access until \(renews.formatted(date: .abbreviated, time: .omitted))")
                            .font(Tokens.Typography.caption)
                            .foregroundStyle(Tokens.Palette.inkMuted)
                    }

                    VStack(spacing: Tokens.Spacing.s) {
                        allowanceRow("Active tasks", entitlements.plan.tasks)
                        if let aiPlans = entitlements.plan.aiPlans {
                            allowanceRow(aiPlans.isUnlimited ? "AI plans (fair use)" : "AI plans", aiPlans,
                                         unit: "this week")
                        }
                        allowanceRow("Marking", entitlements.plan.grader, unit: "this week")
                        allowanceRow("Synced rubrics", entitlements.plan.rubrics)
                    }

                    PrimaryButton(title: entitlements.isPaid ? "Change plan" : "See the plans") {
                        showingPaywall = true
                    }

                    // Cancelling lives in Apple's subscription settings; this
                    // is the shortest honest way there. Restore is for a new
                    // phone, which Albus sees as a new account.
                    HStack(spacing: Tokens.Spacing.l) {
                        if entitlements.isPaid {
                            textButton("Manage subscription") {
                                Task {
                                    await PurchaseFlow.manageSubscription(purchases: purchases) {
                                        openURL($0)
                                    }
                                }
                            }
                        }
                        textButton(isRestoring ? "Restoring…" : "Restore purchases") {
                            restorePurchases()
                        }
                        .disabled(isRestoring)
                    }

                    if let purchaseNotice {
                        Text(purchaseNotice)
                            .font(Tokens.Typography.caption)
                            .foregroundStyle(Tokens.Palette.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        // The plan warning arrives and leaves with its own short move, and
        // the card below makes room smoothly; nothing changes the flag inside
        // an animation of its own.
        .animation(Tokens.Motion.quick, value: entitlements.refreshFailed)
    }

    private func textButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(Tokens.Typography.label)
            .foregroundStyle(Tokens.Palette.accent)
            .buttonStyle(.plain)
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
        HStack(alignment: .firstTextBaseline, spacing: Tokens.Spacing.s) {
            Text(label)
                .font(Tokens.Typography.body)
                .foregroundStyle(Tokens.Palette.ink)
            Spacer(minLength: Tokens.Spacing.m)

            // `isIncluded` before `remaining`, always. A limit of zero has a
            // remaining of zero, and rendering "0 left" to somebody who never
            // had any promises a Monday that is not coming.
            if !allowance.isIncluded {
                Text("Not included")
                    .font(Tokens.Typography.caption)
                    .foregroundStyle(Tokens.Palette.inkMuted)
            } else if allowance.isUnlimited {
                Text("No plan limit")
                    .font(Tokens.Typography.caption)
                    .foregroundStyle(Tokens.Palette.inkSecondary)
            } else if let left = allowance.remaining, let limit = allowance.limit {
                Text("\(left) of \(limit) left\(unit.map { " \($0)" } ?? "")")
                    .font(Tokens.Typography.caption)
                    .foregroundStyle(left > 0 ? Tokens.Palette.inkSecondary
                                              : Tokens.Palette.danger)
            }
        }
    }

    // MARK: - Profile

    /// The answers onboarding asked for, editable afterwards -- they were
    /// write-once until now, so a wrong tap on first launch was permanent.
    private func profileSection(_ preferences: Bindable<Preferences>) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
            SectionHeader(label: "You") { EmptyView() }

            GlassCard {
                VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
                    SheetField(label: "Name") {
                        TextField("Your name", text: preferences.name)
                            .textInputAutocapitalization(.words)
                            .foregroundStyle(Tokens.Palette.ink)
                    }

                    // One programme is not a question, so the control hides
                    // itself rather than presenting a list of length one.
                    if Preferences.Program.offered.count > 1 {
                        SheetPicker(
                            label: "Programme",
                            options: Preferences.Program.offered.map { (value: $0, title: $0.rawValue) },
                            selection: preferences.program)
                    }

                    SheetPicker(
                        label: "Work in a day",
                        options: Preferences.StudyLoad.allCases.map { (value: $0, title: $0.title) },
                        selection: preferences.load)
                }
            }
        }
    }

    // MARK: - Subjects

    private var subjectsSection: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
            SectionHeader(label: "Your subjects") { EmptyView() }

            GlassCard {
                VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
                    ForEach(Array(courses.enumerated()), id: \.element.id) { index, course in
                        VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
                            HStack(alignment: .firstTextBaseline) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(course.displayName)
                                        .font(Tokens.Typography.body)
                                        .foregroundStyle(Tokens.Palette.ink)
                                }
                                Spacer(minLength: Tokens.Spacing.s)
                            }
                        }

                        if index < courses.count - 1 {
                            Divider().overlay(Tokens.Palette.hairline)
                        }
                    }

                }
            }
        }
    }

    // MARK: - Notifications

    private var notificationsSection: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
            SectionHeader(label: "Notifications") { EmptyView() }
            NavigationLink { Screen { NotificationSettingsScreen() } } label: {
                GlassCard {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("When Albus speaks")
                                .font(Tokens.Typography.body)
                                .foregroundStyle(Tokens.Palette.ink)
                            Text("Study hours, quiet hours, deadline warnings, the morning brief")
                                .font(Tokens.Typography.caption)
                                .foregroundStyle(Tokens.Palette.inkMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: Tokens.Spacing.m)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Tokens.Palette.inkMuted)
                    }
                }
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - AI

    /// The answer to the question asked before the first plan
    /// (`AIPermissionView`), which the student can change here either way.
    private var aiSection: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
            SectionHeader(label: "AI") { EmptyView() }
            GlassCard {
                Toggle(isOn: Binding(get: { preferences.mayUseAI },
                                     set: { preferences.aiAllowed = $0 })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Plans and marking with AI")
                            .font(Tokens.Typography.body)
                            .foregroundStyle(Tokens.Palette.ink)
                        Text("Sends what each one needs to Anthropic, which runs the AI. "
                             + "Off, your phone still plans your study sessions; marking needs it.")
                            .font(Tokens.Typography.caption)
                            .foregroundStyle(Tokens.Palette.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(Tokens.Palette.accent)
            }
        }
    }

    // MARK: - Analytics

    /// On until the student switches it off: Albus counts which features get
    /// used (`Analytics`), with no name, no account and nothing they wrote. The
    /// sign-in screen says so before the first count; this is where it stops.
    private var analyticsSection: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
            SectionHeader(label: "Analytics") { EmptyView() }
            GlassCard {
                Toggle(isOn: Binding(get: { preferences.analyticsAllowed },
                                     set: { preferences.analyticsAllowed = $0 })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Share usage counts")
                            .font(Tokens.Typography.body)
                            .foregroundStyle(Tokens.Palette.ink)
                        Text("Counts which features get used, never your name, your account "
                             + "or anything you write. Off, nothing is counted.")
                            .font(Tokens.Typography.caption)
                            .foregroundStyle(Tokens.Palette.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(Tokens.Palette.accent)
            }
        }
    }

    // MARK: - About

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
            SectionHeader(label: "About") { EmptyView() }
            GlassCard {
                VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
                    aboutRow("Version", Self.version)
                    linkRow("Help and support", AppLinks.support)
                    linkRow("Privacy policy", AppLinks.privacy)
                    linkRow("Terms of service", AppLinks.terms)
                }
            }
        }
    }

    private func linkRow(_ label: String, _ url: URL) -> some View {
        Link(destination: url) {
            HStack {
                Text(label)
                    .font(Tokens.Typography.body)
                    .foregroundStyle(Tokens.Palette.ink)
                Spacer(minLength: Tokens.Spacing.m)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Tokens.Palette.inkMuted)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func aboutRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(Tokens.Typography.body)
                .foregroundStyle(Tokens.Palette.ink)
            Spacer(minLength: Tokens.Spacing.m)
            Text(value)
                .font(Tokens.Typography.caption)
                .foregroundStyle(Tokens.Palette.inkMuted)
        }
    }

    // MARK: - Account

    /// How the student signs in, and the way out. An account made before
    /// sign-in existed cannot sign back in, so it is offered saving instead
    /// of signing out.
    private var accountSection: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
            SectionHeader(label: "Account") { EmptyView() }
            GlassCard {
                VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
                    aboutRow("Signed in with", signInLabel)
                    if session.signInMethod == .anonymous {
                        Text("Add Apple so you can sign back in if you change phones. Your tasks stay on this phone.")
                            .font(Tokens.Typography.caption)
                            .foregroundStyle(Tokens.Palette.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        PrimaryButton(title: "Save your account") { showingSaveAccount = true }
                            .accessibilityIdentifier("saveAccount")
                    } else if session.signInMethod != nil {
                        textButton(isSigningOut ? "Signing out…" : "Sign out") { confirmingSignOut = true }
                            .disabled(isSigningOut)
                            .accessibilityIdentifier("signOut")
                            // On the button, so the question appears beside it.
                            .confirmationDialog("Sign out?", isPresented: $confirmingSignOut,
                                                titleVisibility: .visible) {
                                Button("Sign out", role: .destructive) { signOut() }
                                Button("Cancel", role: .cancel) {}
                            } message: {
                                Text("Your tasks stay on this phone and come back when you sign in again with the same account.")
                            }
                    }
                    if let signOutError {
                        ProblemLine(message: signOutError)
                    }
                }
            }
        }
    }

    /// Never the user id. It identifies nothing to the student and is the one
    /// string on this screen worth not putting on a shared screenshot.
    private var signInLabel: String {
        switch session.signInMethod {
        case .apple: "Apple"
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
