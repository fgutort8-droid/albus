import SwiftUI
import SwiftData
import AlbusCore

/// Focus Mode: one step, one timer, nothing else.
///
/// Deliberately the only dark screen in the app. The contrast is the point —
/// the world goes quiet, the cactus is the only thing to look at, and there is
/// nothing to tap that is not the session.
///
/// **What it honestly cannot do.** iOS gives no app the ability to block other
/// apps; only Screen Time can, and only for a device's own owner. So this does
/// not claim to lock anything. It keeps the screen awake, counts real time,
/// notices when you leave, and tells you when the timer is done.
struct FocusModeScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Environment(FocusSession.self) private var session
    @Environment(PlanCoordinator.self) private var coordinator
    @Environment(Preferences.self) private var preferences

    let record: PlanSessionRecord

    @State private var showingEndEarly = false
    @State private var didRequestNotifications = false

    /// How far Albus's bud has opened: a finished session puts him in flower.
    @State private var bloom = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { page in
            let whole = page.size.height + page.safeAreaInsets.top + page.safeAreaInsets.bottom
            VStack(spacing: 0) {
                night.frame(height: whole * 0.531 - page.safeAreaInsets.top)
                Tokens.Palette.violetLedge.frame(height: WindowLayout.ledge)
                countdown.padding(.top, 20)
                Spacer(minLength: 12)
                controls
                    .padding(.horizontal, 24)
                    .padding(.bottom, page.safeAreaInsets.bottom == 0 ? 14 : 0)
            }
        }
        .background(Tokens.Palette.night.ignoresSafeArea())
        .statusBar(isLight: true, isHidden: true)
        .onChange(of: session.phase, initial: true) { _, phase in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.9)) { bloom = phase == .finished ? 1 : 0 }
        }
        // A study timer that lets the screen sleep is a study timer nobody
        // watches. Reset on the way out so it does not leak into the app.
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            session.start(record, context: context)
            Task {
                guard !didRequestNotifications else { return }
                didRequestNotifications = true
                // A beat, so the student sees the screen they just opened
                // before iOS puts a dialog over it. Asking here at all is
                // deliberate: this is the first moment the permission is
                // actually worth anything.
                try? await Task.sleep(for: .milliseconds(900))
                await NotificationScheduler().requestPermission()
            }
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: scenePhase) { _, phase in
            // Only a real departure counts.
            //
            // `.inactive` is not leaving: an alert, Control Centre, a
            // notification banner or the app switcher preview all produce it
            // while the student is still sitting there. Counting those told a
            // student who had not moved that Albus "noticed you left once" —
            // the permission prompt on this very screen triggered it.
            if phase == .background { session.noteLeftApp() }
        }
        .interactiveDismissDisabled(session.phase == .running)
        .question("End this session early?",
                  message: "Albus records the \(DurationText.short(minutes: max(1, session.focusedSeconds / 60))) on your timer, rather than the \(DurationText.short(minutes: record.plannedSeconds / 60)) planned.",
                  isPresented: $showingEndEarly,
                  choices: [
                      DialogChoice(title: "Done — I finished the step") { end(completed: true) },
                      DialogChoice(title: "Stop, still to do", kind: .soft) { end(completed: false) },
                      .cancel("Keep going")
                  ])
    }

    // MARK: - Pieces

    /// The step's name, and Albus with his eyes closed in front of the moon.
    private var night: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(record.subtask?.title ?? "Study session")
                        .style(.section)
                        .foregroundStyle(.white)
                        .accessibilityAddTraits(.isHeader)
                    if let assignment = record.subtask?.assignment {
                        Text(assignment.course?.displayName ?? assignment.typeTitle)
                            .style(.body)
                            .foregroundStyle(Tokens.Palette.onNight)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                IconTap(icon: .cross, label: "Leave focus mode") { close() }
                    .foregroundStyle(.white)
                    .padding(.top, -10)
            }
            .padding(.leading, 32)
            .padding(.trailing, 21)
            .padding(.top, 14)

            // The same week the rest of the app is showing. Mood is a fact
            // about the student's workload, not about the length of whichever
            // block happens to be open.
            ViewThatFits(in: .vertical) {
                ForEach([208.0, 170, 130, 96], id: \.self) { size in
                    AlbusCactus(size: size, mood: .init(coordinator.workload),
                                isResting: session.phase == .running, bloom: bloom)
                        .padding(.top, 12)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, -8)
        }
        .background { Moon(isActive: session.phase == .running) }
    }

    private var countdown: some View {
        VStack(spacing: 0) {
            // The digits change without rolling: rolling them every second took
            // a quarter of a processor core for as long as the timer ran.
            Text(timeString(session.remainingSeconds))
                .style(.figure(92))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .foregroundStyle(.white)

            Balanced {
                Text(statusLine)
                    .style(.body)
                    .foregroundStyle(Tokens.Palette.onNight)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Capsule()
                .fill(Tokens.Palette.nightTrack)
                .overlay(alignment: .leading) {
                    GeometryReader { track in
                        Capsule().fill(Tokens.Palette.nightFill)
                            .frame(width: track.size.width * min(1, max(0, session.progress)))
                    }
                }
                .frame(width: 280, height: 4)
                .padding(.top, 18)
        }
        .padding(.horizontal, 40)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Time remaining")
        .accessibilityValue(timeString(session.remainingSeconds))
    }

    private var statusLine: String {
        switch session.phase {
        case .finished:
            "Session complete. \(DurationText.short(minutes: max(1, session.focusedSeconds / 60))) focused."
        case .paused:
            "Paused. Time is not counting."
        case .running where session.interruptions > 0:
            "Albus can't lock other apps — but it noticed you left \(session.interruptions == 1 ? "once" : "\(session.interruptions) times")."
        case .running:
            "Albus can't lock your phone. This is you and the timer."
        case .idle:
            "Ready when you are."
        }
    }

    private var controls: some View {
        VStack(spacing: 4) {
            switch session.phase {
            case .finished:
                AlbusButton(title: "Done — mark the step complete") { end(completed: true) }
                AlbusButton(title: "Not finished yet", kind: .wordNight) { end(completed: false) }
            case .running:
                AlbusButton(title: "Pause", kind: .dusk) { session.pause() }
                AlbusButton(title: "I'm done early", kind: .wordNight) { showingEndEarly = true }
            case .paused:
                AlbusButton(title: "Resume") { session.resume() }
                AlbusButton(title: "End session", kind: .wordNight) { showingEndEarly = true }
            case .idle:
                EmptyView()
            }
        }
    }

    // MARK: - Actions

    private func end(completed: Bool) {
        session.finish(completedWork: completed, context: context,
                       coordinator: coordinator,
                       availability: preferences.availability)
        dismiss()
    }

    /// Closing without ending banks the time and leaves the session to do.
    private func close() {
        session.cancel(context: context)
        dismiss()
    }

    private func timeString(_ seconds: Int) -> String {
        let m = seconds / 60, s = seconds % 60
        return String(format: "%02d:%02d", m, s)
    }
}

