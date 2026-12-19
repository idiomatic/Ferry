import SwiftUI

// Settings' confirmations, alike on every platform: each says what the
// action does, as it's hard to undo.

/// Leaving the library from Settings, once confirmed: ending it, if no one
/// else is in it.
@MainActor @Observable
public final class Leaving {
    public var confirming = false
    public private(set) var underWay = false
    /// Why it couldn't, if it couldn't.
    public private(set) var problem: String?

    public init() {}

    /// Asks first, as it's hard to undo.
    public func ask() { confirming = true }

    /// Leaves by `leave` (`LibraryModel.leave`), then calls `left` if it
    /// did.
    fileprivate func start(_ leave: @escaping () async -> String?, then left: @escaping () -> Void) {
        underWay = true
        problem = nil
        Task {
            problem = await leave()
            underWay = false
            if problem == nil { left() }
        }
    }
}

extension View {
    /// Asks before leaving `library`, as `leaving` asks; `left` once it has.
    public func confirmsLeaving(_ leaving: Leaving, _ library: some LibraryModel, then left: @escaping () -> Void = {}) -> some View {
        modifier(ConfirmsLeaving(leaving: leaving, library: library, left: left))
    }

    /// Asks before removing someone: they come back only by joining again,
    /// as someone new.
    public func confirmsRemoving(member: Binding<Member?>, _ library: some LibraryModel) -> some View {
        modifier(ConfirmsRemovingMember(removing: member, library: library))
    }

    /// Asks before removing one of your devices: it comes back only by
    /// joining again.
    public func confirmsRemoving(device: Binding<Device?>, _ library: some LibraryModel) -> some View {
        modifier(ConfirmsRemovingDevice(removing: device, library: library))
    }
}

private struct ConfirmsRemovingDevice<Library: LibraryModel>: ViewModifier {
    @Binding var removing: Device?
    let library: Library

    func body(content: Content) -> some View {
        content.confirmationDialog(
            "Remove \(removing?.shownName ?? "It")?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible,
            presenting: removing
        ) { device in
            Button("Remove", role: .destructive) { withAnimation { library.removeDevice(device.id) } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("It leaves the library the next time it catches up, and what it changes from then on is refused. To come back, it joins again by a code from one of your devices.")
        }
    }
}

private struct ConfirmsLeaving<Library: LibraryModel>: ViewModifier {
    @Bindable var leaving: Leaving
    let library: Library
    let left: () -> Void

    /// No one else in the library, nor another device of yours: leaving ends it.
    private var alone: Bool { library.members.count == 1 && library.otherDevices == 0 }

    func body(content: Content) -> some View {
        content.alert(alone ? "End This Library?" : "Leave This Library?", isPresented: $leaving.confirming) {
            Button(alone ? "Leave and End It" : "Leave", role: .destructive) {
                leaving.start(library.leave, then: left)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(alone
                ? "No one else is in this library, so once this \(ThisDevice.kind) leaves, it's gone for good. Its \(library.words.items) stay where they are."
                : "This \(ThisDevice.kind) leaves the library, and your other devices no longer list it. To come back, join again.")
        }
    }
}

private struct ConfirmsRemovingMember<Library: LibraryModel>: ViewModifier {
    @Binding var removing: Member?
    let library: Library

    func body(content: Content) -> some View {
        content.confirmationDialog(
            // "Remove Unnamed?" reads as a command to unname; one without
            // a name is "This Person", as a sentence calls them.
            removing?.name.map { "Remove \($0)?" } ?? "Remove This Person?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible,
            presenting: removing
        ) { member in
            Button("Remove", role: .destructive) { library.removeMember(member.id) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("They and their devices leave the library, and what they change from then on is refused. To come back, they join again as someone new; their \(library.words.own) don't come back with them.")
        }
    }
}
