import SwiftUI

// An item's cover on its app's Downloaded shelf while its download comes,
// as the Home Screen dims an app's icon while it downloads: dimmed, its
// download's round control (`PageDownload`'s, waiting or filling, pressing
// it stopping it) centered over it on a disc of material, so it reads over
// any cover in light and dark mode; at full strength once it's all here,
// the change eased. The ring and the dimming say it together, not color.

extension DownloadStatus {
    /// Coming: `here` of `size` bytes (waiting while none is).
    public static func coming(size: Int64, here: Int64) -> DownloadStatus {
        .coming(progress: size > 0 ? min(1, Double(max(0, here)) / Double(size)) : 0, here: here)
    }

    /// Whether it's coming.
    public var isComing: Bool {
        if case .coming = self { true } else { false }
    }
}

/// A cover's opacity while its download comes: an app dimming a cover
/// for another reason (unavailable, say) dims it alike.
public let comingOpacity = 0.4

extension View {
    /// Dims a cover while `status` is coming, its download's round control
    /// over it at `side` points (its symbol's size), `cancel` stopping it;
    /// as it is otherwise.
    public func comingDownload(_ status: DownloadStatus?, side: CGFloat, cancel: @escaping () -> Void) -> some View {
        modifier(ComingCover(status: status?.isComing == true ? status : nil, side: side, cancel: cancel))
    }
}

private struct ComingCover: ViewModifier {
    let status: DownloadStatus?
    let side: CGFloat
    let cancel: () -> Void

    func body(content: Content) -> some View {
        content
            .opacity(status == nil ? 1 : comingOpacity)
            .overlay {
                if let status {
                    PageDownload(status: status, download: {}, cancel: cancel)
                        .labelStyle(.iconOnly)
                        .font(.system(size: side))
                        .buttonStyle(.borderless)
                        .padding(side * 0.15)
                        .background(.regularMaterial, in: Circle())
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.3), value: status == nil)
    }
}