/// The moon behind Albus. It breathes slowly while the timer runs, so the
/// screen feels alive without asking for attention.
///
/// Paused, it settles and holds still. And it never breathes for a student who
/// asked the system for less motion.
///
/// The system draws the breath, not the app. This page stays open for an hour,
/// and as a SwiftUI animation it kept 6% of a processor core at work for all of
/// it, against less than 1% now (measured in the simulator).
private struct Moon: View {
    let isActive: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        MoonShape(breathes: isActive && !reduceMotion, settlesAtOnce: reduceMotion)
            // Room for the part above the words where the window is lower than
            // the moon. Below, the ledge cuts it in half.
            .padding(.top, -400)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct MoonShape: UIViewRepresentable {
    let breathes: Bool
    let settlesAtOnce: Bool

    func makeUIView(context: Context) -> MoonView { MoonView() }
    func updateUIView(_ view: MoonView, context: Context) {
        view.set(breathes: breathes, settlesAtOnce: settlesAtOnce)
    }
}

final class MoonView: UIView {
    private static let size: CGFloat = 360
    private static let breath = "breath"
    private let moon = CALayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        moon.bounds = CGRect(x: 0, y: 0, width: Self.size, height: Self.size)
        moon.cornerRadius = Self.size / 2
        moon.backgroundColor = UIColor(Tokens.Palette.nightLight).cgColor
        layer.addSublayer(moon)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not from a storyboard") }

    var isBreathing: Bool { moon.animation(forKey: Self.breath) != nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        moon.position = CGPoint(x: bounds.midX, y: bounds.maxY)
        CATransaction.commit()
    }

    func set(breathes: Bool, settlesAtOnce: Bool) {
        guard breathes != isBreathing else { return }
        if breathes {
            let breath = CABasicAnimation(keyPath: "transform.scale")
            breath.fromValue = 1
            breath.toValue = 1.05
            breath.duration = 4
            breath.autoreverses = true
            breath.repeatCount = .infinity
            breath.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            // It moves two points a second: more frames would only cost battery.
            breath.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 30)
            // Still breathing after a visit to another app.
            breath.isRemovedOnCompletion = false
            moon.add(breath, forKey: Self.breath)
        } else {
            let now = moon.presentation()?.value(forKeyPath: "transform.scale")
            moon.removeAnimation(forKey: Self.breath)
            guard !settlesAtOnce, let now else { return }
            let settle = CABasicAnimation(keyPath: "transform.scale")
            settle.fromValue = now
            settle.toValue = 1
            settle.duration = 0.6
            settle.timingFunction = CAMediaTimingFunction(name: .easeOut)
            moon.add(settle, forKey: "settle")
        }
    }
}
