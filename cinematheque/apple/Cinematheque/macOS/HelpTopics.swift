#if os(macOS)
import CCinematheque
import FerryKit
import Foundation

// The Help menu's topics, each a section of the guide (docs/guide.md), its
// title the section's heading and its anchor GitHub's for it, as the
// monorepo's tools/help-topics.zig checks (`zig build check`): one topic a
// line, as written here, the guide's path in `path:`.

extension HelpGuide {
    /// Cinematheque's guide, at the release the app was built from, else `main`.
    static var cinematheque: HelpGuide {
        HelpGuide(
            repository: URL(string: "https://github.com/idiomatic/Ferry")!,
            path: "cinematheque/docs/guide.md",
            revision: String(cString: cq_version().pointee.revision),
            tagPrefix: "cinematheque-v",
            storefront: URL(string: "https://github.com/idiomatic/Cinematheque")!
        )
    }
}

extension HelpTopic {
    static let cinematheque: [HelpTopic] = [
        HelpTopic("Cinematheque Help"),
        HelpTopic("Getting Started", anchor: "getting-started"),
        HelpTopic("Setting Up a Home Library", anchor: "setting-up-a-home-library"),
        HelpTopic("Adding Videos", anchor: "adding-videos"),
        HelpTopic("Naming Your Files and Folders", anchor: "naming-your-files-and-folders"),
        HelpTopic("Quality", anchor: "quality"),
        HelpTopic("Refreshing the Library", anchor: "refreshing-the-library"),
        HelpTopic("Searching", anchor: "searching"),
        HelpTopic("Using Lists", anchor: "using-lists"),
        HelpTopic("Watching", anchor: "watching"),
        HelpTopic("Downloading", anchor: "downloading"),
        HelpTopic("Sharing with Others", anchor: "sharing-with-others"),
        HelpTopic("Keeping Devices in Sync", anchor: "keeping-devices-in-sync"),
        HelpTopic("Watching in a Browser", anchor: "watching-in-a-browser"),
        HelpTopic("Keyboard Shortcuts", anchor: "keyboard-shortcuts"),
        HelpTopic("Troubleshooting", anchor: "troubleshooting"),
    ]
}
#endif
