import SwiftUI

/// Asks, once, before anything goes to the AI.
///
/// Albus sends what a plan or a marking needs to Anthropic, which runs the AI.
/// App Review guideline 5.1.2(i) asks an app to say so inside the app and get
/// the student's permission first; the privacy policy alone does not. Asked in
/// onboarding just before the first plan, and once, as a sheet, for a student
/// who joined before it existed (`RootView`). Settings can change the answer.
///
/// Not now is a real choice: the phone still plans every task, the way it
/// does offline. Only marking needs the AI, and it asks again there.
///
/// The two lines below are the whole list of what each request carries, as
/// `buildGradeUserPrompt` and the plan prompt build it. Change them with the
/// privacy policy (`website/privacy/index.html`) and
/// `docs/app-store/app-privacy.md` whenever a field is added or dropped. On
/// 6 Dec 2026 the Grader stopped asking how the result should be shown, so
/// that typed note is no longer sent, and the marking line gained the task's
/// type, which the server sends and the line had left out.
struct AIPermissionView: View {
    @Environment(\.openURL) private var openURL

    /// Asked over another page rather than as a step of the set-up.
    var isSheet = false
    let onAllow: () -> Void
    let onNotNow: () -> Void

    private var look: WindowLook {
        WindowLook(title: "Albus plans and marks with AI", figure: .albus(size: 96), isInSheet: isSheet)
    }

    var body: some View {
        Group {
            if isSheet {
                ScrollView {
                    VStack(spacing: 0) {
                        WindowHeader(look: look)
                        words
                            .padding(.horizontal, Tokens.Space.edge)
                            .padding(.top, 20)
                            .padding(.bottom, 24)
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .footBar { foot }
                .sheetPaper()
            } else {
                WindowPage(look) { words }.footBar { foot }
            }
        }
        .foregroundStyle(Tokens.Palette.ink)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.betweenBoxes) {
            Text("To write your study plans and mark your work, Albus sends what each one "
                 + "needs to Anthropic, the company that runs the AI.")
                .style(.body)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Tokens.Space.inside)

            VStack(alignment: .leading, spacing: 14) {
                point("For a plan:", "the task's title, type, deadline, hours and priority, "
                      + "how long you can study each day, "
                      + "and your notes and rubric if you added them.")
                point("For marking:", "the text of your work, its title or file name, its type, "
                      + "the rubric with its total marks, and the criteria you chose.")
                point("Your files and photos stay on your phone.", "Albus reads them there.")
            }
            .box()

            TextLink("Privacy policy") { openURL(AppLinks.privacy) }
                .padding(.horizontal, Tokens.Space.inside)
                .padding(.top, -8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var foot: some View {
        AlbusButton(title: "Allow", action: onAllow)
        AlbusButton(title: "Not now", kind: .soft, action: onNotNow)
            .padding(.top, 10)
        FootNote("Without AI, Albus still plans your study sessions on your phone. "
                 + "You can change this in Settings.")
    }

    private func point(_ lead: String, _ rest: String) -> some View {
        (Text(lead).font(Tokens.TextStyle.lineBold.font) + Text(" " + rest))
            .style(.line)
            .fixedSize(horizontal: false, vertical: true)
    }
}
