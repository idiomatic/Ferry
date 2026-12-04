// Playing a book: its variant's tracks queued gaplessly as one timeline, a
// place in it mapped to a track and a time in it; the place saved every 10
// seconds, on pause, on leaving, and at its end. A track's copy that fails
// gives way to its next (FreightKit's `Failover`).

import AVFoundation
import Foundation
import FreightKit
import Observation
import os

/// Copies failing over, as they do.
let playingLog = Logger(subsystem: "com.rbrian.phonotheque", category: "playing")

@MainActor
@Observable
final class Player {
    private(set) var playable: Playable?
    private(set) var playing = false
    /// Where it is in the book, in ms.
    private(set) var positionMs: Int64 = 0
    var speed: Float = 1 {
        didSet {
            player.defaultRate = speed
            if playing { player.rate = speed }
            onChange?()
        }
    }
    /// Called as what's playing, whether it plays, where (by a seek), how
    /// fast, or its chapter changes: Now Playing told.
    var onChange: (() -> Void)?
    /// Called once it pauses and its place is saved.
    var onPause: (() -> Void)?
    /// Why it isn't playing as asked, in the chapter's place: no copy
    /// answering, waited on or given up; nil once one plays.
    private(set) var trouble: String?

    private let player = AVQueuePlayer()
    #if os(macOS)
    /// What it plays through, for AirPlay's route picker.
    var output: AVPlayer { player }
    #endif
    private weak var library: Library?
    private var observer: Any?
    private var ended: NSObjectProtocol?
    /// Each queued item's track.
    private var trackOf: [ObjectIdentifier: Int] = [:]
    /// Each track's copies, in the order to try them, the first the one
    /// it plays from; a track's failing gives way to its next (`troubled`).
    /// Only those `Reach` allows (`Failover.playable`), none until they're
    /// checked (`checking`), as the queue player loads and buffers what
    /// it's handed at once.
    private var copies: [[URL]] = []
    /// The loaded book's copies being checked, before which nothing's
    /// queued.
    private var checking: Task<Void, Never>?
    private let failover = Failover()
    private var watch: CopyWatch?
    /// A copy being checked, or giving way to another; canceled by a move
    /// of the person's.
    private var recovering: Task<Void, Never>?
    private var recoveries = 0
    /// Whether it has played since the person last pressed play: a book
    /// played with no copy answering stops, saying so; one heard waits.
    private var heard = false
    private var lastChapter: Chapter?
    private var lastSaved = Date.distantPast
    /// Whether the place has moved since the book was loaded, by playing or
    /// a seek of the person's: a book loaded and never played keeps its
    /// saved place, never written over by where loading put it.
    private var moved = false
    /// The place as this device last loaded or saved it, to tell a place
    /// another device wrote since (`follow`).
    private var settledMs: Int64 = -1
    /// Seeks so far, and whether the latest has landed: until it has, the
    /// player's time isn't the place.
    private var seeks = 0
    private var landed = true

