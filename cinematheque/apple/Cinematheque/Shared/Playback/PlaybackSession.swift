import AVFoundation
import FreightKit
import os

/// Plays a request's item straight from sources, then each episode after
/// it (`Playback.after`) to the series' last, keeping each item's
/// progress: every 10 seconds of playing (but not within the first 10,
/// where a resume's seek may not have landed),
/// where it's paused, and where it's closed, so stopping within the first
/// 10 seconds deletes it (the core's rule); and marking each item watched
/// at its end. A copy that fails, loading or mid-play, gives way to the
/// item's next (FreightKit's `Failover`). The players wrap it in their
/// platforms' views.
@MainActor
final class PlaybackSession {
    /// The item playing and, once it's chosen and checked, the one after
    /// it, never more: it goes on to that one at the end by itself, without
    /// a gap, as it buffers it ahead.
    let player: AVQueuePlayer
    /// Called as each item starts, e.g., for a window's title.
    var onItem: ((PlayRequest.Entry) -> Void)?
    /// Called once an item has played to its end with none after it.
    var onFinished: (() -> Void)?
    /// Called when an item that hadn't begun (the next, queued) has
    /// no copy that answers, said already: the players leave, as Play's
    /// does when nothing loads.
    var onGaveUp: (() -> Void)?
    private let library: Library
    /// Readies what describing an item takes (its cover), as `init` was
    /// given, before it's handed to the player.
    private let ready: (PlayRequest.Entry) async -> Void
    /// Describes each player item, as `init` was given.
    private let describe: (AVPlayerItem, PlayRequest.Entry) -> Void
    private let start: Double
    /// The quality chosen, for the items after the first.
    private let quality: String?
    /// Each queued player item's item key and title.
    private var entries: [ObjectIdentifier: PlayRequest.Entry] = [:]
    /// The item playing.
    private var item: String
    /// Whether playing has begun, before which a pause isn't a stop.
    private var started = false
    private var periodic: Any?
    private var ended: NSObjectProtocol?
    private var current: NSKeyValueObservation?
    private var status: NSKeyValueObservation?
    /// What tells of a copy failing mid-play: its item's failing, its
    /// errors, and stalls.
    private var watch: CopyWatch?
    private let failover = Failover()
    /// Copies giving way to others mid-play, by item (the one playing,
    /// and one the player dropped as it failed), each canceled as it
    /// closes.
    private var recovering: [ObjectIdentifier: Task<Void, Never>] = [:]
    /// The first item's readying (`prepare`), canceled as it closes, so a
    /// load cut short is no copy lost.
    private var preparing: Task<Void, Never>?
    /// While a copy gives way to another mid-play (`failOver`), the
    /// pause and change of item that brings aren't the person's.
    private var failingOver = false
    /// Whether the person means it to play (not paused by them), for a
    /// copy failing over to go on as it was.
    private var meantToPlay = false
    /// Once closed, it doesn't start.
    private var closed = false
    /// The sound's ramp under way.
    private var ramping: Task<Void, Never>?
    /// The sound's last ramp, on the item's media time, from which the
    /// next starts: silent until the first is raised.
    private var sound = Sound.Ramp(from: 0, to: 0, at: .zero, over: .zero)
    #if !os(tvOS)
    /// The item reconciling downloads last began for.
    private var reconciled: String?
    #endif
    #if os(macOS)
    /// Held while it plays: the display doesn't dim or sleep.
    private var awake: NSObjectProtocol?
    #endif

    /// Each start's steps and their times, in the system's log (Xcode's
    /// console), in a line, to tell where a slow start goes.
    static let log = Logger(subsystem: "com.rbrian.cinematheque", category: "playback")

    /// `prepare` may describe each player item, e.g., with metadata for a
    /// system player's info panel, from what `ready` readied for its item
    /// as it was handed over. Nothing's queued until `prepare` (this
    /// type's), which checks the item's copies first.
    init(request: PlayRequest, library: Library, ready: @escaping (PlayRequest.Entry) async -> Void = { _ in }, prepare: @escaping (AVPlayerItem, PlayRequest.Entry) -> Void = { _, _ in }) {
        self.library = library
        self.ready = ready
        describe = prepare
        start = request.start
        quality = request.quality
        item = request.first.item
        requested = request.first
        player = AVQueuePlayer()
    }

