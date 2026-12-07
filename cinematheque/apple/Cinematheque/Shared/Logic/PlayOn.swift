import Foundation

/// Playing on: as each item starts, finds the one after it (`find`) and
/// hands it over (`queue`), so the player goes on at the end without a
/// gap; an item ending while the next is still being found plays it once
/// it's found, and one ending with none after it is finished (`finished`).
/// What plays, and how, is its owner's (`PlaybackSession`); this is the
/// order of it, tested apart (CinemathequeTests).
@MainActor
final class PlayOn<Entry> {
    /// What's after the item playing: the item it's for, and whether the
    /// one after it is being found, is queued, or there's none.
    private(set) var following: (item: String, next: Next)?
    enum Next { case choosing, queued, none }
    /// The item after one (by its key), readied to hand over; nil if none.
    private let find: @MainActor (String) async -> Entry?
    /// Hands the player an entry found; `resume`, whether the item before
    /// it played out meanwhile, so it plays at once.
    private let queue: @MainActor (Entry, _ resume: Bool) async -> Void
    /// An item played to its end with none after it.
    private let finished: @MainActor () -> Void
    /// Finding the one after, canceled as it closes.
    private var choosing: Task<Void, Never>?
    /// An item ended while the one after it was still being found.
    private var endedEarly = false
    private(set) var closed = false

    init(find: @escaping @MainActor (String) async -> Entry?, queue: @escaping @MainActor (Entry, _ resume: Bool) async -> Void, finished: @escaping @MainActor () -> Void) {
        self.find = find
        self.queue = queue
        self.finished = finished
    }

    /// As `item` starts, finds the one after it, once.
    func started(_ item: String) {
        guard !closed, following?.item != item else { return }
        following = (item, .choosing)
        choosing?.cancel()
        choosing = Task {
            let next = await find(item)
            guard !Task.isCancelled, !closed, following?.item == item else { return }
            following = (item, next == nil ? .none : .queued)
            guard let next else {
                if endedEarly { finished() }
                return
            }
            let resume = endedEarly
            endedEarly = false
            await queue(next, resume)
        }
    }

    /// As `item` plays to its end: the one after it plays once it's found;
    /// with none, it's finished.
    func ended(_ item: String) {
        guard !closed, let following, following.item == item else { return }
        switch following.next {
        case .choosing: endedEarly = true
        case .queued: break
        case .none: finished()
        }
    }

    /// Stops finding; nothing more is handed over or finished.
    func close() {
        closed = true
        choosing?.cancel()
    }

    /// Waits for the finding under way, if any (for tests).
    func settled() async {
        await choosing?.value
    }

    /// The first item after `item` (by key, each next by `after`) with an
    /// entry (`entry`; nil: no copy) that may play (`check`; nil: none it
    /// may play from), each without passed over; nil if none, or once
    /// canceled or `stop`.
    static func first(after item: String, after: (String) -> String?, entry: (String) -> Entry?, check: (Entry) async -> Entry?, stop: () -> Bool = { false }) async -> Entry? {
        var at = item
        while let next = after(at), !Task.isCancelled, !stop() {
            at = next
            guard let candidate = entry(next) else { continue }
            if let checked = await check(candidate) { return checked }
        }
        return nil
    }
}
