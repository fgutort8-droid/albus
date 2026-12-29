import SwiftUI

/// What a student sees the moment a purchase goes through.
///
/// `PaywallScreen` used to close on `.unlocked` without a word, so a student
/// who had just paid had no way to tell it had worked. This takes its place:
/// the plans screen's own night, Albus celebrating on the hill, and the four
/// things the plan they bought now gives them.
///
/// The motion is the purchase study in `Albus Motion notes.md`. Albus hops,
/// the bud on his head opens, and the four lines are ticked off, the first
/// with the one success haptic: 1.3 seconds in all. None of it stands
/// between the student and the app. "Start planning" works from the first
/// frame, a tap anywhere finishes the entrance, and with Reduce Motion the
/// screen opens finished.
struct PurchaseConfirmation: View {
    let plan: PaywallScreen.Plan
    /// One moment of the entrance, in seconds, held still. For snapshots.
    var frozenAt: Double?
    let onDone: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The entrance's first frame. Every pose is measured from it.
    @State private var start = Date.now
    /// The first line is ticked. Its change is the success haptic, so it is set
    /// once, whichever way the entrance ends.
    @State private var ticked = false
    /// The entrance is over, or was cut short.
    @State private var settled = false
    /// Albus at rest, breathing. Started on its own, after the entrance.
    @State private var breathing = false
    @AccessibilityFocusState private var headingFocused: Bool

    /// The lines the plans screen lists for this plan, without their detail.
    var benefits: [String] { plan.lines.map(\.0) }

    /// Nothing left to move: finished, skipped, held for a snapshot, or a
    /// student who asked the system for less motion.
    private var isStill: Bool { settled || reduceMotion || frozenAt != nil }

    var body: some View {
        GeometryReader { geo in
            let hero = Self.heroHeight(for: geo.size)
            ScrollView {
                TimelineView(.animation(paused: isStill)) { timeline in
                    page(at: moment(timeline.date), heroHeight: hero)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .footBar {
                AlbusButton(title: "Start planning") {
                    finish()
                    onDone()
                }
                FootNote("Change or cancel any time in Settings.")
            }
            // The hill is the page's paper, from Albus's feet down.
            .background(alignment: .top) {
                Circle()
                    .fill(Tokens.Palette.violetLight)
                    .frame(width: 820, height: 820)
                    .offset(y: hero * 0.745)
            }
        }
        .background(Tokens.Palette.night.ignoresSafeArea())
        .clipped()
        .sensoryFeedback(.success, trigger: ticked)
        .task { await play() }
        .onChange(of: reduceMotion) { _, reduced in if reduced { finish() } }
        .onChange(of: settled) { _, isSettled in
            guard isSettled, frozenAt == nil else { return }
            // A moment after the frame that put everything in place, so the
            // endless repeat is the only change it carries. Started in the
            // same update as a skip, it would also carry the jump from
            // mid-hop and replay it forever. Reduce Motion is not checked
            // here, where it could be stale by the time this runs:
            // `breathes` reads it on every frame.
            Task {
                try? await Task.sleep(for: .milliseconds(100))
                breathing = true
            }
        }
    }

    /// Breathing is wanted and the student has not asked for less motion.
    /// Read where it is drawn, so turning Reduce Motion on mid-screen stops it.
    private var breathes: Bool { breathing && !reduceMotion }

    /// Seconds into the entrance; past its end once nothing moves.
    private func moment(_ date: Date) -> Double {
        if let frozenAt { return frozenAt }
        return isStill ? .infinity : date.timeIntervalSince(start)
    }

    private func play() async {
        guard frozenAt == nil else { return }
        headingFocused = true
        guard !reduceMotion else { finish(); return }
        try? await Task.sleep(for: .seconds(max(0, Entrance.success - Date.now.timeIntervalSince(start))))
        guard !Task.isCancelled else { return }
        ticked = true
        try? await Task.sleep(for: .seconds(max(0, Entrance.end - Date.now.timeIntervalSince(start))))
        guard !Task.isCancelled else { return }
        settled = true
    }

    /// Everything in its final place at once — and the haptic, if nothing was
    /// ticked yet: one per purchase, never two and never none.
    private func finish() {
        ticked = true
        settled = true
    }

    // MARK: - Page

    private func page(at t: Double, heroHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            heading
                .padding(.leading, Tokens.Space.words)
                .padding(.top, 36)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: heroHeight, alignment: .top)
                .overlay(alignment: .bottom) { albus(at: t, heroHeight: heroHeight) }
            benefitList(at: t)
                .padding(.horizontal, Tokens.Space.edge)
                .padding(.top, 14)
                .padding(.bottom, 16)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: finish)
    }

    private var heading: some View {
        (Text("You're on ") + Text(plan.title).foregroundStyle(Tokens.Palette.nightAccent))
            .style(.big(34))
            .foregroundStyle(.white)
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused($headingFocused)
    }

