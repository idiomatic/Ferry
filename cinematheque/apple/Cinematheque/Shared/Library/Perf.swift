import Darwin
import Foundation
import os

/// In Debug builds, where the main thread's time goes, for finding what
/// slows the apps on a device Instruments can't record: each span of work
/// timed (`span`), those over `slowMs` logged, and a watchdog off the main
/// thread logging each time the main thread stops answering for over
/// `stallMs`, with the span it was in, if any (none: SwiftUI's drawing, or
/// the system's), and once a stall passes `sampleMs`, the main thread's
/// stack, logged then, so a stall that never ends (a hang) is written too,
/// and a stall outside any span names its cause. Its log is `perf.log` in
/// the app's caches, read off a device by `devicectl device copy from
/// --domain-type appDataContainer`.
/// In Release builds, nothing.
nonisolated enum Perf {
    #if DEBUG
    static let slowMs = 20.0
    static let stallMs = 250.0
    static let sampleMs = 1000.0

    private struct State {
        var scopes: [String] = []
        var answered = ContinuousClock.now
    }
    private static let state = OSAllocatedUnfairLock(initialState: State())
    private static let writing = DispatchQueue(label: "com.rbrian.cinematheque.perf")
    private static let file: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appending(path: "perf.log")
    private static let begun = ContinuousClock.now

    /// The main thread, as `start` finds it, for its stack to be sampled.
    nonisolated(unsafe) private static var main: (thread: pthread_t, port: thread_act_t)?

    /// Starts the watchdog, and the log afresh; once, as the app opens, on
    /// the main thread.
    static func start() {
        main = (pthread_self(), mach_thread_self())
        try? FileManager.default.removeItem(at: file)
        log("start")
        // Above everything else, so a busy device delays it no more than the
        // main thread, and a stall it tells is the main thread's own.
        let watchdog = Thread {
            warmUp()
            var stalled: (since: ContinuousClock.Instant, scope: String, sampled: Bool)?
            while true {
                DispatchQueue.main.async { state.withLock { $0.answered = .now } }
                Thread.sleep(forTimeInterval: 0.05)
                let (answered, scope) = state.withLock { ($0.answered, $0.scopes.last ?? "-") }
                let late = ms(answered.duration(to: .now))
                if late > stallMs {
                    if stalled == nil { stalled = (answered, scope, false) }
                    if late > sampleMs, stalled?.sampled == false {
                        stalled?.sampled = true
                        log("stalling \(Int(late))ms in \(scope)" + mainStack().map { "\n    \($0)" }.joined())
                    }
                } else if let s = stalled {
                    log("stall \(Int(ms(s.since.duration(to: .now))))ms in \(s.scope)")
                    stalled = nil
                }
            }
        }
        watchdog.qualityOfService = .userInteractive
        watchdog.start()
    }

    /// Runs `body`, timing it; on the main thread, the watchdog names it
    /// while it runs.
    @discardableResult
    static func span<T>(_ name: String, _ body: () throws -> T) rethrows -> T {
        let main = Thread.isMainThread
        if main { state.withLock { $0.scopes.append(name) } }
        let start = ContinuousClock.now
        defer {
            if main { state.withLock { _ = $0.scopes.popLast() } }
            let took = ms(start.duration(to: .now))
            if took > slowMs { log("\(main ? "main" : "apart") \(name) \(Int(took))ms") }
        }
        return try body()
    }

    /// Uses, once, the generic types `mainStack` uses while the main thread
    /// is suspended, so their metadata is made now: made on first use, it
    /// takes a runtime lock the suspended thread may hold.
    private static func warmUp() {
        #if arch(arm64)
        let addresses = UnsafeMutablePointer<UInt>.allocate(capacity: 1)
        addresses[0] = 0
        _ = UnsafePointer<UInt>(bitPattern: UInt(bitPattern: addresses))?[0]
        addresses.deallocate()
        var registers = arm_thread_state64_t()
        let words = mach_msg_type_number_t(MemoryLayout<arm_thread_state64_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &registers) {
            $0.withMemoryRebound(to: natural_t.self, capacity: Int(words)) { _ in KERN_SUCCESS }
        }
        #endif
    }

    /// The main thread's stack, as return addresses symbolized: it's
    /// suspended while its frames are walked (by their frame pointers,
    /// within its stack, into a buffer allocated before, as it may hold
    /// malloc's lock), then symbolized once it runs again.
    private static func mainStack() -> [String] {
        #if arch(arm64)
        guard let (pthread, thread) = main else { return [] }
        let top = UInt(bitPattern: pthread_get_stackaddr_np(pthread))
        let bottom = top - UInt(pthread_get_stacksize_np(pthread))
        let capacity = 64
        let addresses = UnsafeMutablePointer<UInt>.allocate(capacity: capacity)
        defer { addresses.deallocate() }
        var count = 0
        var registers = arm_thread_state64_t()
        var words = mach_msg_type_number_t(MemoryLayout<arm_thread_state64_t>.size / MemoryLayout<natural_t>.size)
        guard thread_suspend(thread) == KERN_SUCCESS else { return [] }
        let got = withUnsafeMutablePointer(to: &registers) {
            $0.withMemoryRebound(to: natural_t.self, capacity: Int(words)) { thread_get_state(thread, ARM_THREAD_STATE64, $0, &words) }
        }
        if got == KERN_SUCCESS {
            // Pointer authentication's bits off, as system code signs what
            // it saves.
            let strip: UInt = 0x0000_007F_FFFF_FFFF
            addresses[0] = UInt(registers.__pc) & strip
            addresses[1] = UInt(registers.__lr) & strip
            count = 2
            var fp = UInt(registers.__fp) & strip
            while count < capacity, fp > bottom, fp < top - 16, fp % 8 == 0 {
                let frame = UnsafePointer<UInt>(bitPattern: fp)!
                let next = frame[0] & strip
                let back = frame[1] & strip
                if back == 0 { break }
                addresses[count] = back
                count += 1
                if next <= fp { break }
                fp = next
            }
        }
        thread_resume(thread)
        return (0..<count).map { symbol(addresses[$0]) }
        #else
        return []
        #endif
    }

    /// An address as its image and symbol name it, demangled where Swift's.
    private static func symbol(_ address: UInt) -> String {
        var info = Dl_info()
        guard dladdr(UnsafeRawPointer(bitPattern: address), &info) != 0 else { return String(address, radix: 16) }
        let image = info.dli_fname.map { URL(fileURLWithPath: String(cString: $0)).lastPathComponent } ?? "?"
        guard let name = info.dli_sname else { return "\(image) 0x\(String(address, radix: 16))" }
        let offset = address - UInt(bitPattern: info.dli_saddr)
        return "\(image) \(demangled(name)) + \(offset)"
    }

    private typealias Demangle = @convention(c) (UnsafePointer<CChar>, Int, UnsafeMutablePointer<CChar>?, UnsafeMutablePointer<Int>?, UInt32) -> UnsafeMutablePointer<CChar>?
    private static let demangle: Demangle? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "swift_demangle").map { unsafeBitCast($0, to: Demangle.self) }

    private static func demangled(_ name: UnsafePointer<CChar>) -> String {
        guard let demangle, let out = demangle(name, strlen(name), nil, nil, 0) else { return String(cString: name) }
        defer { free(out) }
        return String(cString: out)
    }

    private static func ms(_ d: Duration) -> Double {
        Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
    }

    private static func log(_ line: String) {
        let at = Int(ms(begun.duration(to: .now)))
        writing.async {
            let text = "\(at) \(line)\n"
            if let handle = try? FileHandle(forWritingTo: file) {
                handle.seekToEndOfFile()
                handle.write(Data(text.utf8))
                try? handle.close()
            } else {
                try? Data(text.utf8).write(to: file)
            }
        }
    }
    #else
    static func start() {}
    @inline(__always) @discardableResult
    static func span<T>(_ name: String, _ body: () throws -> T) rethrows -> T { try body() }
    #endif
}
