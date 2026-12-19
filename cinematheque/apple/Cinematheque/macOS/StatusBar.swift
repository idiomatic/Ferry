#if os(macOS)
import FerryKit
import SwiftUI

/// What went wrong, along the bottom of a window: what an action just came
/// to, briefly (`Library.said`), else what stays wrong until its kind next
/// succeeds (`Library.problem`); modeless, never an alert, nothing to
/// dismiss. A source's failure is its row's. Shown in one window at a
/// time: this one while it's key, the browser's status bar otherwise.
struct ProblemBar: View {
    @Environment(Library.self) private var library
    @Environment(\.controlActiveState) private var state

    var body: some View {
        if state == .key, let problem = library.said ?? library.problem {
            VStack(spacing: 0) {
                Divider()
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                    Text(problem)
                        .lineLimit(2)
                        .textSelection(.enabled)
                        .help(library.said == nil ? library.problemHelp ?? problem : problem)
                    Spacer()
                }
                .font(.callout)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .background(.bar)
        }
    }
}

extension StatusLine {
    /// The library window's status bar, below the grid (FerryKit's
    /// `StatusBar`): the shelf's counts, what a long operation is doing and
    /// how far it has come, or what went wrong (as `ProblemBar` says it,
    /// unless another of the app's windows is key, Settings, which shows it
    /// itself, so it's shown once).
    @MainActor static func library(_ library: Library, counts: String, state: ControlActiveState) -> StatusLine {
        let problem = state == .active ? nil : library.said ?? library.problem
        // The whole of the problem, where it's said short.
        let help = library.said == nil ? library.problemHelp : nil
        var activity: StatusActivity?
        // What runs, else the sweep of episodes beside it.
        if let what = library.activity {
            activity = StatusActivity(describe(what, library.steps), progress: fraction(library.steps))
        } else if let steps = library.episodeSteps {
            activity = StatusActivity(describe("Getting episode details", steps), progress: fraction(steps))
        }
        return StatusLine(rest: counts, problem: problem, problemHelp: help, activity: activity)
    }

    /// How far, as a bar; nil, a spinner, while there's nothing to count.
    private static func fraction(_ p: Library.Steps?) -> Double? {
        guard let p, p.total > 0 else { return nil }
        return Double(min(p.done, p.total)) / Double(p.total)
    }

    /// "Looking in 3 of 6 sources", "Finding covers for 1,200 of 5,000" (covers and
    /// details found), or what's running ("Looking for new videos").
    static func describe(_ activity: String, _ p: Library.Steps?) -> String {
        guard let p else { return activity + "…" }
        let phase = p.phase
        let done = min(p.done + (phase == .describing ? 0 : 1), p.total).formatted()
        let total = p.total.formatted()
        return switch phase {
        case .crawling: "Looking in \(done) of \(total) \(p.total == 1 ? "source" : "sources")…"
        case .describing: p.total == 0 ? "Finding covers…" : "Finding covers for \(p.done.formatted()) of \(total)…"
        case .episodes: "Getting details of \(p.done.formatted()) of \(total) episodes…"
        // Catching up, as a refresh does first, says only what it's for.
        case .syncing: activity + "…"
        case .carrying: "Bringing over your lists and places…"
        }
    }
}
#endif
