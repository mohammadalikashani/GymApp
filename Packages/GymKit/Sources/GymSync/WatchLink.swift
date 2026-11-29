#if canImport(WatchConnectivity) && !os(macOS)
import Foundation
import OSLog
import WatchConnectivity

let syncLog = Logger(subsystem: "io.github.mohammadalikashani.gym", category: "sync")

/// Thin wrapper over WCSession.
///
/// Delivery strategy:
/// - Plan bundle → `updateApplicationContext`, zlib-compressed: "latest state wins", delivered when the watch
///   app next runs, and readable again after relaunch via `receivedApplicationContext`.
/// - Thumbnails → `transferFile` (queued, background).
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
    private let lock = NSLock()
    private var pending: [(SyncEnvelope, (@Sendable () -> Void)?)] = []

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
        let compressed = try (envelope.encoded() as NSData).compressed(using: .zlib) as Data
        try session.updateApplicationContext(["bundleZ": compressed, "sentAt": Date().timeIntervalSince1970])
    }

    /// The last bundle received (survives relaunch). Call after activation on the watch.
    public func deliverStoredContext() {
        guard let context = session?.receivedApplicationContext, !context.isEmpty else { return }
        deliverContext(context)
    }

    private func deliverContext(_ context: [String: Any]) {
        guard let z = context["bundleZ"] as? Data,
              let data = try? (z as NSData).decompressed(using: .zlib) as Data else { return }
        deliver(data)
    }

    public func sendThumbnail(at url: URL, name: String) {
        guard let session, session.activationState == .activated else { return }
        session.transferFile(url, metadata: ["kind": "thumbnail", "name": name])
    }

    /// Sends an envelope. Queues until the session is activated (activation is asynchronous after launch).
    /// Always enqueues a `transferUserInfo` (delivered eventually), and when the counterpart is reachable also
    /// sends a live message; `onAck` runs only when the other side confirms it processed that message.
    public func send(_ envelope: SyncEnvelope, onAck: (@Sendable () -> Void)? = nil) {
        guard let session else { return }
        guard session.activationState == .activated else {
            lock.lock(); pending.append((envelope, onAck)); lock.unlock()
            return
        }
        guard let data = try? envelope.encoded() else { return }
        session.transferUserInfo(["envelope": data])
        if session.isReachable {
            session.sendMessageData(data, replyHandler: { _ in onAck?() }, errorHandler: { error in
                syncLog.error("live send failed: \(String(describing: error), privacy: .public)")
            })
        }
    }

    // MARK: Receiving

    private func deliver(_ data: Data) {
        let envelope: SyncEnvelope
        do { envelope = try SyncEnvelope.decode(data) } catch {
            syncLog.error("decode failed (\(data.count) bytes): \(String(describing: error), privacy: .public)")
            return
        }
        syncLog.info("received envelope v\(envelope.version), \(data.count) bytes")
        guard envelope.version <= SyncEnvelope.currentVersion else { return }
        Task { @MainActor in self.onEnvelope?(envelope) }
    }

    public func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        #if os(watchOS)
        if activationState == .activated { deliverStoredContext() }
        #endif
        if activationState == .activated {
            lock.lock(); let queued = pending; pending.removeAll(); lock.unlock()
            for (envelope, ack) in queued { send(envelope, onAck: ack) }
        }
        Task { @MainActor in self.onStateChange?() }
    }

    public func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in self.onStateChange?() }
    }

    public func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        deliverContext(applicationContext)
    }

    public func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        if let data = userInfo["envelope"] as? Data { deliver(data) }
    }

    public func session(_ session: WCSession, didReceiveMessageData messageData: Data) {
        deliver(messageData)
    }

    public func session(_ session: WCSession, didReceiveMessageData messageData: Data, replyHandler: @escaping (Data) -> Void) {
        deliver(messageData)
        replyHandler(Data("ok".utf8))
    }

    public func session(_ session: WCSession, didReceive file: WCSessionFile) {
        let kind = file.metadata?["kind"] as? String
        if kind == "thumbnail", let name = file.metadata?["name"] as? String {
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
