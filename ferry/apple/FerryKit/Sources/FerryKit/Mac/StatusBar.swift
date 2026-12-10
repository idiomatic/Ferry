#if os(macOS)
import AppKit
import SwiftUI

// A window's status bar: along a scrolling view's foot, over it, faded
// before the widest scroll bar's column; what's running, with progress,
// else what it says at rest (counts), or what went wrong. It fades out a
// few seconds after it last changed, unless something running holds it or
// something stays wrong, or the pointer is near it; floating, so fading
// moves nothing. What it says is the app's (`StatusLine`).

/// What a status bar says.
public struct StatusLine: Equatable, Sendable {
    /// What it says at rest ("24 books"); "" for nothing.
    public var rest: String
    /// What went wrong, in place of `rest`, holding the bar shown.
    public var problem: String?
    /// What's running, at its right.
    public var activity: StatusActivity?

    public init(rest: String = "", problem: String? = nil, activity: StatusActivity? = nil) {
        self.rest = rest
        self.problem = problem
        self.activity = activity
    }

    /// Whether it says nothing, the bar hidden whatever else.
    public var isEmpty: Bool { rest.isEmpty && problem == nil && activity == nil }

    /// Whether it holds the bar shown, whatever the pointer: something
    /// wrong, or something running that holds it.
    public var holds: Bool { problem != nil || activity?.hold == .shown }

    /// What, as it changes, shows the bar afresh: what it says at rest,
    /// what went wrong, and whether it's held; not an activity's text or
    /// progress, so what's long and goes on by itself doesn't hold the
    /// bar up by moving.
    struct News: Equatable {
        let rest: String
        let problem: String?
        let holds: Bool
    }

    var news: News { News(rest: rest, problem: problem, holds: holds) }
}

/// What's running, as a status bar says it.
public struct StatusActivity: Equatable, Sendable {
    /// Whether it holds the bar shown while it runs.
    public enum Hold: Sendable {
        /// Shown while it runs: what was asked for, or is under way at
        /// once.
        case shown
        /// Shown as anything else changes or the pointer nears, not held
        /// up: what's long and goes on by itself (a sweep, downloads).
        case onHover
    }

    /// What it's doing, ending in an ellipsis ("Looking in 3 of 6
    /// sources…"); "" for its progress alone, beside what the bar says at
    /// rest.
    public var text: String
    /// How far, 0 to 1, as a bar; nil, a spinner, while there's nothing
    /// to measure.
    public var progress: Double?
    public var hold: Hold

    public init(_ text: String, progress: Double? = nil, hold: Hold = .shown) {
        self.text = text
        self.progress = progress.map { min(max($0, 0), 1) }
        self.hold = hold
    }
}

/// When a status bar shows: afresh as its news changes (`StatusLine.news`),
/// faded `delay` after, unless what it says holds it; one timer, none
/// while it's held or faded.
@MainActor
@Observable
public final class StatusFade {
    /// How long after it last changed the bar fades.
    public static let standardDelay: Duration = .seconds(3)

    /// Whether it's shown since it changed, not yet faded.
    public private(set) var fresh = true
    @ObservationIgnored private let delay: Duration
    /// A wait of a duration on the clock given, its deadline read at once
    /// (as the bar changes), the waiting done when it's called.
    @ObservationIgnored private let wait: (Duration) -> @Sendable () async throws -> Void
    /// The timer, if one runs; its tests await it.
    @ObservationIgnored private(set) var timer: Task<Void, Never>?

    /// Fading `delay` after it changes, by `clock` (the tests' own,
    /// stepped).
    public init<C: Clock<Duration>>(delay: Duration = StatusFade.standardDelay, clock: C = ContinuousClock()) {
        self.delay = delay
        wait = { duration in
            let deadline = clock.now.advanced(by: duration)
            return { try await clock.sleep(until: deadline, tolerance: nil) }
        }
    }

    /// What it says changed: shown afresh, and faded after the delay
    /// unless `line` holds it.
    public func changed(_ line: StatusLine) {
        timer?.cancel()
        timer = nil
        fresh = true
        guard !line.holds else { return }
        let waiting = wait(delay)
        timer = Task { [weak self] in
            try? await waiting()
            guard !Task.isCancelled else { return }
            self?.fresh = false
        }
    }

