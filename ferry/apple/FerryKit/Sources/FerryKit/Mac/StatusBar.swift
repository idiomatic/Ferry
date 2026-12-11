#if os(macOS)
import AppKit
import SwiftUI

// A library window's status bar, as Finder's (View › Show Status Bar,
// ⌘/): fixed at the foot of the view it's given to, the view's content
// scrolling beneath it, as Finder's list does, under the system's hard
// scroll edge (macOS 26's), its scroller ending above it; what it says at
// rest (counts) centered, what's running at its right with its progress,
// or what went wrong in the counts' place. Hidden until the person shows
// it; while shown, it never fades or hides by itself, an empty strip when
// it says nothing, so nothing jumps. What it says is the app's
// (`StatusLine`).

/// What a status bar says.
public struct StatusLine: Equatable, Sendable {
    /// What it says at rest ("24 books"); "" for nothing.
    public var rest: String
    /// What went wrong, in place of `rest`.
    public var problem: String?
    /// What's running, at its right.
    public var activity: StatusActivity?

    public init(rest: String = "", problem: String? = nil, activity: StatusActivity? = nil) {
        self.rest = rest
        self.problem = problem
        self.activity = activity
    }
}

/// What's running, as a status bar says it.
public struct StatusActivity: Equatable, Sendable {
    /// What it's doing, ending in an ellipsis ("Looking in 3 of 6
    /// sources…"); "" for its progress alone, beside what the bar says at
    /// rest.
    public var text: String
    /// How far, 0 to 1, as a bar; nil, a spinner, while there's nothing
    /// to measure.
    public var progress: Double?

    public init(_ text: String, progress: Double? = nil) {
        self.text = text
        self.progress = progress.map { min(max($0, 0), 1) }
    }
}

/// The status bar, at the foot of the view it's given to
/// (`libraryStatusBar(_:)`), over its content, which scrolls beneath it.
public struct StatusBar: View {
    let line: StatusLine

    /// Its height, from its hairline to the window's foot, as Finder's.
    public static let height: CGFloat = 28
    /// Whether the library window's shows, as View › Show Status Bar sets
    /// it (`StatusBarCommand`), kept across launches.
    public static let shownKey = "showsStatusBar"
    /// Whether it shows before the person's said: no, as Finder's.
    public static let shownAtFirst = false

    public init(_ line: StatusLine) {
        self.line = line
    }

    /// A problem, else what's at rest; whole, or shortening to fit.
    @ViewBuilder private func leading(whole: Bool) -> some View {
        if let problem = line.problem {
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                Text(problem).lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(problem)
                    .fixedSize(horizontal: whole, vertical: false)
            }
        } else if !line.rest.isEmpty {
            Text(line.rest).lineLimit(1).help(line.rest)
                .fixedSize(horizontal: whole, vertical: false)
        }
    }

    /// What runs: its words (whole, or shortening to fit) and its progress.
    @ViewBuilder private func running(whole: Bool) -> some View {
        if let activity = line.activity {
            HStack(spacing: 8) {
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
                        .controlSize(.small)
                        .frame(minWidth: whole ? 100 : 40, maxWidth: 100)
                } else {
                    ProgressView().controlSize(.mini)
                }
            }
        }
    }

    public var body: some View {
        // What's at rest (counts) centered and what runs at its right,
        // each whole, where both fit (what runs mirrored, unseen, at its
        // left, so the counts are the bar's middle); else what runs alone,
        // shortening only if it must, as it's what changes and the counts
        // can wait (a narrow column's bar); with nothing running, what's at
        // rest centered, shortened.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                running(whole: true).hidden()
                Spacer(minLength: 12)
                leading(whole: true)
                Spacer(minLength: 12)
                running(whole: true)
            }
            HStack(spacing: 8) {
                if line.activity == nil {
                    leading(whole: false)
                } else {
                    if line.problem != nil { leading(whole: false) }
                    Spacer(minLength: 12)
                    running(whole: false)
                }
            }
        }
        .font(.system(size: NSFont.smallSystemFontSize))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
    }
}

extension View {
    /// The library window's status bar, saying `line` at this view's foot,
    /// its content scrolling beneath it, while View › Show Status Bar has
    /// it shown (`StatusBarCommand`).
    public func libraryStatusBar(_ line: StatusLine) -> some View {
        modifier(LibraryStatusBar(line: line))
    }
}

/// The library window's status bar, as View › Show Status Bar has it.
private struct LibraryStatusBar: ViewModifier {
    let line: StatusLine
    @AppStorage(StatusBar.shownKey) private var shown = StatusBar.shownAtFirst

    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            // A bar of the safe area, as Finder's: the scroll view's
            // content and scroller kept clear of it at its end, its
            // content scrolling beneath it under the system's hard edge
            // (a dividing line, the content faint behind the bar's
            // ground), which it draws for the bar, so the bar has none of
            // its own.
            content
                .scrollEdgeEffectStyle(.hard, for: .bottom)
                .safeAreaBar(edge: .bottom, spacing: 0) {
                    if shown { StatusBar(line).frame(height: StatusBar.height) }
                }
        } else {
            // Before macOS 26, no scroll edge effect: the bar's own
            // hairline and the bar material.
            content.safeAreaInset(edge: .bottom, spacing: 0) {
                if shown {
                    VStack(spacing: 0) {
                        Divider()
                        StatusBar(line).frame(height: StatusBar.height - 1)
                    }
                    .background(.bar)
                }
            }
        }
    }
}

/// View › Show Status Bar or Hide Status Bar (⌘/), as Finder's: the
/// library window's status bar shown or hidden, hidden at first, kept
/// across launches (`StatusBar.shownKey`).
public struct StatusBarCommand: View {
    @AppStorage(StatusBar.shownKey) private var shown = StatusBar.shownAtFirst

    public init() {}

    public var body: some View {
        Button(shown ? "Hide Status Bar" : "Show Status Bar") { shown.toggle() }
            .keyboardShortcut("/")
    }
}
#endif
