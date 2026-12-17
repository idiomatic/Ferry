#if os(macOS)
import Foundation
import Testing
@testable import FerryKit

private func guide(_ revision: String) -> HelpGuide {
    HelpGuide(repository: URL(string: "https://github.com/idiomatic/Monorepo")!, path: "hal/docs/guide.md", revision: revision, tagPrefix: "hal-v", storefront: URL(string: "https://github.com/idiomatic/Hal")!)
}

@Test func helpReadsAReleasesGuideAtItsTag() {
    #expect(guide("hal-v0.1").ref == "hal-v0.1")
    #expect(guide("hal-v1.2.3").ref == "hal-v1.2.3")
}

@Test func helpReadsAnyOtherBuildsGuideAtMain() {
    for revision in ["hal-v0.1-3-ga9eea2d1b2c3", "hal-v0.1-dirty", "a9eea2d1b2c3", "unknown", "skynet-v0.1", "hal-v", "hal-v0..1", "hal-v0.1."] {
        #expect(guide(revision).ref == "main", "\(revision)")
    }
}

@Test func helpsTopicsAreTheGuidesSections() {
    let g = guide("hal-v0.1")
    #expect(g.url(HelpTopic("Hal Help")).absoluteString == "https://github.com/idiomatic/Monorepo/blob/hal-v0.1/hal/docs/guide.md")
    #expect(g.url(HelpTopic("Getting Started", anchor: "getting-started")).absoluteString == "https://github.com/idiomatic/Monorepo/blob/hal-v0.1/hal/docs/guide.md#getting-started")
    #expect(guide("unknown").url(HelpTopic("Getting Started", anchor: "getting-started")).absoluteString == "https://github.com/idiomatic/Monorepo/blob/main/hal/docs/guide.md#getting-started")
}

@Test func helpsStorefrontPages() {
    let g = guide("hal-v0.1")
    #expect(g.releaseNotes.absoluteString == "https://github.com/idiomatic/Hal/releases")
    #expect(g.newIssue.absoluteString == "https://github.com/idiomatic/Hal/issues/new")
}
#endif