    /// Whether the bar shows: saying something, and fresh, held by
    /// `line`, or the pointer near.
    public func visible(_ line: StatusLine, hovering: Bool) -> Bool { !line.isEmpty && (fresh || line.holds || hovering) }
}

/// The status bar, over the foot of the view it's given to
/// (`statusBar(_:)`), whose scroll view leaves it `StatusBar.height` at its
/// foot (`contentMargins(.bottom, StatusBar.height, for: .scrollContent)`;
/// a `List`'s, `safeAreaPadding(.bottom, StatusBar.height)`, its scroller
/// ending above the bar, as a `List`'s content margin runs its knob, scrolled
/// to the end, past the view's foot).
public struct StatusBar: View {
    let line: StatusLine
    let hovering: Bool
    @State private var fade = StatusFade()

    /// Its height, the room a scroll view's content leaves it at its foot.
    public static let height: CGFloat = 30

    /// The widest scroll bar's column, which the bar fades out before, so
    /// a scroll bar, shown always or while scrolling, runs the view's
    /// height through it; and the fade's own width.
    private static let scroller = NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
    private static let fadeWidth: CGFloat = 24

    public init(_ line: StatusLine, hovering: Bool) {
        self.line = line
        self.hovering = hovering
    }

    /// A problem, else what's at rest; whole, or shortening to fit.
    @ViewBuilder private func leading(whole: Bool) -> some View {
        if let problem = line.problem {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
            Text(problem).lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(problem)
                .fixedSize(horizontal: whole, vertical: false)
        } else if !line.rest.isEmpty {
            Text(line.rest).lineLimit(1).help(line.rest)
                .fixedSize(horizontal: whole, vertical: false)
        }
    }

    /// What runs: its words (whole, or shortening to fit) and its progress.
    @ViewBuilder private func running(whole: Bool) -> some View {
        if let activity = line.activity {
            if !activity.text.isEmpty {
                Text(activity.text)
                    .lineLimit(1)
                    .monospacedDigit()
                    .layoutPriority(1)
                    .help(activity.text)
                    .fixedSize(horizontal: whole, vertical: false)
            }
            if let p = activity.progress {
                ProgressView(value: p)
                    .progressViewStyle(.linear)
                    .frame(minWidth: whole ? 100 : 40, maxWidth: 100)
            } else {
                ProgressView().controlSize(.small)
            }
        }
    }

    public var body: some View {
        let visible = fade.visible(line, hovering: hovering)
        VStack(spacing: 0) {
            Color.clear.frame(height: 1)
            // What's at rest (counts) and what runs, each whole, where both
            // fit; else what runs alone, shortening only if it must, as
            // it's what changes and the counts can wait (a narrow column's
            // bar).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    leading(whole: true)
                    Spacer(minLength: 12)
                    running(whole: true)
                }
                HStack(spacing: 8) {
                    if line.problem != nil || line.activity == nil { leading(whole: false) }
                    Spacer(minLength: 12)
                    running(whole: false)
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            // What it says ends before the fade, whole.
            .padding(.trailing, Self.fadeWidth + Self.scroller)
            .frame(height: Self.height - 1)
        }
        // Its divider and background alone fade out.
        .background {
            VStack(spacing: 0) {
                Divider()
                Rectangle().fill(.bar)
            }
            .mask {
                HStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: Self.fadeWidth)
                    Color.clear.frame(width: Self.scroller)
                }
            }
        }
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
        .animation(.easeInOut(duration: 0.6), value: visible)
        // Shown afresh whenever its news changes, then faded after a while.
        .onChange(of: line.news, initial: true) { fade.changed(line) }
    }
}

extension View {
    /// A status bar saying `line` over this view's foot, to its edges,
    /// brought back as the pointer nears it; this view's scroll view
    /// leaves it room (`StatusBar.height`) at its content's foot.
    public func statusBar(_ line: StatusLine) -> some View {
        modifier(StatusBarHost(line: line))
    }
}

/// Where the pointer is over the view under the bar, so nearing it brings
/// a faded bar back.
private struct StatusBarHost: ViewModifier {
    let line: StatusLine
    @State private var height: CGFloat = 0
    @State private var near = false

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) { StatusBar(line, hovering: near) }
            .onContinuousHover { phase in
                let now = if case .active(let point) = phase { point.y > height - StatusBar.height * 1.5 } else { false }
                if now != near { near = now }
            }
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { _, h in height = h }
    }
}
#endif
