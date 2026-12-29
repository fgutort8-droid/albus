import SwiftUI
import Testing
import UIKit
import AlbusCore
@testable import Albus

/// The pieces every screen is built from, where they work something out
/// rather than draw it.
@MainActor
@Suite("The new look")
struct NewLookTests {

    // MARK: - What the drawings need

    @Test("every icon is in the app, so none is drawn as nothing")
    func iconsAreBundled() {
        for icon in Icon.allCases {
            #expect(UIImage(named: "Icons/" + icon.rawValue) != nil, "\(icon.rawValue)")
        }
    }

    /// A font that is not registered falls back to the system's without a word.
    @Test("both typefaces are registered", arguments: [
        "Figtree-Medium", "Figtree-SemiBold", "Figtree-Bold", "Gabarito-Medium", "Gabarito-SemiBold",
    ])
    func fontsAreBundled(face: String) {
        #expect(UIFont(name: face, size: 16)?.fontName == face)
    }

    @Test("the licences the fonts and icons ask for ship with the app")
    func licencesAreBundled() throws {
        let url = try #require(Bundle.main.url(forResource: "Licences", withExtension: "txt"))
        let text = try String(contentsOf: url, encoding: .utf8)
        for name in ["Figtree", "Gabarito", "Phosphor", "SIL OPEN FONT LICENSE", "MIT License"] {
            #expect(text.localizedCaseInsensitiveContains(name), "\(name)")
        }
    }

    // MARK: - A task's plant

    @Test("a plant has a leaf for each step, green when it is done")
    func leaves() {
        #expect(Plant.leaves(steps: 5, done: 2) == (5, 2))
        #expect(Plant.leaves(steps: 0, done: 0) == (0, 0))
        #expect(Plant.leaves(steps: 9, done: 9) == (9, 9))
    }

    @Test("a long plan's leaves are shares of it: none before the first step, all only at the last")
    func leavesOfALongPlan() {
        for steps in 10...40 {
            let all = Plant.leaves(steps: steps, done: 0).all
            #expect(all <= 9)
            #expect(Plant.leaves(steps: steps, done: 0).green == 0)
            #expect(Plant.leaves(steps: steps, done: steps - 1).green < all, "\(steps) steps")
            #expect(Plant.leaves(steps: steps, done: steps).green == all)
        }
    }

    // MARK: - The calendar

    private var monday: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_GB")
        calendar.timeZone = .gmt
        calendar.firstWeekday = 2
        return calendar
    }

    private func day(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) throws -> Date {
        try #require(monday.date(from: DateComponents(year: year, month: month, day: day, hour: hour)))
    }

    @Test("each day of the month stands under its own letter")
    func daysMatchTheirLetters() throws {
        var sunday = monday
        sunday.firstWeekday = 1
        for calendar in [monday, sunday] {
            let letters = MonthGrid.letters(calendar: calendar)
            for month in 1...12 {
                let days = MonthGrid.days(of: try day(2027, month, 15), calendar: calendar)
                #expect(days.count.isMultiple(of: 7))
                for (index, day) in days.enumerated() {
                    let weekday = calendar.component(.weekday, from: day.date)
                    #expect(letters[index % 7] == calendar.veryShortStandaloneWeekdaySymbols[weekday - 1])
                }
                #expect(days.filter(\.isInMonth).count
                        == calendar.range(of: .day, in: .month, for: try self.day(2027, month, 15))?.count)
            }
        }
        #expect(MonthGrid.letters(calendar: monday).first == "M")
    }

    @Test("choosing another day keeps the time, and never lands in the past")
    func movingADeadline() throws {
        let from = try day(2027, 1, 12, hour: 17)
        let now = try day(2027, 1, 12, hour: 9)
        #expect(DateTimePills.moving(from, to: try day(2027, 1, 20), notBefore: now, calendar: monday)
                == (try day(2027, 1, 20, hour: 17)))
        let late = try day(2027, 1, 12, hour: 20)
        #expect(DateTimePills.moving(from, to: now, notBefore: late, calendar: monday) == late)
    }

    // MARK: - Problems

    @Test("a problem's first sentence is its title, and the rest what to do")
    func problemSentences() {
        let two = ProblemBox(sentence: "The App Store had a problem. Try again in a moment.")
        #expect(two.title == "The App Store had a problem")
        #expect(two.message == "Try again in a moment.")
        let one = ProblemBox(sentence: "Restoring isn't available right now.")
        #expect(one.title == nil)
        #expect(one.message == "Restoring isn't available right now.")
    }

    // MARK: - The bar at the bottom

    @Observable final class Switch { var isOn = false }
    final class Seen { var values: [Bool] = [] }
    /// Notes each value it is drawn with.
    struct Noting: View {
        let isOn: Bool
        let seen: Seen
        var body: some View {
            let _ = seen.values.append(isOn)
            Text(isOn ? "on" : "off")
        }
    }
    struct Barred: View {
        let model: Switch
        let seen: Seen
        var body: some View { Color.clear.footBar { Noting(isOn: model.isOn, seen: seen) } }
    }

    /// It once read the home indicator's height from the window while it was
    /// being drawn, and on iOS 26 was then never drawn again: "Deleting your
    /// account…" stayed on the button after the deletion had stopped.
    @Test("the button in the bar follows what the page knows")
    func footBarUpdates() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let model = Switch(), seen = Seen()
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Barred(model: model, seen: seen))
        window.isHidden = false
        defer { window.isHidden = true }

        func waitFor(_ value: Bool) async throws {
            for _ in 0..<60 where seen.values.last != value { try await Task.sleep(for: .milliseconds(50)) }
            #expect(seen.values.last == value)
        }
        try await waitFor(false)
        model.isOn = true
        try await waitFor(true)
        model.isOn = false
        try await waitFor(false)
    }

    /// Focus Mode stays open for an hour, so its moon breathes only while the
    /// timer runs, and never twice over when the page is drawn again.
    @Test("the moon breathes while the timer runs, and stops when it does")
    func moonBreathes() {
        let moon = MoonView()
        #expect(!moon.isBreathing)
        moon.set(breathes: true, settlesAtOnce: false)
        #expect(moon.isBreathing)
        moon.set(breathes: true, settlesAtOnce: false)
        #expect(moon.isBreathing)
        moon.set(breathes: false, settlesAtOnce: false)
        #expect(!moon.isBreathing)
    }

    /// The same mistake anywhere else would freeze whatever makes it.
    @Test("no view reads the window's insets or the screen while it is drawn")
    func nothingReadsTheWindow() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Albus")
        for folder in ["Components", "Screens", "Shell"] {
            let here = app.appendingPathComponent(folder)
            for file in try FileManager.default.contentsOfDirectory(atPath: here.path) where file.hasSuffix(".swift") {
                let source = try String(contentsOf: here.appendingPathComponent(file), encoding: .utf8)
                #expect(!source.contains("UIScreen.main"), "\(file)")
                #expect(!source.contains("?.safeAreaInsets"), "\(file)")
            }
        }
    }

    // MARK: - Notifications

    @Test("a deadline's picture is amber, and Albus stepping back stands at night")
    func notificationBackdrops() {
        for kind in NotificationKind.allCases {
            let backdrop = CactusAttachment.Backdrop(kind)
            switch kind.tier {
            case 1, 2: #expect(backdrop == .amber, "\(kind)")
            case 5: #expect(backdrop == .night, "\(kind)")
            default: #expect(backdrop == .violet, "\(kind)")
            }
        }
    }
}
