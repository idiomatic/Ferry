import AVFoundation
import Foundation

/// What's wrong with the copy an item plays from, as `CopyWatch` sees it.
public enum CopyTrouble: Sendable, Equatable {
    /// Its item failed: the copy's gone.
    case failed
    /// It logged an error (an error log entry, which HTTP streams make
    /// often, not only as they fail) or stopped short of its end: gone,
    /// unless it still answers.
    case erred
    /// It has waited to play through this many checks in a row.
    case stalled(checks: Int)
}

/// Playing an item from one of its copies, for whichever app and player:
/// the copies tried in order (`ordered`, `start`), and mid-play, one that
/// stops serving given way to the first that answers, from where it was
/// (`failOver`), checked every `interval` while none does, but an item not
/// yet begun given up. A copy is tried only where Freight's reach would let
/// it be (`Reach`), as a player connects on its own: the app makes its
/// player's items only of copies `playable` gave, before any's loaded, as a
/// queue player buffers what it's handed at once. The app keeps its player
/// and says how to put a copy in it (`load`); this names no app or content
/// type.
@MainActor
public struct Failover {
    /// Whether a copy answers, as `answers` judges.
    public typealias Probe = @Sendable (URL) async -> Bool
    /// Waits, as `Task.sleep`, returning early once canceled.
    public typealias Sleep = @Sendable (Duration) async -> Void

    /// How it went.
    public enum Outcome: Sendable, Equatable {
        /// The copy at the URL loaded, where the item was.
        case playing(URL)
        /// None answered, and the item hadn't begun: the player leaves.
        case gaveUp
        /// Its task was canceled (the player closed).
        case canceled
    }

    /// What it did on the way, for the app's log and copy racing.
    public enum Note: Sendable, Equatable {
        /// The copy answered but didn't load (`freight_lost` it).
        case lost(URL)
        /// `Reach` refused the copy: another device's source at this
        /// device's own network.
        case refused(URL)
        /// None answered: checking every `interval` from now.
        case waiting
    }

    /// How long a copy has to answer, and between checks while none does.
    public static let interval: Duration = .seconds(5)
    /// How far into an item, in seconds, it has begun.
    public static let begun: Double = 1
    /// Stall checks a copy that still answers is given before it's
    /// reloaded: the first.
    public static let stallGrace = 1

    private let probe: Probe
    private let permits: Probe
    private let sleep: Sleep

    /// Checks copies as `answers` does, where `reach` allows.
    public init(reach: Reach = .shared) {
        permits = { await Self.allowed($0, reach: reach) }
        probe = { await Self.answers($0) }
        sleep = { try? await Task.sleep(for: $0) }
    }

    /// For tests: copies answering and allowed as `probe` and `allowed`
    /// say, waiting by `sleep`.
    init(probe: @escaping Probe, allowed: @escaping Probe = { _ in true }, sleep: @escaping Sleep) {
        self.probe = probe
        permits = allowed
        self.sleep = sleep
    }

    /// An item's copies in the order to try them: the first `racing`
    /// (its chosen kind's, an app's quality or variant) as `race` orders
    /// them (Freight's copy racing), the rest after, as given.
    public static func ordered(_ copies: [URL], racing: Int, race: ([URL]) async -> [URL]) async -> [URL] {
        guard racing > 1 else { return copies }
        let raced = await race(Array(copies.prefix(racing)))
        return raced + copies.dropFirst(racing).filter { !raced.contains($0) }
    }

    /// Those of `copies`, in order, that `Reach` allows (`allowed`), each
    /// refused noted: the only ones an app makes a player item of, before
    /// it's queued, as a queue player loads its first item and buffers the
    /// next at once, unasked.
    public func playable(_ copies: [URL], note: (Note) -> Void = { _ in }) async -> [URL] {
        var out: [URL] = []
        for url in copies {
            if await permits(url) {
                out.append(url)
            } else {
                note(.refused(url))
            }
        }
        return out
    }

    /// Puts the first of `copies`, in order, that `load` loads in the
    /// player, none asked first (a player's own loading tells soon enough);
    /// returns it, or nil if none loads or its task is canceled, a copy
    /// that didn't load as it was canceled noted as nothing.
    public func start(_ copies: [URL], load: (URL) async -> Bool, note: (Note) -> Void = { _ in }) async -> URL? {
        for url in copies {
            guard !Task.isCancelled else { return nil }
            guard await permits(url) else {
                note(.refused(url))
                continue
            }
            if await load(url) { return url }
            guard !Task.isCancelled else { return nil }
            note(.lost(url))
        }
        return nil
    }

    /// Whether the copy at `url`, troubled so, still serves, merely slow:
    /// never once failed; else if it answers, but a stall only through its
    /// grace (`stallGrace`), then reloaded.
    public func stillServes(_ url: URL, _ trouble: CopyTrouble) async -> Bool {
        await serves(url, trouble)
    }

    /// Whether `item`'s copy at `url`, troubled so, still serves, as
    /// `stillServes(_:_:)` judges, and `item` hasn't failed meanwhile: a
    /// failure arriving while it's checked is the item's last word, which
    /// `CopyWatch` says once, so an answer mustn't hide it.
    public func stillServes(_ item: AVPlayerItem, at url: URL, _ trouble: CopyTrouble) async -> Bool {
        guard await serves(url, trouble) else { return false }
        return item.status != .failed
    }

    private func serves(_ url: URL, _ trouble: CopyTrouble) async -> Bool {
        switch trouble {
        case .failed: return false
        case .erred: return await probe(url)
        case .stalled(let checks):
            guard checks <= Self.stallGrace else { return false }
            return await probe(url)
        }
    }

