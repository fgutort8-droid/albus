import Foundation
import SwiftData

@Observable
@MainActor
final class AccountDeletion {
    /// The server confirmed the deletion; this phone has not finished clearing.
    private static let receiptKey = "albus.accountDeletion.pendingCleanup"
    /// The student asked, and the server's answer may never have arrived.
    ///
    /// Written *before* the request, because the failure this guards against
    /// is a request that succeeds and whose answer is lost; but only after the
    /// server has answered `reachServer`, so an attempt that never left the
    /// phone leaves no mark. Nothing is erased on the strength of this mark
    /// alone: it only says an unanswered question is outstanding, and
    /// `adoptLostDeletion` and `accountOutlivedRequest` are where it is answered.
    private static let requestKey = "albus.accountDeletion.requested"
    /// When the request was made, for `accountOutlivedRequest`.
    private static let requestedAtKey = "albus.accountDeletion.requestedAt"
    /// How long after a request a renewal of the account's pass proves the
    /// request deleted nothing. A server still carrying out the deletion
    /// could renew the pass moments before the account goes; the server gives
    /// up on a request within seconds, so ten minutes leaves no doubt.
    static let settleAfter: TimeInterval = 10 * 60
    private let defaults: UserDefaults
    private(set) var requiresCleanup: Bool
    private(set) var isBusy = false
    private(set) var generation = 0
    var errorMessage: String?
    /// The card's title for `errorMessage`: what did, or might not, have
    /// happened. Separate because the three ways a deletion can fail need
    /// three different headlines, and one of them is "it may have worked".
    private(set) var errorTitle: String?