    /// What the request asked to play, queued by `prepare`.
    private let requested: PlayRequest.Entry

    /// `entry` with only the copies `Reach` allows (`Failover.playable`),
    /// checked before the player's handed it, as a queue player loads its
    /// first item and buffers the next as soon as it has them; nil if none
    /// is left.
    private func checked(_ entry: PlayRequest.Entry) async -> PlayRequest.Entry? {
        let copies = [entry.url] + entry.alternates
        let urls = await failover.playable(copies)
        for url in copies where !urls.contains(url) { noted(entry)(.refused(url)) }
        guard let first = urls.first else {
            Self.log.notice("Playing \(entry.item, privacy: .public): no copy it may play from")
            return nil
        }
        var checked = entry.copy(first, of: urls)
        // The chosen quality's that are left race.
        checked.contenders = max(1, copies.prefix(entry.contenders).filter(urls.contains).count)
        return checked
    }

    /// Hands the player `entry`, after what it has; returns its item.
    private func queue(_ entry: PlayRequest.Entry) -> AVPlayerItem {
        let playerItem = AVPlayerItem(url: entry.url)
        describe(playerItem, entry)
        entries[ObjectIdentifier(playerItem)] = entry
        player.insert(playerItem, after: nil)
        return playerItem
    }

    /// Queues the requested item, if it has a copy it may play from; else
    /// nothing's queued (nothing loads, which the players say).
    private func enqueue() async {
        guard let entry = await checked(requested), !closed else { return }
        await ready(entry)
        guard !closed else { return }
        _ = queue(entry)
    }

    /// Plays on: as each item starts, hands the player the episode after
    /// it (`playable`), described (its own season's cover readied,
    /// `ready`), and raced, so it plays on at the end without a gap.
    private lazy var playOn = PlayOn<PlayRequest.Entry>(
        find: { [weak self] item in
            guard let self, let next = await self.playable(after: item) else { return nil }
            await self.ready(next)
            return next
        },
        queue: { [weak self] next, resume in
            guard let self else { return }
            let playerItem = self.queue(next)
            // Its own sound rises from its start, as the first's did.
            if self.sound.to > 0 { Task { await Sound.mix(playerItem, Sound.Ramp(from: 0, to: self.sound.to, at: .zero, over: .seconds(Platform.fade))) } }
            // It played out meanwhile: on with this one.
            if resume { self.player.play() }
            _ = await self.prefer(playerItem)
        },
        finished: { [weak self] in self?.onFinished?() })

    /// The first item after `item` (its full key) with a copy it may play
    /// from (`Playback.after`, its copies checked, `checked`), of its
    /// title's details as they are now; one with none is passed over, as
    /// the one after it is tried; nil if none.
    private func playable(after item: String) async -> PlayRequest.Entry? {
        guard let key = ItemKey(item), let detail = await library.loadDetail(key.title) else { return nil }
        return await PlayOn<PlayRequest.Entry>.first(after: key.item, after: { Playback.after($0, in: detail)?.key }, entry: { [quality] at in
            guard let next = detail.items.first(where: { $0.key == at }), let entry = Playback.entry(next, in: detail, quality: quality) else {
                Self.log.notice("Playing \(detail.key, privacy: .public)/\(at, privacy: .public): no copy; passed over")
                return nil
            }
            return entry
        }, check: checked, stop: { self.closed })
    }

