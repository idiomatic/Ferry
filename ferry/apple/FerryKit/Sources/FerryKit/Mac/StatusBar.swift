#if os(macOS)
import AppKit
import SwiftUI

// A window's status bar, as Finder's (View › Show Status Bar, ⌘/): fixed
// at the foot of the view it's given to, below it, never over it, under a
// hairline on the window's background; what it says at rest (counts)
// centered, what's running at its right with its progress, or what went
// wrong in the counts' place. It never fades or hides by itself: while
// shown, it's there, an empty strip when it says nothing, so nothing
// jumps. What it says is the app's (`StatusLine`).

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

/// The status bar, at the foot of the view it's given to (`statusBar(_:)`),
/// below it, so a scroll view above it ends, its scroller too, at its
/// hairline.
public struct StatusBar: View {
    let line: StatusLine

    /// Its height, its hairline included: 27 points below it, as Finder's.
    public static let height: CGFloat = 28
    /// Whether the library window's shows, as View › Show Status Bar sets
    /// it (`StatusBarCommand`), kept across launches.
    public static let shownKey = "showsStatusBar"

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
        VStack(spacing: 0) {
            Divider()
            // What's at rest (counts) centered and what runs at its right,
            // each whole, where both fit (what runs mirrored, unseen, at
            // its left, so the counts are the bar's middle); else what runs
            // alone, shortening only if it must, as it's what changes and
            // the counts can wait (a narrow column's bar); with nothing
            // running, what's at rest centered, shortened.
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
            .frame(height: Self.height - 1)
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }
}

extension View {
    /// A status bar saying `line` below this view, at its foot, the view
    /// left the rest of the height.
    public func statusBar(_ line: StatusLine) -> some View {
        VStack(spacing: 0) {
            self
            StatusBar(line)
        }
    }

    /// The library window's status bar, saying `line` below this view
    /// while View › Show Status Bar has it shown (`StatusBarCommand`).
    public func libraryStatusBar(_ line: StatusLine) -> some View {
        modifier(LibraryStatusBar(line: line))
    }
}

/// The library window's status bar, as View › Show Status Bar has it.
private struct LibraryStatusBar: ViewModifier {
    let line: StatusLine
    @AppStorage(StatusBar.shownKey) private var shown = true

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            content
            if shown { StatusBar(line) }
        }
    }
}

/// View › Show Status Bar or Hide Status Bar (⌘/), as Finder's: the
/// library window's status bar shown or hidden, on at first, kept across
/// launches (`StatusBar.shownKey`).
public struct StatusBarCommand: View {
    @AppStorage(StatusBar.shownKey) private var shown = true

    public init() {}

    public var body: some View {
        Button(shown ? "Hide Status Bar" : "Show Status Bar") { shown.toggle() }
            .keyboardShortcut("/")
    }
}
#endif
