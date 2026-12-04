// The speech transcriber as transcripts are made: Speech's `transcription`
// preset (basic, accurate: final results only, its whole context window,
// as for recorded audio, not live), with each word's time in the audio,
// which no preset gives without alternatives, and how sure it was of it.

import Speech

@available(macOS 26, iOS 26, *)
public extension SpeechTranscriber {
    /// The `transcription` preset's options, and each word's time and
    /// confidence.
    static func timed(_ locale: Locale) -> SpeechTranscriber {
        let p = Preset.transcription
        return SpeechTranscriber(locale: locale, transcriptionOptions: p.transcriptionOptions, reportingOptions: p.reportingOptions, attributeOptions: p.attributeOptions.union([.audioTimeRange, .transcriptionConfidence]))
    }
}

/// The speech model as this device has it: English, the only language
/// transcribed, and the model installed for it.
@available(macOS 26, iOS 26, *)
public enum SpeechModel {
    /// English as this device transcribes it; nil where it can't (a
    /// simulator).
    public static func english() async -> Locale? {
        await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US"))
    }

    /// The model for `locale` installed, if it isn't, `installing` told
    /// first.
    public static func install(_ locale: Locale, installing: () -> Void = {}) async throws {
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [SpeechTranscriber.timed(locale)]) {
            installing()
            try await request.downloadAndInstall()
        }
    }
}