    init(library: Library) {
        self.library = library
        player.actionAtItemEnd = .advance
        #if os(iOS)
        // Spoken audio, playing on when the screen locks or the app leaves
        // the front (Info.plist's audio background mode); set off the main
        // thread, as setting it can block.
        Task.detached { try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio) }
        #endif
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 2), queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        ended = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
            let id = (note.object as AnyObject?).map(ObjectIdentifier.init)
            MainActor.assumeIsolated { self?.ended(id) }
        }
        watch = CopyWatch(player) { [weak self] item, trouble in self?.troubled(item, trouble) }
    }

    // Loading.

    /// Loads `p`, at this person's place in it, paused.
    func load(_ p: Playable) {
        save()
        player.pause()
        playing = false
        recover(nil)
        trouble = nil
        // The book before's tracks gone, so the seek queues this one's: a
        // place at the same track index would otherwise be sought within
        // the other book's track, which would play.
        player.removeAllItems()
        trackOf = [:]
        playable = p
        copies = []
        place(p.book.positionMs)
        moved = false
        settledMs = p.book.positionMs
        check(library?.copies(of: p) ?? p.tracks.map { [$0.url] })
    }

    /// Keeps of each track's `all` copies those `Reach` allows, checked at
    /// once (so a host slow to resolve holds loading up once, not once a
    /// track), then queues the book where its place is, playing if it's
    /// been played meanwhile. A track left with none is left out of the
    /// queue.
    private func check(_ all: [[URL]]) {
        checking?.cancel()
        let failover = failover
        checking = Task {
            let checks = all.map { urls in Task { await failover.playable(urls) } }
            var allowed: [[URL]] = []
            for check in checks { allowed.append(await check.value) }
            guard !Task.isCancelled, let p = playable else { return }
            for (i, (urls, kept)) in zip(all, allowed).enumerated() {
                for url in urls where !kept.contains(url) {
                    playingLog.notice("\(p.variantKey, privacy: .public) track \(i + 1): not trying \(url.host() ?? "a copy", privacy: .public), another device's source at this one's own network")
                }
            }
            copies = allowed
            checking = nil
            // Not a move of the person's.
            let wasMoved = moved
            place(positionMs)
            moved = wasMoved
        }
    }

    /// The loaded book again, its chapters changed (found, or set by
    /// hand): its tracks the same, so its queue and place stay.
    func refresh(_ p: Playable) {
        guard let old = playable, old.variantKey == p.variantKey, old.tracks.map(\.url) == p.tracks.map(\.url) else { return }
        playable = p
        lastChapter = nil
        onChange?()
    }

    /// Follows this person's place in the loaded book as another device
    /// moved it (a sync, `book` as read since), unless this one plays it or
    /// was moved here since: to it, as loading goes, not counted as a move
    /// of this device's.
    func follow(_ book: Book) {
        guard !playing, !moved, let p = playable, p.book.key == book.key,
              book.positionMs >= 0, book.positionMs != settledMs else { return }
        settledMs = book.positionMs
        place(book.positionMs)
        moved = false
    }

    // Playing and moving, each a move of this device's.

    func toggle() {
        guard playable != nil else { return }
        if playing {
            player.pause()
            playing = false
            recover(nil)
            save()
            onPause?()
        } else {
            playing = true
            heard = false
            recover(nil)
            trouble = nil
            // A copy that failed (or was dropped by the player as it
            // failed) queued afresh, to fail over as it fails again.
            if player.currentItem == nil || player.currentItem?.status == .failed { place(positionMs) }
            #if os(iOS)
            // The session activated off the main thread, as activating can
            // block it; playing once it's active, unless paused meanwhile.
            Task {
                await Task.detached { try? AVAudioSession.sharedInstance().setActive(true) }.value
                if playing { player.playImmediately(atRate: speed) }
            }
            #else
            player.playImmediately(atRate: speed)
            #endif
            moved = true
        }
        onChange?()
    }

    func skip(_ seconds: Int64) {
        seek(to: positionMs + seconds * 1000)
    }

    /// Moves to `ms` into the book, a move of the person's, ending any
    /// failing over under way.
    func seek(to ms: Int64) {
        recover(nil)
        place(ms)
    }

    /// Moves to `ms` into the book: the queue rebuilt from the track holding
    /// it, sought within that track.
    private func place(_ ms: Int64) {
        guard let p = playable, !p.tracks.isEmpty else { return }
        let clamped = min(max(0, ms), max(0, p.durationMs - 1))
        let (index, offset) = p.locate(clamped)
        // Queued once its copies are checked (`check`), from where it is
        // then.
        guard checking == nil else {
            positionMs = clamped
            moved = true
            return
        }
        // Within the track playing, sought in place, its buffer kept; else
        // the queue rebuilt from the track holding it.
        if index != currentIndex || player.currentItem == nil { queue(from: index) }
        positionMs = clamped
        moved = true
        // Until it lands, the player's time is the old place's, or 0 for a
        // track just queued: the place stays where it's going, not where
        // the player reads (see `tick`). Its completion comes on a queue of
        // AVFoundation's choosing: taken on the main one.
        seeks += 1
        let seek = seeks
        landed = false
        player.seek(to: CMTime(value: offset, timescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                // Only the latest seek's landing counts: an earlier one's,
                // overtaken, says nothing of where the player is now.
                if seek == self.seeks { self.landed = true }
                self.onChange?()
            }
        }
        if playing { player.playImmediately(atRate: speed) }
    }

    // Chapters.

    var chapter: Chapter? { playable?.chapter(at: positionMs) }

    /// The chapter playing's index among the book's.
    var chapterIndex: Int? { playable?.chapters.lastIndex { $0.startMs <= positionMs } }

    /// Chapter `i`'s span: its start, and the next's (the book's end for the
    /// last).
    func span(of i: Int) -> (start: Int64, end: Int64)? {
        guard let p = playable, p.chapters.indices.contains(i) else { return nil }
        return (p.chapters[i].startMs, p.end(ofChapter: i))
    }

    /// The chapter playing's span, if one is.
    var chapterSpan: (start: Int64, end: Int64)? { chapterIndex.flatMap { span(of: $0) } }

    /// Goes to chapter `i`'s start.
    func play(chapter i: Int) {
        guard let s = span(of: i) else { return }
        seek(to: s.start)
    }

    /// The next chapter's start.
    func nextChapter() {
        guard let p = playable, let c = chapter, let i = p.chapters.firstIndex(of: c), i + 1 < p.chapters.count else { return }
        seek(to: p.chapters[i + 1].startMs)
    }

    /// This chapter's start, or the one before's within its first three
    /// seconds, as a player's previous goes.
    func previousChapter() {
        guard let p = playable, let c = chapter, let i = p.chapters.firstIndex(of: c) else { return }
        seek(to: positionMs - c.startMs > 3000 || i == 0 ? c.startMs : p.chapters[i - 1].startMs)
    }

    // Sleeping.

    /// When playing stops on its own: after minutes, or at the chapter's end.
    enum Sleep: Equatable {
        case at(Date, minutes: Int)
        case chapterEnd
    }
    /// The sleep timer set, if one is.
    private(set) var sleep: Sleep?
    /// How long the volume fades out before sleep pauses it.
    private static let fadeSeconds: Double = 10

    func sleep(_ s: Sleep?) {
        sleep = s
        player.volume = 1
    }

    /// How long until sleep pauses, in ms of the listener's time (at the
    /// speed playing, for the chapter's end); nil with none set.
    var sleepLeftMs: Int64? {
        switch sleep {
        case .at(let date, _)?: return max(0, Int64(date.timeIntervalSinceNow * 1000))
        case .chapterEnd?:
            guard let s = chapterSpan else { return nil }
            return Int64(Double(s.end - positionMs) / Double(max(speed, 0.1)))
        case nil: return nil
        }
    }

    /// Each tick while playing: faded out over the sleep's last seconds,
    /// then paused, the volume back for the next play.
    private func sleepTick() {
        guard sleep != nil, let left = sleepLeftMs else { return }
        if left <= 0 {
            sleep = nil
            toggle()
            player.volume = 1
            return
        }
        player.volume = Float(min(1, Double(left) / 1000 / Self.fadeSeconds))
    }

    // The place.

    /// Where it is in the book now, in ms, read from the player each time
    /// (a display's frame), not the half-second tick's.
    func preciseMs() -> Int64 {
        playerMs() ?? positionMs
    }

    func save() {
        guard moved, let p = playable, let library else { return }
        library.setPosition(p.book.key, positionMs: positionMs, durationMs: p.durationMs)
        settledMs = positionMs
        // Saved, paused: settled, to follow another device's place again.
        if !playing { moved = false }
        lastSaved = .now
    }

    /// The queue, from track `index` on, each from its copy playing.
    private func queue(from index: Int) {
        player.removeAllItems()
        trackOf = [:]
        for (i, urls) in copies.enumerated().dropFirst(index) {
            guard let url = urls.first else { continue }
            let item = AVPlayerItem(url: url)
            item.audioTimePitchAlgorithm = .timeDomain
            trackOf[ObjectIdentifier(item)] = i
            player.insert(item, after: nil)
        }
    }

    /// The track the queue's current item is; past the last, with none.
    private var currentIndex: Int {
        player.currentItem.flatMap { trackOf[ObjectIdentifier($0)] } ?? playable?.tracks.count ?? 0
    }

    /// The place as the player has it, once the latest seek has landed.
    private func playerMs() -> Int64? {
        guard landed, let p = playable, let item = player.currentItem else { return nil }
        let index = currentIndex
        let t = item.currentTime()
        guard index < p.tracks.count, t.isValid, t.isNumeric else { return nil }
        return p.tracks[index].startMs + Int64(t.seconds * 1000)
    }

    /// While playing, the place as the player has it. Paused, the place is
    /// where the last seek put it: the player's time reads 0 until a seek
    /// lands, which taken for the place would be saved over it.
    private func tick() {
        // Not while a copy's checked: the player may have gone on to the
        // next track as the one before failed.
        guard playing, recovering == nil, let ms = playerMs() else { return }
        if player.timeControlStatus == .playing { heard = true }
        positionMs = ms
        if chapter != lastChapter {
            lastChapter = chapter
            onChange?()
        }
        if Date.now.timeIntervalSince(lastSaved) >= 10 { save() }
        sleepTick()
    }

    /// The last track played to its end: the book's, saved there, paused.
    private func ended(_ id: ObjectIdentifier?) {
        guard let p = playable, let id, trackOf[id] == p.tracks.count - 1 else { return }
        positionMs = p.durationMs
        playing = false
        save()
        onPause?()
        onChange?()
    }

    // Copies.

    /// Ends the checking or failing over under way, if any, putting
    /// `task` in its place.
    private func recover(_ task: Task<Void, Never>?) {
        recovering?.cancel()
        recovering = task
    }

    /// Checks the copy of `item`'s track, troubled so, if it's still the
    /// item playing (or was dropped by the player as it failed), and fails
    /// it over unless it still serves (`Failover.stillServes`).
    private func troubled(_ item: AVPlayerItem, _ trouble: CopyTrouble) {
        guard recovering == nil, let index = trackOf[ObjectIdentifier(item)], copies.indices.contains(index), let url = copies[index].first,
              player.currentItem === item || (item.status == .failed && !player.items().contains(item)) else { return }
        let trouble = item.status == .failed ? .failed : trouble
        // Not on to the next track meanwhile.
        if trouble == .failed { player.pause() }
        let at = item.currentTime()
        let offsetMs = at.isNumeric ? Int64(max(0, at.seconds) * 1000) : 0
        recoveries += 1
        let n = recoveries
        recover(Task {
            defer { if n == recoveries { recovering = nil } }
            if await failover.stillServes(item, at: url, trouble) { return }
            // Ended by a move of the person's, whose play or seek stands.
            guard !Task.isCancelled else { return }
            await failOver(index, at: offsetMs)
        })
    }

    /// Where `copies` are, as the person knows them: their hosts ("nas.local
    /// or hal.local"), else "its sources".
    private static func servers(_ copies: [URL]) -> String {
        var hosts: [String] = []
        for host in copies.compactMap({ $0.host() }) where !hosts.contains(host) { hosts.append(host) }
        guard !hosts.isEmpty else { return "its sources" }
        return hosts.count <= 2 ? hosts.joined(separator: " or ") : "\(hosts[0]), \(hosts[1]), or another source"
    }

    /// Puts track `index`'s first copy that answers and loads in the
    /// queue, its own first, the others in order, from `offsetMs` into it,
    /// playing on if it was; checked every 5 seconds while none does,
    /// unless it hadn't been heard since play was pressed, when it stops,
    /// saying so, or it's paused (`Failover.failOver`).
    private func failOver(_ index: Int, at offsetMs: Int64) async {
        guard let p = playable, p.tracks.indices.contains(index), copies.indices.contains(index), !Task.isCancelled else { return }
        player.pause()
        let tried = copies[index]
        let track = "\(p.variantKey) track \(index + 1)"
        playingLog.notice("\(track, privacy: .public): the copy from \(tried.first?.host() ?? "a file", privacy: .public) stopped at \(offsetMs / 1000)s; trying its copies (\(tried.count))")
        // Paused, each copy's tried once: none waits on a book not playing.
        let outcome = await failover.failOver(tried, begun: heard && playing, load: { url in
            copies[index] = [url] + tried.filter { $0 != url }
            queue(from: index)
            guard let item = player.currentItem else { return false }
            while item.status == .unknown, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(20)) }
            guard item.status == .readyToPlay, !Task.isCancelled else { return false }
            // Not a move of the person's.
            let wasMoved = moved
            place(p.tracks[index].startMs + offsetMs)
            moved = wasMoved
            return true
        }, note: { note in
            switch note {
            case .lost(let url): playingLog.notice("\(track, privacy: .public): the copy from \(url.host() ?? "a file", privacy: .public) didn't load")
            case .refused(let url): playingLog.notice("\(track, privacy: .public): not trying \(url.host() ?? "a copy", privacy: .public), another device's source at this one's own network")
            case .waiting:
                playingLog.notice("\(track, privacy: .public): no copy answers; checking every 5 seconds")
                trouble = "Waiting for \(Self.servers(tried)) to answer: wake it, or open Phonotheque on the Mac sharing it…"
            }
        })
        switch outcome {
        case .playing(let url):
            playingLog.notice("\(track, privacy: .public) on from \(url.host() ?? "a file", privacy: .public)")
            trouble = nil
        case .gaveUp: playingLog.notice("\(track, privacy: .public): no copy answers before it was heard; stopping")
        case .canceled: break
        }
        guard outcome == .gaveUp, playing else { return }
        recovering = nil
        toggle()
        trouble = "No answer from \(Self.servers(tried)): wake it, or open Phonotheque on the Mac sharing it, then play again. A downloaded book plays without its sources."
        onChange?()
    }
}
