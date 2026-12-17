#if os(macOS)
import AppKit
import OSLog
import SwiftUI

// The Help menu: a topic an item, each opening a section of the app's
// guide in the browser, then Release Notes and Report an Issue…, the
// storefront's. The Help menu's own search finds menu items, so topics
// are searchable by their titles.

/// A section of an app's guide, as its Help menu lists it: its title, the
/// guide's heading's, and its anchor, as GitHub makes one of the heading
/// (none for the guide's top).
public struct HelpTopic: Sendable, Hashable {
    public var title: String
    public var anchor: String?

    public init(_ title: String, anchor: String? = nil) {
        self.title = title
        self.anchor = anchor
    }
}

/// Where an app's guide is: a file in its repository on GitHub, read at the
/// release tag the app was built from, else at `main`, so a released app's
/// help is the guide as it was released; and its storefront, for releases
/// and issues.
public struct HelpGuide: Sendable {
    /// The repository holding the guide, "https://github.com/idiomatic/Hal".
    public var repository: URL
    /// The guide's path in it, "hal/docs/guide.md".
    public var path: String
    /// The branch or tag the guide's read at.
    public var ref: String
    /// The app's storefront, its repository on GitHub.
    public var storefront: URL

    /// `revision` is what the core was built from (`git describe` of the
    /// app's newest tag, `tagPrefix` and a version, "hal-v0.1", with
    /// "-3-ga9eea2d1b2c3" after it past the tag, "-dirty" if changed): the
    /// tag itself where it's a release's build, else `main`.
    public init(repository: URL, path: String, revision: String, tagPrefix: String, storefront: URL) {
        self.repository = repository
        self.path = path
        self.ref = Self.ref(revision: revision, tagPrefix: tagPrefix)
        self.storefront = storefront
    }

    /// The tag `revision` names, if it's exactly a release's (the prefix
    /// and a version of digits and dots), else `main`.
    static func ref(revision: String, tagPrefix: String) -> String {
        guard revision.hasPrefix(tagPrefix) else { return "main" }
        let version = revision.dropFirst(tagPrefix.count)
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        let numeric = !parts.isEmpty && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }
        return numeric ? revision : "main"
    }

    /// The topic's section of the guide, as GitHub shows it.
    public func url(_ topic: HelpTopic) -> URL {
        var url = repository.appending(path: "blob").appending(path: ref).appending(path: path)
        if let anchor = topic.anchor { url = URL(string: url.absoluteString + "#" + anchor) ?? url }
        return url
    }

    /// The storefront's releases, each with what changed.
    public var releaseNotes: URL { storefront.appending(path: "releases") }
    /// The storefront's new issue.
    public var newIssue: URL { storefront.appending(path: "issues/new") }
}

/// The Help menu, replacing the system's (`CommandGroup(replacing: .help)`):
/// each topic, in order, opening its section of the guide in the browser;
/// then Release Notes and Report an Issue…, the storefront's.
public struct HelpCommands: Commands {
    let guide: HelpGuide
    let topics: [HelpTopic]

    public init(guide: HelpGuide, topics: [HelpTopic]) {
        self.guide = guide
        self.topics = topics
    }

    public var body: some Commands {
        CommandGroup(replacing: .help) {
            ForEach(topics, id: \.self) { topic in
                Button(topic.title) { Self.open(guide.url(topic)) }
            }
            Divider()
            Button("Release Notes") { Self.open(guide.releaseNotes) }
            Button("Report an Issue…") { Self.open(guide.newIssue) }
        }
    }

    private static let log = Logger(subsystem: "FerryKit", category: "help")

    /// Opens `url` in the default browser, logging it, so a test can see
    /// which page an item opened.
    private static func open(_ url: URL) {
        log.notice("Opening \(url.absoluteString, privacy: .public)")
        NSWorkspace.shared.open(url)
    }
}
#endif
