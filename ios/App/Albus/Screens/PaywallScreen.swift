import SwiftUI
import AlbusCore

/// Albus Plus.
///
/// It opens on night: Albus flies up to a violet hill and lands, the scene
/// draws back into the window at the top of the page, and the plans rise
/// underneath it.
///
/// The intro is skippable by tapping, and skipped entirely under Reduce Motion:
/// a three-second animation between a student and a price is a toll, not a
/// flourish, and the people most likely to be hurt by it are the ones who asked
/// the system for less movement.
struct PaywallScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(EntitlementService.self) private var entitlements
    @Environment(PurchaseService.self) private var purchases
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Where the intro has got to. `flight` fills the sheet, `hero` is the
    /// scene drawing back into the window, `done` releases the page to scroll.
    private enum Phase { case flight, hero, done }

    /// Whether the intro plays. Mirrors the source component's `autoplay` prop,
    /// and lets a snapshot render the settled screen rather than frame one.
    var autoplay: Bool = true

    @State private var phase: Phase
    @State private var plan: Plan
    @State private var period: PurchaseService.Period
    /// One sentence about the last thing the student tried: a failure, an
    /// approval still pending, a plan on its way.
    @State private var notice: PurchaseFlow.Notice?
    /// Between tapping buy or restore and the server reporting the plan.
    @State private var isConfirming = false
    @State private var runID = 0
    /// The plan a purchase just switched on. Set, the screen shows what it
    /// gives instead of closing: closing in silence left a student who had
    /// just paid unable to tell whether it had worked.
    @State private var bought: Plan?

    /// `plan` and `period` are only where the screen starts; the student
    /// changes both. Snapshots use them to render each state.
    init(autoplay: Bool = true, plan: Plan = .plus, period: PurchaseService.Period = .monthly) {
        self.autoplay = autoplay
        _phase = State(initialValue: autoplay ? .flight : .done)
        _plan = State(initialValue: plan)
        _period = State(initialValue: period)
    }

    /// The three plans, as a student compares them.
    ///
    /// The numbers here are *display* copy; `public.plans` is what enforces
    /// them, read by the gate and the meter alike. They are written out rather
    /// than fetched because a paywall that renders blank while a request is in
    /// flight sells nothing — and because being wrong here costs a wrong price
    /// on a card, never a wrong limit. `PricingTests` is what stops the two
    /// drifting apart.
    enum Plan: String, CaseIterable, Identifiable {
        case free, plus, pro
        var id: String { rawValue }

        var title: String {
            switch self {
            case .free: "Free"
            case .plus: "Plus"
            case .pro:  "Pro"
            }
        }

        var tier: EntitlementService.Tier {
            switch self {
            case .free: .free
            case .plus: .plus
            case .pro:  .pro
            }
        }

        /// Cents, matching `public.plans.price_cents`. The fallback price: once
        /// the App Store has priced a plan for this storefront, that is what
        /// the card shows.
        var priceCents: Int {
            switch self {
            case .free: 0
            case .plus: 999
            case .pro:  1799
            }
        }

        /// Free is "€0", not "Free": its card is already headed "Free", and
        /// "Free / Free" said the name twice where the others show a price.
        var price: String {
            priceCents == 0 ? "€0" : String(format: "€%.2f", Double(priceCents) / 100)
        }

        var period: String { priceCents == 0 ? "always" : "per month" }

        /// The four things that change across plans, in the same order every
        /// time, so the eye can run down a column rather than read three
        /// lists. The second of each pair is said only where the first would
        /// promise too much without it.
        ///
        /// Deliberately not a forty-row feature matrix. A student deciding
        /// between three prices needs to know what the next €7 buys; a wall of
        /// ticks answers a question nobody asked.
        var lines: [(String, String?)] {
            switch self {
            case .free:
                [("5 AI plans a week", nil),
                 ("5 active tasks", nil),
                 ("3 synced rubrics", nil),
                 ("No marking", nil)]
            case .plus:
                [("Unlimited AI plans within fair use", nil),
                 ("10 active tasks", nil),
                 ("5 synced rubrics", nil),
                 ("2 markings a week", nil)]
            case .pro:
                [("Unlimited AI plans within fair use", nil),
                 ("Unlimited tasks", nil),
                 ("Unlimited synced rubrics", "Safety limits apply to tasks and rubrics."),
                 ("5 markings a week", nil)]
            }
        }
    }

    private var isFlying: Bool { phase == .flight }
    private var showsContent: Bool { phase != .flight }

    /// Something in the bar at the bottom has more to say, so the window above
    /// gives up some of its empty space. The words never do.
    private var isTight: Bool { notice != nil || entitlements.refreshFailed }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                window
                VStack(alignment: .leading, spacing: Tokens.Space.betweenBoxes) {
                    // **The picker comes before the detail.**
                    //
                    // With three plans the choice *is* the content: below the
                    // list, the cards landed behind the purchase bar, on a
                    // screen whose entire job is comparing three prices.
                    planPicker
                    if offersYearly {
                        periodPicker
                    } else if purchases.availability == .loading {
                        periodSkeleton
                    }
                    valueList
                }
                .padding(.horizontal, Tokens.Space.edge)
                .padding(.top, isTight ? 12 : 16)
                .padding(.bottom, 16)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDisabled(phase != .done)
        .overlay(alignment: .topTrailing) { close }
        .footBar { purchaseBar }
        // Its own short move; nothing changes the flags inside an animation
        // of their own.
        .animation(Tokens.Motion.quick, value: isTight)
        .overlay { if phase != .done { intro } }
        .sheetPaper()
        .accessibilityHidden(bought != nil)
        .overlay {
            if let bought {
                PurchaseConfirmation(plan: bought) { dismiss() }
                    .transition(.opacity)
            }
        }
        .task(id: runID) { await runIntro() }
        // Prices that failed to load at launch get another try when the
        // student comes to look at them.
        .task {
            if case .failed = purchases.availability { await purchases.load() }
        }
        #if DEBUG
        .task { await rehearsePurchase() }
        #endif
        .onChange(of: plan) { _, _ in notice = nil }
        .onChange(of: period) { _, _ in notice = nil }
        .onAppear { Analytics.shared.record(.paywallViewed) }
    }

    // MARK: - Intro

    /// The whole sheet, then the scene draws back into the window's frame.
    ///
    /// One view changing its own frame rather than two views cross-fading, so
    /// the hill and the cactus keep their places through the move — the whole
    /// point of the shot is that it is the same scene, arriving.
    private var intro: some View {
        GeometryReader { geo in
            PlansNight(isClose: isFlying, flies: true)
                .frame(height: isFlying ? geo.size.height : PlansNight.windowHeight(isTight: isTight))
        }
        .background(alignment: .bottom) { if isFlying { Tokens.Palette.violetLight } }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        // Tapping skips. Someone who has seen it once should not have to sit
        // through it again to reach the price.
        .onTapGesture { finishIntro() }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Skip the introduction")
        .accessibilityAction { finishIntro() }
    }

    private func runIntro() async {
        guard autoplay, !reduceMotion else { phase = .done; return }
        phase = .flight
        try? await Task.sleep(for: .seconds(2.35))
        guard !Task.isCancelled, phase == .flight else { return }
        withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.95)) { phase = .hero }
        try? await Task.sleep(for: .seconds(1.0))
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.4)) { phase = .done }
    }

    private func finishIntro() {
        withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.5)) { phase = .done }
    }

    // MARK: - Content

    /// The page's window: the scene at rest, with the title beside Albus.
    /// Tapping Albus replays the intro.
    private var window: some View {
        PlansNight(isClose: false)
            .contentShape(Rectangle())
            .onTapGesture { runID += 1 }
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Replay the introduction")
            .accessibilityAction { runID += 1 }
            .overlay(alignment: .topLeading) {
                (Text("Albus plans.\n") + Text("You").foregroundStyle(Tokens.Palette.nightAccent) + Text(" progress."))
                    .style(.big(34))
                    .foregroundStyle(.white)
                    .fixedSize()
                    .accessibilityAddTraits(.isHeader)
                    .padding(.leading, Tokens.Space.words)
                    .padding(.top, isTight ? 24 : 36)
                    .allowsHitTesting(false)
                    .rise(showsContent, delay: 0.10)
            }
            .frame(height: PlansNight.windowHeight(isTight: isTight))
            // Up past the top, for when the page is pulled down.
            .background(alignment: .bottom) { Tokens.Palette.night.padding(.top, -900) }
            .accessibilityElement(children: .contain)
    }

    /// Over the page rather than in its window: on a small phone the page
    /// scrolls, and the way out must not scroll with it. The dark disc is
    /// only seen once cream is behind it.
    private var close: some View {
        IconTap(icon: .cross, label: "Close") { dismiss() }
            .foregroundStyle(.white)
            .background(Tokens.Palette.night, in: Circle().inset(by: 3))
            .padding(.top, 12)
            .padding(.trailing, 16)
            .rise(showsContent, delay: 0.40)
    }

    /// What the selected plan includes.
    ///
    /// The list is bound to the picker rather than sitting above it as a fixed
    /// pitch: the question a student is answering is "what do these three cost
    /// me and give me", and a static list of benefits answers neither half.
    private var valueList: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(plan == .free ? "What Free covers" : "What \(plan.title) adds")
                .style(.section)
                .foregroundStyle(Tokens.Palette.ink)
                .accessibilityAddTraits(.isHeader)
                .padding(.leading, Tokens.Space.inside)

            VStack(alignment: .leading, spacing: 0) {
                ForEach(plan.lines, id: \.0) { title, detail in
                    let isMissing = title.hasPrefix("No ")
                    HStack(alignment: .firstTextBaseline, spacing: 16) {
                        (isMissing ? Icon.cross : .check).image(18)
                            .foregroundStyle(isMissing ? Tokens.Palette.grey : Tokens.Palette.violet)
                            .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(title)
                                .style(.bodyStrong)
                                .foregroundStyle(Tokens.Palette.ink)
                            if let detail {
                                Text(detail)
                                    .style(.label)
                                    .foregroundStyle(Tokens.Palette.grey)
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, detail == nil ? 0 : 6)
                    .frame(minHeight: isTight ? 32 : 36)
                    .accessibilityElement(children: .combine)
                }
            }
            .box(isTight: true)
        }
        .padding(.top, isTight ? 2 : 8)
        .rise(showsContent, delay: 0.18)
        .animation(.easeInOut(duration: 0.22), value: plan)
    }

    /// Three cards, cheapest first.
    ///
    /// Free is a card rather than a footnote on purpose. A student on Free is
    /// already using the plan and deserves to see what they have; hiding it
    /// makes the screen a sales page rather than a price list, and makes
    /// "what am I on now" unanswerable from the only screen that knows.
    private var planPicker: some View {
        HStack(alignment: .top, spacing: 10) {
            ForEach(Plan.allCases) { option in
                let shown = price(of: option)
                PlanCard(plan: option,
                         price: shown.amount,
                         period: shown.period,
                         isPriceLoading: showsPriceSkeleton(for: option),
                         isSelected: plan == option,
                         isCurrent: current == option,
                         isTight: isTight || current != .free) { plan = option }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .rise(showsContent, delay: 0.26)
    }

    /// Monthly or yearly. Two labelled parts rather than a switch: the
    /// choice changes what is billed, and a switch reads as on or off.
    private var periodPicker: some View {
        periodBar {
            ForEach(PurchaseService.Period.allCases) { option in
                let isSelected = selectedPeriod == option
                Button { withAnimation(Tokens.Motion.quick) { period = option } } label: {
                    HStack(spacing: 6) {
                        Text(option.title)
                            .style(isSelected ? .lineBold : .line)
                            .foregroundStyle(isSelected ? Tokens.Palette.violetDeep : Tokens.Palette.grey)
                        if option == .yearly, let saving = yearlySaving {
                            Text("Save \(saving)%")
                                .style(.lineStrong)
                                .foregroundStyle(Tokens.Palette.violetDeep)
                        }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .background(isSelected ? Tokens.Palette.wash : .clear,
                                in: RoundedRectangle(cornerRadius: Tokens.Radius.choice, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option == .yearly && yearlySaving != nil
                                    ? "\(option.title), save \(yearlySaving ?? 0) percent"
                                    : option.title)
                .accessibilityAddTraits(isSelected ? [.isSelected] : [])
            }
        }
    }

    /// Its shape while the App Store is asked, so the list below stays where
    /// it is when the prices arrive.
    private var periodSkeleton: some View {
        periodBar {
            ForEach([70.0, 110.0], id: \.self) { width in
                SkeletonBar(width: width, height: 13).frame(maxWidth: .infinity, minHeight: 40)
            }
        }
        .skeleton(label: "Loading monthly and yearly")
    }

    private func periodBar(@ViewBuilder _ parts: () -> some View) -> some View {
        HStack(spacing: 0) { parts() }
            .padding(4)
            .background(Tokens.Palette.box,
                        in: RoundedRectangle(cornerRadius: Tokens.Radius.box, style: .continuous))
            .rise(showsContent, delay: 0.30)
    }

    private var purchaseBar: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                if entitlements.refreshFailed {
                    EntitlementRefreshNotice(isInBar: true)
                }
                if let notice { NoticeBox(notice: notice) }
            }
            .padding(.bottom, isTight ? 10 : 0)

            AlbusButton(title: isBusy ? "" : callToAction,
                        // Nothing to buy while the price is on its way: greyed,
                        // so it does not invite a tap that could only be refused.
                        isEnabled: !isCurrentPlan && !isPriceLoading,
                        isBusy: isBusy, action: purchase)
                .accessibilityLabel(isBusy ? "Working" : isPriceLoading ? "Loading prices" : callToAction)

            if isPriceLoading {
                // The terms quote the billed price, and until the App Store
                // answers the only price to hand is display copy that may be
                // in the wrong currency. Its shape, then the real line.
                VStack(spacing: 6) {
                    SkeletonBar(width: 250, height: 13)
                    SkeletonBar(width: 110, height: 13)
                }
                .padding(.top, 13)
                .skeleton(label: "Loading price")
            } else {
                Balanced { Text(subCaption).style(.label) }
                    .foregroundStyle(Tokens.Palette.grey)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 10)
                    .padding(.top, 10)
            }

            HStack(spacing: 28) {
                footerLink("Restore", action: restore)
                    .disabled(isBusy)
                footerLink("Terms") { openURL(AppLinks.terms) }
                footerLink("Privacy") { openURL(AppLinks.privacy) }
            }
            .padding(.bottom, -6)
        }
        .rise(showsContent, delay: 0.34)
        .allowsHitTesting(showsContent)
    }

    /// Which plan the student is on right now, so the screen can say so rather
    /// than offering to sell them what they already have.
    private var current: Plan {
        Plan(rawValue: entitlements.tier.rawValue) ?? .free
    }

    private var isCurrentPlan: Bool { plan == current }

    private var isBusy: Bool { isConfirming || purchases.isWorking }

    /// The chosen plan's price is still on its way from the App Store.
    private var isPriceLoading: Bool { !isCurrentPlan && showsPriceSkeleton(for: plan) }

    /// Whether a paid plan shows the shape of its price instead of a price.
    ///
    /// While the App Store is being asked, first time or again. A price kept
    /// from an earlier answer may no longer be the App Store's, so it is not
    /// shown as one, and `PurchaseService.purchase` sells nothing until the
    /// answer is in: a purchase is never offered beside a price that may be
    /// wrong, or beside no price at all. A build that cannot buy is never
    /// loading, and shows the display copy.
    static func showsPriceSkeleton(isFree: Bool, availability: PurchaseService.Availability) -> Bool {
        !isFree && availability == .loading
    }

    private func showsPriceSkeleton(for option: Plan) -> Bool {
        Self.showsPriceSkeleton(isFree: option == .free, availability: purchases.availability)
    }

    /// Yearly is offered only once the App Store has priced it for every paid
    /// plan. A build that cannot buy shows monthly display prices.
    private var offersYearly: Bool {
        Plan.allCases.allSatisfy { $0 == .free || purchases.option($0.tier, .yearly) != nil }
    }

    private var selectedPeriod: PurchaseService.Period { offersYearly ? period : .monthly }

    /// What the button would buy, once the App Store has priced it.
    private var selectedOffer: PurchaseService.Option? {
        plan == .free ? nil : purchases.option(plan.tier, selectedPeriod)
    }

    private var yearlySaving: Int? {
        purchases.yearlySaving(plan == .free ? .plus : plan.tier)
    }

    /// What a card says a plan costs: the App Store's price in this
    /// storefront once it has loaded, and until then, or in a build that
    /// cannot buy, the display copy `PricingTests` pins to the server.
    private func price(of option: Plan) -> (amount: String, period: String) {
        if option == .free {
            let written = Plan.allCases.filter { $0 != .free }
                .map { purchases.option($0.tier, selectedPeriod)?.price }
            return (Self.freePrice(copying: written) ?? option.price, option.period)
        }
        if let offer = purchases.option(option.tier, selectedPeriod) {
            return (offer.price, selectedPeriod.unit)
        }
        return (option.price, option.period)
    }

    /// Free's price: zero in the storefront's own format, copied from the
    /// first paid plan the App Store has priced, so it reads as the same
    /// currency as the cards beside it. Plus can be missing where Pro is not.
    nonisolated static func freePrice(copying written: [String?]) -> String? {
        written.lazy.compactMap { $0 }.compactMap { zeroPrice(like: $0) }.first
    }

    /// A price the App Store wrote, with its amount replaced by zero: "€9.99"
    /// becomes "€0", "9,99 €" becomes "0 €", "US$9.99" becomes "US$0". The
    /// amount runs from its first digit to its last, so whatever a storefront
    /// groups thousands with goes with it. Nil when there is no amount in it.
    nonisolated static func zeroPrice(like price: String) -> String? {
        guard let first = price.firstIndex(where: \.isNumber),
              let last = price.lastIndex(where: \.isNumber) else { return nil }
        return price.replacingCharacters(in: first...last, with: "0")
    }

    /// The billed price of the selected plan, as it will be charged.
    private var billed: String {
        let shown = price(of: plan)
        var line = "\(shown.amount) \(shown.period)"
        if selectedPeriod == .yearly, let perWeek = selectedOffer?.pricePerWeek {
            line += " (\(perWeek) a week)"
        }
        return line
    }

    /// Only an offer the App Store says this Apple ID can still take is
    /// called free. Apple gives one trial per subscription group, and a
    /// button that promises a trial the sheet then doesn't show is a
    /// rejection.
    private var callToAction: String {
        if isCurrentPlan { return "Your plan" }
        if plan == .free { return current == .free ? "Free is included" : "Manage subscription" }
        if current == .free {
            if let trial = selectedOffer?.freeTrial { return "Start \(trial) free" }
            return "Subscribe to \(plan.title)"
        }
        return "Switch to \(plan.title)"
    }

    /// The terms under the button. The billed amount is always here in full,
    /// and the trial, when there is one, is described as what comes before it.
    private var subCaption: String {
        if isCurrentPlan {
            return plan == .free
                ? "You're on Free. Pick a plan above to see what it adds."
                : "You're on \(plan.title). Thank you."
        }
        if plan == .free {
            return current == .free
                ? "Free needs no subscription."
                : "Cancel in your Apple subscriptions. \(current.title) stays until the time you paid for runs out."
        }
        if current == .free {
            if let trial = selectedOffer?.freeTrial {
                return "\(trial) free, then \(billed). Renews automatically. Cancel anytime."
            }
            return "\(billed). Renews automatically. Cancel anytime."
        }
        return plan.tier > current.tier
            ? "\(billed). Starts now."
            : "\(billed). Starts at your next renewal."
    }

    private func footerLink(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .underline()
                .style(.label)
                .foregroundStyle(Tokens.Palette.grey)
                .frame(minHeight: Tokens.Space.touch)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }

    /// Hands off to the App Store, then waits for the server.
    ///
    /// The plan never comes from the phone: the server hears about the
    /// purchase from RevenueCat and `PurchaseFlow` waits until it says so.
    /// Choosing Free while paying opens Apple's subscription page, which is
    /// the only place a subscription can be cancelled.
    private func purchase() {
        guard !isCurrentPlan, !isBusy else { return }
        notice = nil
        if plan == .free {
            Task { await PurchaseFlow.manageSubscription(purchases: purchases) { openURL($0) } }
            return
        }
        Task {
            isConfirming = true
            defer { isConfirming = false }
            // A load that failed (offline when the screen opened) gets one
            // more try before the student is told anything.
            if selectedOffer == nil, case .failed = purchases.availability {
                await purchases.load()
            }
            guard let offer = selectedOffer else {
                notice = PurchaseFlow.Notice(unavailableReason)
                return
            }
            switch await PurchaseFlow.buy(offer, purchases: purchases, entitlements: entitlements) {
            case .unlocked: showBought()
            case .message(let message): notice = message
            case .nothing: break
            }
        }
    }

    /// The plan the server now reports, which `PurchaseFlow` has already
    /// checked is at least the one bought, so the heading names what the
    /// student actually has.
    private func showBought() {
        guard let tier = Plan(rawValue: entitlements.tier.rawValue), tier != .free else {
            dismiss()
            return
        }
        reveal(tier)
    }

    /// Over the plans screen, quickly: the confirmation's own entrance starts
    /// as it arrives, and a slow fade would hide its first moves.
    private func reveal(_ tier: Plan) {
        withAnimation(.easeOut(duration: 0.2)) { bought = tier }
    }

    #if DEBUG
    /// `-albus.debug.purchaseConfirmation plus|pro`: once the plans screen's
    /// intro is over, what a purchase leads to arrives over it the way a real
    /// one does. A simulator has no other way to reach it: it cannot buy.
    private func rehearsePurchase() async {
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "-albus.debug.purchaseConfirmation"),
              arguments.index(after: flag) < arguments.endIndex,
              let tier = Plan(rawValue: arguments[arguments.index(after: flag)]),
              tier != .free
        else { return }
        try? await Task.sleep(for: .seconds(4))
        guard !Task.isCancelled else { return }
        reveal(tier)
    }
    #endif

    private func restore() {
        guard !isBusy else { return }
        notice = nil
        Task {
            isConfirming = true
            defer { isConfirming = false }
            notice = await PurchaseFlow.restore(purchases: purchases, entitlements: entitlements)
        }
    }

    private var unavailableReason: String {
        switch purchases.availability {
        case .failed(let reason): reason
        case .loading: "Still loading prices. Try again in a moment."
        case .unavailable: "Purchases aren't available in this version of Albus."
        case .ready: "That plan isn't on sale right now."
        }
    }

    // MARK: - Plan card

    private struct PlanCard: View {
        let plan: Plan
        let price: String
        let period: String
        /// The App Store's price is still on its way: its shape rather than
        /// display copy that may be in the wrong currency.
        var isPriceLoading = false
        let isSelected: Bool
        /// Whether this is the plan the student is already on. Marked rather
        /// than hidden — "you are here" is the most useful thing a price list
        /// can tell somebody who already pays.
        let isCurrent: Bool
        var isTight = false
        let action: () -> Void

        private var quiet: Color { isSelected ? .white : Tokens.Palette.grey }

        var body: some View {
            Button(action: action) {
                VStack(spacing: 0) {
                    Text(plan.title).style(.boxTitle)
                    if isPriceLoading {
                        // Sized to the two lines they stand in for, so nothing
                        // moves when the price arrives.
                        VStack(spacing: 0) {
                            SkeletonBar(width: 64, height: 21).frame(height: 36)
                            SkeletonBar(width: 52, height: 12).frame(height: 20)
                        }
                        .opacity(isSelected ? 0.4 : 1)
                        .skeleton()
                    } else {
                        Text(price)
                            .style(.figure(23))
                            .minimumScaleFactor(0.6)
                            .frame(height: 36)
                        // Free's own "always" says less than "Current" does.
                        Text(isCurrent && plan == .free ? "Current" : period)
                            .style(.label)
                            .foregroundStyle(quiet)
                            .frame(height: 20)
                    }
                    if isCurrent && plan != .free {
                        Text("Current")
                            .font(Tokens.TextStyle.lineBold.font)
                            .foregroundStyle(isSelected ? .white : Tokens.Palette.ink)
                            .minimumScaleFactor(0.8)
                            .frame(height: 20)
                    }
                }
                .lineLimit(1)
                .foregroundStyle(isSelected ? .white : Tokens.Palette.ink)
                .padding(.horizontal, 8)
                .padding(.vertical, isTight ? 13 : 18)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background(isSelected ? Tokens.Palette.violet : Tokens.Palette.box,
                            in: RoundedRectangle(cornerRadius: Tokens.Radius.box, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel(
                "\(plan.title), " + (isPriceLoading ? "price loading" : "\(price) \(period)")
                + (isCurrent ? ", your current plan" : ""))
            .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        }
    }

    /// The last thing the student tried, right above the button it was about.
    private struct NoticeBox: View {
        let notice: PurchaseFlow.Notice

        private var words: Text {
            let sentence = notice.text
            guard let end = sentence.range(of: ". ", options: .backwards) else { return Text(sentence) }
            return Text(sentence[..<end.lowerBound] + ".").font(Tokens.TextStyle.lineBold.font)
                + Text(" " + sentence[end.upperBound...])
        }

        var body: some View {
            words
                .style(.line)
                .foregroundStyle(Tokens.Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .background(fill, in: RoundedRectangle(cornerRadius: Tokens.Radius.choice, style: .continuous))
                .transition(.opacity)
                .onAppear { AccessibilityNotification.Announcement(notice.text).post() }
                .onChange(of: notice) { _, now in AccessibilityNotification.Announcement(now.text).post() }
        }

        private var fill: Color {
            switch notice.tone {
            case .problem: Tokens.Palette.amberBox
            case .waiting: Tokens.Palette.wash
            case .good: Tokens.Palette.greenBox
            }
        }
    }
}

// MARK: - The night

/// Night, a violet hill, and Albus standing on it: the window of the plans
/// page, and, seen from close by, the scene the page opens on.
struct PlansNight: View {
    /// Filling the sheet, rather than small beside the title.
    let isClose: Bool
    /// Albus arrives from the lower right instead of standing there already.
    var flies = false

    @State private var landed = false

    /// Drawn once at the larger size and scaled down, so the move from close
    /// by to the window is one movement of one drawing.
    private static let large: CGFloat = 204
    private static let small: CGFloat = 88

    static func windowHeight(isTight: Bool) -> CGFloat { isTight ? 166 : 194 }

    var body: some View {
        GeometryReader { geo in
            let hill = isClose
                ? CGRect(x: geo.size.width / 2 - 520, y: geo.size.height * 0.589, width: 1040, height: 1040)
                : CGRect(x: geo.size.width - 84 - 260, y: geo.size.height - 42, width: 520, height: 520)
            let isHere = landed || !flies

            Tokens.Palette.night
            Circle()
                .fill(Tokens.Palette.violetLight)
                .frame(width: hill.width, height: hill.height)
                .position(x: hill.midX, y: hill.midY)
            AlbusCactus(size: Self.large, mood: .calm)
                .rotationEffect(.degrees(isHere ? 0 : -30), anchor: .bottom)
                .scaleEffect(isHere ? 1 : 0.62, anchor: .bottom)
                .offset(x: isHere ? 0 : 230, y: isHere ? 0 : 380)
                .opacity(isHere ? 1 : 0)
                .frame(width: Self.large, height: Self.large * 1.267, alignment: .bottom)
                .scaleEffect(isClose ? 1 : Self.small / Self.large, anchor: .bottom)
                // The pot's artwork ends a little above the drawing's edge,
                // and it stands just inside the hill.
                .position(x: hill.midX, y: hill.minY + (isClose ? 18 : 8) - Self.large * 1.267 / 2)
        }
        .clipped()
        .accessibilityHidden(true)
        .onAppear {
            guard flies else { return }
            withAnimation(.timingCurve(0.3, 0.9, 0.3, 1, duration: 1.06).delay(0.5)) { landed = true }
        }
    }
}

private extension View {
    /// Content rises and fades in once the intro clears.
    func rise(_ shown: Bool, delay: Double) -> some View {
        opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 16)
            .animation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.6).delay(delay), value: shown)
    }
}
