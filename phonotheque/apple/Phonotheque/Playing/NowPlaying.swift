// The playing book as the system shows it (Control Center's and the menu
// bar's Now Playing, the Lock Screen) and the controls that reach it from
// outside the app (the keyboard's media keys, headphones, Now Playing's
// buttons), which go to the app that last claimed Now Playing by playing.

import MediaPlayer
import SwiftUI

@MainActor
final class NowPlaying {
    private let center = MPNowPlayingInfoCenter.default()
    private weak var player: Player?
    private var artwork: (key: String, art: MPMediaItemArtwork)?

    init(player: Player) {
        self.player = player
        let commands = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ act: @escaping @MainActor (Player, MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus) {
            command.isEnabled = true
            command.addTarget { [weak self] event in
                // On the main thread, as they mostly come, else taken there:
                // a status is owed at once, so not by a task.
                let handle = { @MainActor () -> MPRemoteCommandHandlerStatus in
                    guard let player = self?.player, player.playable != nil else { return .noActionableNowPlayingItem }
                    return act(player, event)
                }
                return Thread.isMainThread ? MainActor.assumeIsolated(handle) : DispatchQueue.main.sync { MainActor.assumeIsolated(handle) }
            }
        }
        on(commands.playCommand) { p, _ in
            if !p.playing { p.toggle() }
            return .success
        }
        on(commands.pauseCommand) { p, _ in
            if p.playing { p.toggle() }
            return .success
        }
        on(commands.togglePlayPauseCommand) { p, _ in
            p.toggle()
            return .success
        }
        commands.skipBackwardCommand.preferredIntervals = [15]
        on(commands.skipBackwardCommand) { p, _ in
            p.skip(-15)
            return .success
        }
        commands.skipForwardCommand.preferredIntervals = [30]
        on(commands.skipForwardCommand) { p, _ in
            p.skip(30)
            return .success
        }
        on(commands.nextTrackCommand) { p, _ in
            p.nextChapter()
            return .success
        }
        on(commands.previousTrackCommand) { p, _ in
            p.previousChapter()
            return .success
        }
        on(commands.changePlaybackPositionCommand) { p, event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            // Within the chapter playing, as the item is the chapter.
            let start = p.chapterSpan?.start ?? 0
            p.seek(to: start + Int64(e.positionTime * 1000))
            return .success
        }
        commands.changePlaybackRateCommand.supportedPlaybackRates = [0.8, 1, 1.25, 1.5, 1.75, 2, 2.5, 3]
        on(commands.changePlaybackRateCommand) { p, event in
            guard let e = event as? MPChangePlaybackRateCommandEvent else { return .commandFailed }
            p.speed = e.playbackRate
            return .success
        }
    }

    /// The book's cover, once it's loaded.
    func setCover(_ image: PlatformImage, for key: String) {
        artwork = (key, Self.artwork(image))
        update()
    }

    /// The system asks for the image on a thread of its own: the closure
    /// made here, outside this main-thread class, belongs to no actor, so
    /// Swift doesn't stop the app for its being called off the main one.
    nonisolated private static func artwork(_ image: PlatformImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    /// What's playing and where, as of now: the system carries the time
    /// on at the rate given until told otherwise.
    func update() {
        guard let player, let p = player.playable else {
            center.nowPlayingInfo = nil
            #if os(macOS)
            center.playbackState = .stopped
            #endif
            return
        }
        let chapter = player.chapter
        // The item is the chapter playing, so the system's scrubber is the
        // chapter's, as the player's slider is.
        let span = player.chapterSpan ?? (0, p.durationMs)
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: chapter?.title ?? p.book.name,
            MPMediaItemPropertyAlbumTitle: p.book.name,
            MPMediaItemPropertyArtist: p.book.authors,
            MPMediaItemPropertyPlaybackDuration: Double(span.end - span.start) / 1000,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(player.preciseMs() - span.start) / 1000,
            MPNowPlayingInfoPropertyPlaybackRate: player.playing ? Double(player.speed) : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(player.speed),
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let chapter, let n = p.chapters.firstIndex(of: chapter) {
            info[MPNowPlayingInfoPropertyChapterNumber] = n
            info[MPNowPlayingInfoPropertyChapterCount] = p.chapters.count
        }
        if let artwork, artwork.key == p.book.key { info[MPMediaItemPropertyArtwork] = artwork.art }
        center.nowPlayingInfo = info
        #if os(macOS)
        // The Mac's alone: iOS takes it from the audio session.
        center.playbackState = player.playing ? .playing : .paused
        #endif
    }
}
