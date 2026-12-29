import SwiftUI
import AlbusCore

/// A quiet warning that plan figures are stale, shared by every screen that
/// presents a plan or allowance. Retry asks the server again; dismissing only
/// hides this message and cannot change an entitlement.
struct EntitlementRefreshNotice: View {
    @Environment(EntitlementService.self) private var entitlements
    /// Smaller, above the button in the plans page's bar.
    var isInBar = false

    var body: some View {
        // Nothing is lost, and the figures shown are the last ones the server
        // confirmed. Saying when is what makes "the last values" something a
        // student can judge.
        HStack(spacing: 10) {
            Text(Self.sentence(lastCheckedAt: entitlements.lastCheckedAt))
                .style(isInBar ? .line : .body)
                .foregroundStyle(Tokens.Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            retry
                .fixedSize()
                .accessibilityIdentifier("retryEntitlementRefresh")
            IconTap(icon: .cross, size: 18, label: "Dismiss plan warning") {
                entitlements.dismissRefreshFailure()
            }
            .foregroundStyle(Tokens.Palette.onAmber)
            .padding(.horizontal, -10)
        }
        .padding(.vertical, isInBar ? -14 : -4)
        .box(.amber, corner: isInBar ? Tokens.Radius.choice : Tokens.Radius.box)
        // Without `.contain`, an identifier on a stack is stamped onto every
        // element inside it: Retry and dismiss both became
        // "entitlementRefreshFailure", and Retry's own identifier was lost.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("entitlementRefreshFailure")
        // A short drop, not its whole height: it belongs to the plan beside
        // it, and should not seem to fall in from the section before.
        .transition(.opacity.combined(with: .offset(y: -6)))
    }

    @ViewBuilder private var retry: some View {
        if isInBar && !entitlements.isLoading {
            TextLink("Check again") { Task { await entitlements.refresh() } }
        } else if isInBar {
            WorkingLine(text: "Checking…")
        } else {
            AlbusButton(title: "Check again", kind: .soft, isSmall: true, hugs: true,
                        isBusy: entitlements.isLoading) {
                Task { await entitlements.refresh() }
            }
        }
    }

    /// "As of 9:14. Couldn't check your plan for changes."
    static func sentence(lastCheckedAt: Date?, now: Date = .now) -> String {
        guard let lastCheckedAt else { return "Couldn't check your plan yet." }
        let when = Calendar.current.isDate(lastCheckedAt, inSameDayAs: now)
            ? lastCheckedAt.formatted(date: .omitted, time: .shortened)
            : lastCheckedAt.formatted(.dateTime.day().month(.abbreviated))
        return "As of \(when). Couldn't check your plan for changes."
    }
}
