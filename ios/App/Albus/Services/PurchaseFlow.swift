import Foundation

/// What happens around a purchase, wherever it starts.
///
/// The App Store saying yes is not the plan changing. The plan changes when
/// our server hears from RevenueCat's webhook, usually a few seconds later, so
/// every path here waits for `EntitlementService` to report it and turns each
/// outcome into one sentence a student can act on.
@MainActor
enum PurchaseFlow {

    /// One sentence about a purchase or a restore, and what kind of news it is.
    struct Notice: Equatable {
        enum Tone { case problem, waiting, good }
        let text: String
        var tone: Tone = .problem

        init(_ text: String, tone: Tone = .problem) {
            self.text = text
            self.tone = tone
        }
    }

    enum BuyResult: Equatable {
        /// The server reports the plan that was bought.
        case unlocked
        /// Something the student should read: a failure, a pending approval,
        /// or a plan that is on its way.
        case message(Notice)
        /// The student closed Apple's sheet. Nothing to say.
        case nothing
    }

    static func buy(_ option: PurchaseService.Option,
                    purchases: PurchaseService,
                    entitlements: EntitlementService,
                    attempts: Int = 10,
                    interval: Duration = .seconds(2)) async -> BuyResult {
        let before: EntitlementService.Tier = entitlements.isPaid ? entitlements.tier : .free
        Analytics.shared.record(.purchaseStarted(tier: option.tier, period: option.period))
        switch await purchases.purchase(option) {
        case .purchased:
            // Apple moves a subscriber down a level at their next renewal,
            // not now, so there is nothing to wait for.
            if option.tier < before {
                return .message(Notice("You'll move to \(name(option.tier)) at your next renewal.", tone: .waiting))
            }
            if await entitlements.waitForPaidPlan(atLeast: option.tier,
                                                  attempts: attempts, interval: interval) {
                Analytics.shared.record(.purchaseCompleted(tier: option.tier, period: option.period))
                return .unlocked
            }
            // The webhook retries for hours, so a slow one still lands. Saying
            // "failed" here would send a student who paid to buy again.
            return .message(Notice("Payment done. Albus hasn't confirmed \(name(option.tier)) yet. "
                                   + "Check your plan again shortly."))
        case .pending:
            return .message(Notice("Waiting for approval. \(name(option.tier)) switches on once it's approved.",
                                   tone: .waiting))
        case .cancelled:
            return .nothing
        case .failed(let message):
            return .message(Notice(message))
        }
    }

    /// Restores this Apple ID's subscription onto this account. On a new phone
    /// that is a new account: RevenueCat moves the purchase and the server
    /// moves the plan, and its recent AI use, with it.
    static func restore(purchases: PurchaseService,
                        entitlements: EntitlementService,
                        attempts: Int = 10,
                        interval: Duration = .seconds(2)) async -> Notice {
        switch await purchases.restore() {
        case .restored:
            if await entitlements.waitForPaidPlan(attempts: attempts, interval: interval) {
                return Notice("Restored. You're on \(name(entitlements.tier)).", tone: .good)
            }
            return Notice("Found your subscription. Albus hasn't confirmed your plan yet. Check again shortly.")
        case .nothingToRestore:
            return Notice("This Apple ID has no active Albus subscription to restore.")
        case .failed(let message):
            return Notice(message)
        }
    }

    /// Apple's own subscription sheet, or its web page when the sheet can't be
    /// shown. Cancelling happens there; Albus never cancels on its own.
    static func manageSubscription(purchases: PurchaseService, open: (URL) -> Void) async {
        if await !purchases.manageSubscriptions() {
            open(AppLinks.manageSubscriptions)
        }
    }

    static func name(_ tier: EntitlementService.Tier) -> String {
        switch tier {
        case .free: "Free"
        case .plus: "Plus"
        case .pro: "Pro"
        }
    }
}
