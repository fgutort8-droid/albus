import SwiftUI
import UIKit

// The clock's colour.
//
// SwiftUI ties it to the app's light or dark appearance, and a page here needs
// white words above a violet window while everything else stays light. A small
// window of our own, empty and untouchable, answers the question instead: iOS
// asks the frontmost full-screen window.

extension View {
    /// White clock and battery while this is on screen, or dark ones. Without
    /// an answer the page behind keeps deciding: a sheet's own top is below
    /// the clock.
    func statusBar(isLight: Bool?, isHidden: Bool = false) -> some View {
        modifier(StatusBarModifier(isLight: isLight, isHidden: isHidden))
    }
}

private struct StatusBarModifier: ViewModifier {
    let isLight: Bool?
    let isHidden: Bool
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear {
                if let isLight { StatusBar.shared.ask(id, isLight: isLight, isHidden: isHidden) }
            }
            .onChange(of: isLight) { _, now in
                if let now { StatusBar.shared.update(id, isLight: now, isHidden: isHidden) }
            }
            .onDisappear { StatusBar.shared.release(id) }
    }
}

/// Whoever appeared last decides. A page under a sheet stays in the list, so
/// closing the sheet gives it the clock back.
@MainActor
final class StatusBar {
    static let shared = StatusBar()

    private struct Wish {
        let id: UUID
        var isLight: Bool
        var isHidden: Bool
    }
    private var wishes: [Wish] = []
    private var window: StatusBarWindow?

    func ask(_ id: UUID, isLight: Bool, isHidden: Bool) {
        wishes.removeAll { $0.id == id }
        wishes.append(Wish(id: id, isLight: isLight, isHidden: isHidden))
        apply()
    }

    func update(_ id: UUID, isLight: Bool, isHidden: Bool) {
        guard let index = wishes.firstIndex(where: { $0.id == id }) else { return }
        wishes[index].isLight = isLight
        wishes[index].isHidden = isHidden
        apply()
    }

    func release(_ id: UUID) {
        wishes.removeAll { $0.id == id }
        apply()
    }

    private func apply() {
        guard let wish = wishes.last else {
            window?.isHidden = true
            window = nil
            return
        }
        if window == nil {
            guard let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene }).first else { return }
            window = StatusBarWindow(windowScene: scene)
        }
        window?.controller.show(isLight: wish.isLight, isHidden: wish.isHidden)
        window?.isHidden = false
    }
}

private final class StatusBarWindow: UIWindow {
    let controller = StatusBarViewController()

    override init(windowScene: UIWindowScene) {
        super.init(windowScene: windowScene)
        windowLevel = .normal + 1
        backgroundColor = .clear
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        rootViewController = controller
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not from a storyboard") }

    override var canBecomeKey: Bool { false }
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }
}

private final class StatusBarViewController: UIViewController {
    private var isLight = false
    private var isHidden = false

    override var preferredStatusBarStyle: UIStatusBarStyle { isLight ? .lightContent : .darkContent }
    override var prefersStatusBarHidden: Bool { isHidden }
    override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .fade }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
    }

    func show(isLight: Bool, isHidden: Bool) {
        self.isLight = isLight
        self.isHidden = isHidden
        UIView.animate(withDuration: 0.2) { self.setNeedsStatusBarAppearanceUpdate() }
    }
}

/// Keeps the swipe from the left edge working on pages that draw their own
/// back arrow: iOS switches it off together with its own bar.
struct SwipeBack: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController { Controller() }
    func updateUIViewController(_ controller: UIViewController, context: Context) {}

    private final class Controller: UIViewController {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard let gesture = navigationController?.interactivePopGestureRecognizer else { return }
            gesture.isEnabled = true
            gesture.delegate = SwipeBackDelegate.shared
        }
    }
}

@MainActor
private final class SwipeBackDelegate: NSObject, UIGestureRecognizerDelegate {
    static let shared = SwipeBackDelegate()

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        // At the first page there is nothing to go back to, and starting the
        // gesture there leaves the stack stuck.
        guard let stack = gesture.view?.next as? UINavigationController else { return false }
        return stack.viewControllers.count > 1 && stack.transitionCoordinator == nil
    }
}

/// What the phone itself takes up.
@MainActor
enum Device {
    static func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}
