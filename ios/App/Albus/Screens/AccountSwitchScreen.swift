import SwiftUI
import SwiftData

/// Someone signed in, and the tasks on this phone belong to another account.
///
/// Tasks live only on the phone, so removing them cannot be undone; the
/// student chooses. Going back signs this account out and leaves the tasks for
/// the account that made them.
struct AccountSwitchScreen: View {
    let userID: UUID

    @Environment(\.modelContext) private var context
    @Environment(SessionService.self) private var session
    @Environment(LocalAccount.self) private var localAccount
    @Environment(Preferences.self) private var preferences
    @Environment(PlanCoordinator.self) private var coordinator
    @Environment(FocusSession.self) private var focus
    @Environment(NotificationCoordinator.self) private var notifications

    @State private var isWorking = false
    @State private var message: String?

    var body: some View {
        WindowPage(WindowLook(tone: .amber, title: "Tasks from another account",
                              figure: .albus(isWorried: message != nil))) {
            (Text("The tasks, rubrics and markings on this phone were made with a different Albus account. To continue as \(who), they'll be removed from this phone. ")
             + Text("This\u{00A0}can't\u{00A0}be\u{00A0}undone.").font(Tokens.TextStyle.bodyBold.font))
                .style(.body)
                .fixedSize(horizontal: false, vertical: true)
                .box()
            Text("To keep them, go back and sign in with the account that made them.")
                .style(.body)
                .fixedSize(horizontal: false, vertical: true)
                .box()
        }
        .foregroundStyle(Tokens.Palette.ink)
        .aboveFoot(message.map { ProblemBox(sentence: $0) })
        .footBar {
            AlbusButton(title: isWorking ? "Working…" : "Remove them and continue", kind: .red,
                        isEnabled: !isWorking) {
                Task { await remove() }
            }
            .accessibilityIdentifier("accountSwitch.remove")
            AlbusButton(title: "Go back", kind: .word, isEnabled: !isWorking) {
                Task { await goBack() }
            }
            .padding(.top, 10)
            .accessibilityIdentifier("accountSwitch.back")
        }
    }

    private var who: String {
        session.signInMethod == .apple ? "your Apple account" : "this account"
    }

    private func remove() async {
        guard !isWorking else { return }
        isWorking = true
        message = nil
        defer { isWorking = false }
        do {
            try await localAccount.removeOtherAccountsData(for: userID) {
                coordinator.invalidateForAccountDeletion()
                focus.cancel(context: context)
                await notifications.clearForAccountDeletion()
                try await AccountLocalData.erase(context: context, preferences: preferences)
            }
        } catch {
            message = "This phone wasn't cleared. Tap the button again."
        }
    }

    private func goBack() async {
        guard !isWorking else { return }
        isWorking = true
        message = nil
        defer { isWorking = false }
        do {
            try await session.signOut()
            localAccount.signedOut()
        } catch {
            message = "You're still signed in. Try going back again."
        }
    }
}
