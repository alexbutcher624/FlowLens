import Foundation
import AVFoundation
import UIKit

/// Keeps FlowLens alive while the user is in Safari / Settings installing the
/// certificate, or in another app generating traffic through the proxy.
///
/// iOS suspends normal apps a few seconds after they leave the foreground, which
/// would kill both the helper server (so the profile download never answers) and
/// the capture proxy (so other apps' requests fail). Holding a silent audio
/// session in the background is the standard trick sideloaded developer tools
/// use to keep their local listeners running; we also take a
/// `beginBackgroundTask` assertion for the first ~25 seconds.
final class BackgroundKeeper {
    static let shared = BackgroundKeeper()

    enum Reason: Hashable {
        case proxy      // capture proxy is running — stay alive for other apps
        case setup      // certificate / profile installation in progress (auto-expires)
        case wifi       // Wi-Fi proxy profile installation in progress (auto-expires)
    }

    private let lock = NSLock()
    private var reasons = Set<Reason>()
    private var expires: [Reason: Date] = [:]
    private var player: AVAudioPlayer?
    private var bgTask: UIBackgroundTaskIdentifier = .invalid
    private var expiryTimer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "com.flowlens.backgroundkeeper")

    private init() {}

    /// How long setup reasons stay alive without being renewed.
    private let setupTTL: TimeInterval = 15 * 60

    var isActive: Bool {
        lock.lock(); defer { lock.unlock() }
        return !reasons.isEmpty
    }

    // MARK: - Public

    func acquire(_ reason: Reason, ttl: TimeInterval? = nil) {
        lock.lock()
        reasons.insert(reason)
        if let ttl {
            expires[reason] = Date().addingTimeInterval(ttl)
        } else if reason != .proxy {
            expires[reason] = Date().addingTimeInterval(setupTTL)
        }
        lock.unlock()
        dispatchOnMain { [weak self] in self?.startAudioIfNeeded() }
        queue.async { [weak self] in self?.startExpiryTimer() }
    }

    func release(_ reason: Reason) {
        lock.lock()
        reasons.remove(reason)
        expires.removeValue(forKey: reason)
        let empty = reasons.isEmpty
        lock.unlock()
        if empty {
            queue.async { [weak self] in self?.stopExpiryTimer() }
            dispatchOnMain { [weak self] in self?.teardown() }
        }
    }

    func releaseAll() {
        lock.lock()
        reasons.removeAll()
        expires.removeAll()
        lock.unlock()
        queue.async { [weak self] in self?.stopExpiryTimer() }
        dispatchOnMain { [weak self] in self?.teardown() }
    }

    // MARK: - Expiry sweep

    private func startExpiryTimer() {
        if expiryTimer != nil { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 5, repeating: 5)
        timer.setEventHandler { [weak self] in self?.sweep() }
        expiryTimer = timer
        timer.resume()
    }

    private func stopExpiryTimer() {
        expiryTimer?.cancel()
        expiryTimer = nil
    }

    private func sweep() {
        let now = Date()
        var expired = false
        lock.lock()
        for (reason, date) in expires where date <= now {
            reasons.remove(reason)
            expires.removeValue(forKey: reason)
            expired = true
        }
        let empty = reasons.isEmpty
        lock.unlock()
        if expired && empty {
            stopExpiryTimer()
            dispatchOnMain { [weak self] in self?.teardown() }
        }
    }

    // MARK: - Audio + background task (main thread only)

    private func startAudioIfNeeded() {
        guard isActive else { return }
        // Background task assertion — buys time even if audio is interrupted.
        if bgTask == .invalid {
            bgTask = UIApplication.shared.beginBackgroundTask(withName: "FlowLens keepalive") { [weak self] in
                self?.endBackgroundTask()
            }
        }
        guard player == nil else { return }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
        } catch {
            // Audio unavailable — the background task assertion still gives us a window.
        }
        if let data = Self.silentWAV(duration: 0.5) {
            let p = try? AVAudioPlayer(data: data)
            p?.numberOfLoops = -1
            // Not exactly zero: some iOS versions treat a fully silent player as
            // idle and stop it; 0.01 is still inaudible.
            p?.volume = 0.01
            p?.prepareToPlay()
            p?.play()
            player = p
        }
    }

    private func teardown() {
        player?.stop()
        player = nil
        if bgTask != .invalid { endBackgroundTask() }
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    private func endBackgroundTask() {
        if bgTask != .invalid {
            UIApplication.shared.endBackgroundTask(bgTask)
            bgTask = .invalid
        }
    }

    private func dispatchOnMain(_ block: @escaping () -> Void) {
        if Thread.isMainThread { block() } else { DispatchQueue.main.async(execute: block) }
    }

    // MARK: - Silent WAV

    private static func silentWAV(duration: Double, sampleRate: Int = 8000) -> Data? {
        let frames = max(1, Int(Double(sampleRate) * duration))
        let dataSize = frames * 2
        var d = Data(capacity: 44 + dataSize)
        func le32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        func le16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); le32(UInt32(36 + dataSize)); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); le32(16); le16(1); le16(1)
        le32(UInt32(sampleRate)); le32(UInt32(sampleRate * 2)); le16(2); le16(16)
        d.append(contentsOf: Array("data".utf8)); le32(UInt32(dataSize))
        d.append(Data(count: dataSize))
        return d
    }
}
