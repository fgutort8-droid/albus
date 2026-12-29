import SwiftUI
import UserNotifications
import AlbusCore

/// Puts Albus on the lock screen, bristling in proportion to the real week.
///
/// This is the distinctive part of the whole feature and it costs almost
/// nothing: `AlbusCactus` is already a view whose spike geometry is a function
/// of mood, so a handful of renders cover every state the app can be in. No
/// entitlement, no Team ID, no network.
///
/// **`UNNotificationAttachment` moves the file it is given into its own store**,
/// deleting the original — so the cached master can never be handed over
/// directly. Each attachment gets a fresh copy, which is a few kilobytes and the
/// only correct way to reuse one image across many notifications.
@MainActor
final class CactusAttachment {

    static let shared = CactusAttachment()

    /// Roughly 3x the thumbnail iOS shows beside a notification.
    private static let pixelSize: CGFloat = 192

    /// What Albus stands in front of: his own violet, amber when a deadline is
    /// involved, and night when he is stepping back.
    enum Backdrop: String {
        case violet, amber, night

        init(_ kind: NotificationKind) {
            switch kind {
            case .morningBrief, .windowNudge, .momentum:
                self = .violet
            case .deadline72, .deadline24, .deadline03, .handInToday, .planStoppedFitting, .overdue:
                self = .amber
            case .dormantSoft, .dormantFinal, .backOff:
                self = .night
            }
        }

        fileprivate var fill: Color {
            switch self {
            case .violet: Tokens.Palette.picture
            case .amber: Tokens.Palette.amber
            case .night: Tokens.Palette.night
            }
        }
    }

    private struct Picture: Hashable {
        let mood: WorkloadState
        let backdrop: Backdrop
        var name: String { "\(mood.rawValue)-\(backdrop.rawValue)" }
    }

    private var masters: [Picture: URL] = [:]

    private init() {}

    /// The rendered PNG for this notification, or nil.
    ///
    /// **Split from building the attachment on purpose.** Rendering is the only
    /// part of this that needs the main actor — `ImageRenderer` is SwiftUI —
    /// and a `URL` is `Sendable` where a `UNNotificationAttachment` is not. A
    /// caller assembling a notification request outside any isolation domain
    /// resolves the file here, then calls `attachment(copyingMaster:mood:)`,
    /// and nothing actor-isolated ever enters the request it is building.
    ///
    /// Nil is a perfectly good outcome — the notification is still delivered,
    /// just without artwork. Nothing about rendering an image is worth losing a
    /// deadline warning over.
    func masterURL(for notification: PlannedNotification) -> URL? {
        master(for: Picture(mood: notification.mood, backdrop: Backdrop(notification.kind)))
    }

    /// Wraps a rendered master, in no isolation domain at all.
    ///
    /// Every attachment gets its own copy because `UNNotificationAttachment`
    /// moves the file it is handed — see the type comment. Nothing here touches
    /// SwiftUI or the cache, which is what lets it be `nonisolated`.
    nonisolated static func attachment(copyingMaster master: URL?,
                                       mood: WorkloadState) -> UNNotificationAttachment? {
        guard let master else { return nil }

        let copy = FileManager.default.temporaryDirectory
            .appendingPathComponent("albus-cactus-\(mood.rawValue)-\(UUID().uuidString).png")
        do {
            try FileManager.default.copyItem(at: master, to: copy)
            return try UNNotificationAttachment(identifier: "", url: copy, options: nil)
        } catch {
            try? FileManager.default.removeItem(at: copy)
            return nil
        }
    }

    /// Renders each picture once per launch and keeps the file.
    private func master(for picture: Picture) -> URL? {
        if let cached = masters[picture], FileManager.default.fileExists(atPath: cached.path) {
            return cached
        }

        let renderer = ImageRenderer(content: cactus(in: picture))
        renderer.scale = 1
        guard let image = renderer.uiImage, let data = image.pngData() else { return nil }

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("albus-cactus-master-\(picture.name).png")
        do {
            try data.write(to: url, options: .atomic)
            masters[picture] = url
            return url
        } catch {
            return nil
        }
    }

    /// Opaque rather than transparent: a notification thumbnail is composited
    /// on whatever the lock screen wallpaper happens to be, and a cactus drawn
    /// straight onto a photograph is unreadable. As large as the tile allows:
    /// it is shown the size of a fingertip.
    private func cactus(in picture: Picture) -> some View {
        AlbusCactus(size: Self.pixelSize * 0.9, mood: .init(picture.mood))
            .padding(.top, Self.pixelSize * 0.025)
            .frame(width: Self.pixelSize, height: Self.pixelSize, alignment: .top)
            .background(picture.backdrop.fill)
            .clipped()
    }
}
