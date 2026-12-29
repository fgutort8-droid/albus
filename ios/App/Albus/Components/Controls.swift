import SwiftUI

/// An external tool Albus suggests for a step, with the reason it is there.
///
/// Words only: a tool has no logo and nothing standing in for one
/// (`StudyTool`).
struct ToolChip: View {
    let tool: StudyTool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(tool.name)
                .style(.lineStrong)
                .foregroundStyle(Tokens.Palette.ink)
            Text(tool.reason)
                .style(.line)
                .foregroundStyle(Tokens.Palette.grey)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Tokens.Palette.page,
                    in: RoundedRectangle(cornerRadius: Tokens.Radius.inner, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
