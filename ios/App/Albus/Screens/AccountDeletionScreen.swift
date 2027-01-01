import SwiftUI
import SwiftData

struct AccountDeletionScreen: View {
    var recovering = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(AccountDeletion.self) private var deletion
    @Environment(SessionService.self) private var session
    @Environment(Preferences.self) private var preferences
    @Environment(PlanCoordinator.self) private var coordinator
    @Environment(FocusSession.self) private var focus
    @Environment(NotificationCoordinator.self) private var notifications
    @Environment(LocalAccount.self) private var localAccount
    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            if recovering { finishing } else { asking }
        }
        .foregroundStyle(Tokens.Palette.ink)
        .interactiveDismissDisabled(deletion.isBusy)
        .task {
            if recovering { await removeAccount() }
        }
    }

    /// The sheet from Settings. No Albus here: a worried cactus on the way out
    /// reads as guilt.
    private var asking: some View {
        AlbusSheet("Delete your account", problem: deletion.errorMessage.map {
            ProblemBox(title: deletion.errorTitle ?? AccountDeletion.notDeleted, message: $0)
        }) {
            Text("Your assignments, plans, saved rubrics and marks are deleted for good. "
                 + "Signing in again starts a new, empty account.")
                .style(.body)
                .fixedSize(horizontal: false, vertical: true)
                .box()

            // The one thing deleting does not do, said where it cannot be
            // missed: Apple bills a subscription, not Albus.
            BoxWords(title: "It doesn't cancel a subscription",
                     line: "Apple keeps billing until you cancel in Settings → your name → Subscriptions.")
                .box()

            VStack(alignment: .leading, spacing: 0) {
                Text("If Albus can't reach your account, only this phone is cleared. "
                     + "Payment and security records may be kept.")
                    .style(.label)
                    .foregroundStyle(Tokens.Palette.grey)
                    .fixedSize(horizontal: false, vertical: true)
                TextLink("Privacy policy") { openURL(AppLinks.privacy) }
            }
            .padding(.horizontal, Tokens.Space.inside)
        } foot: {
            if deletion.isBusy {
                deleting
            } else {
                HoldToConfirmButton(title: "Hold to delete") { Task { await removeAccount() } }
                    .accessibilityIdentifier("confirmAccountDeletion")
            }
            AlbusButton(title: "Cancel", kind: .word, isEnabled: !deletion.isBusy) { dismiss() }
                .padding(.top, 10)
        }
    }

    /// The account is gone and this phone is not yet clear. A page of its own,
    /// with no way out but forward: the window itself says what is left.
    private var finishing: some View {
        let needs = "Albus needs to finish clearing this phone before you can start again."
        let failure = deletion.isBusy ? nil : deletion.errorMessage
        return WindowPage(WindowLook(
            tone: failure == nil ? .violet : .amber,
            title: failure == nil ? "Finish deleting your account"
                                  : deletion.errorTitle ?? AccountDeletion.notDeleted,
            line: failure ?? needs,
            bottomSpace: 32)) {
            if failure != nil {
                Text(needs)
                    .style(.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .box()
            }
        }
        .footBar {
            if deletion.isBusy {
                deleting
            } else {
                AlbusButton(title: "Finish clearing") { Task { await removeAccount() } }
            }
        }
    }

    private var deleting: some View {
        AlbusButton(title: "Deleting your account…", kind: .red, isBusy: true) {}
    }

    /// Without Apple's sheet unless the server needs it
    /// (`AccountDeletion.deleteAskingAppleOnlyIfNeeded`). Recovering a
    /// deletion the server already made asks nothing of Apple.
    private func removeAccount() async {
        if recovering {
            _ = await attempt(appleCode: nil)
            return
        }
        _ = await deletion.deleteAskingAppleOnlyIfNeeded(
            attempt: { await attempt(appleCode: $0) },
            appleCode: { try await AppleConfirmation().authorizationCode() })
    }

    private func attempt(appleCode: String?) async -> Bool {
        await deletion.perform(
            reachServer: { try await session.reachServer() },
            deleteRemote: { try await session.deleteRemoteAccount(appleAuthorizationCode: appleCode) },
            clearLocal: {
                coordinator.invalidateForAccountDeletion()
                focus.cancel(context: context)
                await notifications.clearForAccountDeletion()
                try await AccountLocalData.erase(context: context, preferences: preferences)
                localAccount.forget()
            },
            signOut: { try await session.signOutDeletedAccount() }
        )
    }
}