    private func benefitList(at t: Double) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(benefits.enumerated()), id: \.offset) { index, line in
                let tick = Entrance.check(index, at: t)
                HStack(spacing: 12) {
                    // The rings and the words are there from the first
                    // frame; only the ticks arrive, so nothing reflows.
                    ZStack {
                        ChoiceMark(isOn: false)
                        ChoiceMark(isOn: true)
                            .scaleEffect(tick.scaleX)
                            .offset(y: tick.offsetY)
                            .opacity(tick.opacity)
                    }
                    .frame(width: 28)
                    .accessibilityHidden(true)
                    Text(line)
                        .style(.bodyStrong)
                        .foregroundStyle(Tokens.Palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 46)
            }
        }
        .box(isTight: true)
    }

    /// Albus on the hill, a little smaller where the phone is short.
    private func albus(at t: Double, heroHeight: CGFloat) -> some View {
        let pose = Entrance.albus(at: t)
        let rest = breathes ? CGSize(width: 1.012, height: 1.025) : CGSize(width: 1, height: 1)
        let size = 180 * min(1, (heroHeight - 100) / 304)

        return AlbusCactus(size: size, mood: .calm, bloom: Entrance.bloom(at: t))
            .scaleEffect(x: pose.scaleX, y: pose.scaleY, anchor: .bottom)
            .scaleEffect(rest, anchor: .bottom)
            // The repeat only while breathing is allowed. The moment
            // it is not, a plain animation takes over from it, which
            // is what ends it.
            .animation(breathes ? .easeInOut(duration: 2.4).repeatForever(autoreverses: true)
                                : .default,
                       value: breathes)
            .offset(y: pose.offsetY)
            // His feet, just inside the hill.
            .padding(.bottom, heroHeight * 0.255 - 20)
            .accessibilityHidden(true)
    }

    /// The scene over the four lines, shorter on a small phone so they and the
    /// button still fit without scrolling. 340 is everything below the scene
    /// at the screen's text sizes, the button included.
    static func heroHeight(for size: CGSize) -> CGFloat {
        min(404, max(230, size.height - 340))
    }

    // MARK: - Entrance

    /// When each piece moves, in seconds from the first frame, and where it is
    /// at any moment. Poses depend on time alone, so a tap can put everything
    /// in its final place in one frame and a snapshot can hold any moment.
    enum Entrance {
        /// Albus leaves the ground and lands again.
        static let hopping = 0.12...0.60
        /// The bud opens.
        static let blooming = 0.42...0.78
        /// The first line is ticked: the success haptic.
        static let success = 0.78
        /// The last tick is in.
        static let end = 1.32

        /// Each line is ticked 0.12s after the one above it.
        static func ticking(_ line: Int) -> ClosedRange<Double> {
            let start = success + 0.12 * Double(line)
            return start...(start + 0.18)
        }

        struct Pose: Equatable {
            var offsetY: CGFloat = 0
            var scaleX: CGFloat = 1
            var scaleY: CGFloat = 1
            var opacity: Double = 1
        }

        private static let hopKeys = [0, 0.2, 0.5, 0.75, 1]

        /// A squash before he goes, a stretch in the air, a squash as he lands.
        static func albus(at t: Double) -> Pose {
            let p = progress(t, hopping)
            return Pose(offsetY: -keyframes(p, hopKeys, [0, 0, 14, 0, 0], .easeInOut),
                        scaleX: keyframes(p, hopKeys, [1, 1.035, 0.99, 1.035, 1], .easeInOut),
                        scaleY: keyframes(p, hopKeys, [1, 0.96, 1.015, 0.96, 1], .easeInOut))
        }

        static func bloom(at t: Double) -> Double {
            Curve.lift(progress(t, blooming))
        }

        static func check(_ line: Int, at t: Double) -> Pose {
            let p = Curve.quick(progress(t, ticking(line)))
            let scale = 0.84 + 0.16 * p
            return Pose(offsetY: 2 * (1 - p), scaleX: scale, scaleY: scale, opacity: p)
        }

        /// How far through `span` the moment `t` is: 0 before it, 1 after it.
        static func progress(_ t: Double, _ span: ClosedRange<Double>) -> Double {
            min(max((t - span.lowerBound) / (span.upperBound - span.lowerBound), 0), 1)
        }

        /// A value through keyframes at fractions `keys` of the way, eased
        /// between each pair as CSS eases a keyframe animation.
        static func keyframes(_ p: Double, _ keys: [Double], _ values: [Double], _ curve: Curve) -> Double {
            guard p > keys[0] else { return values[0] }
            // Strictly before each key, so a moment on a key, or past the
            // last, returns that key's value exactly rather than nearly.
            for index in 1..<keys.count where p < keys[index] {
                let local = (p - keys[index - 1]) / (keys[index] - keys[index - 1])
                return values[index - 1] + (values[index] - values[index - 1]) * curve(local)
            }
            return values[values.count - 1]
        }
    }

    /// A CSS `cubic-bezier`, so the timings read as the motion study wrote them.
    struct Curve {
        let x1: Double, y1: Double, x2: Double, y2: Double

        static let easeInOut = Curve(x1: 0.42, y1: 0, x2: 0.58, y2: 1)
        /// `Tokens.Motion.quick`'s ease-out.
        static let quick = Curve(x1: 0, y1: 0, x2: 0.58, y2: 1)
        /// The curve the plans screen's own entrance uses.
        static let lift = Curve(x1: 0.22, y1: 1, x2: 0.36, y2: 1)

        /// The curve's height where it is `x` of the way along. Its x only ever
        /// rises, so halving the interval finds the point to well under a
        /// thousandth in twenty steps.
        func callAsFunction(_ x: Double) -> Double {
            guard x > 0 else { return 0 }
            guard x < 1 else { return 1 }
            var low = 0.0, high = 1.0
            for _ in 0..<20 {
                let mid = (low + high) / 2
                if Self.bezier(mid, x1, x2) < x { low = mid } else { high = mid }
            }
            return Self.bezier((low + high) / 2, y1, y2)
        }

        /// One coordinate of a cubic Bézier from 0 to 1 through `a` and `b`.
        private static func bezier(_ t: Double, _ a: Double, _ b: Double) -> Double {
            let u = 1 - t
            return 3 * u * u * t * a + 3 * u * t * t * b + t * t * t
        }
    }
}

#Preview("Plus, in the air") {
    PurchaseConfirmation(plan: .plus, frozenAt: 0.36) {}
}

#Preview("Pro") {
    PurchaseConfirmation(plan: .pro) {}
}
