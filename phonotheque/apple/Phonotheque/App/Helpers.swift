// How times are written, and what's said on the way.

import Foundation

/// A place or a length in a book, as the region writes durations
/// (`Duration`'s time format): "3:56" under an hour, "4:12:30" past one.
func clock(_ ms: Int64) -> String {
    let d = Duration.milliseconds(max(0, ms))
    // Rounded down, as a playhead doesn't reach a second until it's there.
    return d.formatted(.time(pattern: ms >= 3_600_000
        ? .hourMinuteSecond(padHourToLength: 1, roundFractionalSeconds: .down)
        : .minuteSecond(padMinuteToLength: 1, roundFractionalSeconds: .down)))
}

/// A line on standard error, for what the app does and what goes wrong.
func log(_ s: String) {
    FileHandle.standardError.write(Data((s + "\n").utf8))
}
