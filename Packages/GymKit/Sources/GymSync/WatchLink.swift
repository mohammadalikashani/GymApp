#if canImport(WatchConnectivity) && !os(macOS)
import Foundation
import WatchConnectivity

/// Thin wrapper over WCSession.
///
/// Delivery strategy:
/// - Plan bundle → `transferFile` (queued, background, no size limit). Thumbnails → `transferFile` too.
/// - Session events → `transferUserInfo` (queued by the system, survives app relaunch, delivered in order)
///   and, when the other side is reachable, also `sendMessageData` for instant updates.
///   Duplicates are harmless: everything is keyed by event id.
public final class WatchLink: NSObject, WCSessionDelegate, @unchecked Sendable {
    public static let shared = WatchLink()

    /// Called on the main actor for every decoded envelope.
    @MainActor public var onEnvelope: ((SyncEnvelope) -> Void)?
    /// Called on the main actor when a thumbnail file arrives (file name, temporary URL — move it before returning).
    @MainActor public var onThumbnail: ((String, URL) -> Void)?
    /// Called on the main actor when pairing/reachability changes.
    @MainActor public var onStateChange: (() -> Void)?

    private let session: WCSession? = WCSession.isSupported() ? WCSession.default : nil

    public func activate() {
        session?.delegate = self
        session?.activate()
    }

    public var isActivated: Bool { session?.activationState == .activated }
    public var isReachable: Bool { session?.isReachable ?? false }

    #if os(iOS)
    public var isWatchAppInstalled: Bool { session?.isPaired == true && session?.isWatchAppInstalled == true }
    #endif

    // MARK: Sending

    public func sendBundle(_ envelope: SyncEnvelope) throws {
        guard let session, session.activationState == .activated else { return }
        // Cancel older, still-queued bundles: only the newest matters.
        for transfer in session.outstandingFileTransfers where transfer.file.metadata?["kind"] as? String == "bundle" {
            transfer.cancel()
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bundle-\(UUID().uuidString).json")
        try envelope.encoded().write(to: url)
        session.transferFile(url, metadata: ["kind": "bundle"])
    }

    public func sendThumbnail(at url: URL, name: String) {
        guard let session, session.activationState == .activated else { return }
        session.transferFile(url, metadata: ["kind": "thumbnail", "name": name])
    }

    public func send(_ envelope: SyncEnvelope) {
        guard let session, session.activationState == .activated, let data = try? envelope.encoded() else { return }
        session.transferUserInfo(["envelope": data])
        if session.isReachable {
            session.sendMessageData(data, replyHandler: nil, errorHandler: nil)
        }
    }

    // MARK: Receiving

    private func deliver(_ data: Data) {
        guard let envelope = try? SyncEnvelope.decode(data), envelope.version <= SyncEnvelope.currentVersion else { return }
        Task { @MainActor in self.onEnvelope?(envelope) }
    }

    public func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in self.onStateChange?() }
    }

    public func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in self.onStateChange?() }
    }

    public func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        if let data = userInfo["envelope"] as? Data { deliver(data) }
    }

    public func session(_ session: WCSession, didReceiveMessageData messageData: Data) {
        deliver(messageData)
    }

    public func session(_ session: WCSession, didReceive file: WCSessionFile) {
        let kind = file.metadata?["kind"] as? String
        if kind == "bundle", let data = try? Data(contentsOf: file.fileURL) {
            deliver(data)
        } else if kind == "thumbnail", let name = file.metadata?["name"] as? String {
            // The system deletes the file when this method returns, so copy it synchronously first.
            let keep = FileManager.default.temporaryDirectory.appendingPathComponent("rx-\(name)")
            try? FileManager.default.removeItem(at: keep)
            guard (try? FileManager.default.copyItem(at: file.fileURL, to: keep)) != nil else { return }
            Task { @MainActor in self.onThumbnail?(name, keep) }
        }
    }

    #if os(iOS)
    public func sessionDidBecomeInactive(_ session: WCSession) {}
    public func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    public func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.onStateChange?() }
    }
    #endif
}
#endif
