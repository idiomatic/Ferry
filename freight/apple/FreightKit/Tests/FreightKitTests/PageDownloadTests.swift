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
    // Pressing it cancels, as its help says.
    #expect(DownloadFace(.coming(progress: 0, here: 0)).help() == "Waiting to Download (click to cancel)")
    #expect(DownloadFace(.coming(progress: 0, here: 0)).acts)

    // Coming: a ring filling, its percent VoiceOver's alone.
    #expect(DownloadFace(.coming(progress: 0.4, here: 400)) == .downloading(0.4))
    #expect(DownloadFace(.coming(progress: 1.5, here: 400)) == .downloading(1))
    #expect(DownloadFace(.coming(progress: 0.4, here: 400)).help() == "Stop Downloading")
    #expect(DownloadFace(.coming(progress: 0.4, here: 400)).accessibilityLabel() == "Downloading, \(0.4.formatted(.percent.precision(.fractionLength(0))))")

    #expect(DownloadFace(.held) == .downloaded)
    #expect(DownloadFace(.held).symbol == "arrow.down.circle.fill")
    // Here: pressing it offers deleting it.
    #expect(DownloadFace(.held).help() == "Downloaded (click to delete)")
    #expect(DownloadFace(.held).accessibilityLabel() == "Downloaded")
    #expect(DownloadFace(.held).acts)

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

#if os(macOS)
// A download control's menu on the Mac: its choices, then its actions,
// then its note, each group after a divider; a lone action alone; each
// item running what it says.
@MainActor @Test func aDownloadMenuGroupsChoicesActionsAndNote() {
    var ran: [String] = []
    let (menu, chosen) = DownloadMenu.make([
        DownloadOption("Nothing", chosen: false) { ran.append("Nothing") },
        DownloadOption("Next 3 — 338 KB", chosen: true) { ran.append("Next 3") },
    ], actions: [DownloadAction("Delete Season's Downloads…") { ran.append("Delete") }], note: "Available — 3 GB")
    #expect(menu.items.map { $0.isSeparatorItem ? "—" : $0.title } == ["Nothing", "Next 3 — 338 KB", "—", "Delete Season's Downloads…", "—", "Available — 3 GB"])
    #expect(chosen?.title == "Next 3 — 338 KB")
    #expect(menu.items[3].isEnabled)
    #expect(!menu.items[5].isEnabled)
    DownloadMenu.Target.shared.choose(menu.items[3])
    #expect(ran == ["Delete"])

    let (lone, none) = DownloadMenu.make([], actions: [DownloadAction("Delete Only Copy…") { ran.append("Only") }], note: nil)
    #expect(lone.items.map(\.title) == ["Delete Only Copy…"])
    #expect(none == nil)
    DownloadMenu.Target.shared.choose(lone.items[0])
    #expect(ran == ["Delete", "Only"])
}
#endif
