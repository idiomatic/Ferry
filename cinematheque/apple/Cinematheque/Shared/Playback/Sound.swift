import AVFoundation

/// Playback's fades of sound, by a player item's audio mix rather than the
/// player's volume, which is the person's: AVKit's volume slider follows
/// that, and moving it kept the Mac's controls showing.
enum Sound {
    /// A ramp of volume (1, full; 0, silent) on an item's media time, so
    /// one starting while it buffers waits with it.
    struct Ramp {
        let from: Float
        let to: Float
        let at: CMTime
        let over: Duration

        var seconds: Double { Double(over.components.seconds) + Double(over.components.attoseconds) / 1e18 }

        /// Its volume at `time`.
        func level(at time: CMTime) -> Float {
            let length = seconds
            guard length > 0, time.isNumeric, at.isNumeric else { return to }
            let done = min(1, max(0, (time.seconds - at.seconds) / length))
            return from + (to - from) * Float(done)
        }
    }

    /// Gives `item` an audio mix of `ramp` for each of its audio tracks
    /// (every language's), `ramp.from` before it, `ramp.to` after.
    static func mix(_ item: AVPlayerItem, _ ramp: Ramp) async {
        // A stream (HLS) or an item without audio tracks has none to mix,
        // and plays at full volume.
        guard let tracks = try? await item.asset.loadTracks(withMediaType: .audio), !tracks.isEmpty, !Task.isCancelled else { return }
        let seconds = ramp.seconds
        let start = ramp.at.isNumeric ? ramp.at : .zero
        let mix = AVMutableAudioMix()
        mix.inputParameters = tracks.map { track in
            let parameters = AVMutableAudioMixInputParameters(track: track)
            if start > .zero { parameters.setVolume(ramp.from, at: .zero) }
            if seconds > 0 {
                parameters.setVolumeRamp(fromStartVolume: ramp.from, toEndVolume: ramp.to, timeRange: CMTimeRange(start: start, duration: CMTime(seconds: seconds, preferredTimescale: 600)))
            } else {
                parameters.setVolume(ramp.to, at: start)
            }
            return parameters
        }
        item.audioMix = mix
    }
}
