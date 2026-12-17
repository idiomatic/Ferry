// A video's tracks (Tracks.swift), as the Mac's inspector shows them
// below its credits.

import Foundation
import Testing
@testable import Logic

@Test func tracksSaidAsTheTVAppSaysThem() {
    let english = Locale(identifier: "en")
    let fields = ["audio": "en\tSurround 5.1\nfr\t\n\tStereo", "subtitles": "de-CH\tForced\n\t"]
    let rows = Track.rows(fields, in: english)
    #expect(rows.map(\.label) == ["Audio", "Subtitles"])
    #expect(rows[0].names == ["English (Surround 5.1)", "French", "Stereo"])
    #expect(rows[1].names == ["German (Switzerland) (Forced)", "Unknown"])
    #expect(Track.rows([:], in: english).isEmpty)
}