    /// Puts the first of `copies` (the troubled one's first, its others in
    /// order) that `Reach` allows, answers (`answers`), and `load` loads in
    /// the player, `load` putting it where the item was; while none does,
    /// checks every `interval` until one does or its task is canceled; but
    /// gives up at once if the item hadn't `begun`, as nothing of it was
    /// seen.
    public func failOver(_ copies: [URL], begun: Bool, load: (URL) async -> Bool, note: (Note) -> Void = { _ in }) async -> Outcome {
        var waiting = false
        while !Task.isCancelled {
            for url in copies {
                guard !Task.isCancelled else { return .canceled }
                guard await permits(url) else {
                    note(.refused(url))
                    continue
                }
                guard await probe(url), !Task.isCancelled else { continue }
                if await load(url) { return .playing(url) }
                guard !Task.isCancelled else { return .canceled }
                note(.lost(url))
            }
            if !waiting {
                guard begun else { return .gaveUp }
                waiting = true
                note(.waiting)
            }
            await sleep(Self.interval)
        }
        return .canceled
    }

    /// Whether `url` may be played: a file (a download, the app's own),
    /// or where `reach` allows.
    public static func allowed(_ url: URL, reach: Reach) async -> Bool {
        if url.isFileURL { return true }
        return await reach.allows(url)
    }

    /// Whether `url`'s copy is still there: a file, or a server answering
    /// a 1-byte range read within `interval`, as a server without ranges
    /// couldn't play it either, a redirect followed only within its origin
    /// (`Fetching`).
    public static func answers(_ url: URL) async -> Bool {
        if url.isFileURL { return FileManager.default.fileExists(atPath: url.path) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: Double(interval.components.seconds))
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        guard let (bytes, response) = try? await Fetching.session.bytes(for: request) else { return false }
        // Only its headers are wanted.
        bytes.task.cancel()
        return (response as? HTTPURLResponse)?.statusCode == 206
    }
}

/// Watches an AVFoundation player for its copy's trouble, saying which
/// item and what: its item failing, logging an error or stopping short of
/// its end, or stalling, a stall checked every `Failover.interval` while it
/// lasts (counted, its count starting again as it ends). Only its own
/// player's items (queued, or once current), not another player's in the
/// process (a preview's, a survey's), as the notifications are every
/// item's. The app judges (`Failover.stillServes`) and fails over; this
/// only watches.
@MainActor
public final class CopyWatch {
    private let player: AVPlayer
    private let trouble: (AVPlayerItem, CopyTrouble) -> Void
    private let interval: Duration
    private var status: NSKeyValueObservation?
    private var timeControl: NSKeyValueObservation?
    private var current: NSKeyValueObservation?
    /// The items its player has had current, so one it dropped as it
    /// failed is still known as its own.
    private let seen = NSHashTable<AVPlayerItem>.weakObjects()
    private var notes: [NSObjectProtocol] = []
    private var stall: Task<Void, Never>?

    /// Watches `player` until `stop`, calling `trouble` on the main actor.
    public convenience init(_ player: AVPlayer, trouble: @escaping (AVPlayerItem, CopyTrouble) -> Void) {
        self.init(player, interval: Failover.interval, trouble: trouble)
    }

    /// For tests: a stall checked every `interval`.
    init(_ player: AVPlayer, interval: Duration, trouble: @escaping (AVPlayerItem, CopyTrouble) -> Void) {
        self.player = player
        self.trouble = trouble
        self.interval = interval
        if let item = player.currentItem { seen.add(item) }
        current = player.observe(\.currentItem, options: [.new]) { [weak self] player, _ in
            guard let item = player.currentItem else { return }
            Task { @MainActor in self?.seen.add(item) }
        }
        // Each hops to the main actor by a task, in order, rather than
        // assuming it: AVFoundation may call from another thread.
        status = player.observe(\.currentItem?.status, options: [.new]) { [weak self] player, _ in
            // The item itself: the player may drop a failed one before the
            // main actor looks.
            guard let failing = player.currentItem, failing.status == .failed else { return }
            Task { @MainActor in self?.trouble(failing, .failed) }
        }
        timeControl = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            let stalled = player.timeControlStatus == .waitingToPlayAtSpecifiedRate && player.reasonForWaitingToPlay != .noItemToPlay
            Task { @MainActor in self?.watchStall(stalled) }
        }
        let center = NotificationCenter.default
        notes = [AVPlayerItem.failedToPlayToEndTimeNotification, AVPlayerItem.newErrorLogEntryNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let item = note.object as? AVPlayerItem else { return }
                MainActor.assumeIsolated {
                    guard let self, self.owns(item) else { return }
                    self.trouble(item, .erred)
                }
            }
        }
    }

    /// Whether `item` is its player's: queued, current, or once current.
    func owns(_ item: AVPlayerItem) -> Bool {
        if player.currentItem === item || seen.contains(item) { return true }
        return (player as? AVQueuePlayer)?.items().contains(item) ?? false
    }

    func watchStall(_ stalled: Bool) {
        guard stalled else {
            stall?.cancel()
            stall = nil
            return
        }
        guard stall == nil else { return }
        stall = Task { [weak self] in
            var checks = 0
            while true {
                try? await Task.sleep(for: self?.interval ?? Failover.interval)
                guard !Task.isCancelled, let self, let item = self.player.currentItem else { return }
                checks += 1
                self.trouble(item, .stalled(checks: checks))
            }
        }
    }

    /// Stops watching.
    public func stop() {
        status?.invalidate()
        timeControl?.invalidate()
        current?.invalidate()
        notes.forEach(NotificationCenter.default.removeObserver)
        notes = []
        stall?.cancel()
        stall = nil
    }
}
