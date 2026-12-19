import Foundation
import Testing
@testable import FerryKit

@Test func waitsSoonUntilADeviceIsReached() {
    var first = FirstSync(waiting: true)
    #expect(first.interval == FirstSync.soon)
    first.synced([])
    #expect(first.waiting && first.problem == .noneFound)
    #expect(first.interval == FirstSync.soon)
    first.synced([.init(device: "hal", failure: "it couldn't be reached")])
    #expect(first.problem == .failed(device: "hal", reason: "it couldn't be reached"))
    first.synced([.init(device: "hal", failure: "it couldn't be reached"), .init(device: "perihelion", failure: nil)])
    #expect(!first.waiting && first.problem == nil)
    #expect(first.interval == FirstSync.usual)
}

@Test func aLibraryNotJustJoinedSyncsEachMinute() {
    var first = FirstSync(waiting: false)
    first.synced([])
    #expect(!first.waiting && first.problem == nil)
    #expect(first.interval == FirstSync.usual)
}

@Test func keepsWhichLibrariesWaitByID() throws {
    let name = "FirstSyncTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let store = FirstSync.Store(defaults)
    #expect(!store.waiting("a0ca"))
    store.set("a0ca", waiting: true)
    store.set("e9dd", waiting: true)
    #expect(store.waiting("a0ca") && store.waiting("e9dd"))
    store.set("a0ca", waiting: false)
    #expect(!store.waiting("a0ca") && store.waiting("e9dd"))
    store.set("e9dd", waiting: false)
    #expect(defaults.object(forKey: FirstSync.Store.key) == nil)
}

@Test func saysWhyNoDeviceWasReached() {
    #expect(GettingLibrary.description(nil, app: "Hal", kind: "iPad").hasPrefix("From another device in it"))
    #expect(GettingLibrary.description(.noneFound, app: "Hal", kind: "iPad") == "No other device in the library was found on this network yet. Open Hal on one that's in it, on the same network as this iPad.")
    #expect(GettingLibrary.description(.failed(device: "perihelion", reason: "it couldn't be reached"), app: "Hal", kind: "iPad") == "Couldn't get the library from perihelion: it couldn't be reached. This iPad keeps trying.")
    // Then, with what it kept from before, that it comes over.
    #expect(GettingLibrary.description(.noneFound, app: "Hal", kind: "iPad", bringing: true).hasSuffix("this iPad. Then your lists, marks, and places from before come over."))
    #expect(EarlierLibraryNote.text(kind: "iPad").hasPrefix("This iPad kept your lists"))
}
