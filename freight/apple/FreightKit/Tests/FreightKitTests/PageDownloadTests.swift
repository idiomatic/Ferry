import FerryKit
import Testing
@testable import FreightKit

// A page's download control's face, by its status: its symbol or ring,
// what its help says, what VoiceOver says, and whether pressing it acts.
@MainActor @Test func aDownloadsFaceSaysItsState() {
    #expect(DownloadFace(.available) == .download)
    #expect(DownloadFace(.available).symbol == "arrow.down.circle")
    #expect(DownloadFace(.available).help() == "Download")
    #expect(DownloadFace(.available).help(name: "Director's Cut") == "Download Director's Cut")
    #expect(DownloadFace(.available).acts)

    // Nothing come yet: waiting, a spinning ring.
    #expect(DownloadFace(.coming(progress: 0, here: nil)) == .waiting)
    #expect(DownloadFace(.coming(progress: 0, here: 0)) == .waiting)
    #expect(DownloadFace(.coming(progress: 0, here: 0)).symbol == nil)
    #expect(DownloadFace(.coming(progress: 0, here: 0)).accessibilityLabel() == "Waiting to Download")
    #expect(DownloadFace(.coming(progress: 0, here: 0)).acts)

    // Coming: a ring filling, its percent VoiceOver's alone.
    #expect(DownloadFace(.coming(progress: 0.4, here: 400)) == .downloading(0.4))
    #expect(DownloadFace(.coming(progress: 1.5, here: 400)) == .downloading(1))
    #expect(DownloadFace(.coming(progress: 0.4, here: 400)).help() == "Stop Downloading")
    #expect(DownloadFace(.coming(progress: 0.4, here: 400)).accessibilityLabel() == "Downloading, \(0.4.formatted(.percent.precision(.fractionLength(0))))")

    #expect(DownloadFace(.held) == .downloaded)
    #expect(DownloadFace(.held).symbol == "arrow.down.circle.fill")
    #expect(DownloadFace(.held).help() == "Downloaded")
    #expect(!DownloadFace(.held).acts)

    #expect(DownloadFace(.onDisk).symbol == "arrow.down.circle")
    #expect(DownloadFace(.onDisk).help().hasPrefix("Already on this "))
    #expect(!DownloadFace(.onDisk).acts)
}

// A chooser's face says where it is, whatever pressing it does (open its
// choices), VoiceOver adding how far it's come.
@MainActor @Test func aChoosersFaceSaysWhereItIs() {
    #expect(DownloadFace(.available).state == "Not Downloaded")
    #expect(DownloadFace(.available).chooserLabel == "Not Downloaded")
    #expect(DownloadFace(.coming(progress: 0, here: nil)).chooserLabel == "Waiting to Download")
    #expect(DownloadFace(.coming(progress: 0.4, here: 400)).state == "Downloading")
    #expect(DownloadFace(.coming(progress: 0.4, here: 400)).chooserLabel == "Downloading, \(0.4.formatted(.percent.precision(.fractionLength(0))))")
    #expect(DownloadFace(.held).chooserLabel == "Downloaded")
    #expect(DownloadFace(.onDisk).state.hasPrefix("Already on this "))
}

// A shelf's coming cover's status, by bytes: waiting till any's here,
// then filling; only a coming one dims.
@MainActor @Test func aComingCoversStatusIsByBytes() {
    #expect(DownloadFace(.coming(size: 1000, here: 0)) == .waiting)
    #expect(DownloadFace(.coming(size: 1000, here: 250)) == .downloading(0.25))
    #expect(DownloadFace(.coming(size: 1000, here: 2000)) == .downloading(1))
    #expect(DownloadFace(.coming(size: 0, here: 0)) == .waiting)
    #expect(DownloadStatus.coming(size: 1000, here: 0).isComing)
    #expect(!DownloadStatus.held.isComing)
    #expect(!DownloadStatus.available.isComing)
}
