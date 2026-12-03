#if os(macOS)
import AppKit
import SwiftUI

/// Settings' People: the library's members, you first, named in place,
/// others removed once confirmed; and New People, adding someone by their
/// device's code.
public struct PeoplePane<Library: LibraryModel>: View {
    let library: Library
    @State private var removing: Member?

    public init(_ library: Library) {
        self.library = library
    }

    public var body: some View {
        Form {
            Section {
                ForEach(library.members.sorted { $0.you && !$1.you }) { member in
                    MemberRow(library: library, member: member) { removing = $0 }
                }
            } footer: {
                Text("Share the library with the people you \(library.words.together) with: each keeps their own \(library.words.own).")
            }
            NewDevicesSection(library, whose: .someoneNew)
        }
        .formStyle(.grouped)
        .confirmsRemoving(member: $removing, library)
    }
}

/// A member of the library; you, by a name editable here; another,
/// removable, confirmed by the pane.
private struct MemberRow<Library: LibraryModel>: View {
    let library: Library
    let member: Member
    let remove: (Member) -> Void
    @State private var name = ""

    var body: some View {
        LabeledContent {
            if !member.you {
                RemoveButton(help: "Remove from the library, with their devices") { remove(member) }
            }
        } label: {
            Label {
                if member.you {
                    TextField("Your name", text: $name, prompt: Text("Your name"))
                        .labelsHidden()
                        .textFieldStyle(.plain)
                        .onSubmit(rename)
                        .help("Rename yourself")
                    Text("You")
                } else {
                    Text(member.name ?? "Someone")
                }
            } icon: {
                Image(systemName: "person.crop.circle").foregroundStyle(.secondary)
            }
        }
        .onAppear { name = member.name ?? "" }
        .onChange(of: member.name) { name = member.name ?? "" }
        .onDisappear { if member.you, name != (member.name ?? "") { rename() } }
    }

    /// Your name, for every device; none typed keeps the old.
    private func rename() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != member.name else { return }
        library.nameYourself(trimmed)
    }
}
#endif
