#if os(macOS)
import CPhonotheque
import FerryKit
import Foundation

// The Help menu's topics, each a section of the guide (docs/guide.md), its
// title the section's heading and its anchor GitHub's for it, as the
// monorepo's tools/help-topics.zig checks (`zig build check`): one topic a
// line, as written here, the guide's path in `path:`.

extension HelpGuide {
    /// Phonotheque's guide, at the release the app was built from, else `main`.
    static var phonotheque: HelpGuide {
        HelpGuide(
            repository: URL(string: "https://github.com/idiomatic/Ferry")!,
            path: "phonotheque/docs/guide.md",
            revision: String(cString: pq_version().pointee.revision),
            tagPrefix: "phonotheque-v",
            storefront: URL(string: "https://github.com/idiomatic/Phonotheque")!
        )
    }
}

extension HelpTopic {
    static let phonotheque: [HelpTopic] = [
        HelpTopic("Phonotheque Help"),
        HelpTopic("Getting Started", anchor: "getting-started"),
        HelpTopic("Setting Up a Home Library", anchor: "setting-up-a-home-library"),
        HelpTopic("Adding Audiobooks", anchor: "adding-audiobooks"),
        HelpTopic("Naming Your Files and Folders", anchor: "naming-your-files-and-folders"),
        HelpTopic("Listening", anchor: "listening"),
        HelpTopic("Transcripts", anchor: "transcripts"),
        HelpTopic("Finding Chapters", anchor: "finding-chapters"),
        HelpTopic("Using Lists", anchor: "using-lists"),
        HelpTopic("Downloading", anchor: "downloading"),
        HelpTopic("Sharing with Others", anchor: "sharing-with-others"),
        HelpTopic("Keeping Devices in Sync", anchor: "keeping-devices-in-sync"),
        HelpTopic("Keyboard Shortcuts", anchor: "keyboard-shortcuts"),
        HelpTopic("Troubleshooting", anchor: "troubleshooting"),
    ]
}
#endif
