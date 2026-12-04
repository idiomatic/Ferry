// Downloads by list: a list's Download All and Delete Downloads (in its
// menu where each has something to do, as a context menu hides what it
// can't do), deleting the only copies of books confirmed by an alert, as
// what's lost can't be had again; and Downloaded's New List from
// Downloads, a list of what this device keeps, so it outlives the app's
// deletion.

import FerryKit
import SwiftUI

/// A list's books in the library, and what downloading them would do.
@MainActor
struct ListDownloads {
    let books: [Book]

    init(_ list: UserList, _ model: Model) {
        books = model.books.filter { list.books.contains($0.key) }
    }

    /// Those not wanted already, nor on this device's own disks already.
    var toGet: [Book] { books.filter { $0.download == .none && !$0.onDisk } }
    /// Those wanted, coming or here.
    var toDelete: [Book] { books.filter { $0.download != .none } }
    /// Those whose download is the only copy anywhere.
    var onlyCopies: [Book] { toDelete.filter(\.onlyCopy) }

    /// Whether Download All or Delete Downloads has anything to do.
    var acts: Bool { !toGet.isEmpty || !toDelete.isEmpty }

    /// What deleting them loses: those only this device holds, named.
    var loss: String {
        let only = onlyCopies
        guard let first = only.first else { return "" }
        let names = only.count == 1 ? "\(first.name) is" : only.count == 2 ? "\(first.name) and \(only[1].name) are" : "\(first.name) and \(only.count - 1) others are"
        return "\(names) only on this \(ThisDevice.kind): deleting the downloads loses \(only.count == 1 ? "it" : "them") for good. Those coming stop."
    }
}

/// A list's Download All and Delete Downloads, for its menu.
struct ListDownloadsItems: View {
    @Environment(Model.self) private var model
    let list: UserList

    var body: some View {
        if let sharing = model.sharing {
            let d = ListDownloads(list, model)
            if !d.toGet.isEmpty {
                Button("Download All", systemImage: "arrow.down.circle") {
                    sharing.want(all: d.toGet.map(\.key))
                }
            }
            if !d.toDelete.isEmpty {
                Button(d.onlyCopies.isEmpty ? "Delete Downloads" : "Delete Downloads…", systemImage: "trash", role: .destructive) {
                    if d.onlyCopies.isEmpty {
                        sharing.unwant(all: d.toDelete.map(\.key))
                    } else {
                        model.deletingDownloads = list.id
                    }
                }
            }
        }
    }
}

extension View {
    /// The alert confirming a list's Delete Downloads where it loses books.
    func confirmingDeletingDownloads(_ model: Model) -> some View {
        let list = model.deletingDownloads.flatMap { id in model.sharing?.lists.first { $0.id == id } }
        return alert(
            list.map { "Delete the Downloads of “\($0.shown)”?" } ?? "",
            isPresented: Binding(get: { model.deletingDownloads != nil }, set: { if !$0 { model.deletingDownloads = nil } }),
            presenting: list
        ) { list in
            Button("Delete Downloads", role: .destructive) {
                model.sharing?.unwant(all: ListDownloads(list, model).toDelete.map(\.key))
            }
            Button("Cancel", role: .cancel) {}
        } message: { list in
            Text(ListDownloads(list, model).loss)
        }
    }
}

/// Downloaded's New List from Downloads, or Update "Downloads on …" once
/// it's made: the list made or brought up to date, then shown; only with a
/// library and something downloaded.
struct DownloadsListItem: View {
    @Environment(Model.self) private var model
    let show: (String) -> Void

    var body: some View {
        let here = model.books.filter { $0.download != .none }
        if let sharing = model.sharing, sharing.hasLibrary, !here.isEmpty {
            Button(sharing.downloadsList.map { "Update “\($0.name)”" } ?? "New List from Downloads", systemImage: "list.bullet") {
                if let id = sharing.listDownloads(Set(here.map(\.key))) { show(id) }
            }
        }
    }
}
