import AuthenticationServices
import SwiftUI

/// The first screen: Sign in with Apple.
///
/// Students sign in before the set-up questions (the owner's decision, 2 Oct
/// 2026), and only with Apple (6 Oct 2026). From Settings the same screen
/// saves an account made before sign-in existed, by adding Apple to it
/// (`savingAccount`).
///
/// There is no CAPTCHA: GoTrue never checks one when an Apple ID token is
/// exchanged, and there is no other way in.
struct SignInScreen: View {
    var savingAccount = false

    @Environment(SessionService.self) private var session
    @Environment(LocalAccount.self) private var localAccount
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var message: String?
    @State private var isWorking = false
    @State private var nonce = AppleSignIn.makeNonce()
    /// Saving an account, and the Apple ID chosen turned out to have its own
    /// account. Offered as a switch.
    @State private var conflict: Conflict?

    private struct Conflict: Equatable {
        let token: String
        let nonce: String
        let code: String?
    }

    var body: some View {
        GeometryReader { page in
            let whole = page.size.height + page.safeAreaInsets.top + page.safeAreaInsets.bottom
            VStack(spacing: 0) {
                // On a small phone, or with a problem showing, this part
                // scrolls instead of pushing its words together.
                ScrollView {
                    VStack(spacing: 0) {
                        window.frame(height: whole * windowShare(of: whole) - page.safeAreaInsets.top)
                        VStack(spacing: Tokens.Space.betweenBoxes) {
                            if let message {
                                ProblemBox(sentence: message)
                            }
                            appleButton
                        }
                        .padding(.horizontal, Tokens.Space.edge)
                        .padding(.top, isTight(whole) ? 6 : savingAccount ? 14 : 20)
                        .padding(.bottom, 16)
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .overlay(alignment: .top) {
                    Color.clear.frame(height: 0.5)
                        .background(Tokens.Palette.violet, ignoresSafeAreaEdges: .top)
                }

                notice.padding(.bottom, page.safeAreaInsets.bottom == 0 ? 20 : 4)
            }
        }
        .background(Tokens.Palette.page.ignoresSafeArea())
        .presentationCornerRadius(Tokens.Radius.sheet)
        .statusBar(isLight: true)
        // The line above the terms has now been shown, which is what lets
        // `Analytics` start once the student is signed in.
        .onAppear { Analytics.shared.noticeWasShown() }
        .question("This Apple ID already has an Albus account",
                  message: "The account on this phone hasn't been saved, so you won't be able to get back to it, and its tasks will be removed from this phone.",
                  isPresented: conflictShown,
                  choices: [
                      DialogChoice(title: "Sign in to that account", kind: .red) { [conflict] in
                          switchAccounts(to: conflict)
                      },
                      .cancel()
                  ])
    }

    // MARK: - Pieces

    /// A problem on a small phone. It gets some of the window's room, or the
    /// button it talks about would be out of sight.
    private func isTight(_ whole: CGFloat) -> Bool { message != nil && whole < 700 }

    /// How much of the page the window takes.
    private func windowShare(of whole: CGFloat) -> CGFloat {
        if savingAccount { return 0.517 }
        return isTight(whole) ? 0.46 : 0.549
    }

    /// Shown whichever way the student signs in, saving an old account
    /// included: the first count follows the sign-in. Never inside the part
    /// that scrolls, because this screen reports it as shown.
    private var notice: some View {
        VStack(alignment: .leading, spacing: 9) {
            Balanced { Text(Self.analyticsNotice).fixedSize(horizontal: false, vertical: true) }
            if !savingAccount { agreementFootnote }
        }
        .style(.label)
        .foregroundStyle(Tokens.Palette.grey)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Tokens.Space.words)
        .padding(.top, 8)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The phone's session could not be restored, and it holds an account's
    /// tasks. That student did not choose to leave, so the screen says what
    /// happened instead of welcoming them as if they were new. The reason
    /// itself is technical (a Keychain error, a refused refresh) and stays in
    /// `SessionService`.
    private var wasSignedOut: Bool {
        guard !savingAccount, case .failed = session.state else { return false }
        return localAccount.owner != nil
    }

    private var window: BigWindow {
        BigWindow(
            title: savingAccount ? "Save your account" : wasSignedOut ? "You've been signed out" : "Welcome to Albus",
            titleSize: savingAccount ? 30 : wasSignedOut ? 33 : 40,
            line: savingAccount
                ? "Add Apple, so you can sign back in if you change phones. Your tasks stay on this phone."
                : wasSignedOut
                    ? "Everything on this phone is still here. Sign in with the same Apple\u{00A0}ID to pick up where you left off."
                    : "Sign in to start planning.",
            figure: savingAccount ? 170 : 202,
            light: savingAccount ? 290 : 360,
            isWorried: message != nil,
            topSpace: savingAccount ? 20 : 18,
            close: savingAccount ? { dismiss() } : nil)
    }

    private var appleButton: some View {
        SignInWithAppleButton(.continue) { request in
            // A new one per attempt; the token Apple returns carries its hash.
            let fresh = AppleSignIn.makeNonce()
            nonce = fresh
            request.requestedScopes = [.email]
            request.nonce = AppleSignIn.sha256(fresh)
        } onCompletion: { result in
            switch result {
            case .success(let authorization):
                guard let token = AppleSignIn.identityToken(from: authorization) else {
                    message = SignInError.other.message
                    return
                }
                signInWithApple(token: token, nonce: nonce,
                                code: AppleSignIn.authorizationCode(from: authorization))
            case .failure(let error):
                message = SignInError.from(error).message
            }
        }
        .signInWithAppleButtonStyle(.black)
        .frame(height: 52)
        .clipShape(Capsule())
        .disabled(isWorking)
        .accessibilityIdentifier("signIn.apple")
        .overlay(alignment: .trailing) {
            if isWorking {
                Spinner().foregroundStyle(.white).padding(.trailing, 18)
            }
        }
    }

    // MARK: - Apple

    private func signInWithApple(token: String, nonce: String, code: String?) {
        message = nil
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await session.signInWithApple(idToken: token, nonce: nonce, authorizationCode: code)
                if savingAccount { dismiss() }
            } catch {
                let failure = SignInError.from(error)
                if savingAccount, failure == .appleIDInUse {
                    conflict = Conflict(token: token, nonce: nonce, code: code)
                } else {
                    message = failure.message
                }
            }
        }
    }

