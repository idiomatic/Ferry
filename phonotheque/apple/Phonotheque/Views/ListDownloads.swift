// Downloads by list: a list's Download All and Delete Downloads (each in
// every list's menu, disabled with nothing to do, saying why), deleting the
// only copies of books confirmed by an alert, as what's lost can't be had
// again; and Downloaded's New List from Downloads, a list of what this
// device keeps, so it outlives the app's deletion.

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

    /// Why Download All can't act, if it can't.
    var cantGet: String? {
        guard toGet.isEmpty else { return nil }
        return books.isEmpty ? "None of its books is in the library" : "Every book on it is downloaded, coming, or already on this \(ThisDevice.kind)"
    }

    /// Why Delete Downloads can't act, if it can't.
    var cantDelete: String? { toDelete.isEmpty ? "None of its books is downloaded" : nil }

    /// What deleting them loses: those only this device holds, named.
    var loss: String {
        let only = onlyCopies
        guard let first = only.first else { return "" }
        let names = only.count == 1 ? "\(first.name) is" : only.count == 2 ? "\(first.name) and \(only[1].name) are" : "\(first.name) and \(only.count - 1) others are"
        return "\(names) only on this \(ThisDevice.kind): deleting the downloads loses \(only.count == 1 ? "it" : "them") for good. Those coming stop."
    }
}

/// A menu item's title, and beneath it why it's disabled, if it is (the
/// iPhone's and the Mac's menus showing it as the item's subtitle).
struct MenuItemLabel: View {
    let title: String
    let symbol: String
    let reason: String?

    var body: some View {
        Label {
            Text(title)
            if let reason { Text(reason) }
        } icon: {
            Image(systemName: symbol)
        }
    }
}

/// A list's Download All and Delete Downloads, for its menu.
struct ListDownloadsItems: View {
    @Environment(Model.self) private var model
    let list: UserList

    var body: some View {
        if let sharing = model.sharing {
            let d = ListDownloads(list, model)
            Button {
                sharing.want(all: d.toGet.map(\.key))
            } label: {
                MenuItemLabel(title: "Download All", symbol: "arrow.down.circle", reason: d.cantGet)
            }
            .disabled(d.cantGet != nil)
            .help(d.cantGet ?? "")
            Button(role: .destructive) {
                if d.onlyCopies.isEmpty {
                    sharing.unwant(all: d.toDelete.map(\.key))
                } else {
                    model.deletingDownloads = list.id
                }
            } label: {
                MenuItemLabel(title: d.onlyCopies.isEmpty ? "Delete Downloads" : "Delete Downloads…", symbol: "trash", reason: d.cantDelete)
            }
            .disabled(d.cantDelete != nil)
            .help(d.cantDelete ?? "")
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
/// it's made: the list made or brought up to date, then shown.
struct DownloadsListItem: View {
    @Environment(Model.self) private var model
    let show: (String) -> Void

    var body: some View {
        if let sharing = model.sharing {
            let here = model.books.filter { $0.download != .none }
            let reason: String? = !sharing.hasLibrary ? "There's no library yet" : here.isEmpty ? "Nothing is downloaded" : nil
            Button {
                if let id = sharing.listDownloads(Set(here.map(\.key))) { show(id) }
            } label: {
                MenuItemLabel(title: sharing.downloadsList.map { "Update “\($0.name)”" } ?? "New List from Downloads", symbol: "list.bullet", reason: reason)
            }
            .disabled(reason != nil)
            .help(reason ?? "")
        }
    }
}
