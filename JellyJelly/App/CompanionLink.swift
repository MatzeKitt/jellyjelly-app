#if os(iOS) || os(watchOS)
import Foundation
import Observation
import WatchConnectivity

/// Connects the iPhone app with the Apple Watch app, so the watch signs in without typing: the iPhone tells the
/// watch which server it uses, and approves the Quick Connect code the watch shows with the iPhone's session.
/// The watch gets a session of its own that way, and works without the iPhone afterwards.
@MainActor
@Observable
final class CompanionLink: NSObject {
    static let shared = CompanionLink()

    private enum Key {
        static let serverURL = "serverURL"
        static let quickConnectCode = "quickConnectCode"
        static let error = "error"
    }

    /// The server the iPhone app is signed in to, as the iPhone last told the watch.
    private(set) var phoneServerURL: URL?

    @ObservationIgnored private var session: WCSession?

    func start() {
        guard WCSession.isSupported(), session == nil else {
            return
        }
        let session = WCSession.default
        session.delegate = self
        session.activate()
        self.session = session
    }

    #if os(iOS)
    // MARK: - iPhone

    /// Tells the watch which server to sign in to, or that the iPhone isn't signed in.
    func shareServer() {
        guard let session, session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else {
            return
        }
        var context: [String: Any] = [:]
        if let server = Self.phoneSession()?.serverURL {
            context[Key.serverURL] = server.absoluteString
        }
        try? session.updateApplicationContext(context)
    }

    /// The iPhone's own session, read from where `AppModel` keeps it, so it's there even when the watch wakes
    /// the iPhone app in the background.
    private static func phoneSession() -> (serverURL: URL, userId: String, token: String?)? {
        let defaults = UserDefaults.standard
        guard let server = defaults.string(forKey: "serverURL"), let url = URL(string: server),
              let userId = defaults.string(forKey: "userId")
        else {
            return nil
        }
        return (url, userId, Keychain.get("token:\(userId)"))
    }

    /// Approves the Quick Connect code of the watch, if it signs in to the iPhone's server.
    private func approve(code: String, serverURL: String) async -> [String: Any] {
        guard let phone = Self.phoneSession(), phone.serverURL.absoluteString == serverURL else {
            return [Key.error: String(localized: "JellyJelly on your iPhone isn't signed in to this server.")]
        }
        guard let token = phone.token else {
            // The keychain stays closed while the iPhone is locked.
            return [Key.error: String(localized: "Unlock your iPhone to sign in with it.")]
        }
        do {
            let client = JellyfinClient(serverURL: phone.serverURL, token: token, userId: phone.userId)
            try await client.authorizeQuickConnect(code: code)
            return [:]
        } catch {
            return [Key.error: error.localizedDescription]
        }
    }
    #endif

    #if os(watchOS)
    // MARK: - Watch

    private func applyContext(_ context: [String: Any]) {
        phoneServerURL = (context[Key.serverURL] as? String).flatMap(URL.init(string:))
    }

    /// Asks the iPhone to approve a Quick Connect code with its session.
    ///
    /// - Returns: Why the iPhone couldn't approve it, or `nil` once it did.
    func approveOnPhone(code: String, serverURL: URL) async -> String? {
        guard let session, session.activationState == .activated, session.isReachable else {
            return String(localized: "Your iPhone can't be reached.")
        }
        let message: [String: Any] = [Key.quickConnectCode: code, Key.serverURL: serverURL.absoluteString]
        return await withCheckedContinuation { continuation in
            session.sendMessage(message) { reply in
                continuation.resume(returning: reply[Key.error] as? String)
            } errorHandler: { error in
                continuation.resume(returning: error.localizedDescription)
            }
        }
    }
    #endif
}

extension CompanionLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        #if os(iOS)
        Task { @MainActor in
            shareServer()
        }
        #else
        nonisolated(unsafe) let context = session.receivedApplicationContext
        Task { @MainActor in
            applyContext(context)
        }
        #endif
    }

    #if os(iOS)
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    /// The user switched to another Apple Watch, which the session connects to once it's activated again.
    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in
            shareServer()
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        guard let code = message[Key.quickConnectCode] as? String, let server = message[Key.serverURL] as? String else {
            replyHandler([:])
            return
        }
        nonisolated(unsafe) let reply = replyHandler
        Task { @MainActor in
            reply(await approve(code: code, serverURL: server))
        }
    }
    #endif

    #if os(watchOS)
    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        nonisolated(unsafe) let context = applicationContext
        Task { @MainActor in
            applyContext(context)
        }
    }
    #endif
}
#endif
