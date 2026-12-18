import Foundation
import Observation
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Leaving Now, an iPhone's: everything asked for, fetched at once before
/// its person leaves home, as iOS stops an app's downloads once it isn't in
/// front. The screen's kept on while it's under way, so the app stays in
/// front; a pass is asked for at once, then every `retryAfter` while it's
/// on (a source's server coming back needs no sync to say so, and a pass
/// asked for may not run); it ends on its own once nothing's coming, or as
/// it's stopped, or as the app leaves the front (the app's to call
/// `stop`). The app reconciles as asked (unless a pass is running), and
/// tells it how each pass ended and what's here as it reads its downloads.
@MainActor @Observable
public final class LeavingNow {
    /// Whether it's under way.
    public private(set) var isOn = false
    /// The source what's left waits on, by its name, as the last pass left
    /// files away (its server off, its device away); nil once bytes come
    /// again, or a pass leaves none away.
    public private(set) var waitingFor: String?

    /// How long it waits to try again while something's left: 30 seconds.
    public let retryAfter: Duration
    @ObservationIgnored private let reconcile: @MainActor () -> Void
    @ObservationIgnored private let keepAwake: @MainActor (Bool) -> Void
    @ObservationIgnored private var retrying: Task<Void, Never>?
    /// The bytes of what's coming that are here, as last read.
    @ObservationIgnored private var here: Int64 = 0

    /// `reconcile` asks the app to bring its downloads in line (soon, if
    /// one's running); `keepAwake` keeps the screen on or lets it sleep
    /// (`screen`, iOS's idle timer, unless a test gives its own).
    public init(retryAfter: Duration = .seconds(30), keepAwake: @escaping @MainActor (Bool) -> Void = LeavingNow.screen, reconcile: @escaping @MainActor () -> Void) {
        self.retryAfter = retryAfter
        self.keepAwake = keepAwake
        self.reconcile = reconcile
    }

    /// Keeps the screen on (iOS's idle timer off), or lets it sleep again.
    public static func screen(_ on: Bool) {
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = on
        #endif
    }

    /// Starts, if anything's `coming`: the screen kept on, and a pass at once.
    public func start(coming: Bool) {
        guard coming, !isOn else { return }
        isOn = true
        waitingFor = nil
        keepAwake(true)
        reconcile()
        retrying = Task { [weak self, retryAfter] in
            while true {
                try? await Task.sleep(for: retryAfter)
                guard let self, !Task.isCancelled, isOn else { return }
                reconcile()
            }
        }
    }

    /// Stops, the screen sleeping as it would again.
    public func stop() {
        guard isOn else { return }
        isOn = false
        waitingFor = nil
        retrying?.cancel()
        retrying = nil
        keepAwake(false)
    }

    /// A pass ended: done if nothing's `coming`; else waiting for `away`
    /// (the source the last file left away waits on, by name) if it left
    /// one.
    public func reconciled(coming: Bool, away: String?) {
        guard isOn else { return }
        guard coming else { return stop() }
        waitingFor = away
    }

    /// As the app reads its downloads: done once nothing's `coming`; no
    /// longer waiting once bytes come (`here`, the bytes of what's coming
    /// that are here, grows).
    public func update(coming: Bool, here: Int64) {
        defer { self.here = here }
        guard isOn else { return }
        guard coming else { return stop() }
        if here > self.here { waitingFor = nil }
    }

    /// What its section says under its button: while it's under way, what
    /// it waits on (`waitingFor`), else the app's `problem`, each tried
    /// again; else what's coming, how far (`done` of `total` bytes, if
    /// known); else what it would do, or that it has nothing to.
    public func note(app: String, coming: Bool, done: Int64, total: Int64, problem: String?) -> String {
        let again = "Trying again every \(retryAfter.components.seconds) seconds while \(app) stays open."
        guard isOn else {
            return coming
                ? "Downloads what you've asked for now, keeping the screen on until it's done, as downloads stop when \(app) isn't open."
                : "Everything you've asked for is downloaded."
        }
        if let waitingFor { return "Waiting for \(waitingFor) to come back… \(again)" }
        if let problem { return "\(problem) \(again)" }
        let progress = total > 0 ? " (\(Self.gigabytes(done)) of \(Self.gigabytes(total)))" : ""
        return "Downloading what you've asked for\(progress). Keep \(app) open: the screen stays on until it's done."
    }

    /// Bytes as gigabytes at one decimal, with the unit.
    static func gigabytes(_ bytes: Int64) -> String {
        "\((Double(bytes) / 1e9).formatted(.number.precision(.fractionLength(1)))) GB"
    }
}

/// Leaving Now's section, atop an app's downloads (its Downloaded shelf, its
/// Settings › Downloads): Leaving Now, dimmed while nothing's `coming`, its
/// note saying so; Stop while it's under way; its note under it
/// (`LeavingNow.note`), and the app's heading over it, if it gives one.
public struct LeavingNowSection: View {
    let leaving: LeavingNow
    let header: String?
    let app: String
    let coming: Bool
    let done: Int64
    let total: Int64
    let problem: String?

    /// `app`, the app's name; `coming`, whether anything asked for isn't
    /// here; `done` of `total`, the bytes coming that are here (0 of 0 if
    /// unknown); `problem`, why downloading last failed, if it did.
    public init(_ leaving: LeavingNow, header: String? = nil, app: String, coming: Bool, done: Int64 = 0, total: Int64 = 0, problem: String? = nil) {
        self.leaving = leaving
        self.header = header
        self.app = app
        self.coming = coming
        self.done = done
        self.total = total
        self.problem = problem
    }

    public var body: some View {
        Section {
            if leaving.isOn {
                Button("Stop", systemImage: "xmark.circle") { leaving.stop() }
            } else {
                Button("Leaving Now", systemImage: "figure.walk.departure") { leaving.start(coming: coming) }
                    .disabled(!coming)
                    // Dimmed, symbol and all, as a list's disabled button
                    // only loses its tint (measured in a simulator).
                    .foregroundStyle(coming ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            }
        } header: {
            if let header { Text(header) }
        } footer: {
            Text(leaving.note(app: app, coming: coming, done: done, total: total, problem: problem))
        }
    }
}