    /// Readies the first item, paused, at the request's start (resuming,
    /// `Platform.replay` before it): loaded, sought, and buffered
    /// (prerolled), so it plays at once; until it's closed, which stops it
    /// where it is, noting nothing of the copy it was loading.
    func prepare() async {
        guard !closed else { return }
        let task = Task { await readyFirst() }
        preparing = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private func readyFirst() async {
        let clock = ContinuousClock()
        let began = clock.now
        var mark = began
        var steps: [String] = []
        /// Notes a step, and how long since the last.
        func lap(_ step: String) {
            let now = clock.now
            steps.append("\(step) \((now - mark).logged)")
            mark = now
        }
        await enqueue()
        lap("checked")
        guard let current = player.currentItem, !closed else { return }
        let preferred = await prefer(current)
        lap("raced")
        let host = entries[ObjectIdentifier(preferred)]?.url.host() ?? "a file"
        guard let first = await loaded(preferred) else {
            if closed { Self.log.notice("Playing \(self.item, privacy: .public): closed while loading; no copy noted lost") }
            return
        }
        lap("loaded")
        guard first.status == .readyToPlay, !closed else { return }
        if start > 0 {
            // Exactly, as the Mac's player seeks: by default, a seek may
            // land on the keyframe before, a GOP early (in a file with
            // sparse keyframes, minutes).
            await player.seek(to: CMTime(seconds: max(0, start - Platform.replay), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            lap("sought")
        }
        guard !closed else { return }
        // Silent until its curtain rises.
        await Sound.mix(first, sound)
        guard !closed else { return }
        _ = await player.preroll(atRate: 1)
        lap("prerolled")
        Self.log.notice("Playing \(self.item, privacy: .public) from \(host, privacy: .public): ready in \((clock.now - began).logged, privacy: .public) (\(steps.joined(separator: ", "), privacy: .public))")
    }

    /// Puts the copy of `playerItem`'s item whose server answers first
    /// (copy racing, `Library.race`) in its place, if that's another copy;
    /// returns the one to play.
    private func prefer(_ playerItem: AVPlayerItem) async -> AVPlayerItem {
        // A download plays from its file, with nothing to race.
        guard let entry = entries[ObjectIdentifier(playerItem)], entry.contenders > 1, !entry.url.isFileURL else { return playerItem }
        // Only the chosen quality's copies race; the rest follow, in order.
        let ordered = await Failover.ordered([entry.url] + entry.alternates, racing: entry.contenders, race: library.race)
        // The race took a while: the item may have played or been dropped.
        guard !closed, let first = ordered.first, entries[ObjectIdentifier(playerItem)] != nil, player.items().contains(playerItem) else { return playerItem }
        let chosen = entry.copy(first, of: ordered)
        guard first != entry.url else {
            entries[ObjectIdentifier(playerItem)] = chosen
            return playerItem
        }
        return replace(playerItem, with: chosen)
    }

    /// Waits for `playerItem` to load. If it fails (its source asleep,
    /// say, or its drive unplugged), puts the item's next copy in its place,
    /// until one loads or none is left; returns the one that loaded, if any.
    private func loaded(_ playerItem: AVPlayerItem) async -> AVPlayerItem? {
        guard let entry = entries[ObjectIdentifier(playerItem)] else { return nil }
        var trying = playerItem
        let copies = [entry.url] + entry.alternates
        let url = await failover.start(copies, load: { url in
            if trying !== playerItem || url != entry.url { trying = replace(trying, with: entry.copy(url, of: copies)) }
            return await ready(trying)
        }, note: noted(entry))
        return url == nil || closed ? nil : trying
    }

    /// Waits for `playerItem` to load or fail; whether it's ready to play.
    private func ready(_ playerItem: AVPlayerItem) async -> Bool {
        while playerItem.status == .unknown, !closed { try? await Task.sleep(for: .milliseconds(20)) }
        return playerItem.status == .readyToPlay && !closed
    }

    /// Logs what failing over did, and tells copy racing of a copy lost.
    private func noted(_ entry: PlayRequest.Entry) -> (Failover.Note) -> Void {
        { [library] note in
            switch note {
            case .lost(let url):
                Self.log.notice("Playing \(entry.item, privacy: .public): the copy from \(url.host() ?? "a file", privacy: .public) didn't load")
                library.raceLost(url)
            case .refused(let url): Self.log.notice("Playing \(entry.item, privacy: .public): not trying \(url.host() ?? "a copy", privacy: .public), another device's source at this one's own network")
            case .waiting:
                library.raceLost(entry.url)
                Self.log.notice("Playing \(entry.item, privacy: .public): no copy answers; checking every 5 seconds")
            }
        }
    }

    /// Puts a player item for `entry` (another copy of `old`'s item) where
    /// `old` is in the queue; returns it.
    private func replace(_ old: AVPlayerItem, with entry: PlayRequest.Entry) -> AVPlayerItem {
        let replacement = AVPlayerItem(url: entry.url)
        describe(replacement, entry)
        entries[ObjectIdentifier(old)] = nil
        entries[ObjectIdentifier(replacement)] = entry
        if player.items().contains(old) {
            player.insert(replacement, after: old)
            player.remove(old)
        } else {
            // The player dropped it already, as it does a failed item: the
            // replacement goes first.
            let rest = player.items()
            player.removeAllItems()
            for queued in [replacement] + rest { player.insert(queued, after: nil) }
        }
        return replacement
    }

    /// Starts as the players do: warming up, paused (`prepare`), for at
    /// least `fade` (as the screen fades to black), then playing, its sound
    /// rising as the picture fades in. Returns once playing, to fade to the
    /// picture; false if there's nothing to play (it didn't load, or it's
    /// closed).
    func begin(fade: Duration = .seconds(Platform.fade)) async -> Bool {
        let clock = ContinuousClock()
        let faded = clock.now + fade
        await prepare()
        try? await Task.sleep(until: faded, clock: clock)
        guard !closed, player.currentItem?.status == .readyToPlay else { return false }
        play()
        return true
    }

    /// Plays, from where it's readied (`prepare`), keeping progress.
    func play() {
        player.play()
        if let first = player.currentItem.flatMap({ entries[ObjectIdentifier($0)] }) { playOn.started(first.item) }
        // The observers hop to the main actor by a task, in order, rather
        // than assuming it: AVFoundation may call from another thread.
        current = player.observe(\.currentItem, options: [.new]) { [weak self] player, _ in
            let id = player.currentItem.map(ObjectIdentifier.init)
            Task { @MainActor in
                guard let self, !self.closed, let id, let entry = self.entries[id] else { return }
                self.item = entry.item
                self.onItem?(entry)
                self.playOn.started(entry.item)
                // A queued item that doesn't load fails over as it fails
                // (`troubled`).
                self.noteStreaming()
            }
        }
        periodic = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 10, preferredTimescale: 1), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, self.player.rate != 0, time.seconds >= 10, let duration = self.player.currentItem?.duration.seconds else { return }
                self.library.setProgress(self.item, position: time.seconds, duration: duration)
                #if !os(tvOS)
                // In progress now: a kept series' next episode downloads
                // (once no stream plays), and the one before, if watched,
                // goes, as this device deletes what's watched.
                if self.reconciled != self.item {
                    self.reconciled = self.item
                    self.library.reconcileSoon()
                }
                #endif
            }
        }
        status = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            let status = player.timeControlStatus
            Task { @MainActor in
                guard let self, !self.closed else { return }
                if status == .playing { self.started = true }
                guard !self.failingOver else { return }
                if status != .paused { self.meantToPlay = true }
                // Paused by the person, not by its copy failing.
                if status == .paused, self.player.currentItem?.status != .failed {
                    self.meantToPlay = false
                    self.stopped()
                }
                self.noteStreaming()
            }
        }
        // Mid-play, a copy that stops serving (its file deleted, its drive
        // unplugged, its source gone or not sharing) gives way to the
        // item's first copy that answers, as its item fails, logs an
        // error, or stalls.
        watch = CopyWatch(player) { [weak self] item, trouble in self?.troubled(item, trouble) }
        ended = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
            let id = (note.object as AnyObject?).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                guard let self, let id, let entry = self.entries[id] else { return }
                self.library.markWatched([entry.item])
                // The one after it, if it's still being found, plays once
                // it is; with none, it's finished.
                self.playOn.ended(entry.item)
            }
        }
    }

    /// The item whose copy is being checked, so its signals check it once.
    private var checking: ObjectIdentifier?

    /// Checks `failing`'s copy, troubled so, and fails it over unless it
    /// still serves (`Failover.stillServes`), if it's still the item
    /// playing: still queued, or dropped by the player as it failed.
    private func troubled(_ failing: AVPlayerItem, _ trouble: CopyTrouble) {
        let id = ObjectIdentifier(failing)
        guard !closed, !failingOver, checking != id, let entry = entries[id],
              player.currentItem === failing || (failing.status == .failed && !player.items().contains(failing)) else { return }
        checking = id
        let trouble = failing.status == .failed ? .failed : trouble
        recovering[id] = Task {
            defer {
                if checking == id { checking = nil }
                recovering[id] = nil
            }
            if await failover.stillServes(failing, at: entry.url, trouble) { return }
            guard !closed, !failingOver, entries[id] != nil else { return }
            await failOver(failing, entry)
        }
    }

    /// Puts a fresh player item of `failing`'s item in its place, from
    /// where it was, playing on if it was meant to, of the item's first
    /// copy that answers and loads, its own first, the others in order,
    /// checked every 5 seconds while none does, until one does or it's
    /// closed; but leaving if it hadn't begun (`Failover.failOver`).
    private func failOver(_ failing: AVPlayerItem, _ entry: PlayRequest.Entry) async {
        failingOver = true
        defer { failingOver = false }
        let at = failing.currentTime()
        let resume = meantToPlay
        let copies = [entry.url] + entry.alternates
        Self.log.notice("Playing \(entry.item, privacy: .public): the copy from \(entry.url.host() ?? "a file", privacy: .public) stopped at \(Int(at.seconds))s; trying its copies (\(copies.count))")
        var trying = failing
        let begun = at.isNumeric && at.seconds >= Failover.begun
        let outcome = await failover.failOver(copies, begun: begun, load: { url in
            trying = replace(trying, with: entry.copy(url, of: copies))
            guard await ready(trying) else { return false }
            if at.isNumeric, at.seconds > 0 {
                await player.seek(to: at, toleranceBefore: .zero, toleranceAfter: .zero)
            }
            return true
        }, note: noted(entry))
        switch outcome {
        case .playing(let url):
            Self.log.notice("Playing \(entry.item, privacy: .public) on from \(url.host() ?? "a file", privacy: .public)")
            if resume { player.play() }
        case .gaveUp:
            library.raceLost(entry.url)
            Self.log.notice("Playing \(entry.item, privacy: .public): no copy answers before it began; leaving")
            library.say("Couldn't play \(entry.title): none of its copies could be reached.")
            onGaveUp?()
        case .canceled:
            break
        }
    }

    /// Takes the item playing's sound from where it is to `volume` (1,
    /// full; 0, silent) over `duration` of its media time, as the picture
    /// fades in or out, by its audio mix (`Sound`): the player's volume,
    /// the person's, is left as they set it.
    func ramp(to volume: Float, over duration: Duration) {
        guard let playing = player.currentItem else { return }
        let now = playing.currentTime()
        sound = Sound.Ramp(from: sound.level(at: now), to: volume, at: now, over: duration)
        // One at a time: a new ramp replaces the one under way.
        ramping?.cancel()
        ramping = Task { [sound] in await Sound.mix(playing, sound) }
    }

    /// Tells the library whether this streams now (playing, not from a
    /// file), so downloads wait rather than slow it; and while it plays,
    /// keeps the display awake.
    private func noteStreaming() {
        #if !os(tvOS)
        let playing = !closed && player.timeControlStatus == .playing
        let file = player.currentItem.flatMap { ($0.asset as? AVURLAsset)?.url.isFileURL } ?? false
        if playing && !file { library.startStreaming(self) } else { library.stopStreaming(self) }
        #endif
        #if os(macOS)
        // AVPlayer's own (preventsDisplaySleepDuringVideoPlayback) didn't
        // hold: the display dimmed and slept mid-movie on battery.
        if playing, awake == nil {
            awake = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated], reason: "Playing a video")
        } else if !playing, let activity = awake {
            ProcessInfo.processInfo.endActivity(activity)
            awake = nil
        }
        #endif
    }

    /// Stops where it is, as when its window closes.
    func close() {
        closed = true
        ramping?.cancel()
        defer { noteStreaming() }
        if let periodic { player.removeTimeObserver(periodic) }
        if let ended { NotificationCenter.default.removeObserver(ended) }
        current?.invalidate()
        status?.invalidate()
        watch?.stop()
        preparing?.cancel()
        playOn.close()
        for task in recovering.values { task.cancel() }
        if player.rate != 0 { stopped() }
        player.pause()
        #if os(iOS)
        // What was watched through goes, if this device deletes what's
        // watched (the Mac's next episodes go as each next one starts).
        library.reconcileSoon()
        #endif
    }

    /// Saves the progress where the player stopped.
    private func stopped() {
        guard started, let playing = player.currentItem else { return }
        library.setProgress(item, position: player.currentTime().seconds, duration: playing.duration.seconds)
        // Tiles' progress bars and watched marks.
        library.reread()
        // Pausing or leaving: other devices hear of it now.
        library.changed()
    }
}

extension Duration {
    /// As the log tells it, e.g., "3s 117ms".
    var logged: String { formatted(.units(allowed: [.seconds, .milliseconds], width: .narrow)) }
}
