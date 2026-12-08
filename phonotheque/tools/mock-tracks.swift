// mock-library.sh's helpers for its tracks and transcripts:
//
//   mock-tracks pad FILE KBPS SECONDS
//     An M4A of silence (FFmpeg's, whose `esds` declares the few hundred
//     bits a second silence takes) made to look like a book's track at
//     KBPS: its `esds` declaring that rate, and a `free` atom after its
//     audio filling it to the size SECONDS of it would be, left a hole in
//     the file (sparse), so a book's size reads as a real one's on a few
//     megabytes of disk.
//
//   mock-tracks transcript PROSE SECONDS... > OUT.vtt
//     A book's transcript as the apps write it (WebVTT, a cue a sentence,
//     each word after its inline timestamp, on the book's timeline), its
//     chapters SECONDS long each, each read from PROSE's sentences (a line
//     each), taken in turn from a place of its own, at a reader's pace.
import Foundation

func fail(_ s: String) -> Never {
    FileHandle.standardError.write("mock-tracks: \(s)\n".data(using: .utf8)!)
    exit(1)
}

let args = CommandLine.arguments
guard args.count >= 3 else { fail("usage: mock-tracks pad FILE KBPS SECONDS | transcript PROSE SECONDS...") }

switch args[1] {
case "pad":
    guard args.count == 5, let kbps = Int(args[3]), let seconds = Double(args[4]) else { fail("usage: mock-tracks pad FILE KBPS SECONDS") }
    pad(args[2], bps: kbps * 1000, seconds: seconds)
case "transcript":
    let seconds = args.dropFirst(3).compactMap(Double.init)
    guard seconds.count == args.count - 3 else { fail("usage: mock-tracks transcript PROSE SECONDS...") }
    transcript(args[2], chapters: seconds)
default:
    fail("no such command: \(args[1])")
}

/// Sets `path`'s `esds` rates to `bps`, and fills it with a `free` atom to
/// `seconds` at that rate.
func pad(_ path: String, bps: Int, seconds: Double) {
    let url = URL(fileURLWithPath: path)
    guard var data = try? Data(contentsOf: url) else { fail("can't read \(path)") }
    let bytes = [UInt8](data)
    guard let at = find(Array("esds".utf8), in: bytes) else { fail("\(path) has no esds") }
    // After its type, version, and flags: ES_Descriptor (tag 3), its
    // length, ES_ID, and flags, then DecoderConfigDescriptor (tag 4).
    var i = at + 8
    func length() -> Int {
        var n = 0
        for _ in 0..<4 {
            let b = bytes[i]
            i += 1
            n = n << 7 | Int(b & 0x7f)
            if b & 0x80 == 0 { break }
        }
        return n
    }
    guard bytes[i] == 3 else { fail("\(path)'s esds has no ES_Descriptor") }
    i += 1
    _ = length()
    let flags = bytes[i + 2]
    i += 3
    if flags & 0x80 != 0 { i += 2 }
    if flags & 0x40 != 0 { i += 1 + Int(bytes[i]) }
    if flags & 0x20 != 0 { i += 2 }
    guard bytes[i] == 4 else { fail("\(path)'s esds has no DecoderConfigDescriptor") }
    i += 1
    _ = length()
    // Its object type, stream type, and buffer size; then its maximum
    // and average rates.
    i += 5
    for j in 0..<2 {
        for k in 0..<4 { data[i + j * 4 + k] = UInt8(truncatingIfNeeded: bps >> (24 - 8 * k)) }
    }
    let target = Int(seconds * Double(bps) / 8)
    let free = target - data.count
    if free >= 8 {
        data.append(contentsOf: [UInt8(free >> 24 & 0xff), UInt8(free >> 16 & 0xff), UInt8(free >> 8 & 0xff), UInt8(free & 0xff)])
        data.append(contentsOf: Array("free".utf8))
    }
    do {
        try data.write(to: url)
        if free >= 8 {
            let h = try FileHandle(forWritingTo: url)
            try h.truncate(atOffset: UInt64(target))
            try h.close()
        }
    } catch {
        fail("can't write \(path): \(error)")
    }
}

func find(_ needle: [UInt8], in hay: [UInt8]) -> Int? {
    guard hay.count >= needle.count else { return nil }
    for i in 0...(hay.count - needle.count) where hay[i] == needle[0] && Array(hay[i..<i + needle.count]) == needle { return i }
    return nil
}

/// Prints the transcript of a book of chapters `chapters` seconds long,
/// read from the sentences in `prose`.
func transcript(_ prose: String, chapters: [Double]) {
    guard let text = try? String(contentsOfFile: prose, encoding: .utf8) else { fail("can't read \(prose)") }
    let sentences = text.split(separator: "\n").map { $0.split(separator: " ").map(String.init) }.filter { !$0.isEmpty }
    guard !sentences.isEmpty else { fail("\(prose) has no sentences") }
    var out = "WEBVTT\n\n"
    var start = 0.0
    for (c, length) in chapters.enumerated() {
        let end = start + length - 2
        // Each chapter from a sentence of its own, the first from the first.
        var s = c * 7 % sentences.count
        var t = start + 1.2
        while t < end {
            let words = sentences[s]
            var cue: [(Double, String)] = []
            for w in words {
                cue.append((t, w))
                t += 0.24 + 0.045 * Double(w.count) + (w.hasSuffix(",") ? 0.25 : 0)
            }
            out += "\(stamp(cue[0].0)) --> \(stamp(t))\n"
            out += cue.map { "<\(stamp($0.0))>\($0.1)" }.joined(separator: " ") + "\n\n"
            t += 0.7
            s = (s + 1) % sentences.count
        }
        start += length
    }
    FileHandle.standardOutput.write(out.data(using: .utf8)!)
}

/// Seconds as WebVTT's `hh:mm:ss.mmm`.
func stamp(_ seconds: Double) -> String {
    let ms = Int((seconds * 1000).rounded())
    return String(format: "%02d:%02d:%02d.%03d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, ms % 1000)
}
