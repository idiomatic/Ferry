// Covers as rows and pages show them.

import SwiftUI

/// A row's cover, small, loaded as the row is shown, and again as its
/// book's `art` changes (`Covers.art(_:)`). Its covers given, not read from
/// the environment: a row AppKit asks for as a list is torn down (the Mac's
/// window going compact mid-resize) has none, which traps.
struct RowCover: View {
    let covers: Covers?
    let key: String
    @State private var image: PlatformImage?
    /// The book whose cover `image` is: another's not kept as this one's
    /// loads, but this one's, refreshed, kept until its new one comes.
    @State private var shown: String?

    var body: some View {
        Group {
            if let image {
                Image(platformImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
            } else {
                RoundedRectangle(cornerRadius: 3).fill(.quaternary)
            }
        }
        .frame(width: 40, height: 40)
        .task(id: "\(key) \(covers?.art(key) ?? "")") {
            let cached = covers?.cachedThumbnail(key)
            if shown != key || cached != nil {
                image = cached
                shown = key
            }
            if cached == nil { image = await covers?.thumbnail(key) }
        }
    }
}

/// A book's cover in its own shape, fit to its frame, else a stand-in
/// while it loads or if it has none.
struct CoverView: View {
    let image: PlatformImage?
    let name: String

    var body: some View {
        if let image {
            Image(platformImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .shadow(radius: 3, y: 1)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            RoundedRectangle(cornerRadius: 6)
                .fill(.quaternary)
                .overlay {
                    Image(systemName: "book.closed").font(.system(size: 48)).foregroundStyle(.tertiary)
                }
        }
    }
}