    static let notDeleted = "Your account wasn't deleted"
    /// Why the server last refused, when it did. The screen asks Apple to
    /// confirm and tries again after `needsApple`.
    private(set) var refused: DeletionRefusal?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        requiresCleanup = defaults.bool(forKey: Self.receiptKey)
    }

    /// The student asked for a deletion whose answer never arrived. Until the
    /// server settles it, the app must not open onto the account as if nothing
    /// had happened: see `SessionService.start(opensEarly:)`.
    var hasUnansweredRequest: Bool {
        !requiresCleanup && defaults.bool(forKey: Self.requestKey)
    }

    /// Deletes without Apple's sheet first, and asks Apple only if the server
    /// needs it.
    ///
    /// The server revokes Sign in with Apple with the token kept at sign-in
    /// (`apple-token`), so most deletions never show the sheet. An account
    /// with no token kept, one that signed in before tokens were kept, is
    /// answered with `needsApple`; only then does Apple confirm, once, and the
    /// deletion is tried again with its code.
    ///
    /// - Parameters:
    ///   - attempt: one `perform`, with Apple's code or without.
    ///   - appleCode: shows Apple's sheet and returns its code.
    func deleteAskingAppleOnlyIfNeeded(attempt: @MainActor (String?) async -> Bool,
                                       appleCode: @MainActor () async throws -> String) async -> Bool {
        if await attempt(nil) { return true }
        guard refused == .needsApple else { return false }
        errorMessage = nil
        errorTitle = nil
        let code: String
        do {
            code = try await appleCode()
        } catch {
            errorTitle = Self.notDeleted
            errorMessage = SignInError.from(error) == .cancelled
                ? DeletionRefusal.needsApple.message
                : DeletionRefusal.appleCodeInvalid.message
            return false
        }
        return await attempt(code)
    }

    /// - Parameters:
    ///   - reachServer: asks the server something that changes nothing, with
    ///     the account's own credentials. Must not renew a pass still in date,
    ///     which the deletion needs. Throws `AccountUnreachable` if the
    ///     account can no longer be reached from this phone.
    ///   - deleteRemote: the request that deletes it.
    func perform(reachServer: @MainActor () async throws -> Void,
                 deleteRemote: @MainActor () async throws -> Void,
                 clearLocal: @MainActor () async throws -> Void,
                 signOut: @MainActor () async throws -> Void) async -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        errorMessage = nil
        errorTitle = nil
        refused = nil
        defer { isBusy = false }

        // Whether this attempt saw the server confirm the deletion. False for
        // an account this phone can no longer reach, and for a cleanup left
        // over from an earlier attempt, so the cleanup message cannot claim
        // a deletion nobody here confirmed.
        var deletedRemotely = false
        if !requiresCleanup {
            var asked = false
            var unreachable = false
            do {
                // A question first, which deletes nothing. A phone with no
                // signal stops here, before any request that could delete the
                // account has left it: nothing is outstanding, so launch keeps
                // opening straight onto the plans.
                try await reachServer()
                // Before the request, not after: a lost answer must still leave
                // this phone knowing a deletion is outstanding.
                defaults.set(true, forKey: Self.requestKey)
                defaults.set(Date.now, forKey: Self.requestedAtKey)
                asked = true
                try await deleteRemote()
            } catch is AccountUnreachable {
                unreachable = true
                // The account cannot be reached from this device any more.
                // Carrying on is the only outcome that keeps the promise this
                // screen made; refusing would leave the work here for good. An
                // account that can still sign in elsewhere can be deleted from
                // there too.
            } catch let refusal as DeletionRefusal {
                // The server answered that it deleted nothing, so no question
                // is outstanding and the phone keeps everything.
                defaults.removeObject(forKey: Self.requestKey)
                defaults.removeObject(forKey: Self.requestedAtKey)
                refused = refusal
                errorTitle = Self.notDeleted
                errorMessage = refusal.message
                return false
            } catch {
                // A dropped response cannot establish whether the server committed.
                // Keep local work and credentials so the same idempotent RPC can retry.
                // Whether the request left decides what can be promised. Once
                // it has, the server may have deleted the account even though
                // no answer came back — offline or not — so "nothing was
                // deleted" would be a guess.
                // Asked now, or by an earlier attempt whose answer was lost:
                // either way the account may be gone, and failing again
                // before asking does not change that.
                if asked || defaults.bool(forKey: Self.requestKey) {
                    errorTitle = "Albus didn't hear back"
                    errorMessage = "Your account may already be deleted. This phone still has everything. Hold the button again to finish."
                } else if (error as? URLError)?.code == .notConnectedToInternet {
                    errorTitle = Self.notDeleted
                    errorMessage = "You're offline, so the request never left this phone. Connect, then hold the button again."
                } else {
                    errorTitle = Self.notDeleted
                    errorMessage = "Albus couldn't be reached, so the request never left this phone. Hold the button again."
                }
                return false
            }
            deletedRemotely = !unreachable
            defaults.set(true, forKey: Self.receiptKey)
            requiresCleanup = true
            generation += 1
        }

        do {
            try await clearLocal()
            try await signOut()
            defaults.removeObject(forKey: Self.receiptKey)
            defaults.removeObject(forKey: Self.requestKey)
            defaults.removeObject(forKey: Self.requestedAtKey)
            requiresCleanup = false
            return true
        } catch {
            // The account is already gone. A durable receipt prevents a restart
            // exposing its old cache or asking the student to delete it again.
            errorTitle = "This phone isn't cleared yet"
            errorMessage = deletedRemotely
                ? "Your account is deleted, but this phone still holds some of it."
                : "This phone still holds some of your account."
            return false
        }
    }

    /// Settles a deletion whose answer never arrived, at launch.
    ///
    /// Two facts together are conclusive, and neither is on its own: the
    /// student asked for deletion, and the stored credential has since been
    /// refused. For an account that was asked to be deleted, a refused
    /// credential is because it is gone. Even if it were refused for another
    /// reason, the student asked for this phone to be cleared, and an account
    /// that still exists can be signed into and deleted again.
    ///
    /// Without this, that student's next launch shows onboarding, because the
    /// session cannot be restored, while every assignment, rubric and mark
    /// they asked Albus to delete is still in the store — and the new account
    /// they make adopts the lot.
    ///
    /// `credentialRejected` is false when the phone merely had no signal, so
    /// nothing is erased on the evidence of a tunnel.
    func adoptLostDeletion(credentialRejected: Bool) {
        guard !requiresCleanup,
              credentialRejected,
              defaults.bool(forKey: Self.requestKey)
        else { return }
        defaults.set(true, forKey: Self.receiptKey)
        requiresCleanup = true
        generation += 1
    }

    /// Settles a deletion whose answer never arrived, the other way: the server
    /// renewed this account's pass long enough after the request that the
    /// request cannot still have been under way, so it deleted nothing. Launch
    /// stops waiting on a question that has been answered.
    ///
    /// A renewal sooner than `settleAfter` proves nothing and leaves the mark:
    /// if the deletion is carried out after all, the pass is refused next time
    /// and `adoptLostDeletion` still needs the mark to clean up.
    ///
    /// Never with a request in flight. `SessionService.start(settling:)` calls
    /// this only for a mark set before its restore began, and with the mark set
    /// the app does not open, so no new request can begin, until it returns.
    func accountOutlivedRequest(renewalBegan: Date) {
        guard !isBusy, !requiresCleanup, defaults.bool(forKey: Self.requestKey) else { return }
        guard let requestedAt = defaults.object(forKey: Self.requestedAtKey) as? Date else {
            // A mark from before requests carried their time: its clock starts now.
            defaults.set(renewalBegan, forKey: Self.requestedAtKey)
            return
        }
        guard renewalBegan.timeIntervalSince(requestedAt) >= Self.settleAfter else { return }
        defaults.removeObject(forKey: Self.requestKey)
        defaults.removeObject(forKey: Self.requestedAtKey)
    }
}