    // MARK: - Saving an account whose Apple ID is taken

    private var conflictShown: Binding<Bool> {
        Binding(get: { conflict != nil }, set: { if !$0 { conflict = nil } })
    }

    private func switchAccounts(to chosen: Conflict?) {
        guard let chosen else { return }
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await session.switchToApple(idToken: chosen.token, nonce: chosen.nonce,
                                                authorizationCode: chosen.code)
                dismiss()
            } catch {
                message = SignInError.from(error).message
            }
        }
    }

    // MARK: - Agreement

    /// Beside the buttons that make the account, so the age rule and the
    /// terms are in front of the student before there is one. The sentence
    /// ends in the two documents, on the line below.
    static let agreement = "By continuing, you confirm you're 13 or older, with a parent's or "
        + "guardian's agreement if you're under 16, and you accept"

    /// Said before the first count (`Analytics` starts only once the student
    /// is signed in), and on the screen the student reads before signing in.
    /// Settings has the switch.
    static let analyticsNotice = "Albus counts which features get used, never your name or what "
        + "you write. You can switch this off in Settings."

    /// The documents are buttons, as in Settings, not links inside the
    /// sentence: iOS 18 does not expose a sentence's links as separate
    /// controls, so on GitHub's simulators the UI test that proves each one
    /// opens the right page could not find them.
    private var agreementFootnote: some View {
        let terms = Button("Terms of service") { openURL(AppLinks.terms) }
            .fontWeight(.semibold)
            .foregroundStyle(Tokens.Palette.violetDeep)
        let privacy = Button("Privacy policy") { openURL(AppLinks.privacy) }
            .fontWeight(.semibold)
            .foregroundStyle(Tokens.Palette.violetDeep)
        return VStack(alignment: .leading, spacing: 2) {
            Balanced { Text(Self.agreement).fixedSize(horizontal: false, vertical: true) }
            // The sentence ends here. At large text sizes this line breaks in
            // two, and still reads as the end of the sentence.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    Text("the ")
                    terms
                    Text(" and ")
                    privacy
                    Text(".")
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 0) {
                        Text("the ")
                        terms
                        Text(" and")
                    }
                    HStack(spacing: 0) {
                        privacy
                        Text(".")
                    }
                }
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
