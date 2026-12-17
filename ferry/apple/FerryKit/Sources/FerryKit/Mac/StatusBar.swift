#if os(macOS)
import AppKit
import SwiftUI

// A window's status bar, as Finder's (View › Show Status Bar, ⌘/, acting
// on the key window): fixed at the foot of the view it's given to, below
// it, never over it, under a hairline on the window's background; what it
// says at rest (counts) centered, what's running at its right with its
// progress, or what went wrong in the counts' place. Hidden until the
// person shows it, sliding up from the window's foot; while shown, it
// never fades or hides by itself, an empty strip when it says nothing, so
// nothing jumps. What it says is the app's (`StatusLine`).

/// What a status bar says.
public struct StatusLine: Equatable, Sendable {
    /// What it says at rest ("24 books"); "" for nothing.
    public var rest: String
    /// What went wrong, in place of `rest`.
    public var problem: String?
    /// The whole of it, as its help, where `problem` says it short; nil,
    /// `problem` itself.
    public var problemHelp: String?
    /// What's running, at its right.
    public var activity: StatusActivity?

    public init(rest: String = "", problem: String? = nil, problemHelp: String? = nil, activity: StatusActivity? = nil) {
        self.rest = rest
        self.problem = problem
        self.problemHelp = problemHelp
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
/// (`statusBar(_:shown:)`), below it, so a scroll view above it ends, its
/// scroller too, at its hairline.
public struct StatusBar: View {
    let line: StatusLine

    /// Its height, its hairline included: 27 points below it, as Finder's.
    public static let height: CGFloat = 28
    /// Whether the library window's shows, as View › Show Status Bar sets
    /// it (`StatusBarCommand`), kept across launches.
    public static let shownKey = "showsStatusBar"
    /// Whether one shows before the person's said: no, as Finder's.
    public static let shownAtFirst = false
    /// How it slides in or out as it's shown or hidden.
    public static let slide = Animation.easeInOut(duration: 0.2)

    public init(_ line: StatusLine) {
        self.line = line
    }

    /// A problem, else what's at rest; whole, or shortening to fit.
    @ViewBuilder private func leading(whole: Bool) -> some View {
        if let problem = line.problem {
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                Text(problem).lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(line.problemHelp ?? problem)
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

/// A window's status bar, as View › Show Status Bar (`StatusBarCommand`)
/// finds it in the key window: whether it shows, and why it can't now,
/// if it can't.
public struct StatusBarToggle {
    /// Whether it shows.
    public var shown: Binding<Bool>
    /// Why there's none to show or hide now (the menu item disabled, this
    /// its help); nil while there is.
    public var unavailable: String?

    public init(shown: Binding<Bool>, unavailable: String? = nil) {
        self.shown = shown
        self.unavailable = unavailable
    }
}

extension FocusedValues {
    /// The key window's status bar, for View › Show Status Bar.
    @Entry public var statusBar: StatusBarToggle?
}

extension View {
    /// A status bar saying `line` below this view, at its foot, while
    /// `shown`, the view left the rest of the height; shown or hidden, it
    /// slides up from the foot or down past it, the view shrinking or
    /// growing in step (`StatusBar.slide`).
    public func statusBar(_ line: StatusLine, shown: Bool) -> some View {
        VStack(spacing: 0) {
            self
            if shown {
                StatusBar(line).transition(.move(edge: .bottom))
            }
        }
        // Scoped to the bar's state, not withAnimation's whole update, so
        // nothing else animates with it (a window resized by its least
        // size changing, which AppKit refuses during a live resize).
        .animation(StatusBar.slide, value: shown)
    }

    /// This window's status bar, as View › Show Status Bar finds it while
    /// the window's key: `shown`, or, with a reason, none to toggle now; a
    /// SwiftUI scene's window's alone (`StatusBarCommand`'s `appKitWindow`
    /// for AppKit's).
    public func statusBarToggle(_ shown: Binding<Bool>, unavailable: String? = nil) -> some View {
        focusedSceneValue(\.statusBar, StatusBarToggle(shown: shown, unavailable: unavailable))
    }

    /// The library window's status bar, saying `line` below this view
    /// while View › Show Status Bar has it shown, kept across launches
    /// (`StatusBar.shownKey`).
    public func libraryStatusBar(_ line: StatusLine) -> some View {
        modifier(LibraryStatusBar(line: line))
    }
}

/// The library window's status bar, as View › Show Status Bar has it.
private struct LibraryStatusBar: ViewModifier {
    let line: StatusLine
    @AppStorage(StatusBar.shownKey) private var shown = StatusBar.shownAtFirst

    func body(content: Content) -> some View {
        content
            .statusBar(line, shown: shown)
            .statusBarToggle($shown)
    }
}

/// View › Show Status Bar or Hide Status Bar (⌘/), as Finder's: the key
/// window's status bar shown or hidden (`statusBarToggle`); disabled with
/// none to toggle (no such window key, or one saying why it has none now).
public struct StatusBarCommand: View {
    @FocusedValue(\.statusBar) private var focused
    let appKitWindow: StatusBarToggle?

    /// `appKitWindow`, the bar of the key window while it's AppKit's own
    /// (a window hosting SwiftUI in an `NSHostingView`), whose focused
    /// values never reach the menu bar, as only a SwiftUI scene's do.
    public init(appKitWindow: StatusBarToggle? = nil) {
        self.appKitWindow = appKitWindow
    }

    public var body: some View {
        let bar = appKitWindow ?? focused
        let shown = bar?.unavailable == nil && bar?.shown.wrappedValue == true
        Button(shown ? "Hide Status Bar" : "Show Status Bar") { bar?.shown.wrappedValue.toggle() }
            .keyboardShortcut("/")
            .disabled(bar == nil || bar?.unavailable != nil)
            .help(bar?.unavailable ?? "")
    }
}
#endif