extension SessionService {
    /// Launch's restore, with any deletion this phone never heard back about
    /// settled by what the server says.
    ///
    /// The app opens onto the stored account at once, unless such a deletion
    /// is outstanding: its account may be gone, so launch asks the server and
    /// waits for the answer. A refused pass means the deletion happened, and
    /// cleanup starts; a pass renewed well after the request means the
    /// account exists and the request deleted nothing, so later launches open
    /// at once again. No signal settles nothing.
    func start(settling deletion: AccountDeletion) async {
        let unanswered = deletion.hasUnansweredRequest
        await start(opensEarly: !unanswered)
        deletion.adoptLostDeletion(credentialRejected: credentialRejected)
        if unanswered, renewedByServer, let began = renewalBegan {
            deletion.accountOutlivedRequest(renewalBegan: began)
        }
    }

    /// A return to the app's renewal, settling a deletion as launch does: a
    /// pass the server renews well after the request proves it deleted
    /// nothing. Without this, a launch that could not reach the server leaves
    /// the next cold launch waiting on a question already answered. A refused
    /// pass reaches `adoptLostDeletion` through `credentialRejected`.
    func revalidate(settling deletion: AccountDeletion) async {
        guard let began = await revalidate(), deletion.hasUnansweredRequest else { return }
        deletion.accountOutlivedRequest(renewalBegan: began)
    }
}

@MainActor
enum AccountLocalData {
    /// Set only when the app falls back from its own disk store to memory.
    static var recoveryStoreURL: URL?

    /// Removes all of the work in one save, so a failure removes none of it and
    /// trying again starts from the same place.
    static func erase(context: ModelContext, preferences: Preferences, defaults: UserDefaults = .standard) async throws {
        context.rollback()
        try await removeWork(from: context.container)
        // Nothing the screens' own context still holds may be stored later.
        context.rollback()
        let diskStores = context.container.configurations.filter { !$0.isStoredInMemoryOnly }.map(\.url)
        for url in diskStores { try removeQuarantinedStores(at: url) }
        if diskStores.isEmpty, let url = recoveryStoreURL {
            try removeQuarantinedStores(at: url, includingOriginal: true)
        }
        preferences.resetAfterAccountDeletion()
        PendingDeletions.clear(defaults: defaults)
        PendingRubricDeletions.clear(defaults: defaults)
        RefusedAssignments.clear(defaults: defaults)
        // The system's cache file, where PostHog's library leaves what it sends.
        // Albus's own requests stay out of it (`Backend.patientSession`).
        URLCache.shared.removeAllCachedResponses()
    }

    /// Away from the main thread, in a context of its own: years of work take
    /// seconds, and the screen has to go on showing that something is happening.
    ///
    /// One object at a time. Clearing a whole kind in bulk is quicker, but the
    /// system refuses it for tasks while one has a rubric, however often it is
    /// asked. Backwards, because the list starts with what owns the rest, and
    /// removing an owner takes its own along, slowly.
    nonisolated private static func removeWork(from container: ModelContainer) async throws {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        func removeAll<Model: PersistentModel>(_ model: Model.Type) throws {
            for object in try context.fetch(FetchDescriptor<Model>()) { context.delete(object) }
        }
        for model in AlbusSchema.models.reversed() { try removeAll(model) }
        try context.save()
    }

    static func removeQuarantinedStores(at store: URL, includingOriginal: Bool = false) throws {
        let fm = FileManager.default
        let directory = store.deletingLastPathComponent()
        guard fm.fileExists(atPath: directory.path) else { return }
        let prefix = NSRegularExpression.escapedPattern(for: store.lastPathComponent)
        let pattern = "^" + prefix + #"\.corrupt-\d{4}-\d{2}-\d{2}T\d{2}-\d{2}-\d{2}Z(?:-wal|-shm)?$"#
        for file in try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]) {
            let original = ["", "-wal", "-shm"].contains { file.lastPathComponent == store.lastPathComponent + $0 }
            guard (includingOriginal && original)
                || file.lastPathComponent.range(of: pattern, options: .regularExpression) != nil else { continue }
            let values = try file.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            // Never recursively remove a directory or follow a symlink.
            guard values.isDirectory != true || values.isSymbolicLink == true else {
                throw CocoaError(.fileWriteNoPermission)
            }
            try fm.removeItem(at: file)
        }
    }

}
